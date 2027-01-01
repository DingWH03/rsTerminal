use std::collections::{HashMap, HashSet};
use std::fs::OpenOptions;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use futures::stream::{FuturesUnordered, StreamExt};
use russh::client::{self, Handle};
use russh_sftp::client::SftpSession;
use russh_sftp::client::fs::File as RemoteFile;
use russh_sftp::protocol::OpenFlags;
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio::sync::{Mutex as AsyncMutex, Semaphore};

use super::sftp_endpoint::{SftpDirEntry, SftpProgress, SftpRequest, SftpStatInfo};

fn format_unix_mode(mode: u32) -> String {
    let masked = mode & 0o7777;
    let bits = [
        (0o400, 'r'),
        (0o200, 'w'),
        (0o100, 'x'),
        (0o040, 'r'),
        (0o020, 'w'),
        (0o010, 'x'),
        (0o004, 'r'),
        (0o002, 'w'),
        (0o001, 'x'),
    ];
    let mut s = String::with_capacity(9);
    for (bit, ch) in bits {
        s.push(if masked & bit != 0 { ch } else { '-' });
    }
    format!("{s} ({masked:o})")
}

#[derive(Default)]
struct RemoteIds {
    user_by_uid: HashMap<u32, String>,
    uid_by_user: HashMap<String, u32>,
    group_by_gid: HashMap<u32, String>,
    gid_by_group: HashMap<String, u32>,
}

async fn read_remote_small_file(sftp: &SftpSession, path: &str, max_bytes: u64) -> Option<String> {
    let mut file = sftp.open(path).await.ok()?;
    let mut data = Vec::new();
    let mut buf = [0u8; 8192];
    while (data.len() as u64) < max_bytes {
        let n = file.read(&mut buf).await.ok()?;
        if n == 0 {
            break;
        }
        let take = (max_bytes - data.len() as u64).min(n as u64) as usize;
        data.extend_from_slice(&buf[..take]);
    }
    let _ = file.shutdown().await;
    Some(String::from_utf8_lossy(&data).into_owned())
}

async fn read_sftp_bytes(
    sftp: &SftpSession,
    path: &str,
    max_bytes: u64,
    progress: Option<&dyn SftpProgress>,
) -> Result<Vec<u8>, String> {
    let mut file = sftp.open(path).await.map_err(|e| e.to_string())?;
    let mut data = Vec::new();
    let mut buf = [0u8; 64 * 1024];
    loop {
        if let Some(p) = progress
            && p.is_cancelled()
        {
            let _ = file.shutdown().await;
            return Err("cancelled".to_string());
        }
        if data.len() as u64 >= max_bytes {
            break;
        }
        let n = file.read(&mut buf).await.map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        let take = (max_bytes - data.len() as u64).min(n as u64) as usize;
        data.extend_from_slice(&buf[..take]);
        if let Some(p) = progress {
            p.add_bytes(take as u64, "reading");
        }
    }
    let _ = file.shutdown().await;
    Ok(data)
}

#[derive(Default)]
pub struct SftpReadStreamState {
    handles: HashMap<String, Arc<AsyncMutex<RemoteFile>>>,
    closing: HashSet<String>,
    /// Remote uid/gid name tables loaded once per SFTP session.
    remote_ids: Option<Arc<RemoteIds>>,
}

/// Persistent SFTP file handles backing Windows virtual-file drag streams.
pub type SftpReadStreams = Arc<AsyncMutex<SftpReadStreamState>>;

pub fn new_read_streams() -> SftpReadStreams {
    Arc::new(AsyncMutex::new(SftpReadStreamState::default()))
}

pub async fn close_all_read_streams(streams: &SftpReadStreams) {
    let mut state = streams.lock().await;
    state.handles.clear();
    state.closing.clear();
}

async fn open_sftp_read_stream(
    sftp: &SftpSession,
    streams: &SftpReadStreams,
    stream_id: &str,
    path: &str,
) -> Result<(), String> {
    let file = sftp.open(path).await.map_err(|e| e.to_string())?;
    let mut state = streams.lock().await;
    if state.closing.remove(stream_id) {
        return Err("read stream was closed".to_string());
    }
    state
        .handles
        .insert(stream_id.to_string(), Arc::new(AsyncMutex::new(file)));
    Ok(())
}

async fn read_sftp_stream(
    streams: &SftpReadStreams,
    stream_id: &str,
    max_bytes: u64,
) -> Result<Vec<u8>, String> {
    const MAX_STREAM_CHUNK: u64 = 1024 * 1024;
    let limit = max_bytes.min(MAX_STREAM_CHUNK) as usize;
    if limit == 0 {
        return Ok(Vec::new());
    }
    let handle = {
        let state = streams.lock().await;
        state.handles.get(stream_id).cloned()
    }
    .ok_or_else(|| "read stream not found".to_string())?;
    // Keep the handle across reads; russh-sftp maintains an internal
    // read-ahead pipeline on the File, so consecutive chunks avoid reopening,
    // probing and discarding prefetched data at every chunk boundary.
    let mut file = handle.lock().await;
    let mut data = vec![0u8; limit];
    let mut filled = 0usize;
    while filled < limit {
        let n = file
            .read(&mut data[filled..])
            .await
            .map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        filled += n;
    }
    data.truncate(filled);
    Ok(data)
}

async fn close_sftp_read_stream(streams: &SftpReadStreams, stream_id: &str) {
    let mut state = streams.lock().await;
    if state.handles.remove(stream_id).is_none() {
        if state.closing.len() >= 1024 {
            state.closing.clear();
        }
        state.closing.insert(stream_id.to_string());
    }
}

async fn cached_remote_ids(sftp: &SftpSession, streams: &SftpReadStreams) -> Arc<RemoteIds> {
    if let Some(ids) = streams.lock().await.remote_ids.clone() {
        return ids;
    }
    let loaded = Arc::new(load_remote_ids(sftp).await);
    let mut state = streams.lock().await;
    Arc::clone(state.remote_ids.get_or_insert(loaded))
}

async fn load_remote_ids(sftp: &SftpSession) -> RemoteIds {
    let mut ids = RemoteIds::default();
    if let Some(text) = read_remote_small_file(sftp, "/etc/passwd", 2 * 1024 * 1024).await {
        for line in text.lines() {
            let mut parts = line.split(':');
            let Some(name) = parts.next() else { continue };
            let _ = parts.next();
            let Some(uid) = parts.next().and_then(|v| v.trim().parse::<u32>().ok()) else {
                continue;
            };
            if !name.is_empty() {
                ids.user_by_uid
                    .entry(uid)
                    .or_insert_with(|| name.to_string());
                ids.uid_by_user.entry(name.to_string()).or_insert(uid);
            }
        }
    }
    if let Some(text) = read_remote_small_file(sftp, "/etc/group", 2 * 1024 * 1024).await {
        for line in text.lines() {
            let mut parts = line.split(':');
            let Some(name) = parts.next() else { continue };
            let _ = parts.next();
            let Some(gid) = parts.next().and_then(|v| v.trim().parse::<u32>().ok()) else {
                continue;
            };
            if !name.is_empty() {
                ids.group_by_gid
                    .entry(gid)
                    .or_insert_with(|| name.to_string());
                ids.gid_by_group.entry(name.to_string()).or_insert(gid);
            }
        }
    }
    ids
}

fn owner_from_meta(meta: &russh_sftp::protocol::FileAttributes, ids: &RemoteIds) -> Option<String> {
    meta.user
        .clone()
        .filter(|v| !v.is_empty())
        .or_else(|| meta.uid.and_then(|uid| ids.user_by_uid.get(&uid).cloned()))
        .or_else(|| meta.uid.map(|uid| uid.to_string()))
}

fn group_from_meta(meta: &russh_sftp::protocol::FileAttributes, ids: &RemoteIds) -> Option<String> {
    meta.group
        .clone()
        .filter(|v| !v.is_empty())
        .or_else(|| meta.gid.and_then(|gid| ids.group_by_gid.get(&gid).cloned()))
        .or_else(|| meta.gid.map(|gid| gid.to_string()))
}

fn format_time(t: Option<SystemTime>) -> String {
    let Some(ts) = t else {
        return "—".into();
    };
    let Ok(dur) = ts.duration_since(SystemTime::UNIX_EPOCH) else {
        return "—".into();
    };
    let secs = dur.as_secs();
    let days = secs / 86400;
    let time = secs % 86400;
    let h = time / 3600;
    let m = (time % 3600) / 60;
    let s = time % 60;
    let (y, mo, d) = epoch_days_to_ymd(days);
    format!("{y:04}-{mo:02}-{d:02} {h:02}:{m:02}:{s:02} UTC")
}

fn epoch_days_to_ymd(mut days: u64) -> (u64, u64, u64) {
    days += 719468;
    let era = days / 146097;
    let doe = days % 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let mo = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if mp < 10 { y } else { y + 1 };
    (y, mo, d)
}

fn metadata_mtime(meta: &russh_sftp::client::fs::Metadata) -> Option<SystemTime> {
    meta.mtime
        .and_then(|t| UNIX_EPOCH.checked_add(Duration::new(t as u64, 0)))
        .or_else(|| meta.modified().ok())
}

/// Open an SFTP subsystem on an already-authenticated SSH handle (shared session).
pub async fn open_sftp_on_handle<H>(handle: &Handle<H>) -> Result<SftpSession, String>
where
    H: client::Handler + Send + 'static,
    H::Error: From<russh::Error> + Send,
{
    let channel = handle
        .channel_open_session()
        .await
        .map_err(|e| e.to_string())?;
    channel
        .request_subsystem(true, "sftp")
        .await
        .map_err(|e| e.to_string())?;
    let sftp = SftpSession::new(channel.into_stream())
        .await
        .map_err(|e| e.to_string())?;
    sftp.set_timeout(120);
    Ok(sftp)
}

pub async fn write_remote_bytes(
    sftp: &SftpSession,
    remote: &str,
    data: &[u8],
) -> Result<(), String> {
    // Write to a unique remote temp file and swap it in only after the full
    // payload is synced. Preserve permissions of existing files; newly created
    // files (e.g. the deployed status agent) remain executable.
    let existing_mode = sftp
        .metadata(remote)
        .await
        .ok()
        .and_then(|meta| meta.permissions);
    let temp = format!("{remote}.rsterm-tmp-{}", uuid::Uuid::new_v4().simple());
    let mut file = match sftp.create(&temp).await {
        Ok(file) => file,
        Err(error) => return Err(error.to_string()),
    };
    let write_result = async {
        file.write_all(data).await.map_err(|e| e.to_string())?;
        file.sync_all().await.map_err(|e| e.to_string())?;
        Ok::<(), String>(())
    }
    .await;
    drop(file);
    if let Err(error) = write_result {
        let _ = sftp.remove_file(&temp).await;
        return Err(error);
    }
    let backup = if sftp.metadata(remote).await.is_ok() {
        Some(format!(
            "{remote}.rsterm-bak-{}",
            uuid::Uuid::new_v4().simple()
        ))
    } else {
        None
    };
    if let Some(backup) = backup.as_deref()
        && let Err(error) = sftp.rename(remote, backup).await
    {
        let _ = sftp.remove_file(&temp).await;
        return Err(error.to_string());
    }
    if let Err(error) = sftp.rename(&temp, remote).await {
        if let Some(backup) = backup.as_deref() {
            let _ = sftp.rename(backup, remote).await;
        }
        let _ = sftp.remove_file(&temp).await;
        return Err(error.to_string());
    }
    if let Some(backup) = backup.as_deref() {
        let _ = sftp.remove_file(backup).await;
    }
    let _ = sftp
        .set_metadata(
            remote,
            russh_sftp::protocol::FileAttributes {
                permissions: Some(existing_mode.unwrap_or(0o700)),
                ..Default::default()
            },
        )
        .await;
    Ok(())
}

/// Dispatch one bridged SFTP request on a live session (shared SSH runtime).
pub async fn apply_sftp_request(sftp: &SftpSession, streams: &SftpReadStreams, req: SftpRequest) {
    match req {
        SftpRequest::List { path, reply } => {
            let _ = reply.send(list_remote(sftp, &path, streams).await);
        }
        SftpRequest::Upload {
            local,
            remote,
            progress,
            label,
            reply,
        } => {
            let _ =
                reply.send(upload_file(sftp, &local, &remote, progress.as_deref(), &label).await);
        }
        SftpRequest::Download {
            remote,
            local,
            progress,
            label,
            reply,
        } => {
            let _ =
                reply.send(download_file(sftp, &remote, &local, progress.as_deref(), &label).await);
        }
        SftpRequest::ReadBytes {
            path,
            max_bytes,
            reply,
        } => {
            let result = read_sftp_bytes(sftp, &path, max_bytes, None).await;
            let _ = reply.send(result);
        }
        SftpRequest::ReadBytesProgress {
            path,
            max_bytes,
            progress,
            reply,
        } => {
            let result = read_sftp_bytes(sftp, &path, max_bytes, progress.as_deref()).await;
            let _ = reply.send(result);
        }
        SftpRequest::FileProbe { path, reply } => {
            let result = sftp
                .metadata(&path)
                .await
                .map(|meta| (meta.is_dir(), meta.len()))
                .map_err(|e| e.to_string());
            let _ = reply.send(result);
        }
        SftpRequest::OpenReadStream {
            stream_id,
            path,
            reply,
        } => {
            let result = open_sftp_read_stream(sftp, streams, &stream_id, &path).await;
            let _ = reply.send(result);
        }
        SftpRequest::ReadStream {
            stream_id,
            max_bytes,
            reply,
        } => {
            let result = read_sftp_stream(streams, &stream_id, max_bytes).await;
            let _ = reply.send(result);
        }
        SftpRequest::CloseReadStream { stream_id } => {
            close_sftp_read_stream(streams, &stream_id).await;
        }
        SftpRequest::Stat { path, reply } => {
            let _ = reply.send(remote_entry_info(sftp, &path, streams).await);
        }
        SftpRequest::PathBytes { path, reply } => {
            let _ = reply.send(remote_path_bytes(sftp, &path).await);
        }
        SftpRequest::Remove {
            path,
            is_dir,
            reply,
        } => {
            let r = remove_sftp_path(sftp, &path, is_dir).await;
            let _ = reply.send(r);
        }
        SftpRequest::Mkdir { path, reply } => {
            let _ = reply.send(sftp.create_dir(&path).await.map_err(|e| e.to_string()));
        }
        SftpRequest::Rename { from, to, reply } => {
            let _ = reply.send(sftp.rename(&from, &to).await.map_err(|e| e.to_string()));
        }
        SftpRequest::Home { reply } => {
            let r = match sftp.canonicalize(".").await {
                Ok(p) if !p.is_empty() && p != "." => Ok(p),
                Ok(_) | Err(_) => match sftp.canonicalize("~").await {
                    Ok(p) if !p.is_empty() => Ok(p),
                    _ => Ok("/".to_string()),
                },
            };
            let _ = reply.send(r);
        }
        SftpRequest::SetMetadata {
            path,
            permissions,
            owner,
            group,
            reply,
        } => {
            let _ = reply
                .send(set_remote_metadata(sftp, &path, permissions, owner, group, streams).await);
        }
        SftpRequest::DiskUsage { path, reply } => {
            let _ = reply.send(remote_disk_usage(sftp, &path).await);
        }
        SftpRequest::WriteBytes {
            remote,
            data,
            reply,
        } => {
            let _ = reply.send(write_remote_bytes(sftp, &remote, &data).await);
        }
        SftpRequest::Shutdown => {}
    }
}

async fn remove_sftp_path(sftp: &SftpSession, path: &str, is_dir: bool) -> Result<(), String> {
    if !is_dir {
        return sftp.remove_file(path).await.map_err(|e| e.to_string());
    }
    // Remove directories recursively (local delete already behaves this way).
    // Symlinks are removed as links and never followed.
    let mut stack = vec![(path.to_string(), false)];
    while let Some((current, visited)) = stack.pop() {
        if visited {
            sftp.remove_dir(&current)
                .await
                .map_err(|e| format!("remove directory {current}: {e}"))?;
            continue;
        }
        let read_dir = sftp
            .read_dir(&current)
            .await
            .map_err(|e| format!("list directory {current}: {e}"))?;
        let mut children = Vec::new();
        for entry in read_dir {
            let name = entry.file_name();
            if name == "." || name == ".." {
                continue;
            }
            validate_remote_entry_name(&name)?;
            let meta = entry.metadata();
            let child = if current == "/" {
                format!("/{name}")
            } else {
                format!("{}/{}", current.trim_end_matches('/'), name)
            };
            let child_is_dir = meta.is_dir() && !meta.is_symlink();
            children.push((child, child_is_dir));
        }
        // Post-order: remove this directory after its children.
        stack.push((current, true));
        for (child, child_is_dir) in children {
            if child_is_dir {
                stack.push((child, false));
            } else {
                sftp.remove_file(&child)
                    .await
                    .map_err(|e| format!("remove file {child}: {e}"))?;
            }
        }
    }
    Ok(())
}

async fn list_remote(
    sftp: &SftpSession,
    path: &str,
    streams: &SftpReadStreams,
) -> Result<Vec<SftpDirEntry>, String> {
    let read_dir = sftp.read_dir(path).await.map_err(|e| e.to_string())?;
    let mut raw = Vec::new();
    let mut need_users = false;
    let mut need_groups = false;
    for entry in read_dir {
        let name = entry.file_name();
        if validate_remote_entry_name(&name).is_err() {
            continue;
        }
        let meta = entry.metadata();
        if meta.user.as_deref().is_none_or(str::is_empty) && meta.uid.is_some() {
            need_users = true;
        }
        if meta.group.as_deref().is_none_or(str::is_empty) && meta.gid.is_some() {
            need_groups = true;
        }
        let is_symlink = meta.is_symlink();
        raw.push((name, meta, is_symlink));
    }
    for (name, meta, _) in &mut raw {
        if meta.is_symlink() {
            let full = if path == "/" {
                format!("/{name}")
            } else {
                format!("{}/{}", path.trim_end_matches('/'), name)
            };
            if let Ok(target) = sftp.metadata(full).await {
                *meta = target;
            }
        }
    }
    let ids: Arc<RemoteIds> = if need_users || need_groups {
        cached_remote_ids(sftp, streams).await
    } else {
        Arc::new(RemoteIds::default())
    };
    let mut entries = Vec::with_capacity(raw.len());
    for (name, meta, is_symlink) in raw {
        entries.push(SftpDirEntry {
            name,
            is_dir: meta.is_dir(),
            is_symlink,
            size: meta.len(),
            modified: metadata_mtime(&meta),
            permissions: meta.permissions,
            owner: owner_from_meta(&meta, &ids),
            group: group_from_meta(&meta, &ids),
        });
    }
    entries.sort_by_cached_key(|e| e.sort_key());
    Ok(entries)
}

async fn set_remote_metadata(
    sftp: &SftpSession,
    path: &str,
    permissions: Option<u32>,
    owner: Option<String>,
    group: Option<String>,
    streams: &SftpReadStreams,
) -> Result<(), String> {
    let owner = owner
        .map(|v| v.trim().to_string())
        .filter(|v| !v.is_empty());
    let group = group
        .map(|v| v.trim().to_string())
        .filter(|v| !v.is_empty());
    let mut uid = None;
    let mut gid = None;
    if owner.is_some() || group.is_some() {
        let ids = cached_remote_ids(sftp, streams).await;
        if let Some(name) = owner {
            let value = match name.parse::<u32>() {
                Ok(v) => v,
                Err(_) => ids
                    .uid_by_user
                    .get(&name)
                    .copied()
                    .ok_or_else(|| format!("Unknown remote user: {name}"))?,
            };
            uid = Some(value);
        }
        if let Some(name) = group {
            let value = match name.parse::<u32>() {
                Ok(v) => v,
                Err(_) => ids
                    .gid_by_group
                    .get(&name)
                    .copied()
                    .ok_or_else(|| format!("Unknown remote group: {name}"))?,
            };
            gid = Some(value);
        }
    }
    let attrs = russh_sftp::protocol::FileAttributes {
        permissions: permissions.map(|m| m & 0o7777),
        uid,
        gid,
        ..Default::default()
    };
    if attrs.permissions.is_none() && attrs.uid.is_none() && attrs.gid.is_none() {
        return Ok(());
    }
    sftp.set_metadata(path, attrs)
        .await
        .map_err(|e| e.to_string())
}

async fn remote_disk_usage(sftp: &SftpSession, path: &str) -> Result<(u64, u64), String> {
    match sftp.fs_info(path).await.map_err(|e| e.to_string())? {
        Some(stat) => {
            let block = if stat.fragment_size > 0 {
                stat.fragment_size
            } else {
                stat.block_size
            };
            let total = stat.blocks.saturating_mul(block);
            let avail = stat.blocks_avail.saturating_mul(block).min(total);
            Ok((total, avail))
        }
        None => Ok((0, 0)),
    }
}

fn check_cancel(progress: Option<&dyn SftpProgress>) -> Result<(), String> {
    if progress.is_some_and(|p| p.is_cancelled()) {
        Err("Transfer stopped".into())
    } else {
        Ok(())
    }
}

fn local_part_path(local: &Path) -> PathBuf {
    let parent = local.parent().unwrap_or_else(|| Path::new(""));
    let name = local
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "download".into());
    parent.join(format!(".{name}.rsterm-part"))
}

fn local_part_meta_path(local: &Path) -> PathBuf {
    let mut name = local_part_path(local).into_os_string();
    name.push(".meta");
    PathBuf::from(name)
}

fn remote_part_path(remote: &str) -> String {
    let trimmed = remote.trim_end_matches('/');
    match trimmed.rsplit_once('/') {
        Some((dir, name)) if !name.is_empty() => {
            if dir.is_empty() {
                format!("/.{name}.rsterm-part")
            } else {
                format!("{dir}/.{name}.rsterm-part")
            }
        }
        _ => format!(".{trimmed}.rsterm-part"),
    }
}

fn remote_part_meta_path(remote: &str) -> String {
    format!("{}.meta", remote_part_path(remote))
}

fn resume_offset(existing: u64, total: u64) -> u64 {
    if existing <= total { existing } else { 0 }
}

static TRANSFER_SEMAPHORE: OnceLock<Semaphore> = OnceLock::new();

fn transfer_semaphore() -> &'static Semaphore {
    TRANSFER_SEMAPHORE.get_or_init(|| Semaphore::new(4))
}

fn local_file_stamp(path: &Path, meta: &std::fs::Metadata) -> String {
    let modified = meta
        .modified()
        .ok()
        .and_then(|value| value.duration_since(UNIX_EPOCH).ok())
        .map(|value| format!("{}.{}", value.as_secs(), value.subsec_nanos()))
        .unwrap_or_else(|| "0".into());
    format!("{}:{modified}:{}", meta.len(), path.display())
}

fn remote_file_stamp(meta: &russh_sftp::client::fs::Metadata) -> String {
    format!("{}:{}", meta.len(), meta.mtime.unwrap_or(0))
}

fn write_local_private(path: &Path, data: &[u8]) -> Result<(), String> {
    let mut options = OpenOptions::new();
    options.create(true).write(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path).map_err(|e| e.to_string())?;
    file.write_all(data).map_err(|e| e.to_string())?;
    file.sync_all().map_err(|e| e.to_string())?;
    Ok(())
}

fn remove_local_any(path: &Path) -> Result<(), String> {
    if !path.exists() {
        return Ok(());
    }
    if path.is_dir() {
        std::fs::remove_dir_all(path).map_err(|e| e.to_string())
    } else {
        std::fs::remove_file(path).map_err(|e| e.to_string())
    }
}

async fn upload_file(
    sftp: &SftpSession,
    local: &Path,
    remote: &str,
    progress: Option<&dyn SftpProgress>,
    label: &str,
) -> Result<(), String> {
    check_cancel(progress)?;

    if local.is_dir() {
        let _ = sftp.create_dir(remote).await;
        let read = std::fs::read_dir(local).map_err(|e| e.to_string())?;
        let mut pending = FuturesUnordered::new();
        for item in read {
            check_cancel(progress)?;
            let item = item.map_err(|e| e.to_string())?;
            let name = item.file_name().to_string_lossy().into_owned();
            let sub_local = local.join(&name);
            let sub_remote = format!("{remote}/{name}");
            let sub_label = format!("Uploading {name}");
            pending.push(async move {
                Box::pin(upload_file(
                    sftp,
                    &sub_local,
                    &sub_remote,
                    progress,
                    &sub_label,
                ))
                .await
            });
            if pending.len() >= 4
                && let Some(result) = pending.next().await
            {
                result?;
            }
        }
        while let Some(result) = pending.next().await {
            result?;
        }
        return Ok(());
    }

    let _permit = transfer_semaphore()
        .acquire()
        .await
        .map_err(|e| e.to_string())?;
    let name = local
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| label.to_string());
    let source_meta = std::fs::metadata(local).map_err(|e| e.to_string())?;
    let total = source_meta.len();
    let expected_meta = format!(
        "v1 upload\nsource={}\ntarget={remote}\n",
        local_file_stamp(local, &source_meta)
    );
    let part_remote = remote_part_path(remote);
    let meta_remote = remote_part_meta_path(remote);
    let meta_matches = read_remote_small_file(sftp, &meta_remote, 4096)
        .await
        .as_deref()
        == Some(expected_meta.as_str());
    let existing = match sftp.metadata(&part_remote).await {
        Ok(meta) if !meta.is_dir() => meta.len(),
        _ => 0,
    };
    let offset = if meta_matches {
        resume_offset(existing, total)
    } else {
        if existing > 0 || sftp.metadata(&meta_remote).await.is_ok() {
            let _ = sftp.remove_file(&part_remote).await;
            let _ = sftp.remove_file(&meta_remote).await;
        }
        0
    };
    write_remote_bytes(sftp, &meta_remote, expected_meta.as_bytes()).await?;
    let token = progress.map(|p| {
        p.set_label(label);
        p.begin_file_token(&name, total)
    });
    if let (Some(p), Some(token)) = (progress, token)
        && offset > 0
    {
        p.add_bytes_token(token, offset, label);
    }
    let result: Result<(), String> = async {
        let mut local_f = std::fs::File::open(local).map_err(|e| e.to_string())?;
        if offset > 0 {
            local_f
                .seek(SeekFrom::Start(offset))
                .map_err(|e| e.to_string())?;
        }
        let mut remote_f = if offset > 0 {
            let mut file = sftp
                .open_with_flags(&part_remote, OpenFlags::CREATE | OpenFlags::WRITE)
                .await
                .map_err(|e| e.to_string())?;
            file.seek(SeekFrom::Start(offset))
                .await
                .map_err(|e| e.to_string())?;
            file
        } else {
            sftp.create(&part_remote).await.map_err(|e| e.to_string())?
        };
        let mut buf = [0u8; 64 * 1024];
        loop {
            check_cancel(progress)?;
            let n = local_f.read(&mut buf).map_err(|e| e.to_string())?;
            if n == 0 {
                break;
            }
            remote_f
                .write_all(&buf[..n])
                .await
                .map_err(|e| e.to_string())?;
            if let (Some(p), Some(token)) = (progress, token) {
                p.add_bytes_token(token, n as u64, label);
            }
        }
        remote_f.shutdown().await.map_err(|e| e.to_string())?;
        drop(remote_f);
        check_cancel(progress)?;
        let backup = if sftp.metadata(remote).await.is_ok() {
            Some(format!(
                "{remote}.rsterm-bak-{}",
                uuid::Uuid::new_v4().simple()
            ))
        } else {
            None
        };
        if let Some(backup) = backup.as_deref()
            && let Err(error) = sftp.rename(remote, backup).await
        {
            return Err(error.to_string());
        }
        if let Err(error) = sftp.rename(&part_remote, remote).await {
            if let Some(backup) = backup.as_deref() {
                let _ = sftp.rename(backup, remote).await;
            }
            return Err(error.to_string());
        }
        if let Ok(meta) = sftp.metadata(remote).await
            && meta.len() != total
        {
            let _ = sftp.remove_file(remote).await;
            if let Some(backup) = backup.as_deref() {
                let _ = sftp.rename(backup, remote).await;
            }
            return Err("Remote size mismatch after upload".into());
        }
        if let Some(backup) = backup.as_deref() {
            let _ = sftp.remove_file(backup).await;
        }
        let _ = sftp.remove_file(&meta_remote).await;
        Ok(())
    }
    .await;
    if let (Some(p), Some(token)) = (progress, token) {
        p.finish_file_token(token, if result.is_ok() { "done" } else { "failed" });
    }
    result
}

fn validate_remote_entry_name(name: &str) -> Result<(), String> {
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.contains('/')
        || name.contains('\\')
        || name.contains('\0')
    {
        return Err(format!("Invalid remote entry name: {name:?}"));
    }
    Ok(())
}

async fn download_file(
    sftp: &SftpSession,
    remote: &str,
    local: &Path,
    progress: Option<&dyn SftpProgress>,
    label: &str,
) -> Result<(), String> {
    check_cancel(progress)?;

    let meta = sftp.metadata(remote).await.map_err(|e| e.to_string())?;
    if meta.is_dir() {
        std::fs::create_dir_all(local).map_err(|e| e.to_string())?;
        let read_dir = sftp.read_dir(remote).await.map_err(|e| e.to_string())?;
        let mut pending = FuturesUnordered::new();
        for entry in read_dir {
            check_cancel(progress)?;
            let name = entry.file_name();
            validate_remote_entry_name(&name)?;
            let sub_remote = format!("{remote}/{name}");
            let sub_local = local.join(&name);
            let sub_label = format!("Downloading {name}");
            pending.push(async move {
                Box::pin(download_file(
                    sftp,
                    &sub_remote,
                    &sub_local,
                    progress,
                    &sub_label,
                ))
                .await
            });
            if pending.len() >= 4
                && let Some(result) = pending.next().await
            {
                result?;
            }
        }
        while let Some(result) = pending.next().await {
            result?;
        }
        return Ok(());
    }

    let _permit = transfer_semaphore()
        .acquire()
        .await
        .map_err(|e| e.to_string())?;
    let name = Path::new(remote)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| label.to_string());
    let total = meta.len();
    let expected_meta = format!(
        "v1 download\nremote={remote}\nsource={}\nlocal={}\n",
        remote_file_stamp(&meta),
        local.display()
    );
    let part = local_part_path(local);
    let part_meta = local_part_meta_path(local);
    if let Some(parent) = local.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let meta_matches =
        std::fs::read_to_string(&part_meta).ok().as_deref() == Some(expected_meta.as_str());
    let existing = std::fs::metadata(&part)
        .ok()
        .filter(|m| m.is_file())
        .map(|m| m.len())
        .unwrap_or(0);
    let offset = if meta_matches {
        resume_offset(existing, total)
    } else {
        if part.exists() || part_meta.exists() {
            let _ = std::fs::remove_file(&part);
            let _ = std::fs::remove_file(&part_meta);
        }
        0
    };
    write_local_private(&part_meta, expected_meta.as_bytes())?;
    let token = progress.map(|p| {
        p.set_label(label);
        p.begin_file_token(&name, total)
    });
    if let (Some(p), Some(token)) = (progress, token)
        && offset > 0
    {
        p.add_bytes_token(token, offset, label);
    }
    let result: Result<(), String> = async {
        let mut remote_f = sftp.open(remote).await.map_err(|e| e.to_string())?;
        if offset > 0 {
            remote_f
                .seek(SeekFrom::Start(offset))
                .await
                .map_err(|e| e.to_string())?;
        }
        let mut local_options = OpenOptions::new();
        local_options.create(true).write(true).truncate(false);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            local_options.mode(0o600);
        }
        let mut local_f = local_options.open(&part).map_err(|e| e.to_string())?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = local_f.set_permissions(std::fs::Permissions::from_mode(0o600));
        }
        local_f.set_len(offset).map_err(|e| e.to_string())?;
        local_f
            .seek(SeekFrom::Start(offset))
            .map_err(|e| e.to_string())?;
        let mut buf = [0u8; 64 * 1024];
        loop {
            check_cancel(progress)?;
            let n = remote_f.read(&mut buf).await.map_err(|e| e.to_string())?;
            if n == 0 {
                break;
            }
            local_f.write_all(&buf[..n]).map_err(|e| e.to_string())?;
            if let (Some(p), Some(token)) = (progress, token) {
                p.add_bytes_token(token, n as u64, label);
            }
        }
        let _ = remote_f.shutdown().await;
        local_f.flush().map_err(|e| e.to_string())?;
        local_f.sync_all().map_err(|e| e.to_string())?;
        drop(local_f);
        check_cancel(progress)?;
        if std::fs::metadata(&part).map(|m| m.len()).ok() != Some(total) {
            return Err("Local size mismatch before replace".into());
        }
        let backup = if local.exists() {
            Some(local.with_file_name(format!(
                ".{name}.rsterm-bak-{}",
                uuid::Uuid::new_v4().simple()
            )))
        } else {
            None
        };
        if let Some(backup) = backup.as_ref()
            && let Err(error) = std::fs::rename(local, backup)
        {
            return Err(error.to_string());
        }
        if let Err(error) = std::fs::rename(&part, local) {
            if let Some(backup) = backup.as_ref() {
                let _ = std::fs::rename(backup, local);
            }
            return Err(error.to_string());
        }
        if let Some(backup) = backup.as_ref() {
            let _ = remove_local_any(backup);
        }
        let _ = std::fs::remove_file(&part_meta);
        Ok(())
    }
    .await;
    if let (Some(p), Some(token)) = (progress, token) {
        p.finish_file_token(token, if result.is_ok() { "done" } else { "failed" });
    }
    result
}

async fn remote_entry_info(
    sftp: &SftpSession,
    path: &str,
    streams: &SftpReadStreams,
) -> Result<SftpStatInfo, String> {
    let stat = sftp.metadata(path).await.map_err(|e| e.to_string())?;
    let name = Path::new(path)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| path.to_string());
    let is_dir = stat.is_dir();
    // Keep stat responses fast; recursive directory sizes are fetched through
    // the asynchronous PathBytes request.
    let size = if is_dir { 0 } else { stat.len() };
    let mode = stat.permissions.unwrap_or(0);
    let ids = cached_remote_ids(sftp, streams).await;
    Ok(SftpStatInfo {
        path: path.to_string(),
        name,
        kind: if is_dir {
            "Folder".into()
        } else {
            "File".into()
        },
        size,
        permissions: format_unix_mode(mode),
        owner: owner_from_meta(&stat, &ids).unwrap_or_else(|| "—".into()),
        group: group_from_meta(&stat, &ids).unwrap_or_else(|| "—".into()),
        mode: stat.permissions.map(|m| m & 0o7777),
        modified: format_time(metadata_mtime(&stat)),
    })
}

async fn remote_path_bytes(sftp: &SftpSession, path: &str) -> Result<u64, String> {
    let stat = sftp.metadata(path).await.map_err(|e| e.to_string())?;
    if !stat.is_dir() {
        return Ok(stat.len());
    }
    let mut total = 0u64;
    let read_dir = sftp.read_dir(path).await.map_err(|e| e.to_string())?;
    for entry in read_dir {
        let name = entry.file_name();
        validate_remote_entry_name(&name)?;
        let sub = format!("{path}/{name}");
        total += Box::pin(remote_path_bytes(sftp, &sub)).await?;
    }
    Ok(total)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn partial_paths_and_resume_offsets_are_stable() {
        assert_eq!(
            local_part_path(Path::new("/tmp/dir/file.bin")),
            PathBuf::from("/tmp/dir/.file.bin.rsterm-part")
        );
        assert_eq!(
            remote_part_path("/home/user/file.bin"),
            "/home/user/.file.bin.rsterm-part"
        );
        assert_eq!(remote_part_path("/file.bin"), "/.file.bin.rsterm-part");
        assert_eq!(resume_offset(0, 100), 0);
        assert_eq!(resume_offset(40, 100), 40);
        assert_eq!(resume_offset(100, 100), 100);
        assert_eq!(resume_offset(101, 100), 0);
    }

    #[test]
    fn remote_entry_names_reject_traversal_and_separators() {
        for name in ["", ".", "..", "../x", "a/b", "a\\b", "a\0b"] {
            assert!(validate_remote_entry_name(name).is_err(), "{name:?}");
        }
        assert!(validate_remote_entry_name("normal.txt").is_ok());
    }
    #[test]
    fn formats_unix_modes_and_epoch_dates() {
        assert_eq!(format_unix_mode(0o755), "rwxr-xr-x (755)");
        assert_eq!(format_unix_mode(0o644), "rw-r--r-- (644)");
        assert_eq!(format_unix_mode(0o4755), "rwxr-xr-x (4755)");
        assert_eq!(epoch_days_to_ymd(0), (1970, 1, 1));
        assert_eq!(epoch_days_to_ymd(19_723), (2024, 1, 1));
        assert_eq!(format_time(None), "—");
        assert_eq!(format_time(Some(UNIX_EPOCH)), "1970-01-01 00:00:00 UTC");
    }

    #[test]
    fn resolves_owner_and_group_names_with_numeric_fallback() {
        let mut meta = russh_sftp::protocol::FileAttributes {
            uid: Some(1000),
            gid: Some(2000),
            ..Default::default()
        };
        let mut ids = RemoteIds::default();
        ids.user_by_uid.insert(1000, "alice".into());
        ids.group_by_gid.insert(2000, "staff".into());
        assert_eq!(owner_from_meta(&meta, &ids).as_deref(), Some("alice"));
        assert_eq!(group_from_meta(&meta, &ids).as_deref(), Some("staff"));

        let empty = RemoteIds::default();
        assert_eq!(owner_from_meta(&meta, &empty).as_deref(), Some("1000"));
        assert_eq!(group_from_meta(&meta, &empty).as_deref(), Some("2000"));

        meta.user = Some("bob".into());
        meta.group = Some("dev".into());
        assert_eq!(owner_from_meta(&meta, &ids).as_deref(), Some("bob"));
        assert_eq!(group_from_meta(&meta, &ids).as_deref(), Some("dev"));
    }
}

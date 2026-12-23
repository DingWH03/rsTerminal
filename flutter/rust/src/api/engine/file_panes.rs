//! File pane refresh, DTO projection, path handling and search walkers.

use super::*;

pub(super) fn mark_pane_loading(fm: &mut FileManagerSession, pane: &str) {
    match pane_kind(pane) {
        Some(FileActivePane::Remote) => {
            if let Some(remote) = fm.remote.as_mut() {
                remote.loading = true;
            }
        }
        Some(FileActivePane::LeftLocal) => {
            if let Some(left) = fm.left_local.as_mut() {
                left.loading = true;
            }
        }
        Some(FileActivePane::Right) => fm.right.loading = true,
        None => {}
    }
}

pub(super) fn local_drop_destination(
    dir: &Path,
    src: &Path,
    conflict: &str,
) -> Result<Option<PathBuf>, String> {
    let name = src
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "dropped".into());
    let candidate = dir.join(&name);
    if !candidate.exists() {
        return Ok(Some(candidate));
    }
    match conflict {
        "skip" => Ok(None),
        "overwrite" => {
            if candidate.is_dir() {
                std::fs::remove_dir_all(&candidate).map_err(|e| e.to_string())?;
            } else {
                std::fs::remove_file(&candidate).map_err(|e| e.to_string())?;
            }
            Ok(Some(candidate))
        }
        _ => {
            let (stem, ext) = split_stem_ext(&name);
            for index in 1..10_000u32 {
                let next = dir.join(format!("{stem} ({index}){ext}"));
                if !next.exists() {
                    return Ok(Some(next));
                }
            }
            Ok(Some(candidate))
        }
    }
}

pub(super) fn copy_local_dir_recursive(src: &Path, dest: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dest).map_err(|e| e.to_string())?;
    for entry in std::fs::read_dir(src).map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let from = entry.path();
        let to = dest.join(entry.file_name());
        let meta = std::fs::metadata(&from).map_err(|e| e.to_string())?;
        if meta.is_dir() {
            copy_local_dir_recursive(&from, &to)?;
        } else {
            std::fs::copy(&from, &to).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

pub(super) fn remote_drop_destination(
    client: &SftpClient,
    dir: &str,
    name: &str,
    conflict: &str,
) -> Result<Option<String>, String> {
    let candidate = join_remote(dir, name);
    if client.entry_info(&candidate).is_err() {
        return Ok(Some(candidate));
    }
    match conflict {
        "skip" => Ok(None),
        "overwrite" => {
            if client.remove(&candidate, true).is_err() {
                let _ = client.remove(&candidate, false);
            }
            Ok(Some(candidate))
        }
        _ => {
            let (stem, ext) = split_stem_ext(name);
            for index in 1..10_000u32 {
                let next = join_remote(dir, &format!("{stem} ({index}){ext}"));
                if client.entry_info(&next).is_err() {
                    return Ok(Some(next));
                }
            }
            Ok(Some(candidate))
        }
    }
}

pub(super) fn refresh_file_panes(fm: &mut FileManagerSession) -> bool {
    let mut changed = false;
    if let Some(remote) = fm.remote.as_mut() {
        if remote
            .client
            .connection_error()
            .is_some_and(|_| remote.loading)
        {
            remote.loading = false;
            remote.error = remote.client.connection_error();
            changed = true;
        } else if remote.client.is_connected() {
            if remote.needs_home {
                if let Some(rx) = remote.home_pending.take() {
                    match rx.try_recv() {
                        Ok(Ok(home)) => {
                            remote.cwd = home.clone();
                            remote.path_edit = home;
                            remote.needs_home = false;
                            remote.loading = true;
                            remote.error = None;
                            changed = true;
                        }
                        Ok(Err(e)) => {
                            remote.error = Some(e);
                            remote.needs_home = false;
                            remote.loading = true;
                            changed = true;
                        }
                        Err(std::sync::mpsc::TryRecvError::Empty) => {
                            remote.home_pending = Some(rx);
                        }
                        Err(std::sync::mpsc::TryRecvError::Disconnected) => {
                            remote.needs_home = false;
                            remote.loading = false;
                            remote.error = Some("SFTP home request disconnected".into());
                            changed = true;
                        }
                    }
                } else if let Ok(rx) = remote.client.begin_home_dir() {
                    remote.home_pending = Some(rx);
                } else {
                    remote.needs_home = false;
                    remote.cwd = "/".to_string();
                    remote.path_edit = "/".to_string();
                    remote.loading = true;
                    changed = true;
                }
            }
            if remote.loading && !remote.needs_home {
                let target = remote
                    .pending_navigate
                    .clone()
                    .unwrap_or_else(|| remote.cwd.clone());
                let matching_pending = remote
                    .list_pending
                    .as_ref()
                    .is_some_and(|(path, _)| path == &target);
                if !matching_pending {
                    remote.list_pending = None;
                    if let Ok(rx) = remote.client.begin_list_dir(&target) {
                        remote.list_pending = Some((target.clone(), rx));
                    } else {
                        remote.pending_navigate = None;
                        remote.loading = false;
                        remote.error = Some("SFTP thread stopped".into());
                        changed = true;
                    }
                }
                if let Some((path, rx)) = remote.list_pending.take() {
                    match rx.try_recv() {
                        Ok(Ok(entries)) => {
                            let pending = remote.pending_navigate.as_deref() == Some(path.as_str());
                            if pending {
                                remote.cwd = path.clone();
                                remote.pending_navigate = None;
                                remote.sync_path_edit_from_cwd();
                            }
                            if pending || path == remote.cwd {
                                remote.apply_listing(entries);
                                remote.error = None;
                                remote.loading = false;
                                if let Ok(disk_rx) = remote.client.begin_disk_usage(&remote.cwd) {
                                    remote.disk_pending = Some((path, disk_rx));
                                }
                            }
                            changed = true;
                        }
                        Ok(Err(e)) => {
                            if remote.pending_navigate.as_deref() == Some(path.as_str()) {
                                // Failed navigation stays in the current directory.
                                remote.pending_navigate = None;
                                remote.loading = false;
                                remote.error = Some(e);
                            } else if path == remote.cwd {
                                remote.error = Some(e);
                                remote.loading = false;
                            }
                            changed = true;
                        }
                        Err(std::sync::mpsc::TryRecvError::Empty) => {
                            remote.list_pending = Some((path, rx));
                        }
                        Err(std::sync::mpsc::TryRecvError::Disconnected) => {
                            if remote.pending_navigate.as_deref() == Some(path.as_str()) {
                                remote.pending_navigate = None;
                            }
                            remote.error = Some("SFTP list request disconnected".into());
                            remote.loading = false;
                            changed = true;
                        }
                    }
                }
            }
            if let Some((path, rx)) = remote.disk_pending.take() {
                match rx.try_recv() {
                    Ok(Ok((total, avail))) => {
                        if path == remote.cwd {
                            remote.storage_total = total;
                            remote.storage_avail = avail;
                            changed = true;
                        }
                    }
                    Ok(Err(_)) => {}
                    Err(std::sync::mpsc::TryRecvError::Empty) => {
                        remote.disk_pending = Some((path, rx));
                    }
                    Err(std::sync::mpsc::TryRecvError::Disconnected) => {}
                }
            }
        }
    }
    if let Some(left) = fm.left_local.as_mut() {
        maybe_auto_refresh_local_pane(left);
        changed = refresh_local_pane(left) || changed;
    }
    maybe_auto_refresh_local_pane(&mut fm.right);
    changed = refresh_local_pane(&mut fm.right) || changed;
    changed
}

/// Navigate a local pane only when the target directory is listable; on error
/// the previous directory and entries remain untouched.
pub(super) fn navigate_local_pane(pane: &mut FilePaneState, path: PathBuf) -> Result<(), String> {
    let entries = local_fs::list_dir(&path)?;
    pane.cwd = path;
    pane.apply_listing(entries);
    pane.error = None;
    pane.loading = false;
    pane.dir_mtime = std::fs::metadata(&pane.cwd).and_then(|m| m.modified()).ok();
    pane.last_poll = Some(Instant::now());
    match entry_info::local_disk_usage(&pane.cwd) {
        Some((total, avail)) => {
            pane.storage_total = total;
            pane.storage_avail = avail;
        }
        None => {
            pane.storage_total = 0;
            pane.storage_avail = 0;
        }
    }
    Ok(())
}

pub(super) fn refresh_local_pane(pane: &mut FilePaneState) -> bool {
    if !pane.loading {
        return false;
    }
    pane.loading = false;
    match local_fs::list_dir(&pane.cwd) {
        Ok(entries) => {
            pane.apply_listing(entries);
            pane.error = None;
        }
        Err(e) => pane.error = Some(e),
    }
    pane.dir_mtime = std::fs::metadata(&pane.cwd).and_then(|m| m.modified()).ok();
    pane.last_poll = Some(Instant::now());
    match entry_info::local_disk_usage(&pane.cwd) {
        Some((total, avail)) => {
            pane.storage_total = total;
            pane.storage_avail = avail;
        }
        None => {
            pane.storage_total = 0;
            pane.storage_avail = 0;
        }
    }
    true
}

/// Cheap directory change detection so external file creation/removal in a
/// local pane refreshes automatically without polling directory contents every
/// animation tick.
pub(super) fn maybe_auto_refresh_local_pane(pane: &mut FilePaneState) {
    if pane.loading {
        return;
    }
    let now = Instant::now();
    if pane
        .last_poll
        .is_some_and(|last| now.duration_since(last) < std::time::Duration::from_millis(400))
    {
        return;
    }
    pane.last_poll = Some(now);
    let current = std::fs::metadata(&pane.cwd).and_then(|m| m.modified()).ok();
    match (pane.dir_mtime, current) {
        (Some(previous), Some(next)) if previous != next => pane.loading = true,
        (Some(_), None) => pane.loading = true,
        (None, Some(next)) => {
            pane.dir_mtime = Some(next);
            pane.loading = true;
        }
        _ => {}
    }
}

pub(super) fn pane_kind(pane: &str) -> Option<FileActivePane> {
    match pane {
        "remote" => Some(FileActivePane::Remote),
        "left" => Some(FileActivePane::LeftLocal),
        "right" => Some(FileActivePane::Right),
        _ => None,
    }
}

pub(super) fn pane_name(pane: FileActivePane) -> &'static str {
    match pane {
        FileActivePane::Remote => "remote",
        FileActivePane::LeftLocal => "left",
        FileActivePane::Right => "right",
    }
}

pub(super) fn build_file_frame(fm: &FileManagerSession) -> FileManagerFrame {
    let mut panes = Vec::new();
    if let Some(remote) = fm.remote.as_ref() {
        panes.push(file_pane_data(
            "remote",
            &remote.cwd,
            &remote.entries,
            remote.error.as_deref(),
            remote.loading,
            &remote.sort_key,
            remote.sort_asc,
            &remote.filter,
            remote.show_hidden,
            remote.storage_total,
            remote.storage_avail,
        ));
    }
    if let Some(left) = fm.left_local.as_ref() {
        panes.push(local_pane_data("left", left));
    }
    panes.push(local_pane_data("right", &fm.right));

    let transfer_snap = fm.transfer.read_ui();
    FileManagerFrame {
        session_id: fm.id.clone(),
        title: fm.title.clone(),
        mode: match fm.mode {
            FileManagerMode::SshSftp => "ssh_sftp",
            FileManagerMode::LocalDual => "local_dual",
        }
        .into(),
        panes,
        active_pane: pane_name(fm.active_pane).into(),
        clipboard_count: fm
            .clipboard
            .as_ref()
            .map(|c| c.paths.len() as u32)
            .unwrap_or(0),
        clipboard_cut: fm
            .clipboard
            .as_ref()
            .map(|c| c.mode == FileClipboardMode::Cut)
            .unwrap_or(false),
        clipboard_from_remote: fm
            .clipboard
            .as_ref()
            .map(|c| c.from_remote)
            .unwrap_or(false),
        status: fm.status.clone(),
        transfer: TransferData {
            active: transfer_snap.active,
            progress: transfer_snap.progress as f64,
            label: transfer_snap.label,
            status_message: transfer_snap.status_message,
            failed: transfer_snap.failed,
            cancelled: transfer_snap.cancelled,
            queued: fm.transfer.queue.len() as u32,
            pending_files: transfer_snap.pending_files,
            files: transfer_snap
                .files
                .iter()
                .map(|file| super::super::types::TransferFileData {
                    name: file.name.clone(),
                    state: file.state.clone(),
                    progress: file.progress as f64,
                    bytes_done: file.bytes_done,
                    total_bytes: file.total_bytes,
                })
                .collect(),
            tasks: fm
                .transfer
                .task_entries()
                .into_iter()
                .map(|task| TransferTaskData {
                    id: task.id,
                    label: task.label,
                    state: task.state.as_str().into(),
                    progress: task.progress as f64,
                    message: task.message,
                })
                .collect(),
        },
    }
}

pub(super) fn local_pane_data(name: &str, pane: &FilePaneState) -> FilePaneData {
    file_pane_data(
        name,
        &pane.cwd.display().to_string(),
        &pane.entries,
        pane.error.as_deref(),
        pane.loading,
        &pane.sort_key,
        pane.sort_asc,
        &pane.filter,
        pane.show_hidden,
        pane.storage_total,
        pane.storage_avail,
    )
}

#[allow(clippy::too_many_arguments)]
pub(super) fn file_pane_data(
    name: &str,
    cwd: &str,
    entries: &[rsterm_fs::FileEntry],
    error: Option<&str>,
    loading: bool,
    sort_key: &rsterm_session_core::FileSortKey,
    sort_asc: bool,
    filter: &str,
    show_hidden: bool,
    storage_total: u64,
    storage_avail: u64,
) -> FilePaneData {
    FilePaneData {
        pane: name.into(),
        cwd: cwd.to_string(),
        entries: entries.iter().map(file_entry_data).collect(),
        error: error.map(str::to_string),
        loading,
        sort_key: match sort_key {
            rsterm_session_core::FileSortKey::Name => "name",
            rsterm_session_core::FileSortKey::Size => "size",
            rsterm_session_core::FileSortKey::Modified => "modified",
        }
        .into(),
        sort_asc,
        filter: filter.to_string(),
        show_hidden,
        exists: true,
        storage_total,
        storage_avail,
    }
}

pub(super) fn entry_info_data(info: entry_info::EntryInfo) -> EntryInfoData {
    EntryInfoData {
        path: info.path,
        name: info.name,
        kind: info.kind,
        size: info.size,
        permissions: info.permissions,
        owner: info.owner,
        group: info.group,
        mode: info.mode,
        can_chmod: info.can_chmod,
        can_chown: info.can_chown,
        modified: info.modified,
    }
}

pub(super) fn file_entry_data(e: &rsterm_fs::FileEntry) -> FileEntryData {
    file_entry_data_named(&e.name, e)
}

pub(super) fn file_entry_data_named(name: &str, e: &rsterm_fs::FileEntry) -> FileEntryData {
    FileEntryData {
        name: name.to_string(),
        is_dir: e.is_dir,
        is_symlink: e.is_symlink,
        size: e.size,
        modified: e.modified.and_then(|t| {
            t.duration_since(std::time::UNIX_EPOCH)
                .ok()
                .map(|d| d.as_secs() as i64)
        }),
        permissions: e.permissions.clone(),
        owner: e.owner.clone(),
        group: e.group.clone(),
    }
}

pub(super) fn split_path_input(input: &str, cwd: &str, remote: bool) -> (String, String) {
    let raw = input.trim();
    if raw.is_empty() {
        return (cwd.to_string(), String::new());
    }
    let ends_sep = raw.ends_with('/') || raw.ends_with('\\');
    if remote {
        let full = if raw.starts_with('/') {
            raw.to_string()
        } else {
            join_remote(cwd, raw)
        };
        let trimmed = full.trim_end_matches('/');
        if ends_sep {
            let parent = if trimmed.is_empty() { "/" } else { trimmed };
            return (parent.to_string(), String::new());
        }
        match trimmed.rsplit_once('/') {
            Some((parent, name)) => {
                let parent = if parent.is_empty() { "/" } else { parent };
                (parent.to_string(), name.to_string())
            }
            None => ("/".to_string(), trimmed.to_string()),
        }
    } else {
        let expanded = expand_local_home(raw);
        let path = Path::new(&expanded);
        let absolute = if path.is_absolute() {
            path.to_path_buf()
        } else {
            Path::new(cwd).join(path)
        };
        if ends_sep {
            return (absolute.display().to_string(), String::new());
        }
        match (absolute.parent(), absolute.file_name()) {
            (Some(parent), Some(name)) => (
                parent.display().to_string(),
                name.to_string_lossy().into_owned(),
            ),
            _ => (cwd.to_string(), String::new()),
        }
    }
}

pub(super) fn expand_local_home(raw: &str) -> String {
    if raw == "~" {
        return rsterm_fs::home_dir().display().to_string();
    }
    if let Some(rest) = raw.strip_prefix("~/") {
        return rsterm_fs::home_dir().join(rest).display().to_string();
    }
    raw.to_string()
}

pub(super) fn walk_local_search(
    root: &Path,
    dir: &Path,
    filter: &rsterm_session_core::ListingFilter,
    recursive: bool,
    cancel: &Arc<std::sync::atomic::AtomicBool>,
    out: &mut Vec<FileSearchResultData>,
    depth: usize,
) {
    if depth > 8 || out.len() >= 2000 || cancel.load(std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let Ok(entries) = local_fs::list_dir(dir) else {
        return;
    };
    for entry in entries {
        if cancel.load(std::sync::atomic::Ordering::Relaxed) {
            return;
        }
        if !filter.show_hidden && entry.name.starts_with('.') {
            continue;
        }
        let path = local_fs::join_path(dir, &entry.name);
        let relative = path
            .strip_prefix(root)
            .unwrap_or(&path)
            .to_string_lossy()
            .into_owned();
        if rsterm_session_core::name_matches(&entry.name, filter) {
            let parent_path = path
                .parent()
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_default();
            if !entry.is_dir || depth < 8 {
                out.push(FileSearchResultData {
                    name: entry.name.clone(),
                    relative_path: relative.clone(),
                    path: path.to_string_lossy().into_owned(),
                    parent_path,
                    is_dir: entry.is_dir,
                    size: entry.size,
                    modified: entry
                        .modified
                        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                        .map(|d| d.as_secs() as i64),
                });
            }
            if out.len() >= 2000 {
                return;
            }
        }
        if entry.is_dir && recursive {
            walk_local_search(root, &path, filter, true, cancel, out, depth + 1);
        }
    }
}

pub(super) fn walk_remote_search(
    client: &SftpClient,
    root: &str,
    dir: &str,
    filter: &rsterm_session_core::ListingFilter,
    recursive: bool,
    cancel: &Arc<std::sync::atomic::AtomicBool>,
    out: &mut Vec<FileSearchResultData>,
    depth: usize,
) {
    if depth > 6 || out.len() >= 1000 || cancel.load(std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let Ok(entries) = client.list_dir(dir) else {
        return;
    };
    for entry in entries {
        if cancel.load(std::sync::atomic::Ordering::Relaxed) {
            return;
        }
        if !filter.show_hidden && entry.name.starts_with('.') {
            continue;
        }
        let path = join_remote(dir, &entry.name);
        if rsterm_session_core::name_matches(&entry.name, filter) {
            let relative = path
                .strip_prefix(root)
                .unwrap_or(&path)
                .trim_start_matches('/')
                .to_string();
            let parent_path = path
                .rsplit_once('/')
                .map(|(parent, _)| {
                    if parent.is_empty() {
                        "/".to_string()
                    } else {
                        parent.to_string()
                    }
                })
                .unwrap_or_else(|| root.to_string());
            out.push(FileSearchResultData {
                name: entry.name.clone(),
                relative_path: relative,
                path: path.clone(),
                parent_path,
                is_dir: entry.is_dir,
                size: entry.size,
                modified: entry
                    .modified
                    .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|d| d.as_secs() as i64),
            });
            if out.len() >= 1000 {
                return;
            }
        }
        if entry.is_dir && recursive {
            walk_remote_search(client, root, &path, filter, true, cancel, out, depth + 1);
        }
    }
}

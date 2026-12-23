//! 文件传输 — 后台线程执行文件复制/移动/上传/下载操作。
//!
//! 支持本地到本地、本地到远程、远程到本地的文件传输，
//! 使用 `ByteProgress` 跟踪进度并在 UI 中显示。

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;

use rsterm_fs::TransferSnapshot;
use rsterm_fs::local;
use rsterm_fs::sftp::{SftpClient, join_remote};
use rsterm_fs::transfer_progress::ByteProgress;

use crate::file_manager::{
    ConflictPolicy, FileClipboard, FileClipboardMode, FileManagerSession, FileTransferState,
    PasteTarget, TransferJob, TransferTaskEntry, TransferTaskState,
};

const MAX_TASK_HISTORY: usize = 60;

fn lock_snapshot(snapshot: &Mutex<TransferSnapshot>) -> MutexGuard<'_, TransferSnapshot> {
    snapshot
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

impl FileTransferState {
    pub fn is_active(&self) -> bool {
        lock_snapshot(&self.snapshot).active
    }

    pub fn read_ui(&self) -> TransferSnapshot {
        lock_snapshot(&self.snapshot).clone()
    }

    pub fn request_cancel(&self) {
        self.cancel.store(true, Ordering::Relaxed);
    }

    pub fn clear_queue(&mut self) {
        self.queue.clear();
        self.last_failed = None;
        let active_id = self.current.as_ref().map(|j| j.id);
        self.tasks
            .retain(|t| Some(t.id) == active_id && t.state == TransferTaskState::Running);
    }

    pub fn remove_queued(&mut self, id: u64) {
        self.queue.retain(|j| j.id != id);
        self.tasks.retain(|t| t.id != id);
    }

    pub fn retry_last_failed(&mut self) {
        if let Some(job) = self.last_failed.take() {
            if let Some(task) = self.tasks.iter_mut().rev().find(|t| t.id == job.id) {
                task.state = TransferTaskState::Queued;
                task.progress = 0.0;
                task.message = None;
            }
            self.enqueue_job(job);
        }
    }

    /// Enqueue a paste; starts immediately if idle.
    pub fn start_paste(
        &mut self,
        target: PasteTarget,
        clip: FileClipboard,
        dest_local: Option<PathBuf>,
        remote_cwd: Option<String>,
        remote_client: Option<Arc<SftpClient>>,
        conflict: ConflictPolicy,
    ) {
        let label = job_label(&clip, target);
        let id = self.next_id;
        self.next_id = self.next_id.wrapping_add(1).max(1);
        let job = TransferJob {
            id,
            label: label.clone(),
            target,
            clip,
            dest_local,
            remote_cwd,
            remote_client,
            conflict,
        };
        self.tasks.push(TransferTaskEntry {
            id,
            label,
            state: TransferTaskState::Queued,
            progress: 0.0,
            message: None,
        });
        if self.tasks.len() > MAX_TASK_HISTORY {
            let remove = self.tasks.len() - MAX_TASK_HISTORY;
            self.tasks.drain(0..remove);
        }
        self.enqueue_job(job);
    }

    fn enqueue_job(&mut self, job: TransferJob) {
        if self.is_active() || self.join.is_some() {
            self.queue.push_back(job);
            return;
        }
        self.start_job(job);
    }

    fn start_job(&mut self, job: TransferJob) {
        self.last_failed = None;
        self.cancel.store(false, Ordering::Relaxed);
        {
            let mut snap = lock_snapshot(&self.snapshot);
            *snap = TransferSnapshot {
                active: true,
                progress: 0.0,
                label: job.label.clone(),
                ..Default::default()
            };
        }
        if let Some(task) = self.tasks.iter_mut().rev().find(|t| t.id == job.id) {
            task.state = TransferTaskState::Running;
            task.progress = 0.0;
            task.message = None;
        }

        let cancel = Arc::clone(&self.cancel);
        let snapshot = Arc::clone(&self.snapshot);
        let target = job.target;
        let clip = job.clip.clone();
        let dest_local = job.dest_local.clone();
        let remote_cwd = job.remote_cwd.clone();
        let remote_client = job.remote_client.clone();
        let conflict = job.conflict;
        let job_id = job.id;
        let label = job.label.clone();
        self.current = Some(job);

        let handle = thread::spawn(move || {
            run_paste_job(
                cancel,
                snapshot,
                job_id,
                &label,
                target,
                clip,
                dest_local,
                remote_cwd,
                remote_client,
                conflict,
            );
        });
        self.join = Some(handle);
    }

    /// Whether a transfer is running or queued (callers may keep repainting).
    pub fn is_busy(&self) -> bool {
        self.is_active() || !self.queue.is_empty()
    }

    /// Poll finished job; auto-starts next queued job. Returns done for the finished job.
    ///
    /// UI-framework agnostic: the caller decides whether to schedule a repaint
    /// while [`Self::is_busy`] is true.
    pub fn poll(&mut self) -> Option<TransferDone> {
        let finished = lock_snapshot(&self.snapshot).finished;
        if !finished {
            return None;
        }

        let done = {
            let mut snap = lock_snapshot(&self.snapshot);
            let result = TransferDone {
                status: snap.status_message.take(),
                clear_clipboard: snap.clear_clipboard,
                refresh_remote: snap.refresh_remote,
                refresh_local_right: snap.refresh_local_right,
                refresh_local_left: snap.refresh_local_left,
                failed: snap.failed,
                cancelled: snap.cancelled,
            };
            *snap = TransferSnapshot::default();
            result
        };

        if let Some(handle) = self.join.take() {
            let _ = handle.join();
        }

        let finished_job = self.current.take();
        if let Some(job) = &finished_job
            && let Some(task) = self.tasks.iter_mut().rev().find(|t| t.id == job.id)
        {
            task.state = if done.failed {
                TransferTaskState::Failed
            } else if done.cancelled {
                TransferTaskState::Cancelled
            } else {
                TransferTaskState::Done
            };
            task.progress = if done.cancelled { task.progress } else { 1.0 };
            task.message = done.status.clone();
        }
        if done.failed {
            self.last_failed = finished_job;
        }

        if let Some(next) = self.queue.pop_front() {
            self.start_job(next);
        }

        Some(done)
    }
}

fn job_label(clip: &FileClipboard, target: PasteTarget) -> String {
    let n = clip.paths.len();
    let name = clip
        .paths
        .first()
        .map(|p| file_name_from_path(p))
        .unwrap_or_else(|| "files".into());
    let verb = match target {
        PasteTarget::Remote if !clip.from_remote => "Upload",
        PasteTarget::LocalRight | PasteTarget::LocalLeft if clip.from_remote => "Download",
        _ => match clip.mode {
            FileClipboardMode::Copy => "Copy",
            FileClipboardMode::Cut => "Move",
        },
    };
    if n <= 1 {
        format!("{verb} {name}")
    } else {
        format!("{verb} {name} (+{})", n - 1)
    }
}

/// 传输完成结果。
#[derive(Default)]
pub struct TransferDone {
    /// 状态消息
    pub status: Option<String>,
    /// 是否清除剪贴板
    pub clear_clipboard: bool,
    /// 是否刷新远程面板
    pub refresh_remote: bool,
    /// 是否刷新右侧本地面板
    pub refresh_local_right: bool,
    /// 是否刷新左侧本地面板
    pub refresh_local_left: bool,
    pub failed: bool,
    pub cancelled: bool,
}

#[allow(clippy::too_many_arguments)]
fn run_paste_job(
    cancel: Arc<AtomicBool>,
    snapshot: Arc<Mutex<TransferSnapshot>>,
    _job_id: u64,
    job_label: &str,
    target: PasteTarget,
    clip: FileClipboard,
    dest_local: Option<PathBuf>,
    remote_cwd: Option<String>,
    remote_client: Option<Arc<SftpClient>>,
    conflict: ConflictPolicy,
) {
    if cancelled(&cancel) {
        finish_cancelled(&snapshot, vec![]);
        return;
    }

    let (total_bytes, plan) = match collect_transfer_plan(&clip, remote_client.as_ref()) {
        Ok((n, plan)) => (n.max(1), plan),
        Err(e) => {
            finish_error(&snapshot, e);
            return;
        }
    };

    let progress = ByteProgress::new(cancel.clone(), snapshot.clone(), total_bytes);
    progress.set_plan(&plan);
    let mut errors = Vec::new();

    match target {
        PasteTarget::LocalRight | PasteTarget::LocalLeft => {
            let Some(dest_dir) = dest_local else {
                finish_error(&snapshot, "No destination folder".into());
                return;
            };
            if clip.from_remote {
                let Some(client) = remote_client else {
                    finish_error(&snapshot, "No remote connection".into());
                    return;
                };
                for remote_path in &clip.paths {
                    if cancelled(&cancel) {
                        finish_cancelled(&snapshot, errors);
                        return;
                    }
                    let name = file_name_from_path(remote_path);
                    let dest = match resolve_local_dest(None, &dest_dir, &name, clip.mode, conflict)
                    {
                        Ok(Some(path)) => path,
                        Ok(None) => continue,
                        Err(e) => {
                            errors.push(e);
                            continue;
                        }
                    };
                    let label = format!("Downloading {name}");
                    match client.download_with_progress(
                        remote_path,
                        &dest,
                        Some(progress.clone()),
                        &label,
                    ) {
                        Ok(()) => {
                            if clip.mode == FileClipboardMode::Cut {
                                remove_remote(&client, remote_path);
                            }
                        }
                        Err(e) => errors.push(e),
                    }
                }
            } else {
                for src_str in &clip.paths {
                    if cancelled(&cancel) {
                        finish_cancelled(&snapshot, errors);
                        return;
                    }
                    let src = PathBuf::from(src_str);
                    let name = file_name_from_path(src_str);
                    let dst =
                        match resolve_local_dest(Some(&src), &dest_dir, &name, clip.mode, conflict)
                        {
                            Ok(Some(path)) => path,
                            Ok(None) => continue,
                            Err(e) => {
                                errors.push(e);
                                continue;
                            }
                        };
                    let label = format!("Copying {name}");
                    let r = match clip.mode {
                        FileClipboardMode::Copy => {
                            local::copy_file_with_progress(&src, &dst, Some(&progress), &label)
                        }
                        FileClipboardMode::Cut => {
                            local::move_path_with_progress(&src, &dst, Some(&progress), &label)
                        }
                    };
                    if let Err(e) = r {
                        errors.push(e);
                    }
                }
            }
            finish_ok(
                &snapshot,
                errors,
                true,
                matches!(target, PasteTarget::LocalRight),
                matches!(target, PasteTarget::LocalLeft),
                false,
            );
        }
        PasteTarget::Remote => {
            let Some(cwd) = remote_cwd else {
                finish_error(&snapshot, "No remote folder".into());
                return;
            };
            let Some(client) = remote_client else {
                finish_error(&snapshot, "No remote connection".into());
                return;
            };
            if clip.from_remote {
                for from in &clip.paths {
                    if cancelled(&cancel) {
                        finish_cancelled(&snapshot, errors);
                        return;
                    }
                    let name = file_name_from_path(from);
                    let to = match resolve_remote_dest(
                        &client,
                        &cwd,
                        Some(from),
                        &name,
                        clip.mode,
                        conflict,
                    ) {
                        Ok(Some(path)) => path,
                        Ok(None) => continue,
                        Err(e) => {
                            errors.push(e);
                            continue;
                        }
                    };
                    let label = format!("Moving {name}");
                    let r = match clip.mode {
                        FileClipboardMode::Cut => client.rename(from, &to),
                        FileClipboardMode::Copy => {
                            let tmp_dir = std::env::temp_dir()
                                .join(format!("rsterm-copy-{}", uuid::Uuid::new_v4()));
                            let tmp = tmp_dir.join(&name);
                            let r = client
                                .download_with_progress(from, &tmp, Some(progress.clone()), &label)
                                .and_then(|_| {
                                    upload_local_path(
                                        &client,
                                        &tmp,
                                        &to,
                                        Some(&progress),
                                        &label,
                                        &cancel,
                                    )
                                });
                            let _ = std::fs::remove_dir_all(&tmp_dir);
                            if tmp.is_file() {
                                let _ = std::fs::remove_file(&tmp);
                            }
                            r
                        }
                    };
                    if let Err(e) = r {
                        errors.push(e);
                    }
                }
            } else {
                for src_str in &clip.paths {
                    if cancelled(&cancel) {
                        finish_cancelled(&snapshot, errors);
                        return;
                    }
                    let src = PathBuf::from(src_str);
                    let name = file_name_from_path(src_str);
                    let remote_path = match resolve_remote_dest(
                        &client, &cwd, None, &name, clip.mode, conflict,
                    ) {
                        Ok(Some(path)) => path,
                        Ok(None) => continue,
                        Err(e) => {
                            errors.push(e);
                            continue;
                        }
                    };
                    let label = format!("Uploading {name}");
                    match upload_local_path(
                        &client,
                        &src,
                        &remote_path,
                        Some(&progress),
                        &label,
                        &cancel,
                    ) {
                        Ok(()) => {
                            if clip.mode == FileClipboardMode::Cut {
                                let _ = local::remove_path(&src);
                            }
                        }
                        Err(e) => errors.push(e),
                    }
                }
            }
            finish_ok(&snapshot, errors, true, false, false, true);
        }
    }

    if let Ok(mut s) = snapshot.lock()
        && s.active
        && !s.finished
    {
        // Ensure job label is visible even if no bytes were transferred yet.
        if s.label.is_empty() {
            s.label = job_label.to_string();
        }
    }
}

fn collect_transfer_plan(
    clip: &FileClipboard,
    remote_client: Option<&Arc<SftpClient>>,
) -> Result<(u64, Vec<(String, u64)>), String> {
    let mut plan = Vec::new();
    if clip.from_remote {
        let client = remote_client.ok_or("No remote connection")?;
        for path in &clip.paths {
            collect_remote_plan(client, path, &mut plan)?;
        }
    } else {
        for path in &clip.paths {
            let path = Path::new(path);
            collect_local_plan(path, &mut plan)?;
        }
    }
    let total = plan.iter().map(|(_, size)| *size).sum();
    Ok((total, plan))
}

fn collect_local_plan(path: &Path, out: &mut Vec<(String, u64)>) -> Result<(), String> {
    let meta = std::fs::metadata(path).map_err(|e| e.to_string())?;
    if meta.is_dir() {
        for entry in std::fs::read_dir(path).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            collect_local_plan(&entry.path(), out)?;
        }
    } else {
        let name = path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "file".to_string());
        out.push((name, meta.len()));
    }
    Ok(())
}

fn collect_remote_plan(
    client: &SftpClient,
    path: &str,
    out: &mut Vec<(String, u64)>,
) -> Result<(), String> {
    let info = client.entry_info(path)?;
    if info.kind == "Folder" {
        for entry in client.list_dir(path)? {
            let child = join_remote(path, &entry.name);
            collect_remote_plan(client, &child, out)?;
        }
    } else {
        let name = Path::new(path)
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "file".to_string());
        out.push((name, info.size));
    }
    Ok(())
}

fn file_name_from_path(path: &str) -> String {
    Path::new(path)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "untitled".into())
}

fn cancelled(cancel: &Arc<AtomicBool>) -> bool {
    cancel.load(Ordering::Relaxed)
}

fn same_local_path(a: &Path, b: &Path) -> bool {
    match (a.canonicalize(), b.canonicalize()) {
        (Ok(a), Ok(b)) => a == b,
        _ => a == b,
    }
}

fn split_name_ext(name: &str) -> (String, String) {
    if let Some(dot) = name.rfind('.')
        && dot > 0
        && dot + 1 < name.len()
    {
        return (name[..dot].to_string(), name[dot..].to_string());
    }
    (name.to_string(), String::new())
}

fn unique_local_path(dir: &Path, name: &str) -> PathBuf {
    let (stem, ext) = split_name_ext(name);
    for index in 1..10_000u32 {
        let candidate = dir.join(format!("{stem} ({index}){ext}"));
        if !candidate.exists() {
            return candidate;
        }
    }
    dir.join(format!("{stem} (copy){ext}"))
}

fn remove_local_if_exists(path: &Path) -> Result<(), String> {
    if !path.exists() {
        return Ok(());
    }
    if path.is_dir() {
        std::fs::remove_dir_all(path).map_err(|e| e.to_string())
    } else {
        std::fs::remove_file(path).map_err(|e| e.to_string())
    }
}

fn resolve_local_dest(
    src: Option<&Path>,
    dest_dir: &Path,
    name: &str,
    mode: FileClipboardMode,
    policy: ConflictPolicy,
) -> Result<Option<PathBuf>, String> {
    let candidate = dest_dir.join(name);
    let same = src.is_some_and(|p| same_local_path(p, &candidate));
    if same {
        return match (mode, policy) {
            (FileClipboardMode::Copy, ConflictPolicy::Skip) => Ok(None),
            (FileClipboardMode::Cut, _) => Ok(None),
            (FileClipboardMode::Copy, _) => Ok(Some(unique_local_path(dest_dir, name))),
        };
    }
    if !candidate.exists() {
        return Ok(Some(candidate));
    }
    match policy {
        ConflictPolicy::Skip => Ok(None),
        ConflictPolicy::Rename => Ok(Some(unique_local_path(dest_dir, name))),
        ConflictPolicy::Overwrite => {
            remove_local_if_exists(&candidate)?;
            Ok(Some(candidate))
        }
    }
}

fn remote_exists(client: &SftpClient, path: &str) -> bool {
    client.entry_info(path).is_ok()
}

fn remove_remote(client: &SftpClient, path: &str) {
    if client.remove(path, true).is_err() {
        let _ = client.remove(path, false);
    }
}

fn unique_remote_path(client: &SftpClient, cwd: &str, name: &str) -> String {
    let (stem, ext) = split_name_ext(name);
    for index in 1..10_000u32 {
        let candidate = join_remote(cwd, &format!("{stem} ({index}){ext}"));
        if !remote_exists(client, &candidate) {
            return candidate;
        }
    }
    join_remote(cwd, &format!("{stem} (copy){ext}"))
}

fn resolve_remote_dest(
    client: &SftpClient,
    cwd: &str,
    src: Option<&str>,
    name: &str,
    mode: FileClipboardMode,
    policy: ConflictPolicy,
) -> Result<Option<String>, String> {
    let candidate = join_remote(cwd, name);
    let same = src.is_some_and(|p| p == candidate);
    if same {
        return match (mode, policy) {
            (FileClipboardMode::Copy, ConflictPolicy::Skip) => Ok(None),
            (FileClipboardMode::Cut, _) => Ok(None),
            (FileClipboardMode::Copy, _) => Ok(Some(unique_remote_path(client, cwd, name))),
        };
    }
    if !remote_exists(client, &candidate) {
        return Ok(Some(candidate));
    }
    match policy {
        ConflictPolicy::Skip => Ok(None),
        ConflictPolicy::Rename => Ok(Some(unique_remote_path(client, cwd, name))),
        ConflictPolicy::Overwrite => {
            remove_remote(client, &candidate);
            Ok(Some(candidate))
        }
    }
}

fn upload_local_path(
    client: &SftpClient,
    src: &Path,
    remote: &str,
    progress: Option<&Arc<ByteProgress>>,
    label: &str,
    cancel: &Arc<AtomicBool>,
) -> Result<(), String> {
    if cancelled(cancel) {
        return Err("Transfer stopped".into());
    }
    if src.is_dir() {
        if let Err(e) = client.mkdir(remote)
            && !remote_exists(client, remote)
        {
            return Err(e);
        }
        let read = std::fs::read_dir(src).map_err(|e| e.to_string())?;
        for entry in read {
            if cancelled(cancel) {
                return Err("Transfer stopped".into());
            }
            let entry = entry.map_err(|e| e.to_string())?;
            let name = entry.file_name().to_string_lossy().into_owned();
            let child_src = src.join(&name);
            let child_remote = join_remote(remote, &name);
            let child_label = format!("Uploading {name}");
            upload_local_path(
                client,
                &child_src,
                &child_remote,
                progress,
                &child_label,
                cancel,
            )?;
        }
        Ok(())
    } else {
        client.upload_with_progress(src, remote, progress.map(Arc::clone), label)
    }
}

fn finish_ok(
    snapshot: &Arc<Mutex<TransferSnapshot>>,
    errors: Vec<String>,
    clear_clipboard: bool,
    refresh_local_right: bool,
    refresh_local_left: bool,
    refresh_remote: bool,
) {
    let (msg, clear, failed) = if errors.is_empty() {
        ("Transfer complete".into(), clear_clipboard, false)
    } else {
        (errors.join("; "), false, true)
    };
    if let Ok(mut s) = snapshot.lock() {
        s.active = false;
        s.progress = 1.0;
        s.finished = true;
        s.status_message = Some(msg);
        s.clear_clipboard = clear;
        s.refresh_local_right = refresh_local_right;
        s.refresh_local_left = refresh_local_left;
        s.refresh_remote = refresh_remote;
        s.failed = failed;
        s.cancelled = false;
        let final_state = if failed { "failed" } else { "done" };
        for file in &mut s.files {
            if file.state == "queued" || file.state == "running" {
                file.state = final_state.to_string();
                if !failed {
                    file.progress = 1.0;
                    file.bytes_done = file.total_bytes;
                }
            }
        }
        s.pending_files = 0;
    }
}

fn finish_cancelled(snapshot: &Arc<Mutex<TransferSnapshot>>, errors: Vec<String>) {
    let mut msg = "Transfer stopped".to_string();
    if !errors.is_empty() {
        msg = format!("{msg}: {}", errors.join("; "));
    }
    if let Ok(mut s) = snapshot.lock() {
        s.active = false;
        s.finished = true;
        s.status_message = Some(msg);
        s.failed = false;
        s.cancelled = true;
        for file in &mut s.files {
            if file.state == "queued" || file.state == "running" {
                file.state = "cancelled".to_string();
            }
        }
        s.pending_files = 0;
    }
}

fn finish_error(snapshot: &Arc<Mutex<TransferSnapshot>>, msg: String) {
    if let Ok(mut s) = snapshot.lock() {
        s.active = false;
        s.finished = true;
        s.status_message = Some(msg);
        s.failed = true;
        s.cancelled = false;
        for file in &mut s.files {
            if file.state == "queued" || file.state == "running" {
                file.state = "failed".to_string();
            }
        }
        s.pending_files = 0;
    }
}

/// 应用传输完成结果：刷新面板、清除剪贴板、更新状态。
pub fn apply_transfer_done(session: &mut FileManagerSession, done: TransferDone) {
    if let Some(msg) = done.status {
        session.status = Some(msg);
    }
    if done.clear_clipboard {
        session.clipboard = None;
    }
    // A transfer can affect both source and destination panes (for example
    // moving between two local panes or cutting after upload), so refresh every
    // pane instead of only the destination.
    let any_refresh = done.refresh_remote
        || done.refresh_local_right
        || done.refresh_local_left
        || done.clear_clipboard;
    if any_refresh {
        if let Some(remote) = session.remote.as_mut() {
            remote.loading = true;
        }
        if let Some(left) = session.left_local.as_mut() {
            left.loading = true;
        }
        session.right.loading = true;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, SystemTime, UNIX_EPOCH};

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-test-{tag}-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn conflict_policy_parse_defaults_to_rename() {
        assert_eq!(
            ConflictPolicy::parse("overwrite"),
            ConflictPolicy::Overwrite
        );
        assert_eq!(ConflictPolicy::parse("skip"), ConflictPolicy::Skip);
        assert_eq!(ConflictPolicy::parse("unknown"), ConflictPolicy::Rename);
    }

    #[test]
    fn unique_local_path_preserves_extension() {
        let dir = temp_dir("unique");
        std::fs::write(dir.join("a.txt"), b"x").unwrap();
        let next = unique_local_path(&dir, "a.txt");
        assert_eq!(next.file_name().unwrap(), "a (1).txt");
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn local_copy_renames_conflicts_and_tracks_tasks() {
        let dir = temp_dir("copy");
        let src = dir.join("source.txt");
        let dest = dir.join("dest");
        std::fs::create_dir_all(&dest).unwrap();
        std::fs::write(&src, b"hello").unwrap();
        std::fs::write(dest.join("source.txt"), b"old").unwrap();

        let mut state = FileTransferState::default();
        state.start_paste(
            PasteTarget::LocalRight,
            FileClipboard {
                mode: FileClipboardMode::Copy,
                from_remote: false,
                paths: vec![src.to_string_lossy().into_owned()],
            },
            Some(dest.clone()),
            None,
            None,
            ConflictPolicy::Rename,
        );
        let mut done = None;
        for _ in 0..200 {
            if let Some(result) = state.poll() {
                done = Some(result);
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let result = done.expect("transfer should finish");
        assert!(!result.failed);
        assert_eq!(std::fs::read(dest.join("source.txt")).unwrap(), b"old");
        assert_eq!(
            std::fs::read(dest.join("source (1).txt")).unwrap(),
            b"hello"
        );
        assert_eq!(state.tasks.len(), 1);
        assert_eq!(state.tasks[0].state, TransferTaskState::Done);
        let ui = state.read_ui();
        assert!(!ui.active);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn local_skip_policy_leaves_existing_file() {
        let dir = temp_dir("skip");
        let src = dir.join("source.txt");
        let dest = dir.join("dest");
        std::fs::create_dir_all(&dest).unwrap();
        std::fs::write(&src, b"new").unwrap();
        std::fs::write(dest.join("source.txt"), b"old").unwrap();

        let mut state = FileTransferState::default();
        state.start_paste(
            PasteTarget::LocalRight,
            FileClipboard {
                mode: FileClipboardMode::Copy,
                from_remote: false,
                paths: vec![src.to_string_lossy().into_owned()],
            },
            Some(dest.clone()),
            None,
            None,
            ConflictPolicy::Skip,
        );
        for _ in 0..200 {
            if state.poll().is_some() {
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        assert_eq!(std::fs::read(dest.join("source.txt")).unwrap(), b"old");
        assert!(std::fs::read(dest.join("source (1).txt")).is_err());
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn poisoned_transfer_snapshot_lock_recovers() {
        let mut state = FileTransferState::default();
        let snapshot = Arc::clone(&state.snapshot);
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _guard = snapshot.lock().unwrap();
            panic!("poison transfer snapshot");
        }));
        assert!(!state.is_active());
        assert!(!state.read_ui().active);
        assert!(state.poll().is_none());
    }

    #[test]
    fn cancelled_job_marks_snapshot_cancelled_without_copying() {
        let dir = temp_dir("cancel");
        let src = dir.join("source.txt");
        let dest = dir.join("dest");
        std::fs::create_dir_all(&dest).unwrap();
        std::fs::write(&src, b"payload").unwrap();
        let cancel = Arc::new(AtomicBool::new(true));
        let snapshot = Arc::new(Mutex::new(TransferSnapshot::default()));
        run_paste_job(
            cancel,
            Arc::clone(&snapshot),
            1,
            "Copy source.txt",
            PasteTarget::LocalRight,
            FileClipboard {
                mode: FileClipboardMode::Copy,
                from_remote: false,
                paths: vec![src.to_string_lossy().into_owned()],
            },
            Some(dest.clone()),
            None,
            None,
            ConflictPolicy::Rename,
        );
        let snap = snapshot.lock().unwrap();
        assert!(snap.cancelled);
        assert!(!snap.failed);
        assert!(!snap.active);
        assert!(!dest.join("source.txt").exists());
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn local_cut_moves_source_and_overwrite_replaces_destination() {
        let dir = temp_dir("cut");
        let src = dir.join("source.txt");
        let dest = dir.join("dest");
        std::fs::create_dir_all(&dest).unwrap();
        std::fs::write(&src, b"new").unwrap();
        std::fs::write(dest.join("source.txt"), b"old").unwrap();

        let mut state = FileTransferState::default();
        state.start_paste(
            PasteTarget::LocalRight,
            FileClipboard {
                mode: FileClipboardMode::Cut,
                from_remote: false,
                paths: vec![src.to_string_lossy().into_owned()],
            },
            Some(dest.clone()),
            None,
            None,
            ConflictPolicy::Overwrite,
        );
        let mut done = None;
        for _ in 0..200 {
            if let Some(result) = state.poll() {
                done = Some(result);
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let result = done.expect("transfer should finish");
        assert!(!result.failed);
        assert!(!src.exists());
        assert_eq!(std::fs::read(dest.join("source.txt")).unwrap(), b"new");
        let _ = std::fs::remove_dir_all(dir);
    }
}

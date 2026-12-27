//! Background transfer execution: local/SFTP copies, conflict handling and progress.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use rsterm_fs::TransferSnapshot;
use rsterm_fs::local;
use rsterm_fs::sftp::{SftpClient, join_remote};
use rsterm_fs::transfer_progress::ByteProgress;

use crate::file_manager::{ConflictPolicy, FileClipboard, FileClipboardMode, PasteTarget};

type ResumeMap = Arc<Mutex<HashMap<String, String>>>;

const PARALLEL_TRANSFERS: usize = 4;

fn push_error(errors: &Mutex<Vec<String>>, error: String) {
    errors
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .push(error);
}

fn take_errors(errors: &Mutex<Vec<String>>) -> Vec<String> {
    std::mem::take(
        &mut *errors
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner),
    )
}

fn create_private_temp_dir(dir: &Path) -> Result<(), String> {
    let mut builder = std::fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(dir).map_err(|e| e.to_string())
}

fn resume_lookup(map: &ResumeMap, key: &str) -> Option<String> {
    map.lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .get(key)
        .cloned()
}

fn resume_remember(map: &ResumeMap, key: &str, destination: &str) {
    map.lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .insert(key.to_string(), destination.to_string());
}

fn for_each_parallel<T: Send>(items: Vec<T>, limit: usize, task: impl Fn(T) + Sync) {
    if items.is_empty() {
        return;
    }
    let workers = limit.max(1).min(items.len());
    let queue = Mutex::new(items.into_iter());
    std::thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| {
                loop {
                    let item = {
                        let mut guard = queue
                            .lock()
                            .unwrap_or_else(std::sync::PoisonError::into_inner);
                        guard.next()
                    };
                    let Some(item) = item else {
                        break;
                    };
                    task(item);
                }
            });
        }
    });
}

#[allow(clippy::too_many_arguments)]
pub(super) fn run_paste_job(
    cancel: Arc<AtomicBool>,
    snapshot: Arc<Mutex<TransferSnapshot>>,
    job_id: u64,
    job_label: &str,
    target: PasteTarget,
    clip: FileClipboard,
    dest_local: Option<PathBuf>,
    remote_cwd: Option<String>,
    remote_client: Option<Arc<SftpClient>>,
    conflict: ConflictPolicy,
    resume_targets: ResumeMap,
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
    let errors = Mutex::new(Vec::new());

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
                let mode = clip.mode;
                let dest_dir = dest_dir.clone();
                let items = clip.paths.clone();
                for_each_parallel(items, PARALLEL_TRANSFERS, |remote_path| {
                    if cancelled(&cancel) {
                        return;
                    }
                    let name = file_name_from_path(&remote_path);
                    let dest = if let Some(cached) = resume_lookup(&resume_targets, &remote_path) {
                        PathBuf::from(cached)
                    } else {
                        match resolve_local_dest(None, &dest_dir, &name, mode, conflict) {
                            Ok(Some(path)) => {
                                resume_remember(
                                    &resume_targets,
                                    &remote_path,
                                    &path.to_string_lossy(),
                                );
                                path
                            }
                            Ok(None) => return,
                            Err(e) => {
                                push_error(&errors, e);
                                return;
                            }
                        }
                    };
                    let label = format!("Downloading {name}");
                    match client.download_with_progress(
                        &remote_path,
                        &dest,
                        Some(Arc::clone(&progress)),
                        &label,
                    ) {
                        Ok(()) => {
                            if mode == FileClipboardMode::Cut {
                                remove_remote(&client, &remote_path);
                            }
                        }
                        Err(e) => push_error(&errors, e),
                    }
                });
                if cancelled(&cancel) {
                    finish_cancelled(&snapshot, take_errors(&errors));
                    return;
                }
            } else {
                for src_str in &clip.paths {
                    if cancelled(&cancel) {
                        finish_cancelled(&snapshot, take_errors(&errors));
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
                                push_error(&errors, e);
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
                        push_error(&errors, e);
                    }
                }
            }
            finish_ok(
                &snapshot,
                take_errors(&errors),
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
                let items: Vec<(usize, String)> = clip.paths.iter().cloned().enumerate().collect();
                let mode = clip.mode;
                let cwd = cwd.clone();
                for_each_parallel(items, PARALLEL_TRANSFERS, |(index, from)| {
                    if cancelled(&cancel) {
                        return;
                    }
                    let name = file_name_from_path(&from);
                    let to = if let Some(cached) = resume_lookup(&resume_targets, &from) {
                        cached
                    } else {
                        match resolve_remote_dest(&client, &cwd, Some(&from), &name, mode, conflict)
                        {
                            Ok(Some(path)) => {
                                resume_remember(&resume_targets, &from, &path);
                                path
                            }
                            Ok(None) => return,
                            Err(e) => {
                                push_error(&errors, e);
                                return;
                            }
                        }
                    };
                    let r = match mode {
                        FileClipboardMode::Cut => client.rename(&from, &to),
                        FileClipboardMode::Copy => {
                            let tmp_dir = std::env::temp_dir().join(format!(
                                "rsterm-copy-job-{job_id}-{index}-{}",
                                uuid::Uuid::new_v4().simple()
                            ));
                            let tmp = tmp_dir.join(&name);
                            create_private_temp_dir(&tmp_dir).and_then(|()| {
                                let label = format!("Downloading {name}");
                                let result = client
                                    .download_with_progress(
                                        &from,
                                        &tmp,
                                        Some(Arc::clone(&progress)),
                                        &label,
                                    )
                                    .and_then(|_| {
                                        upload_local_path(
                                            &client,
                                            &tmp,
                                            &to,
                                            Some(&progress),
                                            &format!("Uploading {name}"),
                                            &cancel,
                                        )
                                    });
                                let _ = std::fs::remove_dir_all(&tmp_dir);
                                result
                            })
                        }
                    };
                    if let Err(e) = r {
                        push_error(&errors, e);
                    }
                });
                if cancelled(&cancel) {
                    finish_cancelled(&snapshot, take_errors(&errors));
                    return;
                }
            } else {
                let mode = clip.mode;
                let cwd = cwd.clone();
                let items = clip.paths.clone();
                for_each_parallel(items, PARALLEL_TRANSFERS, |src_str| {
                    if cancelled(&cancel) {
                        return;
                    }
                    let src = PathBuf::from(&src_str);
                    let name = file_name_from_path(&src_str);
                    let remote_path = if let Some(cached) = resume_lookup(&resume_targets, &src_str)
                    {
                        cached
                    } else {
                        match resolve_remote_dest(&client, &cwd, None, &name, mode, conflict) {
                            Ok(Some(path)) => {
                                resume_remember(&resume_targets, &src_str, &path);
                                path
                            }
                            Ok(None) => return,
                            Err(e) => {
                                push_error(&errors, e);
                                return;
                            }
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
                            if mode == FileClipboardMode::Cut {
                                let _ = local::remove_path(&src);
                            }
                        }
                        Err(e) => push_error(&errors, e),
                    }
                });
                if cancelled(&cancel) {
                    finish_cancelled(&snapshot, take_errors(&errors));
                    return;
                }
            }
            finish_ok(&snapshot, take_errors(&errors), true, false, false, true);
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
    collect_local_plan_inner(path, out, &mut HashSet::new(), 0)
}

fn collect_local_plan_inner(
    path: &Path,
    out: &mut Vec<(String, u64)>,
    visited: &mut HashSet<std::path::PathBuf>,
    depth: usize,
) -> Result<(), String> {
    if depth > 64 {
        return Err("Directory copy exceeded maximum depth".into());
    }
    let meta = std::fs::metadata(path).map_err(|e| e.to_string())?;
    if meta.is_dir() {
        let canonical = path.canonicalize().unwrap_or_else(|_| path.to_path_buf());
        if !visited.insert(canonical) {
            return Err(format!(
                "Directory cycle or repeated symlink target detected at {}",
                path.display()
            ));
        }
        for entry in std::fs::read_dir(path).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            collect_local_plan_inner(&entry.path(), out, visited, depth + 1)?;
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

pub(super) fn file_name_from_path(path: &str) -> String {
    Path::new(path)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "untitled".into())
}

pub(super) fn cancelled(cancel: &Arc<AtomicBool>) -> bool {
    cancel.load(Ordering::Relaxed)
}

fn same_local_path(a: &Path, b: &Path) -> bool {
    match (a.canonicalize(), b.canonicalize()) {
        (Ok(a), Ok(b)) => a == b,
        _ => a == b,
    }
}

pub(super) fn split_name_ext(name: &str) -> (String, String) {
    if let Some(dot) = name.rfind('.')
        && dot > 0
        && dot + 1 < name.len()
    {
        return (name[..dot].to_string(), name[dot..].to_string());
    }
    (name.to_string(), String::new())
}

pub(super) fn unique_local_path(dir: &Path, name: &str) -> PathBuf {
    let (stem, ext) = split_name_ext(name);
    for index in 1..10_000u32 {
        let candidate = dir.join(format!("{stem} ({index}){ext}"));
        if !candidate.exists() {
            return candidate;
        }
    }
    dir.join(format!("{stem} (copy){ext}"))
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
        ConflictPolicy::Overwrite => Ok(Some(candidate)),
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
        ConflictPolicy::Overwrite => Ok(Some(candidate)),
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
    client.upload_with_progress(src, remote, progress.map(Arc::clone), label)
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicUsize;

    #[test]
    fn resume_map_keeps_resolved_destination_across_retries() {
        let map: ResumeMap = Arc::new(Mutex::new(HashMap::new()));
        assert_eq!(resume_lookup(&map, "/remote/a.txt"), None);
        resume_remember(&map, "/remote/a.txt", "/local/a.txt");
        assert_eq!(
            resume_lookup(&map, "/remote/a.txt").as_deref(),
            Some("/local/a.txt")
        );
    }

    #[test]
    fn parallel_helper_visits_every_item_with_bounded_workers() {
        let seen = AtomicUsize::new(0);
        let active = AtomicUsize::new(0);
        let peak = AtomicUsize::new(0);
        for_each_parallel((0..20).collect(), 4, |value| {
            let current = active.fetch_add(1, Ordering::SeqCst) + 1;
            peak.fetch_max(current, Ordering::SeqCst);
            seen.fetch_add(value, Ordering::SeqCst);
            std::thread::sleep(std::time::Duration::from_millis(2));
            active.fetch_sub(1, Ordering::SeqCst);
        });
        assert_eq!(seen.load(Ordering::SeqCst), (0..20).sum::<usize>());
        assert!(peak.load(Ordering::SeqCst) <= 4);
    }
}

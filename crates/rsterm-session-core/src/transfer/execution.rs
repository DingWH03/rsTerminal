//! Background transfer execution: local/SFTP copies, conflict handling and progress.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use rsterm_fs::TransferSnapshot;
use rsterm_fs::local;
use rsterm_fs::sftp::{SftpClient, join_remote};
use rsterm_fs::transfer_progress::ByteProgress;

use crate::file_manager::{ConflictPolicy, FileClipboard, FileClipboardMode, PasteTarget};

pub(super) fn run_paste_job(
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

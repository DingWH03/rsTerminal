//! File-pane refresh, navigation, path handling and transfer destination helpers.
//!
//! Kept independent from DTO projection so both Flutter and headless hosts can
//! reuse the same local/remote pane lifecycle.

use std::path::{Path, PathBuf};
use std::time::Instant;

use rsterm_fs::entry_info;
use rsterm_fs::local as local_fs;
use rsterm_fs::sftp::{SftpClient, join_remote};
use rsterm_session_core::{FileActivePane, FileManagerSession, FilePaneState};

pub fn mark_pane_loading(fm: &mut FileManagerSession, pane: &str) {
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

pub fn local_drop_destination(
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

pub fn copy_local_dir_recursive(src: &Path, dest: &Path) -> Result<(), String> {
    fn copy_dir(
        src: &Path,
        dest: &Path,
        visited: &mut std::collections::HashSet<PathBuf>,
    ) -> Result<(), String> {
        let canonical = std::fs::canonicalize(src).map_err(|e| e.to_string())?;
        if !visited.insert(canonical) {
            return Err("refusing to copy a symbolic link loop".into());
        }
        std::fs::create_dir_all(dest).map_err(|e| e.to_string())?;
        for entry in std::fs::read_dir(src).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            let from = entry.path();
            let to = dest.join(entry.file_name());
            let link_meta = std::fs::symlink_metadata(&from).map_err(|e| e.to_string())?;
            if link_meta.file_type().is_symlink() {
                let target_meta = std::fs::metadata(&from).map_err(|e| e.to_string())?;
                if target_meta.is_dir() {
                    return Err(format!(
                        "refusing to follow symbolic link directory: {}",
                        from.display()
                    ));
                }
                std::fs::copy(&from, &to).map_err(|e| e.to_string())?;
            } else if link_meta.is_dir() {
                copy_dir(&from, &to, visited)?;
            } else {
                std::fs::copy(&from, &to).map_err(|e| e.to_string())?;
            }
        }
        Ok(())
    }

    let mut visited = std::collections::HashSet::new();
    copy_dir(src, dest, &mut visited)
}

pub fn remote_drop_destination(
    client: &SftpClient,
    dir: &str,
    name: &str,
    conflict: &str,
) -> Result<Option<String>, String> {
    rsterm_fs::validate_entry_name(name)?;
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

pub fn refresh_file_panes(fm: &mut FileManagerSession) -> bool {
    let mut changed = false;
    if let Some(remote) = fm.remote.as_mut() {
        remote.client.clear_repaint_pending();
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

/// Result of a blocking local directory listing, computed outside locks.
pub struct LocalPaneListing {
    entries: Vec<rsterm_fs::FileEntry>,
    dir_mtime: Option<std::time::SystemTime>,
    storage: Option<(u64, u64)>,
}

/// Enumerate one local directory and its filesystem usage. Callers must run
/// this off the engine/session locks (and off the Flutter UI isolate).
pub fn list_local_pane(path: &Path) -> Result<LocalPaneListing, String> {
    let entries = local_fs::list_dir(path)?;
    let dir_mtime = std::fs::metadata(path).and_then(|m| m.modified()).ok();
    let storage = entry_info::local_disk_usage(path);
    Ok(LocalPaneListing {
        entries,
        dir_mtime,
        storage,
    })
}

/// Apply a previously computed local listing to a pane. Cheap and lock-safe.
pub fn apply_local_pane_listing(
    pane: &mut FilePaneState,
    path: PathBuf,
    listing: LocalPaneListing,
) {
    pane.cwd = path;
    pane.pending_local = None;
    pane.pending_mtime_probe = None;
    pane.apply_listing(listing.entries);
    pane.error = None;
    pane.loading = false;
    pane.dir_mtime = listing.dir_mtime;
    pane.last_poll = Some(Instant::now());
    match listing.storage {
        Some((total, avail)) => {
            pane.storage_total = total;
            pane.storage_avail = avail;
        }
        None => {
            pane.storage_total = 0;
            pane.storage_avail = 0;
        }
    }
}

pub fn navigate_local_pane(pane: &mut FilePaneState, path: PathBuf) -> Result<(), String> {
    let listing = list_local_pane(&path)?;
    apply_local_pane_listing(pane, path, listing);
    Ok(())
}

pub fn refresh_local_pane(pane: &mut FilePaneState) -> bool {
    let mut changed = false;
    if let Some((path, rx)) = pane.pending_local.take() {
        match rx.try_recv() {
            Ok((listing, mtime, usage)) => {
                if pane.cwd == path {
                    pane.loading = false;
                    match listing {
                        Ok(entries) => {
                            pane.apply_listing(entries);
                            pane.error = None;
                        }
                        Err(e) => pane.error = Some(e),
                    }
                    pane.dir_mtime = mtime;
                    pane.last_poll = Some(Instant::now());
                    if let Some((total, avail)) = usage {
                        pane.storage_total = total;
                        pane.storage_avail = avail;
                    } else {
                        pane.storage_total = 0;
                        pane.storage_avail = 0;
                    }
                    changed = true;
                }
            }
            Err(std::sync::mpsc::TryRecvError::Empty) => {
                pane.pending_local = Some((path, rx));
            }
            Err(std::sync::mpsc::TryRecvError::Disconnected) => {
                if pane.cwd == path {
                    pane.loading = false;
                    pane.error = Some("Local listing thread stopped".into());
                    changed = true;
                }
            }
        }
    }
    if pane.loading && pane.pending_local.is_none() {
        let path = pane.cwd.clone();
        let (tx, rx) = std::sync::mpsc::channel();
        // Keep local directory enumeration and statvfs off the Engine lock.
        std::thread::spawn(move || {
            let listing = local_fs::list_dir(&path);
            let mtime = std::fs::metadata(&path).and_then(|m| m.modified()).ok();
            let usage = if listing.is_ok() {
                entry_info::local_disk_usage(&path)
            } else {
                None
            };
            let _ = tx.send((listing, mtime, usage));
        });
        pane.pending_local = Some((pane.cwd.clone(), rx));
    }
    changed
}

pub fn maybe_auto_refresh_local_pane(pane: &mut FilePaneState) {
    if pane.loading {
        pane.pending_mtime_probe = None;
        return;
    }
    if let Some((path, rx)) = pane.pending_mtime_probe.take() {
        match rx.try_recv() {
            Ok(current) => {
                if path == pane.cwd {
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
            }
            Err(std::sync::mpsc::TryRecvError::Empty) => {
                pane.pending_mtime_probe = Some((path, rx));
                return;
            }
            Err(std::sync::mpsc::TryRecvError::Disconnected) => {}
        }
        if pane.loading {
            return;
        }
    }
    let now = Instant::now();
    if pane
        .last_poll
        .is_some_and(|last| now.duration_since(last) < std::time::Duration::from_millis(400))
    {
        return;
    }
    pane.last_poll = Some(now);
    let cwd = pane.cwd.clone();
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mtime = std::fs::metadata(&cwd).and_then(|m| m.modified()).ok();
        let _ = tx.send(mtime);
    });
    pane.pending_mtime_probe = Some((pane.cwd.clone(), rx));
}

pub fn pane_kind(pane: &str) -> Option<FileActivePane> {
    match pane {
        "remote" => Some(FileActivePane::Remote),
        "left" => Some(FileActivePane::LeftLocal),
        "right" => Some(FileActivePane::Right),
        _ => None,
    }
}

pub fn pane_name(pane: FileActivePane) -> &'static str {
    match pane {
        FileActivePane::Remote => "remote",
        FileActivePane::LeftLocal => "left",
        FileActivePane::Right => "right",
    }
}

fn split_stem_ext(name: &str) -> (String, String) {
    if let Some(dot) = name.rfind('.')
        && dot > 0
        && dot + 1 < name.len()
    {
        return (name[..dot].to_string(), name[dot..].to_string());
    }
    (name.to_string(), String::new())
}

pub fn split_path_input(input: &str, cwd: &str, remote: bool) -> (String, String) {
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

pub fn expand_local_home(raw: &str) -> String {
    if raw == "~" {
        return rsterm_fs::home_dir().display().to_string();
    }
    if let Some(rest) = raw.strip_prefix("~/") {
        return rsterm_fs::home_dir().join(rest).display().to_string();
    }
    raw.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    #[test]
    fn copy_local_dir_rejects_symlink_directory_loops() {
        let root = std::env::temp_dir().join(format!("rsterm-copy-loop-{}", uuid::Uuid::new_v4()));
        let src = root.join("src");
        let dest = root.join("dest");
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("file.txt"), b"hello").unwrap();
        std::os::unix::fs::symlink(&src, src.join("loop")).unwrap();
        let result = copy_local_dir_recursive(&src, &dest);
        let _ = std::fs::remove_dir_all(&root);
        assert!(result.is_err(), "symlink directory loop must be rejected");
    }
}

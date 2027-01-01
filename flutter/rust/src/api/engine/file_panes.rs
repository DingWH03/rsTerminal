//! File pane refresh, DTO projection, path handling and search walkers.

use super::*;
pub(super) use rsterm_engine::file_panes::*;

pub(super) fn build_transfer_data(fm: &FileManagerSession) -> TransferData {
    let transfer_snap = fm.transfer.read_ui();
    TransferData {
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
    }
}

pub(super) fn build_file_frame(fm: &FileManagerSession) -> FileManagerFrame {
    let mut panes = Vec::new();
    if let Some(remote) = fm.remote.as_ref() {
        panes.push(file_pane_data(
            "remote",
            &remote.cwd,
            remote.visible_entries(),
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
        transfer: build_transfer_data(fm),
    }
}

pub(super) fn local_pane_data(name: &str, pane: &FilePaneState) -> FilePaneData {
    file_pane_data(
        name,
        &pane.cwd.display().to_string(),
        pane.visible_entries(),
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
pub(super) fn file_pane_data<'a>(
    name: &str,
    cwd: &str,
    entries: impl IntoIterator<Item = &'a rsterm_fs::FileEntry>,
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
        entries: entries.into_iter().map(file_entry_data).collect(),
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

pub(super) fn walk_local_search(
    root: &Path,
    dir: &Path,
    matcher: &rsterm_session_core::NameMatcher,
    show_hidden: bool,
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
        if !show_hidden && entry.name.starts_with('.') {
            continue;
        }
        let path = local_fs::join_path(dir, &entry.name);
        let relative = path
            .strip_prefix(root)
            .unwrap_or(&path)
            .to_string_lossy()
            .into_owned();
        if matcher.is_match(&entry.name) {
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
            walk_local_search(
                root,
                &path,
                matcher,
                show_hidden,
                true,
                cancel,
                out,
                depth + 1,
            );
        }
    }
}

pub(super) fn walk_remote_search(
    client: &SftpClient,
    root: &str,
    dir: &str,
    matcher: &rsterm_session_core::NameMatcher,
    show_hidden: bool,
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
        if !show_hidden && entry.name.starts_with('.') {
            continue;
        }
        let path = join_remote(dir, &entry.name);
        if matcher.is_match(&entry.name) {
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
            walk_remote_search(
                client,
                root,
                &path,
                matcher,
                show_hidden,
                true,
                cancel,
                out,
                depth + 1,
            );
        }
    }
}

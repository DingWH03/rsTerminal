//! File-manager file open/save flow and paginated text editor operations.

use super::*;

impl Engine {
    /// Open a file: text files return their content for the built-in editor;
    /// other files (and "Open With") launch the local OS handler.
    pub fn files_open(
        &self,
        id: String,
        pane: String,
        name: String,
        with_chooser: bool,
    ) -> FileOpenData {
        let source = {
            let st = self.state.lock_recover();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return file_open_error(&pane, &name, "file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return file_open_error(&pane, &name, &e),
            }
        };
        if !with_chooser {
            match &source {
                FileSource::Local(path) => {
                    let meta = match std::fs::metadata(path) {
                        Ok(m) => m,
                        Err(e) => return file_open_error(&pane, &name, &e.to_string()),
                    };
                    if meta.is_dir() {
                        return file_open_error(&pane, &name, "Not a file");
                    }
                    if meta.len() <= MAX_TEXT_FILE_BYTES
                        && let Ok(Some(content)) = read_local_text(path, meta.len())
                    {
                        let (size, modified) =
                            local_file_meta(path).unwrap_or((meta.len(), String::new()));
                        match register_text_edit(
                            &self.state,
                            &id,
                            &pane,
                            &name,
                            false,
                            path.display().to_string(),
                            None,
                            content,
                            size,
                            modified.clone(),
                        ) {
                            Ok((edit_id, page_count, first_page)) => {
                                return FileOpenData {
                                    kind: "text".into(),
                                    pane,
                                    name,
                                    local_path: path.display().to_string(),
                                    content: first_page,
                                    size,
                                    modified,
                                    remote: false,
                                    edit_id,
                                    page_count,
                                    page_size: TEXT_PAGE_BYTES as u32,
                                    page_revision: 1,
                                    ..Default::default()
                                };
                            }
                            Err(e) => return file_open_error(&pane, &name, &e),
                        }
                    }
                }
                FileSource::Remote(client, remote_path) => {
                    if let Ok((size, modified)) = remote_file_meta(client, remote_path)
                        && size <= MAX_TEXT_FILE_BYTES
                        && let Ok(Some(content)) = read_remote_text(client, remote_path, size)
                    {
                        match register_text_edit(
                            &self.state,
                            &id,
                            &pane,
                            &name,
                            true,
                            remote_path.clone(),
                            Some(Arc::clone(client)),
                            content,
                            size,
                            modified.clone(),
                        ) {
                            Ok((edit_id, page_count, first_page)) => {
                                return FileOpenData {
                                    kind: "text".into(),
                                    pane,
                                    name,
                                    content: first_page,
                                    size,
                                    modified,
                                    remote: true,
                                    edit_id,
                                    page_count,
                                    page_size: TEXT_PAGE_BYTES as u32,
                                    page_revision: 1,
                                    ..Default::default()
                                };
                            }
                            Err(e) => return file_open_error(&pane, &name, &e),
                        }
                    }
                }
            }
        }

        match source {
            FileSource::Local(path) => {
                if let Err(e) = rsterm_platform::open::open_file(&path, with_chooser) {
                    return file_open_error(&pane, &name, &e);
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let baseline = local_file_sig(&path).ok();
                let existing = {
                    let st = self.state.lock_recover();
                    st.sessions.iter().find_map(|s| match s {
                        SessionEntry::Files(f) if f.id == id => f
                            .external_opens
                            .iter()
                            .find(|o| !o.remote && o.local_path == path)
                            .map(|o| o.id.clone()),
                        _ => None,
                    })
                };
                if let Some(id) = existing {
                    return FileOpenData {
                        kind: "external".into(),
                        pane,
                        name,
                        local_path: path.display().to_string(),
                        remote: false,
                        open_id: id,
                        ..Default::default()
                    };
                }
                let mut st = self.state.lock_recover();
                if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
                    fm.external_opens.push(ExternalOpenState {
                        id: open_id.clone(),
                        pane: pane.clone(),
                        name: name.clone(),
                        remote_path: path.display().to_string(),
                        local_path: path.clone(),
                        temp_dir: PathBuf::new(),
                        remote: false,
                        remote_size: 0,
                        remote_modified: String::new(),
                        local_baseline: baseline,
                    });
                }
                FileOpenData {
                    kind: "external".into(),
                    session_id: id.clone(),
                    pane,
                    name,
                    local_path: path.display().to_string(),
                    remote: false,
                    open_id,
                    ..Default::default()
                }
            }
            FileSource::Remote(client, remote_path) => {
                let existing = {
                    let st = self.state.lock_recover();
                    st.sessions.iter().find_map(|s| match s {
                        SessionEntry::Files(f) if f.id == id => f
                            .external_opens
                            .iter()
                            .find(|o| o.pane == pane && o.name == name)
                            .cloned(),
                        _ => None,
                    })
                };
                if let Some(open) = existing {
                    if open.local_path.exists() {
                        if let Err(e) =
                            rsterm_platform::open::open_file(&open.local_path, with_chooser)
                        {
                            return file_open_error(&pane, &name, &e);
                        }
                        return FileOpenData {
                            kind: "external".into(),
                            pane,
                            name,
                            local_path: open.local_path.display().to_string(),
                            remote: true,
                            open_id: open.id,
                            ..Default::default()
                        };
                    }
                    let mut st = self.state.lock_recover();
                    if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
                        fm.external_opens.retain(|o| o.id != open.id);
                    }
                }
                let (remote_size, remote_modified) = match remote_file_meta(&client, &remote_path) {
                    Ok(meta) => meta,
                    Err(e) => return file_open_error(&pane, &name, &e),
                };
                if let Err(e) = check_external_open_size(remote_size) {
                    return file_open_error(&pane, &name, &e);
                }
                let temp_dir = match create_private_temp_dir("rsterm-open-") {
                    Ok(dir) => dir,
                    Err(e) => return file_open_error(&pane, &name, &e),
                };
                let base = name.rsplit(['/', '\\']).next().unwrap_or(&name);
                let local_path = temp_dir.join(base);
                if let Err(e) = client.download(&remote_path, &local_path) {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, &e);
                }
                let local_baseline = local_file_sig(&local_path).ok();
                if let Err(e) = rsterm_platform::open::open_file(&local_path, with_chooser) {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, &e);
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let mut st = self.state.lock_recover();
                let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, "file session not found");
                };
                fm.external_opens.push(ExternalOpenState {
                    id: open_id.clone(),
                    pane: pane.clone(),
                    name: name.clone(),
                    remote_path: remote_path.clone(),
                    local_path: local_path.clone(),
                    temp_dir,
                    remote: true,
                    remote_size,
                    remote_modified: remote_modified.clone(),
                    local_baseline,
                });
                FileOpenData {
                    kind: "external".into(),
                    session_id: id.clone(),
                    pane,
                    name,
                    local_path: local_path.display().to_string(),
                    content: String::new(),
                    size: remote_size,
                    modified: remote_modified,
                    remote: true,
                    open_id,
                    edit_id: String::new(),
                    page_count: 0,
                    page_size: 0,
                    page_revision: 0,
                    message: None,
                }
            }
        }
    }

    /// Save UTF-8 text content with optional conflict detection.
    pub fn files_save_text(
        &self,
        id: String,
        pane: String,
        name: String,
        content: String,
        expected_size: u64,
        expected_modified: String,
        force: bool,
    ) -> FileSaveResultData {
        let source = {
            let st = self.state.lock_recover();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return save_error("file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return save_error(&e),
            }
        };
        let result = match &source {
            FileSource::Local(path) => {
                let current = match local_file_meta(path) {
                    Ok(meta) => meta,
                    Err(e) => return save_error(&e),
                };
                if !force && (current.0 != expected_size || current.1 != expected_modified) {
                    return FileSaveResultData {
                        ok: false,
                        conflict: true,
                        message: Some("file changed".into()),
                        size: current.0,
                        modified: current.1,
                    };
                }
                rsterm_fs::local::write_file_atomic(path, content.as_bytes())
                    .and_then(|()| local_file_meta(path))
            }
            FileSource::Remote(client, remote_path) => {
                let current = match remote_file_meta(client, remote_path) {
                    Ok(meta) => meta,
                    Err(e) => return save_error(&e),
                };
                if !force && (current.0 != expected_size || current.1 != expected_modified) {
                    return FileSaveResultData {
                        ok: false,
                        conflict: true,
                        message: Some("file changed".into()),
                        size: current.0,
                        modified: current.1,
                    };
                }
                client
                    .write_bytes(remote_path, content.as_bytes())
                    .map_err(|e| e.to_string())
                    .and_then(|()| remote_file_meta(client, remote_path))
            }
        };
        match result {
            Ok((size, modified)) => {
                self.refresh_files_pane(&id, &pane);
                FileSaveResultData {
                    ok: true,
                    conflict: false,
                    message: None,
                    size,
                    modified,
                }
            }
            Err(e) => save_error(&e),
        }
    }

    /// Poll locally modified temporary copies of remote external files.
    pub fn files_poll_external(&self, id: String) -> Vec<ExternalOpenData> {
        let mut st = self.state.lock_recover();
        let mut out = Vec::new();
        let mut changed_panes = Vec::new();
        if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
            poll_external_opens(&mut fm.external_opens, &mut out, &mut changed_panes);
            if !changed_panes.is_empty() {
                for pane in &changed_panes {
                    mark_pane_loading(fm, pane);
                }
                fm.revision = fm.revision.wrapping_add(1);
                refresh_file_panes(fm);
            }
        }
        if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            let mut terminal_changed = Vec::new();
            poll_external_opens(
                &mut term.core.external_opens,
                &mut out,
                &mut terminal_changed,
            );
            if !terminal_changed.is_empty() {
                term.core.files.reload();
            }
        }
        out
    }

    /// Write a locally modified temporary copy back to the remote file.
    pub fn files_commit_external(
        &self,
        id: String,
        open_id: String,
        force: bool,
    ) -> FileSaveResultData {
        let (open, client, is_terminal) = {
            let st = self.state.lock_recover();
            if let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) {
                let Some(open) = fm.external_opens.iter().find(|o| o.id == open_id).cloned() else {
                    return save_error("open file not found");
                };
                let Some(remote) = fm.remote.as_ref() else {
                    return save_error("no remote pane");
                };
                (open, Arc::clone(&remote.client), false)
            } else if let Some(term) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(&**t),
                _ => None,
            }) {
                let Some(open) = term
                    .core
                    .external_opens
                    .iter()
                    .find(|o| o.id == open_id)
                    .cloned()
                else {
                    return save_error("open file not found");
                };
                let Some(client) = term.core.session_sftp.as_ref() else {
                    return save_error("SFTP not connected");
                };
                (open, Arc::clone(client), true)
            } else {
                return save_error("session not found");
            }
        };
        let current = match remote_file_meta(&client, &open.remote_path) {
            Ok(meta) => meta,
            Err(e) => return save_error(&e),
        };
        if !force && (current.0 != open.remote_size || current.1 != open.remote_modified) {
            return FileSaveResultData {
                ok: false,
                conflict: true,
                message: Some("remote file changed".into()),
                size: current.0,
                modified: current.1,
            };
        }
        if let Err(e) = client.upload(&open.local_path, &open.remote_path) {
            return save_error(&e);
        }
        let (size, modified) =
            remote_file_meta(&client, &open.remote_path).unwrap_or((current.0, current.1));
        let baseline = local_file_sig(&open.local_path).ok();
        {
            let mut st = self.state.lock_recover();
            if is_terminal {
                if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
                    if let Some(state) = term
                        .core
                        .external_opens
                        .iter_mut()
                        .find(|o| o.id == open_id)
                    {
                        state.remote_size = size;
                        state.remote_modified = modified.clone();
                        state.local_baseline = baseline;
                    }
                    term.core.files.reload();
                }
            } else if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
                if let Some(state) = fm.external_opens.iter_mut().find(|o| o.id == open_id) {
                    state.remote_size = size;
                    state.remote_modified = modified.clone();
                    state.local_baseline = baseline;
                }
                fm.revision = fm.revision.wrapping_add(1);
                mark_pane_loading(fm, &open.pane);
                refresh_file_panes(fm);
            }
        }
        FileSaveResultData {
            ok: true,
            conflict: false,
            message: None,
            size,
            modified,
        }
    }

    pub(super) fn refresh_files_pane(&self, id: &str, pane: &str) {
        let mut st = self.state.lock_recover();
        if let Some(fm) = find_files_mut(&mut st.sessions, id) {
            fm.revision = fm.revision.wrapping_add(1);
            mark_pane_loading(fm, pane);
            refresh_file_panes(fm);
        }
    }

    pub(super) fn refresh_terminal_files(&self, id: &str) {
        let mut st = self.state.lock_recover();
        if let Some(term) = find_terminal_mut(&mut st.sessions, id) {
            term.core.files.reload();
        }
    }

    pub fn files_info(&self, id: String, pane: String, name: String) -> Option<EntryInfoData> {
        let st = self.state.lock_recover();
        let fm = st.sessions.iter().find_map(|s| match s {
            SessionEntry::Files(f) if f.id == id => Some(f),
            _ => None,
        })?;
        let info = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => fm
                .remote
                .as_ref()
                .and_then(|r| r.client.entry_info(&join_remote(&r.cwd, &name)).ok()),
            Some(FileActivePane::LeftLocal) => fm.left_local.as_ref().and_then(|p| {
                entry_info::local_entry_info(&local_fs::join_path(&p.cwd, &name)).ok()
            }),
            Some(FileActivePane::Right) => {
                entry_info::local_entry_info(&local_fs::join_path(&fm.right.cwd, &name)).ok()
            }
            None => None,
        }?;
        Some(entry_info_data(info))
    }

    /// Compute a directory's recursive size off the main thread.
    pub fn files_dir_size(&self, id: String, pane: String, name: String) -> u64 {
        let source = {
            let st = self.state.lock_recover();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return 0;
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(_) => return 0,
            }
        };
        match source {
            FileSource::Local(path) => entry_info::dir_size(&path),
            FileSource::Remote(client, remote_path) => client.path_bytes(&remote_path).unwrap_or(0),
        }
    }

    pub fn files_set_permissions(
        &self,
        id: String,
        pane: String,
        name: String,
        mode: u32,
    ) -> OpResult {
        let source = {
            let st = self.state.lock_recover();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return err_result("file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return err_result(e),
            }
        };
        let result = match &source {
            FileSource::Local(path) => entry_info::local_set_permissions(path, mode),
            FileSource::Remote(client, remote_path) => {
                client.set_metadata(remote_path, Some(mode), None, None)
            }
        };
        match result {
            Ok(()) => {
                self.refresh_files_pane(&id, &pane);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    pub fn files_set_owner(
        &self,
        id: String,
        pane: String,
        name: String,
        owner: String,
        group: String,
    ) -> OpResult {
        let source = {
            let st = self.state.lock_recover();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return err_result("file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return err_result(e),
            }
        };
        let owner = Some(owner).filter(|v| !v.trim().is_empty());
        let group = Some(group).filter(|v| !v.trim().is_empty());
        let result = match &source {
            FileSource::Local(path) => {
                entry_info::local_set_owner(path, owner.as_deref(), group.as_deref())
            }
            FileSource::Remote(client, remote_path) => {
                client.set_metadata(remote_path, None, owner, group)
            }
        };
        match result {
            Ok(()) => {
                self.refresh_files_pane(&id, &pane);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_transfer_cancel(&self, id: String) -> OpResult {
        let mut st = self.state.lock_recover();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        fm.transfer.request_cancel();
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_transfer_clear(&self, id: String) -> OpResult {
        let mut st = self.state.lock_recover();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        fm.transfer.clear_queue();
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_transfer_retry(&self, id: String) -> OpResult {
        let mut st = self.state.lock_recover();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        fm.transfer.retry_last_failed();
        ok_result()
    }
}

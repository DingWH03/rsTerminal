//! Terminal sidebar file listing and direct file operations.

use super::*;

impl Engine {
    // ───────────────────────── sidebar files ─────────────────────────

    pub fn terminal_files(&self, id: String) -> Option<SessionFilesData> {
        let slot = self.sessions.get(&id)?;
        let entry = slot.lock();
        let term = entry.as_terminal()?;
        Some(SessionFilesData {
            cwd: term.core.files.effective_cwd().map(str::to_string),
            entries: term
                .core
                .files
                .entries()
                .iter()
                .map(file_entry_data)
                .collect(),
            error: term.core.files.error().map(str::to_string),
            loading: term.core.files.is_busy(),
            waiting_cwd: term.core.files.is_waiting_cwd(),
            storage_total: term.core.files.storage_usage().0,
            storage_avail: term.core.files.storage_usage().1,
        })
    }

    /// Open a file from a terminal session's sidebar file list.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_open(
        &self,
        id: String,
        name: String,
        with_chooser: bool,
    ) -> FileOpenData {
        let pane = "terminal".to_string();
        let source = {
            let Some(slot) = self.sessions.get(&id) else {
                return file_open_error(&pane, &name, "session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return file_open_error(&pane, &name, "session not found");
            };
            match resolve_terminal_file_source(term, &name) {
                Ok(source) => source,
                Err(e) => return file_open_error(&pane, &name, &e),
            }
        };
        if !with_chooser {
            match &source {
                FileSource::Local(path) => {
                    let meta = match std::fs::metadata(path) {
                        Ok(meta) => meta,
                        Err(e) => return file_open_error(&pane, &name, &e.to_string()),
                    };
                    if meta.is_dir() {
                        return file_open_error(&pane, &name, "Not a file");
                    }
                    let local_text = (|| {
                        if meta.len() > MAX_TEXT_FILE_BYTES {
                            return None;
                        }
                        read_local_text(path, meta.len()).ok().flatten()
                    })();
                    if let Some(content) = local_text {
                        let (size, modified) =
                            local_file_meta(path).unwrap_or((meta.len(), String::new()));
                        match register_terminal_text_edit(
                            &self.sessions,
                            &id,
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
                    let remote_text = (|| {
                        let (size, modified) = remote_file_meta(client, remote_path).ok()?;
                        if size > MAX_TEXT_FILE_BYTES {
                            return None;
                        }
                        let content = read_remote_text(client, remote_path, size).ok().flatten()?;
                        Some((size, modified, content))
                    })();
                    if let Some((size, modified, content)) = remote_text {
                        match register_terminal_text_edit(
                            &self.sessions,
                            &id,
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
                let existing = {
                    let Some(slot) = self.sessions.get(&id) else {
                        return file_open_error(&pane, &name, "session not found");
                    };
                    let entry = slot.lock();
                    entry.as_terminal().and_then(|term| {
                        term.core
                            .external_opens
                            .iter()
                            .find(|o| !o.remote && o.local_path == path)
                            .map(|o| o.id.clone())
                    })
                };
                if let Some(open_id) = existing {
                    return FileOpenData {
                        kind: "external".into(),
                        pane,
                        name,
                        local_path: path.display().to_string(),
                        remote: false,
                        open_id,
                        edit_id: String::new(),
                        page_count: 0,
                        page_size: 0,
                        page_revision: 0,
                        ..Default::default()
                    };
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let baseline = local_file_sig(&path).ok();
                if let Some(slot) = self.sessions.get(&id) {
                    let mut entry = slot.lock();
                    if let Some(term) = entry.as_terminal_session_mut() {
                        term.core.external_opens.push(ExternalOpenState {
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
                }
                FileOpenData {
                    kind: "external".into(),
                    session_id: id.clone(),
                    pane,
                    name,
                    local_path: path.display().to_string(),
                    content: String::new(),
                    size: 0,
                    modified: String::new(),
                    remote: false,
                    open_id,
                    edit_id: String::new(),
                    page_count: 0,
                    page_size: 0,
                    page_revision: 0,
                    message: None,
                }
            }
            FileSource::Remote(client, remote_path) => {
                let existing = {
                    let Some(slot) = self.sessions.get(&id) else {
                        return file_open_error(&pane, &name, "session not found");
                    };
                    let entry = slot.lock();
                    entry.as_terminal().and_then(|term| {
                        term.core
                            .external_opens
                            .iter()
                            .find(|o| o.remote && o.pane == pane && o.name == name)
                            .cloned()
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
                            edit_id: String::new(),
                            page_count: 0,
                            page_size: 0,
                            page_revision: 0,
                            ..Default::default()
                        };
                    }
                    if let Some(slot) = self.sessions.get(&id) {
                        let mut entry = slot.lock();
                        if let Some(term) = entry.as_terminal_session_mut() {
                            term.core.external_opens.retain(|o| o.id != open.id);
                        }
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
                let Some(slot) = self.sessions.get(&id) else {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, "session not found");
                };
                let mut entry = slot.lock();
                let Some(term) = entry.as_terminal_session_mut() else {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, "session not found");
                };
                term.core.external_opens.push(ExternalOpenState {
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

    pub fn terminal_files_enter(&self, id: String, name: String) -> OpResult {
        if let Err(e) = rsterm_fs::validate_entry_name(&name) {
            return err_result(e);
        }
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("session not found");
        };
        let mut entry = slot.lock();
        let Some(term) = entry.as_terminal_session_mut() else {
            return err_result("session not found");
        };
        let conn_type = term.core.conn_type;
        term.core.files.enter_dir(conn_type, &name);
        ok_result()
    }

    fn normalize_remote_nav_path(path: &str) -> String {
        let mut parts = Vec::new();
        for component in path.split('/') {
            match component {
                "" | "." => {}
                ".." => {
                    parts.pop();
                }
                other => parts.push(other),
            }
        }
        format!("/{}", parts.join("/"))
    }

    /// Navigate a terminal sidebar explicitly to a typed path.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_navigate(&self, id: String, path: String) -> OpResult {
        let trimmed = path.trim();
        if trimmed.is_empty() {
            return err_result("Path cannot be empty");
        }
        let info = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return err_result("session not found");
            };
            (
                term.core.conn_type,
                term.core.files.effective_cwd().map(str::to_string),
                term.core.session_sftp.clone(),
            )
        };
        let (conn_type, cwd, sftp) = info;
        let target = match conn_type {
            ConnectionType::Local => {
                let expanded = expand_local_home(trimmed);
                let mut path = PathBuf::from(&expanded);
                if !path.is_absolute() {
                    let Some(cur) = cwd.as_deref() else {
                        return err_result("current directory not ready");
                    };
                    path = local_fs::join_path(Path::new(cur), &expanded);
                }
                match std::fs::metadata(&path) {
                    Ok(meta) if meta.is_dir() => {}
                    Ok(_) => return err_result("That path is not a folder."),
                    Err(e) => {
                        return err_result(log_file_error(
                            "open",
                            &path.display().to_string(),
                            &e.to_string(),
                            Some(true),
                        ));
                    }
                }
                let resolved = std::fs::canonicalize(&path).unwrap_or(path);
                resolved.to_string_lossy().into_owned()
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return err_result("SFTP not connected");
                };
                let raw = if trimmed == "~" {
                    match client.home_dir() {
                        Ok(home) => home,
                        Err(e) => {
                            return err_result(log_file_error("open", "~", &e, Some(true)));
                        }
                    }
                } else if let Some(rest) = trimmed.strip_prefix("~/") {
                    match client.home_dir() {
                        Ok(home) => join_remote(&home, rest),
                        Err(e) => {
                            return err_result(log_file_error("open", "~", &e, Some(true)));
                        }
                    }
                } else if trimmed.starts_with('/') {
                    trimmed.to_string()
                } else {
                    let Some(cur) = cwd.as_deref() else {
                        return err_result("current directory not ready");
                    };
                    join_remote(cur, trimmed)
                };
                Self::normalize_remote_nav_path(&raw)
            }
            _ => return err_result("this session has no filesystem"),
        };
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("session not found");
        };
        let mut entry = slot.lock();
        let Some(term) = entry.as_terminal_session_mut() else {
            return err_result("session not found");
        };
        term.core.files.navigate(conn_type, target);
        ok_result()
    }

    /// Rename one entry in the terminal sidebar's current directory.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_rename(
        &self,
        id: String,
        old_name: String,
        new_name: String,
    ) -> OpResult {
        if let Err(e) = rsterm_fs::validate_relative_path(&old_name) {
            return err_result(e);
        }
        let new_name = match rsterm_fs::validate_entry_name(new_name.trim()) {
            Ok(name) => name.to_string(),
            Err(e) => return err_result(e),
        };
        if old_name == new_name {
            return ok_result();
        }
        let info = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return err_result("session not found");
            };
            let Some(cwd) = term.core.files.effective_cwd().map(str::to_string) else {
                return err_result("current directory not ready");
            };
            (
                term.core.conn_type,
                cwd,
                term.core.session_sftp.clone(),
                term.core
                    .files
                    .entries()
                    .iter()
                    .find(|entry| entry.name == old_name)
                    .map(|entry| entry.is_dir),
            )
        };
        let (conn_type, cwd, sftp, known_is_dir) = info;
        let result = match conn_type {
            ConnectionType::Local => (|| -> Result<(), String> {
                let src = local_fs::join_path(Path::new(&cwd), &old_name);
                let dst = local_fs::join_path(Path::new(&cwd), &new_name);
                let is_dir = known_is_dir.unwrap_or_else(|| src.is_dir());
                if !src.exists() {
                    return Err("Source not found".into());
                }
                if dst.exists() {
                    return Err("A file with that name already exists".into());
                }
                local_fs::move_path(&src, &dst).map_err(|e| {
                    log_file_error(
                        "rename",
                        &format!("{} -> {}", src.display(), dst.display()),
                        &e,
                        Some(is_dir),
                    )
                })
            })(),
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return err_result("SFTP not connected");
                };
                let src = join_remote(&cwd, &old_name);
                let dst = join_remote(&cwd, &new_name);
                if client.entry_info(&dst).is_ok() {
                    return err_result("A file with that name already exists");
                }
                let is_dir = known_is_dir.or_else(|| {
                    client
                        .entry_info(&src)
                        .ok()
                        .map(|info| info.kind.eq_ignore_ascii_case("folder"))
                });
                client
                    .rename(&src, &dst)
                    .map_err(|e| log_file_error("rename", &format!("{src} -> {dst}"), &e, is_dir))
            }
            _ => Err("this session has no filesystem".into()),
        };
        match result {
            Ok(()) => {
                self.refresh_terminal_files(&id);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    /// Delete one or more entries in the terminal sidebar's current directory.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_delete(&self, id: String, names: Vec<String>) -> OpResult {
        if let Err(e) = names
            .iter()
            .try_for_each(|name| rsterm_fs::validate_relative_path(name).map(|_| ()))
        {
            return err_result(e);
        }
        if names.is_empty() {
            return ok_result();
        }
        let info = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return err_result("session not found");
            };
            let Some(cwd) = term.core.files.effective_cwd().map(str::to_string) else {
                return err_result("current directory not ready");
            };
            let entries: Vec<(String, Option<bool>)> = names
                .iter()
                .map(|name| {
                    let is_dir = term
                        .core
                        .files
                        .entries()
                        .iter()
                        .find(|entry| entry.name == *name)
                        .map(|entry| entry.is_dir);
                    (name.clone(), is_dir)
                })
                .collect();
            (
                term.core.conn_type,
                cwd,
                term.core.session_sftp.clone(),
                entries,
            )
        };
        let (conn_type, cwd, sftp, entries) = info;
        let result = match conn_type {
            ConnectionType::Local => {
                let mut outcome = Ok(());
                for (name, known_is_dir) in entries {
                    let path = local_fs::join_path(Path::new(&cwd), &name);
                    let is_dir = known_is_dir.unwrap_or_else(|| path.is_dir());
                    if let Err(e) = local_fs::remove_path(&path) {
                        outcome = Err(log_file_error(
                            "delete",
                            &path.display().to_string(),
                            &e,
                            Some(is_dir),
                        ));
                        break;
                    }
                }
                outcome
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return err_result("SFTP not connected");
                };
                let mut outcome = Ok(());
                for (name, known_is_dir) in entries {
                    let path = join_remote(&cwd, &name);
                    let is_dir = known_is_dir
                        .or_else(|| {
                            client
                                .entry_info(&path)
                                .ok()
                                .map(|info| info.kind.eq_ignore_ascii_case("folder"))
                        })
                        .unwrap_or(false);
                    if let Err(e) = client.remove(&path, is_dir) {
                        outcome = Err(log_file_error("delete", &path, &e, Some(is_dir)));
                        break;
                    }
                }
                outcome
            }
            _ => Err("this session has no filesystem".into()),
        };
        self.refresh_terminal_files(&id);
        match result {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    pub fn terminal_files_up(&self, id: String) -> OpResult {
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("session not found");
        };
        let mut entry = slot.lock();
        let Some(term) = entry.as_terminal_session_mut() else {
            return err_result("session not found");
        };
        let conn_type = term.core.conn_type;
        term.core.files.go_up(conn_type);
        ok_result()
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_info(&self, id: String, name: String) -> Option<EntryInfoData> {
        let source = {
            let slot = self.sessions.get(&id)?;
            let entry = slot.lock();
            let term = entry.as_terminal()?;
            resolve_terminal_file_source(term, &name).ok()?
        };
        let info = match source {
            FileSource::Local(path) => entry_info::local_entry_info(&path).ok()?,
            FileSource::Remote(client, remote_path) => client.entry_info(&remote_path).ok()?,
        };
        Some(entry_info_data(info))
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_set_permissions(&self, id: String, name: String, mode: u32) -> OpResult {
        let source = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return err_result("session not found");
            };
            match resolve_terminal_file_source(term, &name) {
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
                self.refresh_terminal_files(&id);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    /// Compute a directory's recursive size on a worker thread so large
    /// folders do not block the properties dialog or engine lock.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_dir_size(&self, id: String, name: String) -> u64 {
        let source = {
            let Some(slot) = self.sessions.get(&id) else {
                return 0;
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return 0;
            };
            match resolve_terminal_file_source(term, &name) {
                Ok(source) => source,
                Err(_) => return 0,
            }
        };
        match source {
            FileSource::Local(path) => entry_info::dir_size(&path),
            FileSource::Remote(client, remote_path) => client.path_bytes(&remote_path).unwrap_or(0),
        }
    }

    /// Materialize terminal sidebar entries as local paths for dragging out.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_prepare_drag(&self, id: String, names: Vec<String>) -> FileDragData {
        if let Err(e) = names
            .iter()
            .try_for_each(|name| rsterm_fs::validate_relative_path(name).map(|_| ()))
        {
            return FileDragData {
                error: Some(e),
                ..Default::default()
            };
        }
        let info = {
            let Some(slot) = self.sessions.get(&id) else {
                return FileDragData {
                    error: Some("session not found".into()),
                    ..Default::default()
                };
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return FileDragData {
                    error: Some("session not found".into()),
                    ..Default::default()
                };
            };
            let cwd = term.core.files.effective_cwd().map(str::to_string);
            (term.core.conn_type, cwd, term.core.session_sftp.clone())
        };
        let (conn_type, cwd, sftp) = info;
        let Some(cwd) = cwd else {
            return FileDragData {
                error: Some("current directory not ready".into()),
                ..Default::default()
            };
        };
        match conn_type {
            ConnectionType::Local => {
                let paths: Vec<String> = names
                    .iter()
                    .map(|name| {
                        rsterm_platform::dnd::normalize_drag_path(
                            local_fs::join_path(Path::new(&cwd), name)
                                .to_string_lossy()
                                .into_owned(),
                        )
                    })
                    .collect();
                let shell_id_list = rsterm_platform::dnd::shell_id_list_array(&paths);
                FileDragData {
                    paths,
                    temp_dir: None,
                    shell_id_list,
                    virtual_files: Vec::new(),
                    error: None,
                }
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return FileDragData {
                        error: Some("SFTP not connected".into()),
                        ..Default::default()
                    };
                };
                let direct = (|| {
                    if !drag_stream::direct_drag_streams_supported() {
                        return None;
                    }
                    let [name] = names.as_slice() else {
                        return None;
                    };
                    let remote_path = join_remote(&cwd, name);
                    let Ok((false, size)) = client.file_probe(&remote_path) else {
                        return None;
                    };
                    self.register_drag_stream(
                        &id,
                        Arc::clone(&client),
                        remote_path,
                        name.clone(),
                        size,
                    )
                })();
                if let Some(file) = direct {
                    return FileDragData {
                        virtual_files: vec![file],
                        error: None,
                        ..Default::default()
                    };
                }
                let temp_dir = match create_private_temp_dir("rsterm-drag-") {
                    Ok(dir) => dir,
                    Err(error) => {
                        return FileDragData {
                            error: Some(error),
                            ..Default::default()
                        };
                    }
                };
                let mut paths = Vec::new();
                for name in &names {
                    let remote_path = join_remote(&cwd, name);
                    let local_path = temp_dir.join(name);
                    if let Err(e) = client.download(&remote_path, &local_path) {
                        let _ = std::fs::remove_dir_all(&temp_dir);
                        return FileDragData {
                            error: Some(e),
                            ..Default::default()
                        };
                    }
                    paths.push(rsterm_platform::dnd::normalize_drag_path(
                        local_path.to_string_lossy().into_owned(),
                    ));
                }
                let shell_id_list = rsterm_platform::dnd::shell_id_list_array(&paths);
                self.track_drag_temp_dir(&id, &temp_dir);
                FileDragData {
                    paths,
                    temp_dir: Some(temp_dir.to_string_lossy().into_owned()),
                    shell_id_list,
                    virtual_files: Vec::new(),
                    error: None,
                }
            }
            _ => FileDragData {
                error: Some("this session has no filesystem".into()),
                ..Default::default()
            },
        }
    }

    /// Copy or move external/OS-dropped paths into a terminal sidebar folder.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_import_external(
        &self,
        id: String,
        dest_dir: String,
        paths: Vec<String>,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        if paths.is_empty() {
            return err_result("No files to import");
        }
        let info = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return err_result("session not found");
            };
            let cwd = term.core.files.effective_cwd().map(str::to_string);
            (term.core.conn_type, cwd, term.core.session_sftp.clone())
        };
        let (conn_type, cwd, sftp) = info;
        let Some(cwd) = cwd else {
            return err_result("current directory not ready");
        };
        let dest_dir = if dest_dir.trim().is_empty() {
            cwd
        } else {
            dest_dir.trim().to_string()
        };
        let mut errors = Vec::new();
        match conn_type {
            ConnectionType::Local => {
                let dir = Path::new(&dest_dir);
                if let Err(e) = std::fs::create_dir_all(dir) {
                    return err_result(e.to_string());
                }
                for src in &paths {
                    let src = PathBuf::from(src);
                    if !src.exists() {
                        continue;
                    }
                    match local_drop_destination(dir, &src, &conflict) {
                        Ok(Some(dest)) => {
                            let result = if src.is_dir() {
                                copy_local_dir_recursive(&src, &dest)
                            } else {
                                std::fs::copy(&src, &dest)
                                    .map(|_| ())
                                    .map_err(|e| e.to_string())
                            };
                            match result {
                                Ok(()) => {
                                    if cut {
                                        let _ = local_fs::remove_path(&src);
                                    }
                                }
                                Err(e) => errors.push(e),
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return err_result("SFTP not connected");
                };
                for src in &paths {
                    let src_path = PathBuf::from(src);
                    if !src_path.exists() {
                        continue;
                    }
                    let name = src_path
                        .file_name()
                        .map(|n| n.to_string_lossy().into_owned())
                        .unwrap_or_else(|| "dropped".into());
                    match remote_drop_destination(&client, &dest_dir, &name, &conflict) {
                        Ok(Some(remote)) => {
                            if let Err(e) = client.upload(&src_path, &remote) {
                                errors.push(e);
                            } else if cut {
                                let _ = local_fs::remove_path(&src_path);
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            _ => return err_result("this session has no filesystem"),
        }
        self.refresh_terminal_files(&id);
        if errors.is_empty() {
            ok_result()
        } else {
            err_result(errors.join("; "))
        }
    }

    /// Copy or move entries inside the same terminal sidebar (drag to folder).
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_move_copy(
        &self,
        id: String,
        names: Vec<String>,
        dest_dir: String,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        if names.is_empty() {
            return ok_result();
        }
        if let Err(e) = names
            .iter()
            .try_for_each(|name| rsterm_fs::validate_relative_path(name).map(|_| ()))
        {
            return err_result(e);
        }
        let info = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return err_result("session not found");
            };
            let cwd = term.core.files.effective_cwd().map(str::to_string);
            (term.core.conn_type, cwd, term.core.session_sftp.clone())
        };
        let (conn_type, cwd, sftp) = info;
        let Some(cwd) = cwd else {
            return err_result("current directory not ready");
        };
        let dest_dir = if dest_dir.trim().is_empty() {
            cwd.clone()
        } else {
            dest_dir.trim().to_string()
        };
        let mut errors = Vec::new();
        match conn_type {
            ConnectionType::Local => {
                let cwd_path = PathBuf::from(&cwd);
                let dest_root = PathBuf::from(&dest_dir);
                if let Err(e) = std::fs::create_dir_all(&dest_root) {
                    return err_result(e.to_string());
                }
                for name in &names {
                    let src = local_fs::join_path(&cwd_path, name);
                    if !src.exists() {
                        continue;
                    }
                    if src.parent() == Some(dest_root.as_path()) {
                        continue;
                    }
                    match local_drop_destination(&dest_root, &src, &conflict) {
                        Ok(Some(dest)) => {
                            if src.is_dir() && dest.starts_with(&src) {
                                continue;
                            }
                            let result = if cut {
                                local_fs::move_path(&src, &dest)
                            } else if src.is_dir() {
                                copy_local_dir_recursive(&src, &dest)
                            } else {
                                std::fs::copy(&src, &dest)
                                    .map(|_| ())
                                    .map_err(|e| e.to_string())
                            };
                            if let Err(e) = result {
                                errors.push(e);
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return err_result("SFTP not connected");
                };
                for name in &names {
                    let src = join_remote(&cwd, name);
                    let src_parent = Path::new(&src)
                        .parent()
                        .map(|p| p.to_string_lossy().into_owned())
                        .unwrap_or_else(|| "/".into());
                    if src_parent == dest_dir {
                        continue;
                    }
                    match remote_drop_destination(&client, &dest_dir, name, &conflict) {
                        Ok(Some(dest)) => {
                            let result = if cut {
                                client.rename(&src, &dest)
                            } else {
                                match create_private_temp_dir("rsterm-copy-") {
                                    Ok(temp_dir) => {
                                        let local_copy = temp_dir.join(name);
                                        let result =
                                            if let Err(e) = client.download(&src, &local_copy) {
                                                Err(e)
                                            } else {
                                                client.upload(&local_copy, &dest)
                                            };
                                        let _ = std::fs::remove_dir_all(&temp_dir);
                                        result
                                    }
                                    Err(e) => Err(e),
                                }
                            };
                            if let Err(e) = result {
                                errors.push(e);
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            _ => return err_result("this session has no filesystem"),
        }
        self.refresh_terminal_files(&id);
        if errors.is_empty() {
            ok_result()
        } else {
            err_result(errors.join("; "))
        }
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_files_set_owner(
        &self,
        id: String,
        name: String,
        owner: String,
        group: String,
    ) -> OpResult {
        let source = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("session not found");
            };
            let entry = slot.lock();
            let Some(term) = entry.as_terminal() else {
                return err_result("session not found");
            };
            match resolve_terminal_file_source(term, &name) {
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
                self.refresh_terminal_files(&id);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    // Offloaded FRB entries for blocking local/SFTP operations. The sync
    // methods above remain available to the shared server/tests while Flutter
    // runs these on the blocking pool instead of the UI isolate or FRB pool.
    pub async fn terminal_files_open_offload(
        &self,
        id: String,
        name: String,
        with_chooser: bool,
    ) -> FileOpenData {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_open(id, name, with_chooser)).await
    }

    pub async fn terminal_files_navigate_offload(&self, id: String, path: String) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_navigate(id, path)).await
    }

    pub async fn terminal_files_rename_offload(
        &self,
        id: String,
        old_name: String,
        new_name: String,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_rename(id, old_name, new_name)).await
    }

    pub async fn terminal_files_delete_offload(&self, id: String, names: Vec<String>) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_delete(id, names)).await
    }

    pub async fn terminal_files_info_offload(
        &self,
        id: String,
        name: String,
    ) -> Option<EntryInfoData> {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_info(id, name)).await
    }

    pub async fn terminal_files_set_permissions_offload(
        &self,
        id: String,
        name: String,
        mode: u32,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_set_permissions(id, name, mode)).await
    }

    pub async fn terminal_files_dir_size_offload(&self, id: String, name: String) -> u64 {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_dir_size(id, name)).await
    }

    pub async fn terminal_files_prepare_drag_offload(
        &self,
        id: String,
        names: Vec<String>,
    ) -> FileDragData {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_prepare_drag(id, names)).await
    }

    pub async fn terminal_files_import_external_offload(
        &self,
        id: String,
        dest_dir: String,
        paths: Vec<String>,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || {
            engine.terminal_files_import_external(id, dest_dir, paths, cut, conflict)
        })
        .await
    }

    pub async fn terminal_files_move_copy_offload(
        &self,
        id: String,
        names: Vec<String>,
        dest_dir: String,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_move_copy(id, names, dest_dir, cut, conflict))
            .await
    }

    pub async fn terminal_files_set_owner_offload(
        &self,
        id: String,
        name: String,
        owner: String,
        group: String,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.terminal_files_set_owner(id, name, owner, group)).await
    }
}

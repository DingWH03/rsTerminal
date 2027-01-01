//! File manager mutations: conflicts, drag prep, clipboard, rename, delete and paste.

use super::*;

fn validate_names(names: &[String]) -> Result<(), String> {
    for name in names {
        rsterm_fs::validate_relative_path(name)?;
    }
    Ok(())
}

fn validate_entry(name: &str) -> Result<&str, String> {
    rsterm_fs::validate_entry_name(name)
}

impl Engine {
    /// Return names from `names` that already exist under `dest_dir`.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_check_conflicts(
        &self,
        id: String,
        target_pane: String,
        dest_dir: String,
        names: Vec<String>,
    ) -> Vec<String> {
        enum DestSource {
            Remote(Arc<SftpClient>),
            Local,
            None,
        }
        let source = {
            let Some(slot) = self.sessions.get(&id) else {
                return Vec::new();
            };
            let entry = slot.lock();
            let Some(fm) = entry.as_files() else {
                return Vec::new();
            };
            match pane_kind(&target_pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| DestSource::Remote(Arc::clone(&r.client)))
                    .unwrap_or(DestSource::None),
                Some(FileActivePane::LeftLocal) => {
                    if fm.left_local.is_some() {
                        DestSource::Local
                    } else {
                        DestSource::None
                    }
                }
                Some(FileActivePane::Right) => DestSource::Local,
                None => DestSource::None,
            }
        };
        match source {
            DestSource::Remote(client) => names
                .into_iter()
                .filter(|name| {
                    rsterm_fs::validate_relative_path(name).is_ok()
                        && client.entry_info(&join_remote(&dest_dir, name)).is_ok()
                })
                .collect(),
            DestSource::Local => {
                let dir = PathBuf::from(&dest_dir);
                names
                    .into_iter()
                    .filter(|name| {
                        rsterm_fs::validate_relative_path(name).is_ok() && dir.join(name).exists()
                    })
                    .collect()
            }
            DestSource::None => Vec::new(),
        }
    }

    /// Conflict names for the current internal clipboard paste.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_check_clipboard_conflicts(
        &self,
        id: String,
        target_pane: String,
        dest_dir: String,
    ) -> Vec<String> {
        enum ConflictDest {
            Remote(Arc<SftpClient>),
            Local,
            None,
        }
        let (names, source) = {
            let Some(slot) = self.sessions.get(&id) else {
                return Vec::new();
            };
            let entry = slot.lock();
            let Some(fm) = entry.as_files() else {
                return Vec::new();
            };
            let names: Vec<String> = fm
                .clipboard
                .as_ref()
                .map(|c| {
                    c.paths
                        .iter()
                        .filter_map(|p| {
                            Path::new(p)
                                .file_name()
                                .map(|n| n.to_string_lossy().into_owned())
                        })
                        .collect()
                })
                .unwrap_or_default();
            let source = match pane_kind(&target_pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| ConflictDest::Remote(Arc::clone(&r.client)))
                    .unwrap_or(ConflictDest::None),
                Some(FileActivePane::LeftLocal) => {
                    if fm.left_local.is_some() {
                        ConflictDest::Local
                    } else {
                        ConflictDest::None
                    }
                }
                Some(FileActivePane::Right) => ConflictDest::Local,
                None => ConflictDest::None,
            };
            (names, source)
        };
        match source {
            ConflictDest::Remote(client) => names
                .into_iter()
                .filter(|name| client.entry_info(&join_remote(&dest_dir, name)).is_ok())
                .collect(),
            ConflictDest::Local => {
                let dir = PathBuf::from(&dest_dir);
                names
                    .into_iter()
                    .filter(|name| dir.join(name).exists())
                    .collect()
            }
            ConflictDest::None => Vec::new(),
        }
    }

    /// Import local filesystem paths dropped from another application into a
    /// local or remote pane. Runs through the normal transfer queue.
    pub fn files_import_external(
        &self,
        id: String,
        pane: String,
        dest_dir: String,
        paths: Vec<String>,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        if paths.is_empty() {
            return err_result("No files to import");
        }
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let clip = FileClipboard {
            mode: if cut {
                FileClipboardMode::Cut
            } else {
                FileClipboardMode::Copy
            },
            from_remote: false,
            paths,
        };
        let remote_client = fm.remote.as_ref().map(|r| Arc::clone(&r.client));
        let policy = ConflictPolicy::parse(&conflict);
        match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                fm.transfer.start_paste(
                    PasteTarget::Remote,
                    clip,
                    None,
                    Some(dest_dir),
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::LeftLocal) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalLeft,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::Right) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalRight,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            None => return err_result("unknown target pane"),
        }
        ok_result()
    }

    /// Materialize pane entries as local paths for dragging out of the app.
    /// Local entries are returned directly; remote entries are downloaded to a
    /// temporary directory whose path is returned for cleanup after the drag.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_prepare_drag(&self, id: String, pane: String, names: Vec<String>) -> FileDragData {
        if let Err(e) = names
            .iter()
            .try_for_each(|name| validate_entry(name).map(|_| ()))
        {
            return FileDragData {
                error: Some(e),
                ..Default::default()
            };
        }
        enum DragSource {
            Remote(Arc<SftpClient>, String),
            Local(PathBuf),
            None,
        }
        let source = {
            let Some(slot) = self.sessions.get(&id) else {
                return FileDragData {
                    error: Some("file session not found".into()),
                    ..Default::default()
                };
            };
            let entry = slot.lock();
            let Some(fm) = entry.as_files() else {
                return FileDragData {
                    error: Some("file session not found".into()),
                    ..Default::default()
                };
            };
            match pane_kind(&pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| DragSource::Remote(Arc::clone(&r.client), r.cwd.clone()))
                    .unwrap_or(DragSource::None),
                Some(FileActivePane::LeftLocal) => fm
                    .left_local
                    .as_ref()
                    .map(|p| DragSource::Local(p.cwd.clone()))
                    .unwrap_or(DragSource::None),
                Some(FileActivePane::Right) => DragSource::Local(fm.right.cwd.clone()),
                None => DragSource::None,
            }
        };
        match source {
            DragSource::Local(cwd) => {
                let paths: Vec<String> = names
                    .iter()
                    .map(|name| {
                        rsterm_platform::dnd::normalize_drag_path(
                            local_fs::join_path(&cwd, name)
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
            DragSource::Remote(client, cwd) => {
                if drag_stream::direct_drag_streams_supported() {
                    let mut probes = Vec::with_capacity(names.len());
                    let mut all_files = true;
                    for name in &names {
                        let remote_path = join_remote(&cwd, name);
                        match client.file_probe(&remote_path) {
                            Ok((false, size)) => probes.push((name.clone(), remote_path, size)),
                            _ => {
                                all_files = false;
                                break;
                            }
                        }
                    }
                    if all_files && !probes.is_empty() {
                        let mut virtual_files = Vec::with_capacity(probes.len());
                        for (name, remote_path, size) in probes {
                            let display_name =
                                name.rsplit(['/', '\\']).next().unwrap_or(&name).to_string();
                            let Some(file) = self.register_drag_stream(
                                &id,
                                Arc::clone(&client),
                                remote_path,
                                display_name,
                                size,
                            ) else {
                                all_files = false;
                                break;
                            };
                            virtual_files.push(file);
                        }
                        if all_files {
                            return FileDragData {
                                virtual_files,
                                error: None,
                                ..Default::default()
                            };
                        }
                        // Roll back partially registered streams before fallback.
                        for file in virtual_files {
                            self.files_drag_stream_close(file.stream_id);
                        }
                    }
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
                    let label = format!("Preparing {name}");
                    if let Err(e) =
                        client.download_with_progress(&remote_path, &local_path, None, &label)
                    {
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
            DragSource::None => FileDragData {
                error: Some("pane not found".into()),
                ..Default::default()
            },
        }
    }

    pub fn files_set_options(
        &self,
        id: String,
        pane: String,
        sort_key: String,
        sort_asc: bool,
        show_hidden: bool,
        filter: String,
    ) -> OpResult {
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let key = match sort_key.as_str() {
            "size" => rsterm_session_core::FileSortKey::Size,
            "modified" => rsterm_session_core::FileSortKey::Modified,
            _ => rsterm_session_core::FileSortKey::Name,
        };
        match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                if let Some(remote) = fm.remote.as_mut() {
                    remote.sort_key = key;
                    remote.sort_asc = sort_asc;
                    remote.show_hidden = show_hidden;
                    remote.filter = filter;
                    remote.recompute();
                }
            }
            Some(FileActivePane::LeftLocal) => {
                if let Some(left) = fm.left_local.as_mut() {
                    left.sort_key = key;
                    left.sort_asc = sort_asc;
                    left.show_hidden = show_hidden;
                    left.filter = filter;
                    left.recompute();
                }
            }
            Some(FileActivePane::Right) => {
                fm.right.sort_key = key;
                fm.right.sort_asc = sort_asc;
                fm.right.show_hidden = show_hidden;
                fm.right.filter = filter;
                fm.right.recompute();
            }
            None => return err_result("unknown pane"),
        }
        ok_result()
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_create_dir(&self, id: String, pane: String, name: String) -> OpResult {
        let name = match validate_entry(name.trim()) {
            Ok(name) => name.to_string(),
            Err(e) => return err_result(e),
        };
        enum Target {
            Remote(Arc<SftpClient>, String),
            Local(PathBuf),
            UnknownPane,
            MissingPane(&'static str),
        }
        let target = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("file session not found");
            };
            let mut entry = slot.lock();
            let Some(fm) = entry.as_files_mut() else {
                return err_result("file session not found");
            };
            fm.revision = fm.revision.wrapping_add(1);
            match pane_kind(&pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| Target::Remote(Arc::clone(&r.client), join_remote(&r.cwd, &name)))
                    .unwrap_or(Target::MissingPane("no remote pane")),
                Some(FileActivePane::LeftLocal) => fm
                    .left_local
                    .as_ref()
                    .map(|p| Target::Local(local_fs::join_path(&p.cwd, &name)))
                    .unwrap_or(Target::MissingPane("no left pane")),
                Some(FileActivePane::Right) => {
                    Target::Local(local_fs::join_path(&fm.right.cwd, &name))
                }
                None => Target::UnknownPane,
            }
        };
        let result = match target {
            Target::Remote(client, path) => client.mkdir(&path),
            Target::Local(path) => local_fs::mkdir(&path),
            Target::UnknownPane => Err("unknown pane".to_string()),
            Target::MissingPane(message) => Err(message.to_string()),
        };
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        match result {
            Ok(()) => {
                mark_pane_loading(fm, &pane);
                refresh_file_panes(fm);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_rename(
        &self,
        id: String,
        pane: String,
        old_name: String,
        new_name: String,
    ) -> OpResult {
        if let Err(e) = validate_names(std::slice::from_ref(&old_name)) {
            return err_result(e);
        }
        let trimmed = match validate_entry(new_name.trim()) {
            Ok(name) => name.to_string(),
            Err(e) => return err_result(e),
        };
        enum Target {
            Remote(Arc<SftpClient>, String, String),
            Local(PathBuf, PathBuf),
            UnknownPane,
            MissingPane(&'static str),
        }
        let target = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("file session not found");
            };
            let mut entry = slot.lock();
            let Some(fm) = entry.as_files_mut() else {
                return err_result("file session not found");
            };
            fm.revision = fm.revision.wrapping_add(1);
            match pane_kind(&pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| {
                        Target::Remote(
                            Arc::clone(&r.client),
                            join_remote(&r.cwd, &old_name),
                            join_remote(&r.cwd, &trimmed),
                        )
                    })
                    .unwrap_or(Target::MissingPane("no remote pane")),
                Some(FileActivePane::LeftLocal) => fm
                    .left_local
                    .as_ref()
                    .map(|p| {
                        Target::Local(
                            local_fs::join_path(&p.cwd, &old_name),
                            local_fs::join_path(&p.cwd, &trimmed),
                        )
                    })
                    .unwrap_or(Target::MissingPane("no left pane")),
                Some(FileActivePane::Right) => Target::Local(
                    local_fs::join_path(&fm.right.cwd, &old_name),
                    local_fs::join_path(&fm.right.cwd, &trimmed),
                ),
                None => Target::UnknownPane,
            }
        };
        let result = match target {
            Target::Remote(client, src, dst) => client.rename(&src, &dst).map_err(|e| {
                let is_dir = client
                    .entry_info(&src)
                    .ok()
                    .map(|info| info.kind.eq_ignore_ascii_case("folder"));
                log_file_error("rename", &format!("{src} -> {dst}"), &e, is_dir)
            }),
            Target::Local(src, dst) => (|| -> Result<(), String> {
                let is_dir = src.is_dir();
                if !src.exists() {
                    return Err("Source not found".into());
                }
                if dst.exists() {
                    return Err("A file with that name already exists".into());
                }
                if let Some(parent) = dst.parent() {
                    std::fs::create_dir_all(parent).map_err(|e| {
                        log_file_error(
                            "rename",
                            &format!("{} -> {}", src.display(), dst.display()),
                            &e.to_string(),
                            Some(is_dir),
                        )
                    })?;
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
            Target::UnknownPane => Err("unknown pane".to_string()),
            Target::MissingPane(message) => Err(message.to_string()),
        };
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        match result {
            Ok(()) => {
                mark_pane_loading(fm, &pane);
                refresh_file_panes(fm);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_delete(&self, id: String, pane: String, names: Vec<String>) -> OpResult {
        if let Err(e) = validate_names(&names) {
            return err_result(e);
        }
        enum Target {
            Remote {
                client: Arc<SftpClient>,
                cwd: String,
                entries: Vec<(String, Option<bool>)>,
            },
            Local(Vec<PathBuf>),
            UnknownPane,
            MissingPane(&'static str),
        }
        let target = {
            let Some(slot) = self.sessions.get(&id) else {
                return err_result("file session not found");
            };
            let mut entry = slot.lock();
            let Some(fm) = entry.as_files_mut() else {
                return err_result("file session not found");
            };
            fm.revision = fm.revision.wrapping_add(1);
            match pane_kind(&pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| Target::Remote {
                        client: Arc::clone(&r.client),
                        cwd: r.cwd.clone(),
                        entries: names
                            .iter()
                            .map(|name| {
                                let cached = r
                                    .visible_entries()
                                    .find(|e| e.name == *name)
                                    .map(|e| e.is_dir);
                                (name.clone(), cached)
                            })
                            .collect(),
                    })
                    .unwrap_or(Target::MissingPane("no remote pane")),
                Some(FileActivePane::LeftLocal) => fm
                    .left_local
                    .as_ref()
                    .map(|p| {
                        Target::Local(
                            names
                                .iter()
                                .map(|name| local_fs::join_path(&p.cwd, name))
                                .collect(),
                        )
                    })
                    .unwrap_or(Target::MissingPane("no left pane")),
                Some(FileActivePane::Right) => Target::Local(
                    names
                        .iter()
                        .map(|name| local_fs::join_path(&fm.right.cwd, name))
                        .collect(),
                ),
                None => Target::UnknownPane,
            }
        };
        let result = match target {
            Target::Remote {
                client,
                cwd,
                entries,
            } => (|| -> Result<(), String> {
                for (name, cached_is_dir) in entries {
                    let path = join_remote(&cwd, &name);
                    let is_dir = cached_is_dir
                        .or_else(|| {
                            client
                                .entry_info(&path)
                                .ok()
                                .map(|info| info.kind.to_lowercase().contains("dir"))
                        })
                        .unwrap_or(false);
                    if let Err(e) = client.remove(&path, is_dir) {
                        return Err(log_file_error("delete", &path, &e, Some(is_dir)));
                    }
                }
                Ok(())
            })(),
            Target::Local(paths) => {
                let mut outcome = Ok(());
                for path in paths {
                    let is_dir = path.is_dir();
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
            Target::UnknownPane => Err("unknown pane".to_string()),
            Target::MissingPane(message) => Err(message.to_string()),
        };
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        match result {
            Ok(()) => {
                mark_pane_loading(fm, &pane);
                refresh_file_panes(fm);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    pub fn files_set_clipboard(
        &self,
        id: String,
        pane: String,
        names: Vec<String>,
        cut: bool,
    ) -> OpResult {
        if let Err(e) = validate_names(&names) {
            return err_result(e);
        }
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let (paths, from_remote) = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                let Some(remote) = fm.remote.as_ref() else {
                    return err_result("no remote pane");
                };
                (
                    names
                        .iter()
                        .map(|n| join_remote(&remote.cwd, n))
                        .collect::<Vec<_>>(),
                    true,
                )
            }
            Some(FileActivePane::LeftLocal) => {
                let Some(left) = fm.left_local.as_ref() else {
                    return err_result("no left pane");
                };
                (
                    names
                        .iter()
                        .map(|n| {
                            local_fs::join_path(&left.cwd, n)
                                .to_string_lossy()
                                .into_owned()
                        })
                        .collect(),
                    false,
                )
            }
            Some(FileActivePane::Right) => (
                names
                    .iter()
                    .map(|n| {
                        local_fs::join_path(&fm.right.cwd, n)
                            .to_string_lossy()
                            .into_owned()
                    })
                    .collect(),
                false,
            ),
            None => return err_result("unknown pane"),
        };
        fm.clipboard = Some(FileClipboard {
            mode: if cut {
                FileClipboardMode::Cut
            } else {
                FileClipboardMode::Copy
            },
            from_remote,
            paths,
        });
        ok_result()
    }

    /// Copy/move entries from one pane into an explicit destination directory.
    /// Used by drag-and-drop onto a folder row.
    pub fn files_paste_into(
        &self,
        id: String,
        source_pane: String,
        names: Vec<String>,
        target_pane: String,
        dest_dir: String,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        if let Err(e) = validate_names(&names) {
            return err_result(e);
        }
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let (paths, from_remote) = match pane_kind(&source_pane) {
            Some(FileActivePane::Remote) => {
                let Some(remote) = fm.remote.as_ref() else {
                    return err_result("no remote pane");
                };
                (
                    names
                        .iter()
                        .map(|n| join_remote(&remote.cwd, n))
                        .collect::<Vec<_>>(),
                    true,
                )
            }
            Some(FileActivePane::LeftLocal) => {
                let Some(left) = fm.left_local.as_ref() else {
                    return err_result("no left pane");
                };
                (
                    names
                        .iter()
                        .map(|n| {
                            local_fs::join_path(&left.cwd, n)
                                .to_string_lossy()
                                .into_owned()
                        })
                        .collect(),
                    false,
                )
            }
            Some(FileActivePane::Right) => (
                names
                    .iter()
                    .map(|n| {
                        local_fs::join_path(&fm.right.cwd, n)
                            .to_string_lossy()
                            .into_owned()
                    })
                    .collect(),
                false,
            ),
            None => return err_result("unknown pane"),
        };
        let clip = FileClipboard {
            mode: if cut {
                FileClipboardMode::Cut
            } else {
                FileClipboardMode::Copy
            },
            from_remote,
            paths,
        };
        let remote_client = fm.remote.as_ref().map(|r| std::sync::Arc::clone(&r.client));
        let policy = ConflictPolicy::parse(&conflict);
        match pane_kind(&target_pane) {
            Some(FileActivePane::Remote) => {
                fm.transfer.start_paste(
                    PasteTarget::Remote,
                    clip,
                    None,
                    Some(dest_dir),
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::LeftLocal) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalLeft,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::Right) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalRight,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            None => return err_result("unknown target pane"),
        }
        ok_result()
    }

    pub fn files_paste(&self, id: String, pane: String, conflict: String) -> OpResult {
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let Some(clip) = fm.clipboard.clone() else {
            return err_result("clipboard is empty");
        };
        let remote_client = fm.remote.as_ref().map(|r| std::sync::Arc::clone(&r.client));
        let policy = ConflictPolicy::parse(&conflict);
        match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                let Some(remote) = fm.remote.as_ref() else {
                    return err_result("no remote pane");
                };
                fm.transfer.start_paste(
                    PasteTarget::Remote,
                    clip,
                    None,
                    Some(remote.cwd.clone()),
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::LeftLocal) => {
                let Some(left) = fm.left_local.as_ref() else {
                    return err_result("no left pane");
                };
                fm.transfer.start_paste(
                    PasteTarget::LocalLeft,
                    clip,
                    Some(left.cwd.clone()),
                    None,
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::Right) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalRight,
                    clip,
                    Some(fm.right.cwd.clone()),
                    None,
                    remote_client,
                    policy,
                );
            }
            None => return err_result("unknown pane"),
        }
        ok_result()
    }
}

impl Engine {
    pub async fn files_check_conflicts_offload(
        &self,
        id: String,
        target_pane: String,
        dest_dir: String,
        names: Vec<String>,
    ) -> Vec<String> {
        let engine = self.clone();
        super::offload(move || engine.files_check_conflicts(id, target_pane, dest_dir, names)).await
    }

    pub async fn files_check_clipboard_conflicts_offload(
        &self,
        id: String,
        target_pane: String,
        dest_dir: String,
    ) -> Vec<String> {
        let engine = self.clone();
        super::offload(move || engine.files_check_clipboard_conflicts(id, target_pane, dest_dir))
            .await
    }

    pub async fn files_prepare_drag_offload(
        &self,
        id: String,
        pane: String,
        names: Vec<String>,
    ) -> FileDragData {
        let engine = self.clone();
        super::offload(move || engine.files_prepare_drag(id, pane, names)).await
    }

    pub async fn files_create_dir_offload(
        &self,
        id: String,
        pane: String,
        name: String,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.files_create_dir(id, pane, name)).await
    }

    pub async fn files_rename_offload(
        &self,
        id: String,
        pane: String,
        old_name: String,
        new_name: String,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.files_rename(id, pane, old_name, new_name)).await
    }

    pub async fn files_delete_offload(
        &self,
        id: String,
        pane: String,
        names: Vec<String>,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.files_delete(id, pane, names)).await
    }
}

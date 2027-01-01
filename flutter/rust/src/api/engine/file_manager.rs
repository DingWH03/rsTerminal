//! Dual-pane file manager lifecycle, navigation, search and directory listing.

use super::*;

impl Engine {
    // ───────────────────────── file managers ─────────────────────────

    #[flutter_rust_bridge::frb(ignore)]
    pub fn open_file_manager(
        &self,
        connection_id: Option<String>,
        initial_path: Option<String>,
    ) -> OpResult {
        let catalog = self.catalog_snapshot();
        let (config, user, ssh_key, jump_hosts) = {
            let st = &*catalog;
            if let Some(id) = connection_id {
                let Some(config) = st.connections.iter().find(|c| c.id == id).cloned() else {
                    return err_result("connection not found");
                };
                let user = config
                    .auth_user_id
                    .as_ref()
                    .and_then(|uid| st.users.iter().find(|u| u.id == *uid).cloned());
                let ssh_key = user
                    .as_ref()
                    .and_then(|u| u.ssh_key_id.as_ref())
                    .and_then(|key_id| st.ssh_keys.iter().find(|k| k.id == *key_id).cloned());
                let jumps = match connect_params::ssh_jump_hosts(
                    &config,
                    &st.connections,
                    &st.users,
                    &st.ssh_keys,
                ) {
                    Ok(jumps) => jumps,
                    Err(error) => return err_result(error),
                };
                (Some(config), user, ssh_key, jumps)
            } else {
                (None, None, None, Vec::new())
            }
        };

        let mut fm = match config {
            Some(config) if config.conn_type == ConnectionType::Ssh => {
                let host = config.ssh_host.clone().unwrap_or_default();
                let port = config.ssh_port.unwrap_or(22);
                let saved_name = config.name.trim().to_string();
                let auth = connect_params::ssh_auth(&config, user.as_ref(), ssh_key.as_ref());
                match FileManagerSession::open_ssh(&host, port, auth, jump_hosts, config.id.clone())
                {
                    Ok(mut fm) => {
                        if !saved_name.is_empty() {
                            fm.name = saved_name;
                        }
                        fm
                    }
                    Err(e) => return err_result(e),
                }
            }
            Some(config) if config.conn_type == ConnectionType::Local => {
                let mut fm = FileManagerSession::open_local();
                if let Some(dir) = config
                    .working_dir
                    .as_ref()
                    .filter(|d| Path::new(d).is_dir())
                {
                    let p = PathBuf::from(dir);
                    if let Some(left) = fm.left_local.as_mut() {
                        left.cwd = p.clone();
                        left.loading = true;
                    }
                    fm.right.cwd = p;
                    fm.right.loading = true;
                }
                fm
            }
            Some(_) => return err_result("this connection type has no filesystem"),
            None => FileManagerSession::open_local(),
        };

        if let Some(path) = initial_path
            .as_deref()
            .map(str::trim)
            .filter(|p| !p.is_empty())
        {
            if let Some(remote) = fm.remote.as_mut() {
                remote.cwd = path.to_string();
                remote.path_edit = path.to_string();
                remote.needs_home = false;
                remote.loading = true;
            } else if Path::new(path).is_dir() {
                let dir = PathBuf::from(path);
                if let Some(left) = fm.left_local.as_mut() {
                    left.cwd = dir.clone();
                    left.path_edit = path.to_string();
                    left.loading = true;
                }
                fm.right.cwd = dir;
                fm.right.path_edit = path.to_string();
                fm.right.loading = true;
            }
        }

        let show_hidden = catalog.prefs.file_manager.show_hidden;
        if let Some(remote) = fm.remote.as_mut() {
            remote.show_hidden = show_hidden;
        }
        if let Some(left) = fm.left_local.as_mut() {
            left.show_hidden = show_hidden;
        }
        fm.right.show_hidden = show_hidden;
        let id = fm.id.clone();
        let mut st = self.runtime.lock_recover();
        if let Some(remote) = fm.remote.as_ref() {
            let wake = Arc::clone(&st.runtime_wake);
            let session_id = id.clone();
            remote
                .client
                .set_wake(move || wake.notify_session(&session_id));
            st.runtime_wake.notify_session(&id);
        }
        if let Err(e) = self.sessions.push(SessionEntry::Files(Box::new(fm))) {
            return err_result(e);
        }
        st.focused = Some(id.clone());
        st.sessions_dirty = true;
        OpResult {
            ok: true,
            message: None,
            id: Some(id),
        }
    }

    pub fn files_frame(&self, id: String) -> Option<FileManagerFrame> {
        let slot = self.sessions.get(&id)?;
        let entry = slot.lock();
        let fm = entry.as_files()?;
        Some(build_file_frame(fm))
    }

    pub fn files_revision(&self, id: String) -> u64 {
        let Some(slot) = self.sessions.get(&id) else {
            return 0;
        };
        let entry = slot.lock();
        entry.as_files().map(|fm| fm.revision).unwrap_or(0)
    }

    pub fn files_transfer(&self, id: String) -> Option<TransferData> {
        let slot = self.sessions.get(&id)?;
        let entry = slot.lock();
        let fm = entry.as_files()?;
        Some(build_transfer_data(fm))
    }

    /// Navigate one pane. Local directory enumeration/statvfs runs before
    /// taking the session lock so slow or network-backed mounts never block
    /// ticks or other engine operations.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_navigate(&self, id: String, pane: String, path: String) -> OpResult {
        let Some(kind) = pane_kind(&pane) else {
            return err_result("unknown pane");
        };
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        if matches!(kind, FileActivePane::Remote) {
            {
                let mut entry = slot.lock();
                let Some(fm) = entry.as_files_mut() else {
                    return err_result("file session not found");
                };
                let Some(remote) = fm.remote.as_mut() else {
                    return err_result("no remote pane");
                };
                // Remote listing is asynchronous: keep the current directory
                // visible until the target listing succeeds.
                if path == remote.cwd {
                    remote.pending_navigate = None;
                } else {
                    remote.pending_navigate = Some(path);
                }
                remote.loading = true;
                remote.error = None;
                fm.revision = fm.revision.wrapping_add(1);
                refresh_file_panes(fm);
            }
            self.runtime.lock_recover().sessions_dirty = true;
            return ok_result();
        }
        let target = PathBuf::from(path);
        let listing = match list_local_pane(&target) {
            Ok(listing) => listing,
            Err(e) => return err_result(e),
        };
        {
            let mut entry = slot.lock();
            let Some(fm) = entry.as_files_mut() else {
                return err_result("file session not found");
            };
            match kind {
                FileActivePane::LeftLocal => {
                    let Some(left) = fm.left_local.as_mut() else {
                        return err_result("no left pane");
                    };
                    apply_local_pane_listing(left, target, listing);
                }
                FileActivePane::Right => {
                    apply_local_pane_listing(&mut fm.right, target, listing);
                }
                FileActivePane::Remote => unreachable!(),
            }
            fm.revision = fm.revision.wrapping_add(1);
            refresh_file_panes(fm);
        }
        self.runtime.lock_recover().sessions_dirty = true;
        ok_result()
    }

    pub fn files_refresh(&self, id: String) -> OpResult {
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let mut entry = slot.lock();
        let Some(fm) = entry.as_files_mut() else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        if let Some(remote) = fm.remote.as_mut() {
            remote.loading = true;
        }
        if let Some(left) = fm.left_local.as_mut() {
            left.loading = true;
            left.pending_local = None;
        }
        fm.right.loading = true;
        fm.right.pending_local = None;
        refresh_file_panes(fm);
        ok_result()
    }

    /// Suggestions for the active path bar. Returns full paths (directories
    /// get a trailing separator) capped at 20 entries.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_autocomplete(&self, id: String, pane: String, input: String) -> Vec<String> {
        let (cwd, remote, client) = {
            let Some(slot) = self.sessions.get(&id) else {
                return Vec::new();
            };
            let entry = slot.lock();
            let Some(fm) = entry.as_files() else {
                return Vec::new();
            };
            match pane_kind(&pane) {
                Some(FileActivePane::Remote) => match fm.remote.as_ref() {
                    Some(r) => (r.cwd.clone(), true, Some(r.client.clone())),
                    None => return Vec::new(),
                },
                Some(FileActivePane::LeftLocal) => match fm.left_local.as_ref() {
                    Some(p) => (p.cwd.display().to_string(), false, None),
                    None => return Vec::new(),
                },
                Some(FileActivePane::Right) => (fm.right.cwd.display().to_string(), false, None),
                None => return Vec::new(),
            }
        };
        let (parent, prefix) = split_path_input(&input, &cwd, remote);
        let entries = if remote {
            client
                .and_then(|c| c.list_dir(&parent).ok())
                .unwrap_or_default()
        } else {
            local_fs::list_dir(Path::new(&parent)).unwrap_or_default()
        };
        let prefix_lower = prefix.to_lowercase();
        let mut out: Vec<(bool, String)> = entries
            .into_iter()
            .filter(|e| {
                prefix.is_empty() || e.name.to_lowercase().starts_with(prefix_lower.as_str())
            })
            .map(|e| {
                let path = if remote {
                    join_remote(&parent, &e.name)
                } else {
                    local_fs::join_path(Path::new(&parent), &e.name)
                        .display()
                        .to_string()
                };
                let suffix = if e.is_dir {
                    if remote {
                        "/"
                    } else {
                        std::path::MAIN_SEPARATOR_STR
                    }
                } else {
                    ""
                };
                (!e.is_dir, format!("{path}{suffix}"))
            })
            .collect();
        out.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        out.into_iter().take(20).map(|(_, p)| p).collect()
    }

    /// Recursive name search under the pane cwd. Local walks the filesystem;
    /// remote walks SFTP with a bounded depth/result cap.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_search(
        &self,
        id: String,
        pane: String,
        query: String,
        regex: bool,
        case_sensitive: bool,
        show_hidden: bool,
        recursive: bool,
    ) -> Vec<FileSearchResultData> {
        let filter = rsterm_session_core::ListingFilter {
            query: query.clone(),
            case_sensitive,
            regex,
            show_hidden,
        };
        if query.trim().is_empty() {
            return Vec::new();
        }
        enum SearchSource {
            Remote(Arc<SftpClient>, String),
            Local(PathBuf),
            None,
        }
        let (source, cancel) = {
            let Some(slot) = self.sessions.get(&id) else {
                return Vec::new();
            };
            let mut entry = slot.lock();
            let Some(fm) = entry.as_files_mut() else {
                return Vec::new();
            };
            fm.search_cancel
                .store(false, std::sync::atomic::Ordering::Relaxed);
            let cancel = Arc::clone(&fm.search_cancel);
            let source = match pane_kind(&pane) {
                Some(FileActivePane::Remote) => match fm.remote.as_ref() {
                    Some(remote) => {
                        SearchSource::Remote(Arc::clone(&remote.client), remote.cwd.clone())
                    }
                    None => SearchSource::None,
                },
                Some(FileActivePane::LeftLocal) => match fm.left_local.as_ref() {
                    Some(left) => SearchSource::Local(left.cwd.clone()),
                    None => SearchSource::None,
                },
                Some(FileActivePane::Right) => SearchSource::Local(fm.right.cwd.clone()),
                None => SearchSource::None,
            };
            (source, cancel)
        };
        let mut out = Vec::new();
        let matcher = rsterm_session_core::NameMatcher::new(&filter);
        match source {
            SearchSource::Remote(client, cwd) => {
                walk_remote_search(
                    &client,
                    &cwd,
                    &cwd,
                    &matcher,
                    show_hidden,
                    recursive,
                    &cancel,
                    &mut out,
                    0,
                );
            }
            SearchSource::Local(cwd) => {
                walk_local_search(
                    &cwd,
                    &cwd,
                    &matcher,
                    show_hidden,
                    recursive,
                    &cancel,
                    &mut out,
                    0,
                );
            }
            SearchSource::None => {}
        }
        out.truncate(2000);
        out
    }

    pub fn files_search_cancel(&self, id: String) -> OpResult {
        let Some(slot) = self.sessions.get(&id) else {
            return err_result("file session not found");
        };
        let entry = slot.lock();
        let Some(fm) = entry.as_files() else {
            return err_result("file session not found");
        };
        fm.search_cancel
            .store(true, std::sync::atomic::Ordering::Relaxed);
        ok_result()
    }

    /// List direct children of a folder inside the pane. Used by the inline
    /// folder tree in the Flutter file manager.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_list_children(
        &self,
        id: String,
        pane: String,
        path: String,
    ) -> Vec<FileEntryData> {
        let Some(settings) = self.pane_list_settings(&id, &pane) else {
            return Vec::new();
        };
        settings.list_children(&path).unwrap_or_default()
    }

    /// Bounded batch directory preview for the file-manager grid.
    ///
    /// A single RPC/FFI call fetches previews for up to 12 requested folders;
    /// each preview returns at most `limit` child names (clamped to 1..=8) plus
    /// the total count. Remote SFTP listings run with a concurrency cap of 2
    /// instead of issuing one unbounded readdir per folder from the UI.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_preview_children(
        &self,
        id: String,
        pane: String,
        paths: Vec<String>,
        limit: u32,
    ) -> Vec<DirectoryPreviewData> {
        let Some(settings) = self.pane_list_settings(&id, &pane) else {
            return Vec::new();
        };
        let limit = limit.clamp(1, 8) as usize;
        let mut seen = std::collections::HashSet::new();
        let paths: Vec<String> = paths
            .into_iter()
            .filter(|path| !path.trim().is_empty() && seen.insert(path.clone()))
            .take(12)
            .collect();
        if paths.is_empty() {
            return Vec::new();
        }
        let preview_one = |path: &str| -> DirectoryPreviewData {
            match settings.list_children(path) {
                Ok(entries) => {
                    let total = entries.len();
                    let names = entries
                        .iter()
                        .take(limit)
                        .map(|entry| entry.name.clone())
                        .collect();
                    DirectoryPreviewData {
                        path: path.to_string(),
                        names,
                        total: total.min(u32::MAX as usize) as u32,
                        truncated: total > limit,
                        error: None,
                    }
                }
                Err(error) => DirectoryPreviewData {
                    path: path.to_string(),
                    names: Vec::new(),
                    total: 0,
                    truncated: false,
                    error: Some(error),
                },
            }
        };
        if matches!(settings.source, PaneListSource::Local) || paths.len() == 1 {
            return paths.iter().map(|path| preview_one(path)).collect();
        }
        // Remote listings: at most two concurrent directory reads per batch.
        let mut results: Vec<Option<DirectoryPreviewData>> = vec![None; paths.len()];
        for chunk in (0..paths.len()).collect::<Vec<_>>().chunks(2) {
            std::thread::scope(|scope| {
                let handles: Vec<_> = chunk
                    .iter()
                    .map(|&index| {
                        let path = &paths[index];
                        let preview_one = &preview_one;
                        scope.spawn(move || (index, preview_one(path)))
                    })
                    .collect();
                for handle in handles {
                    if let Ok((index, preview)) = handle.join() {
                        results[index] = Some(preview);
                    }
                }
            });
        }
        results
            .into_iter()
            .enumerate()
            .map(|(index, result)| {
                result.unwrap_or_else(|| DirectoryPreviewData {
                    path: paths[index].clone(),
                    names: Vec::new(),
                    total: 0,
                    truncated: false,
                    error: Some("directory preview failed".into()),
                })
            })
            .collect()
    }
}

enum PaneListSource {
    Remote(Arc<SftpClient>),
    Local,
}

struct PaneListSettings {
    source: PaneListSource,
    sort_key: rsterm_session_core::FileSortKey,
    sort_asc: bool,
    filter: rsterm_session_core::ListingFilter,
}

impl PaneListSettings {
    fn list_children(&self, path: &str) -> Result<Vec<FileEntryData>, String> {
        let entries = match &self.source {
            PaneListSource::Remote(client) => client.list_dir(path)?,
            PaneListSource::Local => local_fs::list_dir(Path::new(path))?,
        };
        let matcher = rsterm_session_core::NameMatcher::new(&self.filter);
        let mut filtered: Vec<_> = entries
            .into_iter()
            .filter(|e| self.filter.show_hidden || !e.name.starts_with('.'))
            .filter(|e| {
                let base = e.name.rsplit(['/', '\\']).next().unwrap_or(e.name.as_str());
                matcher.is_match(base)
            })
            .collect();
        rsterm_session_core::sort_entries(&mut filtered, self.sort_key, self.sort_asc);
        Ok(filtered.iter().map(file_entry_data).collect())
    }
}

impl Engine {
    fn pane_list_settings(&self, id: &str, pane: &str) -> Option<PaneListSettings> {
        let slot = self.sessions.get(id)?;
        let entry = slot.lock();
        let fm = entry.as_files()?;
        let (source, sort_key, sort_asc, case_sensitive, regex, query, hidden) =
            match pane_kind(pane)? {
                FileActivePane::Remote => {
                    let remote = fm.remote.as_ref()?;
                    (
                        PaneListSource::Remote(Arc::clone(&remote.client)),
                        remote.sort_key,
                        remote.sort_asc,
                        remote.filter_case_sensitive,
                        remote.filter_regex,
                        remote.filter.clone(),
                        remote.show_hidden,
                    )
                }
                FileActivePane::LeftLocal => {
                    let pane = fm.left_local.as_ref()?;
                    (
                        PaneListSource::Local,
                        pane.sort_key,
                        pane.sort_asc,
                        pane.filter_case_sensitive,
                        pane.filter_regex,
                        pane.filter.clone(),
                        pane.show_hidden,
                    )
                }
                FileActivePane::Right => (
                    PaneListSource::Local,
                    fm.right.sort_key,
                    fm.right.sort_asc,
                    fm.right.filter_case_sensitive,
                    fm.right.filter_regex,
                    fm.right.filter.clone(),
                    fm.right.show_hidden,
                ),
            };
        Some(PaneListSettings {
            source,
            sort_key,
            sort_asc,
            filter: rsterm_session_core::ListingFilter {
                query,
                case_sensitive,
                regex,
                show_hidden: hidden,
            },
        })
    }
}

impl Engine {
    pub async fn open_file_manager_offload(
        &self,
        connection_id: Option<String>,
        initial_path: Option<String>,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.open_file_manager(connection_id, initial_path)).await
    }

    pub async fn files_navigate_offload(&self, id: String, pane: String, path: String) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.files_navigate(id, pane, path)).await
    }

    pub async fn files_autocomplete_offload(
        &self,
        id: String,
        pane: String,
        input: String,
    ) -> Vec<String> {
        let engine = self.clone();
        super::offload(move || engine.files_autocomplete(id, pane, input)).await
    }

    pub async fn files_search_offload(
        &self,
        id: String,
        pane: String,
        query: String,
        regex: bool,
        case_sensitive: bool,
        show_hidden: bool,
        recursive: bool,
    ) -> Vec<FileSearchResultData> {
        let engine = self.clone();
        super::offload(move || {
            engine.files_search(
                id,
                pane,
                query,
                regex,
                case_sensitive,
                show_hidden,
                recursive,
            )
        })
        .await
    }

    pub async fn files_list_children_offload(
        &self,
        id: String,
        pane: String,
        path: String,
    ) -> Vec<FileEntryData> {
        let engine = self.clone();
        super::offload(move || engine.files_list_children(id, pane, path)).await
    }

    pub async fn files_preview_children_offload(
        &self,
        id: String,
        pane: String,
        paths: Vec<String>,
        limit: u32,
    ) -> Vec<DirectoryPreviewData> {
        let engine = self.clone();
        super::offload(move || engine.files_preview_children(id, pane, paths, limit)).await
    }
}

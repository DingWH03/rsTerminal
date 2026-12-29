//! Session lifecycle: connecting, opening terminals/file managers, focus and teardown.

use super::*;

impl Engine {
    // ───────────────────────── sessions ─────────────────────────

    pub fn connect(&self, connection_id: String) -> OpResult {
        let (config, profile, auth_user, ssh_key, connections, users, ssh_keys) = {
            let st = self.state.lock_recover();
            let Some(config) = st
                .connections
                .iter()
                .find(|c| c.id == connection_id)
                .cloned()
            else {
                return err_result("connection not found");
            };
            let profile = resolve_profile_or_default(&st.profiles, config.profile_id.as_deref());
            let auth_user = config
                .auth_user_id
                .as_ref()
                .and_then(|id| st.users.iter().find(|u| u.id == *id).cloned());
            let ssh_key = auth_user
                .as_ref()
                .and_then(|user| user.ssh_key_id.as_ref())
                .and_then(|id| st.ssh_keys.iter().find(|key| key.id == *id).cloned());
            (
                config,
                profile,
                auth_user,
                ssh_key,
                st.connections.clone(),
                st.users.clone(),
                st.ssh_keys.clone(),
            )
        };
        match open_terminal(
            &config,
            &profile,
            auth_user.as_ref(),
            ssh_key.as_ref(),
            &connections,
            &users,
            &ssh_keys,
        ) {
            Ok(opened) => {
                let mut active =
                    build_active_session(opened, &config, &profile, auth_user.as_ref());
                let id = active.core.id.clone();
                let mut st = self.state.lock_recover();
                active.set_auto_highlight_enabled(st.prefs.general.terminal_auto_highlight);
                st.sessions.push(SessionEntry::Terminal(Box::new(active)));
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    /// Connect using ad-hoc parameters without saving a connection.
    pub fn connect_temporary(&self, data: ConnectionData) -> OpResult {
        let (config, profile, auth_user, ssh_key, connections, users, ssh_keys) = {
            let st = self.state.lock_recover();
            let mut config = connection_from_data(&data);
            if config.conn_type == ConnectionType::Ssh
                && data.auth_user_id.is_none()
                && config
                    .ssh_user
                    .as_deref()
                    .map(str::trim)
                    .unwrap_or("")
                    .is_empty()
            {
                return err_result("SSH username is required");
            }
            config.id = uuid::Uuid::new_v4().to_string();
            if config.name.trim().is_empty() {
                config.name = match config.conn_type {
                    // Keep the temporary SSH name empty so identity defaults to
                    // username@host instead of duplicating host(host).
                    ConnectionType::Ssh => String::new(),
                    ConnectionType::Local => "Local Terminal".to_string(),
                    ConnectionType::Serial => config
                        .serial_port
                        .clone()
                        .unwrap_or_else(|| "Serial".to_string()),
                    ConnectionType::Ble => config
                        .ble_device
                        .clone()
                        .unwrap_or_else(|| "BLE".to_string()),
                };
            }
            if config.env_vars.is_empty() {
                config.env_vars = match config.conn_type {
                    ConnectionType::Local => default_local_env_vars(),
                    ConnectionType::Ssh => default_ssh_env_vars(),
                    _ => HashMap::new(),
                };
            }
            let profile = resolve_profile_or_default(&st.profiles, config.profile_id.as_deref());
            let auth_user = config
                .auth_user_id
                .as_ref()
                .and_then(|id| st.users.iter().find(|u| u.id == *id).cloned());
            let ssh_key = auth_user
                .as_ref()
                .and_then(|user| user.ssh_key_id.as_ref())
                .and_then(|id| st.ssh_keys.iter().find(|key| key.id == *id).cloned());
            (
                config,
                profile,
                auth_user,
                ssh_key,
                st.connections.clone(),
                st.users.clone(),
                st.ssh_keys.clone(),
            )
        };
        match open_terminal(
            &config,
            &profile,
            auth_user.as_ref(),
            ssh_key.as_ref(),
            &connections,
            &users,
            &ssh_keys,
        ) {
            Ok(opened) => {
                let mut active =
                    build_active_session(opened, &config, &profile, auth_user.as_ref());
                active.core.saved_conn_id = None;
                let id = active.core.id.clone();
                let mut st = self.state.lock_recover();
                active.set_auto_highlight_enabled(st.prefs.general.terminal_auto_highlight);
                st.sessions.push(SessionEntry::Terminal(Box::new(active)));
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    /// Open a local terminal with optional ad-hoc shell / working directory.
    pub fn open_local_terminal(
        &self,
        shell: Option<String>,
        working_dir: Option<String>,
    ) -> OpResult {
        let (profile, saved_local) = {
            let st = self.state.lock_recover();
            let saved = if shell.is_none() && working_dir.is_none() {
                st.connections
                    .iter()
                    .find(|c| c.conn_type == ConnectionType::Local)
                    .cloned()
            } else {
                None
            };
            (resolve_profile_or_default(&st.profiles, None), saved)
        };
        let mut config = saved_local.unwrap_or_else(|| {
            let mut config = SavedConnection::new_local("Local Terminal", shell.as_deref());
            // Ad-hoc configs are not persisted; don't pretend they have a saved id.
            config.id.clear();
            config
        });
        if let Some(shell) = shell {
            config.shell = Some(shell);
        }
        if let Some(dir) = working_dir {
            config.working_dir = Some(dir);
        }
        match open_terminal(&config, &profile, None, None, &[], &[], &[]) {
            Ok(opened) => {
                let mut active = build_active_session(opened, &config, &profile, None);
                if config.id.is_empty() {
                    active.core.saved_conn_id = None;
                }
                let id = active.core.id.clone();
                let mut st = self.state.lock_recover();
                active.set_auto_highlight_enabled(st.prefs.general.terminal_auto_highlight);
                st.sessions.push(SessionEntry::Terminal(Box::new(active)));
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn sessions(&self) -> Vec<SessionInfo> {
        let st = self.state.lock_recover();
        st.sessions.iter().map(session_info).collect()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn focus_session(&self, id: String) {
        let mut st = self.state.lock_recover();
        if st.sessions.iter().any(|s| session_id(s) == id) {
            st.focused = Some(id);
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn focused_session_id(&self) -> Option<String> {
        self.state.lock_recover().focused.clone()
    }

    pub fn close_session(&self, id: String) -> OpResult {
        let (result, temp_dirs) = {
            let mut st = self.state.lock_recover();
            if let Some(pos) = st.sessions.iter().position(|s| session_id(s) == id) {
                let mut edit_ids = Vec::new();
                let mut temp_dirs = Vec::new();
                if let SessionEntry::Terminal(t) = &st.sessions[pos] {
                    t.core.handle.close();
                    for open in &t.core.external_opens {
                        if !open.temp_dir.as_os_str().is_empty() {
                            temp_dirs.push(open.temp_dir.clone());
                        }
                    }
                    edit_ids.extend(t.core.text_edits.iter().map(|edit| edit.id.clone()));
                }
                if let SessionEntry::Files(fm) = &st.sessions[pos] {
                    for open in &fm.external_opens {
                        if !open.temp_dir.as_os_str().is_empty() {
                            temp_dirs.push(open.temp_dir.clone());
                        }
                    }
                    edit_ids.extend(fm.text_edits.iter().map(|edit| edit.id.clone()));
                }
                for edit_id in edit_ids {
                    st.edit_monitors.remove(&edit_id);
                }
                let job_ids: Vec<String> = st
                    .file_open_jobs
                    .iter()
                    .filter(|(_, job)| job.session_id == id)
                    .map(|(job_id, _)| job_id.clone())
                    .collect();
                for job_id in job_ids {
                    if let Some(job) = st.file_open_jobs.remove(&job_id)
                        && let Some(dir) = job.discard()
                    {
                        temp_dirs.push(dir);
                    }
                }
                st.file_open_by_session.remove(&id);
                st.sessions.remove(pos);
                st.frame_cache.remove(&id);
                st.sessions_dirty = true;
                if st.focused.as_deref() == Some(id.as_str()) {
                    st.focused = st.sessions.first().map(session_id);
                }
                (ok_result(), temp_dirs)
            } else {
                (err_result("session not found"), Vec::new())
            }
        };
        for dir in temp_dirs {
            let _ = std::fs::remove_dir_all(dir);
        }
        result
    }

    pub fn duplicate_session(&self, id: String) -> OpResult {
        let plan = {
            let st = self.state.lock_recover();
            st.sessions
                .iter()
                .find(|s| session_id(s) == id)
                .map(|s| match s {
                    SessionEntry::Terminal(t) => {
                        (t.core.saved_conn_id.clone(), Some(t.core.conn_type), false)
                    }
                    SessionEntry::Files(f) => (f.saved_conn_id.clone(), None, true),
                })
        };
        match plan {
            Some((Some(conn_id), _, _)) => self.connect(conn_id),
            Some((None, Some(ConnectionType::Local), false)) => {
                self.open_local_terminal(None, None)
            }
            Some((None, _, true)) => self.open_file_manager(None, None),
            _ => err_result("session has no saved connection"),
        }
    }

    /// Advance every session and report changes. Flutter calls this on a timer.
    pub fn tick(&self) -> RuntimeDelta {
        let has_local_terminal = {
            let st = self.state.lock_recover();
            st.sessions.iter().any(|s| {
                matches!(
                    s,
                    SessionEntry::Terminal(t) if t.core.conn_type == ConnectionType::Local
                )
            })
        };
        // Sampling reads /proc and mounts; keep it outside the shared state lock.
        let local_status = if has_local_terminal {
            rsterm_remote::sample_local_status()
        } else {
            None
        };
        let mut st = self.state.lock_recover();
        let mut stale_temp_dirs: Vec<PathBuf> = Vec::new();
        let stale_job_ids: Vec<String> = st
            .file_open_jobs
            .iter()
            .filter(|(_, job)| {
                job.done.load(Ordering::Relaxed)
                    && job.created_at.elapsed() > Duration::from_secs(300)
            })
            .map(|(job_id, _)| job_id.clone())
            .collect();
        for job_id in stale_job_ids {
            if let Some(job) = st.file_open_jobs.remove(&job_id) {
                let session_id = job.session_id.clone();
                if st.file_open_by_session.get(&session_id) == Some(&job_id) {
                    st.file_open_by_session.remove(&session_id);
                }
                if let Some(dir) = job.discard() {
                    stale_temp_dirs.push(dir);
                }
            }
        }
        let State {
            sessions,
            focused,
            sessions_dirty,
            command_finish_seen,
            connections,
            users,
            ssh_keys,
            prefs,
            profiles,
            file_open_jobs,
            edit_monitors,
            host_key_prompts,
            frame_cache,
            ..
        } = &mut *st;
        let auto_highlight_enabled = prefs.general.terminal_auto_highlight;
        let profiles: &[TerminalProfile] = profiles;
        let mut changed_ids = Vec::new();
        let mut closed_ids = Vec::new();
        let mut command_completions = Vec::new();
        let mut has_transfers = false;
        let connections: &[SavedConnection] = connections;
        let users: &[AuthUser] = users;
        let ssh_keys: &[SshKey] = ssh_keys;
        if sessions.is_empty() && file_open_jobs.is_empty() && edit_monitors.is_empty() {
            let sessions_changed = *sessions_dirty;
            *sessions_dirty = false;
            return RuntimeDelta {
                sessions: Vec::new(),
                sessions_changed,
                closed_ids: Vec::new(),
                changed_ids: Vec::new(),
                has_transfers: false,
                command_completions: Vec::new(),
                file_open_jobs: Vec::new(),
                text_edit_events: Vec::new(),
                host_key_prompts: host_key_prompts
                    .iter()
                    .map(|prompt| prompt.data.clone())
                    .collect(),
                focused_session_id: focused.clone(),
            };
        }
        let mut any_terminal_changed = false;

        for entry in sessions.iter_mut() {
            match entry {
                SessionEntry::Terminal(term) => {
                    if term.core.conn_type == ConnectionType::Local
                        && let Some(status) = local_status.clone()
                    {
                        term.core.metrics.apply_agent_status(status);
                    }
                    // Keep OSC 4/10/11/12 query answers aligned with the active
                    // terminal profile before draining freshly received output.
                    let profile =
                        resolve_profile_or_default(profiles, Some(term.view.profile_id.as_str()));
                    let theme = &profile.theme;
                    let fg = (theme.fg.r, theme.fg.g, theme.fg.b);
                    let bg = (theme.bg.r, theme.bg.g, theme.bg.b);
                    let cursor = (theme.cursor.r, theme.cursor.g, theme.cursor.b);
                    let palette = std::array::from_fn(|i| {
                        let c = theme.ansi_color(i as u8);
                        (c.r, c.g, c.b)
                    });
                    term.core
                        .terminal
                        .screen
                        .set_default_theme_colors(fg, bg, cursor, palette);
                    term.set_auto_highlight_enabled(auto_highlight_enabled);
                    for state in term.core.inactive_port_states.values_mut() {
                        state
                            .terminal
                            .screen
                            .set_default_theme_colors(fg, bg, cursor, palette);
                    }
                    let mut action = ConnectionViewAction::None;
                    let mut changed = false;
                    while drain_connection(term, &mut action) {
                        changed = true;
                    }
                    // Coalesce visible-row auto-coloring to the tick boundary so
                    // repeated partial redraws of one row tokenize it only once.
                    term.core.terminal.screen.flush_auto_colors();
                    match action {
                        ConnectionViewAction::CloseSession => {
                            closed_ids.push(term.core.id.clone());
                        }
                        ConnectionViewAction::Reconnect(conn_id) => {
                            changed =
                                reconnect_terminal(term, &conn_id, connections, users, ssh_keys)
                                    || changed;
                        }
                        _ => {}
                    }
                    tick_session_files(term, connections, users, ssh_keys);
                    let finish_seq = term.core.terminal.screen.semantic.command_finish_seq;
                    let previous = command_finish_seen.get(&term.core.id).copied().unwrap_or(0);
                    if finish_seq > previous {
                        command_finish_seen.insert(term.core.id.clone(), finish_seq);
                        command_completions.push(CommandCompletion {
                            session_id: term.core.id.clone(),
                            label: term.tab_label(),
                            conn_type: term.core.conn_type.as_str().to_string(),
                            exit_status: term.core.terminal.screen.semantic.last_exit_status,
                            cwd: term.core.terminal.screen.cwd.clone(),
                        });
                    } else if finish_seq < previous {
                        // A port switch replaces the active Terminal instance.
                        command_finish_seen.insert(term.core.id.clone(), finish_seq);
                    }
                    if changed {
                        term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
                        changed_ids.push(term.core.id.clone());
                        any_terminal_changed = true;
                    }
                }
                SessionEntry::Files(fm) => {
                    let mut changed = refresh_file_panes(fm);
                    if fm.transfer.is_busy() {
                        has_transfers = true;
                        changed = true;
                    }
                    if let Some(done) = fm.transfer.poll() {
                        apply_transfer_done(fm, done);
                        refresh_file_panes(fm);
                        changed = true;
                    }
                    if changed {
                        fm.revision = fm.revision.wrapping_add(1);
                    }
                }
            }
        }

        if any_terminal_changed {
            *sessions_dirty = true;
        }

        if !closed_ids.is_empty() {
            sessions.retain(|s| !closed_ids.iter().any(|id| *id == session_id(s)));
            *sessions_dirty = true;
            if let Some(current) = focused.clone()
                && closed_ids.contains(&current)
            {
                *focused = sessions.first().map(session_id);
            }
            for id in &closed_ids {
                command_finish_seen.remove(id);
                frame_cache.remove(id);
            }
        }

        let file_open_jobs_data: Vec<FileOpenJobData> =
            file_open_jobs.values().map(|job| job.snapshot()).collect();
        let text_edit_events =
            poll_text_edit_monitors(sessions, edit_monitors, prefs.general.monitor_remote_files);

        let sessions_changed = *sessions_dirty;
        let sessions_data = if sessions_changed {
            *sessions_dirty = false;
            sessions.iter().map(session_info).collect()
        } else {
            Vec::new()
        };

        let delta = RuntimeDelta {
            sessions: sessions_data,
            sessions_changed,
            closed_ids,
            changed_ids,
            has_transfers,
            command_completions,
            file_open_jobs: file_open_jobs_data,
            text_edit_events,
            host_key_prompts: host_key_prompts
                .iter()
                .map(|prompt| prompt.data.clone())
                .collect(),
            focused_session_id: focused.clone(),
        };
        drop(st);
        for dir in stale_temp_dirs {
            let _ = std::fs::remove_dir_all(dir);
        }
        delta
    }

    /// Currently pending first-use SSH host key confirmations.
    #[flutter_rust_bridge::frb(sync)]
    pub fn host_key_prompts(&self) -> Vec<HostKeyPromptData> {
        let st = self.state.lock_recover();
        st.host_key_prompts
            .iter()
            .map(|prompt| prompt.data.clone())
            .collect()
    }

    /// Accept or reject a pending first-use SSH host key prompt.
    pub fn resolve_host_key_prompt(&self, id: String, accept: bool) -> OpResult {
        let mut st = self.state.lock_recover();
        let Some(pos) = st
            .host_key_prompts
            .iter()
            .position(|prompt| prompt.data.id == id)
        else {
            return err_result("host key prompt not found or expired");
        };
        let prompt = st.host_key_prompts.remove(pos);
        let _ = prompt.reply.send(accept);
        ok_result()
    }
}

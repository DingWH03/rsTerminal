//! Session lifecycle: connecting, opening terminals/file managers, focus and teardown.

use super::*;

/// Per-session drain limits per tick. Large bursts are processed across
/// multiple immediate wakeups so input, frame fetches and other sessions are
/// never blocked behind one unbounded parse.
pub(crate) const TICK_DRAIN_MAX_BYTES: usize = 64 * 1024;
pub(crate) const TICK_DRAIN_MAX_EVENTS: usize = 256;
/// Bound auto-color tokenization work per dirty terminal tick.
const AUTO_COLOR_MAX_ROWS_PER_TICK: usize = 128;

use rsterm_engine::tick_pool::TickPool;

#[derive(Clone)]
struct TickContext {
    catalog: Arc<Catalog>,
    local_status: Option<RemoteStatus>,
    runtime_wake: Arc<RuntimeWake>,
    input_routes: Arc<Mutex<HashMap<String, InputRoute>>>,
    previous_finish: Arc<HashMap<String, u64>>,
}

enum SessionTickOutcome {
    Terminal {
        id: String,
        changed: bool,
        backlog: bool,
        closed: bool,
        finish: Option<(u64, Option<CommandCompletion>)>,
        info: Option<Box<SessionInfo>>,
    },
    Files {
        changed: bool,
        session_transfers: bool,
    },
    Noop,
}

fn process_session_tick(slot: &SessionSlot, ctx: &TickContext, dirty: bool) -> SessionTickOutcome {
    let id = slot.id.clone();
    struct TerminalPhase {
        changed: bool,
        backlog: bool,
        closed: bool,
        finish: Option<(u64, Option<CommandCompletion>)>,
        auto_jobs: Vec<rsterm_terminal::screen::DirtyAutoJob>,
    }
    let phase = {
        let mut entry = slot.lock();
        match &mut *entry {
            SessionEntry::Files(fm) => {
                let mut changed = refresh_file_panes(fm);
                let session_transfers = fm.transfer.is_busy();
                if session_transfers {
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
                return SessionTickOutcome::Files {
                    changed,
                    session_transfers,
                };
            }
            SessionEntry::Terminal(term) => {
                if term.core.conn_type == ConnectionType::Local
                    && let Some(status) = ctx.local_status.clone()
                {
                    term.core.metrics.apply_agent_status(status);
                }
                let mut changed = false;
                let mut action = ConnectionViewAction::None;
                let mut backlog = false;
                let mut closed = false;
                let mut auto_jobs = Vec::new();
                if dirty {
                    // Keep OSC 4/10/11/12 query answers aligned with the active
                    // terminal profile before draining freshly received output.
                    let profile = resolve_profile_or_default(
                        &ctx.catalog.profiles,
                        Some(term.view.profile_id.as_str()),
                    );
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
                    term.set_auto_highlight_enabled(
                        ctx.catalog.prefs.general.terminal_auto_highlight,
                    );
                    for state in term.core.inactive_port_states.values_mut() {
                        state
                            .terminal
                            .screen
                            .set_default_theme_colors(fg, bg, cursor, palette);
                    }
                    let route_port_before = term.core.active_port;
                    let outcome = drain_connection_budgeted(
                        &mut term.session,
                        &mut action,
                        TICK_DRAIN_MAX_BYTES,
                        TICK_DRAIN_MAX_EVENTS,
                    );
                    changed = outcome.changed;
                    backlog = outcome.more;
                    if term.core.active_port != route_port_before {
                        let route = input_route_for(&term.session);
                        ctx.input_routes.lock_recover().insert(id.clone(), route);
                    }
                    // Snapshot a bounded batch of dirty rows now; tokenization
                    // runs after dropping the session lock so frame reads/fetches
                    // are not blocked. Remaining rows stay dirty for the next tick.
                    let (jobs, auto_backlog) = term
                        .core
                        .terminal
                        .screen
                        .take_dirty_auto_jobs_budgeted(AUTO_COLOR_MAX_ROWS_PER_TICK);
                    auto_jobs = jobs;
                    if auto_backlog {
                        backlog = true;
                    }
                    match action {
                        ConnectionViewAction::CloseSession => closed = true,
                        ConnectionViewAction::Reconnect(conn_id)
                            if reconnect_terminal(
                                &mut term.session,
                                &conn_id,
                                &ctx.catalog.connections,
                                &ctx.catalog.users,
                                &ctx.catalog.ssh_keys,
                            ) =>
                        {
                            changed = true;
                            slot.set_local_terminal(term.core.conn_type == ConnectionType::Local);
                            attach_runtime_wake_for(
                                &ctx.runtime_wake,
                                &term.core.handle.repaint,
                                &id,
                            );
                            ctx.runtime_wake.notify_session(&id);
                            let route = input_route_for(&term.session);
                            ctx.input_routes.lock_recover().insert(id.clone(), route);
                        }
                        _ => {}
                    }
                }
                tick_session_files(
                    &mut term.session,
                    &ctx.catalog.connections,
                    &ctx.catalog.users,
                    &ctx.catalog.ssh_keys,
                );
                if let Some(offset) = slot.take_pending_scroll()
                    && apply_scroll_offset(&mut term.session, slot, offset)
                {
                    changed = true;
                }
                sync_input_cache(slot, &term.session);
                let finish_seq = term.core.terminal.screen.semantic.command_finish_seq;
                let previous = ctx.previous_finish.get(&id).copied().unwrap_or(0);
                let finish = if finish_seq > previous {
                    Some((
                        finish_seq,
                        Some(CommandCompletion {
                            session_id: id.clone(),
                            label: term.tab_label(),
                            conn_type: term.core.conn_type.as_str().to_string(),
                            exit_status: term.core.terminal.screen.semantic.last_exit_status,
                            cwd: term.core.terminal.screen.cwd.clone(),
                        }),
                    ))
                } else if finish_seq < previous {
                    Some((finish_seq, None))
                } else {
                    None
                };
                TerminalPhase {
                    changed,
                    backlog,
                    closed,
                    finish,
                    auto_jobs,
                }
            }
        }
    };

    // Phase 2: run auto-color tokenization outside the session lock.
    let computed: Vec<(
        rsterm_terminal::screen::AutoRowTarget,
        Vec<rsterm_terminal::screen::ComputedAutoRow>,
    )> = phase
        .auto_jobs
        .into_iter()
        .map(|job| {
            let rows = job
                .rows
                .into_iter()
                .map(|snapshot| {
                    let colors = rsterm_terminal::screen::compute_row_auto_colors(&snapshot.cells);
                    rsterm_terminal::screen::ComputedAutoRow {
                        start: snapshot.start,
                        end: snapshot.end,
                        hash: snapshot.hash,
                        colors,
                    }
                })
                .collect();
            (job.target, rows)
        })
        .collect();

    // Phase 3: apply tokenization + publish the new immutable frame snapshot.
    let mut changed = phase.changed;
    let mut backlog = phase.backlog;
    let mut retry_auto = false;
    if !computed.is_empty() || changed {
        let mut entry = slot.lock();
        if let Some(term) = entry.as_terminal_mut() {
            let mut applied_any = false;
            for (target, rows) in &computed {
                if !term
                    .core
                    .terminal
                    .screen
                    .apply_auto_color_job(*target, rows)
                {
                    retry_auto = true;
                } else {
                    applied_any = true;
                }
            }
            if applied_any {
                changed = true;
            }
            if changed {
                term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
                slot.set_frame_revision(term.view.frame_revision);
                if slot.frame_wanted() {
                    let profile = resolve_profile_or_default(
                        &ctx.catalog.profiles,
                        Some(term.view.profile_id.as_str()),
                    );
                    let revision = term.view.frame_revision;
                    let frame = Arc::new(build_frame_cached(
                        &term.session,
                        &mut term.row_cache,
                        &profile,
                        revision,
                        ctx.catalog.prefs.general.terminal_auto_highlight,
                    ));
                    term.frame_cache = Some(CachedTerminalFrame {
                        view_revision: revision,
                        frame: Arc::clone(&frame),
                    });
                    slot.publish_frame(frame, revision);
                }
            }
        }
    }
    if retry_auto {
        backlog = true;
    }
    let info = if changed {
        let entry = slot.lock();
        Some(Box::new(session_info(&entry, slot.number())))
    } else {
        None
    };
    SessionTickOutcome::Terminal {
        id,
        changed,
        backlog,
        closed: phase.closed,
        finish: phase.finish,
        info,
    }
}

fn process_tick_sessions(
    slots: Vec<Arc<SessionSlot>>,
    ctx: &TickContext,
    dirty_sessions: &HashSet<String>,
    dirty_all: bool,
) -> Vec<SessionTickOutcome> {
    if slots.len() <= 1 {
        return slots
            .iter()
            .map(|slot| {
                let dirty = dirty_all || dirty_sessions.contains(slot.id());
                process_session_tick(slot, ctx, dirty)
            })
            .collect();
    }
    let (tx, rx) = std::sync::mpsc::channel();
    let pool = TickPool::global();
    let count = slots.len();
    for (index, slot) in slots.into_iter().enumerate() {
        let dirty = dirty_all || dirty_sessions.contains(slot.id());
        let tx = tx.clone();
        let ctx = ctx.clone();
        pool.execute(move || {
            let outcome = process_session_tick(&slot, &ctx, dirty);
            let _ = tx.send((index, outcome));
        });
    }
    drop(tx);
    let mut ordered: Vec<Option<SessionTickOutcome>> = (0..count).map(|_| None).collect();
    for (index, outcome) in rx {
        if let Some(slot) = ordered.get_mut(index) {
            *slot = Some(outcome);
        }
    }
    ordered
        .into_iter()
        .map(|outcome| outcome.unwrap_or(SessionTickOutcome::Noop))
        .collect()
}

impl Engine {
    // ───────────────────────── sessions ─────────────────────────

    #[flutter_rust_bridge::frb(ignore)]
    pub fn connect(&self, connection_id: String) -> OpResult {
        let catalog = self.catalog_snapshot();
        let (config, profile, auth_user, ssh_key, connections, users, ssh_keys) = {
            let st = &*catalog;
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
                let mut active = build_active_session_with_image_budget(
                    opened,
                    &config,
                    &profile,
                    auth_user.as_ref(),
                    Some(Arc::clone(&self.image_budget)),
                );
                let _ = active
                    .core
                    .terminal
                    .set_scrollback_budget(Arc::clone(&self.scrollback_budget));
                let id = active.core.id.clone();
                let repaint = active.core.handle.repaint.clone();
                active.set_auto_highlight_enabled(catalog.prefs.general.terminal_auto_highlight);
                let route = input_route_for(&active);
                let mut st = self.runtime.lock_recover();
                if let Err(e) = self
                    .sessions
                    .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
                {
                    return err_result(e);
                }
                self.input_routes.lock_recover().insert(id.clone(), route);
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                st.attach_wake(&id, &repaint);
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
    #[flutter_rust_bridge::frb(ignore)]
    pub fn connect_temporary(&self, data: ConnectionData) -> OpResult {
        let catalog = self.catalog_snapshot();
        let (config, profile, auth_user, ssh_key, connections, users, ssh_keys) = {
            let st = &*catalog;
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
                let mut active = build_active_session_with_image_budget(
                    opened,
                    &config,
                    &profile,
                    auth_user.as_ref(),
                    Some(Arc::clone(&self.image_budget)),
                );
                let _ = active
                    .core
                    .terminal
                    .set_scrollback_budget(Arc::clone(&self.scrollback_budget));
                active.core.saved_conn_id = None;
                let id = active.core.id.clone();
                let repaint = active.core.handle.repaint.clone();
                active.set_auto_highlight_enabled(catalog.prefs.general.terminal_auto_highlight);
                let route = input_route_for(&active);
                let mut st = self.runtime.lock_recover();
                if let Err(e) = self
                    .sessions
                    .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
                {
                    return err_result(e);
                }
                self.input_routes.lock_recover().insert(id.clone(), route);
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                st.attach_wake(&id, &repaint);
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
    #[flutter_rust_bridge::frb(ignore)]
    pub fn open_local_terminal(
        &self,
        shell: Option<String>,
        working_dir: Option<String>,
    ) -> OpResult {
        let catalog = self.catalog_snapshot();
        let (profile, saved_local) = {
            let st = &*catalog;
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
                let mut active = build_active_session_with_image_budget(
                    opened,
                    &config,
                    &profile,
                    None,
                    Some(Arc::clone(&self.image_budget)),
                );
                let _ = active
                    .core
                    .terminal
                    .set_scrollback_budget(Arc::clone(&self.scrollback_budget));
                if config.id.is_empty() {
                    active.core.saved_conn_id = None;
                }
                let id = active.core.id.clone();
                let repaint = active.core.handle.repaint.clone();
                active.set_auto_highlight_enabled(catalog.prefs.general.terminal_auto_highlight);
                let route = input_route_for(&active);
                let mut st = self.runtime.lock_recover();
                if let Err(e) = self
                    .sessions
                    .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
                {
                    return err_result(e);
                }
                self.input_routes.lock_recover().insert(id.clone(), route);
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                st.attach_wake(&id, &repaint);
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    pub fn sessions(&self) -> Vec<SessionInfo> {
        self.sessions
            .snapshot()
            .iter()
            .map(|slot| {
                let entry = slot.lock();
                session_info(&entry, slot.number())
            })
            .collect()
    }

    pub fn focus_session(&self, id: String) {
        if self.sessions.get(&id).is_some() {
            self.runtime.lock_recover().focused = Some(id);
        }
    }

    /// Move a session in the ordered session list shared by the active-session
    /// sidebar and the task switcher. The numeric session label stays stable.
    pub fn reorder_session(&self, id: String, index: u32) -> OpResult {
        match self.sessions.move_to(&id, index as usize) {
            Ok(()) => {
                let wake = {
                    let mut st = self.runtime.lock_recover();
                    st.sessions_dirty = true;
                    Arc::clone(&st.runtime_wake)
                };
                wake.notify_session(&id);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    pub fn focused_session_id(&self) -> Option<String> {
        self.runtime.lock_recover().focused.clone()
    }

    /// Remove a session and its dependent resources while the caller holds
    /// the runtime metadata lock. Shared by explicit close and shell exit.
    fn remove_session_state(&self, id: &str, st: &mut RuntimeState) -> Vec<PathBuf> {
        let mut edit_ids = Vec::new();
        let mut temp_dirs = Vec::new();
        if let Some(slot) = self.sessions.get(id) {
            let entry = slot.lock();
            match &*entry {
                SessionEntry::Terminal(t) => {
                    t.core.handle.close();
                    for open in &t.core.external_opens {
                        if !open.temp_dir.as_os_str().is_empty() {
                            temp_dirs.push(open.temp_dir.clone());
                        }
                    }
                    edit_ids.extend(t.core.text_edits.iter().map(|edit| edit.id.clone()));
                }
                SessionEntry::Files(fm) => {
                    for open in &fm.external_opens {
                        if !open.temp_dir.as_os_str().is_empty() {
                            temp_dirs.push(open.temp_dir.clone());
                        }
                    }
                    edit_ids.extend(fm.text_edits.iter().map(|edit| edit.id.clone()));
                }
            }
        }
        temp_dirs.extend(self.take_drag_temp_dirs(id));
        self.remove_drag_streams_for_session(id);
        if !edit_ids.is_empty() {
            let mut monitors = self.monitors.lock_recover();
            for edit_id in edit_ids {
                monitors.remove(&edit_id);
            }
        }
        {
            let mut jobs = self.jobs.lock_recover();
            let job_ids: Vec<String> = jobs
                .jobs
                .iter()
                .filter(|(_, job)| job.session_id == id)
                .map(|(job_id, _)| job_id.clone())
                .collect();
            for job_id in job_ids {
                if let Some(job) = jobs.jobs.remove(&job_id)
                    && let Some(dir) = job.discard()
                {
                    temp_dirs.push(dir);
                }
            }
            jobs.by_session.remove(id);
        }
        let neighbor = {
            let slots = self.sessions.snapshot();
            slots
                .iter()
                .position(|slot| slot.id == id)
                .and_then(|index| {
                    if index > 0 {
                        Some(slots[index - 1].id.clone())
                    } else {
                        slots.get(index + 1).map(|slot| slot.id.clone())
                    }
                })
        };
        self.sessions.remove(id);
        self.remove_input_route(id);
        st.sessions_dirty = true;
        st.session_info_cache.remove(id);
        st.command_finish_seen.remove(id);
        if st.focused.as_deref() == Some(id) {
            st.focused = neighbor;
        }
        temp_dirs
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn close_session(&self, id: String) -> OpResult {
        let temp_dirs = {
            let mut st = self.runtime.lock_recover();
            if self.sessions.get(&id).is_none() {
                return err_result("session not found");
            }
            self.remove_session_state(&id, &mut st)
        };
        for dir in temp_dirs {
            let _ = std::fs::remove_dir_all(dir);
        }
        ok_result()
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn duplicate_session(&self, id: String) -> OpResult {
        let plan = self.sessions.get(&id).map(|slot| {
            let entry = slot.lock();
            match &*entry {
                SessionEntry::Terminal(t) => {
                    (t.core.saved_conn_id.clone(), Some(t.core.conn_type), false)
                }
                SessionEntry::Files(f) => (f.saved_conn_id.clone(), None, true),
            }
        });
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
    #[flutter_rust_bridge::frb(ignore)]
    pub fn tick(&self) -> RuntimeDelta {
        let _tick_guard = self.tick_gate.lock_recover();
        let catalog = self.catalog_snapshot();
        let slots = self.sessions.snapshot();
        for slot in &slots {
            if !slot.frame_wanted() {
                slot.clear_published_frame();
                // Hidden terminals must not retain a second projected grid or
                // row cache; rebuild lazily if they become visible again.
                if let Some(mut entry) = slot.try_lock() {
                    if let Some(term) = entry.as_terminal_mut() {
                        term.frame_cache = None;
                        if term.row_cache.cached_cells() > 0 {
                            term.row_cache = rsterm_terminal::frame::FrameRowCache::new();
                        }
                    }
                }
            }
        }
        let has_local_terminal = slots.iter().any(|slot| slot.is_local_terminal());
        // Sampling reads /proc and mounts; keep it outside all engine locks.
        let local_status = if has_local_terminal {
            rsterm_remote::sample_local_status()
        } else {
            None
        };
        let mut stale_temp_dirs: Vec<PathBuf> = Vec::new();
        let (wake, dirty_sessions, dirty_all, previous_finish) = {
            let st = self.runtime.lock_recover();
            let wake = Arc::clone(&st.runtime_wake);
            let (dirty_sessions, dirty_all) = wake.take_dirty();
            (
                wake,
                dirty_sessions,
                dirty_all,
                Arc::new(st.command_finish_seen.clone()),
            )
        };
        {
            let mut jobs = self.jobs.lock_recover();
            let stale_job_ids: Vec<String> = jobs
                .jobs
                .iter()
                .filter(|(_, job)| job.is_result_expired(OPEN_JOB_RESULT_RETENTION))
                .map(|(job_id, _)| job_id.clone())
                .collect();
            for job_id in stale_job_ids {
                if let Some(job) = jobs.jobs.remove(&job_id) {
                    let session_id = job.session_id.clone();
                    if jobs.by_session.get(&session_id) == Some(&job_id) {
                        jobs.by_session.remove(&session_id);
                    }
                    if let Some(dir) = job.discard() {
                        stale_temp_dirs.push(dir);
                    }
                }
            }
            // Fail unfinished jobs that have been stalled without progress;
            // keep them in the store for this tick's delta so the UI can show
            // the timeout result, then stale cleanup removes them on a later tick.
            for job in jobs.jobs.values() {
                if !job.done.load(Ordering::Relaxed) && job.is_stalled(OPEN_JOB_IDLE_TIMEOUT) {
                    job.mark_timed_out();
                }
            }
        }
        if slots.is_empty()
            && self.jobs.lock_recover().jobs.is_empty()
            && self.monitors.lock_recover().is_empty()
        {
            let st = self.runtime.lock_recover();
            let sessions_changed = st.sessions_dirty;
            let delta = RuntimeDelta {
                sessions: Vec::new(),
                sessions_changed,
                closed_ids: Vec::new(),
                changed_ids: Vec::new(),
                has_transfers: false,
                command_completions: Vec::new(),
                file_open_jobs: Vec::new(),
                text_edit_events: Vec::new(),
                host_key_prompts: self
                    .prompts
                    .lock_recover()
                    .iter()
                    .map(|p| p.data.clone())
                    .collect(),
                focused_session_id: st.focused.clone(),
            };
            drop(st);
            if sessions_changed {
                self.runtime.lock_recover().sessions_dirty = false;
            }
            for dir in stale_temp_dirs {
                let _ = std::fs::remove_dir_all(dir);
            }
            return delta;
        }

        let ctx = TickContext {
            catalog,
            local_status,
            runtime_wake: Arc::clone(&wake),
            input_routes: Arc::clone(&self.input_routes),
            previous_finish,
        };
        let outcomes = process_tick_sessions(slots, &ctx, &dirty_sessions, dirty_all);

        let mut changed_ids = Vec::new();
        let mut closed_ids = Vec::new();
        let mut command_completions = Vec::new();
        let mut backlog_ids = Vec::new();
        let mut any_terminal_changed = false;
        let mut has_transfers = false;
        let (sessions_changed, focused_session_id, sessions_data) = {
            let mut st = self.runtime.lock_recover();
            for outcome in outcomes {
                match outcome {
                    SessionTickOutcome::Terminal {
                        id,
                        changed,
                        backlog,
                        closed,
                        finish,
                        info,
                    } => {
                        if let Some(info) = info {
                            st.session_info_cache.insert(id.clone(), *info);
                        }
                        if let Some((finish_seq, completion)) = finish {
                            st.command_finish_seen.insert(id.clone(), finish_seq);
                            if let Some(completion) = completion {
                                command_completions.push(completion);
                            }
                        }
                        if closed {
                            closed_ids.push(id.clone());
                        }
                        if backlog {
                            backlog_ids.push(id.clone());
                        }
                        if changed {
                            changed_ids.push(id);
                            any_terminal_changed = true;
                        }
                    }
                    SessionTickOutcome::Files {
                        changed,
                        session_transfers,
                    } => {
                        has_transfers |= session_transfers;
                        let _ = changed;
                    }
                    SessionTickOutcome::Noop => {}
                }
            }
            if any_terminal_changed {
                st.sessions_dirty = true;
            }
            if !closed_ids.is_empty() {
                for id in &closed_ids {
                    let mut temp = self.remove_session_state(id, &mut st);
                    stale_temp_dirs.append(&mut temp);
                }
            }
            let sessions_changed = st.sessions_dirty;
            st.sessions_dirty = false;
            let sessions_data = if sessions_changed {
                let slots = self.sessions.snapshot();
                let mut data = Vec::with_capacity(slots.len());
                for slot in slots {
                    if let Some(info) = st.session_info_cache.get(slot.id()) {
                        data.push(info.clone());
                    } else {
                        let entry = slot.lock();
                        let info = session_info(&entry, slot.number());
                        st.session_info_cache
                            .insert(slot.id().to_string(), info.clone());
                        data.push(info);
                    }
                }
                data
            } else {
                Vec::new()
            };
            (sessions_changed, st.focused.clone(), sessions_data)
        };
        let file_open_jobs_data = {
            let jobs = self.jobs.lock_recover();
            jobs.jobs
                .values()
                .map(|job| file_open_job_snapshot(job))
                .collect()
        };
        let text_edit_events = poll_text_edit_monitors(
            &self.monitors,
            ctx.catalog.prefs.general.monitor_remote_files,
        );
        let host_key_prompts = self
            .prompts
            .lock_recover()
            .iter()
            .map(|prompt| prompt.data.clone())
            .collect();
        let delta = RuntimeDelta {
            sessions: sessions_data,
            sessions_changed,
            closed_ids,
            changed_ids,
            has_transfers,
            command_completions,
            file_open_jobs: file_open_jobs_data,
            text_edit_events,
            host_key_prompts,
            focused_session_id,
        };
        for id in backlog_ids {
            wake.notify_session(&id);
        }
        for dir in stale_temp_dirs {
            let _ = std::fs::remove_dir_all(dir);
        }
        delta
    }

    /// Currently pending first-use SSH host key confirmations.
    pub fn host_key_prompts(&self) -> Vec<HostKeyPromptData> {
        let prompts = self.prompts.lock_recover();
        prompts.iter().map(|prompt| prompt.data.clone()).collect()
    }

    /// Accept or reject a pending first-use SSH host key prompt.
    pub fn resolve_host_key_prompt(&self, id: String, accept: bool) -> OpResult {
        let mut prompts = self.prompts.lock_recover();
        let Some(pos) = prompts.iter().position(|prompt| prompt.data.id == id) else {
            return err_result("host key prompt not found or expired");
        };
        let prompt = prompts.remove(pos);
        let _ = prompt.reply.send(accept);
        ok_result()
    }
}

impl Engine {
    /// Offloaded FRB entry for the runtime tick loop. Running ticks on the
    /// blocking pool keeps terminal output/frame progress independent from
    /// other FFI calls that may be waiting on filesystem or SFTP I/O.
    pub async fn tick_offload(&self) -> RuntimeDelta {
        let engine = self.clone();
        super::offload(move || engine.tick()).await
    }

    pub async fn connect_offload(&self, connection_id: String) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.connect(connection_id)).await
    }

    pub async fn connect_temporary_offload(&self, data: ConnectionData) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.connect_temporary(data)).await
    }

    pub async fn open_local_terminal_offload(
        &self,
        shell: Option<String>,
        working_dir: Option<String>,
    ) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.open_local_terminal(shell, working_dir)).await
    }

    pub async fn close_session_offload(&self, id: String) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.close_session(id)).await
    }

    pub async fn duplicate_session_offload(&self, id: String) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.duplicate_session(id)).await
    }
}

#[cfg(test)]
mod tests {
    use super::TickPool;
    use std::sync::{Arc, Condvar, Mutex, mpsc};
    use std::time::{Duration, Instant};

    #[test]
    fn tick_pool_runs_jobs_concurrently() {
        let pool = TickPool::new(2);
        let state = Arc::new((Mutex::new(0usize), Condvar::new()));
        let (done_tx, done_rx) = mpsc::channel();
        for _ in 0..2 {
            let state = Arc::clone(&state);
            let done_tx = done_tx.clone();
            pool.execute(move || {
                let (lock, cv) = &*state;
                let mut active = lock.lock().unwrap();
                *active += 1;
                if *active >= 2 {
                    cv.notify_all();
                } else {
                    let deadline = Instant::now() + Duration::from_secs(2);
                    while *active < 2 {
                        let now = Instant::now();
                        if now >= deadline {
                            break;
                        }
                        let (guard, _) = cv
                            .wait_timeout(active, deadline.saturating_duration_since(now))
                            .unwrap();
                        active = guard;
                    }
                }
                let _ = done_tx.send(*active);
            });
        }
        drop(done_tx);
        let first = done_rx
            .recv_timeout(Duration::from_secs(3))
            .expect("first tick job did not finish");
        let second = done_rx
            .recv_timeout(Duration::from_secs(3))
            .expect("second tick job did not finish");
        assert_eq!(first, 2, "tick workers did not overlap");
        assert_eq!(second, 2, "tick workers did not overlap");
    }
}

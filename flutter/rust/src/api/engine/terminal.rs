//! Terminal frame snapshots and terminal input/resize/selection operations.

use super::*;

const MAX_TERMINAL_ROWS: u32 = 1000;
const MAX_TERMINAL_COLS: u32 = 1000;

impl Engine {
    // ───────────────────────── terminal frames ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_frame(&self, id: String) -> Option<TerminalFrame> {
        self.terminal_frame_arc(&id).map(|frame| (*frame).clone())
    }

    /// Project (or reuse) the cached terminal frame and return a shared handle.
    ///
    /// Server-side callers encode from the shared frame outside the engine
    /// lock and can skip unchanged revisions via
    /// [`Self::terminal_frame_if_changed`] without cloning the cell grid.
    pub(crate) fn terminal_frame_arc(&self, id: &str) -> Option<Arc<TerminalFrame>> {
        self.ensure_terminal_frame(id, None)
    }

    /// Return the cached/shared frame only when its revision differs from
    /// `since_revision`. Used by Web projection refresh to avoid cloning and
    /// re-encoding frames whose revision did not change.
    pub(crate) fn terminal_frame_if_changed(
        &self,
        id: &str,
        since_revision: u64,
    ) -> Option<Arc<TerminalFrame>> {
        self.ensure_terminal_frame(id, Some(since_revision))
    }

    fn ensure_terminal_frame(
        &self,
        id: &str,
        since_revision: Option<u64>,
    ) -> Option<Arc<TerminalFrame>> {
        let mut st = self.state.lock_recover();
        let (profile, auto_highlight, view_revision) = {
            let term = find_terminal(&st.sessions, id)?;
            if since_revision == Some(term.view.frame_revision)
                && st
                    .frame_cache
                    .get(id)
                    .is_some_and(|cached| cached.view_revision == term.view.frame_revision)
            {
                return None;
            }
            let pid = term.view.profile_id.as_str();
            (
                resolve_profile_or_default(&st.profiles, Some(pid)),
                st.prefs.general.terminal_auto_highlight,
                term.view.frame_revision,
            )
        };
        find_terminal_mut(&mut st.sessions, id)?
            .core
            .terminal
            .screen
            .flush_auto_colors();
        let cache_hit = st
            .frame_cache
            .get(id)
            .is_some_and(|cached| cached.view_revision == view_revision);
        if !cache_hit {
            let frame = {
                let term = find_terminal(&st.sessions, id)?;
                build_frame(term, &profile, view_revision, auto_highlight)
            };
            st.frame_cache.insert(
                id.to_string(),
                CachedTerminalFrame {
                    view_revision,
                    frame: Arc::new(frame),
                },
            );
        }
        let cached = st.frame_cache.get(id)?;
        if since_revision == Some(cached.view_revision) {
            return None;
        }
        Some(Arc::clone(&cached.frame))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files_revision(&self, id: String) -> u64 {
        let st = self.state.lock_recover();
        st.sessions
            .iter()
            .find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t.core.files.generation),
                _ => None,
            })
            .unwrap_or(0)
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_bytes(&self, id: String, bytes: Vec<u8>) {
        let st = self.state.lock_recover();
        if let Some(term) = find_terminal(&st.sessions, &id) {
            term.send_active(bytes);
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_text(&self, id: String, text: String) {
        let st = self.state.lock_recover();
        if let Some(term) = find_terminal(&st.sessions, &id) {
            term.send_active(text.into_bytes());
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn paste(&self, id: String, text: String) {
        let mut st = self.state.lock_recover();
        if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            let _ = term.paste_text(&text);
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn resize(&self, id: String, rows: u32, cols: u32) {
        let mut st = self.state.lock_recover();
        if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            let rows = rows.clamp(1, MAX_TERMINAL_ROWS) as usize;
            let cols = cols.clamp(1, MAX_TERMINAL_COLS) as usize;
            if term.view.grid_rows != rows || term.view.grid_cols != cols {
                term.view.grid_rows = rows;
                term.view.grid_cols = cols;
                term.view.layout_font_size = term.view.live_font_size;
                term.core.terminal.resize(rows, cols);
                for state in term.core.inactive_port_states.values_mut() {
                    state.terminal.resize(rows, cols);
                }
                for state in term.view.inactive_port_states.values_mut() {
                    state.scroll_offset = 0;
                }
                term.view.scroll_offset = 0;
                term.view.last_pty_rows = rows as u16;
                term.view.last_pty_cols = cols as u16;
                term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
                term.core.handle.resize(rows as u16, cols as u16);
            }
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn scroll(&self, id: String, offset: u32) -> u32 {
        let mut st = self.state.lock_recover();
        let Some(term) = find_terminal_mut(&mut st.sessions, &id) else {
            return 0;
        };
        let max = term
            .core
            .terminal
            .screen
            .max_scroll_offset(term.view.grid_rows);
        let next = (offset as usize).min(max);
        if next != term.view.scroll_offset {
            term.view.scroll_offset = next;
            term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
        }
        next as u32
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn switch_port(&self, id: String, port: u32) {
        let mut st = self.state.lock_recover();
        let switched = if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            if term.core.active_port != port as u8 {
                term.switch_to_port(port as u8);
                term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
                true
            } else {
                false
            }
        } else {
            false
        };
        if switched {
            st.sessions_dirty = true;
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn selection_text(
        &self,
        id: String,
        start_line: u32,
        start_col: u32,
        end_line: u32,
        end_col: u32,
    ) -> String {
        let st = self.state.lock_recover();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return String::new();
        };
        extract_range_text(
            &term.core.terminal.screen,
            (
                CellPos {
                    line: start_line as usize,
                    col: start_col as usize,
                },
                CellPos {
                    line: end_line as usize,
                    col: end_col as usize,
                },
            ),
        )
    }

    /// Open a validated http(s)/mailto URL with the OS default handler.
    pub fn open_external_url(&self, url: String) -> OpResult {
        match rsterm_platform::open::open_url(&url) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    /// Search the terminal scrollback and visible rows for a query string.
    pub fn terminal_search(
        &self,
        id: String,
        query: String,
        case_sensitive: bool,
    ) -> Vec<TextSearchMatchData> {
        let st = self.state.lock_recover();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return Vec::new();
        };
        rsterm_session_core::search_screen(&term.core.terminal.screen, &query, case_sensitive, 1000)
            .into_iter()
            .map(|m| TextSearchMatchData {
                page_index: m.line as u32,
                offset: m.col as u32,
                length: m.length as u32,
                preview: m.preview,
            })
            .collect()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_mouse(
        &self,
        id: String,
        button: u32,
        col: u32,
        row: u32,
        release: bool,
        motion: bool,
    ) {
        let st = self.state.lock_recover();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return;
        };
        let screen = &term.core.terminal.screen;
        let mut b = button;
        if motion {
            b = b.saturating_add(32);
        }
        let bytes = encode_mouse(screen, b, col as usize, row as usize, release);
        term.send_active(bytes);
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_wheel(&self, id: String, delta: i32) {
        let st = self.state.lock_recover();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return;
        };
        let screen = &term.core.terminal.screen;
        if screen.mouse_tracking_active() {
            let button = if delta > 0 { 64 } else { 65 };
            let count = delta.unsigned_abs().min(8);
            for _ in 0..count {
                let bytes = encode_mouse(screen, button, 0, 0, false);
                term.send_active(bytes);
            }
        }
    }
}

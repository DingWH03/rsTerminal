//! Terminal frame snapshots and terminal input/resize/selection operations.

use super::*;

impl Engine {
    // ───────────────────────── terminal frames ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_frame(&self, id: String) -> Option<TerminalFrame> {
        let mut st = self.state.lock_recover();
        let (profile, auto_highlight, view_revision, config_revision, frame_seq) = {
            let term = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t),
                _ => None,
            })?;
            let pid = term.view.profile_id.as_str();
            (
                resolve_profile_or_default(&st.profiles, Some(pid)),
                st.prefs.general.terminal_auto_highlight,
                term.view.frame_revision,
                st.config_revision,
                st.frame_seq,
            )
        };
        {
            let term = st.sessions.iter_mut().find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t),
                _ => None,
            })?;
            term.core.terminal.screen.flush_auto_colors();
        }
        if let Some(cached) = st.frame_cache.get(&id) {
            if cached.view_revision == view_revision && cached.config_revision == config_revision {
                let mut frame = cached.frame.clone();
                frame.revision = frame_seq;
                return Some(frame);
            }
        }
        let frame = {
            let term = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t),
                _ => None,
            })?;
            build_frame(term, &profile, frame_seq, auto_highlight)
        };
        st.frame_cache.insert(
            id,
            CachedTerminalFrame {
                view_revision,
                config_revision,
                frame: frame.clone(),
            },
        );
        Some(frame)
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
        let resized = if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            let rows = rows.max(1) as usize;
            let cols = cols.max(1) as usize;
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
                true
            } else {
                false
            }
        } else {
            false
        };
        if resized {
            st.frame_seq = st.frame_seq.wrapping_add(1);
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
            st.frame_seq = st.frame_seq.wrapping_add(1);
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
            st.frame_seq = st.frame_seq.wrapping_add(1);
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

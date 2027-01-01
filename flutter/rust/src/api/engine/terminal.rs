//! Terminal frame snapshots and terminal input/resize/selection operations.

use super::*;

const MAX_TERMINAL_ROWS: u32 = 1000;
const MAX_TERMINAL_COLS: u32 = 1000;

impl Engine {
    // ───────────────────────── terminal frames ─────────────────────────

    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_frame(&self, id: String) -> Option<TerminalFrame> {
        self.terminal_frame_arc(&id).map(|frame| (*frame).clone())
    }

    /// Offloaded variant of [`Self::terminal_frame`] so Flutter keeps frame
    /// projection, copying, FFI serialization and session lock waits off both
    /// the UI isolate and the shared FRB worker pool.
    pub async fn terminal_frame_async(&self, id: String) -> Option<TerminalFrame> {
        let engine = self.clone();
        super::offload(move || engine.terminal_frame(id)).await
    }

    /// Fetch the shared PNG bytes for one image content id. The frame only
    /// carries stable content ids so repeated placements share one transfer.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_image(&self, id: String, image_id: u32) -> Option<Vec<u8>> {
        let slot = self.sessions.get(&id)?;
        let entry = slot.lock();
        let term = entry.as_terminal()?;
        term.core
            .terminal
            .screen
            .image_bytes(image_id)
            .map(|bytes| bytes.to_vec())
    }

    /// Offloaded variant of [`Self::terminal_image`] for Flutter/Web adapters.
    pub async fn terminal_image_async(&self, id: String, image_id: u32) -> Option<Vec<u8>> {
        let engine = self.clone();
        super::offload(move || engine.terminal_image(id, image_id)).await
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
        let slot = self.sessions.get(id)?;
        slot.note_frame_request();
        if !slot.has_pending_scroll()
            && let Some(frame) = slot.published_frame()
            && frame.revision == slot.frame_revision()
        {
            if since_revision == Some(frame.revision) {
                return None;
            }
            return Some(frame);
        }
        let catalog = self.catalog_snapshot();
        let mut entry = slot.lock();
        let term = entry.as_terminal_mut()?;
        if let Some(offset) = slot.take_pending_scroll() {
            apply_scroll_offset(&mut term.session, &slot, offset);
        }
        sync_input_cache(&slot, &term.session);
        let view_revision = term.view.frame_revision;
        if since_revision == Some(view_revision)
            && term
                .frame_cache
                .as_ref()
                .is_some_and(|cached| cached.view_revision == view_revision)
        {
            return None;
        }
        let profile =
            resolve_profile_or_default(&catalog.profiles, Some(term.view.profile_id.as_str()));
        let auto_highlight = catalog.prefs.general.terminal_auto_highlight;
        let cache_hit = term
            .frame_cache
            .as_ref()
            .is_some_and(|cached| cached.view_revision == view_revision);
        if !cache_hit {
            let frame = build_frame_cached(
                &term.session,
                &mut term.row_cache,
                &profile,
                view_revision,
                auto_highlight,
            );
            term.frame_cache = Some(CachedTerminalFrame {
                view_revision,
                frame: Arc::new(frame),
            });
        }
        let cached = Arc::clone(&term.frame_cache.as_ref()?.frame);
        slot.publish_frame(Arc::clone(&cached), view_revision);
        if since_revision == Some(view_revision) {
            return None;
        }
        Some(cached)
    }

    /// Lightweight memory accounting snapshot for diagnostics/tests.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn memory_report(&self) -> String {
        let slots = self.sessions.snapshot();
        let mut terminals = 0usize;
        let mut scrollback_bytes = 0usize;
        let mut image_bytes = 0usize;
        let mut row_cache_cells = 0usize;
        let mut cached_frame_cells = 0usize;
        let mut published_frames = 0usize;
        for slot in &slots {
            if slot.published_frame().is_some() {
                published_frames += 1;
            }
            let entry = slot.lock();
            if let SessionEntry::Terminal(term) = &*entry {
                terminals += 1;
                let screen = &term.session.core.terminal.screen;
                scrollback_bytes += screen.scrollback_memory_bytes();
                image_bytes += screen.image_memory_bytes();
                row_cache_cells += term.row_cache.cached_cells();
                if let Some(cache) = &term.frame_cache {
                    cached_frame_cells += cache.frame.cells.len();
                }
            }
        }
        format!(
            "terminals={terminals} scrollback_bytes={scrollback_bytes} image_bytes={image_bytes} row_cache_cells={row_cache_cells} cached_frame_cells={cached_frame_cells} published_frames={published_frames} global_scrollback={}/{} global_images={}/{}",
            self.scrollback_budget.used_bytes(),
            self.scrollback_budget.limit_bytes(),
            self.image_budget.used_bytes(),
            self.image_budget.limit_bytes(),
        )
    }

    pub fn terminal_files_revision(&self, id: String) -> u64 {
        let Some(slot) = self.sessions.get(&id) else {
            return 0;
        };
        let entry = slot.lock();
        entry
            .as_terminal()
            .map(|term| term.core.files.generation)
            .unwrap_or(0)
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_bytes(&self, id: String, bytes: Vec<u8>) {
        if let Some(route) = self.input_routes.lock_recover().get(&id).cloned() {
            route.send(bytes);
            return;
        }
        if let Some(slot) = self.sessions.get(&id) {
            let entry = slot.lock();
            if let Some(term) = entry.as_terminal() {
                term.send_active(bytes);
            }
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_text(&self, id: String, text: String) {
        if let Some(route) = self.input_routes.lock_recover().get(&id).cloned() {
            route.send(text.into_bytes());
            return;
        }
        if let Some(slot) = self.sessions.get(&id) {
            let entry = slot.lock();
            if let Some(term) = entry.as_terminal() {
                term.send_active(text.into_bytes());
            }
        }
    }

    pub fn paste(&self, id: String, text: String) {
        let Some(slot) = self.sessions.get(&id) else {
            return;
        };
        let mut entry = slot.lock();
        if let Some(term) = entry.as_terminal_session_mut() {
            let _ = term.paste_text(&text);
            sync_input_cache(&slot, term);
        }
    }

    /// Update the cell pixel dimensions used for CSI 14/16 t reports.
    pub fn set_terminal_cell_pixels(&self, id: String, width: u32, height: u32) {
        let Some(slot) = self.sessions.get(&id) else {
            return;
        };
        let mut entry = slot.lock();
        if let Some(term) = entry.as_terminal_session_mut() {
            term.core
                .terminal
                .screen
                .set_cell_pixel_size(width.clamp(1, 10_000), height.clamp(1, 10_000));
            for state in term.core.inactive_port_states.values_mut() {
                state
                    .terminal
                    .screen
                    .set_cell_pixel_size(width.clamp(1, 10_000), height.clamp(1, 10_000));
            }
        }
    }

    pub fn resize(&self, id: String, rows: u32, cols: u32) {
        let Some(slot) = self.sessions.get(&id) else {
            return;
        };
        let mut entry = slot.lock();
        if let Some(term) = entry.as_terminal_session_mut() {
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
                slot.set_frame_revision(term.view.frame_revision);
                term.core.handle.resize(rows as u16, cols as u16);
            }
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn scroll(&self, id: String, offset: u32) -> u32 {
        let Some(slot) = self.sessions.get(&id) else {
            return 0;
        };
        let Some(mut entry) = slot.try_lock() else {
            // Session lock is held by a tick/frame worker: remember the latest
            // requested offset and apply it on the next lock acquisition so UI
            // input never blocks the Flutter isolate.
            slot.queue_scroll(offset);
            return offset;
        };
        let Some(term) = entry.as_terminal_session_mut() else {
            return 0;
        };
        apply_scroll_offset(term, &slot, offset);
        term.view.scroll_offset.min(u32::MAX as usize) as u32
    }

    pub fn switch_port(&self, id: String, port: u32) {
        let Some(slot) = self.sessions.get(&id) else {
            return;
        };
        let route = {
            let mut entry = slot.lock();
            let Some(term) = entry.as_terminal_session_mut() else {
                return;
            };
            if term.core.active_port == port as u8 {
                return;
            }
            term.switch_to_port(port as u8);
            term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
            slot.set_frame_revision(term.view.frame_revision);
            sync_input_cache(&slot, term);
            input_route_for(term)
        };
        {
            let mut st = self.runtime.lock_recover();
            st.sessions_dirty = true;
            st.session_info_cache.remove(&id);
        }
        self.input_routes.lock_recover().insert(id, route);
    }

    pub fn selection_text(
        &self,
        id: String,
        start_line: u32,
        start_col: u32,
        end_line: u32,
        end_col: u32,
        rectangular: bool,
    ) -> String {
        let Some(slot) = self.sessions.get(&id) else {
            return String::new();
        };
        let entry = slot.lock();
        let Some(term) = entry.as_terminal() else {
            return String::new();
        };
        let range = (
            CellPos {
                line: start_line as usize,
                col: start_col as usize,
            },
            CellPos {
                line: end_line as usize,
                col: end_col as usize,
            },
        );
        if rectangular {
            rsterm_session_core::extract_rectangular_text(&term.core.terminal.screen, range)
        } else {
            extract_range_text(&term.core.terminal.screen, range)
        }
    }

    /// Open a validated http(s)/mailto URL with the OS default handler.
    pub fn open_external_url(&self, url: String) -> OpResult {
        match rsterm_platform::open::open_url(&url) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    /// Search the terminal scrollback and visible rows for a query string.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn terminal_search(
        &self,
        id: String,
        query: String,
        case_sensitive: bool,
        regex: bool,
    ) -> Vec<TextSearchMatchData> {
        let Some(slot) = self.sessions.get(&id) else {
            return Vec::new();
        };
        let entry = slot.lock();
        let Some(term) = entry.as_terminal() else {
            return Vec::new();
        };
        let screen = &term.core.terminal.screen;
        let matches = if regex {
            rsterm_session_core::search_screen_regex(screen, &query, case_sensitive, 1000)
        } else {
            rsterm_session_core::search_screen(screen, &query, case_sensitive, 1000)
        };
        matches
            .into_iter()
            .map(|m| TextSearchMatchData {
                page_index: m.line as u32,
                offset: m.col as u32,
                length: m.length as u32,
                preview: m.preview,
            })
            .collect()
    }

    /// Offloaded FRB entry for [`Self::terminal_search`].
    pub async fn terminal_search_offload(
        &self,
        id: String,
        query: String,
        case_sensitive: bool,
        regex: bool,
    ) -> Vec<TextSearchMatchData> {
        let engine = self.clone();
        super::offload(move || engine.terminal_search(id, query, case_sensitive, regex)).await
    }

    #[flutter_rust_bridge::frb(sync)]
    #[allow(clippy::too_many_arguments)]
    pub fn send_mouse(
        &self,
        id: String,
        button: u32,
        col: u32,
        row: u32,
        release: bool,
        motion: bool,
        pixel_x: u32,
        pixel_y: u32,
    ) {
        let Some(slot) = self.sessions.get(&id) else {
            return;
        };
        if let Some(route) = self.input_routes.lock_recover().get(&id).cloned() {
            let (_, encoding) = slot.mouse_state();
            route.send(encode_mouse_event(
                encoding,
                button,
                col as usize,
                row as usize,
                release,
                motion,
                pixel_x,
                pixel_y,
            ));
            return;
        }
        if let Some(entry) = slot.try_lock() {
            if let Some(term) = entry.as_terminal() {
                let screen = &term.core.terminal.screen;
                let bytes = encode_mouse_event(
                    screen.mouse_encoding(),
                    button,
                    col as usize,
                    row as usize,
                    release,
                    motion,
                    pixel_x,
                    pixel_y,
                );
                term.send_active(bytes);
            }
        };
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_wheel(&self, id: String, delta: i32) {
        let Some(slot) = self.sessions.get(&id) else {
            return;
        };
        let (active, encoding) = slot.mouse_state();
        if let Some(route) = self.input_routes.lock_recover().get(&id).cloned() {
            if !active {
                return;
            }
            let button = if delta > 0 { 64 } else { 65 };
            let count = delta.unsigned_abs().min(8);
            for _ in 0..count {
                route.send(encode_mouse_event(
                    encoding, button, 0, 0, false, false, 0, 0,
                ));
            }
            return;
        }
        if let Some(entry) = slot.try_lock() {
            if let Some(term) = entry.as_terminal() {
                let screen = &term.core.terminal.screen;
                if screen.mouse_tracking_active() {
                    let button = if delta > 0 { 64 } else { 65 };
                    let count = delta.unsigned_abs().min(8);
                    for _ in 0..count {
                        let bytes = encode_mouse_event(
                            screen.mouse_encoding(),
                            button,
                            0,
                            0,
                            false,
                            false,
                            0,
                            0,
                        );
                        term.send_active(bytes);
                    }
                }
            }
        };
    }
}

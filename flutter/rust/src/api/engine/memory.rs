//! Structured memory diagnostics across terminal, file, editor and connection domains.

use super::*;
use crate::api::types::{MemoryDiagnosticsData, MemorySessionData};
use rsterm_connection::ConnectionInputQueueStats;
use rsterm_fs::FileEntry;
use rsterm_session_core::{FilePaneState, RemotePane, TextEditState, TextSearchCache};
use std::mem::size_of;
use std::time::{SystemTime, UNIX_EPOCH};

impl Engine {
    /// Structured memory/cache snapshot for the settings diagnostics page.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn memory_diagnostics(&self) -> MemoryDiagnosticsData {
        let mut out = MemoryDiagnosticsData {
            captured_at_ms: now_ms(),
            image_budget_used: self.image_budget.used_bytes() as u64,
            image_budget_limit: self.image_budget.limit_bytes() as u64,
            ..Default::default()
        };
        if let Some(rss) = process_rss_bytes() {
            out.process_rss_bytes = rss;
            out.rss_available = true;
        }
        let slots = self.sessions.snapshot();
        out.sessions = slots.len() as u32;
        for slot in &slots {
            let published_frame = slot.published_frame().is_some();
            let entry = slot.lock();
            match &*entry {
                SessionEntry::Terminal(term) => {
                    out.terminal_sessions += 1;
                    if published_frame {
                        out.published_frames += 1;
                    }
                    out.active_connections += 1;
                    let detail = terminal_memory_detail(term, published_frame);
                    accumulate_terminal_memory(&mut out, &detail);
                    out.session_details.push(detail);
                }
                SessionEntry::Files(fm) => {
                    out.file_sessions += 1;
                    let detail = file_manager_memory_detail(fm);
                    accumulate_file_memory(&mut out, &detail);
                    out.session_details.push(detail);
                }
            }
        }
        out.session_details.sort_by(|a, b| {
            b.estimated_bytes
                .cmp(&a.estimated_bytes)
                .then_with(|| a.id.cmp(&b.id))
        });
        out.engine_accounted_bytes = out
            .session_details
            .iter()
            .map(|session| session.estimated_bytes)
            .sum();
        out.accounted_bytes = out.engine_accounted_bytes;
        out
    }

    /// Offloaded FRB entry so collecting diagnostics never blocks the UI isolate.
    pub async fn memory_diagnostics_async(&self) -> MemoryDiagnosticsData {
        let engine = self.clone();
        super::offload(move || engine.memory_diagnostics()).await
    }

    /// Backwards-compatible one-line summary used by older diagnostics/tests.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn memory_report(&self) -> String {
        let data = self.memory_diagnostics();
        format!(
            "terminals={} scrollback_bytes={} image_bytes={} row_cache_cells={} cached_frame_cells={} published_frames={} global_images={}/{}",
            data.terminal_sessions,
            data.scrollback_bytes,
            data.image_bytes,
            data.row_cache_cells,
            data.frame_cache_cells,
            data.published_frames,
            data.image_budget_used,
            data.image_budget_limit,
        )
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_millis().min(u128::from(u64::MAX)) as u64)
        .unwrap_or(0)
}

fn process_rss_bytes() -> Option<u64> {
    #[cfg(any(target_os = "linux", target_os = "android"))]
    {
        let status = std::fs::read_to_string("/proc/self/status").ok()?;
        for line in status.lines() {
            if let Some(rest) = line.strip_prefix("VmRSS:") {
                let kb = rest.split_whitespace().next()?.parse::<u64>().ok()?;
                return Some(kb.saturating_mul(1024));
            }
        }
        None
    }
    #[cfg(not(any(target_os = "linux", target_os = "android")))]
    {
        None
    }
}

fn accumulate_terminal_memory(total: &mut MemoryDiagnosticsData, detail: &MemorySessionData) {
    total.scrollback_lines = total
        .scrollback_lines
        .saturating_add(detail.scrollback_lines);
    total.scrollback_bytes = total
        .scrollback_bytes
        .saturating_add(detail.scrollback_bytes);
    total.image_bytes = total.image_bytes.saturating_add(detail.image_bytes);
    total.row_cache_cells = total.row_cache_cells.saturating_add(detail.row_cache_cells);
    total.row_cache_bytes = total.row_cache_bytes.saturating_add(detail.row_cache_bytes);
    total.frame_cache_cells = total
        .frame_cache_cells
        .saturating_add(detail.frame_cache_cells);
    total.frame_cache_bytes = total
        .frame_cache_bytes
        .saturating_add(detail.frame_cache_bytes);
    if detail.frame_cache_cells > 0 {
        total.cached_frames += 1;
    }
    total.connection_queue_capacity = total
        .connection_queue_capacity
        .saturating_add(detail.connection_queue_capacity);
    total.connection_queued_events = total
        .connection_queued_events
        .saturating_add(detail.connection_queue_events);
    total.connection_queued_bytes = total
        .connection_queued_bytes
        .saturating_add(detail.connection_queue_bytes);
    total.connection_pending_events = total
        .connection_pending_events
        .saturating_add(detail.connection_pending_events);
    total.connection_pending_bytes = total
        .connection_pending_bytes
        .saturating_add(detail.connection_pending_bytes);
    accumulate_file_memory(total, detail);
}

fn accumulate_file_memory(total: &mut MemoryDiagnosticsData, detail: &MemorySessionData) {
    total.file_listing_entries = total
        .file_listing_entries
        .saturating_add(detail.file_listing_entries);
    total.file_listing_bytes = total
        .file_listing_bytes
        .saturating_add(detail.file_listing_bytes);
    total.path_autocomplete_entries = total
        .path_autocomplete_entries
        .saturating_add(detail.path_autocomplete_entries);
    total.path_autocomplete_bytes = total
        .path_autocomplete_bytes
        .saturating_add(detail.path_autocomplete_bytes);
    total.open_text_documents = total
        .open_text_documents
        .saturating_add(detail.open_text_documents);
    total.text_pages = total.text_pages.saturating_add(detail.text_pages);
    total.text_content_bytes = total
        .text_content_bytes
        .saturating_add(detail.text_content_bytes);
    total.text_search_cache_matches = total
        .text_search_cache_matches
        .saturating_add(detail.text_search_cache_matches);
    total.text_search_cache_bytes = total
        .text_search_cache_bytes
        .saturating_add(detail.text_search_cache_bytes);
}

fn terminal_memory_detail(term: &TerminalEntry, published_frame: bool) -> MemorySessionData {
    let name = if term.core.name.trim().is_empty() {
        term.tab_label()
    } else {
        term.core.name.clone()
    };
    let mut detail = MemorySessionData {
        id: term.core.id.clone(),
        name,
        kind: "terminal".to_string(),
        published_frame,
        ..Default::default()
    };
    add_screen_memory(&mut detail, &term.core.terminal.screen);
    for state in term.core.inactive_port_states.values() {
        add_screen_memory(&mut detail, &state.terminal.screen);
    }
    detail.row_cache_cells = term.row_cache.cached_cells() as u64;
    detail.row_cache_bytes = term.row_cache.estimated_bytes() as u64;
    if let Some(cache) = &term.frame_cache {
        detail.frame_cache_cells = cache.frame.cells.len() as u64;
        detail.frame_cache_bytes = estimate_terminal_frame_bytes(&cache.frame) as u64;
    }
    let queue = term.core.handle.input_queue_stats();
    add_connection_memory(&mut detail, queue);
    add_file_entries(&mut detail, term.core.files.entries());
    add_text_edits(&mut detail, &term.core.text_edits);
    finalize_session_bytes(&mut detail);
    detail
}

fn file_manager_memory_detail(fm: &FileManagerSession) -> MemorySessionData {
    let mut detail = MemorySessionData {
        id: fm.id.clone(),
        name: fm.tab_label(),
        kind: "files".to_string(),
        ..Default::default()
    };
    add_pane_memory(&mut detail, &fm.right);
    if let Some(left) = &fm.left_local {
        add_pane_memory(&mut detail, left);
    }
    if let Some(remote) = &fm.remote {
        add_remote_pane_memory(&mut detail, remote);
    }
    add_autocomplete_memory(&mut detail, &fm.path_autocomplete);
    add_text_edits(&mut detail, &fm.text_edits);
    finalize_session_bytes(&mut detail);
    detail
}

fn add_screen_memory(detail: &mut MemorySessionData, screen: &rsterm_terminal::screen::Screen) {
    detail.scrollback_lines = detail
        .scrollback_lines
        .saturating_add(screen.scrollback_lines() as u64);
    detail.scrollback_bytes = detail
        .scrollback_bytes
        .saturating_add(screen.scrollback_memory_bytes() as u64);
    detail.image_bytes = detail
        .image_bytes
        .saturating_add(screen.image_memory_bytes() as u64);
}

fn add_connection_memory(detail: &mut MemorySessionData, queue: ConnectionInputQueueStats) {
    detail.connection_queue_capacity = queue.channel.capacity as u64;
    detail.connection_queue_events = queue.channel.queued_events as u64;
    detail.connection_queue_bytes = queue.channel.queued_bytes as u64;
    detail.connection_pending_events = queue.pending_events as u64;
    detail.connection_pending_bytes = queue.pending_bytes as u64;
}

fn add_pane_memory(detail: &mut MemorySessionData, pane: &FilePaneState) {
    add_file_entries(detail, &pane.all_entries);
    let index_bytes = pane
        .visible_indices
        .capacity()
        .saturating_mul(size_of::<usize>());
    detail.file_listing_bytes = detail.file_listing_bytes.saturating_add(index_bytes as u64);
}

fn add_remote_pane_memory(detail: &mut MemorySessionData, pane: &RemotePane) {
    add_file_entries(detail, &pane.all_entries);
    let index_bytes = pane
        .visible_indices
        .capacity()
        .saturating_mul(size_of::<usize>());
    detail.file_listing_bytes = detail.file_listing_bytes.saturating_add(index_bytes as u64);
}

fn add_file_entries(detail: &mut MemorySessionData, entries: &[FileEntry]) {
    detail.file_listing_entries = detail
        .file_listing_entries
        .saturating_add(entries.len() as u64);
    let bytes = entries.iter().map(estimate_file_entry_bytes).sum::<u64>();
    detail.file_listing_bytes = detail.file_listing_bytes.saturating_add(bytes);
}

fn add_autocomplete_memory(
    detail: &mut MemorySessionData,
    autocomplete: &rsterm_session_core::PathAutocompleteState,
) {
    for (root, entries) in &autocomplete.cache {
        detail.path_autocomplete_entries = detail
            .path_autocomplete_entries
            .saturating_add(1 + entries.len() as u64);
        detail.path_autocomplete_bytes = detail
            .path_autocomplete_bytes
            .saturating_add(root.capacity() as u64)
            .saturating_add(entries.iter().map(estimate_file_entry_bytes).sum::<u64>());
    }
}

fn add_text_edits(detail: &mut MemorySessionData, edits: &[TextEditState]) {
    for edit in edits {
        if let Ok(inner) = edit.inner.lock() {
            detail.open_text_documents = detail.open_text_documents.saturating_add(1);
            detail.text_pages = detail.text_pages.saturating_add(inner.pages.len() as u32);
            let content_bytes = inner
                .pages
                .iter()
                .map(|page| page.capacity())
                .sum::<usize>()
                .saturating_add(inner.pages.capacity() * size_of::<String>())
                .saturating_add(inner.page_newlines.capacity() * size_of::<u32>())
                .saturating_add(inner.page_revisions.capacity() * size_of::<u64>());
            detail.text_content_bytes = detail
                .text_content_bytes
                .saturating_add(content_bytes as u64);
            if let Some(cache) = &inner.search_cache {
                let (matches, bytes) = estimate_search_cache(cache);
                detail.text_search_cache_matches = detail
                    .text_search_cache_matches
                    .saturating_add(matches as u64);
                detail.text_search_cache_bytes =
                    detail.text_search_cache_bytes.saturating_add(bytes as u64);
            }
        }
    }
}

fn estimate_search_cache(cache: &TextSearchCache) -> (usize, usize) {
    let bytes = cache.query.capacity()
        + cache.matches.capacity() * size_of::<rsterm_session_core::TextSearchMatchSpan>()
        + size_of::<TextSearchCache>();
    (cache.matches.len(), bytes)
}

fn estimate_file_entry_bytes(entry: &FileEntry) -> u64 {
    let strings = entry.name.capacity()
        + entry
            .permissions
            .as_ref()
            .map_or(0, |value| value.capacity())
        + entry.owner.as_ref().map_or(0, |value| value.capacity())
        + entry.group.as_ref().map_or(0, |value| value.capacity());
    (size_of::<FileEntry>() + strings) as u64
}

fn estimate_terminal_frame_bytes(frame: &TerminalFrame) -> usize {
    let cells = frame.cells.capacity() * size_of::<TerminalCellData>();
    let clusters = frame.clusters.capacity() * size_of::<TerminalClusterData>()
        + frame
            .clusters
            .iter()
            .map(|cluster| cluster.text.capacity())
            .sum::<usize>();
    let links = frame.links.capacity() * size_of::<TerminalLinkData>()
        + frame
            .links
            .iter()
            .map(|link| link.url.capacity())
            .sum::<usize>();
    let images = frame.images.capacity() * size_of::<TerminalImageData>();
    let bidi = frame.bidi_rows.capacity() * size_of::<TerminalBidiRowData>()
        + frame
            .bidi_rows
            .iter()
            .map(|row| {
                row.visual_to_logical.capacity() * size_of::<u32>()
                    + row.logical_to_visual.capacity() * size_of::<u32>()
                    + row.runs.capacity() * size_of::<TerminalBidiRunData>()
            })
            .sum::<usize>();
    size_of::<TerminalFrame>()
        + cells
        + clusters
        + links
        + images
        + bidi
        + frame.title.capacity()
        + frame.notification_title.capacity()
        + frame.notification_body.capacity()
        + frame.clipboard_text.capacity()
        + frame.pointer_shape.capacity()
}

fn finalize_session_bytes(detail: &mut MemorySessionData) {
    detail.estimated_bytes = detail
        .scrollback_bytes
        .saturating_add(detail.image_bytes)
        .saturating_add(detail.row_cache_bytes)
        .saturating_add(detail.frame_cache_bytes)
        .saturating_add(detail.connection_queue_bytes)
        .saturating_add(detail.connection_pending_bytes)
        .saturating_add(detail.file_listing_bytes)
        .saturating_add(detail.path_autocomplete_bytes)
        .saturating_add(detail.text_content_bytes)
        .saturating_add(detail.text_search_cache_bytes);
}

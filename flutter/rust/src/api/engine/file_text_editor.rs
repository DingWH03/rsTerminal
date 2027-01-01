//! Paginated text edit sessions: page read/write, save, close and search.

use super::*;

impl Engine {
    /// Fetch one page of an open text edit session.
    pub fn files_text_page(&self, id: String, edit_id: String, page_index: u32) -> TextPageData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return TextPageData {
                error: Some("text edit session not found".into()),
                ..Default::default()
            };
        };
        let mut inner = handle.inner.lock_recover();
        let count = inner.pages.len();
        let index = page_index as usize;
        if index >= count {
            return TextPageData {
                index: page_index,
                page_count: count as u32,
                revision: 0,
                size: inner.size,
                modified: inner.modified.clone(),
                error: Some("page out of range".into()),
                ..Default::default()
            };
        }
        inner.release_other_highlights(index);
        inner.start_page_highlight(index, &handle.name);
        TextPageData {
            index: page_index,
            page_count: count as u32,
            content: inner.pages[index].clone(),
            revision: inner.page_revisions.get(index).copied().unwrap_or(1),
            size: inner.size,
            modified: inner.modified.clone(),
            error: None,
        }
    }

    /// Apply a batch of incremental UTF-16 edits to a page working copy and
    /// return compact page metrics. The batch is atomic and bumps the page
    /// revision once, avoiding repeated full-page scans/highlight restarts for
    /// queued keystrokes.
    pub fn files_text_apply_edits(
        &self,
        id: String,
        edit_id: String,
        page_index: u32,
        edits: Vec<TextEditOperationData>,
        expected_revision: u64,
    ) -> TextEditApplyResultData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return TextEditApplyResultData {
                ok: false,
                error: Some("text edit session not found".into()),
                ..Default::default()
            };
        };
        if edits.is_empty() {
            return TextEditApplyResultData {
                ok: false,
                error: Some("edit list is empty".into()),
                ..Default::default()
            };
        }
        let mut inner = handle.inner.lock_recover();
        let index = page_index as usize;
        let current_revision = inner.page_revisions.get(index).copied().unwrap_or(0);
        if index >= inner.pages.len() {
            return TextEditApplyResultData {
                ok: false,
                revision: current_revision,
                error: Some("page out of range".into()),
                ..Default::default()
            };
        }
        if expected_revision == 0 {
            return TextEditApplyResultData {
                ok: false,
                revision: current_revision,
                error: Some("expected revision is required".into()),
                ..Default::default()
            };
        }
        if expected_revision != current_revision {
            return TextEditApplyResultData {
                ok: false,
                revision: current_revision,
                error: Some("edit conflict: page revision changed".into()),
                ..Default::default()
            };
        }
        let mut page = std::mem::take(&mut inner.pages[index]);
        let (mut max_columns, mut max_line_start) =
            if let Some(start) = inner.page_max_line_starts[index] {
                (inner.page_max_columns[index], start)
            } else {
                let (_, max, start) = text_metrics_with_longest_line(&page);
                inner.page_max_columns[index] = max;
                inner.page_max_line_starts[index] = Some(start);
                (max, start)
            };
        let mut newlines = inner.page_newlines[index];
        let mut max_line_touched = false;
        let mut content_changed = false;
        let mut rollback: Vec<(usize, String, usize)> = Vec::new();
        let mut failure: Option<String> = None;
        for edit in &edits {
            let Some(start) = utf16_offset_to_byte(&page, edit.start) else {
                failure = Some("edit start is not on a UTF-16 boundary".into());
                break;
            };
            let Some(end) = utf16_offset_to_byte(&page, edit.end) else {
                failure = Some("edit end is not on a UTF-16 boundary".into());
                break;
            };
            if start > end || end > page.len() {
                failure = Some("edit range is out of bounds".into());
                break;
            }
            if page[start..end] != edit.replacement {
                content_changed = true;
            }
            let removed = page[start..end].to_string();
            let removed_newlines = removed.bytes().filter(|b| *b == b'\n').count() as u32;
            let inserted_newlines = edit.replacement.bytes().filter(|b| *b == b'\n').count() as u32;
            newlines = newlines
                .saturating_sub(removed_newlines)
                .saturating_add(inserted_newlines);
            let max_pos = max_line_start.min(page.len());
            let max_line_start_cur = page[..max_pos]
                .rfind('\n')
                .map(|position| position + 1)
                .unwrap_or(0);
            let max_line_end_cur = page[max_pos..]
                .find('\n')
                .map(|offset| max_pos + offset)
                .unwrap_or(page.len());
            if !max_line_touched {
                let touches = if start == end {
                    start >= max_line_start_cur && start <= max_line_end_cur
                } else {
                    start < max_line_end_cur && end > max_line_start_cur
                };
                if touches {
                    max_line_touched = true;
                }
            }
            let removed_len = end - start;
            let inserted_len = edit.replacement.len();
            page.replace_range(start..end, &edit.replacement);
            rollback.push((start, removed, inserted_len));
            if !max_line_touched {
                if end <= max_line_start_cur {
                    let delta = inserted_len as isize - removed_len as isize;
                    max_line_start = (max_line_start as isize + delta).max(0) as usize;
                }
                let anchor = start.min(page.len());
                let line_start = page[..anchor]
                    .rfind('\n')
                    .map(|position| position + 1)
                    .unwrap_or(0);
                let line_end = page[anchor..]
                    .find('\n')
                    .map(|offset| anchor + offset)
                    .unwrap_or(page.len());
                let columns = text_line_columns(&page[line_start..line_end]);
                if columns > max_columns {
                    max_columns = columns;
                    max_line_start = line_start;
                }
            }
        }
        if let Some(error) = failure {
            for (start, removed, inserted_len) in rollback.into_iter().rev() {
                page.replace_range(start..start + inserted_len, &removed);
            }
            inner.pages[index] = page;
            return TextEditApplyResultData {
                ok: false,
                revision: current_revision,
                error: Some(error),
                ..Default::default()
            };
        }
        if max_line_touched {
            let (lines, max, start) = text_metrics_with_longest_line(&page);
            max_columns = max;
            max_line_start = start;
            newlines = lines.saturating_sub(1);
        }
        inner.pages[index] = page;
        if content_changed {
            inner.mark_page_edited(index, newlines, max_columns, max_line_start);
            inner.start_page_highlight(index, &handle.name);
        } else {
            inner.page_max_columns[index] = max_columns;
            inner.page_max_line_starts[index] = Some(max_line_start);
        }
        let line_count = newlines.saturating_add(1);
        TextEditApplyResultData {
            ok: true,
            revision: if content_changed {
                inner
                    .page_revisions
                    .get(index)
                    .copied()
                    .unwrap_or(current_revision)
            } else {
                current_revision
            },
            line_count,
            newlines,
            max_columns,
            error: None,
        }
    }

    /// Apply one incremental UTF-16 edit to a page working copy and return
    /// compact page metrics without resending the full page from Flutter.
    #[allow(clippy::too_many_arguments)]
    pub fn files_text_apply_edit(
        &self,
        id: String,
        edit_id: String,
        page_index: u32,
        start: u32,
        end: u32,
        replacement: String,
        expected_revision: u64,
    ) -> TextEditApplyResultData {
        self.files_text_apply_edits(
            id,
            edit_id,
            page_index,
            vec![TextEditOperationData {
                start,
                end,
                replacement,
            }],
            expected_revision,
        )
    }

    /// Compute search highlight spans on a page range in Rust (same regex
    /// engine/options as `files_text_search`); Flutter only paints them.
    pub fn files_text_search_highlights(
        &self,
        id: String,
        edit_id: String,
        page_index: u32,
        query: String,
        case_sensitive: bool,
        whole_word: bool,
        use_regex: bool,
        range_start: u32,
        range_end: u32,
        limit: u32,
    ) -> Vec<TextHighlightSpanData> {
        if query.is_empty() || range_end <= range_start {
            return Vec::new();
        }
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return Vec::new();
        };
        let inner = handle.inner.lock_recover();
        let Some(page) = inner.pages.get(page_index as usize) else {
            return Vec::new();
        };
        let options = TextSearchOptions {
            case_sensitive,
            whole_word,
            regex: use_regex,
        };
        let Ok(re) = compile_text_search_regex(&query, options) else {
            return Vec::new();
        };
        let limit = limit.clamp(1, 4000) as usize;
        let Some((byte_start, byte_end, base_utf16)) =
            utf16_range_to_byte(page, range_start, range_end)
        else {
            return Vec::new();
        };
        if byte_start >= byte_end {
            return Vec::new();
        }
        let mut spans = Vec::new();
        scan_text_page_matches(
            &page[byte_start..byte_end],
            &re,
            options.whole_word,
            |_byte_start, _byte_end, offset, length| {
                if spans.len() >= limit {
                    return;
                }
                let start = base_utf16 + offset;
                let end = start.saturating_add(length);
                spans.push(TextHighlightSpanData {
                    start: start as u32,
                    end: end as u32,
                    kind: "search".into(),
                });
            },
        );
        spans
    }

    /// Return per-page newline counts for global line numbering across pages.
    pub fn files_text_layout(&self, id: String, edit_id: String) -> Vec<u32> {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return Vec::new();
        };
        handle.inner.lock_recover().page_newlines.clone()
    }

    /// Query cached syntax tokens for a visible slice of one page.
    ///
    /// The first call starts a background worker that tokenizes the full page
    /// incrementally. Subsequent calls return cached spans immediately and
    /// report whether background processing has finished.
    pub fn files_text_highlight(
        &self,
        id: String,
        edit_id: String,
        page_index: u32,
        range_start: u32,
        range_end: u32,
    ) -> TextHighlightData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return TextHighlightData {
                page_index,
                error: Some("text edit session not found".into()),
                ..Default::default()
            };
        };
        let mut inner = handle.inner.lock_recover();
        let index = page_index as usize;
        let TextEditInner {
            pages,
            page_revisions,
            highlights,
            ..
        } = &mut *inner;
        let (Some(page), Some(revision), Some(highlight)) = (
            pages.get(index),
            page_revisions.get(index).copied(),
            highlights.get_mut(index),
        ) else {
            return TextHighlightData {
                page_index,
                error: Some("page out of range".into()),
                ..Default::default()
            };
        };
        let snapshot = highlight.query(page, &handle.name, revision, range_start, range_end);
        TextHighlightData {
            page_index,
            revision: snapshot.revision,
            spans: snapshot
                .spans
                .into_iter()
                .map(|span| TextHighlightSpanData {
                    start: span.start,
                    end: span.end,
                    kind: span.kind.as_str().to_string(),
                })
                .collect(),
            complete: snapshot.complete,
            truncated: snapshot.truncated,
            error: None,
        }
    }

    /// Save all pages of an open text edit session, with conflict detection.
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_text_save(
        &self,
        id: String,
        edit_id: String,
        expected_size: u64,
        expected_modified: String,
        force: bool,
    ) -> FileSaveResultData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return save_error("text edit session not found");
        };
        let current = if handle.remote {
            let Some(client) = handle.client.as_ref() else {
                return save_error("no remote connection");
            };
            match remote_file_meta(client, &handle.path) {
                Ok(meta) => meta,
                Err(e) => return save_error(&e),
            }
        } else {
            match local_file_meta(Path::new(&handle.path)) {
                Ok(meta) => meta,
                Err(e) => return save_error(&e),
            }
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
        let (content, revisions) = {
            let inner = handle.inner.lock_recover();
            let total = inner.pages.iter().map(String::len).sum::<usize>();
            let mut content = String::with_capacity(total);
            for page in &inner.pages {
                content.push_str(page);
            }
            (content, inner.page_revisions.clone())
        };
        let result = if handle.remote {
            let Some(client) = handle.client.as_ref() else {
                return save_error("no remote connection");
            };
            client
                .write_bytes(&handle.path, content.as_bytes())
                .map_err(|e| e.to_string())
                .and_then(|()| remote_file_meta(client, &handle.path))
        } else {
            rsterm_fs::local::write_file_atomic(Path::new(&handle.path), content.as_bytes())
                .and_then(|()| local_file_meta(Path::new(&handle.path)))
        };
        let (size, modified) = match result {
            Ok((size, modified)) => {
                let mut inner = handle.inner.lock_recover();
                if inner.page_revisions != revisions {
                    return save_error("text changed while saving");
                }
                inner.size = size;
                inner.modified = modified.clone();
                (size, modified)
            }
            Err(e) => return save_error(&e),
        };
        {
            let monitors = self.monitors.lock_recover();
            if let Some(monitor) = monitors.get(&edit_id) {
                let mut m = monitor.lock_recover();
                m.observed_sig = Some((size, modified.clone()));
                m.pending_event = None;
                m.missing = false;
            }
        }
        self.refresh_files_pane(&id, &handle.pane);
        self.refresh_terminal_files(&id);
        FileSaveResultData {
            ok: true,
            conflict: false,
            message: None,
            size,
            modified,
        }
    }

    /// Release a Rust text edit session (working copies are discarded).
    pub fn files_text_close(&self, id: String, edit_id: String) -> OpResult {
        if let Some(slot) = self.sessions.get(&id) {
            let mut entry = slot.lock();
            match &mut *entry {
                SessionEntry::Files(fm) => fm.text_edits.retain(|edit| edit.id != edit_id),
                SessionEntry::Terminal(term) => {
                    term.core.text_edits.retain(|edit| edit.id != edit_id)
                }
            }
        }
        self.monitors.lock_recover().remove(&edit_id);
        ok_result()
    }

    /// Search one page or every page of a text edit session.
    pub fn files_text_search(
        &self,
        id: String,
        edit_id: String,
        query: String,
        case_sensitive: bool,
        whole_word: bool,
        use_regex: bool,
        all_pages: bool,
        page_index: u32,
        offset: u32,
        limit: u32,
    ) -> TextSearchResultData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return TextSearchResultData {
                error: Some("text edit session not found".into()),
                ..Default::default()
            };
        };
        if query.is_empty() {
            return TextSearchResultData::default();
        }
        let mut inner = handle.inner.lock_recover();
        let page_indices: Vec<usize> = if all_pages {
            (0..inner.pages.len()).collect()
        } else {
            vec![page_index as usize]
        };
        if !all_pages && page_index as usize >= inner.pages.len() {
            return TextSearchResultData {
                error: Some("page out of range".into()),
                ..Default::default()
            };
        }
        let options = TextSearchOptions {
            case_sensitive,
            whole_word,
            regex: use_regex,
        };
        let offset = offset as usize;
        let limit = limit.clamp(1, 500) as usize;
        let cache_hit = inner.search_cache.as_ref().is_some_and(|cache| {
            cache.all_pages == all_pages
                && (all_pages || cache.page_index == page_index)
                && cache.query == query
                && cache.case_sensitive == case_sensitive
                && cache.whole_word == whole_word
                && cache.regex == use_regex
        });
        if !cache_hit {
            match build_text_search_cache(
                &inner.pages,
                &page_indices,
                &query,
                options,
                all_pages,
                page_index,
            ) {
                Ok(cache) => inner.search_cache = Some(cache),
                Err(e) => {
                    return TextSearchResultData {
                        error: Some(e),
                        ..Default::default()
                    };
                }
            }
        }
        let cache = inner.search_cache.as_ref().expect("search cache populated");
        if cache.complete || offset.saturating_add(limit) <= cache.matches.len() {
            return text_search_window_from_cache(cache, &inner.pages, offset, limit);
        }
        match search_text_pages_window(&inner.pages, &page_indices, &query, options, offset, limit)
        {
            Ok(result) => result,
            Err(e) => TextSearchResultData {
                error: Some(e),
                ..Default::default()
            },
        }
    }

    pub(super) fn clone_text_edit(&self, id: &str, edit_id: &str) -> Option<TextEditState> {
        let slot = self.sessions.get(id)?;
        let entry = slot.lock();
        match &*entry {
            SessionEntry::Files(fm) if fm.id == id => fm
                .text_edits
                .iter()
                .find(|edit| edit.id == edit_id)
                .cloned(),
            SessionEntry::Terminal(term) if term.core.id == id => term
                .core
                .text_edits
                .iter()
                .find(|edit| edit.id == edit_id)
                .cloned(),
            _ => None,
        }
    }
}

impl Engine {
    pub async fn files_text_save_offload(
        &self,
        id: String,
        edit_id: String,
        expected_size: u64,
        expected_modified: String,
        force: bool,
    ) -> FileSaveResultData {
        let engine = self.clone();
        super::offload(move || {
            engine.files_text_save(id, edit_id, expected_size, expected_modified, force)
        })
        .await
    }
}

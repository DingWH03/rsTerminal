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
        let mut inner = handle.inner.lock().unwrap();
        let count = inner.pages.len();
        let index = page_index as usize;
        if index >= count {
            return TextPageData {
                index: page_index,
                page_count: count as u32,
                size: inner.size,
                modified: inner.modified.clone(),
                error: Some("page out of range".into()),
                ..Default::default()
            };
        }
        inner.start_page_highlight(index, &handle.name);
        TextPageData {
            index: page_index,
            page_count: count as u32,
            content: inner.pages[index].clone(),
            size: inner.size,
            modified: inner.modified.clone(),
            error: None,
        }
    }

    /// Update one page in the working copy (not written to disk until save).
    pub fn files_text_update_page(
        &self,
        id: String,
        edit_id: String,
        page_index: u32,
        content: String,
    ) -> OpResult {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return err_result("text edit session not found");
        };
        let mut inner = handle.inner.lock().unwrap();
        let index = page_index as usize;
        let Some(page) = inner.pages.get_mut(index) else {
            return err_result("page out of range");
        };
        if *page == content {
            return ok_result();
        }
        *page = content;
        inner.search_cache = None;
        let revision = inner
            .page_revisions
            .get(index)
            .copied()
            .unwrap_or(1)
            .wrapping_add(1)
            .max(1);
        if let Some(slot) = inner.page_revisions.get_mut(index) {
            *slot = revision;
        }
        if let Some(highlight) = inner.highlights.get_mut(index) {
            highlight.reset(revision);
        }
        inner.start_page_highlight(index, &handle.name);
        ok_result()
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
        let mut inner = handle.inner.lock().unwrap();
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
            error: None,
        }
    }

    /// Save all pages of an open text edit session, with conflict detection.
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
        let (size, modified) = {
            let mut inner = handle.inner.lock().unwrap();
            let mut content = String::with_capacity(inner.size as usize);
            for page in &inner.pages {
                content.push_str(page);
            }
            let result = if handle.remote {
                let Some(client) = handle.client.as_ref() else {
                    return save_error("no remote connection");
                };
                client
                    .write_bytes(&handle.path, content.as_bytes())
                    .map_err(|e| e.to_string())
                    .and_then(|()| remote_file_meta(client, &handle.path))
            } else {
                std::fs::write(&handle.path, content.as_bytes())
                    .map_err(|e| e.to_string())
                    .and_then(|()| local_file_meta(Path::new(&handle.path)))
            };
            match result {
                Ok((size, modified)) => {
                    inner.size = size;
                    inner.modified = modified.clone();
                    (size, modified)
                }
                Err(e) => return save_error(&e),
            }
        };
        {
            let st = self.state.lock().unwrap();
            if let Some(monitor) = st.edit_monitors.get(&edit_id) {
                let mut m = monitor.lock().unwrap();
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
    #[flutter_rust_bridge::frb(sync)]
    pub fn files_text_close(&self, id: String, edit_id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
            fm.text_edits.retain(|edit| edit.id != edit_id);
        }
        if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            term.core.text_edits.retain(|edit| edit.id != edit_id);
        }
        st.edit_monitors.remove(&edit_id);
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
        let mut inner = handle.inner.lock().unwrap();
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
        let st = self.state.lock().unwrap();
        st.sessions.iter().find_map(|s| match s {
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
        })
    }
}

//! Text file detection, paging, search, decoding and edit-session helpers.

use super::*;
#[allow(unused_imports)]
pub(super) use rsterm_engine::text::{
    MAX_EXTERNAL_OPEN_BYTES, MAX_PAGE_LINE_BYTES, MAX_SEARCH_MATCHES, MAX_TEXT_FILE_BYTES,
    TEXT_PAGE_BYTES, TEXT_PROBE_BYTES, TextSearchOptions, apply_text_edit_in_place,
    build_text_search_cache, check_external_open_size, compile_text_search_regex, decode_text_file,
    local_file_meta, local_file_sig, looks_binary_bytes, read_local_text, read_remote_text,
    remote_file_meta, scan_text_page_matches, sig_string, split_text_pages, text_line_metrics,
    text_line_preview,
};
pub(super) fn poll_external_opens(
    opens: &mut [ExternalOpenState],
    out: &mut Vec<ExternalOpenData>,
    changed_panes: &mut Vec<String>,
) {
    for open in opens {
        let (modified, signature) = match local_file_sig(&open.local_path) {
            Ok(sig) => {
                let changed = open
                    .local_baseline
                    .as_ref()
                    .is_none_or(|base| base.0 != sig.0 || base.1 != sig.1);
                (changed, sig_string(&sig))
            }
            Err(_) => (false, String::new()),
        };
        if modified
            && !open.remote
            && let Ok(sig) = local_file_sig(&open.local_path)
        {
            // Local external files are edited in place; acknowledge the change
            // once so the UI refreshes the pane without prompting.
            open.local_baseline = Some(sig);
            changed_panes.push(open.pane.clone());
        }
        out.push(ExternalOpenData {
            id: open.id.clone(),
            pane: open.pane.clone(),
            name: open.name.clone(),
            local_path: open.local_path.display().to_string(),
            remote: open.remote,
            modified,
            signature,
        });
    }
}

#[allow(clippy::too_many_arguments)]
pub(super) fn build_text_edit(
    pane: &str,
    name: &str,
    remote: bool,
    path: String,
    client: Option<Arc<SftpClient>>,
    content: String,
    size: u64,
    modified: String,
) -> (TextEditState, u32, String) {
    let pages = split_text_pages(content);
    let first_page = pages.first().cloned().unwrap_or_default();
    let page_count = pages.len() as u32;
    let edit_id = uuid::Uuid::new_v4().to_string();
    let state = TextEditState {
        id: edit_id.clone(),
        pane: pane.to_string(),
        name: name.to_string(),
        remote,
        path,
        client,
        inner: Arc::new(Mutex::new(TextEditInner::new(pages, size, modified))),
    };
    if let Ok(mut inner) = state.inner.lock() {
        inner.start_page_highlight(0, &state.name);
    }
    (state, page_count, first_page)
}

#[allow(clippy::too_many_arguments)]
pub(super) fn register_text_edit(
    sessions: &SessionRegistry,
    id: &str,
    pane: &str,
    name: &str,
    remote: bool,
    path: String,
    client: Option<Arc<SftpClient>>,
    content: String,
    size: u64,
    modified: String,
) -> Result<(String, u32, String), String> {
    let (edit, page_count, first_page) =
        build_text_edit(pane, name, remote, path, client, content, size, modified);
    let edit_id = edit.id.clone();
    let Some(slot) = sessions.get(id) else {
        return Err("file session not found".into());
    };
    let mut entry = slot.lock();
    let Some(fm) = entry.as_files_mut() else {
        return Err("file session not found".into());
    };
    fm.text_edits.push(edit);
    Ok((edit_id, page_count, first_page))
}

#[allow(clippy::too_many_arguments)]
pub(super) fn register_terminal_text_edit(
    sessions: &SessionRegistry,
    id: &str,
    name: &str,
    remote: bool,
    path: String,
    client: Option<Arc<SftpClient>>,
    content: String,
    size: u64,
    modified: String,
) -> Result<(String, u32, String), String> {
    let (edit, page_count, first_page) = build_text_edit(
        "terminal", name, remote, path, client, content, size, modified,
    );
    let edit_id = edit.id.clone();
    let Some(slot) = sessions.get(id) else {
        return Err("terminal session not found".into());
    };
    let mut entry = slot.lock();
    let Some(term) = entry.as_terminal_session_mut() else {
        return Err("terminal session not found".into());
    };
    term.core.text_edits.push(edit);
    Ok((edit_id, page_count, first_page))
}

#[cfg(test)]
pub(super) fn apply_text_edit(
    text: &str,
    start_utf16: u32,
    end_utf16: u32,
    replacement: &str,
) -> Result<String, String> {
    let mut out = text.to_owned();
    apply_text_edit_in_place(&mut out, start_utf16, end_utf16, replacement)?;
    Ok(out)
}

pub(super) fn apply_text_edits(
    text: &str,
    edits: &[TextEditOperationData],
) -> Result<String, String> {
    if edits.is_empty() {
        return Err("edit list is empty".into());
    }
    let mut out = text.to_owned();
    for edit in edits {
        apply_text_edit_in_place(&mut out, edit.start, edit.end, &edit.replacement)?;
    }
    Ok(out)
}

#[allow(clippy::too_many_arguments)]
pub(super) fn text_search_window_from_cache(
    cache: &TextSearchCache,
    pages: &[String],
    offset: usize,
    limit: usize,
) -> TextSearchResultData {
    let total = cache.total;
    let end = offset.saturating_add(limit).min(cache.matches.len());
    let matches = if offset >= cache.matches.len() {
        Vec::new()
    } else {
        cache.matches[offset..end]
            .iter()
            .filter_map(|m| {
                let page = pages.get(m.page_index as usize)?;
                Some(TextSearchMatchData {
                    page_index: m.page_index,
                    offset: m.offset,
                    length: m.length,
                    preview: text_line_preview(page, m.byte_start as usize),
                })
            })
            .collect()
    };
    TextSearchResultData {
        truncated: offset > 0 || offset + matches.len() < total as usize,
        total,
        offset: offset as u32,
        limit: limit as u32,
        matches,
        error: None,
    }
}

pub(super) fn search_text_pages_window(
    pages: &[String],
    page_indices: &[usize],
    query: &str,
    options: TextSearchOptions,
    offset: usize,
    limit: usize,
) -> Result<TextSearchResultData, String> {
    let re = compile_text_search_regex(query, options)?;
    let mut matches = Vec::new();
    let mut total = 0u32;
    for &index in page_indices {
        let page = &pages[index];
        scan_text_page_matches(
            page,
            &re,
            options.whole_word,
            |byte_start, _byte_end, offset_utf16, length| {
                let match_index = total as usize;
                total = total.saturating_add(1);
                if match_index >= offset && matches.len() < limit {
                    matches.push(TextSearchMatchData {
                        page_index: index as u32,
                        offset: offset_utf16 as u32,
                        length: length as u32,
                        preview: text_line_preview(page, byte_start),
                    });
                }
            },
        );
    }
    Ok(TextSearchResultData {
        truncated: offset > 0 || offset + matches.len() < total as usize,
        total,
        offset: offset as u32,
        limit: limit as u32,
        matches,
        error: None,
    })
}

#[cfg(test)]
pub(super) fn search_text_page(
    page: &str,
    page_index: usize,
    query: &str,
    options: TextSearchOptions,
    matches: &mut Vec<TextSearchMatchData>,
    total: &mut u32,
) -> Result<(), String> {
    if query.is_empty() {
        return Ok(());
    }
    let pages = [page.to_string()];
    let result = search_text_pages_window(&pages, &[0], query, options, 0, MAX_SEARCH_MATCHES)?;
    *total = result.total;
    for m in result.matches {
        matches.push(TextSearchMatchData {
            page_index: page_index as u32,
            ..m
        });
    }
    Ok(())
}

pub(super) enum FileSource {
    Local(PathBuf),
    Remote(Arc<SftpClient>, String),
}

/// Resolve local symlinks to their target before opening/saving so relative
/// targets (and links into symlinked parent directories) work consistently.
pub(super) fn resolve_local_source_path(path: PathBuf) -> PathBuf {
    let is_symlink = std::fs::symlink_metadata(&path)
        .map(|meta| meta.file_type().is_symlink())
        .unwrap_or(false);
    if is_symlink {
        std::fs::canonicalize(&path).unwrap_or(path)
    } else {
        path
    }
}

pub(super) fn resolve_file_source(
    fm: &FileManagerSession,
    pane: &str,
    name: &str,
) -> Result<FileSource, String> {
    rsterm_fs::validate_relative_path(name)?;
    match pane_kind(pane) {
        Some(FileActivePane::Remote) => {
            let remote = fm
                .remote
                .as_ref()
                .ok_or_else(|| "no remote pane".to_string())?;
            Ok(FileSource::Remote(
                Arc::clone(&remote.client),
                join_remote(&remote.cwd, name),
            ))
        }
        Some(FileActivePane::LeftLocal) => {
            let left = fm
                .left_local
                .as_ref()
                .ok_or_else(|| "no left pane".to_string())?;
            Ok(FileSource::Local(resolve_local_source_path(
                local_fs::join_path(&left.cwd, name),
            )))
        }
        Some(FileActivePane::Right) => Ok(FileSource::Local(resolve_local_source_path(
            local_fs::join_path(&fm.right.cwd, name),
        ))),
        None => Err("unknown pane".into()),
    }
}

pub(super) fn resolve_terminal_file_source(
    term: &ActiveSession,
    name: &str,
) -> Result<FileSource, String> {
    rsterm_fs::validate_relative_path(name)?;
    let cwd = term
        .core
        .files
        .effective_cwd()
        .ok_or_else(|| "current directory not ready".to_string())?
        .to_string();
    match term.core.conn_type {
        ConnectionType::Local => Ok(FileSource::Local(resolve_local_source_path(
            local_fs::join_path(Path::new(&cwd), name),
        ))),
        ConnectionType::Ssh => {
            let client = term
                .core
                .session_sftp
                .clone()
                .ok_or_else(|| "SFTP not connected".to_string())?;
            Ok(FileSource::Remote(client, join_remote(&cwd, name)))
        }
        _ => Err("this session has no filesystem".into()),
    }
}

pub(super) fn file_open_error(pane: &str, name: &str, message: &str) -> FileOpenData {
    FileOpenData {
        kind: "error".into(),
        pane: pane.to_string(),
        name: name.to_string(),
        message: Some(message.to_string()),
        ..Default::default()
    }
}

pub(super) fn save_error(message: &str) -> FileSaveResultData {
    FileSaveResultData {
        ok: false,
        conflict: false,
        message: Some(message.to_string()),
        ..Default::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn external_open_size_limit_accepts_boundary_and_rejects_larger() {
        assert!(check_external_open_size(0).is_ok());
        assert!(check_external_open_size(MAX_EXTERNAL_OPEN_BYTES).is_ok());
        let error = check_external_open_size(MAX_EXTERNAL_OPEN_BYTES + 1).unwrap_err();
        assert!(error.contains("too large"));
    }
}

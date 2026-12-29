//! Text file detection, paging, search, decoding and edit-session helpers.

use super::*;

pub(super) const MAX_TEXT_FILE_BYTES: u64 = 200 * 1024 * 1024;
pub(super) const MAX_EXTERNAL_OPEN_BYTES: u64 = 512 * 1024 * 1024;
pub(super) const TEXT_PROBE_BYTES: u64 = 64 * 1024;
pub(super) const TEXT_PAGE_BYTES: usize = 512 * 1024;
pub(super) const MAX_PAGE_LINE_BYTES: usize = 16 * 1024;
#[cfg(test)]
pub(super) const MAX_SEARCH_MATCHES: usize = 1000;

pub(super) fn check_external_open_size(size: u64) -> Result<(), String> {
    if size > MAX_EXTERNAL_OPEN_BYTES {
        return Err(format!(
            "File is too large to open externally ({size} bytes; limit {MAX_EXTERNAL_OPEN_BYTES} bytes)"
        ));
    }
    Ok(())
}

pub(super) fn split_text_pages(content: String) -> Vec<String> {
    if content.is_empty() {
        return vec![String::new()];
    }
    let mut pages = Vec::new();
    let len = content.len();
    let mut page_start = 0usize;
    let mut cursor = 0usize;

    let push_range = |pages: &mut Vec<String>, start: usize, end: usize| {
        if end > start {
            pages.push(content[start..end].to_string());
        }
    };

    while cursor < len {
        let line_end = content[cursor..]
            .find('\n')
            .map(|pos| cursor + pos + 1)
            .unwrap_or(len);
        let line_len = line_end - cursor;
        if line_len > MAX_PAGE_LINE_BYTES {
            // Do not let an extremely long line force the whole page into a
            // single unbreakable text paragraph; split it at safe boundaries.
            if cursor > page_start {
                push_range(&mut pages, page_start, cursor);
            }
            let mut chunk_start = cursor;
            while line_end - chunk_start > MAX_PAGE_LINE_BYTES {
                let mut cut = (chunk_start + MAX_PAGE_LINE_BYTES).min(line_end);
                while cut > chunk_start && !content.is_char_boundary(cut) {
                    cut -= 1;
                }
                if cut <= chunk_start {
                    cut = line_end;
                }
                push_range(&mut pages, chunk_start, cut);
                chunk_start = cut;
            }
            page_start = chunk_start;
            cursor = line_end;
            continue;
        }
        if cursor > page_start && line_end - page_start > TEXT_PAGE_BYTES {
            push_range(&mut pages, page_start, cursor);
            page_start = cursor;
        }
        cursor = line_end;
        if cursor - page_start >= TEXT_PAGE_BYTES {
            push_range(&mut pages, page_start, cursor);
            page_start = cursor;
        }
    }
    if page_start < len {
        push_range(&mut pages, page_start, len);
    }
    if pages.is_empty() {
        pages.push(String::new());
    }
    pages
}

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
    state: &Mutex<State>,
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
    let mut st = state.lock_recover();
    let Some(fm) = find_files_mut(&mut st.sessions, id) else {
        return Err("file session not found".into());
    };
    fm.text_edits.push(edit);
    Ok((edit_id, page_count, first_page))
}

#[allow(clippy::too_many_arguments)]
pub(super) fn register_terminal_text_edit(
    state: &Mutex<State>,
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
    let mut st = state.lock_recover();
    let Some(term) = find_terminal_mut(&mut st.sessions, id) else {
        return Err("terminal session not found".into());
    };
    term.core.text_edits.push(edit);
    Ok((edit_id, page_count, first_page))
}

pub(super) fn utf16_offset_to_byte(text: &str, offset: u32) -> Option<usize> {
    let target = offset as usize;
    let mut units = 0usize;
    for (byte_index, ch) in text.char_indices() {
        if units == target {
            return Some(byte_index);
        }
        let len = ch.len_utf16();
        if units + len > target {
            return None;
        }
        units += len;
    }
    (units == target).then_some(text.len())
}

pub(super) fn apply_text_edit_in_place(
    text: &mut String,
    start_utf16: u32,
    end_utf16: u32,
    replacement: &str,
) -> Result<(), String> {
    if start_utf16 > end_utf16 {
        return Err("edit start is after end".into());
    }
    let start = utf16_offset_to_byte(text, start_utf16)
        .ok_or_else(|| "edit start is not on a UTF-16 boundary".to_string())?;
    let end = utf16_offset_to_byte(text, end_utf16)
        .ok_or_else(|| "edit end is not on a UTF-16 boundary".to_string())?;
    if start > end || end > text.len() {
        return Err("edit range is out of bounds".into());
    }
    text.replace_range(start..end, replacement);
    Ok(())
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

/// Line count and display column width matching Flutter's editor metric rules
/// (tabs to next 4-column stop, wide/non-ASCII UTF-16 units count as 2 columns).
pub(super) fn text_line_metrics(text: &str) -> (u32, u32) {
    let mut lines = 1u32;
    let mut columns = 0u32;
    let mut max_columns = 0u32;
    for ch in text.chars() {
        match ch {
            '\n' => {
                max_columns = max_columns.max(columns);
                lines = lines.saturating_add(1);
                columns = 0;
            }
            '\t' => columns += 4 - (columns % 4),
            '\r' => {}
            _ => {
                let width = if ch as u32 > 0x7f {
                    2 * ch.len_utf16() as u32
                } else {
                    1
                };
                columns += width;
            }
        }
    }
    max_columns = max_columns.max(columns);
    (lines, max_columns)
}

#[derive(Clone, Copy)]
pub(super) struct TextSearchOptions {
    pub(super) case_sensitive: bool,
    pub(super) whole_word: bool,
    pub(super) regex: bool,
}

pub(super) fn is_word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

pub(super) const MAX_CACHED_SEARCH_MATCHES: usize = 200_000;

pub(super) fn compile_text_search_regex(
    query: &str,
    options: TextSearchOptions,
) -> Result<regex::Regex, String> {
    let raw_pattern = if options.regex {
        query.to_string()
    } else {
        regex::escape(query)
    };
    let pattern = if options.case_sensitive {
        raw_pattern
    } else {
        format!("(?i){raw_pattern}")
    };
    regex::Regex::new(&pattern).map_err(|e| format!("Invalid regex: {e}"))
}

pub(super) fn scan_text_page_matches(
    page: &str,
    re: &regex::Regex,
    whole_word: bool,
    mut on_match: impl FnMut(usize, usize, usize, usize),
) {
    let mut byte_cursor = 0usize;
    let mut utf16_cursor = 0usize;
    for m in re.find_iter(page) {
        let start = m.start();
        let end = m.end();
        if start == end {
            continue;
        }
        if whole_word {
            let before_word = page[..start].chars().next_back().is_some_and(is_word_char);
            let after_word = page[end..].chars().next().is_some_and(is_word_char);
            if before_word || after_word {
                continue;
            }
        }
        if start < byte_cursor {
            continue;
        }
        if start > byte_cursor {
            utf16_cursor += page[byte_cursor..start]
                .chars()
                .map(char::len_utf16)
                .sum::<usize>();
        }
        let match_len: usize = page[start..end].chars().map(char::len_utf16).sum();
        on_match(start, end, utf16_cursor, match_len);
        utf16_cursor += match_len;
        byte_cursor = end;
    }
}

#[allow(clippy::too_many_arguments)]
pub(super) fn build_text_search_cache(
    pages: &[String],
    page_indices: &[usize],
    query: &str,
    options: TextSearchOptions,
    all_pages: bool,
    page_index: u32,
) -> Result<TextSearchCache, String> {
    let re = compile_text_search_regex(query, options)?;
    let mut cache = TextSearchCache {
        query: query.to_string(),
        case_sensitive: options.case_sensitive,
        whole_word: options.whole_word,
        regex: options.regex,
        all_pages,
        page_index,
        matches: Vec::new(),
        total: 0,
        complete: true,
    };
    for &index in page_indices {
        let page = &pages[index];
        scan_text_page_matches(
            page,
            &re,
            options.whole_word,
            |byte_start, byte_end, offset, length| {
                cache.total = cache.total.saturating_add(1);
                if cache.matches.len() < MAX_CACHED_SEARCH_MATCHES {
                    cache.matches.push(TextSearchMatchSpan {
                        page_index: index as u32,
                        byte_start: byte_start as u32,
                        byte_end: byte_end as u32,
                        offset: offset as u32,
                        length: length as u32,
                    });
                } else {
                    cache.complete = false;
                }
            },
        );
    }
    Ok(cache)
}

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

pub(super) fn text_line_preview(page: &str, byte_index: usize) -> String {
    let line_start = page[..byte_index].rfind('\n').map(|p| p + 1).unwrap_or(0);
    let line_end = page[byte_index..]
        .find('\n')
        .map(|p| byte_index + p)
        .unwrap_or(page.len());
    let line = page[line_start..line_end].trim_end_matches('\r');
    if line.char_indices().nth(140).is_some() {
        let cut = line
            .char_indices()
            .nth(139)
            .map(|(index, _)| index)
            .unwrap_or(line.len());
        format!("{}…", &line[..cut])
    } else {
        line.to_string()
    }
}

pub(super) fn split_stem_ext(name: &str) -> (String, String) {
    if let Some(dot) = name.rfind('.')
        && dot > 0
        && dot + 1 < name.len()
    {
        return (name[..dot].to_string(), name[dot..].to_string());
    }
    (name.to_string(), String::new())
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

pub(super) fn looks_binary_bytes(bytes: &[u8]) -> bool {
    if bytes.contains(&0) {
        return true;
    }
    let total = bytes.len();
    if total == 0 {
        return false;
    }
    let control = bytes
        .iter()
        .filter(|&&b| b < 0x20 && !matches!(b, b'\n' | b'\r' | b'\t'))
        .count();
    control * 20 > total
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

pub(super) fn decode_text_file(bytes: Vec<u8>) -> Option<String> {
    if bytes.len() as u64 > MAX_TEXT_FILE_BYTES {
        return None;
    }
    let mut text = String::from_utf8(bytes).ok()?;
    if text.contains('\0') {
        return None;
    }
    if text.starts_with('\u{feff}') {
        text.replace_range(0..'\u{feff}'.len_utf8(), "");
    }
    Some(text)
}

pub(super) fn read_local_text(path: &Path, size: u64) -> Result<Option<String>, String> {
    use std::io::Read;
    if size > MAX_TEXT_FILE_BYTES {
        return Ok(None);
    }
    let mut file = std::fs::File::open(path).map_err(|e| e.to_string())?;
    let probe_len = size.min(TEXT_PROBE_BYTES) as usize;
    let mut bytes = vec![0u8; probe_len];
    file.read_exact(&mut bytes).map_err(|e| e.to_string())?;
    if looks_binary_bytes(&bytes) {
        return Ok(None);
    }
    file.read_to_end(&mut bytes).map_err(|e| e.to_string())?;
    Ok(decode_text_file(bytes))
}

pub(super) fn read_remote_text(
    client: &SftpClient,
    path: &str,
    size: u64,
) -> Result<Option<String>, String> {
    if size > MAX_TEXT_FILE_BYTES {
        return Ok(None);
    }
    if size <= TEXT_PROBE_BYTES {
        let bytes = if size == 0 {
            Vec::new()
        } else {
            client.read_bytes(path, size)?
        };
        if looks_binary_bytes(&bytes) {
            return Ok(None);
        }
        return Ok(decode_text_file(bytes));
    }
    let probe = client.read_bytes(path, TEXT_PROBE_BYTES)?;
    if looks_binary_bytes(&probe) {
        return Ok(None);
    }
    let bytes = client.read_bytes(path, size)?;
    Ok(decode_text_file(bytes))
}

pub(super) fn local_file_meta(path: &Path) -> Result<(u64, String), String> {
    let info = entry_info::local_entry_info(path)?;
    Ok((info.size, info.modified))
}

pub(super) fn remote_file_meta(client: &SftpClient, path: &str) -> Result<(u64, String), String> {
    let info = client.entry_info(path)?;
    Ok((info.size, info.modified))
}

pub(super) fn local_file_sig(path: &Path) -> Result<(u64, Option<std::time::SystemTime>), String> {
    let meta = std::fs::metadata(path).map_err(|e| e.to_string())?;
    Ok((meta.len(), meta.modified().ok()))
}

pub(super) fn sig_string(sig: &(u64, Option<std::time::SystemTime>)) -> String {
    let nanos = sig
        .1
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{}:{nanos}", sig.0)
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

//! Plain-text detection, paging, search scanning, decoding and encoding helpers.

use std::path::Path;

use rsterm_fs::entry_info;
use rsterm_fs::sftp::SftpClient;
use rsterm_session_core::{TextSearchCache, TextSearchMatchSpan};

pub const MAX_TEXT_FILE_BYTES: u64 = 200 * 1024 * 1024;
pub const MAX_EXTERNAL_OPEN_BYTES: u64 = 512 * 1024 * 1024;
pub const TEXT_PROBE_BYTES: u64 = 64 * 1024;
pub const TEXT_PAGE_BYTES: usize = 2 * 1024 * 1024;
pub const MAX_PAGE_LINE_BYTES: usize = 256 * 1024;
pub const MAX_SEARCH_MATCHES: usize = 1000;
const MAX_CACHED_SEARCH_MATCHES: usize = 200_000;

#[derive(Clone, Copy)]
pub struct TextSearchOptions {
    pub case_sensitive: bool,
    pub whole_word: bool,
    pub regex: bool,
}

pub fn check_external_open_size(size: u64) -> Result<(), String> {
    if size > MAX_EXTERNAL_OPEN_BYTES {
        return Err(format!(
            "File is too large to open externally ({size} bytes; limit {MAX_EXTERNAL_OPEN_BYTES} bytes)"
        ));
    }
    Ok(())
}

pub fn split_text_pages(content: String) -> Vec<String> {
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

pub fn utf16_offset_to_byte(text: &str, offset: u32) -> Option<usize> {
    let target = offset as usize;
    if text.is_ascii() {
        return (target <= text.len()).then_some(target);
    }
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

pub fn apply_text_edit_in_place(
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

pub fn utf16_range_to_byte(text: &str, start: u32, end: u32) -> Option<(usize, usize, usize)> {
    if end < start {
        return None;
    }
    if text.is_ascii() {
        let start = start as usize;
        let end = end as usize;
        return (start <= end && end <= text.len()).then_some((start, end, start));
    }
    let mut units = 0usize;
    let mut start_byte = None;
    let mut end_byte = None;
    if start == 0 {
        start_byte = Some(0);
    }
    if end == 0 {
        end_byte = Some(0);
    }
    for (byte_index, ch) in text.char_indices() {
        if units == start as usize && start_byte.is_none() {
            start_byte = Some(byte_index);
        }
        if units == end as usize && end_byte.is_none() {
            end_byte = Some(byte_index);
        }
        units += ch.len_utf16();
        if units > end as usize {
            break;
        }
    }
    if units == start as usize && start_byte.is_none() {
        start_byte = Some(text.len());
    }
    if units == end as usize && end_byte.is_none() {
        end_byte = Some(text.len());
    }
    match (start_byte, end_byte) {
        (Some(start_byte), Some(end_byte)) if start_byte <= end_byte => {
            Some((start_byte, end_byte, start as usize))
        }
        _ => None,
    }
}

pub fn text_line_columns(line: &str) -> u32 {
    let mut columns = 0u32;
    for ch in line.chars() {
        match ch {
            '\t' => columns += 4 - (columns % 4),
            '\r' => {}
            _ => {
                columns += if ch as u32 > 0x7f {
                    2 * ch.len_utf16() as u32
                } else {
                    1
                };
            }
        }
    }
    columns
}

/// Compute line count, max display columns, and the byte offset of the first
/// line reaching that maximum.
pub fn text_metrics_with_longest_line(text: &str) -> (u32, u32, usize) {
    let mut lines = 1u32;
    let mut columns = 0u32;
    let mut max_columns = 0u32;
    let mut line_start = 0usize;
    let mut max_line_start = 0usize;
    for (index, ch) in text.char_indices() {
        match ch {
            '\n' => {
                if columns > max_columns {
                    max_columns = columns;
                    max_line_start = line_start;
                }
                lines = lines.saturating_add(1);
                columns = 0;
                line_start = index + 1;
            }
            '\t' => columns += 4 - (columns % 4),
            '\r' => {}
            _ => {
                columns += if ch as u32 > 0x7f {
                    2 * ch.len_utf16() as u32
                } else {
                    1
                };
            }
        }
    }
    if columns > max_columns {
        max_columns = columns;
        max_line_start = line_start;
    }
    (lines, max_columns, max_line_start)
}

pub fn text_line_metrics(text: &str) -> (u32, u32) {
    let (lines, max_columns, _) = text_metrics_with_longest_line(text);
    (lines, max_columns)
}

pub fn is_word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

pub fn compile_text_search_regex(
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

pub fn scan_text_page_matches(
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

pub fn build_text_search_cache(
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

pub fn text_line_bounds(page: &str, byte_index: usize) -> (usize, usize) {
    let byte_index = byte_index.min(page.len());
    let line_start = page[..byte_index].rfind('\n').map(|p| p + 1).unwrap_or(0);
    let line_end = page[byte_index..]
        .find('\n')
        .map(|p| byte_index + p)
        .unwrap_or(page.len());
    (line_start, line_end)
}

pub fn text_line_preview_range(page: &str, line_start: usize, line_end: usize) -> String {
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

pub fn text_line_preview(page: &str, byte_index: usize) -> String {
    let (line_start, line_end) = text_line_bounds(page, byte_index);
    text_line_preview_range(page, line_start, line_end)
}

pub fn looks_binary_bytes(bytes: &[u8]) -> bool {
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

pub fn decode_text_file(bytes: Vec<u8>) -> Option<String> {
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

pub fn read_local_text(path: &Path, size: u64) -> Result<Option<String>, String> {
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

pub fn read_remote_text(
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

pub fn local_file_meta(path: &Path) -> Result<(u64, String), String> {
    let info = entry_info::local_entry_info(path)?;
    Ok((info.size, info.modified))
}

pub fn remote_file_meta(client: &SftpClient, path: &str) -> Result<(u64, String), String> {
    let info = client.entry_info(path)?;
    Ok((info.size, info.modified))
}

pub fn local_file_sig(path: &Path) -> Result<(u64, Option<std::time::SystemTime>), String> {
    let meta = std::fs::metadata(path).map_err(|e| e.to_string())?;
    Ok((meta.len(), meta.modified().ok()))
}

pub fn sig_string(sig: &(u64, Option<std::time::SystemTime>)) -> String {
    let nanos = sig
        .1
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{}:{nanos}", sig.0)
}

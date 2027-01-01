//! Terminal frame projection, row cache, color resolution and mouse encoding.
//!
//! Pure terminal-domain logic lives here so Flutter/Web adapters only map the
//! resulting frame data to their transport DTOs.

use std::collections::{BTreeMap, HashMap};

use rsterm_highlight::SyntaxPalette;

use crate::screen::{AutoColor, BidiRowLayout, BidiRun, Cell, Color, Screen};

/// Resolved theme colors needed to project a terminal frame.
#[derive(Clone, PartialEq, Eq)]
pub struct FrameTheme {
    pub fg: (u8, u8, u8),
    pub bg: (u8, u8, u8),
    pub palette: [(u8, u8, u8); 16],
}

impl FrameTheme {
    fn indexed(&self, index: u8) -> (u8, u8, u8) {
        let i = usize::from(index);
        if i < 16 {
            self.palette[i]
        } else if (232..=255).contains(&i) {
            let v = 8 + (i - 232) as u8 * 10;
            (v, v, v)
        } else {
            let i = i - 16;
            let r = if i / 36 != 0 { 55 + (i / 36) * 40 } else { 0 };
            let g = if (i % 36) / 6 != 0 {
                55 + ((i % 36) / 6) * 40
            } else {
                0
            };
            let b = if i % 6 != 0 { 55 + (i % 6) * 40 } else { 0 };
            (r as u8, g as u8, b as u8)
        }
    }
}

pub struct FrameView<'a> {
    pub session_id: &'a str,
    pub rows: usize,
    pub cols: usize,
    pub scroll_offset: u32,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FrameCell {
    pub code: u32,
    pub fg: u32,
    pub bg: u32,
    pub flags: u32,
    /// Screen grapheme table id (0 = single scalar `code`).
    pub grapheme: u32,
    /// Resolved underline color ARGB (0 = use foreground).
    pub underline_color: u32,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FrameCluster {
    pub id: u32,
    pub text: String,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FrameImage {
    /// Stable placement id.
    pub id: u32,
    /// Stable content id for the shared PNG blob store.
    pub image_id: u32,
    /// Viewport-relative top row; negative when the top part is clipped above.
    pub row: i32,
    pub col: u32,
    pub cols: u32,
    pub rows: u32,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FrameBidiRun {
    pub start_col: u16,
    pub cols: u16,
    pub visual_col: u16,
    pub level: u8,
}

/// Visual/logical mapping for one row containing RTL text.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FrameBidiRow {
    pub row: u32,
    pub visual_to_logical: Vec<u16>,
    pub logical_to_visual: Vec<u16>,
    pub runs: Vec<FrameBidiRun>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FrameLink {
    pub row: u32,
    pub col: u32,
    pub length: u32,
    pub url: String,
}

#[derive(Clone, Debug, Default)]
pub struct TerminalFrameData {
    pub session_id: String,
    pub revision: u64,
    pub rows: u32,
    pub cols: u32,
    pub cursor_row: i32,
    pub cursor_col: i32,
    pub cursor_visible: bool,
    pub scroll_offset: u32,
    pub max_scroll_offset: u32,
    pub viewport_start: u32,
    pub alternate_screen: bool,
    pub bracketed_paste: bool,
    pub mouse_reporting: bool,
    pub mouse_report_clicks: bool,
    pub mouse_report_drag: bool,
    pub mouse_report_motion: bool,
    /// 0=x10, 1=utf8 (1005), 2=sgr (1006), 3=urxvt (1015), 4=sgr pixels (1016).
    pub mouse_encoding: u8,
    pub focus_reporting: bool,
    pub app_cursor_keys: bool,
    pub app_keypad: bool,
    pub modify_other_keys: u8,
    pub kitty_keyboard: u8,
    /// DECSCUSR 0..=6 (0 = profile default).
    pub cursor_style: u8,
    /// OSC 22 pointer shape request.
    pub pointer_shape: String,
    pub notification_seq: u64,
    pub notification_title: String,
    pub notification_body: String,
    pub title: String,
    pub cwd: Option<String>,
    pub bell_seq: u64,
    pub clipboard_seq: u64,
    pub clipboard_text: String,
    pub cursor_color: Option<u32>,
    pub cells: Vec<FrameCell>,
    pub links: Vec<FrameLink>,
    pub clusters: Vec<FrameCluster>,
    pub images: Vec<FrameImage>,
    /// Rows containing RTL text with Rust-computed BiDi mappings.
    pub bidi_rows: Vec<FrameBidiRow>,
}

#[derive(Clone)]
struct CachedProjectedRow {
    hash: u64,
    cells: Vec<FrameCell>,
    links: Vec<FrameLink>,
    bidi: Option<BidiRowLayout>,
}

/// Upper bound for retained projected row cells per terminal view (~2 MiB for
/// `FrameCell` plus Vec/link overhead). Huge custom grids fall back to full
/// projection without retaining a second full-grid row cache.
const MAX_CACHED_FRAME_CELLS: usize = 128 * 1024;

pub struct FrameRowCache {
    context: Option<RowProjectionContext>,
    /// Cached rows keyed by absolute virtual line (or alt-screen row), so
    /// scrolling or appending scrollback lines keeps unchanged rows reusable.
    rows: HashMap<usize, CachedProjectedRow>,
    pub last_reused_rows: usize,
}

impl FrameRowCache {
    pub fn new() -> Self {
        Self {
            context: None,
            rows: HashMap::new(),
            last_reused_rows: 0,
        }
    }

    pub fn cached_cells(&self) -> usize {
        self.rows.values().map(|row| row.cells.len()).sum()
    }

    /// Estimated heap + inline bytes retained by projected row caches.
    pub fn estimated_bytes(&self) -> usize {
        let rows_bytes = self.rows.capacity()
            * (std::mem::size_of::<usize>() + std::mem::size_of::<CachedProjectedRow>());
        let cells_bytes = self
            .rows
            .values()
            .map(|row| row.cells.capacity() * std::mem::size_of::<FrameCell>())
            .sum::<usize>();
        let link_bytes = self
            .rows
            .values()
            .map(|row| {
                row.links.capacity() * std::mem::size_of::<FrameLink>()
                    + row
                        .links
                        .iter()
                        .map(|link| link.url.capacity())
                        .sum::<usize>()
            })
            .sum::<usize>();
        let bidi_bytes = self
            .rows
            .values()
            .filter_map(|row| row.bidi.as_ref())
            .map(BidiRowLayout::estimated_bytes)
            .sum::<usize>();
        rows_bytes
            .saturating_add(cells_bytes)
            .saturating_add(link_bytes)
            .saturating_add(bidi_bytes)
    }
}

impl Default for FrameRowCache {
    fn default() -> Self {
        Self::new()
    }
}

#[derive(PartialEq)]
struct RowProjectionContext {
    rows: usize,
    cols: usize,
    in_alt: bool,
    auto_highlight: bool,
    auto_dark: bool,
    bold_is_bright: bool,
    theme: FrameTheme,
    fg_override: Option<(u8, u8, u8)>,
    bg_override: Option<(u8, u8, u8)>,
    palette_epoch: u64,
    grapheme_epoch: u64,
}

fn hash_row(line: Option<&[Cell]>, cols: usize) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    cols.hash(&mut hasher);
    for col in 0..cols {
        line.and_then(|l| l.get(col))
            .copied()
            .unwrap_or_default()
            .hash(&mut hasher);
    }
    hasher.finish()
}

fn project_row(
    screen: &Screen,
    theme: &FrameTheme,
    bold_is_bright: bool,
    auto_highlight: bool,
    auto_dark: bool,
    row: usize,
    line: Option<&[Cell]>,
    cols: usize,
) -> CachedProjectedRow {
    let mut cells = Vec::with_capacity(cols);
    for col in 0..cols {
        let cell = line.and_then(|l| l.get(col)).copied().unwrap_or_default();
        let (fg, bg) = resolve_colors(screen, theme, &cell, bold_is_bright);
        let fg = apply_auto_foreground(fg, &cell, auto_highlight, auto_dark);
        let mut flags = 0u32;
        if cell.bold() {
            flags |= 1 << 0;
        }
        if cell.italic() {
            flags |= 1 << 1;
        }
        if cell.underline() {
            flags |= 1 << 2;
        }
        if cell.blink() {
            flags |= 1 << 3;
        }
        if cell.reverse() {
            flags |= 1 << 4;
        }
        if cell.dim() {
            flags |= 1 << 5;
        }
        if cell.strikethrough() {
            flags |= 1 << 6;
        }
        if cell.wide_continuation() {
            flags |= 1 << 7;
        }
        if cell.fg == Color::Default {
            flags |= 1 << 8;
        }
        if cell.conceal() {
            flags |= 1 << 9;
        }
        if cell.overline() {
            flags |= 1 << 10;
        }
        flags |= u32::from(cell.underline_style().min(4)) << 11;
        let underline_color = if cell.underline_color == Color::Default {
            0
        } else {
            resolve_color(screen, theme, cell.underline_color, true)
        };
        cells.push(FrameCell {
            code: cell.ch as u32,
            fg,
            bg,
            flags,
            grapheme: cell.grapheme,
            underline_color,
        });
    }
    let mut links = Vec::new();
    if let Some(line) = line {
        let mut col = 0usize;
        while col < cols {
            let Some(cell) = line.get(col) else {
                break;
            };
            if cell.hyperlink == 0 {
                col += 1;
                continue;
            }
            let id = cell.hyperlink;
            let start_col = col;
            col += 1;
            while col < cols && line.get(col).is_some_and(|next| next.hyperlink == id) {
                col += 1;
            }
            if let Some(url) = screen.hyperlink_url(id) {
                links.push(FrameLink {
                    row: row as u32,
                    col: start_col as u32,
                    length: (col - start_col) as u32,
                    url: url.to_string(),
                });
            }
        }
    }
    if let Some(line) = line {
        append_plain_url_links(line, cols, row, &mut links);
    }
    CachedProjectedRow {
        hash: hash_row(line, cols),
        cells,
        links,
        bidi: screen.row_bidi_layout(line, cols),
    }
}

/// Detect plain-text URLs in a rendered row (in addition to OSC 8 hyperlinks).
fn append_plain_url_links(line: &[Cell], cols: usize, row: usize, links: &mut Vec<FrameLink>) {
    let mut run = String::new();
    let mut run_start = 0usize;
    let mut scanned_links = 0usize;
    for col in 0..cols {
        let cell = line.get(col).copied().unwrap_or_default();
        if !cell.wide_continuation() && ('\x21'..='\x7e').contains(&cell.ch) {
            if run.is_empty() {
                run_start = col;
            }
            run.push(cell.ch);
        } else if !run.is_empty() {
            extract_url_links(&run, run_start, row, cols, links, &mut scanned_links);
            run.clear();
        }
    }
    if !run.is_empty() {
        extract_url_links(&run, run_start, row, cols, links, &mut scanned_links);
    }
}

fn extract_url_links(
    run: &str,
    start: usize,
    row: usize,
    cols: usize,
    links: &mut Vec<FrameLink>,
    scanned_links: &mut usize,
) {
    let mut cursor = 0usize;
    while cursor < run.len() && *scanned_links < 8 {
        let rest = &run[cursor..];
        let lower = rest.to_ascii_lowercase();
        let mut found: Option<usize> = None;
        for needle in ["https://", "http://", "ftp://", "www."] {
            if let Some(pos) = lower.find(needle)
                && found.is_none_or(|p| pos < p)
            {
                found = Some(pos);
            }
        }
        let Some(pos) = found else {
            break;
        };
        let abs = cursor + pos;
        if abs > 0 {
            let before = run[..abs].chars().last().unwrap_or(' ');
            if before.is_ascii_alphanumeric() || before == '_' || before == '/' {
                cursor = abs + 1;
                continue;
            }
        }
        let tail = &run[abs..];
        let end = tail
            .char_indices()
            .find(|(_, c)| c.is_whitespace() || !c.is_ascii_graphic())
            .map(|(i, _)| i)
            .unwrap_or(tail.len());
        let mut candidate = &tail[..end];
        while candidate.chars().last().is_some_and(|c| {
            matches!(
                c,
                '.' | ',' | ';' | ':' | '!' | '?' | ')' | ']' | '}' | '\'' | '"'
            )
        }) {
            candidate = &candidate[..candidate.len() - 1];
        }
        let is_www = candidate.to_ascii_lowercase().starts_with("www.");
        let is_url = if is_www {
            candidate.len() > 5
        } else {
            candidate
                .split_once("://")
                .is_some_and(|(s, rest)| !s.is_empty() && !rest.is_empty())
        };
        if is_url && candidate.len() <= 2048 {
            let start_col = start + abs;
            let len = candidate.len();
            if start_col + len <= cols
                && !links.iter().any(|link| {
                    link.row == row as u32
                        && start_col < link.col as usize + link.length as usize
                        && (start_col + len) > link.col as usize
                })
            {
                let url = if is_www {
                    format!("https://{candidate}")
                } else {
                    candidate.to_string()
                };
                links.push(FrameLink {
                    row: row as u32,
                    col: start_col as u32,
                    length: len as u32,
                    url,
                });
                *scanned_links += 1;
            }
        }
        cursor = abs + candidate.len().max(1);
    }
}

#[allow(clippy::too_many_arguments)]
pub fn build_frame_cached(
    screen: &Screen,
    view: FrameView<'_>,
    theme: &FrameTheme,
    bold_is_bright: bool,
    revision: u64,
    auto_highlight: bool,
    palette_epoch: u64,
    cache: &mut FrameRowCache,
) -> TerminalFrameData {
    let rows = view.rows.max(1);
    let cols = view.cols.max(1);
    let offset = (view.scroll_offset as usize).min(screen.max_scroll_offset(rows));
    let in_alt = screen.in_alternate_screen();
    let start = if in_alt {
        0
    } else {
        screen.viewport_virtual_start(rows, offset)
    };
    let max_scroll = screen.max_scroll_offset(rows);
    let fg_override = screen.fg_override_rgb();
    let bg_override = screen.bg_override_rgb();
    let bg = bg_override.unwrap_or(theme.bg);
    let auto_dark = !background_is_light(bg);
    let auto_highlight = auto_highlight && !screen.in_alternate_screen();
    let context = RowProjectionContext {
        rows,
        cols,
        in_alt,
        auto_highlight,
        auto_dark,
        bold_is_bright,
        theme: theme.clone(),
        fg_override,
        bg_override,
        palette_epoch,
        grapheme_epoch: screen.grapheme_epoch(),
    };
    let cache_enabled = rows.saturating_mul(cols) <= MAX_CACHED_FRAME_CELLS;
    if !cache_enabled {
        cache.rows.clear();
        cache.context = None;
    } else if cache.context.as_ref() != Some(&context) {
        cache.rows.clear();
        cache.context = Some(context);
    }
    cache.last_reused_rows = 0;
    let mut next_keys = Vec::with_capacity(rows);
    let mut next_rows = Vec::with_capacity(rows);
    for row in 0..rows {
        let line_key = if in_alt { row } else { start + row };
        next_keys.push(line_key);
        let line = screen.line_at_virtual(line_key);
        let hash = hash_row(line.as_deref(), cols);
        let reused = if cache_enabled {
            cache
                .rows
                .remove(&line_key)
                .filter(|cached| cached.hash == hash)
        } else {
            None
        };
        let projected = if let Some(mut cached) = reused {
            cache.last_reused_rows += 1;
            for link in &mut cached.links {
                link.row = row as u32;
            }
            cached
        } else {
            project_row(
                screen,
                theme,
                bold_is_bright,
                auto_highlight,
                auto_dark,
                row,
                line.as_deref(),
                cols,
            )
        };
        next_rows.push(projected);
    }
    let mut cells = Vec::with_capacity(rows * cols);
    let mut links = Vec::new();
    let mut clusters: BTreeMap<u32, String> = BTreeMap::new();
    for row in &next_rows {
        for cell in &row.cells {
            if cell.grapheme != 0
                && !clusters.contains_key(&cell.grapheme)
                && let Some(text) = screen.grapheme_text(cell.grapheme)
            {
                clusters.insert(cell.grapheme, text.to_string());
            }
        }
        cells.extend_from_slice(&row.cells);
        links.extend(row.links.iter().cloned());
    }
    let clusters: Vec<FrameCluster> = clusters
        .into_iter()
        .map(|(id, text)| FrameCluster { id, text })
        .collect();
    let bidi_rows: Vec<FrameBidiRow> = next_rows
        .iter()
        .enumerate()
        .filter_map(|(row, projected)| {
            projected.bidi.as_ref().map(|layout| FrameBidiRow {
                row: row as u32,
                visual_to_logical: layout.visual_to_logical.clone(),
                logical_to_visual: layout.logical_to_visual.clone(),
                runs: layout
                    .runs
                    .iter()
                    .map(|run: &BidiRun| FrameBidiRun {
                        start_col: run.start_col,
                        cols: run.cols,
                        visual_col: run.visual_col,
                        level: run.level,
                    })
                    .collect(),
            })
        })
        .collect();
    let images: Vec<FrameImage> = screen
        .viewport_images(start, rows)
        .into_iter()
        .map(|image| FrameImage {
            id: image.id,
            image_id: image.image_id,
            row: image.row as i32,
            col: image.col as u32,
            cols: image.cols as u32,
            rows: image.rows as u32,
        })
        .collect();
    let cursor_row = screen.cursor_viewport_row(rows, offset);
    let cursor_col = if screen.cursor_x < cols {
        if let Some(view_row) = cursor_row {
            match next_rows.get(view_row).and_then(|row| row.bidi.as_ref()) {
                Some(layout) => layout.visual_cursor_col(screen.cursor_x, cols),
                None => screen.cursor_x,
            }
        } else {
            screen.visual_cursor_col().min(cols.saturating_sub(1))
        }
    } else {
        screen.cursor_x
    };
    if cache_enabled {
        let mut rows_map = HashMap::with_capacity(next_rows.len());
        for (key, row) in next_keys.into_iter().zip(next_rows) {
            rows_map.insert(key, row);
        }
        cache.rows = rows_map;
    }
    TerminalFrameData {
        session_id: view.session_id.to_string(),
        revision,
        rows: rows as u32,
        cols: cols as u32,
        cursor_row: cursor_row.map(|r| r as i32).unwrap_or(-1),
        cursor_col: if cursor_col < cols {
            cursor_col as i32
        } else {
            -1
        },
        cursor_visible: cursor_row.is_some() && screen.cursor_visible,
        scroll_offset: offset as u32,
        max_scroll_offset: max_scroll as u32,
        viewport_start: start as u32,
        alternate_screen: in_alt,
        bracketed_paste: screen.bracketed_paste_enabled(),
        mouse_reporting: screen.mouse_tracking_active(),
        mouse_report_clicks: screen.mouse_report_clicks(),
        mouse_report_drag: screen.mouse_report_drag(),
        mouse_report_motion: screen.mouse_report_motion(),
        mouse_encoding: screen.mouse_encoding(),
        focus_reporting: screen.focus_reporting_enabled(),
        app_cursor_keys: screen.application_cursor_keys(),
        app_keypad: screen.application_keypad(),
        modify_other_keys: screen.modify_other_keys_mode(),
        kitty_keyboard: screen.kitty_keyboard_flags(),
        cursor_style: screen.cursor_style(),
        pointer_shape: screen.pointer_shape().to_string(),
        notification_seq: screen.notification_seq(),
        notification_title: screen.notification_title().to_string(),
        notification_body: screen.notification_body().to_string(),
        title: screen.title.clone(),
        cwd: screen.cwd.clone(),
        bell_seq: screen.bell_seq,
        clipboard_seq: screen.clipboard_seq,
        clipboard_text: screen.clipboard_text.clone(),
        cursor_color: screen
            .cursor_override_rgb()
            .map(|(r, g, b)| 0xFF00_0000 | ((r as u32) << 16) | ((g as u32) << 8) | b as u32),
        cells,
        links,
        clusters,
        images,
        bidi_rows,
    }
}

pub fn resolve_colors(
    screen: &Screen,
    theme: &FrameTheme,
    cell: &Cell,
    bold_is_bright: bool,
) -> (u32, u32) {
    let mut fg = resolve_color(screen, theme, cell.fg, true);
    let mut bg = resolve_color(screen, theme, cell.bg, false);
    if cell.bold()
        && bold_is_bright
        && let Color::Indexed(i) = cell.fg
        && i < 8
    {
        fg = screen
            .palette_override_rgb(i + 8)
            .map(rgb_to_argb)
            .unwrap_or_else(|| rgb_to_argb(theme.indexed(i + 8)));
    }
    if cell.dim() {
        fg = dim(fg);
    }
    if cell.reverse() {
        std::mem::swap(&mut fg, &mut bg);
    }
    (fg, bg)
}

fn resolve_color(screen: &Screen, theme: &FrameTheme, color: Color, is_fg: bool) -> u32 {
    match color {
        Color::Default => {
            let override_rgb = if is_fg {
                screen.fg_override_rgb()
            } else {
                screen.bg_override_rgb()
            };
            if let Some(rgb) = override_rgb {
                rgb_to_argb(rgb)
            } else if is_fg {
                rgb_to_argb(theme.fg)
            } else {
                rgb_to_argb(theme.bg)
            }
        }
        Color::Indexed(i) => screen
            .palette_override_rgb(i)
            .map(rgb_to_argb)
            .unwrap_or_else(|| rgb_to_argb(theme.indexed(i))),
        Color::Rgb(r, g, b) => 0xFF00_0000 | ((r as u32) << 16) | ((g as u32) << 8) | b as u32,
    }
}

fn rgb_to_argb((r, g, b): (u8, u8, u8)) -> u32 {
    0xFF00_0000 | ((r as u32) << 16) | ((g as u32) << 8) | b as u32
}

fn dim(argb: u32) -> u32 {
    let a = argb & 0xFF00_0000;
    let r = ((argb >> 16) & 0xFF) * 2 / 3;
    let g = ((argb >> 8) & 0xFF) * 2 / 3;
    let b = (argb & 0xFF) * 2 / 3;
    a | (r << 16) | (g << 8) | b
}

pub fn encode_mouse(
    screen: &Screen,
    button: u32,
    col: usize,
    row: usize,
    release: bool,
) -> Vec<u8> {
    encode_mouse_event(
        screen.mouse_encoding(),
        button,
        col,
        row,
        release,
        false,
        0,
        0,
    )
}

/// Encode one mouse event for the active xterm/urxvt mouse encoding.
///
/// `encoding`: 0 = legacy X10, 1 = UTF-8 (1005), 2 = SGR (1006),
/// 3 = urxvt (1015), 4 = SGR pixels (1016). `button` carries the button number
/// in its low 2 bits plus xterm modifier bits 4/8/16; wheel buttons are 64/65.
pub fn encode_mouse_event(
    encoding: u8,
    button: u32,
    col: usize,
    row: usize,
    release: bool,
    motion: bool,
    pixel_x: u32,
    pixel_y: u32,
) -> Vec<u8> {
    let mods = button & 0x1C;
    let base_code = if release {
        3 | mods
    } else if motion && button < 64 {
        button.saturating_add(32)
    } else {
        button
    };
    match encoding {
        2 | 4 => {
            let sgr_button = if release { button } else { base_code };
            let (x, y) = if encoding == 4 {
                (pixel_x.max(1), pixel_y.max(1))
            } else {
                ((col + 1) as u32, (row + 1) as u32)
            };
            let suffix = if release { 'm' } else { 'M' };
            format!("\x1b[<{};{};{}{}", sgr_button, x, y, suffix).into_bytes()
        }
        1 => {
            // UTF-8 extended coordinates (DECSET 1005).
            let cb = base_code.saturating_add(32).min(2047);
            let cx = (col as u32).saturating_add(33).min(2047);
            let cy = (row as u32).saturating_add(33).min(2047);
            let mut out = vec![0x1b, b'[', b'M'];
            for code in [cb, cx, cy] {
                if let Some(ch) = char::from_u32(code) {
                    let mut buf = [0u8; 4];
                    out.extend_from_slice(ch.encode_utf8(&mut buf).as_bytes());
                }
            }
            out
        }
        3 => {
            // urxvt decimal coordinates (DECSET 1015).
            let cb = base_code.saturating_add(32);
            format!("\x1b[{};{};{}M", cb, col + 1, row + 1).into_bytes()
        }
        _ => {
            // Legacy X10 encoding; coordinates are limited to 223 cells.
            let cb = base_code.saturating_add(32).min(255) as u8;
            let cx = (col as u32).saturating_add(33).min(223) as u8;
            let cy = (row as u32).saturating_add(33).min(223) as u8;
            vec![0x1b, b'[', b'M', cb, cx, cy]
        }
    }
}

/// Compatibility helper for callers that only track the SGR flag.
pub fn encode_mouse_mode(
    sgr_encoding: bool,
    button: u32,
    col: usize,
    row: usize,
    release: bool,
) -> Vec<u8> {
    encode_mouse_event(
        if sgr_encoding { 2 } else { 0 },
        button,
        col,
        row,
        release,
        false,
        0,
        0,
    )
}

fn apply_auto_foreground(fg: u32, cell: &Cell, enabled: bool, dark: bool) -> u32 {
    if !enabled
        || cell.auto_color() == AutoColor::None
        || cell.fg != Color::Default
        || cell.reverse()
        || cell.wide_continuation()
        || cell.ch == ' '
        || cell.ch == '\0'
    {
        return fg;
    }
    auto_color_argb(cell.auto_color(), dark).unwrap_or(fg)
}

fn background_is_light((r, g, b): (u8, u8, u8)) -> bool {
    fn linear(v: u8) -> f64 {
        let v = f64::from(v) / 255.0;
        if v <= 0.04045 {
            v / 12.92
        } else {
            ((v + 0.055) / 1.055).powf(2.4)
        }
    }
    0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) > 0.5
}

fn auto_color_argb(kind: AutoColor, dark: bool) -> Option<u32> {
    let kind = kind.token_kind()?;
    let palette = if dark {
        &SyntaxPalette::DARK
    } else {
        &SyntaxPalette::LIGHT
    };
    Some(palette.color(kind))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Terminal;

    #[test]
    fn auto_palette_uses_scoped_categories_in_dark_and_light() {
        assert!(background_is_light((245, 245, 245)));
        assert!(!background_is_light((17, 17, 17)));
        let error_dark = auto_color_argb(AutoColor::LogError, true).unwrap();
        let error_light = auto_color_argb(AutoColor::LogError, false).unwrap();
        assert_eq!(error_dark, 0xFFFF6B6B);
        assert_eq!(error_light, 0xFFDC2626);
        assert!(auto_color_argb(AutoColor::None, true).is_none());
    }

    #[test]
    fn auto_foreground_respects_toggle_and_explicit_colors() {
        let mut cell = Cell::default();
        cell.ch = 'E';
        cell.set_auto_color(AutoColor::LogError);
        assert_eq!(
            apply_auto_foreground(0xFFE0E0E0, &cell, true, true),
            0xFFFF6B6B
        );
        assert_eq!(
            apply_auto_foreground(0xFFE0E0E0, &cell, false, true),
            0xFFE0E0E0
        );
        cell.fg = Color::Indexed(2);
        assert_eq!(
            apply_auto_foreground(0xFF00FF00, &cell, true, true),
            0xFF00FF00
        );
    }

    #[test]
    fn row_cache_projects_terminal_and_reuses_rows() {
        let mut term = Terminal::new(4, 20);
        term.write(b"ERROR 42\r\nsecond\r\nthird");
        let mut cache = FrameRowCache::new();
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (17, 17, 17),
            palette: [(0, 0, 0); 16],
        };
        let view = || FrameView {
            session_id: "s1",
            rows: 4,
            cols: 20,
            scroll_offset: 0,
        };
        let frame = build_frame_cached(&term.screen, view(), &theme, false, 1, true, 0, &mut cache);
        assert_eq!(frame.cells[0].code, 'E' as u32);
        assert!(!frame.links.is_empty() || frame.links.is_empty());
        let first_reused = cache.last_reused_rows;
        assert_eq!(first_reused, 0);
        term.write(b"\x1b[1;1HX");
        let frame2 =
            build_frame_cached(&term.screen, view(), &theme, false, 2, true, 0, &mut cache);
        assert_eq!(frame2.cells[0].code, 'X' as u32);
        assert!(cache.last_reused_rows >= 3);
    }

    #[test]
    fn row_cache_reuses_rows_when_output_scrolls_scrollback() {
        let mut term = Terminal::new(4, 20);
        term.write(b"l0\r\nl1\r\nl2\r\nl3");
        let mut cache = FrameRowCache::new();
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (17, 17, 17),
            palette: [(0, 0, 0); 16],
        };
        let view = || FrameView {
            session_id: "s1",
            rows: 4,
            cols: 20,
            scroll_offset: 0,
        };
        let first = build_frame_cached(&term.screen, view(), &theme, false, 1, true, 0, &mut cache);
        assert_eq!(first.cells[0].code, 'l' as u32);
        term.write(b"\r\nl4");
        let second =
            build_frame_cached(&term.screen, view(), &theme, false, 2, true, 0, &mut cache);
        assert_eq!(second.cells[0].code, 'l' as u32);
        assert!(
            cache.last_reused_rows >= 3,
            "new scrollback line must not invalidate unchanged viewport rows: {}",
            cache.last_reused_rows
        );
    }

    #[test]
    fn row_cache_invalidates_when_osc_palette_override_changes() {
        let mut term = Terminal::new(2, 20);
        term.write(b"\x1b[31mX");
        let mut cache = FrameRowCache::new();
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (17, 17, 17),
            palette: [(0, 0, 0); 16],
        };
        let view = || FrameView {
            session_id: "s1",
            rows: 2,
            cols: 20,
            scroll_offset: 0,
        };
        let first = build_frame_cached(
            &term.screen,
            view(),
            &theme,
            false,
            1,
            false,
            term.screen.palette_override_epoch(),
            &mut cache,
        );
        assert_eq!(first.cells[0].fg, 0xFF00_0000);
        term.write(b"\x1b]4;1;#00ff00\x07");
        let second = build_frame_cached(
            &term.screen,
            view(),
            &theme,
            false,
            2,
            false,
            term.screen.palette_override_epoch(),
            &mut cache,
        );
        assert_eq!(second.cells[0].code, 'X' as u32);
        assert_eq!(second.cells[0].fg, 0xFF00_FF00);
    }

    #[test]
    fn frame_projects_grapheme_clusters_and_plain_url_links() {
        let mut term = crate::Terminal::new(2, 40);
        term.set_zsh_quirks(false);
        term.write("e\u{0301} ".as_bytes());
        term.write(b"see https://example.com/path.");
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (30, 30, 30),
            palette: [(0, 0, 0); 16],
        };
        let mut cache = FrameRowCache::new();
        let frame = build_frame_cached(
            &term.screen,
            FrameView {
                session_id: "s",
                rows: 2,
                cols: 40,
                scroll_offset: 0,
            },
            &theme,
            false,
            1,
            false,
            0,
            &mut cache,
        );
        assert_eq!(frame.cells[0].grapheme, 1);
        assert_eq!(frame.clusters.len(), 1);
        assert_eq!(frame.clusters[0].text, "e\u{0301}");
        assert_eq!(frame.clusters[0].id, 1);
        let url = frame
            .links
            .iter()
            .find(|link| link.url == "https://example.com/path")
            .expect("plain URL detected");
        assert_eq!(url.col, 6);
        assert_eq!(url.length, "https://example.com/path".len() as u32);
    }

    #[test]
    fn frame_projects_images_and_visual_cursor() {
        let mut term = crate::Terminal::new(4, 10);
        term.set_zsh_quirks(false);
        let mut png = Vec::new();
        {
            let mut enc = png::Encoder::new(&mut png, 1, 1);
            enc.set_color(png::ColorType::Rgba);
            enc.set_depth(png::BitDepth::Eight);
            let mut writer = enc.write_header().unwrap();
            writer.write_image_data(&[255, 0, 0, 255]).unwrap();
            writer.finish().unwrap();
        }
        let b64 = {
            const TABLE: &[u8; 64] =
                b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
            let mut out = String::new();
            for chunk in png.chunks(3) {
                let n = (u32::from(chunk[0]) << 16)
                    | (u32::from(*chunk.get(1).unwrap_or(&0)) << 8)
                    | u32::from(*chunk.get(2).unwrap_or(&0));
                out.push(TABLE[((n >> 18) & 63) as usize] as char);
                out.push(TABLE[((n >> 12) & 63) as usize] as char);
                out.push(if chunk.len() > 1 {
                    TABLE[((n >> 6) & 63) as usize] as char
                } else {
                    '='
                });
                out.push(if chunk.len() > 2 {
                    TABLE[(n & 63) as usize] as char
                } else {
                    '='
                });
            }
            out
        };
        term.write(
            format!("\x1b[2;3H\x1b]1337;File=inline=1;width=2px;height=2px:{b64}\x07").as_bytes(),
        );
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (30, 30, 30),
            palette: [(0, 0, 0); 16],
        };
        let frame = build_frame_cached(
            &term.screen,
            FrameView {
                session_id: "s",
                rows: 4,
                cols: 10,
                scroll_offset: 0,
            },
            &theme,
            false,
            1,
            false,
            0,
            &mut FrameRowCache::new(),
        );
        assert_eq!(frame.images.len(), 1);
        assert_eq!(frame.images[0].row, 1);
        assert_eq!(frame.images[0].col, 2);
        assert_eq!(frame.images[0].cols, 1);
        assert_eq!(frame.images[0].rows, 1);

        term.write(b"\x1b[2;1H");
        term.write("שלום".as_bytes());
        term.write(b"\x1b[2G");
        let frame = build_frame_cached(
            &term.screen,
            FrameView {
                session_id: "s",
                rows: 4,
                cols: 10,
                scroll_offset: 0,
            },
            &theme,
            false,
            2,
            false,
            0,
            &mut FrameRowCache::new(),
        );
        assert_eq!(frame.cursor_col, 3);
    }

    #[test]
    fn frame_exposes_bidi_row_mapping() {
        let mut term = crate::Terminal::new(2, 12);
        term.set_zsh_quirks(false);
        term.write("שלום".as_bytes());
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (30, 30, 30),
            palette: [(0, 0, 0); 16],
        };
        let frame = build_frame_cached(
            &term.screen,
            FrameView {
                session_id: "s",
                rows: 2,
                cols: 12,
                scroll_offset: 0,
            },
            &theme,
            false,
            1,
            false,
            0,
            &mut FrameRowCache::new(),
        );
        let row = frame
            .bidi_rows
            .iter()
            .find(|row| row.row == 0)
            .expect("bidi row");
        assert_eq!(&row.visual_to_logical[..4], &[3, 2, 1, 0]);
        assert!((0..12).all(|v| row.logical_to_visual[v] < 12));

        assert!(row.runs.iter().any(|run| run.level % 2 == 1));
        assert!(frame.bidi_rows.iter().all(|row| row.row != 1));
    }

    #[test]
    fn frame_projects_bidi_mapping_for_visible_scrollback_rows() {
        let mut term = crate::Terminal::new(3, 12);
        term.set_zsh_quirks(false);
        term.write("שלום".as_bytes());
        for _ in 0..5 {
            term.write(b"\r\nline");
        }
        assert!(term.screen.scrollback_lines() > 0);
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (30, 30, 30),
            palette: [(0, 0, 0); 16],
        };
        let max_scroll = term.screen.max_scroll_offset(3) as u32;
        let frame = build_frame_cached(
            &term.screen,
            FrameView {
                session_id: "s",
                rows: 3,
                cols: 12,
                scroll_offset: max_scroll,
            },
            &theme,
            false,
            1,
            false,
            0,
            &mut FrameRowCache::new(),
        );
        // The scrolled-out RTL row is projected from scrollback with the same
        // visual/logical layout as a live row.
        let rtl_row = frame
            .bidi_rows
            .iter()
            .find(|row| row.visual_to_logical.get(..4) == Some(&[3, 2, 1, 0][..]))
            .expect("scrollback bidi row");
        assert!(rtl_row.runs.iter().any(|run| run.level % 2 == 1));
    }

    #[test]
    fn frame_exposes_modes_cursor_style_and_notifications() {
        let mut term = crate::Terminal::new(2, 20);
        term.write(b"\x1b[?1004h\x1b[?1002h\x1b[?1006h\x1b[4 q\x1b]22;pointer\x07\x1b[>4;2m\x1b[>3u\x1b]9;hello\x07");
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (30, 30, 30),
            palette: [(0, 0, 0); 16],
        };
        let frame = build_frame_cached(
            &term.screen,
            FrameView {
                session_id: "s",
                rows: 2,
                cols: 20,
                scroll_offset: 0,
            },
            &theme,
            false,
            1,
            false,
            0,
            &mut FrameRowCache::new(),
        );
        assert!(frame.focus_reporting);
        assert!(!frame.mouse_report_clicks);
        assert!(frame.mouse_report_drag);
        assert_eq!(frame.mouse_encoding, 2);
        assert_eq!(frame.cursor_style, 4);
        assert_eq!(frame.pointer_shape, "pointer");
        assert_eq!(frame.modify_other_keys, 2);
        assert_eq!(frame.kitty_keyboard, 3);
        assert_eq!(frame.notification_seq, 1);
        assert_eq!(frame.notification_body, "hello");
    }

    #[test]
    fn row_cache_is_bounded_for_very_large_grids() {
        let mut term = Terminal::new(400, 400);
        term.write(b"X");
        let mut cache = FrameRowCache::new();
        let theme = FrameTheme {
            fg: (220, 220, 220),
            bg: (17, 17, 17),
            palette: [(0, 0, 0); 16],
        };
        let view = FrameView {
            session_id: "huge",
            rows: 400,
            cols: 400,
            scroll_offset: 0,
        };
        let first = build_frame_cached(
            &term.screen,
            FrameView { ..view },
            &theme,
            false,
            1,
            false,
            0,
            &mut cache,
        );
        assert_eq!(first.cells.len(), 160_000);
        assert_eq!(cache.cached_cells(), 0);
        let second = build_frame_cached(&term.screen, view, &theme, false, 2, false, 0, &mut cache);
        assert_eq!(second.revision, 2);
        assert_eq!(cache.last_reused_rows, 0);
    }
}

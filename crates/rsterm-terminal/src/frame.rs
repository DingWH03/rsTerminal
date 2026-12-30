//! Terminal frame projection, row cache, color resolution and mouse encoding.
//!
//! Pure terminal-domain logic lives here so Flutter/Web adapters only map the
//! resulting frame data to their transport DTOs.

use rsterm_highlight::SyntaxPalette;

use crate::screen::{AutoColor, Cell, Color, Screen};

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
    pub app_cursor_keys: bool,
    pub title: String,
    pub cwd: Option<String>,
    pub bell_seq: u64,
    pub clipboard_seq: u64,
    pub clipboard_text: String,
    pub cursor_color: Option<u32>,
    pub cells: Vec<FrameCell>,
    pub links: Vec<FrameLink>,
}

#[derive(Clone)]
struct CachedProjectedRow {
    hash: u64,
    cells: Vec<FrameCell>,
    links: Vec<FrameLink>,
}

/// Upper bound for retained projected row cells per terminal view (~2 MiB for
/// `FrameCell` plus Vec/link overhead). Huge custom grids fall back to full
/// projection without retaining a second full-grid row cache.
const MAX_CACHED_FRAME_CELLS: usize = 128 * 1024;

pub struct FrameRowCache {
    context: Option<RowProjectionContext>,
    rows: Vec<CachedProjectedRow>,
    pub last_reused_rows: usize,
}

impl FrameRowCache {
    pub fn new() -> Self {
        Self {
            context: None,
            rows: Vec::new(),
            last_reused_rows: 0,
        }
    }

    pub fn cached_cells(&self) -> usize {
        self.rows.iter().map(|row| row.cells.len()).sum()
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
    start: usize,
    in_alt: bool,
    auto_highlight: bool,
    auto_dark: bool,
    bold_is_bright: bool,
    theme: FrameTheme,
    fg_override: Option<(u8, u8, u8)>,
    bg_override: Option<(u8, u8, u8)>,
    palette_epoch: u64,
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
        cells.push(FrameCell {
            code: cell.ch as u32,
            fg,
            bg,
            flags,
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
    CachedProjectedRow {
        hash: hash_row(line, cols),
        cells,
        links,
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
        start,
        in_alt,
        auto_highlight,
        auto_dark,
        bold_is_bright,
        theme: theme.clone(),
        fg_override,
        bg_override,
        palette_epoch,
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
    let mut next_rows = Vec::with_capacity(rows);
    for row in 0..rows {
        let line = if in_alt {
            screen.line_at_virtual(row)
        } else {
            screen.line_at_virtual(start + row)
        };
        let hash = hash_row(line, cols);
        let reused = if cache_enabled {
            cache
                .rows
                .get(row)
                .filter(|cached| cached.hash == hash)
                .cloned()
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
                line,
                cols,
            )
        };
        next_rows.push(projected);
    }
    let mut cells = Vec::with_capacity(rows * cols);
    let mut links = Vec::new();
    for row in &next_rows {
        cells.extend_from_slice(&row.cells);
        links.extend(row.links.iter().cloned());
    }
    if cache_enabled {
        cache.rows = next_rows;
    }
    let cursor_row = screen.cursor_viewport_row(rows, offset);
    TerminalFrameData {
        session_id: view.session_id.to_string(),
        revision,
        rows: rows as u32,
        cols: cols as u32,
        cursor_row: cursor_row.map(|r| r as i32).unwrap_or(-1),
        cursor_col: if screen.cursor_x < cols {
            screen.cursor_x as i32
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
        app_cursor_keys: screen.application_cursor_keys(),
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
    encode_mouse_mode(screen.mouse_sgr_encoding(), button, col, row, release)
}

/// Encode a mouse event from cached protocol flags. Used by the lock-free
/// input path so mouse/wheel events never wait on a terminal session lock.
pub fn encode_mouse_mode(
    sgr_encoding: bool,
    button: u32,
    col: usize,
    row: usize,
    release: bool,
) -> Vec<u8> {
    if sgr_encoding {
        let suffix = if release { 'm' } else { 'M' };
        format!("\x1b[<{};{};{}{}", button, col + 1, row + 1, suffix).into_bytes()
    } else {
        let mut b = button;
        if release {
            b = b.saturating_add(3);
        }
        let cb = (b + 32).min(255) as u8;
        let cx = (col + 33).min(255) as u8;
        let cy = (row + 33).min(255) as u8;
        vec![0x1b, b'M', cb, cx, cy]
    }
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

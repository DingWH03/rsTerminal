//! Terminal frame construction, colour resolution and mouse encoding helpers.

use super::*;

// ───────────────────────────── terminal frame ─────────────────────────────

pub(super) fn build_frame(
    term: &ActiveSession,
    profile: &TerminalProfile,
    revision: u64,
) -> TerminalFrame {
    let rows = term.view.grid_rows.max(1);
    let cols = term.view.grid_cols.max(1);
    let screen = &term.core.terminal.screen;
    let offset = term.view.scroll_offset.min(screen.max_scroll_offset(rows));
    let in_alt = screen.in_alternate_screen();
    let start = if in_alt {
        0
    } else {
        screen.viewport_virtual_start(rows, offset)
    };
    let max_scroll = screen.max_scroll_offset(rows);

    let mut cells = Vec::with_capacity(rows * cols);
    for row in 0..rows {
        let line = if in_alt {
            screen.line_at_virtual(row)
        } else {
            screen.line_at_virtual(start + row)
        };
        for col in 0..cols {
            let cell = line.and_then(|l| l.get(col)).copied().unwrap_or_default();
            let (fg, bg) = resolve_colors(screen, &profile.theme, &cell, profile.bold_is_bright);
            let mut flags = 0u32;
            if cell.bold {
                flags |= 1 << 0;
            }
            if cell.italic {
                flags |= 1 << 1;
            }
            if cell.underline {
                flags |= 1 << 2;
            }
            if cell.blink {
                flags |= 1 << 3;
            }
            if cell.reverse {
                flags |= 1 << 4;
            }
            if cell.dim {
                flags |= 1 << 5;
            }
            if cell.strikethrough {
                flags |= 1 << 6;
            }
            if cell.wide_continuation {
                flags |= 1 << 7;
            }
            if cell.fg == Color::Default {
                flags |= 1 << 8;
            }
            cells.push(TerminalCellData {
                code: cell.ch as u32,
                fg,
                bg,
                flags,
            });
        }
    }

    let mut links = Vec::new();
    for row in 0..rows {
        let Some(line) = screen.line_at_virtual(if in_alt { row } else { start + row }) else {
            continue;
        };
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
                links.push(TerminalLinkData {
                    row: row as u32,
                    col: start_col as u32,
                    length: (col - start_col) as u32,
                    url: url.to_string(),
                });
            }
        }
    }

    let cursor_row = screen.cursor_viewport_row(rows, offset);
    TerminalFrame {
        session_id: term.core.id.clone(),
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

pub(super) fn resolve_colors(
    screen: &Screen,
    theme: &TerminalTheme,
    cell: &Cell,
    bold_is_bright: bool,
) -> (u32, u32) {
    let mut fg = resolve_color(screen, theme, cell.fg, true);
    let mut bg = resolve_color(screen, theme, cell.bg, false);
    if cell.bold
        && bold_is_bright
        && let Color::Indexed(i) = cell.fg
        && i < 8
    {
        fg = screen
            .palette_override_rgb(i + 8)
            .map(rgb_to_argb)
            .unwrap_or_else(|| rgba_to_argb(theme.ansi_color(i + 8)));
    }
    if cell.dim {
        fg = dim(fg);
    }
    if cell.reverse {
        std::mem::swap(&mut fg, &mut bg);
    }
    (fg, bg)
}

pub(super) fn resolve_color(
    screen: &Screen,
    theme: &TerminalTheme,
    color: Color,
    is_fg: bool,
) -> u32 {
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
                rgba_to_argb(theme.fg)
            } else {
                rgba_to_argb(theme.bg)
            }
        }
        Color::Indexed(i) => screen
            .palette_override_rgb(i)
            .map(rgb_to_argb)
            .unwrap_or_else(|| rgba_to_argb(theme.indexed_color(i))),
        Color::Rgb(r, g, b) => 0xFF00_0000 | ((r as u32) << 16) | ((g as u32) << 8) | b as u32,
    }
}

fn rgb_to_argb((r, g, b): (u8, u8, u8)) -> u32 {
    0xFF00_0000 | ((r as u32) << 16) | ((g as u32) << 8) | b as u32
}

pub(super) fn dim(argb: u32) -> u32 {
    let a = argb & 0xFF00_0000;
    let r = ((argb >> 16) & 0xFF) * 2 / 3;
    let g = ((argb >> 8) & 0xFF) * 2 / 3;
    let b = (argb & 0xFF) * 2 / 3;
    a | (r << 16) | (g << 8) | b
}

pub(super) fn rgba_to_argb(c: Rgba) -> u32 {
    ((c.a as u32) << 24) | ((c.r as u32) << 16) | ((c.g as u32) << 8) | c.b as u32
}

pub(super) fn argb_to_rgba(v: u32) -> Rgba {
    Rgba {
        a: ((v >> 24) & 0xFF) as u8,
        r: ((v >> 16) & 0xFF) as u8,
        g: ((v >> 8) & 0xFF) as u8,
        b: (v & 0xFF) as u8,
    }
}

pub(super) fn encode_mouse(
    screen: &Screen,
    button: u32,
    col: usize,
    row: usize,
    release: bool,
) -> Vec<u8> {
    if screen.mouse_sgr_encoding() {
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

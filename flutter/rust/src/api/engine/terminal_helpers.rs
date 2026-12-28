//! Terminal frame construction, colour resolution and mouse encoding helpers.

use super::*;

// ───────────────────────────── terminal frame ─────────────────────────────

pub(super) fn build_frame(
    term: &ActiveSession,
    profile: &TerminalProfile,
    revision: u64,
    auto_highlight: bool,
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
    let bg = screen.bg_override_rgb().unwrap_or((
        profile.theme.bg.r,
        profile.theme.bg.g,
        profile.theme.bg.b,
    ));
    let auto_dark = !background_is_light(bg);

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
            let fg = apply_auto_foreground(fg, &cell, auto_highlight, auto_dark);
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

fn apply_auto_foreground(fg: u32, cell: &Cell, enabled: bool, dark: bool) -> u32 {
    if !enabled
        || cell.auto_color == AutoColor::None
        || cell.fg != Color::Default
        || cell.reverse
        || cell.wide_continuation
        || cell.ch == ' '
        || cell.ch == '\0'
    {
        return fg;
    }
    auto_color_argb(cell.auto_color, dark).unwrap_or(fg)
}

struct AutoPalette {
    comment: u32,
    string: u32,
    number: u32,
    operator: u32,
    bracket: u32,
    log_error: u32,
    log_warning: u32,
    log_info: u32,
    log_success: u32,
    log_debug: u32,
}

// Keep these palettes aligned with the editor's `SyntaxPalette` in Flutter.
const AUTO_PALETTE_DARK: AutoPalette = AutoPalette {
    comment: 0xFF7F8C98,
    string: 0xFFC3E88D,
    number: 0xFFF78C6C,
    operator: 0xFF89DDFF,
    bracket: 0xFFFFCB6B,
    log_error: 0xFFFF6B6B,
    log_warning: 0xFFFFCB6B,
    log_info: 0xFF82AAFF,
    log_success: 0xFF7EE787,
    log_debug: 0xFF9AA7B4,
};

const AUTO_PALETTE_LIGHT: AutoPalette = AutoPalette {
    comment: 0xFF6B7280,
    string: 0xFF15803D,
    number: 0xFFC2410C,
    operator: 0xFF0E7490,
    bracket: 0xFFB45309,
    log_error: 0xFFDC2626,
    log_warning: 0xFFB45309,
    log_info: 0xFF2563EB,
    log_success: 0xFF15803D,
    log_debug: 0xFF6B7280,
};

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
    let p = if dark {
        &AUTO_PALETTE_DARK
    } else {
        &AUTO_PALETTE_LIGHT
    };
    Some(match kind {
        AutoColor::None => return None,
        AutoColor::Comment => p.comment,
        AutoColor::String => p.string,
        AutoColor::Number => p.number,
        AutoColor::Operator => p.operator,
        AutoColor::Bracket => p.bracket,
        AutoColor::LogError => p.log_error,
        AutoColor::LogWarning => p.log_warning,
        AutoColor::LogInfo => p.log_info,
        AutoColor::LogSuccess => p.log_success,
        AutoColor::LogDebug => p.log_debug,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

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
        let mut cell = Cell {
            ch: 'E',
            auto_color: AutoColor::LogError,
            ..Cell::default()
        };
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
}

//! Terminal selection and touch interaction state.
//!
//! Kept UI-framework agnostic: positions are plain points so the same state can
//! be driven by egui or Flutter.

use rsterm_terminal::screen::{Screen, cell_display_width};

/// Framework-neutral 2D point.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Point2 {
    pub x: f32,
    pub y: f32,
}

impl Point2 {
    pub fn new(x: f32, y: f32) -> Self {
        Self { x, y }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CellPos {
    pub line: usize,
    pub col: usize,
}

/// One match found by [`search_screen`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TerminalSearchMatch {
    pub line: usize,
    pub col: usize,
    pub length: usize,
    pub preview: String,
}

#[derive(Debug, Clone)]
pub struct TerminalSelection {
    pub anchor: CellPos,
    pub cursor: CellPos,
}

impl TerminalSelection {
    pub fn new(anchor: CellPos) -> Self {
        Self {
            anchor,
            cursor: anchor,
        }
    }

    pub fn range(&self) -> (CellPos, CellPos) {
        if self.anchor.line < self.cursor.line
            || (self.anchor.line == self.cursor.line && self.anchor.col <= self.cursor.col)
        {
            (self.anchor, self.cursor)
        } else {
            (self.cursor, self.anchor)
        }
    }

    pub fn text(&self, screen: &Screen) -> String {
        extract_range_text(screen, self.range())
    }
}

#[derive(Debug, Clone, Default)]
pub struct TerminalTouchState {
    pub touch_select_mode: bool,
    pub scroll_last_pos: Option<Point2>,
    pub scroll_remainder_rows: f32,
    pub scrolled_this_touch: bool,
    pub show_handles: bool,
    pub show_touch_popup: bool,
}

pub fn extract_range_text(screen: &Screen, (start, end): (CellPos, CellPos)) -> String {
    let total_lines = if screen.in_alternate_screen() {
        screen.rows
    } else {
        screen.scrollback_lines().saturating_add(screen.rows)
    };
    if total_lines == 0 {
        return String::new();
    }
    let max_line = total_lines - 1;
    let start_line = start.line.min(max_line);
    let end_line = end.line.min(max_line);
    if end_line < start_line {
        return String::new();
    }
    let mut out = String::new();
    for line in start_line..=end_line {
        let Some(cells) = screen.line_at_virtual(line) else {
            continue;
        };
        let cols = screen.cols.min(cells.len());
        let col_start = if line == start_line { start.col } else { 0 };
        let col_end = if line == end_line {
            end.col.min(cols.saturating_sub(1))
        } else {
            cols.saturating_sub(1)
        };
        if line > start_line && !screen.virtual_line_wrapped(line) {
            out.push('\n');
        }
        if col_start <= col_end {
            out.push_str(&line_slice_text(cells, col_start, col_end));
        }
    }
    out
}

fn line_slice_text(
    cells: &[rsterm_terminal::screen::Cell],
    start_col: usize,
    end_col: usize,
) -> String {
    let end_col = end_col.min(cells.len().saturating_sub(1));
    let mut out = String::new();
    let mut col = start_col;
    while col <= end_col {
        if col >= cells.len() {
            break;
        }
        if cells[col].wide_continuation() {
            col += 1;
            continue;
        }
        let ch = cells[col].ch;
        if ch != '\0' {
            out.push(ch);
        }
        col += cell_display_width(cells, col).max(1);
    }
    out.trim_end().to_string()
}

/// Search terminal scrollback and visible rows line by line.
pub fn search_screen(
    screen: &Screen,
    query: &str,
    case_sensitive: bool,
    max_matches: usize,
) -> Vec<TerminalSearchMatch> {
    if query.is_empty() || max_matches == 0 {
        return Vec::new();
    }
    let total = if screen.in_alternate_screen() {
        screen.rows
    } else {
        screen.scrollback_lines() + screen.rows
    };
    let needle_chars: Vec<char> = if case_sensitive {
        query.chars().collect()
    } else {
        query.to_lowercase().chars().collect()
    };
    if needle_chars.is_empty() {
        return Vec::new();
    }
    let mut out = Vec::new();
    for line in 0..total {
        let Some(cells) = screen.line_at_virtual(line) else {
            continue;
        };
        let mut chars = Vec::new();
        let mut cols = Vec::new();
        let mut widths = Vec::new();
        for (col, cell) in cells.iter().enumerate().take(screen.cols) {
            if cell.wide_continuation() {
                continue;
            }
            let ch = if cell.ch == '\0' { ' ' } else { cell.ch };
            let width = if col + 1 < cells.len() && cells[col + 1].wide_continuation() {
                2
            } else {
                1
            };
            chars.push(ch);
            cols.push(col);
            widths.push(width);
        }
        while chars.last().is_some_and(|ch| ch.is_whitespace()) {
            chars.pop();
            cols.pop();
            widths.pop();
        }
        if chars.len() < needle_chars.len() {
            continue;
        }
        let hay: Vec<char> = if case_sensitive {
            chars.clone()
        } else {
            chars.iter().flat_map(|ch| ch.to_lowercase()).collect()
        };
        if hay.len() < needle_chars.len() {
            continue;
        }
        let preview: String = chars.iter().take(240).collect();
        let mut start = 0usize;
        while start + needle_chars.len() <= hay.len() {
            if hay[start..start + needle_chars.len()] == needle_chars[..] {
                let end = start + needle_chars.len() - 1;
                if end < cols.len() {
                    let col = cols[start];
                    let length = cols[end] + widths[end] - col;
                    out.push(TerminalSearchMatch {
                        line,
                        col,
                        length,
                        preview: preview.clone(),
                    });
                    if out.len() >= max_matches {
                        return out;
                    }
                }
            }
            start += 1;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use rsterm_terminal::Terminal;

    #[test]
    fn extract_range_text_clamps_huge_selection_bounds() {
        let mut term = Terminal::new(4, 20);
        term.write(b"hello world");
        let text = extract_range_text(
            &term.screen,
            (
                CellPos { line: 0, col: 0 },
                CellPos {
                    line: usize::MAX,
                    col: usize::MAX,
                },
            ),
        );
        assert!(text.starts_with("hello world"));
        assert!(text.len() < 100);
        assert_eq!(
            extract_range_text(
                &term.screen,
                (CellPos { line: 10, col: 0 }, CellPos { line: 0, col: 0 }),
            ),
            ""
        );
    }
    #[test]
    fn extracts_selection_ranges_across_lines_and_wide_cells() {
        let mut term = Terminal::new(4, 40);
        term.write(b"hello \xe4\xb8\xad\xe6\x96\x87\r\nworld");
        let screen = &term.screen;
        let text = extract_range_text(
            screen,
            (CellPos { line: 0, col: 0 }, CellPos { line: 1, col: 4 }),
        );
        assert_eq!(text, "hello 中文\nworld");
        let partial = extract_range_text(
            screen,
            (CellPos { line: 0, col: 6 }, CellPos { line: 0, col: 9 }),
        );
        assert_eq!(partial, "中文");
    }

    #[test]
    fn searches_visible_and_scrollback_rows_case_sensitively() {
        let mut term = Terminal::new(3, 20);
        term.write(b"Alpha beta alpha\r\n");
        term.write(b"beta ALPHA\r\n");
        let matches = search_screen(&term.screen, "alpha", false, 100);
        assert_eq!(matches.len(), 3);
        assert_eq!(
            (matches[0].line, matches[0].col, matches[0].length),
            (0, 0, 5)
        );
        assert_eq!((matches[1].line, matches[1].col), (0, 11));
        let sensitive = search_screen(&term.screen, "ALPHA", true, 100);
        assert_eq!(sensitive.len(), 1);
        assert_eq!(sensitive[0].line, 1);
        assert_eq!(sensitive[0].col, 5);
    }
    #[test]
    fn extracts_soft_wrapped_scrollback_and_trims_trailing_spaces() {
        let mut term = Terminal::new(3, 5);
        term.write(b"abcde");
        term.write(b"f");
        term.write(b"   \r\nxy   z  ");
        let screen = &term.screen;
        // Soft-wrapped logical line: no newline inserted between visual rows.
        let soft = extract_range_text(
            screen,
            (CellPos { line: 0, col: 0 }, CellPos { line: 1, col: 4 }),
        );
        assert_eq!(soft, "abcdef");
        // Range crossing physical lines preserves newlines and trims trailing
        // blanks per extracted line segment.
        let lower = extract_range_text(
            screen,
            (CellPos { line: 0, col: 0 }, CellPos { line: 2, col: 4 }),
        );
        assert!(lower.starts_with("abcdef"));
        assert!(lower.contains('\n'));
        assert!(!lower.ends_with(' '));

        // Scrollback lines remain selectable using virtual line indices.
        term.write(b"\r\n\r\n\r\noldest");
        let screen = &term.screen;
        let scrollback_line = screen.scrollback_lines().saturating_sub(1);
        let text = extract_range_text(
            screen,
            (
                CellPos {
                    line: scrollback_line,
                    col: 0,
                },
                CellPos {
                    line: scrollback_line,
                    col: 4,
                },
            ),
        );
        assert!(!text.is_empty());
    }
}

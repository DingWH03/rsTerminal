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
    let mut out = String::new();
    for line in start.line..=end.line {
        let Some(cells) = screen.line_at_virtual(line) else {
            continue;
        };
        let cols = screen.cols.min(cells.len());
        let col_start = if line == start.line { start.col } else { 0 };
        let col_end = if line == end.line {
            end.col.min(cols.saturating_sub(1))
        } else {
            cols.saturating_sub(1)
        };
        if line > start.line && !screen.virtual_line_wrapped(line) {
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
        if cells[col].wide_continuation {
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

#[cfg(test)]
mod tests {
    use super::*;
    use rsterm_terminal::Terminal;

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
}

//! Scrollback logical-line layout, wide-character widths and visual row wrapping.

use unicode_width::UnicodeWidthChar;

use super::{AutoColor, Color};

/// A logical character stored in the scrollback (without screen layout info).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct LogicalCell {
    pub ch: char,
    pub fg: Color,
    pub bg: Color,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub blink: bool,
    pub reverse: bool,
    pub dim: bool,
    pub strikethrough: bool,
    /// Display width (1 or 2 columns)
    pub width: usize,
    /// Index into the screen hyperlink table (0 = none).
    pub hyperlink: u32,
    /// Stored auto-color category (computed once when the row was written).
    pub auto_color: AutoColor,
}

/// A logical line stored in the scrollback buffer (application-output logical line).
/// This represents one logical output line (e.g. one echo/ls output),
/// which may be wider than the terminal and will be wrapped to visual rows during rendering.
#[derive(Debug, Clone)]
pub(super) struct LogicalLine {
    pub cells: Vec<LogicalCell>,
}

/// One visual row produced by laying out a logical line at a given width.
/// `start..end` is the range of LogicalCell entries represented by this row.
#[derive(Debug, Clone)]
pub(super) struct VisualSegment {
    pub(super) row: Vec<Cell>,
    pub(super) start: usize,
    pub(super) end: usize,
    pub(super) wrapped: bool,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Cell {
    pub ch: char,
    pub fg: Color,
    pub bg: Color,
    pub bold: bool,
    pub italic: bool,
    pub underline: bool,
    pub blink: bool,
    pub reverse: bool,
    pub dim: bool,
    pub strikethrough: bool,
    /// Second column of a wcwidth=2 character (do not paint separately).
    pub wide_continuation: bool,
    /// Index into the screen hyperlink table (0 = none).
    pub hyperlink: u32,
    /// Stored auto-color category, applied only to default-foreground cells.
    pub auto_color: AutoColor,
}

impl Default for Cell {
    fn default() -> Self {
        Self {
            ch: ' ',
            fg: Color::Default,
            bg: Color::Default,
            bold: false,
            italic: false,
            underline: false,
            blink: false,
            reverse: false,
            dim: false,
            strikethrough: false,
            wide_continuation: false,
            hyperlink: 0,
            auto_color: AutoColor::None,
        }
    }
}

/// Terminal display width (0–2 columns).
pub fn char_display_width(c: char) -> usize {
    match c.width() {
        Some(0) => 0,
        Some(w) => w.min(2),
        None => 1,
    }
}

/// How many columns this cell occupies when painted (0 if continuation slot).
pub fn cell_display_width(cells: &[Cell], col: usize) -> usize {
    if col >= cells.len() {
        return 1;
    }
    if cells[col].wide_continuation {
        return 0;
    }
    if col + 1 < cells.len() && cells[col + 1].wide_continuation {
        return 2;
    }
    1
}

/// Number of cells in a row, counting wide characters as 1 (i.e. the logical
/// length ignoring continuation slots).
#[allow(dead_code)]
pub(super) fn count_cells_in_row(cells: &[Cell]) -> usize {
    cells.iter().filter(|c| !c.wide_continuation).count()
}

/// Visible content length of a terminal row.  This deliberately drops trailing
/// blank padding cells that exist only because terminal rows are fixed-width.
/// Keeping those cells during resize reflow makes short prompt/history lines
/// wrap into artificial blank continuation rows.
#[allow(dead_code)]
pub(super) fn trimmed_row_len(cells: &[Cell]) -> usize {
    let mut end = cells.len();
    while end > 0 {
        let c = cells[end - 1];
        if (c.ch == ' ' || c.ch == '\0') && !c.wide_continuation {
            end -= 1;
        } else {
            break;
        }
    }
    end
}

/// Convert a physical screen row (with wide_continuation) to logical cells.
/// Trailing spaces are stripped; wide_continuation slots are skipped.
#[allow(dead_code)]
pub(super) fn row_to_logical_cells(row: &[Cell]) -> Vec<LogicalCell> {
    row_to_logical_cells_with_trim(row, true)
}

/// Convert a physical row to logical cells, optionally preserving trailing spaces.
///
/// This is important for resize reflow: if the next physical row is marked as a
/// soft-wrap continuation, spaces at the end of the current physical row are not
/// padding; they are part of the logical line and must be preserved.  Dropping
/// them is what makes columnar output collapse into strings like
/// `common_config_content.jsonkey` or `Pictures视频` after repeated resizes.
pub(super) fn row_to_logical_cells_with_trim(
    row: &[Cell],
    trim_trailing_spaces: bool,
) -> Vec<LogicalCell> {
    let mut out = Vec::new();

    let mut end = row.len();

    // Always trim trailing unwritten markers (NUL) that come from CJK
    // wide-character wrapping at the right margin.
    while end > 0 {
        let c = row[end - 1];
        if c.ch == '\0' && !c.wide_continuation {
            end -= 1;
        } else {
            break;
        }
    }

    if trim_trailing_spaces {
        while end > 0 {
            let c = row[end - 1];
            if c.ch == ' ' && !c.wide_continuation {
                end -= 1;
            } else {
                break;
            }
        }
    }

    // Do not leave a dangling wide-character leader at the logical boundary.
    if end < row.len() && end > 0 && row[end].wide_continuation {
        end -= 1;
    }

    let mut x = 0;
    while x < end {
        let c = row[x];

        // Skip continuation slots.
        if c.wide_continuation {
            x += 1;
            continue;
        }

        let width = if x + 1 < end && row[x + 1].wide_continuation {
            2
        } else {
            1
        };

        out.push(LogicalCell {
            ch: c.ch,
            fg: c.fg,
            bg: c.bg,
            bold: c.bold,
            italic: c.italic,
            underline: c.underline,
            blink: c.blink,
            reverse: c.reverse,
            dim: c.dim,
            strikethrough: c.strikethrough,
            width,
            hyperlink: c.hyperlink,
            auto_color: c.auto_color,
        });

        x += width;
    }

    out
}

/// Layout a logical line into visual screen rows for the given terminal width.
/// This handles character wrapping and adds wide_continuation markers.
#[allow(dead_code)]
pub(super) fn layout_logical_line(line: &LogicalLine, cols: usize) -> Vec<Vec<Cell>> {
    if cols == 0 {
        return vec![vec![]];
    }

    let mut rows: Vec<Vec<Cell>> = Vec::new();
    let mut row = vec![Cell::default(); cols];
    let mut x = 0usize;

    for lc in &line.cells {
        if lc.width == 0 {
            continue;
        }

        // Need to wrap?
        if x + lc.width > cols {
            // Mark trailing cells that were never written with NUL so reflow
            // does not accumulate extra spaces on repeated shrink/widen cycles.
            for c in row.iter_mut().skip(x) {
                c.ch = '\0';
            }
            rows.push(row);
            row = vec![Cell::default(); cols];
            x = 0;
        }

        // Safety: if width > cols, push a row and start fresh.
        // (Cells are already default from the new row allocation above.)
        if x >= cols {
            rows.push(row);
            row = vec![Cell::default(); cols];
            x = 0;
        }

        let cell = Cell {
            ch: lc.ch,
            fg: lc.fg,
            bg: lc.bg,
            bold: lc.bold,
            italic: lc.italic,
            underline: lc.underline,
            blink: lc.blink,
            reverse: lc.reverse,
            dim: lc.dim,
            strikethrough: lc.strikethrough,
            wide_continuation: false,
            hyperlink: lc.hyperlink,
            auto_color: lc.auto_color,
        };

        row[x] = cell;

        if lc.width == 2 && x + 1 < cols {
            row[x + 1] = Cell {
                ch: ' ',
                fg: lc.fg,
                bg: lc.bg,
                bold: lc.bold,
                italic: lc.italic,
                underline: lc.underline,
                blink: lc.blink,
                reverse: lc.reverse,
                dim: lc.dim,
                strikethrough: lc.strikethrough,
                wide_continuation: true,
                hyperlink: lc.hyperlink,
                auto_color: AutoColor::None,
            };
        }

        x += lc.width;
    }

    rows.push(row);
    rows
}

/// Layout a logical line into visual rows, keeping enough metadata to split the
/// current visible grid during resize without losing data.
pub(super) fn layout_logical_line_segments(
    line: &LogicalLine,
    cols: usize,
    first_row_is_wrapped: bool,
) -> Vec<VisualSegment> {
    if cols == 0 {
        return vec![VisualSegment {
            row: Vec::new(),
            start: 0,
            end: 0,
            wrapped: first_row_is_wrapped,
        }];
    }

    if line.cells.is_empty() {
        return vec![VisualSegment {
            row: vec![Cell::default(); cols],
            start: 0,
            end: 0,
            wrapped: first_row_is_wrapped,
        }];
    }

    let mut rows: Vec<VisualSegment> = Vec::new();
    let mut row = vec![Cell::default(); cols];
    let mut x = 0usize;
    let mut start = 0usize;
    let mut first = true;

    for (i, lc) in line.cells.iter().enumerate() {
        if lc.width == 0 {
            continue;
        }

        let width = lc.width.max(1);
        if x > 0 && x + width > cols {
            // Mark trailing unwritten cells with NUL to prevent reflow from
            // accumulating extra spaces on repeated shrink/widen cycles.
            for c in row.iter_mut().skip(x) {
                c.ch = '\0';
            }
            rows.push(VisualSegment {
                row,
                start,
                end: i,
                wrapped: if first { first_row_is_wrapped } else { true },
            });
            row = vec![Cell::default(); cols];
            x = 0;
            start = i;
            first = false;
        }

        let cell = Cell {
            ch: lc.ch,
            fg: lc.fg,
            bg: lc.bg,
            bold: lc.bold,
            italic: lc.italic,
            underline: lc.underline,
            blink: lc.blink,
            reverse: lc.reverse,
            dim: lc.dim,
            strikethrough: lc.strikethrough,
            wide_continuation: false,
            hyperlink: lc.hyperlink,
            auto_color: lc.auto_color,
        };

        row[x] = cell;

        if lc.width == 2 && x + 1 < cols {
            row[x + 1] = Cell {
                ch: ' ',
                fg: lc.fg,
                bg: lc.bg,
                bold: lc.bold,
                italic: lc.italic,
                underline: lc.underline,
                blink: lc.blink,
                reverse: lc.reverse,
                dim: lc.dim,
                strikethrough: lc.strikethrough,
                wide_continuation: true,
                hyperlink: lc.hyperlink,
                auto_color: AutoColor::None,
            };
            x += 2;
        } else {
            // If cols == 1 and the logical cell is wide, render its leading cell
            // in the only available column and advance by one to avoid overflow.
            x += 1;
        }
    }

    rows.push(VisualSegment {
        row,
        start,
        end: line.cells.len(),
        wrapped: if first { first_row_is_wrapped } else { true },
    });

    rows
}

/// Logical-cell offset corresponding to a display column inside a physical row.
pub(super) fn row_logical_offset_for_display_col(row: &[Cell], target_col: usize) -> usize {
    let mut display_col = 0usize;
    let mut x = 0usize;
    let mut logical = 0usize;

    while x < row.len() && display_col < target_col {
        if row[x].wide_continuation {
            x += 1;
            continue;
        }
        let width = cell_display_width(row, x).max(1);
        display_col += width;
        x += width;
        logical += 1;
    }

    logical
}

pub(super) fn logical_display_col(cells: &[LogicalCell], start: usize, end: usize) -> usize {
    cells[start.min(cells.len())..end.min(cells.len())]
        .iter()
        .map(|c| c.width.max(1))
        .sum()
}

//! Scrollback logical-line layout, wide-character widths and visual row wrapping.

use unicode_width::UnicodeWidthChar;

use super::{AutoColor, Color};

const FLAG_BOLD: u32 = 1 << 0;
const FLAG_ITALIC: u32 = 1 << 1;
const FLAG_UNDERLINE: u32 = 1 << 2;
const FLAG_BLINK: u32 = 1 << 3;
const FLAG_REVERSE: u32 = 1 << 4;
const FLAG_DIM: u32 = 1 << 5;
const FLAG_STRIKETHROUGH: u32 = 1 << 6;
const FLAG_WIDE_CONTINUATION: u32 = 1 << 7;
const AUTO_COLOR_SHIFT: u32 = 8;
const AUTO_COLOR_MASK: u32 = 0b1111 << AUTO_COLOR_SHIFT;
const FLAG_LOGICAL_WIDTH_TWO: u32 = 1 << 12;
const FLAG_AUTO_DIRTY: u32 = 1 << 13;
const FLAG_CONCEAL: u32 = 1 << 14;
const FLAG_OVERLINE: u32 = 1 << 15;
const UNDERLINE_STYLE_SHIFT: u32 = 16;
const UNDERLINE_STYLE_MASK: u32 = 0b111 << UNDERLINE_STYLE_SHIFT;

#[inline]
const fn flag(meta: u32, mask: u32) -> bool {
    meta & mask != 0
}

#[inline]
const fn set_flag(meta: &mut u32, mask: u32, value: bool) {
    if value {
        *meta |= mask;
    } else {
        *meta &= !mask;
    }
}

/// A logical character stored in the scrollback (without screen layout info).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct LogicalCell {
    pub ch: char,
    pub fg: Color,
    pub bg: Color,
    meta: u32,
    /// Index into the screen hyperlink table (0 = none).
    pub hyperlink: u32,
    /// Screen grapheme cluster table id (0 = single scalar cell).
    pub grapheme: u32,
    pub underline_color: Color,
}

impl LogicalCell {
    pub(super) fn from_cell(cell: &Cell, width: usize) -> Self {
        let mut meta = cell.meta & !FLAG_LOGICAL_WIDTH_TWO;
        set_flag(&mut meta, FLAG_LOGICAL_WIDTH_TWO, width >= 2);
        Self {
            ch: cell.ch,
            fg: cell.fg,
            bg: cell.bg,
            meta,
            hyperlink: cell.hyperlink,
            grapheme: cell.grapheme,
            underline_color: cell.underline_color,
        }
    }

    pub(super) fn width(&self) -> usize {
        if flag(self.meta, FLAG_LOGICAL_WIDTH_TWO) {
            2
        } else {
            1
        }
    }

    fn to_cell(self) -> Cell {
        Cell {
            ch: self.ch,
            fg: self.fg,
            bg: self.bg,
            meta: self.meta & !FLAG_LOGICAL_WIDTH_TWO,
            hyperlink: self.hyperlink,
            grapheme: self.grapheme,
            underline_color: self.underline_color,
        }
    }

    fn continuation(self) -> Cell {
        let mut cell = self.to_cell();
        cell.ch = ' ';
        cell.grapheme = 0;
        cell.set_wide_continuation(true);
        cell.set_auto_color(AutoColor::None);
        cell.clear_auto_dirty();
        cell
    }

    pub(super) fn set_auto_color(&mut self, color: AutoColor) {
        self.meta = (self.meta & !AUTO_COLOR_MASK) | (color.bits() << AUTO_COLOR_SHIFT);
    }
}

/// A logical line stored in the scrollback buffer (application-output logical line).
/// This represents one logical output line (e.g. one echo/ls output),
/// which may be wider than the terminal and will be wrapped to visual rows during rendering.
#[derive(Debug, Clone)]
pub(super) struct LogicalLine {
    pub id: u64,
    pub cells: Vec<LogicalCell>,
    pub dirty_auto: bool,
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

/// Fixed-size terminal cell with packed style flags and auto-color category.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct Cell {
    pub ch: char,
    pub fg: Color,
    pub bg: Color,
    pub(super) meta: u32,
    /// Index into the screen hyperlink table (0 = none).
    pub hyperlink: u32,
    /// Index into the screen grapheme-cluster table (0 = single scalar `ch`).
    pub grapheme: u32,
    /// Explicit underline color from SGR 58 (`Color::Default` follows fg).
    pub underline_color: Color,
}

impl Cell {
    pub fn bold(&self) -> bool {
        flag(self.meta, FLAG_BOLD)
    }
    pub fn set_bold(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_BOLD, value);
    }

    pub fn italic(&self) -> bool {
        flag(self.meta, FLAG_ITALIC)
    }
    pub fn set_italic(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_ITALIC, value);
    }

    pub fn underline(&self) -> bool {
        flag(self.meta, FLAG_UNDERLINE)
    }
    pub fn set_underline(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_UNDERLINE, value);
        if !value {
            self.set_underline_style(0);
        }
    }
    /// Underline style: 0=single, 1=double, 2=curly, 3=dotted, 4=dashed.
    pub fn underline_style(&self) -> u8 {
        ((self.meta & UNDERLINE_STYLE_MASK) >> UNDERLINE_STYLE_SHIFT) as u8
    }
    pub fn set_underline_style(&mut self, style: u8) {
        let style = style.min(4);
        self.meta =
            (self.meta & !UNDERLINE_STYLE_MASK) | (u32::from(style) << UNDERLINE_STYLE_SHIFT);
    }
    pub fn conceal(&self) -> bool {
        flag(self.meta, FLAG_CONCEAL)
    }
    pub fn set_conceal(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_CONCEAL, value);
    }
    pub fn overline(&self) -> bool {
        flag(self.meta, FLAG_OVERLINE)
    }
    pub fn set_overline(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_OVERLINE, value);
    }

    pub fn blink(&self) -> bool {
        flag(self.meta, FLAG_BLINK)
    }
    pub fn set_blink(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_BLINK, value);
    }

    pub fn reverse(&self) -> bool {
        flag(self.meta, FLAG_REVERSE)
    }
    pub fn set_reverse(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_REVERSE, value);
    }

    pub fn dim(&self) -> bool {
        flag(self.meta, FLAG_DIM)
    }
    pub fn set_dim(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_DIM, value);
    }

    pub fn strikethrough(&self) -> bool {
        flag(self.meta, FLAG_STRIKETHROUGH)
    }
    pub fn set_strikethrough(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_STRIKETHROUGH, value);
    }

    /// Second column of a wcwidth=2 character (do not paint separately).
    pub fn wide_continuation(&self) -> bool {
        flag(self.meta, FLAG_WIDE_CONTINUATION)
    }
    pub fn set_wide_continuation(&mut self, value: bool) {
        set_flag(&mut self.meta, FLAG_WIDE_CONTINUATION, value);
    }

    /// Stored auto-color category, applied only to default-foreground cells.
    pub fn auto_color(&self) -> AutoColor {
        AutoColor::from_bits((self.meta & AUTO_COLOR_MASK) >> AUTO_COLOR_SHIFT)
    }
    pub fn set_auto_color(&mut self, color: AutoColor) {
        self.meta = (self.meta & !AUTO_COLOR_MASK) | (color.bits() << AUTO_COLOR_SHIFT);
    }

    pub(super) fn clear_auto_dirty(&mut self) {
        self.meta &= !FLAG_AUTO_DIRTY;
    }

    /// Style/content identity excluding stored auto-color and dirty bits.
    pub(super) fn content_hash_parts(&self) -> (u32, Color, Color, u32, u32, u32, Color) {
        (
            self.ch as u32,
            self.fg,
            self.bg,
            self.meta & !(AUTO_COLOR_MASK | FLAG_AUTO_DIRTY),
            self.hyperlink,
            self.grapheme,
            self.underline_color,
        )
    }

    fn is_plain_blank(&self) -> bool {
        self.fg == Color::Default
            && self.bg == Color::Default
            && (self.meta & !FLAG_AUTO_DIRTY) == 0
            && self.hyperlink == 0
            && self.grapheme == 0
            && self.underline_color == Color::Default
            && (self.ch == ' ' || self.ch == '\0')
    }
}

impl Default for Cell {
    fn default() -> Self {
        Self {
            ch: ' ',
            fg: Color::Default,
            bg: Color::Default,
            meta: 0,
            hyperlink: 0,
            grapheme: 0,
            underline_color: Color::Default,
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
    if cells[col].wide_continuation() {
        return 0;
    }
    if col + 1 < cells.len() && cells[col + 1].wide_continuation() {
        return 2;
    }
    1
}

/// Number of cells in a row, counting wide characters as 1 (i.e. the logical
/// length ignoring continuation slots).
#[allow(dead_code)]
pub(super) fn count_cells_in_row(cells: &[Cell]) -> usize {
    cells.iter().filter(|c| !c.wide_continuation()).count()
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
        if (c.ch == ' ' || c.ch == '\0') && !c.wide_continuation() {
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
    let mut end = row.len();

    // Always trim trailing unwritten markers (NUL) that come from CJK
    // wide-character wrapping at the right margin.
    while end > 0 {
        let c = row[end - 1];
        if c.ch == '\0' && !c.wide_continuation() {
            end -= 1;
        } else {
            break;
        }
    }

    if trim_trailing_spaces {
        while end > 0 {
            let c = row[end - 1];
            if c.ch == ' ' && !c.wide_continuation() {
                end -= 1;
            } else {
                break;
            }
        }
    }

    // Do not leave a dangling wide-character leader at the logical boundary.
    if end < row.len() && end > 0 && row[end].wide_continuation() {
        end -= 1;
    }

    // Allocate close to the logical cell count instead of letting geometric
    // growth leave up to ~2x unused capacity in long-lived scrollback lines.
    let mut out = Vec::with_capacity(end);
    let mut x = 0;
    while x < end {
        let c = row[x];

        // Skip continuation slots.
        if c.wide_continuation() {
            x += 1;
            continue;
        }

        let width = if x + 1 < end && row[x + 1].wide_continuation() {
            2
        } else {
            1
        };

        out.push(LogicalCell::from_cell(&c, width));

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
        let width = lc.width();

        // Need to wrap?
        if x + width > cols {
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

        row[x] = lc.to_cell();
        if width == 2 && x + 1 < cols {
            row[x + 1] = lc.continuation();
        }

        x += width;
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
        let width = lc.width().max(1);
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

        row[x] = lc.to_cell();
        if width == 2 && x + 1 < cols {
            row[x + 1] = lc.continuation();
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

/// Return the logical cell offset where the last visual segment starts.
/// Used when scrolling a screen image into scrollback without materializing
/// every visual segment of the line.
pub(super) fn last_logical_segment_start(line: &LogicalLine, cols: usize) -> usize {
    if cols == 0 || line.cells.is_empty() {
        return 0;
    }
    let mut x = 0usize;
    let mut start = 0usize;
    for (i, lc) in line.cells.iter().enumerate() {
        let width = lc.width().max(1);
        if x > 0 && x + width > cols {
            x = 0;
            start = i;
        }
        if width == 2 && x + 1 < cols {
            x += 2;
        } else {
            x += 1;
        }
    }
    start
}

/// Count visual rows a logical line wraps into without allocating rows.
pub(super) fn visual_segment_count(line: &LogicalLine, cols: usize) -> usize {
    if cols == 0 || line.cells.is_empty() {
        return 1;
    }
    let mut rows = 1usize;
    let mut x = 0usize;
    for lc in &line.cells {
        let width = lc.width().max(1);
        if x > 0 && x + width > cols {
            rows += 1;
            x = 0;
        }
        if width == 2 && x + 1 < cols {
            x += 2;
        } else {
            x += 1;
        }
    }
    rows
}

/// Layout one visual segment of a logical line on demand. Scrollback stores
/// only logical lines; materializing a single row avoids keeping a second full
/// copy of every historical cell in memory.
pub(super) fn layout_logical_segment_at(
    line: &LogicalLine,
    cols: usize,
    target: usize,
) -> Option<VisualSegment> {
    if cols == 0 {
        return (target == 0).then(|| VisualSegment {
            row: Vec::new(),
            start: 0,
            end: 0,
            wrapped: false,
        });
    }
    if line.cells.is_empty() {
        return (target == 0).then(|| VisualSegment {
            row: vec![Cell::default(); cols],
            start: 0,
            end: 0,
            wrapped: false,
        });
    }
    let mut row = vec![Cell::default(); cols];
    let mut x = 0usize;
    let mut start = 0usize;
    let mut segment_index = 0usize;
    for (i, lc) in line.cells.iter().enumerate() {
        let width = lc.width().max(1);
        if x > 0 && x + width > cols {
            if segment_index == target {
                for cell in row.iter_mut().skip(x) {
                    cell.ch = '\0';
                }
                return Some(VisualSegment {
                    row,
                    start,
                    end: i,
                    wrapped: segment_index > 0,
                });
            }
            segment_index += 1;
            row = vec![Cell::default(); cols];
            x = 0;
            start = i;
        }
        row[x] = lc.to_cell();
        if width == 2 && x + 1 < cols {
            row[x + 1] = lc.continuation();
            x += 2;
        } else {
            x += 1;
        }
    }
    (segment_index == target).then_some(VisualSegment {
        row,
        start,
        end: line.cells.len(),
        wrapped: segment_index > 0,
    })
}

/// Trim default trailing padding and store a scrollback visual row as an exact
/// boxed slice. Scrollback lines are usually much shorter than the terminal
/// width, so avoiding fixed-width row padding saves significant memory.
pub(super) fn compact_visual_row(mut row: Vec<Cell>) -> Box<[Cell]> {
    let mut end = row.len();
    while end > 0 && row[end - 1].is_plain_blank() {
        end -= 1;
    }
    row.truncate(end);
    row.into_boxed_slice()
}

/// Logical-cell offset corresponding to a display column inside a physical row.
pub(super) fn row_logical_offset_for_display_col(row: &[Cell], target_col: usize) -> usize {
    let mut display_col = 0usize;
    let mut x = 0usize;
    let mut logical = 0usize;

    while x < row.len() && display_col < target_col {
        if row[x].wide_continuation() {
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
        .map(|c| c.width().max(1))
        .sum()
}

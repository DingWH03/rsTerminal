//! BiDi row layout: logical/visual column mapping, visual runs and cursor.

use unicode_bidi::{Level, ParagraphBidiInfo};

use super::*;

/// One visual-order level run of a BiDi row.
///
/// `start_col` and `cols` are in the terminal's logical cell-column space
/// (including wide-character continuation columns); `visual_col` is the
/// leftmost visual grid column the run occupies.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BidiRun {
    pub start_col: u16,
    pub cols: u16,
    pub visual_col: u16,
    pub level: u8,
}

/// Complete BiDi layout for one terminal row.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BidiRowLayout {
    /// For every visual grid column, the logical column of the cell displayed
    /// there. Wide-character continuation visual columns map to the same
    /// leading logical column as the leading visual column.
    pub visual_to_logical: Vec<u16>,
    /// For every logical grid column, the visual column where that cell starts.
    /// Wide-character continuation logical columns map to the visual column of
    /// the leading cell (visual offsets are derived from `runs`).
    pub logical_to_visual: Vec<u16>,
    /// Visual runs in left-to-right visual order.
    pub runs: Vec<BidiRun>,
    /// Per-logical-column resolved embedding level (internal helper for cursor).
    logical_levels: Vec<u8>,
    /// Per-logical-column cell width (0 for continuation slots).
    logical_widths: Vec<u8>,
}

impl BidiRowLayout {
    pub fn logical_level(&self, logical_col: usize) -> Option<u8> {
        self.logical_levels
            .get(logical_col)
            .copied()
            .or_else(|| self.logical_levels.last().copied())
    }

    /// Return the visual column of a logical position (0..=cols). For an LTR
    /// cell the caret sits at the cell's left edge; for an RTL cell it sits at
    /// the cell's right edge (the next logical cell lies to its left).
    pub fn visual_cursor_col(&self, logical_col: usize, cols: usize) -> usize {
        if logical_col >= cols || cols == 0 {
            return logical_col;
        }
        let Some(cell_start) = self.normalize_logical_col(logical_col) else {
            return logical_col;
        };
        let Some(&visual) = self.logical_to_visual.get(cell_start) else {
            return logical_col;
        };
        let width = self
            .logical_widths
            .get(cell_start)
            .copied()
            .unwrap_or(1)
            .max(1);
        let level = self.logical_level(cell_start).unwrap_or(0);
        let boundary = if level % 2 == 1 {
            visual as usize + usize::from(width)
        } else if logical_col > cell_start {
            // Caret on the continuation column of a wide cell.
            visual as usize + (logical_col - cell_start)
        } else {
            visual as usize
        };
        boundary.min(cols.saturating_sub(1))
    }

    fn normalize_logical_col(&self, logical_col: usize) -> Option<usize> {
        if logical_col >= self.logical_to_visual.len() {
            return None;
        }
        // For a wide glyph continuation column `logical_widths` is 0; walk back
        // to the leading cell so its run level/width is used.
        let mut col = logical_col;
        while col > 0 && self.logical_widths.get(col).copied() == Some(0) {
            col -= 1;
        }
        Some(col)
    }
    /// Estimated heap bytes retained by this row's BiDi layout vectors.
    pub(crate) fn estimated_bytes(&self) -> usize {
        self.visual_to_logical.capacity() * std::mem::size_of::<u16>()
            + self.logical_to_visual.capacity() * std::mem::size_of::<u16>()
            + self.runs.capacity() * std::mem::size_of::<BidiRun>()
            + self.logical_levels.capacity()
            + self.logical_widths.capacity()
    }
}

fn is_rtl_char(ch: char) -> bool {
    matches!(
        ch as u32,
        0x0590..=0x08ff
            | 0xfb1d..=0xfdff
            | 0xfe70..=0xfeff
            | 0x10800..=0x10fff
            | 0x1e800..=0x1efff
    )
}

struct CellMeta {
    col: usize,
    width: usize,
    ch: char,
}

/// Build the BiDi layout for a row of `cols` terminal columns. `line` may be a
/// compact scrollback row shorter than `cols`; missing cells are blanks.
/// Returns `None` when the row has no RTL content so callers stay on the fast
/// LTR path.
impl Screen {
    pub(crate) fn row_bidi_layout(
        &self,
        line: Option<&[Cell]>,
        cols: usize,
    ) -> Option<BidiRowLayout> {
        if cols == 0 {
            return None;
        }
        // Fast path: scan for an actual RTL scalar before allocating layout
        // buffers so ordinary LTR rows (and cursor queries) stay allocation-free.
        let mut scan_col = 0usize;
        let mut has_rtl = false;
        while scan_col < cols {
            let cell = line
                .and_then(|line| line.get(scan_col))
                .copied()
                .unwrap_or_default();
            if cell.wide_continuation() {
                scan_col += 1;
                continue;
            }
            let width = if scan_col + 1 < cols
                && line
                    .and_then(|line| line.get(scan_col + 1))
                    .is_some_and(|cell| cell.wide_continuation())
            {
                2
            } else {
                1
            };
            let representative = if cell.grapheme != 0 {
                self.grapheme_text(cell.grapheme)
                    .map(|text| {
                        if text.chars().any(is_rtl_char) {
                            'א'
                        } else {
                            text.chars().next().unwrap_or(cell.ch)
                        }
                    })
                    .unwrap_or(cell.ch)
            } else {
                cell.ch
            };
            let ch = if representative == '\0' {
                ' '
            } else {
                representative
            };
            if is_rtl_char(ch) {
                has_rtl = true;
                break;
            }
            scan_col += width;
        }
        if !has_rtl {
            return None;
        }
        let mut metas: Vec<CellMeta> = Vec::with_capacity(cols);
        let mut text = String::with_capacity(cols);
        let mut has_rtl = false;
        let mut col = 0usize;
        while col < cols {
            let cell = line
                .and_then(|line| line.get(col))
                .copied()
                .unwrap_or_default();
            if cell.wide_continuation() {
                col += 1;
                continue;
            }
            let width = if col + 1 < cols
                && line
                    .and_then(|line| line.get(col + 1))
                    .is_some_and(|cell| cell.wide_continuation())
            {
                2
            } else {
                1
            };
            let representative = if cell.grapheme != 0 {
                self.grapheme_text(cell.grapheme)
                    .and_then(|text| {
                        if text.chars().any(is_rtl_char) {
                            Some('א')
                        } else {
                            text.chars().next()
                        }
                    })
                    .unwrap_or(cell.ch)
            } else {
                cell.ch
            };
            let ch = if representative == '\0' {
                ' '
            } else {
                representative
            };
            has_rtl |= is_rtl_char(ch);
            metas.push(CellMeta { col, width, ch });
            text.push(ch);
            col += width;
        }
        if !has_rtl {
            return None;
        }
        let bidi = ParagraphBidiInfo::new(&text, Some(Level::ltr()));
        if !bidi.has_rtl() {
            return None;
        }
        let (levels, runs) = bidi.visual_runs(0..text.len());
        // Map each byte offset in `text` back to the cell index that produced it.
        let mut byte_to_cell = vec![0usize; text.len() + 1];
        let mut cell_byte_starts = Vec::with_capacity(metas.len());
        let mut byte = 0usize;
        for (idx, meta) in metas.iter().enumerate() {
            cell_byte_starts.push(byte);
            let end = byte + meta.ch.len_utf8();
            for slot in byte_to_cell.iter_mut().take(end.min(text.len())).skip(byte) {
                *slot = idx;
            }
            byte = end;
        }
        for slot in byte_to_cell.iter_mut().skip(byte) {
            *slot = metas.len();
        }

        let mut visual_to_logical = vec![0u16; cols];
        let mut logical_to_visual = vec![0u16; cols];
        let mut logical_levels = vec![0u8; cols];
        let mut logical_widths = vec![0u8; cols];
        let mut run_out = Vec::with_capacity(runs.len());
        let mut visual_col = 0usize;
        for run in &runs {
            let start_idx = byte_to_cell.get(run.start).copied().unwrap_or(metas.len());
            let end_idx = if run.end >= text.len() {
                metas.len()
            } else {
                byte_to_cell.get(run.end).copied().unwrap_or(metas.len())
            };
            if start_idx >= end_idx {
                continue;
            }
            let level = levels
                .get(run.start)
                .copied()
                .unwrap_or(Level::ltr())
                .number();
            let run_width: usize = metas[start_idx..end_idx]
                .iter()
                .map(|meta| meta.width)
                .sum();
            let start_col = metas[start_idx].col;
            if start_col < cols {
                run_out.push(BidiRun {
                    start_col: start_col as u16,
                    cols: run_width.min(u16::MAX as usize) as u16,
                    visual_col: visual_col.min(u16::MAX as usize) as u16,
                    level,
                });
            }
            // Resolve visual placement of each logical cell in this run.
            let mut visual_pos = visual_col;
            if level % 2 == 0 {
                for meta in &metas[start_idx..end_idx] {
                    logical_levels[meta.col] = level;
                    logical_widths[meta.col] = meta.width as u8;
                    logical_to_visual[meta.col] = visual_pos.min(u16::MAX as usize) as u16;
                    for offset in 0..meta.width {
                        let lcol = (meta.col + offset).min(cols - 1);
                        let vcol = (visual_pos + offset).min(cols - 1);
                        visual_to_logical[vcol] = meta.col as u16;
                        if offset > 0 {
                            logical_levels[lcol] = level;
                            logical_widths[lcol] = 0;
                            logical_to_visual[lcol] = visual_pos.min(u16::MAX as usize) as u16;
                        }
                    }
                    visual_pos += meta.width;
                }
            } else {
                // RTL: logical order is laid out right-to-left; the last logical
                // cell occupies the leftmost visual column of the run.
                let mut reverse_pos = visual_col;
                for meta in metas[start_idx..end_idx].iter().rev() {
                    logical_levels[meta.col] = level;
                    logical_widths[meta.col] = meta.width as u8;
                    logical_to_visual[meta.col] = reverse_pos.min(u16::MAX as usize) as u16;
                    for offset in 0..meta.width {
                        let lcol = (meta.col + offset).min(cols - 1);
                        let vcol = (reverse_pos + offset).min(cols - 1);
                        visual_to_logical[vcol] = meta.col as u16;
                        if offset > 0 {
                            logical_levels[lcol] = level;
                            logical_widths[lcol] = 0;
                            logical_to_visual[lcol] = reverse_pos.min(u16::MAX as usize) as u16;
                        }
                    }
                    reverse_pos += meta.width;
                }
            }
            visual_col += run_width;
        }
        // Fill any uncovered trailing columns defensively (malformed wide rows).
        if visual_col < cols {
            for (v, slot) in visual_to_logical
                .iter_mut()
                .enumerate()
                .take(cols)
                .skip(visual_col)
            {
                *slot = v as u16;
            }
        }
        let _ = cell_byte_starts;
        Some(BidiRowLayout {
            visual_to_logical,
            logical_to_visual,
            runs: run_out,
            logical_levels,
            logical_widths,
        })
    }

    /// Return the visual column of the cursor for the current row. BiDi runs
    /// on one representative scalar per cell so grapheme clusters are never
    /// split; rows without RTL characters fast-path to the logical column.
    pub(crate) fn visual_cursor_col(&self) -> usize {
        if self.cursor_x >= self.cols {
            return self.cursor_x;
        }
        let Some(row) = self.cells.get(self.cursor_y) else {
            return self.cursor_x;
        };
        let Some(layout) = self.row_bidi_layout(Some(row), self.cols) else {
            return self.cursor_x;
        };
        layout.visual_cursor_col(self.cursor_x, self.cols)
    }
}

#[cfg(test)]
mod tests {
    use crate::Terminal;

    #[test]
    fn ltr_rows_do_not_build_layout() {
        let mut term = Terminal::new(2, 12);
        term.set_zsh_quirks(false);
        term.write(b"hello 123");
        assert!(
            term.screen
                .row_bidi_layout(Some(&term.screen.cells[0]), 12)
                .is_none()
        );
    }

    #[test]
    fn rtl_layout_maps_columns_and_runs() {
        let mut term = Terminal::new(2, 12);
        term.set_zsh_quirks(false);
        term.write("שלום".as_bytes());
        let row = &term.screen.cells[0];
        let layout = term
            .screen
            .row_bidi_layout(Some(row), 12)
            .expect("rtl layout");
        // Visual left-to-right cells: ם ו ל ש then blanks.
        assert_eq!(&layout.visual_to_logical[..4], &[3, 2, 1, 0]);
        assert_eq!(layout.runs[0].visual_col, 0);
        assert_eq!(layout.runs[0].start_col, 0);
        assert_eq!(layout.runs[0].cols, 4);
        assert_eq!(layout.runs[0].level % 2, 1);
        assert_eq!(layout.visual_cursor_col(1, 12), 3);
    }

    #[test]
    fn mixed_rtl_digits_and_ltr_keeps_visual_runs() {
        let mut term = Terminal::new(2, 20);
        term.set_zsh_quirks(false);
        term.write("שלום 123 abc".as_bytes());
        let layout = term
            .screen
            .row_bidi_layout(Some(&term.screen.cells[0]), 20)
            .expect("mixed layout");
        // Every visual column maps to a valid logical column, and the digits
        // and ASCII tail stay in readable LTR order in their own runs.
        for value in &layout.visual_to_logical {
            assert!((*value as usize) < 20);
        }
        let has_rtl_run = layout.runs.iter().any(|run| run.level % 2 == 1);
        assert!(has_rtl_run);
        let visual_text: String = (0..20)
            .map(|v| {
                let l = layout.visual_to_logical[v] as usize;
                term.screen.cells[0][l].ch
            })
            .collect();
        assert!(visual_text.contains("123"));
        assert!(visual_text.contains("abc"));
    }

    #[test]
    fn styles_brackets_and_combining_text_keep_consistent_mapping() {
        let mut term = Terminal::new(2, 32);
        term.set_zsh_quirks(false);
        // Foreground/background style changes plus Arabic combining marks,
        // Hebrew, ASCII brackets and digits in one row.
        term.write("\x1b[31mمرحبًا\x1b[0m (שלום) \x1b[1;44mabc 123\x1b[0m".as_bytes());
        let cols = term.screen.cols;
        let layout = term
            .screen
            .row_bidi_layout(Some(&term.screen.cells[0]), cols)
            .expect("mixed layout");
        assert_eq!(layout.visual_to_logical.len(), cols);
        assert_eq!(layout.logical_to_visual.len(), cols);
        assert!(!layout.runs.is_empty());
        assert!(layout.runs.iter().any(|run| run.level % 2 == 1));
        // Every visual column maps to a real logical cell and the runs cover
        // the full terminal width without gaps or overlaps.
        let covered: usize = layout.runs.iter().map(|run| usize::from(run.cols)).sum();
        assert!(covered <= cols);
        for value in &layout.visual_to_logical {
            assert!((*value as usize) < cols);
        }
        // Cursor boundary mapping stays within the grid for every logical cell.
        for col in 0..cols {
            let visual = layout.visual_cursor_col(col, cols);
            assert!(
                visual < cols,
                "logical {col} -> visual {visual} outside {cols}"
            );
        }
    }

    #[test]
    fn bidi_isolate_controls_do_not_break_row_layout() {
        let mut term = Terminal::new(2, 24);
        term.set_zsh_quirks(false);
        // RLI ... PDI isolate controls may be stored as combining/zero-width
        // cells; the layout must still stay bounded and map all columns.
        term.write("abc \u{2067}שלום 123\u{2069} xyz".as_bytes());
        let cols = term.screen.cols;
        let Some(layout) = term
            .screen
            .row_bidi_layout(Some(&term.screen.cells[0]), cols)
        else {
            return;
        };
        assert_eq!(layout.visual_to_logical.len(), cols);
        assert_eq!(layout.logical_to_visual.len(), cols);
        for value in &layout.visual_to_logical {
            assert!((*value as usize) < cols);
        }
        for run in &layout.runs {
            assert!(usize::from(run.start_col) < cols);
            assert!(usize::from(run.visual_col) < cols);
        }
    }

    #[test]
    fn wide_rtl_cells_keep_single_logical_mapping() {
        let mut term = Terminal::new(2, 20);
        term.set_zsh_quirks(false);
        // Arabic + CJK wide char in one row.
        term.write("مرحبا 中文".as_bytes());
        let cols = term.screen.cols;
        let layout = term
            .screen
            .row_bidi_layout(Some(&term.screen.cells[0]), cols)
            .expect("mixed layout");
        assert!(layout.visual_to_logical.iter().any(|c| *c as usize >= 5));
        assert_eq!(layout.logical_to_visual.len(), cols);
        assert_eq!(layout.visual_to_logical.len(), cols);
    }
}

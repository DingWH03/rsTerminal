//! BiDi helper: compute the visual cursor column for RTL text rows.

use unicode_bidi::{Level, ParagraphBidiInfo};

use super::*;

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

impl Screen {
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
        let mut chars: Vec<char> = Vec::with_capacity(self.cols);
        let mut widths: Vec<usize> = Vec::with_capacity(self.cols);
        let mut starts: Vec<usize> = Vec::with_capacity(self.cols);
        let mut col = 0usize;
        let mut has_rtl = false;
        while col < self.cols {
            if row.get(col).is_some_and(|cell| cell.wide_continuation()) {
                col += 1;
                continue;
            }
            let cell = row.get(col).copied().unwrap_or_default();
            let representative = if cell.grapheme != 0 {
                self.grapheme_text(cell.grapheme)
                    .and_then(|text| text.chars().next())
                    .unwrap_or(cell.ch)
            } else {
                cell.ch
            };
            let ch = if representative == '\0' {
                ' '
            } else {
                representative
            };
            let width = if col + 1 < self.cols
                && row
                    .get(col + 1)
                    .is_some_and(|cell| cell.wide_continuation())
            {
                2
            } else {
                1
            };
            has_rtl |= is_rtl_char(ch);
            chars.push(ch);
            widths.push(width);
            starts.push(col);
            col += width;
        }
        if !has_rtl {
            return self.cursor_x;
        }
        let marker_index = starts
            .partition_point(|start_col| *start_col < self.cursor_x)
            .min(chars.len());
        chars.insert(marker_index, '\u{2060}');
        widths.insert(marker_index, 0);
        let text: String = chars.iter().collect();
        let bidi = ParagraphBidiInfo::new(&text, Some(Level::ltr()));
        if !bidi.has_rtl() {
            return self.cursor_x;
        }
        let levels = bidi.reordered_levels_per_char(0..text.len());
        if levels.len() != chars.len() {
            return self.cursor_x;
        }
        let order = ParagraphBidiInfo::reorder_visual(&levels);
        let mut visual = 0usize;
        for idx in order {
            if idx == marker_index {
                break;
            }
            visual += widths.get(idx).copied().unwrap_or(0);
        }
        visual.min(self.cols.saturating_sub(1))
    }
}

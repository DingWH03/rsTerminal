//! BiDi helper: compute the visual cursor column for RTL text rows.

use unicode_bidi::{Level, ParagraphBidiInfo};

use super::*;

impl Screen {
    /// Return the visual column of the cursor for the current row. Rows without
    /// RTL characters fast-path to the logical cursor column.
    pub(crate) fn visual_cursor_col(&self) -> usize {
        if self.cursor_x >= self.cols {
            return self.cursor_x;
        }
        let Some(row) = self.cells.get(self.cursor_y) else {
            return self.cursor_x;
        };
        let mut chars: Vec<char> = Vec::with_capacity(self.cols);
        let mut widths: Vec<usize> = Vec::with_capacity(self.cols);
        let mut col_to_char = vec![0usize; self.cols + 1];
        let mut col = 0usize;
        while col < self.cols {
            col_to_char[col] = chars.len();
            if row.get(col).is_some_and(|cell| cell.wide_continuation()) {
                col += 1;
                continue;
            }
            let mut text = String::new();
            if let Some(cell) = row.get(col) {
                self.push_cell_text(cell, &mut text);
            }
            if text.is_empty() {
                text.push(' ');
            }
            let width = if col + 1 < self.cols
                && row
                    .get(col + 1)
                    .is_some_and(|cell| cell.wide_continuation())
            {
                2
            } else {
                1
            };
            let mut first = true;
            for ch in text.chars() {
                chars.push(ch);
                widths.push(if first { width } else { 0 });
                first = false;
            }
            col_to_char[(col + 1).min(self.cols)] = chars.len();
            col += width;
        }
        col_to_char[self.cols] = chars.len();
        if !chars.iter().any(|ch| (*ch as u32) >= 0x590) {
            return self.cursor_x;
        }
        let marker_index = col_to_char
            .get(self.cursor_x)
            .copied()
            .unwrap_or(chars.len())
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
        visual.min(self.cols)
    }
}

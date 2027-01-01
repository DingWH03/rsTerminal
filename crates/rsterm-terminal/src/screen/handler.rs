//! `TermHandler` implementation translating parser events into screen mutations.

use super::*;
use crate::parser::{TermEvent, TermHandler};

impl TermHandler for Screen {
    fn print(&mut self, c: char) {
        self.flush_pending_cr(true);
        self.suppress_extra_crlf_newline = false;
        if !self.in_alternate_screen() && self.in_zsh_line_pad && c != ' ' {
            self.in_zsh_line_pad = false;
        }
        let ch = match self.charset {
            0 => match self.g0_charset {
                Charset::UsAscii => c,
                Charset::DecGraphics => dec_graphics(c),
            },
            1 => match self.g1_charset {
                Charset::UsAscii => c,
                Charset::DecGraphics => dec_graphics(c),
            },
            _ => c,
        };
        self.put_char(ch);
    }

    fn execute(&mut self, byte: u8) {
        match byte {
            0x07 => {
                self.bell_seq = self.bell_seq.wrapping_add(1);
            }
            0x08 => {
                self.flush_pending_cr(false);
                self.backspace();
            }
            0x7F => {
                self.flush_pending_cr(false);
                self.erase_left();
            }
            0x09 => {
                self.flush_pending_cr(false);
                self.advance_tabs();
            }
            0x0A..=0x0C => {
                let preceded_by_cr = self.pending_cr;
                let double_cr = self.pending_double_cr;
                self.pending_cr = false;
                self.pending_double_cr = false;
                self.pending_wrap = false;
                self.join_next_grapheme = false;
                if self.linefeed_newline_mode {
                    self.cursor_x = 0;
                }
                self.newline_from_lf(preceded_by_cr, double_cr);
            }
            0x0D => {
                self.pending_wrap = false;
                self.join_next_grapheme = false;
                if !self.zsh_quirks {
                    self.cursor_x = 0;
                    self.pending_cr = false;
                    self.pending_double_cr = false;
                    self.suppress_extra_crlf_newline = false;
                    return;
                }
                self.pending_double_cr = self.pending_cr;
                self.pending_cr = true;
                self.suppress_extra_crlf_newline = false;
            }
            0x0E => {
                self.flush_pending_cr(false);
                self.charset = 1;
            }
            0x0F => {
                self.flush_pending_cr(false);
                self.charset = 0;
            }
            _ => {}
        }
    }

    fn esc_dispatch(&mut self, intermediates: &[u8], final_byte: u8) {
        self.flush_pending_cr(false);
        // SS3 (ESC O x): same cursor motion as CSI ESC [ x.
        if intermediates == *b"O" && matches!(final_byte, b'A'..=b'D') {
            self.handle_csi(&[1], &[], &[], final_byte);
            return;
        }
        // SCS designations arrive as ESC ( <final> / ESC ) <final>.
        if intermediates == *b"(" {
            self.g0_charset = match final_byte {
                b'0' => Charset::DecGraphics,
                _ => Charset::UsAscii,
            };
            return;
        }
        if intermediates == *b")" {
            self.g1_charset = match final_byte {
                b'0' => Charset::DecGraphics,
                _ => Charset::UsAscii,
            };
            return;
        }
        if intermediates == *b"#" && final_byte == b'8' {
            self.screen_alignment_pattern();
            return;
        }
        if !intermediates.is_empty() {
            return;
        }

        match final_byte {
            b'D' => self.maybe_newline(), // IND
            b'E' => {
                // NEL
                self.cursor_x = 0;
                self.maybe_newline();
            }
            b'H' => {
                // HTS
                if self.cursor_x < self.cols {
                    self.tab_stops[self.cursor_x] = true;
                }
            }
            b'M' => {
                // RI
                if self.cursor_y == self.scroll_top {
                    self.scroll_down(1);
                } else {
                    self.cursor_y = self.cursor_y.saturating_sub(1);
                }
            }
            b'7' => self.save_cursor_state(),    // DECSC
            b'8' => self.restore_cursor_state(), // DECRC
            b'=' => self.app_keypad = true,      // DECKPAM
            b'>' => self.app_keypad = false,     // DECKPNM
            b'c' => {
                // RIS — reset to initial state, preserving grapheme epoch so
                // frame row caches cannot mix old cluster ids with new ones.
                let epoch = self.grapheme_epoch.wrapping_add(1);
                let next_image_id = self.next_image_id;
                let rows = self.rows;
                let cols = self.cols;
                *self = Self::new(rows, cols);
                self.grapheme_epoch = epoch;
                self.next_image_id = next_image_id;
            }
            _ => {}
        }
    }

    fn csi_dispatch(&mut self, params: &[i64], intermediates: &[u8], final_byte: u8) {
        self.handle_csi(params, &[], intermediates, final_byte);
    }

    fn csi_dispatch_sub(
        &mut self,
        params: &[i64],
        subparams: &[Vec<i64>],
        intermediates: &[u8],
        final_byte: u8,
    ) {
        self.handle_csi(params, subparams, intermediates, final_byte);
    }

    fn dcs_dispatch(&mut self, data: &str) {
        self.flush_pending_cr(false);
        if let Some(payload) = data.strip_prefix('q') {
            self.handle_sixel(payload);
            return;
        }
        if let Some(reply) = data.strip_prefix('$') {
            let response = self.decrqss_reply(reply);
            self.outgoing
                .push(TermEvent::Response(response.into_bytes()));
            return;
        }
        self.handle_xtgettcap(data);
    }

    fn osc_dispatch(&mut self, data: &str) {
        self.flush_pending_cr(false);
        self.handle_osc(data);
    }

    fn apc_dispatch(&mut self, data: &str) {
        self.flush_pending_cr(false);
        self.handle_apc(data);
    }
}

impl Screen {
    fn handle_csi(
        &mut self,
        params: &[i64],
        subparams: &[Vec<i64>],
        intermediates: &[u8],
        final_byte: u8,
    ) {
        self.flush_pending_cr(false);
        let def = |i: usize, d: i64| -> i64 {
            params
                .get(i)
                .map(|&v| if v == 0 { d } else { v })
                .unwrap_or(d)
        };
        let bounded = |i: usize, default: i64, max: usize| -> usize {
            let max = max.max(1);
            let raw = def(i, default);
            if raw <= 1 {
                1usize.min(max)
            } else {
                (raw as u64).min(max as u64) as usize
            }
        };

        // Sequences with intermediates/private prefixes are dispatched first
        // so they can never be misread as a plain CSI command (for example
        // vim's `CSI > 4 ; 2 m` modifyOtherKeys request must not become SGR).
        match (intermediates, final_byte) {
            (b"?", b'h') | (b"?", b'l') => {
                let set = final_byte == b'h';
                for &p in params {
                    self.set_private_mode(p, set);
                }
                return;
            }
            (b">", b'm') => {
                // xterm modifyOtherKeys: CSI > 4 ; n m
                if params.first().copied().unwrap_or(4) == 4 {
                    let mode = params.get(1).copied().unwrap_or(0).clamp(0, 2) as u8;
                    self.modify_other_keys = mode;
                }
                return;
            }
            (b"?", b'm') => {
                // XTQMODKEYS: CSI ? 4 m -> CSI > 4 ; mode m
                if params.first().copied().unwrap_or(4) == 4 {
                    let response = format!("\x1b[>4;{}m", self.modify_other_keys);
                    self.outgoing
                        .push(TermEvent::Response(response.into_bytes()));
                }
                return;
            }
            (b">", b'u') => {
                // Kitty keyboard protocol push flags.
                let flags = params.first().copied().unwrap_or(0).clamp(0, 31) as u8;
                if self.kitty_keyboard_stack.len() < 64 {
                    self.kitty_keyboard_stack.push(flags);
                }
                return;
            }
            (b"<", b'u') => {
                // Kitty keyboard protocol pop.
                let count = params.first().copied().unwrap_or(1).clamp(1, 64) as usize;
                for _ in 0..count {
                    if self.kitty_keyboard_stack.len() > 1 {
                        self.kitty_keyboard_stack.pop();
                    }
                }
                return;
            }
            (b"=", b'u') => {
                // Kitty keyboard protocol set/add/remove flags.
                let flags = params.first().copied().unwrap_or(0).clamp(0, 31) as u8;
                let mode = params.get(1).copied().unwrap_or(1);
                let current = self.kitty_keyboard_flags();
                let next = match mode {
                    2 => current | flags,
                    3 => current & !flags,
                    _ => flags,
                };
                if let Some(slot) = self.kitty_keyboard_stack.last_mut() {
                    *slot = next;
                }
                return;
            }
            (b"?", b'u') => {
                let response = format!("\x1b[?{}u", self.kitty_keyboard_flags());
                self.outgoing
                    .push(TermEvent::Response(response.into_bytes()));
                return;
            }
            (b" ", b'q') => {
                // DECSCUSR: CSI Ps SP q
                self.cursor_style = params.first().copied().unwrap_or(0).clamp(0, 6) as u8;
                return;
            }
            (b"!", b'p') => {
                // DECSTR soft reset.
                self.soft_reset();
                return;
            }
            (b"$", b'p') => {
                // DECRQM (ANSI modes).
                let mode = params.first().copied().unwrap_or(0);
                let status = self.mode_status(false, mode);
                let response = format!("\x1b[{mode};{status}$y");
                self.outgoing
                    .push(TermEvent::Response(response.into_bytes()));
                return;
            }
            (b"?$", b'p') => {
                // DECRQM (DEC private modes).
                let mode = params.first().copied().unwrap_or(0);
                let status = self.mode_status(true, mode);
                let response = format!("\x1b[?{mode};{status}$y");
                self.outgoing
                    .push(TermEvent::Response(response.into_bytes()));
                return;
            }
            (b">", b'c') => {
                self.outgoing
                    .push(TermEvent::Response(b"\x1b[>0;276;0c".to_vec()));
                return;
            }
            (b"?", b'n') => {
                // Extended cursor position report (DECXCPR).
                if params.first().copied().unwrap_or(0) == 6 {
                    let resp = format!("\x1b[?{};{}R", self.cursor_y + 1, self.cursor_x + 1);
                    self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                }
                return;
            }
            (b">", b'q') => {
                // XTVERSION
                let version = format!("\x1bP>|rsTerminal({})\x1b\\", env!("CARGO_PKG_VERSION"));
                self.outgoing
                    .push(TermEvent::Response(version.into_bytes()));
                return;
            }
            (b"", _) => {}
            _ => return,
        }

        // Plain CSI (no intermediates). h/l and m have their own handlers.
        match final_byte {
            b'h' | b'l' => {
                let set = final_byte == b'h';
                for &p in params {
                    match p {
                        // Keep accepting non-private alt-screen forms used by
                        // legacy applications/tests.
                        47 | 1047 => {
                            if set {
                                self.enter_alternate_screen(false);
                            } else {
                                self.leave_alternate_screen(false);
                            }
                        }
                        1049 => {
                            if set {
                                self.enter_alternate_screen(true);
                            } else {
                                self.leave_alternate_screen(true);
                            }
                        }
                        4 => self.insert_mode = set,
                        20 => self.linefeed_newline_mode = set,
                        25 => self.cursor_visible = set,
                        _ => {}
                    }
                }
            }
            b'A' => {
                self.pending_wrap = false;
                let n = bounded(0, 1, self.rows);
                self.cursor_y = self.cursor_y.saturating_sub(n);
            }
            b'B' => {
                self.pending_wrap = false;
                let n = bounded(0, 1, self.rows);
                let limit = self.rows.saturating_sub(1);
                self.cursor_y = self.cursor_y.saturating_add(n).min(limit);
            }
            b'C' => {
                self.pending_wrap = false;
                let n = bounded(0, 1, self.cols.saturating_mul(self.rows).max(self.cols));
                if self.in_alternate_screen() {
                    self.cursor_x = self
                        .cursor_x
                        .saturating_add(n)
                        .min(self.cols.saturating_sub(1));
                    self.normalize_cursor_x();
                } else {
                    self.cursor_step_right(n);
                }
            }
            b'D' => {
                self.pending_wrap = false;
                let n = bounded(0, 1, self.cols.saturating_mul(self.rows).max(self.cols));
                if self.in_alternate_screen() {
                    self.cursor_x = self.cursor_x.saturating_sub(n);
                    self.normalize_cursor_x();
                } else {
                    let mut remaining = n;
                    while remaining > 0
                        && self.cursor_y > 0
                        && self.cursor_x == 0
                        && self.wrapped.get(self.cursor_y).copied().unwrap_or(false)
                    {
                        self.cursor_y -= 1;
                        self.cursor_x = self.cols.saturating_sub(1);
                        self.normalize_cursor_x();
                        remaining -= 1;
                    }
                    if remaining > 0 {
                        self.cursor_step_left(remaining);
                    }
                }
            }
            b'E' => {
                self.pending_wrap = false;
                let n = bounded(0, 1, self.rows);
                self.cursor_x = 0;
                let limit = self.rows.saturating_sub(1);
                self.cursor_y = self.cursor_y.saturating_add(n).min(limit);
            }
            b'F' => {
                self.pending_wrap = false;
                let n = bounded(0, 1, self.rows);
                self.cursor_x = 0;
                self.cursor_y = self.cursor_y.saturating_sub(n);
            }
            b'G' => {
                self.pending_wrap = false;
                let n = bounded(0, 1, self.cols);
                self.cursor_x = n.saturating_sub(1).min(self.cols.saturating_sub(1));
            }
            b'`' => {
                // HPA
                self.pending_wrap = false;
                let n = bounded(0, 1, self.cols);
                self.cursor_x = n.saturating_sub(1).min(self.cols.saturating_sub(1));
            }
            b'H' | b'f' => {
                let row = bounded(0, 1, self.rows);
                let col = bounded(1, 1, self.cols);
                self.set_cursor(row.saturating_sub(1), col.saturating_sub(1));
            }
            b'J' => {
                let n = def(0, 0);
                match n {
                    0 => {
                        self.erase_cells_in_row(self.cursor_y, self.cursor_x, self.cols, false);
                        if self.cursor_y < self.rows && self.cols > 0 {
                            self.remove_screen_images_in_rect(
                                self.cursor_y,
                                self.cursor_y,
                                self.cursor_x,
                                self.cols - 1,
                            );
                        }
                        for y in (self.cursor_y + 1)..self.rows {
                            self.erase_cells_in_row(y, 0, self.cols, false);
                        }
                        if self.cursor_y + 1 < self.rows && self.cols > 0 {
                            self.remove_screen_images_in_rect(
                                self.cursor_y + 1,
                                self.rows - 1,
                                0,
                                self.cols - 1,
                            );
                        }
                    }
                    1 => {
                        for y in 0..self.cursor_y {
                            self.erase_cells_in_row(y, 0, self.cols, false);
                        }
                        if self.cursor_y > 0 && self.cols > 0 {
                            self.remove_screen_images_in_rect(
                                0,
                                self.cursor_y - 1,
                                0,
                                self.cols - 1,
                            );
                        }
                        self.erase_cells_in_row(
                            self.cursor_y,
                            0,
                            self.cursor_x.saturating_add(1),
                            false,
                        );
                        if self.cursor_y < self.rows && self.cols > 0 {
                            self.remove_screen_images_in_rect(
                                self.cursor_y,
                                self.cursor_y,
                                0,
                                self.cursor_x.min(self.cols - 1),
                            );
                        }
                    }
                    2 => {
                        for y in 0..self.rows {
                            self.erase_cells_in_row(y, 0, self.cols, true);
                        }
                        self.clear_screen_images();
                    }
                    3 => {
                        self.clear_scrollback();
                        self.clear_all_images();
                    }
                    _ => {}
                }
            }
            b'K' => {
                let n = def(0, 0);
                let y = self.cursor_y;
                match n {
                    0 => {
                        self.erase_cells_in_row(y, self.cursor_x, self.cols, false);
                        if y < self.rows && self.cols > 0 {
                            self.remove_screen_images_in_rect(y, y, self.cursor_x, self.cols - 1);
                        }
                    }
                    1 => {
                        self.erase_cells_in_row(y, 0, self.cursor_x.saturating_add(1), false);
                        if y < self.rows && self.cols > 0 {
                            self.remove_screen_images_in_rect(
                                y,
                                y,
                                0,
                                self.cursor_x.min(self.cols - 1),
                            );
                        }
                    }
                    2 => {
                        self.erase_cells_in_row(y, 0, self.cols, false);
                        if y < self.rows && self.cols > 0 {
                            self.remove_screen_images_in_rect(y, y, 0, self.cols - 1);
                        }
                    }
                    _ => {}
                }
            }
            b'L' => {
                let n = bounded(0, 1, self.rows);
                self.insert_lines_images(self.cursor_y, n);
                for _ in 0..n {
                    let mut recycled = self.cells.remove(self.scroll_bottom);
                    self.wrapped.remove(self.scroll_bottom);
                    self.dirty_auto_rows.remove(self.scroll_bottom);
                    recycled.fill(Cell::default());
                    self.cells.insert(self.cursor_y, recycled);
                    self.wrapped.insert(self.cursor_y, false);
                    self.dirty_auto_rows.insert(self.cursor_y, false);
                }
            }
            b'M' => {
                let n = bounded(0, 1, self.rows);
                self.delete_lines_images(self.cursor_y, n);
                for _ in 0..n {
                    self.cells.remove(self.cursor_y);
                    self.wrapped.remove(self.cursor_y);
                    self.dirty_auto_rows.remove(self.cursor_y);
                    self.cells
                        .insert(self.scroll_bottom, vec![Cell::default(); self.cols]);
                    self.wrapped.insert(self.scroll_bottom, false);
                    self.dirty_auto_rows.insert(self.scroll_bottom, false);
                }
            }
            b'P' => {
                let n = bounded(0, 1, self.cols);
                let row = &mut self.cells[self.cursor_y];
                for _ in 0..n {
                    row.remove(self.cursor_x);
                    row.push(Cell::default());
                }
                self.mark_auto_row_dirty(self.cursor_y);
            }
            b'@' => {
                let n = bounded(0, 1, self.cols);
                let row = &mut self.cells[self.cursor_y];
                for _ in 0..n {
                    row.insert(self.cursor_x, Cell::default());
                    row.pop();
                }
                self.mark_auto_row_dirty(self.cursor_y);
            }
            b'S' => {
                let n = bounded(0, 1, self.rows);
                self.scroll_up(n);
            }
            b'T' => {
                let n = bounded(0, 1, self.rows);
                self.scroll_down(n);
            }
            b'X' => {
                let n = bounded(0, 1, self.cols);
                let end = self.cursor_x.saturating_add(n).min(self.cols);
                self.erase_cells_in_row(self.cursor_y, self.cursor_x, end, false);
            }
            b'd' => {
                self.pending_wrap = false;
                let row = bounded(0, 1, self.rows);
                self.set_cursor(row.saturating_sub(1), self.cursor_x);
            }
            b'b' => {
                // REP — repeat preceding graphic character.
                let n = bounded(0, 1, self.cols.saturating_mul(self.rows).max(1));
                self.repeat_last_printed(n);
            }
            b'g' => {
                // TBC
                let n = def(0, 0);
                match n {
                    0 => {
                        if self.cursor_x < self.tab_stops.len() {
                            self.tab_stops[self.cursor_x] = false;
                        }
                    }
                    3 => self.tab_stops.fill(false),
                    _ => {}
                }
            }
            b'I' => {
                // CHT — cursor forward tab stops.
                let n = bounded(0, 1, self.cols);
                for _ in 0..n {
                    self.advance_tabs();
                }
            }
            b'Z' => {
                // CBT — cursor backward tab stops.
                let n = bounded(0, 1, self.cols);
                self.pending_wrap = false;
                for _ in 0..n {
                    let mut x = self.cursor_x;
                    while x > 0 {
                        x -= 1;
                        if self.tab_stops.get(x).copied().unwrap_or(false) {
                            break;
                        }
                    }
                    self.cursor_x = x;
                }
            }
            b'm' => self.apply_sgr(params, subparams),
            b'n' => {
                let n = def(0, 0);
                match n {
                    5 => self.outgoing.push(TermEvent::Response(b"\x1b[0n".to_vec())),
                    6 => {
                        let resp = format!("\x1b[{};{}R", self.cursor_y + 1, self.cursor_x + 1);
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    _ => {}
                }
            }
            b'r' => {
                let top = bounded(0, 1, self.rows);
                let bot = bounded(1, self.rows as i64, self.rows);
                if top <= bot {
                    self.scroll_top = top.saturating_sub(1).min(self.rows.saturating_sub(1));
                    self.scroll_bottom = bot.saturating_sub(1).min(self.rows.saturating_sub(1));
                }
                self.cursor_x = 0;
                self.pending_wrap = false;
                self.cursor_y = self.scroll_top;
            }
            b'c' => {
                if def(0, 0) == 0 {
                    self.outgoing
                        .push(TermEvent::Response(b"\x1b[?62;22c".to_vec()));
                }
            }
            b's' => {
                if params.len() <= 1 {
                    self.save_cursor_state();
                }
            }
            b'u' => {
                self.restore_cursor_state();
            }
            b't' => {
                let ps = def(0, 0);
                match ps {
                    8 => {}
                    14 => {
                        let px_h = self
                            .rows
                            .saturating_mul(self.cell_pixel_height as usize)
                            .max(1);
                        let px_w = self
                            .cols
                            .saturating_mul(self.cell_pixel_width as usize)
                            .max(1);
                        let resp = format!("\x1b[4;{px_h};{px_w}t");
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    16 => {
                        let resp = format!(
                            "\x1b[6;{};{}t",
                            self.cell_pixel_height, self.cell_pixel_width
                        );
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    18 => {
                        let resp = format!("\x1b[8;{};{}t", self.rows, self.cols);
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    19 => {
                        let resp = format!("\x1b[9;{};{}t", self.rows, self.cols);
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    22 => {
                        if self.title_stack.len() < 16 {
                            self.title_stack
                                .push((self.title.clone(), self.icon_name.clone()));
                        }
                    }
                    23 => {
                        if let Some((title, icon)) = self.title_stack.pop() {
                            self.title = title;
                            self.icon_name = icon;
                        }
                    }
                    _ => {}
                }
            }
            _ => {}
        }
    }

    fn set_private_mode(&mut self, mode: i64, set: bool) {
        match (mode, set) {
            (1, s) => self.app_cursor_keys = s,
            (6, s) => self.origin_mode = s && !self.in_alternate_screen(),
            (7, s) => {
                self.auto_wrap = s;
                if !s {
                    self.pending_wrap = false;
                }
            }
            (12, _) => {}
            (25, s) => self.cursor_visible = s,
            (47, true) => self.enter_alternate_screen(false),
            (47, false) => self.leave_alternate_screen(false),
            (1047, true) => self.enter_alternate_screen(false),
            (1047, false) => self.leave_alternate_screen(false),
            (1048, true) => self.save_cursor_state(),
            (1048, false) => self.restore_cursor_state(),
            (1049, true) => self.enter_alternate_screen(true),
            (1049, false) => self.leave_alternate_screen(true),
            (1000, s) => self.mouse_report_clicks = s,
            (1002, s) => self.mouse_report_drag = s,
            (1003, s) => {
                self.mouse_report_motion = s;
                if s {
                    self.mouse_report_drag = true;
                    self.mouse_report_clicks = true;
                }
            }
            (1004, s) => self.focus_reporting = s,
            (1005, s) => {
                self.mouse_utf8_encoding = s;
                if s {
                    self.mouse_sgr_encoding = false;
                    self.mouse_urxvt_encoding = false;
                    self.mouse_sgr_pixel_encoding = false;
                }
            }
            (1006, s) => {
                self.mouse_sgr_encoding = s;
                if s {
                    self.mouse_utf8_encoding = false;
                    self.mouse_urxvt_encoding = false;
                    self.mouse_sgr_pixel_encoding = false;
                }
            }
            (1015, s) => {
                self.mouse_urxvt_encoding = s;
                if s {
                    self.mouse_utf8_encoding = false;
                    self.mouse_sgr_encoding = false;
                    self.mouse_sgr_pixel_encoding = false;
                }
            }
            (1016, s) => {
                self.mouse_sgr_pixel_encoding = s;
                if s {
                    self.mouse_utf8_encoding = false;
                    self.mouse_sgr_encoding = false;
                    self.mouse_urxvt_encoding = false;
                }
            }
            (2004, s) => self.bracketed_paste = s,
            _ => {}
        }
    }

    fn mode_status(&self, private: bool, mode: i64) -> u8 {
        let state = |value: bool| if value { 1 } else { 2 };
        if private {
            match mode {
                1 => state(self.app_cursor_keys),
                6 => state(self.origin_mode),
                7 => state(self.auto_wrap),
                25 => state(self.cursor_visible),
                47 | 1047 | 1049 => state(self.in_alternate_screen()),
                1000 => state(self.mouse_report_clicks),
                1002 => state(self.mouse_report_drag),
                1003 => state(self.mouse_report_motion),
                1004 => state(self.focus_reporting),
                1005 => state(self.mouse_utf8_encoding),
                1006 => state(self.mouse_sgr_encoding),
                1015 => state(self.mouse_urxvt_encoding),
                1016 => state(self.mouse_sgr_pixel_encoding),
                2004 => state(self.bracketed_paste),
                2026 => 2,
                _ => 0,
            }
        } else {
            match mode {
                4 => state(self.insert_mode),
                20 => state(self.linefeed_newline_mode),
                25 => state(self.cursor_visible),
                _ => 0,
            }
        }
    }

    fn decrqss_reply(&self, request: &str) -> String {
        match request {
            "m" => format!("\x1bP1$r{}m\x1b\\", self.sgr_report()),
            "r" => format!(
                "\x1bP1$r{};{}r\x1b\\",
                self.scroll_top + 1,
                self.scroll_bottom + 1
            ),
            "s" => "\x1bP1$r\x1b\\".to_string(),
            " q" | "\"q" => format!("\x1bP1$r{} q\x1b\\", self.cursor_style),
            "\"p" => "\x1bP1$r61;1\"p\x1b\\".to_string(),
            _ => "\x1bP0$r\x1b\\".to_string(),
        }
    }

    fn sgr_report(&self) -> String {
        let attrs = self.current_attrs;
        let mut parts: Vec<String> = vec!["0".to_string()];
        if attrs.bold() {
            parts.push("1".into());
        }
        if attrs.dim() {
            parts.push("2".into());
        }
        if attrs.italic() {
            parts.push("3".into());
        }
        if attrs.underline() {
            let style = attrs.underline_style();
            if style == 0 {
                parts.push("4".into());
            } else {
                parts.push(format!("4:{}", style + 1));
            }
        }
        if attrs.blink() {
            parts.push("5".into());
        }
        if attrs.reverse() {
            parts.push("7".into());
        }
        if attrs.conceal() {
            parts.push("8".into());
        }
        if attrs.strikethrough() {
            parts.push("9".into());
        }
        if attrs.overline() {
            parts.push("53".into());
        }
        let push_color = |parts: &mut Vec<String>, base: u8, color: Color| match color {
            Color::Default => {}
            Color::Indexed(i) if i < 8 => parts.push((base + i).to_string()),
            Color::Indexed(i) if i < 16 => parts.push((base + 52 + i - 8).to_string()),
            Color::Indexed(i) => parts.push(format!("{base};5;{i}")),
            Color::Rgb(r, g, b) => parts.push(format!("{base};2;{r};{g};{b}")),
        };
        push_color(&mut parts, 30, attrs.fg);
        push_color(&mut parts, 40, attrs.bg);
        if attrs.underline_color != Color::Default {
            push_color(&mut parts, 58, attrs.underline_color);
        }
        parts.join(";")
    }

    fn apply_sgr(&mut self, params: &[i64], subparams: &[Vec<i64>]) {
        if params.is_empty() {
            self.current_attrs = self.default_attrs;
            self.postdisplay_leading_space = false;
            return;
        }
        let mut i = 0usize;
        while i < params.len() {
            let p = params[i];
            let subs: &[i64] = subparams.get(i).map(Vec::as_slice).unwrap_or(&[]);
            match p {
                0 => {
                    self.current_attrs = self.default_attrs;
                    self.postdisplay_leading_space = false;
                }
                1 => self.current_attrs.set_bold(true),
                2 => {
                    self.current_attrs.set_dim(true);
                    self.mark_postdisplay_suggest_attrs();
                }
                3 => self.current_attrs.set_italic(true),
                4 => {
                    if subs.len() > 1 {
                        let style = subs[1].clamp(0, 5) as u8;
                        if style == 0 {
                            self.current_attrs.set_underline(false);
                        } else {
                            self.current_attrs.set_underline(true);
                            self.current_attrs.set_underline_style(style - 1);
                        }
                    } else {
                        self.current_attrs.set_underline(true);
                        self.current_attrs.set_underline_style(0);
                    }
                }
                5 | 6 => self.current_attrs.set_blink(true),
                7 => self.current_attrs.set_reverse(true),
                8 => self.current_attrs.set_conceal(true),
                9 => self.current_attrs.set_strikethrough(true),
                21 => {
                    self.current_attrs.set_underline(true);
                    self.current_attrs.set_underline_style(1);
                }
                22 => {
                    self.current_attrs.set_bold(false);
                    self.current_attrs.set_dim(false);
                }
                23 => self.current_attrs.set_italic(false),
                24 => self.current_attrs.set_underline(false),
                25 => self.current_attrs.set_blink(false),
                27 => self.current_attrs.set_reverse(false),
                28 => self.current_attrs.set_conceal(false),
                29 => self.current_attrs.set_strikethrough(false),
                30..=37 => {
                    self.current_attrs.fg = Color::Indexed((p - 30) as u8);
                }
                38 | 48 | 58 => {
                    if let Some(color) = parse_sgr_extended_color(params, subparams, &mut i) {
                        match p {
                            38 => {
                                self.current_attrs.fg = color;
                                self.mark_postdisplay_suggest_attrs();
                            }
                            48 => self.current_attrs.bg = color,
                            _ => self.current_attrs.underline_color = color,
                        }
                    }
                }
                39 => {
                    self.current_attrs.fg = Color::Default;
                    self.postdisplay_leading_space = false;
                }
                40..=47 => {
                    self.current_attrs.bg = Color::Indexed((p - 40) as u8);
                }
                49 => self.current_attrs.bg = Color::Default,
                53 => self.current_attrs.set_overline(true),
                55 => self.current_attrs.set_overline(false),
                59 => self.current_attrs.underline_color = Color::Default,
                90..=97 => {
                    self.current_attrs.fg = Color::Indexed((p - 90 + 8) as u8);
                }
                100..=107 => {
                    self.current_attrs.bg = Color::Indexed((p - 100 + 8) as u8);
                }
                _ => {}
            }
            i += 1;
        }
    }
}

fn parse_sgr_extended_color(
    params: &[i64],
    subparams: &[Vec<i64>],
    i: &mut usize,
) -> Option<Color> {
    let index = *i;
    let subs = subparams.get(index).map(Vec::as_slice).unwrap_or(&[]);
    if subs.len() >= 2 {
        let mode = subs[1];
        if mode == 5 {
            return subs.get(2).map(|&n| Color::Indexed(n.clamp(0, 255) as u8));
        }
        if mode == 2 {
            let (r, g, b) = if subs.len() >= 6 {
                (subs[3], subs[4], subs[5])
            } else if subs.len() >= 5 {
                (subs[2], subs[3], subs[4])
            } else {
                return None;
            };
            return Some(Color::Rgb(
                r.clamp(0, 255) as u8,
                g.clamp(0, 255) as u8,
                b.clamp(0, 255) as u8,
            ));
        }
        return None;
    }
    // Semicolon form: 38;5;n / 38;2;r;g;b
    let mode = params.get(index + 1).copied()?;
    if mode == 5 {
        let n = params.get(index + 2).copied()?;
        *i += 2;
        Some(Color::Indexed(n.clamp(0, 255) as u8))
    } else if mode == 2 {
        let r = params.get(index + 2).copied()?;
        let g = params.get(index + 3).copied()?;
        let b = params.get(index + 4).copied()?;
        *i += 4;
        Some(Color::Rgb(
            r.clamp(0, 255) as u8,
            g.clamp(0, 255) as u8,
            b.clamp(0, 255) as u8,
        ))
    } else {
        None
    }
}

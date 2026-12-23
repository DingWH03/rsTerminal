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
                // BEL: increment a monotonic counter; the UI decides whether
                // to flash / beep according to the terminal profile.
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
                self.newline_from_lf(preceded_by_cr, double_cr);
            }
            0x0D => {
                self.pending_wrap = false;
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
        self.flush_pending_cr(false); // SS3 (ESC O x): same cursor motion as CSI ESC [ x
        if intermediates == *b"O" {
            match final_byte {
                b'A' | b'B' | b'C' | b'D' => {
                    self.csi_dispatch(&[1], &[], final_byte);
                    return;
                }
                _ => {}
            }
        }
        // SCS designations arrive as ESC ( <final> / ESC ) <final>; the
        // parenthesis is an intermediate, not the final byte.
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

        match final_byte {
            b'D' => {
                // IND - index
                self.maybe_newline();
            }
            b'E' => {
                // NEL - next line
                self.cursor_x = 0;
                self.maybe_newline();
            }
            b'H' => {
                // HTS - horizontal tab set
                if self.cursor_x < self.cols {
                    self.tab_stops[self.cursor_x] = true;
                }
            }
            b'M' => {
                // RI - reverse index
                if self.cursor_y == self.scroll_top {
                    self.scroll_down(1);
                } else {
                    self.cursor_y = self.cursor_y.saturating_sub(1);
                }
            }
            b'7' => {
                // DECSC - save cursor
                self.saved_cursor_x = self.cursor_x;
                self.saved_cursor_y = self.cursor_y;
            }
            b'8' => {
                // DECRC - restore cursor
                self.cursor_x = self.saved_cursor_x.min(self.cols.saturating_sub(1));
                self.cursor_y = self.saved_cursor_y.min(self.rows.saturating_sub(1));
                self.pending_wrap = false;
            }
            b'=' => {
                // DECKPAM - application keypad
                self.app_keypad = true;
            }
            b'>' => {
                // DECKPNM - normal keypad
                self.app_keypad = false;
            }
            b'c' => {
                // RIS - reset to initial state (drop alternate buffer snapshot)
                *self = Self::new(self.rows, self.cols);
            }
            _ => {}
        }
    }

    fn csi_dispatch(&mut self, params: &[i64], intermediates: &[u8], final_byte: u8) {
        self.flush_pending_cr(false);
        let def = |i: usize, d: i64| -> i64 {
            params
                .get(i)
                .map(|&v| if v == 0 { d } else { v })
                .unwrap_or(d)
        };

        match final_byte {
            b'A' => {
                // CUU - cursor up
                self.pending_wrap = false;
                let n = def(0, 1) as usize;
                self.cursor_y = self.cursor_y.saturating_sub(n);
            }
            b'B' => {
                // CUD - cursor down
                self.pending_wrap = false;
                let n = def(0, 1) as usize;
                let limit = self.rows.saturating_sub(1);
                self.cursor_y = (self.cursor_y + n).min(limit);
            }
            b'C' => {
                // CUF - cursor forward (buffer columns in TUIs; display columns for zsh on main)
                self.pending_wrap = false;
                let n = def(0, 1) as usize;
                if self.in_alternate_screen() {
                    self.cursor_x = (self.cursor_x + n).min(self.cols.saturating_sub(1));
                    self.normalize_cursor_x();
                } else {
                    self.cursor_step_right(n);
                    self.normalize_cursor_x();
                }
            }
            b'D' => {
                // CUB - cursor back
                self.pending_wrap = false;
                let n = def(0, 1) as usize;
                if self.in_alternate_screen() {
                    self.cursor_x = self.cursor_x.saturating_sub(n);
                    self.normalize_cursor_x();
                } else {
                    // On main screen, support reverse-wrap: when cursor is at
                    // col 0 on a soft-wrapped line, CUB moves to the previous line.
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
                // CNL - cursor next line
                self.pending_wrap = false;
                let n = def(0, 1) as usize;
                self.cursor_x = 0;
                let limit = self.rows.saturating_sub(1);
                self.cursor_y = (self.cursor_y + n).min(limit);
            }
            b'F' => {
                // CPL - cursor previous line
                self.pending_wrap = false;
                let n = def(0, 1) as usize;
                self.cursor_x = 0;
                self.cursor_y = self.cursor_y.saturating_sub(n);
            }
            b'G' => {
                // CHA - cursor horizontal absolute
                self.pending_wrap = false;
                let n = def(0, 1) as usize;
                self.cursor_x = (n.saturating_sub(1)).min(self.cols.saturating_sub(1));
            }
            b'H' | b'f' => {
                // CUP / HVP - cursor position
                let row = def(0, 1) as usize;
                let col = def(1, 1) as usize;
                self.set_cursor(row.saturating_sub(1), col.saturating_sub(1));
            }
            b'J' => {
                // ED - erase in display
                let n = def(0, 0);
                match n {
                    0 => {
                        // Erase below (keep current SGR on erased cells)
                        self.erase_cells_in_row(self.cursor_y, self.cursor_x, self.cols, false);
                        for y in (self.cursor_y + 1)..self.rows {
                            self.erase_cells_in_row(y, 0, self.cols, false);
                        }
                    }
                    1 => {
                        // Erase above
                        for y in 0..self.cursor_y {
                            self.erase_cells_in_row(y, 0, self.cols, false);
                        }
                        self.erase_cells_in_row(
                            self.cursor_y,
                            0,
                            self.cursor_x.saturating_add(1),
                            false,
                        );
                    }
                    2 => {
                        // Erase the visible display — reset to default rendition.
                        // Scrollback is intentionally preserved; `CSI 3 J` below
                        // is the xterm extension used by `clear`/E3 to erase it.
                        for y in 0..self.rows {
                            self.erase_cells_in_row(y, 0, self.cols, true);
                        }
                    }
                    3 => {
                        // xterm extension: erase saved lines / scrollback.
                        // This is what removes rows that were pushed above the
                        // viewport by a width-shrink reflow.
                        self.clear_scrollback();
                    }
                    _ => {}
                }
            }
            b'K' => {
                // EL - erase in line
                let n = def(0, 0);
                let y = self.cursor_y;
                match n {
                    0 => self.erase_cells_in_row(y, self.cursor_x, self.cols, false),
                    1 => self.erase_cells_in_row(y, 0, self.cursor_x.saturating_add(1), false),
                    2 => self.erase_cells_in_row(y, 0, self.cols, false),
                    _ => {}
                }
            }
            b'L' => {
                // IL - insert lines
                let n = (def(0, 1) as usize).max(1);
                for _ in 0..n {
                    self.cells.remove(self.scroll_bottom);
                    self.wrapped.remove(self.scroll_bottom);
                    let blank = self.blank_scroll_row();
                    self.cells.insert(self.cursor_y, blank);
                    self.wrapped.insert(self.cursor_y, false);
                }
            }
            b'M' => {
                // DL - delete lines
                let n = (def(0, 1) as usize).max(1);
                for _ in 0..n {
                    self.cells.remove(self.cursor_y);
                    self.wrapped.remove(self.cursor_y);
                    self.cells
                        .insert(self.scroll_bottom, vec![Cell::default(); self.cols]);
                    self.wrapped.insert(self.scroll_bottom, false);
                }
            }
            b'P' => {
                // DCH - delete characters
                let n = (def(0, 1) as usize).max(1);
                let row = &mut self.cells[self.cursor_y];
                for _ in 0..n {
                    row.remove(self.cursor_x);
                    row.push(Cell::default());
                }
            }
            b'@' => {
                // ICH - insert characters
                let n = (def(0, 1) as usize).max(1);
                let row = &mut self.cells[self.cursor_y];
                for _ in 0..n {
                    row.insert(self.cursor_x, Cell::default());
                    row.pop();
                }
            }
            b'S' => {
                // SU - scroll up
                let n = (def(0, 1) as usize).max(1);
                self.scroll_up(n);
            }
            b'T' => {
                // SD - scroll down
                let n = (def(0, 1) as usize).max(1);
                self.scroll_down(n);
            }
            b'X' => {
                // ECH - erase characters
                let n = (def(0, 1) as usize).max(1);
                let end = (self.cursor_x + n).min(self.cols);
                self.erase_cells_in_row(self.cursor_y, self.cursor_x, end, false);
            }
            b'd' => {
                // VPA - vertical position absolute
                self.pending_wrap = false;
                let row = def(0, 1) as usize;
                self.set_cursor(row.saturating_sub(1), self.cursor_x);
            }
            b'm' => {
                // SGR - select graphic rendition
                if params.is_empty() {
                    self.current_attrs = self.default_attrs;
                    self.postdisplay_leading_space = false;
                    return;
                }
                let mut i: usize = 0;
                while i < params.len() {
                    let p = params[i];
                    match p {
                        0 => {
                            self.current_attrs = self.default_attrs;
                            self.postdisplay_leading_space = false;
                        }
                        1 => self.current_attrs.bold = true,
                        2 => {
                            self.current_attrs.dim = true;
                            self.mark_postdisplay_suggest_attrs();
                        }
                        3 => self.current_attrs.italic = true,
                        4 => self.current_attrs.underline = true,
                        5 | 6 => self.current_attrs.blink = true,
                        7 => self.current_attrs.reverse = true,
                        9 => self.current_attrs.strikethrough = true,
                        22 => {
                            self.current_attrs.bold = false;
                            self.current_attrs.dim = false;
                        }
                        23 => self.current_attrs.italic = false,
                        24 => self.current_attrs.underline = false,
                        25 => self.current_attrs.blink = false,
                        27 => self.current_attrs.reverse = false,
                        29 => self.current_attrs.strikethrough = false,
                        30..=37 => {
                            self.current_attrs.fg = Color::Indexed((p - 30) as u8);
                        }
                        38 => {
                            if i + 2 < params.len() && params[i + 1] == 5 {
                                self.current_attrs.fg = Color::Indexed(params[i + 2] as u8);
                                self.mark_postdisplay_suggest_attrs();
                                i += 2;
                            } else if i + 4 < params.len() && params[i + 1] == 2 {
                                self.current_attrs.fg = Color::Rgb(
                                    params[i + 2] as u8,
                                    params[i + 3] as u8,
                                    params[i + 4] as u8,
                                );
                                i += 4;
                            }
                        }
                        39 => {
                            self.current_attrs.fg = Color::Default;
                            self.postdisplay_leading_space = false;
                        }
                        40..=47 => {
                            self.current_attrs.bg = Color::Indexed((p - 40) as u8);
                        }
                        48 => {
                            if i + 2 < params.len() && params[i + 1] == 5 {
                                self.current_attrs.bg = Color::Indexed(params[i + 2] as u8);
                                i += 2;
                            } else if i + 4 < params.len() && params[i + 1] == 2 {
                                self.current_attrs.bg = Color::Rgb(
                                    params[i + 2] as u8,
                                    params[i + 3] as u8,
                                    params[i + 4] as u8,
                                );
                                i += 4;
                            }
                        }
                        49 => self.current_attrs.bg = Color::Default,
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
            b'n' => {
                // DSR - device status report
                let n = def(0, 0);
                match n {
                    5 => {
                        // Operating status - report OK
                        self.outgoing.push(TermEvent::Response(b"\x1b[0n".to_vec()));
                    }
                    6 => {
                        // Cursor position report
                        let resp = format!("\x1b[{};{}R", self.cursor_y + 1, self.cursor_x + 1);
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    _ => {}
                }
            }
            b'r' => {
                // DECSTBM - set scroll region
                let top = def(0, 1) as usize;
                let bot = def(1, self.rows as i64) as usize;
                self.scroll_top = (top.saturating_sub(1)).min(self.rows.saturating_sub(1));
                self.scroll_bottom = (bot.saturating_sub(1)).min(self.rows.saturating_sub(1));
                self.cursor_x = 0;
                self.pending_wrap = false;
                // Home position is the top margin line (xterm DECSTBM), not always screen row 0.
                self.cursor_y = self.scroll_top;
            }
            b'h' | b'l' => {
                let set = final_byte == b'h';
                let private = intermediates.contains(&b'?');
                for &p in params {
                    match (p, set) {
                        (47 | 1047, true) => self.enter_alternate_screen(false),
                        (47 | 1047, false) => self.leave_alternate_screen(false),
                        (1049, true) => self.enter_alternate_screen(true),
                        (1049, false) => self.leave_alternate_screen(true),
                        _ if private => match (p, set) {
                            (1, s) => self.app_cursor_keys = s,
                            // DECOM in the alternate buffer breaks full-screen TUIs (btop/htop):
                            // CUP 1;1 must target screen row 0, not scroll_top + 0.
                            (6, s) => {
                                self.origin_mode = s && !self.in_alternate_screen();
                            }
                            (7, s) => {
                                self.auto_wrap = s;
                                if !s {
                                    self.pending_wrap = false;
                                }
                            }
                            (12, _) => {}
                            (25, s) => self.cursor_visible = s,
                            (2004, s) => self.bracketed_paste = s,
                            (1000, s) => self.mouse_report_clicks = s,
                            (1002, s) => self.mouse_report_drag = s,
                            (1003, s) => {
                                self.mouse_report_motion = s;
                                if s {
                                    self.mouse_report_drag = true;
                                    self.mouse_report_clicks = true;
                                }
                            }
                            (1006, s) => self.mouse_sgr_encoding = s,
                            (2026, _) => {
                                // Synchronized updates: ignore; always paint the live buffer (vim/btop).
                            }
                            _ => {}
                        },
                        (25, _) if !private => self.cursor_visible = set,
                        _ => {}
                    }
                }
            }
            b'c' => {
                // DA - device attributes
                if def(0, 0) == 0 {
                    self.outgoing
                        .push(TermEvent::Response(b"\x1b[?1;2c".to_vec()));
                }
            }
            b's' => {
                // SCOSC - save cursor position (zsh autosuggest / completion)
                self.saved_cursor_x = self.cursor_x;
                self.saved_cursor_y = self.cursor_y;
            }
            b'u' => {
                // SCORC - restore cursor position
                self.cursor_x = self.saved_cursor_x.min(self.cols.saturating_sub(1));
                self.cursor_y = self.saved_cursor_y.min(self.rows.saturating_sub(1));
                self.pending_wrap = false;
            }
            b't' => {
                // Window manipulation (xterm)
                let ps = def(0, 0);
                match ps {
                    8 => {
                        // xterm: application asks the *terminal emulator* to resize its window.
                        // rsTerminal owns window geometry from the egui layout; honoring CSI 8 here would
                        // let stale ncurses LINES/COLS snap the PTY back after a UI resize (htop 3.x).
                        // Size changes are delivered via kernel winsize + SIGWINCH instead (like Konsole).
                    }
                    14 => {
                        let px_h = (self.rows * 16).max(1);
                        let px_w = (self.cols * 8).max(1);
                        let resp = format!("\x1b[4;{px_h};{px_w}t");
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    18 => {
                        let resp = format!("\x1b[8;{};{}t", self.rows, self.cols);
                        self.outgoing.push(TermEvent::Response(resp.into_bytes()));
                    }
                    22 | 23 => {} // save/restore window title on stack (smcup/rmcup)
                    _ => {}
                }
            }
            _ => {}
        }
    }

    fn dcs_dispatch(&mut self, data: &str) {
        self.flush_pending_cr(false);
        self.handle_xtgettcap(data);
    }

    fn osc_dispatch(&mut self, data: &str) {
        self.flush_pending_cr(false);
        if let Some(rest) = data.strip_prefix("0;") {
            self.title = rest.to_string();
        } else if let Some(rest) = data.strip_prefix("2;") {
            self.title = rest.to_string();
        } else if let Some(rest) = data.strip_prefix("7;") {
            if let Some(path) = parse_osc7_cwd(rest) {
                self.cwd = Some(path);
            }
        } else if let Some(rest) = data.strip_prefix("133;") {
            self.handle_osc133(rest);
        } else if let Some(rest) = data.strip_prefix("52;") {
            self.handle_osc52(rest);
        } else if data == "0"
            && let Some(rest) = data.get(1..)
        {
            self.title = rest.to_string();
        }
    }
}

impl Screen {
    /// OSC 52: `52;<selection>;<base64>`. TUI apps (OpenCode, tmux, Neovim,
    /// etc.) use this to place text on the system clipboard through the
    /// terminal emulator.
    fn handle_osc52(&mut self, payload: &str) {
        let Some((selection, encoded)) = payload.split_once(';') else {
            return;
        };
        // Only the clipboard selection affects the system clipboard.
        let targets_clipboard = selection.is_empty() || selection.contains('c');
        if !targets_clipboard {
            return;
        }
        let encoded = encoded.trim();
        if encoded == "?" || encoded.is_empty() {
            return;
        }
        let Some(bytes) = decode_base64(encoded) else {
            return;
        };
        let text = String::from_utf8_lossy(&bytes).into_owned();
        if text.is_empty() {
            return;
        }
        self.clipboard_text = text;
        self.clipboard_seq = self.clipboard_seq.wrapping_add(1);
    }
}

fn decode_base64(input: &str) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(input.len() * 3 / 4);
    let mut buffer = 0u32;
    let mut bits = 0u32;
    for byte in input.bytes() {
        let value = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' | b'-' => 62,
            b'/' | b'_' => 63,
            b'=' => break,
            b'\r' | b'\n' | b' ' | b'\t' => continue,
            _ => return None,
        };
        buffer = (buffer << 6) | u32::from(value);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push(((buffer >> bits) & 0xFF) as u8);
            buffer &= (1u32 << bits) - 1;
        }
    }
    Some(out)
}

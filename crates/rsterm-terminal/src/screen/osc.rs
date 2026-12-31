//! Unified OSC dispatcher and helpers (titles, colors, cwd, clipboard, shell
//! integration and related common xterm/iTerm2 conventions).

use super::*;
use crate::parser::TermEvent;

impl Screen {
    /// Dispatch one complete OSC payload (`code;params...`).
    pub(super) fn handle_osc(&mut self, data: &str) {
        let (code, rest) = match data.split_once(';') {
            Some((code, rest)) => (code, rest),
            None => (data, ""),
        };
        match code {
            "0" => {
                self.icon_name = rest.to_string();
                self.title = rest.to_string();
            }
            "1" => {
                self.icon_name = rest.to_string();
            }
            "2" => {
                self.title = rest.to_string();
            }
            "4" => self.handle_osc4(rest),
            "7" => {
                if let Some(path) = parse_osc7_cwd(rest) {
                    self.cwd = Some(path);
                }
            }
            "8" => {
                let uri = rest.split_once(';').map(|(_, uri)| uri);
                self.set_active_hyperlink(uri);
            }
            "9" => {
                // xterm-style notification; OSC 9;4 is progress and ignored.
                let text = rest.trim();
                if !text.is_empty() && !text.starts_with("4;") {
                    self.push_notification("", text);
                }
            }
            "22" => {
                let shape = rest.trim();
                if shape.is_empty() {
                    self.pointer_shape.clear();
                } else if shape.len() <= 32 && !shape.chars().any(char::is_control) {
                    self.pointer_shape = shape.to_ascii_lowercase();
                }
            }
            "99" => {
                // Kitty notification: metadata ; title ; body (title/body optional).
                let mut parts = rest.splitn(3, ';');
                let _meta = parts.next().unwrap_or("");
                let second = parts.next();
                let third = parts.next();
                let (title, body) = match (second, third) {
                    (Some(t), Some(b)) => (t.trim(), b.trim()),
                    (Some(b), None) => ("", b.trim()),
                    _ => ("", ""),
                };
                if !body.is_empty() || !title.is_empty() {
                    self.push_notification(title, body);
                }
            }
            "777" => {
                // urxvt/growl notification: notify ; title ; body
                let mut parts = rest.splitn(3, ';');
                if parts.next() == Some("notify") {
                    let title = parts.next().unwrap_or("").trim();
                    let body = parts.next().unwrap_or("").trim();
                    self.push_notification(title, body);
                }
            }
            "10" => self.handle_osc_color(10, rest),
            "11" => self.handle_osc_color(11, rest),
            "12" => self.handle_osc_color(12, rest),
            "52" => {
                // OSC 52 clipboard selection; see handle_osc52.
                self.handle_osc52(rest);
            }
            "104" => self.handle_osc104(rest),
            "110" => self.fg_override = None,
            "111" => self.bg_override = None,
            "112" => self.cursor_override = None,
            "133" => self.handle_osc133(rest),
            "633" => self.handle_osc633(rest),
            "1337" => self.handle_osc1337(rest),
            _ => {
                // Other OSC families (fonts 50, pointer/other extensions) are ignored.
            }
        }
    }

    fn push_notification(&mut self, title: &str, body: &str) {
        let body: String = body.chars().take(1024).collect();
        let title: String = title.chars().take(256).collect();
        if body.is_empty() && title.is_empty() {
            return;
        }
        self.notification_title = title;
        self.notification_body = body;
        self.notification_seq = self.notification_seq.wrapping_add(1);
    }

    fn handle_osc4(&mut self, rest: &str) {
        let tokens: Vec<&str> = rest.split(';').collect();
        let mut queries: Vec<(u8, (u8, u8, u8))> = Vec::new();
        let mut i = 0;
        while i + 1 < tokens.len() {
            let index_token = tokens[i].trim();
            let spec = tokens[i + 1].trim();
            i += 2;
            let Ok(index) = index_token.parse::<u16>() else {
                continue;
            };
            if index > 255 {
                continue;
            }
            let index = index as u8;
            if spec == "?" {
                queries.push((index, self.indexed_rgb(index)));
            } else if let Some(rgb) = parse_color_spec(spec) {
                self.palette_overrides[index as usize] = Some(rgb);
                self.palette_override_epoch = self.palette_override_epoch.wrapping_add(1);
            }
        }
        if !queries.is_empty() {
            let mut response = String::from("\x1b]4");
            for (index, rgb) in queries {
                response.push(';');
                response.push_str(&index.to_string());
                response.push(';');
                response.push_str(&format_xterm_rgb(rgb));
            }
            response.push_str("\x1b\\");
            self.outgoing
                .push(TermEvent::Response(response.into_bytes()));
        }
    }

    fn handle_osc_color(&mut self, code: u8, rest: &str) {
        let spec = rest.split(';').next().unwrap_or("").trim();
        if spec == "?" {
            let rgb = match code {
                10 => self.effective_fg_rgb(),
                11 => self.effective_bg_rgb(),
                12 => self.effective_cursor_rgb(),
                _ => return,
            };
            let response = format!("\x1b]{code};{}\x1b\\", format_xterm_rgb(rgb));
            self.outgoing
                .push(TermEvent::Response(response.into_bytes()));
            return;
        }
        let Some(rgb) = parse_color_spec(spec) else {
            return;
        };
        match code {
            10 => self.fg_override = Some(rgb),
            11 => self.bg_override = Some(rgb),
            12 => self.cursor_override = Some(rgb),
            _ => {}
        }
    }

    fn handle_osc104(&mut self, rest: &str) {
        if rest.trim().is_empty() {
            self.palette_overrides = [None; 256];
            self.palette_override_epoch = self.palette_override_epoch.wrapping_add(1);
            return;
        }
        for token in rest.split(';') {
            if let Ok(index) = token.trim().parse::<u16>()
                && index < 256
            {
                self.palette_overrides[index as usize] = None;
                self.palette_override_epoch = self.palette_override_epoch.wrapping_add(1);
            }
        }
    }

    /// OSC 52: `52;<selection>;<base64>`. TUI apps (OpenCode, tmux, Neovim,
    /// etc.) use this to place text on the system clipboard through the
    /// terminal emulator.
    fn handle_osc52(&mut self, payload: &str) {
        let Some((selection, encoded)) = payload.split_once(';') else {
            return;
        };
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

fn parse_color_spec(spec: &str) -> Option<(u8, u8, u8)> {
    let spec = spec.trim();
    if let Some(rest) = spec.strip_prefix("rgb:") {
        let mut parts = rest.split('/');
        let r = parse_hex_component(parts.next()?)?;
        let g = parse_hex_component(parts.next()?)?;
        let b = parse_hex_component(parts.next()?)?;
        if parts.next().is_some() {
            return None;
        }
        return Some((r, g, b));
    }
    let hex = spec.strip_prefix('#')?;
    let len = hex.len();
    if len == 0 || len % 3 != 0 || len / 3 > 4 {
        return None;
    }
    let width = len / 3;
    let r = parse_hex_component(&hex[..width])?;
    let g = parse_hex_component(&hex[width..width * 2])?;
    let b = parse_hex_component(&hex[width * 2..])?;
    Some((r, g, b))
}

fn parse_hex_component(value: &str) -> Option<u8> {
    if value.is_empty() || value.len() > 4 || !value.is_ascii() {
        return None;
    }
    let raw = u32::from_str_radix(value, 16).ok()?;
    let max = (1u32 << (4 * value.len())) - 1;
    Some(((raw * 255 + max / 2) / max) as u8)
}

fn format_xterm_rgb((r, g, b): (u8, u8, u8)) -> String {
    let r = u16::from(r) * 257;
    let g = u16::from(g) * 257;
    let b = u16::from(b) * 257;
    format!("rgb:{r:04x}/{g:04x}/{b:04x}")
}

pub(super) fn decode_base64(input: &str) -> Option<Vec<u8>> {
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

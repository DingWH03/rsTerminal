//! Terminal capability queries (XTGETTCAP) and DEC special graphics mapping.

use super::*;

impl Screen {
    /// XTGETTCAP — ncurses/vim query termcap/terminfo via DCS.
    ///
    /// Only xterm's `DCS + q ... ST` form is a capability query. Other DCS
    /// payloads (for example vim 8.2's `DCS zz ST` probe) must be ignored
    /// instead of receiving a bogus XTGETTCAP response that leaks into input.
    pub(super) fn handle_xtgettcap(&mut self, data: &str) {
        let Some(query) = data.strip_prefix('+') else {
            return;
        };
        let query = query.strip_prefix('q').unwrap_or(query);
        if query.is_empty() {
            self.outgoing
                .push(TermEvent::Response(b"\x1bP0+r0\x1b\\".to_vec()));
            return;
        }

        // xterm XTGETTCAP: ESC P 1 + r {hex-name} = {hex-value} ESC \
        let mut reply = String::from("\x1bP");
        let mut replied = false;
        for cap_token in query.split(';').filter(|s| !s.is_empty()) {
            let cap = xt_hex_decode(cap_token).unwrap_or_else(|| cap_token.to_string());
            if let Some(value) = self.xt_cap_value(&cap) {
                reply.push_str("1+r");
                reply.push_str(&xt_hex_encode(&cap));
                reply.push('=');
                reply.push_str(&xt_hex_encode(&value));
            } else {
                reply.push_str("0+r");
                reply.push_str(&xt_hex_encode(&cap));
            }
            replied = true;
        }
        if !replied {
            reply.push_str("0+r0");
        }
        reply.push_str("\x1b\\");
        self.outgoing.push(TermEvent::Response(reply.into_bytes()));
    }
}

fn xt_hex_encode(s: &str) -> String {
    s.bytes().map(|b| format!("{b:02x}")).collect()
}

fn xt_hex_decode(s: &str) -> Option<String> {
    if !s.len().is_multiple_of(2) {
        return None;
    }
    let mut out = String::new();
    for i in (0..s.len()).step_by(2) {
        let byte = u8::from_str_radix(&s[i..i + 2], 16).ok()?;
        out.push(byte as char);
    }
    Some(out)
}

impl Screen {
    fn xt_cap_value(&self, cap: &str) -> Option<String> {
        match cap {
            "Co" | "colors" => Some("256".to_string()),
            "RGB" | "Tc" => Some("1".to_string()),
            "TN" | "name" => Some("xterm-256color".to_string()),
            "am" | "xn" | "km" | "cc" | "mi" | "da" | "hs" => Some("1".to_string()),
            "cols" => Some(self.cols.to_string()),
            "lines" => Some(self.rows.to_string()),
            _ => None,
        }
    }
}

pub(super) fn dec_graphics(c: char) -> char {
    match c as u8 {
        b'+' => '\u{2192}',
        b',' => '\u{2190}',
        b'-' => '\u{2191}',
        b'.' => '\u{2193}',
        b'0' => '\u{2588}',
        b'`' => '\u{25C6}',
        b'a' => '\u{2592}',
        b'f' => '\u{00B0}',
        b'g' => '\u{00B1}',
        b'h' => '\u{2424}',
        b'j' => '\u{2518}',
        b'k' => '\u{2510}',
        b'l' => '\u{250C}',
        b'm' => '\u{2514}',
        b'n' => '\u{253C}',
        b'o' => '\u{23BA}',
        b'p' => '\u{23BB}',
        b'q' => '\u{2500}',
        b'r' => '\u{23BC}',
        b's' => '\u{23BD}',
        b't' => '\u{251C}',
        b'u' => '\u{2524}',
        b'v' => '\u{2534}',
        b'w' => '\u{252C}',
        b'x' => '\u{2502}',
        b'y' => '\u{2264}',
        b'z' => '\u{2265}',
        b'~' => '\u{00B7}',
        _ => c,
    }
}

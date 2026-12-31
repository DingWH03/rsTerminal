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
        let static_value = match cap {
            "Co" | "colors" => Some("256"),
            "RGB" | "Tc" => Some("1"),
            "TN" | "Tn" | "name" => Some("xterm-256color"),
            "am" | "xn" | "km" | "cc" | "mi" | "da" | "hs" | "ms" | "ut" | "AX" | "XT" | "xen" => {
                Some("1")
            }
            "bel" | "bl" => Some("\x07"),
            "cr" => Some("\r"),
            "lf" | "ind" => Some("\n"),
            "tab" | "ht" => Some("\t"),
            "bs" | "cub1" => Some("\x08"),
            "home" => Some("\x1b[H"),
            "cup" => Some("\x1b[%i%p1%d;%p2%dH"),
            "hpa" => Some("\x1b[%i%p1%dG"),
            "vpa" => Some("\x1b[%i%p1%dd"),
            "sgr0" => Some("\x1b(B\x1b[m"),
            "sgr" => Some(
                "\x1b[0%?%p1%t;1%;%?%p2%t;4%;%?%p3%t;7%;%?%p4%t;5%;%?%p5%t;2%;%?%p6%t;1%;%?%p7%t;8%;%?%p9%t;11%;m",
            ),
            "bold" => Some("\x1b[1m"),
            "dim" => Some("\x1b[2m"),
            "smul" => Some("\x1b[4m"),
            "rmul" => Some("\x1b[24m"),
            "rev" => Some("\x1b[7m"),
            "blink" => Some("\x1b[5m"),
            "op" => Some("\x1b[39;49m"),
            "setaf" => Some("\x1b[38;5;%p1%dm"),
            "setab" => Some("\x1b[48;5;%p1%dm"),
            "setrgbf" => Some("\x1b[38;2;%p1%d;%p2%d;%p3%dm"),
            "setrgbb" => Some("\x1b[48;2;%p1%d;%p2%d;%p3%dm"),
            "smcup" => Some("\x1b[?1049h\x1b[22;0;0t"),
            "rmcup" => Some("\x1b[?1049l\x1b[23;0;0t"),
            "smkx" => Some("\x1b[?1h\x1b="),
            "rmkx" => Some("\x1b[?1l\x1b>"),
            "civis" => Some("\x1b[?25l"),
            "cnorm" => Some("\x1b[?12l\x1b[?25h"),
            "cvvis" => Some("\x1b[?12;25h"),
            "el" => Some("\x1b[K"),
            "ed" => Some("\x1b[J"),
            "clear" => Some("\x1b[H\x1b[2J"),
            "sc" => Some("\x1b7"),
            "rc" => Some("\x1b8"),
            "ri" => Some("\x1bM"),
            "indn" => Some("\x1b[%p1%dS"),
            "rin" => Some("\x1b[%p1%dT"),
            "il1" => Some("\x1b[L"),
            "dl1" => Some("\x1b[M"),
            "ich1" => Some("\x1b[@"),
            "dch1" => Some("\x1b[P"),
            "ech" => Some("\x1b[%p1%dX"),
            "rep" => Some("\x1b[%p1%db"),
            "kb" | "kbs" => Some("\x7f"),
            "kcuu1" => Some("\x1bOA"),
            "kcud1" => Some("\x1bOB"),
            "kcuf1" => Some("\x1bOC"),
            "kcub1" => Some("\x1bOD"),
            "khome" => Some("\x1bOH"),
            "kend" => Some("\x1bOF"),
            "kpp" => Some("\x1b[5~"),
            "knp" => Some("\x1b[6~"),
            "kf1" => Some("\x1bOP"),
            "kf2" => Some("\x1bOQ"),
            "kf3" => Some("\x1bOR"),
            "kf4" => Some("\x1bOS"),
            "kf5" => Some("\x1b[15~"),
            "kf6" => Some("\x1b[17~"),
            "kf7" => Some("\x1b[18~"),
            "kf8" => Some("\x1b[19~"),
            "kf9" => Some("\x1b[20~"),
            "kf10" => Some("\x1b[21~"),
            "kf11" => Some("\x1b[23~"),
            "kf12" => Some("\x1b[24~"),
            "smxx" => Some("\x1b[?2026h"),
            "rmxx" => Some("\x1b[?2026l"),
            _ => None,
        };
        if let Some(value) = static_value {
            return Some(value.to_string());
        }
        match cap {
            "cols" => Some(self.cols.to_string()),
            "lines" => Some(self.rows.to_string()),
            "RGB" | "Tc" => Some("1".to_string()),
            "Co" | "colors" => Some("256".to_string()),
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

//! Incremental parser for printable text, UTF-8 and ANSI/VT escape sequences.
//!
//! Bytes are accumulated in small internal buffers so sequences split across
//! reads are still decoded correctly; callbacks are delivered through
//! [`TermHandler`].

#[derive(Debug, Clone)]
pub enum TermEvent {
    /// Send response string to host (e.g. answer to `CSI 18 t`).
    Response(Vec<u8>),
    /// Reserved: application `CSI 8` window resize (not used; rsTerminal owns geometry).
    #[allow(dead_code)]
    PtyResize { rows: usize, cols: usize },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum State {
    Ground,
    Escape,
    EscapeIntermediate,
    CsiEntry,
    CsiParam,
    CsiIntermediate,
    CsiIgnore,
    OscString,
    OscEsc,
    DcsEntry,
    DcsParam,
    DcsIntermediate,
    DcsPassthrough,
    DcsEsc,
    DcsIgnore,
    ApcString,
    ApcEsc,
    SosPmApcString,
}

pub struct Parser {
    state: State,
    params: Vec<i64>,
    subparams: Vec<Vec<i64>>,
    intermediates: Vec<u8>,
    current_param: i64,
    current_sub: Vec<i64>,
    current_has_sub: bool,
    osc_buf: Vec<u8>,
    osc_overflow: bool,
    osc_utf8_valid_prefix: usize,
    osc_utf8_invalid: bool,
    apc_buf: Vec<u8>,
    apc_overflow: bool,
    dcs_buf: Vec<u8>,
    dcs_overflow: bool,
    dcs_ignored: bool,
    sequence_overflow: bool,
    utf8_pending: Vec<u8>,
}

/// Upper bounds for terminal sequence state. Oversized sequences are consumed
/// and dropped instead of growing memory or dispatching truncated data.
const MAX_OSC_BYTES: usize = 1024 * 1024;
const MAX_APC_BYTES: usize = 1024 * 1024;
const MAX_DCS_BYTES: usize = 1024 * 1024;
const MAX_SEQUENCE_PARAMS: usize = 64;
const MAX_SEQUENCE_INTERMEDIATES: usize = 16;
const MAX_UTF8_PENDING: usize = 4;

impl Default for Parser {
    fn default() -> Self {
        Self::new()
    }
}

impl Parser {
    pub fn new() -> Self {
        Self {
            state: State::Ground,
            params: Vec::with_capacity(16),
            subparams: Vec::with_capacity(16),
            intermediates: Vec::new(),
            current_param: 0,
            current_sub: Vec::new(),
            current_has_sub: false,
            osc_buf: Vec::new(),
            osc_overflow: false,
            osc_utf8_valid_prefix: 0,
            osc_utf8_invalid: false,
            apc_buf: Vec::new(),
            apc_overflow: false,
            dcs_buf: Vec::new(),
            dcs_overflow: false,
            dcs_ignored: false,
            sequence_overflow: false,
            utf8_pending: Vec::new(),
        }
    }

    fn flush_utf8(&mut self, handler: &mut dyn TermHandler) {
        if self.utf8_pending.is_empty() {
            return;
        }
        let pending = std::mem::take(&mut self.utf8_pending);
        for ch in String::from_utf8_lossy(&pending).chars() {
            handler.print(ch);
        }
    }

    fn push_utf8(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        self.utf8_pending.push(byte);
        if let Ok(text) = std::str::from_utf8(&self.utf8_pending) {
            for ch in text.chars() {
                handler.print(ch);
            }
            self.utf8_pending.clear();
        } else if self.utf8_pending.len() >= MAX_UTF8_PENDING {
            self.flush_utf8(handler);
        }
    }

    pub fn process(&mut self, data: &[u8], handler: &mut dyn TermHandler) {
        for &byte in data {
            self.process_byte(byte, handler);
        }
    }

    fn reset_csi(&mut self) {
        self.params.clear();
        self.subparams.clear();
        self.intermediates.clear();
        self.current_param = 0;
        self.current_sub.clear();
        self.current_has_sub = false;
        self.sequence_overflow = false;
    }

    fn push_param(&mut self) -> bool {
        if self.params.len() < MAX_SEQUENCE_PARAMS {
            if self.current_has_sub {
                self.current_sub.push(self.current_param);
                let main = self
                    .current_sub
                    .first()
                    .copied()
                    .unwrap_or(self.current_param);
                self.params.push(main);
                let sub = std::mem::take(&mut self.current_sub);
                self.subparams.push(sub);
            } else {
                self.params.push(self.current_param);
                self.subparams.push(Vec::new());
                self.current_sub.clear();
            }
            self.current_param = 0;
            self.current_has_sub = false;
            true
        } else {
            self.sequence_overflow = true;
            false
        }
    }

    fn push_intermediate(&mut self, byte: u8) {
        if self.intermediates.len() < MAX_SEQUENCE_INTERMEDIATES {
            self.intermediates.push(byte);
        } else {
            self.sequence_overflow = true;
        }
    }

    fn finish_csi(&mut self, handler: &mut dyn TermHandler, final_byte: u8) {
        let accepted = self.push_param();
        if accepted && !self.sequence_overflow {
            handler.csi_dispatch_sub(
                &self.params,
                &self.subparams,
                &self.intermediates,
                final_byte,
            );
        }
        self.reset_csi();
        self.state = State::Ground;
    }

    fn finish_dcs(&mut self, handler: &mut dyn TermHandler) {
        if !self.dcs_ignored && !self.sequence_overflow && !self.dcs_overflow {
            let prefix: String = self.intermediates.iter().map(|&b| b as char).collect();
            let body = String::from_utf8_lossy(&self.dcs_buf).to_string();
            let data = format!("{prefix}{body}");
            handler.dcs_dispatch(&data);
        }
        self.dcs_buf.clear();
        self.intermediates.clear();
        self.params.clear();
        self.subparams.clear();
        self.current_param = 0;
        self.current_sub.clear();
        self.current_has_sub = false;
        self.dcs_overflow = false;
        self.dcs_ignored = false;
        self.sequence_overflow = false;
        self.state = State::Ground;
    }

    /// ESC/CAN/SUB while inside CSI/DCS/OSC — abort current sequence and restart.
    fn anywhere(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x18 | 0x1A => {
                self.reset_csi();
                self.dcs_buf.clear();
                self.dcs_overflow = false;
                self.dcs_ignored = false;
                handler.execute(byte);
                self.state = State::Ground;
            }
            0x1B => {
                self.reset_csi();
                self.dcs_buf.clear();
                self.dcs_overflow = false;
                self.dcs_ignored = false;
                self.state = State::Escape;
            }
            _ => {}
        }
    }

    fn process_byte(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match self.state {
            State::Ground => self.ground(byte, handler),
            State::Escape => self.escape(byte, handler),
            State::EscapeIntermediate => self.escape_intermediate(byte, handler),
            State::CsiEntry => self.csi_entry(byte, handler),
            State::CsiParam => self.csi_param(byte, handler),
            State::CsiIntermediate => self.csi_intermediate(byte, handler),
            State::CsiIgnore => self.csi_ignore(byte, handler),
            State::OscString => self.osc_string(byte, handler),
            State::OscEsc => self.osc_esc(byte, handler),
            State::DcsEntry => self.dcs_entry(byte, handler),
            State::DcsParam => self.dcs_param(byte, handler),
            State::DcsIntermediate => self.dcs_intermediate(byte, handler),
            State::DcsPassthrough => self.dcs_passthrough(byte, handler),
            State::DcsEsc => self.dcs_esc(byte, handler),
            State::DcsIgnore => self.dcs_ignore(byte, handler),
            State::ApcString => self.apc_string(byte, handler),
            State::ApcEsc => self.apc_esc(byte, handler),
            State::SosPmApcString => self.sos_pm_apc_string(byte, handler),
        }
    }

    fn ground(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        if self.utf8_pending.is_empty() && (0x80..=0x9f).contains(&byte) {
            self.handle_c1(byte, handler);
            return;
        }
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => {
                self.flush_utf8(handler);
                handler.execute(byte);
            }
            0x18 | 0x1A => {
                self.flush_utf8(handler);
                handler.execute(byte);
            }
            0x1B => {
                self.flush_utf8(handler);
                self.state = State::Escape;
                self.intermediates.clear();
                self.sequence_overflow = false;
            }
            0x7F => {
                self.flush_utf8(handler);
                handler.execute(byte);
            }
            0x20..=0x7E => {
                self.flush_utf8(handler);
                handler.print(byte as char);
            }
            0x80..=0xF4 => {
                self.push_utf8(byte, handler);
            }
            _ => {}
        }
    }

    /// 8-bit C1 controls. Only recognised when no UTF-8 sequence is pending so
    /// UTF-8 continuation bytes 0x80..=0x9F keep decoding as text.
    fn handle_c1(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x84 => handler.esc_dispatch(&[], b'D'), // IND
            0x85 => handler.esc_dispatch(&[], b'E'), // NEL
            0x88 => handler.esc_dispatch(&[], b'H'), // HTS
            0x8D => handler.esc_dispatch(&[], b'M'), // RI
            0x90 => {
                self.params.clear();
                self.subparams.clear();
                self.intermediates.clear();
                self.current_param = 0;
                self.current_sub.clear();
                self.current_has_sub = false;
                self.dcs_buf.clear();
                self.dcs_overflow = false;
                self.dcs_ignored = false;
                self.sequence_overflow = false;
                self.state = State::DcsEntry;
            }
            0x9F => {
                self.apc_buf.clear();
                self.apc_overflow = false;
                self.state = State::ApcString;
            }
            0x98 | 0x9E => self.state = State::SosPmApcString,
            0x9B => {
                self.reset_csi();
                self.intermediates.clear();
                self.state = State::CsiEntry;
            }
            0x9D => {
                self.clear_osc_buf();
                self.state = State::OscString;
            }
            0x9C => {} // ST outside a string
            _ => {}
        }
    }

    fn escape(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => {
                self.push_intermediate(byte);
                self.state = State::EscapeIntermediate;
            }
            0x30..=0x4F => {
                // SS3 introducer (ESC O): needs one more byte (e.g. arrow keys, F1–F4).
                if byte == b'O' {
                    self.push_intermediate(byte);
                    self.state = State::EscapeIntermediate;
                } else {
                    if !self.sequence_overflow {
                        handler.esc_dispatch(&self.intermediates, byte);
                    }
                    self.intermediates.clear();
                    self.sequence_overflow = false;
                    self.state = State::Ground;
                }
            }
            0x50 => {
                // DCS
                self.params.clear();
                self.intermediates.clear();
                self.current_param = 0;
                self.dcs_buf.clear();
                self.dcs_overflow = false;
                self.dcs_ignored = false;
                self.sequence_overflow = false;
                self.state = State::DcsEntry;
            }
            0x51..=0x57 => {
                // SOS, etc.
                self.state = State::SosPmApcString;
            }
            0x58 | 0x5A => {
                if !self.sequence_overflow {
                    handler.esc_dispatch(&self.intermediates, byte);
                }
                self.intermediates.clear();
                self.sequence_overflow = false;
                self.state = State::Ground;
            }
            0x5B => {
                // CSI
                self.reset_csi();
                self.state = State::CsiEntry;
            }
            0x5C => {
                if !self.sequence_overflow {
                    handler.esc_dispatch(&self.intermediates, byte);
                }
                self.intermediates.clear();
                self.sequence_overflow = false;
                self.state = State::Ground;
            }
            0x5D => {
                // OSC
                self.state = State::OscString;
                self.clear_osc_buf();
                self.sequence_overflow = false;
            }
            0x5E => {
                self.state = State::SosPmApcString;
            }
            0x5F => {
                self.apc_buf.clear();
                self.apc_overflow = false;
                self.state = State::ApcString;
            }
            0x60..=0x7E => {
                if !self.sequence_overflow {
                    handler.esc_dispatch(&self.intermediates, byte);
                }
                self.intermediates.clear();
                self.sequence_overflow = false;
                self.state = State::Ground;
            }
            0x7F => handler.execute(byte),
            _ => {}
        }
    }

    fn escape_intermediate(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => self.push_intermediate(byte),
            0x30..=0x7E => {
                if !self.sequence_overflow {
                    handler.esc_dispatch(&self.intermediates, byte);
                }
                self.intermediates.clear();
                self.sequence_overflow = false;
                self.state = State::Ground;
            }
            0x7F => handler.execute(byte),
            _ => {}
        }
    }

    fn csi_entry(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => {
                self.push_intermediate(byte);
                self.state = State::CsiIntermediate;
            }
            0x3A => {
                self.current_has_sub = true;
                self.current_sub.clear();
                self.current_sub.push(self.current_param);
                self.current_param = 0;
                self.state = State::CsiParam;
            }
            0x30..=0x39 => {
                self.current_param = (byte - 0x30) as i64;
                self.state = State::CsiParam;
            }
            0x3B => {
                self.state = if self.push_param() {
                    State::CsiParam
                } else {
                    State::CsiIgnore
                };
            }
            0x3C..=0x3F => {
                self.push_intermediate(byte);
                self.state = State::CsiParam;
            }
            0x40..=0x7E => {
                self.finish_csi(handler, byte);
            }
            0x7F => handler.execute(byte),
            _ => self.anywhere(byte, handler),
        }
    }

    fn csi_param(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => {
                self.push_intermediate(byte);
                self.state = State::CsiIntermediate;
            }
            0x30..=0x39 => {
                self.current_param = self
                    .current_param
                    .saturating_mul(10)
                    .saturating_add((byte - 0x30) as i64);
            }
            0x3B => {
                if !self.push_param() {
                    self.state = State::CsiIgnore;
                }
            }
            0x3A => {
                // Keep colon-separated subparameters (SGR 38:2::r:g:b, 4:3).
                self.current_has_sub = true;
                self.current_sub.push(self.current_param);
                self.current_param = 0;
            }
            0x3C..=0x3F => {
                self.push_intermediate(byte);
            }
            0x40..=0x7E => {
                self.finish_csi(handler, byte);
            }
            0x7F => handler.execute(byte),
            _ => self.anywhere(byte, handler),
        }
    }

    fn csi_intermediate(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => self.push_intermediate(byte),
            0x30..=0x3F => {
                self.state = State::CsiIgnore;
            }
            0x40..=0x7E => {
                self.finish_csi(handler, byte);
            }
            0x7F => handler.execute(byte),
            _ => self.anywhere(byte, handler),
        }
    }

    fn csi_ignore(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x3F => {}
            0x40..=0x7E => {
                self.reset_csi();
                self.state = State::Ground;
            }
            0x7F => handler.execute(byte),
            _ => self.anywhere(byte, handler),
        }
    }

    fn clear_osc_buf(&mut self) {
        self.osc_buf.clear();
        self.osc_overflow = false;
        self.osc_utf8_valid_prefix = 0;
        self.osc_utf8_invalid = false;
    }

    /// Incrementally verify that the OSC buffer is complete, valid UTF-8.
    /// Only newly appended bytes (plus an incomplete trailing sequence) are
    /// scanned so repeated 0x9C bytes cannot trigger quadratic rescans.
    fn osc_is_complete_utf8(&mut self) -> bool {
        if self.osc_utf8_invalid {
            return false;
        }
        let start = self.osc_utf8_valid_prefix.min(self.osc_buf.len());
        match std::str::from_utf8(&self.osc_buf[start..]) {
            Ok(_) => true,
            Err(error) => {
                self.osc_utf8_valid_prefix = start + error.valid_up_to();
                if error.error_len().is_some() {
                    self.osc_utf8_invalid = true;
                }
                false
            }
        }
    }

    fn osc_string(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            // C0 controls: execute even inside OSC string
            0x00..=0x06 | 0x08..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x07 => {
                // BEL terminator
                if !self.osc_overflow {
                    let s = String::from_utf8_lossy(&self.osc_buf).to_string();
                    handler.osc_dispatch(&s);
                }
                self.clear_osc_buf();
                self.state = State::Ground;
            }
            0x1B => {
                self.state = State::OscEsc;
            }
            0x18 | 0x1A => {
                // CAN / SUB — abort OSC
                handler.execute(byte);
                self.state = State::Ground;
                self.clear_osc_buf();
            }
            // NOTE: 0x9C is a common UTF-8 continuation byte (for example
            // box-drawing `├` is E2 94 9C). Treating raw 0x9C as 8-bit ST
            // truncates OSC payloads and corrupts modern UTF-8 TUIs.
            0x7F => handler.execute(byte),
            0x9C if self.osc_is_complete_utf8() => {
                // 8-bit ST (C1) is accepted only when the buffered payload is
                // complete UTF-8; otherwise 0x9C may be a continuation byte of
                // a multi-byte character (e.g. box drawing `├`).
                if !self.osc_overflow {
                    let s = String::from_utf8_lossy(&self.osc_buf).to_string();
                    handler.osc_dispatch(&s);
                }
                self.clear_osc_buf();
                self.state = State::Ground;
            }
            _ => {
                if self.osc_buf.len() < MAX_OSC_BYTES {
                    self.osc_buf.push(byte);
                } else {
                    self.osc_overflow = true;
                }
            }
        }
    }

    fn osc_esc(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        if byte == b'\\' {
            if !self.osc_overflow {
                let s = String::from_utf8_lossy(&self.osc_buf).to_string();
                handler.osc_dispatch(&s);
            }
            self.clear_osc_buf();
            self.state = State::Ground;
        } else {
            // Malformed OSC: an ESC not followed by ST aborts the OSC and starts
            // a fresh escape sequence. Swallowing all bytes until the next BEL/ST
            // would otherwise hide the rest of a TUI's output.
            self.clear_osc_buf();
            self.params.clear();
            self.current_param = 0;
            self.state = State::Escape;
            self.escape(byte, handler);
        }
    }

    fn dcs_entry(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => {
                self.push_intermediate(byte);
                self.state = State::DcsIntermediate;
            }
            0x3A => {
                self.dcs_ignored = true;
                self.state = State::DcsIgnore;
            }
            0x30..=0x39 => {
                self.current_param = (byte - 0x30) as i64;
                self.state = State::DcsParam;
            }
            0x3B => {
                self.state = if self.push_param() {
                    State::DcsParam
                } else {
                    self.dcs_ignored = true;
                    State::DcsIgnore
                };
            }
            0x3C..=0x3F => {
                self.push_intermediate(byte);
                self.state = State::DcsParam;
            }
            0x71 => {
                // DCS q: sixel graphics payload enters passthrough with the
                // leading final byte retained in the dispatch data.
                self.dcs_buf.clear();
                self.dcs_buf.push(b'q');
                self.dcs_overflow = false;
                self.sequence_overflow = false;
                self.state = State::DcsPassthrough;
            }
            0x40..=0x7E => {
                self.dcs_ignored = true;
                self.state = State::DcsIgnore;
            }
            0x7F => {}
            _ => {}
        }
    }

    fn dcs_param(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => {
                self.push_intermediate(byte);
                self.state = State::DcsIntermediate;
            }
            0x30..=0x39 => {
                self.current_param = self
                    .current_param
                    .saturating_mul(10)
                    .saturating_add((byte - 0x30) as i64);
            }
            0x3B => {
                if !self.push_param() {
                    self.dcs_ignored = true;
                    self.state = State::DcsIgnore;
                }
            }
            0x3A | 0x3C..=0x3F => {
                self.push_intermediate(byte);
            }
            0x71 => {
                // DCS q: sixel graphics payload enters passthrough with the
                // leading final byte retained in the dispatch data.
                self.dcs_buf.clear();
                self.dcs_buf.push(b'q');
                self.dcs_overflow = false;
                self.sequence_overflow = false;
                self.state = State::DcsPassthrough;
            }
            0x40..=0x7E => {
                self.dcs_ignored = true;
                self.state = State::DcsIgnore;
            }
            0x7F => {}
            _ => {}
        }
    }

    fn dcs_intermediate(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x20..=0x2F => self.push_intermediate(byte),
            0x30..=0x3F => self.state = State::DcsIgnore,
            0x40..=0x7E => {
                self.state = State::DcsPassthrough;
                self.dcs_buf.clear();
                self.dcs_overflow = false;
            }
            0x7F => {}
            _ => {}
        }
    }

    fn dcs_passthrough(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x06 | 0x08..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x1B => self.state = State::DcsEsc,
            0x18 | 0x1A => {
                handler.execute(byte);
                self.dcs_buf.clear();
                self.intermediates.clear();
                self.dcs_overflow = false;
                self.sequence_overflow = false;
                self.state = State::Ground;
            }
            0x07 => {
                self.dcs_buf.clear();
                self.intermediates.clear();
                self.dcs_overflow = false;
                self.sequence_overflow = false;
                self.state = State::Ground;
            }
            0x7F => handler.execute(byte),
            _ => {
                if self.dcs_buf.len() < MAX_DCS_BYTES {
                    self.dcs_buf.push(byte);
                } else {
                    self.dcs_overflow = true;
                }
            }
        }
    }

    fn dcs_esc(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        if byte == b'\\' {
            self.finish_dcs(handler);
        } else {
            if self.dcs_buf.len() + 2 <= MAX_DCS_BYTES {
                self.dcs_buf.push(0x1B);
                self.dcs_buf.push(byte);
            } else {
                self.dcs_overflow = true;
            }
            self.state = State::DcsPassthrough;
        }
    }

    fn dcs_ignore(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x1B => self.state = State::DcsEsc,
            0x18 | 0x1A => {
                handler.execute(byte);
                self.dcs_buf.clear();
                self.intermediates.clear();
                self.dcs_overflow = false;
                self.sequence_overflow = false;
                self.state = State::Ground;
            }
            0x7F => handler.execute(byte),
            _ => {}
        }
    }

    fn finish_apc(&mut self, handler: &mut dyn TermHandler) {
        if !self.apc_overflow {
            let s = String::from_utf8_lossy(&self.apc_buf).to_string();
            handler.apc_dispatch(&s);
        }
        self.apc_buf.clear();
        self.apc_overflow = false;
        self.sequence_overflow = false;
        self.state = State::Ground;
    }

    fn apc_string(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x06 | 0x08..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x07 => handler.execute(byte),
            0x1B => self.state = State::ApcEsc,
            0x18 | 0x1A => {
                handler.execute(byte);
                self.apc_buf.clear();
                self.apc_overflow = false;
                self.state = State::Ground;
            }
            0x9C if std::str::from_utf8(&self.apc_buf).is_ok() => {
                self.finish_apc(handler);
            }
            _ => {
                if self.apc_buf.len() < MAX_APC_BYTES {
                    self.apc_buf.push(byte);
                } else {
                    self.apc_overflow = true;
                }
            }
        }
    }

    fn apc_esc(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        if byte == b'\\' {
            self.finish_apc(handler);
        } else {
            self.apc_buf.clear();
            self.apc_overflow = false;
            self.state = State::Escape;
            self.escape(byte, handler);
        }
    }

    fn sos_pm_apc_string(&mut self, byte: u8, handler: &mut dyn TermHandler) {
        match byte {
            0x00..=0x17 | 0x19 | 0x1C..=0x1F => handler.execute(byte),
            0x1B => self.state = State::Escape,
            0x18 | 0x1A => {
                handler.execute(byte);
                self.state = State::Ground;
            }
            0x7F => handler.execute(byte),
            _ => {}
        }
    }
}

/// Handler trait for terminal events
pub trait TermHandler {
    fn print(&mut self, c: char);
    fn execute(&mut self, byte: u8);
    fn esc_dispatch(&mut self, intermediates: &[u8], final_byte: u8);
    fn csi_dispatch(&mut self, params: &[i64], intermediates: &[u8], final_byte: u8);
    /// Dispatch a CSI with optional colon-separated subparameters. When no
    /// subparameters are present this forwards to [`Self::csi_dispatch`].
    fn csi_dispatch_sub(
        &mut self,
        params: &[i64],
        subparams: &[Vec<i64>],
        intermediates: &[u8],
        final_byte: u8,
    ) {
        if subparams.iter().all(Vec::is_empty) {
            self.csi_dispatch(params, intermediates, final_byte);
        }
    }
    fn osc_dispatch(&mut self, data: &str);
    fn dcs_dispatch(&mut self, _data: &str) {}
    fn apc_dispatch(&mut self, _data: &str) {}
}
#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Default)]
    struct RecordingHandler {
        printed: String,
        executes: usize,
        esc_calls: usize,
        csi_calls: usize,
        dcs_calls: usize,
        osc_calls: usize,
    }

    impl TermHandler for RecordingHandler {
        fn print(&mut self, c: char) {
            self.printed.push(c);
        }
        fn execute(&mut self, _byte: u8) {
            self.executes += 1;
        }
        fn esc_dispatch(&mut self, _intermediates: &[u8], _final_byte: u8) {
            self.esc_calls += 1;
        }
        fn csi_dispatch(&mut self, _params: &[i64], _intermediates: &[u8], _final_byte: u8) {
            self.csi_calls += 1;
        }
        fn osc_dispatch(&mut self, _data: &str) {
            self.osc_calls += 1;
        }
        fn dcs_dispatch(&mut self, _data: &str) {
            self.dcs_calls += 1;
        }
    }

    #[test]
    fn ignored_dcs_payload_is_not_dispatched() {
        struct Capture(Vec<String>);
        impl crate::parser::TermHandler for Capture {
            fn print(&mut self, _: char) {}
            fn execute(&mut self, _: u8) {}
            fn esc_dispatch(&mut self, _: &[u8], _: u8) {}
            fn csi_dispatch(&mut self, _: &[i64], _: &[u8], _: u8) {}
            fn osc_dispatch(&mut self, _: &str) {}
            fn dcs_dispatch(&mut self, data: &str) {
                self.0.push(data.to_string());
            }
        }
        let mut parser = Parser::new();
        let mut capture = Capture(Vec::new());
        parser.process(b"\x1bPzz\x1b\\\x1bP+q436f\x1b\\", &mut capture);
        assert_eq!(capture.0, vec!["+436f".to_string()]);
    }

    #[test]
    fn oversized_dcs_is_dropped_and_parser_recovers() {
        let mut parser = Parser::new();
        let mut handler = RecordingHandler::default();
        parser.process(b"\x1bP+q", &mut handler);
        let chunk = vec![b'a'; 64 * 1024];
        for _ in 0..(MAX_DCS_BYTES / chunk.len() + 1) {
            parser.process(&chunk, &mut handler);
        }
        assert!(parser.dcs_buf.len() <= MAX_DCS_BYTES);
        assert!(parser.dcs_overflow);
        parser.process(b"\x1b\\", &mut handler);
        assert_eq!(handler.dcs_calls, 0);
        assert!(parser.dcs_buf.is_empty());
        parser.process(b"ok", &mut handler);
        assert_eq!(handler.printed, "ok");
    }

    #[test]
    fn oversized_csi_params_and_intermediates_are_dropped_and_parser_recovers() {
        let mut parser = Parser::new();
        let mut handler = RecordingHandler::default();
        parser.process(b"\x1b[", &mut handler);
        parser.process(&b"1;".repeat(MAX_SEQUENCE_PARAMS * 2), &mut handler);
        parser.process(b"m", &mut handler);
        assert!(parser.params.len() <= MAX_SEQUENCE_PARAMS);
        assert_eq!(handler.csi_calls, 0);

        parser.process(b"\x1b", &mut handler);
        parser.process(&b"!".repeat(MAX_SEQUENCE_INTERMEDIATES * 2), &mut handler);
        parser.process(b"p", &mut handler);
        assert!(parser.intermediates.len() <= MAX_SEQUENCE_INTERMEDIATES);
        assert_eq!(handler.esc_calls, 0);

        parser.process(b"ok", &mut handler);
        assert_eq!(handler.printed, "ok");
    }

    #[test]
    fn oversized_osc_is_dropped_and_parser_recovers() {
        let mut parser = Parser::new();
        let mut handler = RecordingHandler::default();
        parser.process(b"\x1b]", &mut handler);
        let chunk = vec![b'x'; 64 * 1024];
        for _ in 0..(MAX_OSC_BYTES / chunk.len() + 1) {
            parser.process(&chunk, &mut handler);
        }
        assert!(parser.osc_buf.len() <= MAX_OSC_BYTES);
        assert!(parser.osc_overflow);
        parser.process(b"\x07", &mut handler);
        assert_eq!(handler.osc_calls, 0);
        parser.process(b"ok", &mut handler);
        assert_eq!(handler.printed, "ok");
    }

    #[test]
    fn apc_buffer_is_bounded_and_recovers_after_overflow_or_abort() {
        struct ApcCapture(usize, String);
        impl crate::parser::TermHandler for ApcCapture {
            fn print(&mut self, _: char) {}
            fn execute(&mut self, _: u8) {}
            fn esc_dispatch(&mut self, _: &[u8], _: u8) {}
            fn csi_dispatch(&mut self, _: &[i64], _: &[u8], _: u8) {}
            fn osc_dispatch(&mut self, _: &str) {}
            fn apc_dispatch(&mut self, data: &str) {
                self.0 += 1;
                self.1 = data.to_string();
            }
        }
        let mut parser = Parser::new();
        let mut cap = ApcCapture(0, String::new());
        parser.process(b"\x1b_Gok\x1b\\", &mut cap);
        assert_eq!(cap.1, "Gok");
        parser.process(b"\x1b_Gcancel\x18next", &mut cap);
        assert_eq!(cap.0, 1);
        parser.process(b"\x1b_G", &mut cap);
        let chunk = vec![b'a'; 64 * 1024];
        for _ in 0..(MAX_APC_BYTES / chunk.len() + 1) {
            parser.process(&chunk, &mut cap);
        }
        assert!(parser.apc_buf.len() <= MAX_APC_BYTES);
        parser.process(b"\x1b\\after", &mut cap);
        assert_eq!(cap.0, 1);
        assert_eq!(parser.state, State::Ground);
    }

    #[test]
    fn pseudorandom_input_keeps_all_parser_buffers_bounded() {
        let mut parser = Parser::new();
        let mut handler = RecordingHandler::default();
        let mut state = 0x9e37_79b9_u32;
        for _ in 0..4096 {
            let mut chunk = Vec::with_capacity(64);
            for _ in 0..64 {
                state ^= state << 13;
                state ^= state >> 17;
                state ^= state << 5;
                chunk.push((state & 0xff) as u8);
            }
            parser.process(&chunk, &mut handler);
            assert!(parser.params.len() <= MAX_SEQUENCE_PARAMS);
            assert!(parser.intermediates.len() <= MAX_SEQUENCE_INTERMEDIATES);
            assert!(parser.osc_buf.len() <= MAX_OSC_BYTES);
            assert!(parser.dcs_buf.len() <= MAX_DCS_BYTES);
            assert!(parser.utf8_pending.len() <= MAX_UTF8_PENDING);
        }
    }
}

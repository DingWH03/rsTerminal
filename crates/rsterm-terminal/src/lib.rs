//! VT/ANSI terminal emulator core.
//!
//! The crate is split into three layers:
//!
//! - [`parser`] — incremental UTF-8 / escape-sequence parser producing [`TermEvent`]s.
//! - [`screen`] — screen grid, scrollback logical-line layout, resize reflow,
//!   character sets, semantic shell state (OSC 133) and terminal cap replies.
//! - [`Terminal`] — small facade combining parser and screen for callers.
//!
//! The emulator has no UI or platform dependency and is unit-tested with real
//! shell/TUI byte streams.

pub mod frame;
pub mod parser;
pub mod screen;

pub use screen::{Osc133Kind, SemanticShell};

pub const DEFAULT_GRID_ROWS: usize = 24;
pub const DEFAULT_GRID_COLS: usize = 80;

use parser::{Parser, TermEvent};
use screen::{ByteBudget, ImageBudget, Screen};
use std::sync::Arc;

/// Terminal facade owning the screen grid and incremental parser.
///
/// Feed terminal output with [`Terminal::write`], react to size changes with
/// [`Terminal::resize`], and drain host-directed replies with
/// [`Terminal::drain_pending`].
pub struct Terminal {
    /// Screen grid, scrollback and semantic state.
    pub screen: Screen,
    /// Current terminal title (OSC 0/2).
    pub title: String,
    parser: Parser,
    raw_mode: bool,
    /// Bytes held while a DEC synchronized update (`CSI ?2026h`..`CSI ?2026l`)
    /// is incomplete, so callers never observe a half-drawn TUI frame.
    pending_input: Vec<u8>,
    sync_update_active: bool,
}

/// Terminal capability sequences are plain ASCII byte markers.
const SYNC_UPDATE_START: &[u8] = b"\x1b[?2026h";
const SYNC_UPDATE_END: &[u8] = b"\x1b[?2026l";
const MAX_SYNC_UPDATE_BYTES: usize = 1024 * 1024;

impl Terminal {
    /// Create a terminal with the given visible grid size.
    pub fn new(rows: usize, cols: usize) -> Self {
        Self {
            screen: Screen::new(rows, cols),
            title: String::new(),
            parser: Parser::new(),
            raw_mode: false,
            pending_input: Vec::new(),
            sync_update_active: false,
        }
    }

    /// Toggle a simplified raw mode used by a few lightweight shells/tests.
    pub fn set_raw_mode(&mut self, raw: bool) {
        self.raw_mode = raw;
    }

    /// Enable/disable zsh line-editor compatibility heuristics on the main
    /// screen. Shells that use plain VT semantics (Windows cmd/PowerShell)
    /// should disable them so CRLF and carriage-return redraws are exact.
    pub fn set_zsh_quirks(&mut self, enabled: bool) {
        self.screen.zsh_quirks = enabled;
    }

    /// Process a chunk of bytes from the terminal host.
    pub fn write(&mut self, data: &[u8]) {
        if self.raw_mode {
            for &byte in data {
                if byte == b'\n' || byte == b'\r' {
                    self.screen.newline();
                } else if byte == 0x08 {
                    self.screen.backspace();
                } else if byte == 0x09 {
                    self.screen.advance_tabs();
                } else if (0x20..=0x7e).contains(&byte) {
                    self.screen.put_char(byte as char);
                }
            }
        } else {
            self.pending_input.extend_from_slice(data);
            self.drain_pending_input();
        }
    }

    /// Enable/disable auto-coloring for future main-screen output.
    pub fn set_auto_highlight_enabled(&mut self, enabled: bool) {
        self.screen.set_auto_highlight_enabled(enabled);
    }

    /// Color changed rows at a frame/tick boundary instead of on every write.
    pub fn flush_auto_colors(&mut self) {
        self.screen.flush_auto_colors();
    }

    fn feed_raw(&mut self, data: &[u8]) {
        if !data.is_empty() {
            self.parser.process(data, &mut self.screen);
        }
    }

    /// Feed normal bytes immediately, but buffer a synchronized-update frame
    /// until its closing marker arrives. `opencode` and other TUIs redraw
    /// synchronized frames with the cursor moving through temporary cells; if
    /// those intermediate bytes are exposed, IME anchors and screen snapshots
    /// jump around mid-frame.
    fn drain_pending_input(&mut self) {
        loop {
            if self.sync_update_active {
                if let Some(pos) = find_bytes(&self.pending_input, SYNC_UPDATE_END) {
                    let end = pos + SYNC_UPDATE_END.len();
                    let frame: Vec<u8> = self.pending_input.drain(..end).collect();
                    self.sync_update_active = false;
                    self.feed_raw(&frame);
                    continue;
                }
                if self.pending_input.len() > MAX_SYNC_UPDATE_BYTES {
                    // Broken/truncated producer: fail open instead of freezing output.
                    let frame = std::mem::take(&mut self.pending_input);
                    self.sync_update_active = false;
                    self.feed_raw(&frame);
                }
                break;
            }

            if let Some(pos) = find_bytes(&self.pending_input, SYNC_UPDATE_START) {
                if pos > 0 {
                    let prefix: Vec<u8> = self.pending_input.drain(..pos).collect();
                    self.feed_raw(&prefix);
                }
                self.sync_update_active = true;
                continue;
            }

            let keep = suffix_prefix_len(&self.pending_input, SYNC_UPDATE_START);
            let feed_len = self.pending_input.len().saturating_sub(keep);
            if feed_len > 0 {
                let prefix: Vec<u8> = self.pending_input.drain(..feed_len).collect();
                self.feed_raw(&prefix);
            }
            break;
        }
    }

    /// Resize the visible grid, reflowing main-screen history as needed.
    pub fn resize(&mut self, rows: usize, cols: usize) {
        self.screen.resize(rows, cols);
    }

    /// Set the maximum number of retained scrollback visual lines.
    pub fn set_scrollback_limit(&mut self, limit: usize) {
        self.screen.set_scrollback_limit(limit);
    }

    /// Attach a shared engine-wide image byte budget to this terminal screen.
    pub fn set_image_budget(&mut self, budget: Arc<ImageBudget>) -> bool {
        self.screen.set_image_budget(budget)
    }

    /// Shared image budget currently attached to this terminal, if any.
    pub fn image_budget(&self) -> Option<Arc<ImageBudget>> {
        self.screen.image_budget()
    }

    /// Attach a shared engine-wide scrollback byte budget to this terminal.
    pub fn set_scrollback_budget(&mut self, budget: Arc<ByteBudget>) -> bool {
        self.screen.set_scrollback_budget(budget)
    }

    /// Shared scrollback budget currently attached to this terminal, if any.
    pub fn scrollback_budget(&self) -> Option<Arc<ByteBudget>> {
        self.screen.scrollback_budget()
    }

    /// Drain responses that should be written back to the terminal host.
    pub fn drain_pending(&mut self) -> Vec<TermEvent> {
        self.screen.drain_outgoing()
    }
}

fn find_bytes(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack
        .windows(needle.len())
        .position(|window| window == needle)
}

fn suffix_prefix_len(input: &[u8], pattern: &[u8]) -> usize {
    let max = input.len().min(pattern.len().saturating_sub(1));
    (1..=max)
        .rev()
        .find(|&len| input[input.len() - len..] == pattern[..len])
        .unwrap_or(0)
}

#[cfg(test)]
mod tests;

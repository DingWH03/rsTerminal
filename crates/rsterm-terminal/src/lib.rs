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

pub mod parser;
pub mod screen;

pub use screen::{Osc133Kind, SemanticShell};

pub const DEFAULT_GRID_ROWS: usize = 24;
pub const DEFAULT_GRID_COLS: usize = 80;

use parser::{Parser, TermEvent};
use screen::Screen;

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
}

impl Terminal {
    /// Create a terminal with the given visible grid size.
    pub fn new(rows: usize, cols: usize) -> Self {
        Self {
            screen: Screen::new(rows, cols),
            title: String::new(),
            parser: Parser::new(),
            raw_mode: false,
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
            self.parser.process(data, &mut self.screen);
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

    /// Drain responses that should be written back to the terminal host.
    pub fn drain_pending(&mut self) -> Vec<TermEvent> {
        self.screen.drain_outgoing()
    }
}

#[cfg(test)]
mod tests;

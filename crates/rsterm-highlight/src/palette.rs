//! Shared syntax/log color palette used by the editor UI and terminal auto-coloring.
//!
//! Colors are ARGB (`0xAARRGGBB`). Flutter receives these values through
//! `BootstrapData` and the editor IPC handshake instead of carrying its own copy.

use crate::TokenKind;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SyntaxPalette {
    pub keyword: u32,
    pub type_name: u32,
    pub string: u32,
    pub comment: u32,
    pub number: u32,
    pub operator: u32,
    pub bracket: u32,
    pub key: u32,
    pub log_error: u32,
    pub log_warning: u32,
    pub log_info: u32,
    pub log_success: u32,
    pub log_debug: u32,
}

impl SyntaxPalette {
    pub const DARK: Self = Self {
        keyword: 0xFFC792EA,
        type_name: 0xFF82AAFF,
        string: 0xFFC3E88D,
        comment: 0xFF7F8C98,
        number: 0xFFF78C6C,
        operator: 0xFF89DDFF,
        bracket: 0xFFFFCB6B,
        key: 0xFF82AAFF,
        log_error: 0xFFFF6B6B,
        log_warning: 0xFFFFCB6B,
        log_info: 0xFF82AAFF,
        log_success: 0xFF7EE787,
        log_debug: 0xFF9AA7B4,
    };

    pub const LIGHT: Self = Self {
        keyword: 0xFF7C3AED,
        type_name: 0xFF1D4ED8,
        string: 0xFF15803D,
        comment: 0xFF6B7280,
        number: 0xFFC2410C,
        operator: 0xFF0E7490,
        bracket: 0xFFB45309,
        key: 0xFF1D4ED8,
        log_error: 0xFFDC2626,
        log_warning: 0xFFB45309,
        log_info: 0xFF2563EB,
        log_success: 0xFF15803D,
        log_debug: 0xFF6B7280,
    };

    pub const fn color(&self, kind: TokenKind) -> u32 {
        match kind {
            TokenKind::Keyword => self.keyword,
            TokenKind::TypeName => self.type_name,
            TokenKind::String => self.string,
            TokenKind::Comment => self.comment,
            TokenKind::Number => self.number,
            TokenKind::Operator => self.operator,
            TokenKind::Bracket => self.bracket,
            TokenKind::Key => self.key,
            TokenKind::LogError => self.log_error,
            TokenKind::LogWarning => self.log_warning,
            TokenKind::LogInfo => self.log_info,
            TokenKind::LogSuccess => self.log_success,
            TokenKind::LogDebug => self.log_debug,
        }
    }
}

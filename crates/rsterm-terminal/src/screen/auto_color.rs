//! Per-cell terminal auto-color categories and row tokenization.
//!
//! The terminal core computes the syntax/log category for uncolored cells when
//! a screen row changes and stores it on the cells themselves, like an ANSI
//! foreground attribute. Frame projection later maps the stored category to a
//! palette color; no UI-side tokenization is needed.

use rsterm_highlight::TokenKind;

use super::Color;
use super::layout::Cell;

/// Semantic auto-color category stored on a terminal cell.
///
/// `None` means the cell has no automatic color (for example because it has an
/// explicit ANSI foreground, is blank, reversed, or is a wide continuation).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum AutoColor {
    #[default]
    None,
    Comment,
    String,
    Number,
    LogError,
    LogWarning,
    LogSuccess,
    LogInfo,
    LogDebug,
    Bracket,
    Operator,
}

impl AutoColor {
    pub(crate) const fn from_bits(bits: u32) -> Self {
        match bits {
            1 => Self::Comment,
            2 => Self::String,
            3 => Self::Number,
            4 => Self::LogError,
            5 => Self::LogWarning,
            6 => Self::LogSuccess,
            7 => Self::LogInfo,
            8 => Self::LogDebug,
            9 => Self::Bracket,
            10 => Self::Operator,
            _ => Self::None,
        }
    }

    pub(crate) const fn bits(self) -> u32 {
        match self {
            Self::None => 0,
            Self::Comment => 1,
            Self::String => 2,
            Self::Number => 3,
            Self::LogError => 4,
            Self::LogWarning => 5,
            Self::LogSuccess => 6,
            Self::LogInfo => 7,
            Self::LogDebug => 8,
            Self::Bracket => 9,
            Self::Operator => 10,
        }
    }

    /// Map back to the shared highlight token category for palette lookup.
    pub const fn token_kind(self) -> Option<TokenKind> {
        match self {
            Self::None => None,
            Self::Comment => Some(TokenKind::Comment),
            Self::String => Some(TokenKind::String),
            Self::Number => Some(TokenKind::Number),
            Self::LogError => Some(TokenKind::LogError),
            Self::LogWarning => Some(TokenKind::LogWarning),
            Self::LogSuccess => Some(TokenKind::LogSuccess),
            Self::LogInfo => Some(TokenKind::LogInfo),
            Self::LogDebug => Some(TokenKind::LogDebug),
            Self::Bracket => Some(TokenKind::Bracket),
            Self::Operator => Some(TokenKind::Operator),
        }
    }

    fn from_token(kind: TokenKind) -> Option<Self> {
        match kind {
            TokenKind::Comment => Some(Self::Comment),
            TokenKind::String => Some(Self::String),
            TokenKind::Number => Some(Self::Number),
            TokenKind::LogError => Some(Self::LogError),
            TokenKind::LogWarning => Some(Self::LogWarning),
            TokenKind::LogSuccess => Some(Self::LogSuccess),
            TokenKind::LogInfo => Some(Self::LogInfo),
            TokenKind::LogDebug => Some(Self::LogDebug),
            TokenKind::Bracket => Some(Self::Bracket),
            TokenKind::Operator => Some(Self::Operator),
            // The shared log/fallback provider does not emit these today.
            TokenKind::Keyword | TokenKind::TypeName | TokenKind::Key => None,
        }
    }
}

fn is_eligible(cell: &Cell) -> bool {
    !cell.wide_continuation()
        && cell.fg == Color::Default
        && !cell.reverse()
        && cell.ch != ' '
        && cell.ch != '\0'
}

/// Compute auto-color categories for one row snapshot without mutating it.
pub fn compute_row_auto_colors(row: &[Cell]) -> Vec<AutoColor> {
    let mut colors = vec![AutoColor::None; row.len()];
    let mut last_content = None;
    let mut has_eligible = false;
    for (col, cell) in row.iter().enumerate() {
        if !cell.wide_continuation() && cell.ch != ' ' && cell.ch != '\0' {
            last_content = Some(col);
        }
        if is_eligible(cell) {
            has_eligible = true;
        }
    }
    let Some(last_content) = last_content else {
        return colors;
    };
    if !has_eligible {
        return colors;
    }

    let mut text = String::new();
    let mut eligible: Vec<(u32, u32, usize)> = Vec::new();
    let mut utf16 = 0u32;
    for (col, cell) in row.iter().enumerate().take(last_content + 1) {
        if cell.wide_continuation() {
            continue;
        }
        let ch = if cell.ch == '\0' { ' ' } else { cell.ch };
        let start = utf16;
        text.push(ch);
        utf16 = utf16.saturating_add(ch.len_utf16() as u32);
        if is_eligible(cell) {
            eligible.push((start, utf16, col));
        }
    }
    if eligible.is_empty() {
        return colors;
    }

    let mut cursor = 0usize;
    rsterm_highlight::tokenize_log_line(&text, &mut |token| {
        let Some(kind) = AutoColor::from_token(token.kind) else {
            return true;
        };
        while cursor < eligible.len() && eligible[cursor].1 <= token.start {
            cursor += 1;
        }
        let mut i = cursor;
        while i < eligible.len() && eligible[i].0 < token.end {
            if eligible[i].1 > token.start {
                colors[eligible[i].2] = kind;
            }
            i += 1;
        }
        true
    });
    colors
}

/// Recompute and store the auto-color category for every cell in `row`.
pub(super) fn apply_row_auto_colors(row: &mut [Cell]) {
    let colors = compute_row_auto_colors(row);
    for (cell, color) in row.iter_mut().zip(colors) {
        cell.set_auto_color(color);
    }
}

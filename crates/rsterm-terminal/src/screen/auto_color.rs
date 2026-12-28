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
    !cell.wide_continuation
        && cell.fg == Color::Default
        && !cell.reverse
        && cell.ch != ' '
        && cell.ch != '\0'
}

/// Recompute and store the auto-color category for every cell in `row`.
pub(super) fn apply_row_auto_colors(row: &mut [Cell]) {
    for cell in row.iter_mut() {
        cell.auto_color = AutoColor::None;
    }

    let mut last_content = None;
    let mut has_eligible = false;
    for (col, cell) in row.iter().enumerate() {
        if !cell.wide_continuation && cell.ch != ' ' && cell.ch != '\0' {
            last_content = Some(col);
        }
        if is_eligible(cell) {
            has_eligible = true;
        }
    }
    let Some(last_content) = last_content else {
        return;
    };
    if !has_eligible {
        return;
    }

    let mut text = String::new();
    let mut eligible: Vec<(u32, u32, usize)> = Vec::new();
    let mut utf16 = 0u32;
    for (col, cell) in row.iter().enumerate().take(last_content + 1) {
        if cell.wide_continuation {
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
        return;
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
                row[eligible[i].2].auto_color = kind;
            }
            i += 1;
        }
        true
    });
}

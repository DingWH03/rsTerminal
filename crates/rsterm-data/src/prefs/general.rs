//! General preferences (language, input mode).

use serde::{Deserialize, Serialize};

use rsterm_config::Language;

use super::input_mode::{InputInteractionMode, default_input_mode};

/// Last used way to open text files from the file managers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum TextOpenMode {
    #[default]
    Internal,
    External,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GeneralPrefs {
    #[serde(default)]
    pub language: Language,
    #[serde(default = "default_input_mode")]
    pub input_mode: InputInteractionMode,
    /// Monitor remote files open in the built-in text editor for external changes.
    #[serde(default = "default_true")]
    pub monitor_remote_files: bool,
    /// Check GitHub for a newer stable release on startup (opt-in).
    #[serde(default)]
    pub check_updates: bool,
    /// Whether the user has answered the first-run update-check prompt.
    #[serde(default)]
    pub update_check_prompted: bool,
    /// Remembered file open target (internal editor or system default app).
    #[serde(default)]
    pub text_open_mode: TextOpenMode,
    /// Built-in editor text size in logical pixels.
    #[serde(default = "default_editor_font_size")]
    pub editor_font_size: f32,
    /// Whether the editor search sidebar is visible.
    #[serde(default)]
    pub editor_show_search: bool,
    /// Whether long lines wrap inside the built-in editor viewport.
    #[serde(default)]
    pub editor_word_wrap: bool,
    /// Width of the built-in editor search sidebar in logical pixels.
    #[serde(default = "default_editor_search_width")]
    pub editor_search_width: f32,
    /// Automatically apply text-editor rule colors to terminal cells that do
    /// not have an explicit ANSI foreground color.
    #[serde(default = "default_true")]
    pub terminal_auto_highlight: bool,
    /// Ask for confirmation before an application writes to the system
    /// clipboard (OSC 52).
    #[serde(default = "default_true")]
    pub terminal_confirm_copy: bool,
    /// Ask for confirmation before pasting multiple lines into a terminal.
    #[serde(default = "default_true")]
    pub terminal_confirm_paste: bool,
}

fn default_editor_font_size() -> f32 {
    12.0
}

fn default_editor_search_width() -> f32 {
    246.0
}

fn default_true() -> bool {
    true
}

impl Default for GeneralPrefs {
    fn default() -> Self {
        Self {
            language: Language::default(),
            input_mode: default_input_mode(),
            monitor_remote_files: true,
            check_updates: false,
            update_check_prompted: false,
            text_open_mode: TextOpenMode::Internal,
            editor_font_size: default_editor_font_size(),
            editor_show_search: false,
            editor_word_wrap: false,
            editor_search_width: default_editor_search_width(),
            terminal_auto_highlight: true,
            terminal_confirm_copy: true,
            terminal_confirm_paste: true,
        }
    }
}

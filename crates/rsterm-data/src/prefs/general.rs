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
    /// Remembered file open target (internal editor or system default app).
    #[serde(default)]
    pub text_open_mode: TextOpenMode,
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
            text_open_mode: TextOpenMode::Internal,
        }
    }
}

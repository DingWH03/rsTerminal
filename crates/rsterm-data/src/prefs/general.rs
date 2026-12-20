//! General preferences (language, input mode).

use serde::{Deserialize, Serialize};

use rsterm_config::Language;

use super::input_mode::{InputInteractionMode, default_input_mode};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GeneralPrefs {
    #[serde(default)]
    pub language: Language,
    #[serde(default = "default_input_mode")]
    pub input_mode: InputInteractionMode,
    /// Monitor remote files open in the built-in text editor for external changes.
    #[serde(default = "default_true")]
    pub monitor_remote_files: bool,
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
        }
    }
}

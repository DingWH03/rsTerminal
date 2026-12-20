//! User overrides for keyboard shortcuts.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ShortcutPrefs {
    /// action id -> chord string. An empty chord disables the action.
    #[serde(default)]
    pub overrides: BTreeMap<String, String>,
}

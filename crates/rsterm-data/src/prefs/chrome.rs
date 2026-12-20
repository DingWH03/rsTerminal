//! Shell chrome preferences (sidebar width, default local connection).

use serde::{Deserialize, Serialize};

fn default_terminal_status_bar() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChromePrefs {
    #[serde(default)]
    pub function_pane_width: Option<f32>,
    #[serde(default)]
    pub default_local_connection_id: Option<String>,
    /// Show the slim one-line host metrics bar under terminal sessions.
    #[serde(default = "default_terminal_status_bar")]
    pub terminal_status_bar: bool,
}

impl Default for ChromePrefs {
    fn default() -> Self {
        Self {
            function_pane_width: None,
            default_local_connection_id: None,
            terminal_status_bar: true,
        }
    }
}

//! Lightweight application preferences (JSON).
//!
//! Terminal profiles, connections, and auth users live in SQLite — see [`super::persist`].

mod appearance;
mod chrome;
mod file_manager;
mod general;
mod input_mode;
pub(crate) mod io;
mod shortcuts;
mod ui_state;

pub use appearance::AppearancePrefs;
pub use chrome::ChromePrefs;
pub use file_manager::{
    FileManagerPrefs, PrefsFileDragMode, PrefsFilePaneLayout, PrefsFileViewMode,
};
pub use general::{GeneralPrefs, TextOpenMode};
pub use input_mode::{InputInteractionMode, default_input_mode};
pub use shortcuts::ShortcutPrefs;
pub use ui_state::{FileManagerUiState, UiStatePrefs};

use serde::ser::SerializeStruct;
use serde::{Deserialize, Deserializer, Serialize, Serializer};

/// Shell-level preferences persisted to `prefs.json`.
#[derive(Debug, Clone, Default)]
pub struct Prefs {
    pub general: GeneralPrefs,
    pub appearance: AppearancePrefs,
    pub chrome: ChromePrefs,
    pub file_manager: FileManagerPrefs,
    /// Silent persistence (no Settings UI): column widths, etc.
    pub ui_state: UiStatePrefs,
    pub shortcuts: ShortcutPrefs,
}

impl Prefs {
    pub fn language(&self) -> rsterm_config::Language {
        self.general.language
    }

    pub fn ui_theme(&self) -> rsterm_config::UiTheme {
        self.appearance.ui_theme
    }

    pub fn pane_accent_colors(&self) -> &Vec<[u8; 3]> {
        &self.appearance.pane_accent_colors
    }

    pub fn pane_accent_colors_mut(&mut self) -> &mut Vec<[u8; 3]> {
        &mut self.appearance.pane_accent_colors
    }
}

impl Serialize for Prefs {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut state = serializer.serialize_struct("Prefs", 6)?;
        state.serialize_field("general", &self.general)?;
        state.serialize_field("appearance", &self.appearance)?;
        state.serialize_field("chrome", &self.chrome)?;
        state.serialize_field("file_manager", &self.file_manager)?;
        state.serialize_field("ui_state", &self.ui_state)?;
        state.serialize_field("shortcuts", &self.shortcuts)?;
        state.end()
    }
}

impl<'de> Deserialize<'de> for Prefs {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default)]
            general: Option<GeneralPrefs>,
            #[serde(default)]
            language: Option<rsterm_config::Language>,
            #[serde(default)]
            appearance: AppearancePrefs,
            #[serde(default)]
            chrome: Option<ChromePrefs>,
            #[serde(default)]
            function_pane_width: Option<f32>,
            #[serde(default)]
            default_local_connection_id: Option<String>,
            #[serde(default)]
            file_manager: FileManagerPrefs,
            #[serde(default)]
            ui_state: UiStatePrefs,
            #[serde(default)]
            shortcuts: ShortcutPrefs,
        }

        let raw = Raw::deserialize(deserializer)?;
        let general = raw.general.unwrap_or_else(|| GeneralPrefs {
            language: raw.language.unwrap_or_default(),
            input_mode: default_input_mode(),
            monitor_remote_files: true,
            check_updates: false,
            update_check_prompted: false,
            text_open_mode: TextOpenMode::Internal,
            editor_font_size: 12.0,
            editor_show_search: false,
            editor_word_wrap: false,
            editor_search_width: 246.0,
            terminal_auto_highlight: true,
            terminal_confirm_copy: true,
            terminal_confirm_paste: true,
        });
        let chrome = raw.chrome.unwrap_or(ChromePrefs {
            function_pane_width: raw.function_pane_width,
            default_local_connection_id: raw.default_local_connection_id,
            terminal_status_bar: true,
        });
        Ok(Self {
            general,
            appearance: raw.appearance,
            chrome,
            file_manager: raw.file_manager,
            ui_state: raw.ui_state,
            shortcuts: raw.shortcuts,
        })
    }
}

pub fn load_prefs() -> Prefs {
    io::load_prefs()
}

pub fn save_prefs(prefs: &Prefs) {
    io::save_prefs(prefs)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn terminal_status_bar_defaults_to_enabled() {
        let legacy: Prefs = serde_json::from_str("{}").unwrap();
        assert!(legacy.chrome.terminal_status_bar);
        let mut prefs = Prefs::default();
        assert!(prefs.chrome.terminal_status_bar);
        prefs.chrome.terminal_status_bar = false;
        let json = serde_json::to_string(&prefs).unwrap();
        let parsed: Prefs = serde_json::from_str(&json).unwrap();
        assert!(!parsed.chrome.terminal_status_bar);
    }

    #[test]
    fn drag_mode_defaults_to_copy_and_roundtrips() {
        let legacy: Prefs = serde_json::from_str("{}").unwrap();
        assert_eq!(legacy.file_manager.drag_mode, PrefsFileDragMode::Copy);

        let mut prefs = Prefs::default();
        prefs.file_manager.drag_mode = PrefsFileDragMode::Move;
        let json = serde_json::to_string(&prefs).unwrap();
        assert!(json.contains("\"drag_mode\":\"move\""));
        let parsed: Prefs = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed.file_manager.drag_mode, PrefsFileDragMode::Move);
    }

    #[test]
    fn shortcut_overrides_serialize_roundtrip() {
        let mut prefs = Prefs::default();
        prefs
            .shortcuts
            .overrides
            .insert("terminal.copy".into(), "Alt+C".into());
        prefs
            .shortcuts
            .overrides
            .insert("files.delete".into(), String::new());
        let json = serde_json::to_string(&prefs).unwrap();
        let parsed: Prefs = serde_json::from_str(&json).unwrap();
        assert_eq!(
            parsed
                .shortcuts
                .overrides
                .get("terminal.copy")
                .map(String::as_str),
            Some("Alt+C")
        );
        assert_eq!(
            parsed
                .shortcuts
                .overrides
                .get("files.delete")
                .map(String::as_str),
            Some("")
        );
    }

    #[test]
    fn check_updates_defaults_to_opt_in_and_roundtrips() {
        let legacy: Prefs = serde_json::from_str("{}").unwrap();
        assert!(!legacy.general.check_updates);
        assert!(!legacy.general.update_check_prompted);
        let mut prefs = Prefs::default();
        assert!(!prefs.general.check_updates);
        assert!(!prefs.general.update_check_prompted);
        prefs.general.check_updates = true;
        prefs.general.update_check_prompted = true;
        let json = serde_json::to_string(&prefs).unwrap();
        assert!(json.contains("\"check_updates\":true"));
        assert!(json.contains("\"update_check_prompted\":true"));
        let parsed: Prefs = serde_json::from_str(&json).unwrap();
        assert!(parsed.general.check_updates);
        assert!(parsed.general.update_check_prompted);
    }

    #[test]
    fn legacy_prefs_without_prompt_flag_keep_saved_check_choice() {
        let legacy: Prefs =
            serde_json::from_str(r#"{"general":{"check_updates":true,"language":"en"}}"#).unwrap();
        assert!(legacy.general.check_updates);
        assert!(!legacy.general.update_check_prompted);
    }

    #[test]
    fn terminal_auto_highlight_defaults_to_enabled_and_roundtrips() {
        let legacy: Prefs = serde_json::from_str("{}").unwrap();
        assert!(legacy.general.terminal_auto_highlight);
        let mut prefs = Prefs::default();
        assert!(prefs.general.terminal_auto_highlight);
        prefs.general.terminal_auto_highlight = false;
        let json = serde_json::to_string(&prefs).unwrap();
        assert!(json.contains("\"terminal_auto_highlight\":false"));
        let parsed: Prefs = serde_json::from_str(&json).unwrap();
        assert!(!parsed.general.terminal_auto_highlight);
    }

    #[test]
    fn terminal_confirm_copy_and_paste_default_to_enabled_and_roundtrip() {
        let legacy: Prefs = serde_json::from_str("{}").unwrap();
        assert!(legacy.general.terminal_confirm_copy);
        assert!(legacy.general.terminal_confirm_paste);

        let mut prefs = Prefs::default();
        assert!(prefs.general.terminal_confirm_copy);
        assert!(prefs.general.terminal_confirm_paste);
        prefs.general.terminal_confirm_copy = false;
        prefs.general.terminal_confirm_paste = false;
        let json = serde_json::to_string(&prefs).unwrap();
        assert!(json.contains("\"terminal_confirm_copy\":false"));
        assert!(json.contains("\"terminal_confirm_paste\":false"));
        let parsed: Prefs = serde_json::from_str(&json).unwrap();
        assert!(!parsed.general.terminal_confirm_copy);
        assert!(!parsed.general.terminal_confirm_paste);
    }

    #[test]
    fn monitor_remote_files_defaults_to_enabled_and_roundtrips() {
        let legacy: Prefs = serde_json::from_str("{}").unwrap();
        assert!(legacy.general.monitor_remote_files);
        let mut prefs = Prefs::default();
        assert!(prefs.general.monitor_remote_files);
        prefs.general.monitor_remote_files = false;
        let json = serde_json::to_string(&prefs).unwrap();
        assert!(json.contains("\"monitor_remote_files\":false"));
        let parsed: Prefs = serde_json::from_str(&json).unwrap();
        assert!(!parsed.general.monitor_remote_files);
    }
}

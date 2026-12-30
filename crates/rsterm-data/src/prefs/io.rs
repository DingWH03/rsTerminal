//! Prefs JSON load/save (`prefs.json`), with legacy `settings.json` migration.

use serde::Deserialize;
use std::collections::HashMap;

use super::{
    AppearancePrefs, ChromePrefs, FileManagerPrefs, GeneralPrefs, Prefs, ShortcutPrefs,
    UiStatePrefs, default_input_mode,
};
use crate::paths::config_dir;
use crate::persist::db_security::write_atomic;
use crate::persist::types::LegacyProfileJson;
use rsterm_config::{Language, UiTheme};

fn prefs_path() -> Option<std::path::PathBuf> {
    config_dir().map(|p| p.join("prefs.json"))
}

fn legacy_settings_path() -> Option<std::path::PathBuf> {
    config_dir().map(|p| p.join("settings.json"))
}

/// Legacy `settings.json` shape (profiles + shell prefs).
#[derive(Debug, Clone, Deserialize)]
pub struct LegacyAppSettings {
    #[serde(default)]
    pub profiles: Vec<LegacyProfileJson>,
    #[serde(default)]
    pub default_profile_name: String,
    #[serde(default)]
    pub ssh_env_vars: HashMap<String, String>,
    #[serde(default)]
    pub default_local_connection_id: Option<String>,
    #[serde(default)]
    pub language: Language,
    #[serde(default)]
    pub ui_theme: UiTheme,
    #[serde(default)]
    pub function_pane_width: Option<f32>,
    #[serde(default)]
    pub pane_accent_colors: Vec<[u8; 3]>,
}

fn quarantine_corrupt_prefs(path: &std::path::Path) {
    if !path.is_file() {
        return;
    }
    let parent = path.parent().unwrap_or_else(|| std::path::Path::new(""));
    let backup = parent.join(format!(
        "prefs.json.corrupt-{}",
        uuid::Uuid::new_v4().simple()
    ));
    if let Err(error) = std::fs::copy(path, &backup) {
        log::warn!(
            "failed to back up corrupt preferences {} to {}: {error}",
            path.display(),
            backup.display()
        );
    } else {
        log::warn!(
            "backed up corrupt preferences {} to {}",
            path.display(),
            backup.display()
        );
    }
}

pub(crate) fn load_prefs() -> Prefs {
    if let Some(path) = prefs_path()
        && path.exists()
    {
        match std::fs::read_to_string(&path) {
            Ok(data) => match serde_json::from_str(&data) {
                Ok(prefs) => return prefs,
                Err(error) => {
                    log::warn!("failed to parse {}: {error}", path.display());
                    quarantine_corrupt_prefs(&path);
                }
            },
            Err(error) => {
                log::warn!("failed to read {}: {error}", path.display());
                quarantine_corrupt_prefs(&path);
            }
        }
    }

    if let Some(legacy) = load_legacy_settings() {
        let prefs = Prefs {
            general: GeneralPrefs {
                language: legacy.language,
                input_mode: default_input_mode(),
                monitor_remote_files: true,
                check_updates: false,
                update_check_prompted: false,
                text_open_mode: Default::default(),
                editor_font_size: 12.0,
                editor_show_search: false,
                editor_word_wrap: false,
                editor_search_width: 246.0,
                terminal_auto_highlight: true,
                terminal_confirm_copy: true,
                terminal_confirm_paste: true,
            },
            appearance: AppearancePrefs {
                ui_theme: legacy.ui_theme,
                pane_accent_colors: legacy.pane_accent_colors,
            },
            chrome: ChromePrefs {
                function_pane_width: legacy.function_pane_width,
                default_local_connection_id: legacy.default_local_connection_id,
                terminal_status_bar: true,
            },
            file_manager: FileManagerPrefs::default(),
            ui_state: UiStatePrefs::default(),
            shortcuts: ShortcutPrefs::default(),
        };
        save_prefs(&prefs);
        return prefs;
    }

    Prefs::default()
}

fn write_prefs_file(path: &std::path::Path, prefs: &Prefs) -> Result<(), String> {
    let data = serde_json::to_vec_pretty(prefs).map_err(|e| e.to_string())?;
    write_atomic(path, &data, false)
}

pub(crate) fn save_prefs(prefs: &Prefs) {
    let Some(path) = prefs_path() else {
        return;
    };
    if let Err(error) = write_prefs_file(&path, prefs) {
        log::warn!("failed to write {}: {error}", path.display());
    }
}

pub fn load_legacy_settings() -> Option<LegacyAppSettings> {
    let path = legacy_settings_path()?;
    if !path.exists() {
        return None;
    }
    let data = std::fs::read_to_string(&path).ok()?;
    serde_json::from_str(&data).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prefs_file_write_is_atomic_and_leaves_no_temp_files() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-prefs-io-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("prefs.json");
        let mut prefs = Prefs::default();
        prefs.general.check_updates = false;
        write_prefs_file(&path, &prefs).unwrap();
        let first = std::fs::read_to_string(&path).unwrap();
        assert!(first.contains("check_updates"));

        prefs.general.check_updates = true;
        write_prefs_file(&path, &prefs).unwrap();
        let second = std::fs::read_to_string(&path).unwrap();
        assert!(second.contains("check_updates"));
        let leftovers: Vec<_> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .filter(|name| name != "prefs.json")
            .collect();
        assert!(leftovers.is_empty(), "leftover temp files: {leftovers:?}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn corrupt_prefs_are_quarantined_before_fallback() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-prefs-corrupt-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("prefs.json");
        std::fs::write(&path, b"{not json").unwrap();
        quarantine_corrupt_prefs(&path);
        let entries: Vec<_> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        assert!(
            entries
                .iter()
                .any(|name| name.starts_with("prefs.json.corrupt-"))
        );
        assert!(entries.iter().any(|name| name == "prefs.json"));
        let _ = std::fs::remove_dir_all(&dir);
    }
}

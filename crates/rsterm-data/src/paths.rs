//! Shared config directory for prefs.json and app.db.

use std::path::{Path, PathBuf};

use directories::ProjectDirs;

#[cfg(target_os = "android")]
static ANDROID_BASE_DIR: std::sync::OnceLock<PathBuf> = std::sync::OnceLock::new();
static CONFIG_DIR_SUFFIX: std::sync::OnceLock<String> = std::sync::OnceLock::new();

/// Append a permanent suffix to the configuration directory name.
///
/// Used by the headless Web server so its database, preferences and logs live
/// beside, rather than inside, the desktop application's config directory.
pub fn set_config_dir_suffix(suffix: &str) {
    if !suffix.is_empty() {
        let _ = CONFIG_DIR_SUFFIX.set(suffix.to_string());
    }
}

fn apply_config_dir_suffix(mut path: PathBuf, suffix: &str) -> PathBuf {
    if suffix.is_empty() {
        return path;
    }
    if let Some(name) = path.file_name().map(|name| {
        let mut name = name.to_os_string();
        name.push(suffix);
        name
    }) {
        path.set_file_name(name);
    }
    path
}

/// Create/verify the private application config directory. On Unix the
/// directory itself is tightened to 0700 so database/key/IPC endpoint files are
/// not merely protected by individual file modes.
pub fn ensure_private_dir(dir: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dir)
        .map_err(|e| format!("Failed to create config directory {}: {e}", dir.display()))?;
    let meta = std::fs::symlink_metadata(dir)
        .map_err(|e| format!("Failed to inspect config directory {}: {e}", dir.display()))?;
    if !meta.is_dir() {
        return Err(format!("Config path is not a directory: {}", dir.display()));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = meta.permissions().mode() & 0o777;
        if mode != 0o700 {
            std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
                .map_err(|e| format!("Failed to secure config directory {}: {e}", dir.display()))?;
        }
    }
    Ok(())
}

#[cfg(target_os = "android")]
pub fn init_android_base_dir(path: PathBuf) {
    let _ = ANDROID_BASE_DIR.set(path);
}

pub fn config_dir() -> Option<PathBuf> {
    let base = {
        #[cfg(target_os = "android")]
        {
            if let Some(dir) = ANDROID_BASE_DIR.get() {
                dir.join("config")
            } else {
                ProjectDirs::from("io", "rsTerminal", "rsTerminal")
                    .map(|d| d.config_dir().to_path_buf())?
            }
        }
        #[cfg(not(target_os = "android"))]
        {
            ProjectDirs::from("io", "rsTerminal", "rsTerminal")
                .map(|d| d.config_dir().to_path_buf())?
        }
    };
    let suffix = CONFIG_DIR_SUFFIX
        .get()
        .map(String::as_str)
        .unwrap_or_default();
    Some(apply_config_dir_suffix(base, suffix))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn config_dir_suffix_only_changes_directory_name() {
        let base = PathBuf::from("/tmp/xdg/rsterminal");
        assert_eq!(
            apply_config_dir_suffix(base.clone(), "-server"),
            PathBuf::from("/tmp/xdg/rsterminal-server")
        );
        assert_eq!(
            apply_config_dir_suffix(base, ""),
            PathBuf::from("/tmp/xdg/rsterminal")
        );
    }
}

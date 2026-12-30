//! Shared config directory for prefs.json and app.db.

use std::path::{Path, PathBuf};

use directories::ProjectDirs;

#[cfg(target_os = "android")]
static ANDROID_BASE_DIR: std::sync::OnceLock<PathBuf> = std::sync::OnceLock::new();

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
    #[cfg(target_os = "android")]
    {
        if let Some(dir) = ANDROID_BASE_DIR.get() {
            return Some(dir.join("config"));
        }
    }
    ProjectDirs::from("io", "rsTerminal", "rsTerminal").map(|d| d.config_dir().to_path_buf())
}

//! Filesystem abstractions shared by local and remote file managers.
//!
//! - [`local`] — local directory listing, metadata and copy helpers.
//! - [`sftp`] — SFTP client operations used by remote sessions.
//! - [`entry_info`] — permission/owner/path-size metadata queries and edits.
//! - [`transfer_progress`] — lightweight byte-progress snapshots for transfers.
//!
//! Entries are exposed through [`FileEntry`] and [`entry_info::EntryInfo`] so
//! UI layers do not depend on `std::fs` or SFTP details directly.

pub mod entry_info;
pub mod local;
pub mod sftp;
pub mod transfer_progress;

pub use transfer_progress::{ByteProgress, TransferSnapshot};

use std::path::{Path, PathBuf};
use std::time::SystemTime;

#[derive(Debug, Clone)]
pub struct FileEntry {
    pub name: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    pub modified: Option<SystemTime>,
    /// Symbolic Unix permissions (e.g. `rwxr-xr-x`); `None` on non-Unix.
    pub permissions: Option<String>,
    /// Owner display name (or numeric UID); `None` on non-Unix.
    pub owner: Option<String>,
    /// Group display name (or numeric GID); `None` on non-Unix.
    pub group: Option<String>,
}

impl FileEntry {
    pub fn sort_key(&self) -> (u8, String) {
        (if self.is_dir { 0 } else { 1 }, self.name.to_lowercase())
    }
}

pub fn home_dir() -> PathBuf {
    #[cfg(target_os = "android")]
    {
        return android_external_home();
    }
    #[cfg(not(target_os = "android"))]
    {
        directories::UserDirs::new()
            .map(|u| u.home_dir().to_path_buf())
            .unwrap_or_else(|| PathBuf::from("/"))
    }
}

/// Primary shared storage root on Android (needs storage / all-files permission).
#[cfg(target_os = "android")]
fn android_external_home() -> PathBuf {
    for candidate in ["/storage/emulated/0", "/sdcard", "/storage/self/primary"] {
        let p = PathBuf::from(candidate);
        if p.is_dir() {
            return p;
        }
    }
    PathBuf::from("/storage/emulated/0")
}

pub fn normalize_local_path(path: &Path) -> PathBuf {
    path.canonicalize().unwrap_or_else(|_| path.to_path_buf())
}

/// Validate a user-supplied path relative to a pane or directory.
///
/// Rejects empty paths, NUL bytes, absolute paths, and `.` / `..` components
/// so remote/UI callers cannot escape the current directory through entry
/// names. Symlink resolution remains an explicit filesystem policy.
fn validate_component(component: &str) -> Result<(), String> {
    if component
        .chars()
        .any(|ch| ch == ':' || ch <= '\u{1f}' || ch == '\u{7f}')
    {
        return Err("Path component contains invalid character".into());
    }
    if component.ends_with(' ') || component.ends_with('.') {
        return Err("Path component cannot end with a space or dot".into());
    }
    let stem = component
        .split('.')
        .next()
        .unwrap_or(component)
        .trim_end()
        .to_ascii_uppercase();
    let reserved = matches!(
        stem.as_str(),
        "CON"
            | "PRN"
            | "AUX"
            | "NUL"
            | "CLOCK$"
            | "COM1"
            | "COM2"
            | "COM3"
            | "COM4"
            | "COM5"
            | "COM6"
            | "COM7"
            | "COM8"
            | "COM9"
            | "LPT1"
            | "LPT2"
            | "LPT3"
            | "LPT4"
            | "LPT5"
            | "LPT6"
            | "LPT7"
            | "LPT8"
            | "LPT9"
    );
    if reserved {
        return Err("Reserved device name is not allowed".into());
    }
    Ok(())
}

pub fn validate_relative_path(path: &str) -> Result<&str, String> {
    if path.is_empty() {
        return Err("Path cannot be empty".into());
    }
    if path.contains('\0') {
        return Err("Path contains invalid character".into());
    }
    if path.starts_with('/') || path.starts_with('\\') || path.starts_with(':') {
        return Err("Absolute path is not allowed".into());
    }
    if Path::new(path).is_absolute() {
        return Err("Absolute path is not allowed".into());
    }
    let mut has_component = false;
    for component in path.split(['/', '\\']) {
        if component.is_empty() {
            continue;
        }
        if component == "." || component == ".." {
            return Err("Path traversal is not allowed".into());
        }
        validate_component(component)?;
        has_component = true;
    }
    if !has_component {
        return Err("Path cannot be empty".into());
    }
    Ok(path)
}

/// Validate a single entry name in one directory (no separators or traversal).
pub fn validate_entry_name(name: &str) -> Result<&str, String> {
    let name = validate_relative_path(name)?;
    if name.contains('/') || name.contains('\\') {
        return Err("Invalid name".into());
    }
    Ok(name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_relative_paths_and_entry_names() {
        assert!(validate_relative_path("dir/file.txt").is_ok());
        assert!(validate_relative_path("../secret").is_err());
        assert!(validate_relative_path("a/../b").is_err());
        assert!(validate_relative_path("/etc/passwd").is_err());
        assert!(validate_relative_path("a\0b").is_err());
        assert!(validate_relative_path("").is_err());
        assert!(validate_entry_name("file.txt").is_ok());
        assert!(validate_entry_name("dir/file.txt").is_err());
        assert!(validate_entry_name("..").is_err());
        assert!(validate_entry_name("name\0").is_err());
        assert!(validate_entry_name("CON").is_err());
        assert!(validate_entry_name("con.txt").is_err());
        assert!(validate_entry_name("file:stream").is_err());
        assert!(validate_entry_name("trailing.").is_err());
        assert!(validate_entry_name("trailing ").is_err());
        assert!(validate_relative_path("C:relative/path").is_err());
        assert!(validate_relative_path("dir/ok/file.txt").is_ok());
    }
}

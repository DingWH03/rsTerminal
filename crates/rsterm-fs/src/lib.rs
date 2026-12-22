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

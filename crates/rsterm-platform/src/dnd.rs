//! Filesystem helpers shared by the Flutter drag-and-drop layer.

use std::path::{Path, PathBuf};

/// Join a dropped file name onto a destination directory.
pub fn dest_path(dir: &Path, source: &Path) -> PathBuf {
    let name = source
        .file_name()
        .map(|n| n.to_os_string())
        .unwrap_or_else(|| std::ffi::OsString::from("dropped"));
    dir.join(name)
}

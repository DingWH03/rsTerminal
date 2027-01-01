//! Process-level single-instance guard for the main application window.
//!
//! The lock is independent from the database writer lock so detached editor
//! processes and headless servers keep their existing coordination semantics,
//! while a second main application launch is rejected before database/UI setup.

use std::fs::{File, OpenOptions};
use std::path::{Path, PathBuf};

/// Lock file held by the primary desktop/mobile application process.
pub const APP_INSTANCE_LOCK_FILE: &str = "app.instance.lock";
/// User-facing message used when another primary instance owns the lock.
pub const APP_ALREADY_RUNNING_MESSAGE: &str =
    "RsTerminal is already running / RsTerminal 已在运行中";

/// Exclusive process-lifetime lock file for the primary application instance.
pub struct InstanceLock {
    _file: File,
    path: PathBuf,
}

impl InstanceLock {
    /// Acquire the primary-instance lock inside `dir`.
    ///
    /// The lock is released when this value is dropped or the process exits.
    pub fn acquire(dir: &Path) -> Result<Self, String> {
        crate::paths::ensure_private_dir(dir)?;
        let path = dir.join(APP_INSTANCE_LOCK_FILE);
        let file = OpenOptions::new()
            .create(true)
            .truncate(false)
            .read(true)
            .write(true)
            .open(&path)
            .map_err(|e| format!("Failed to open instance lock {}: {e}", path.display()))?;
        file.try_lock()
            .map_err(|_| format!("{APP_ALREADY_RUNNING_MESSAGE} ({})", path.display()))?;
        Ok(Self { _file: file, path })
    }

    pub fn path(&self) -> &Path {
        &self.path
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn second_instance_lock_is_rejected_and_released_after_drop() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-instance-lock-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let first = InstanceLock::acquire(&dir).expect("first instance lock");
        assert_eq!(first.path().file_name().unwrap(), APP_INSTANCE_LOCK_FILE);
        let Err(second) = InstanceLock::acquire(&dir) else {
            panic!("second instance lock unexpectedly succeeded");
        };
        assert!(
            second.contains("already running"),
            "unexpected error: {second}"
        );
        drop(first);
        let third = InstanceLock::acquire(&dir).expect("lock released after drop");
        drop(third);
        let _ = std::fs::remove_dir_all(&dir);
    }
}

//! External-change polling state for files opened in the built-in editor.

use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use rsterm_fs::sftp::SftpClient;

use crate::text::{local_file_meta, remote_file_meta};

trait LockRecover<T> {
    fn lock_recover(&self) -> MutexGuard<'_, T>;
}

impl<T> LockRecover<T> for Mutex<T> {
    fn lock_recover(&self) -> MutexGuard<'_, T> {
        self.lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }
}

/// Bound concurrent background metadata checks so many open documents cannot
/// spawn an unbounded number of blocking SFTP/local filesystem threads.
const MAX_CONCURRENT_MONITOR_CHECKS: usize = 8;
static ACTIVE_MONITOR_CHECKS: AtomicUsize = AtomicUsize::new(0);

struct CheckSlot;

impl CheckSlot {
    fn try_acquire() -> Option<Self> {
        let mut current = ACTIVE_MONITOR_CHECKS.load(Ordering::Acquire);
        loop {
            if current >= MAX_CONCURRENT_MONITOR_CHECKS {
                return None;
            }
            match ACTIVE_MONITOR_CHECKS.compare_exchange_weak(
                current,
                current + 1,
                Ordering::AcqRel,
                Ordering::Acquire,
            ) {
                Ok(_) => return Some(Self),
                Err(actual) => current = actual,
            }
        }
    }
}

impl Drop for CheckSlot {
    fn drop(&mut self) {
        ACTIVE_MONITOR_CHECKS.fetch_sub(1, Ordering::AcqRel);
    }
}

pub struct EditMonitor {
    pub source_key: String,
    pub session_id: String,
    pub name: String,
    pub path: String,
    pub remote: bool,
    pub client: Option<Arc<SftpClient>>,
    pub last_check: Option<Instant>,
    pub checking: bool,
    pub observed_sig: Option<(u64, String)>,
    pub pending_event: Option<String>,
    pub missing: bool,
    pub muted: bool,
}

/// Transport-neutral edit event; adapters map this to their own DTO.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EditMonitorEvent {
    pub session_id: String,
    pub edit_id: String,
    pub name: String,
    pub kind: String,
}

pub fn apply_monitor_result(
    monitor: &mut EditMonitor,
    result: Result<(u64, String), String>,
    remote: bool,
) {
    match result {
        Ok((size, modified)) => {
            let was_missing = monitor.missing;
            monitor.missing = false;
            let sig = (size, modified);
            if monitor.observed_sig.as_ref() != Some(&sig) {
                if monitor.observed_sig.is_some() || was_missing {
                    monitor.pending_event = Some("modified".into());
                }
                monitor.observed_sig = Some(sig);
            }
        }
        Err(e) => {
            let missing = !remote || {
                let lower = e.to_ascii_lowercase();
                lower.contains("no such file")
                    || lower.contains("not found")
                    || lower.contains("does not exist")
            };
            if missing && !monitor.missing {
                monitor.missing = true;
                monitor.observed_sig = None;
                monitor.pending_event = Some("deleted".into());
            }
        }
    }
}

/// Poll only registered edit monitors instead of locking every live session
/// whenever any monitor exists.
pub fn poll_text_edit_monitors(
    monitors: &Mutex<HashMap<String, Arc<Mutex<EditMonitor>>>>,
    monitor_remote: bool,
) -> Vec<EditMonitorEvent> {
    let entries: Vec<(String, Arc<Mutex<EditMonitor>>)> = {
        let monitors = monitors.lock_recover();
        if monitors.is_empty() {
            return Vec::new();
        }
        monitors
            .iter()
            .map(|(id, monitor)| (id.clone(), Arc::clone(monitor)))
            .collect()
    };
    let mut events = Vec::new();
    for (edit_id, monitor) in entries {
        let (session_id, name, path, remote, client, check_slot) = {
            let mut m = monitor.lock_recover();
            if m.muted {
                continue;
            }
            if m.remote && !monitor_remote {
                m.pending_event = None;
                continue;
            }
            if let Some(kind) = m.pending_event.take() {
                events.push(EditMonitorEvent {
                    session_id: m.session_id.clone(),
                    edit_id,
                    name: m.name.clone(),
                    kind,
                });
                continue;
            }
            if m.checking {
                continue;
            }
            if m.remote && m.client.is_none() {
                continue;
            }
            let interval = if m.remote {
                Duration::from_millis(1800)
            } else {
                Duration::from_millis(900)
            };
            if m.last_check.is_some_and(|t| t.elapsed() < interval) {
                continue;
            }
            let Some(check_slot) = CheckSlot::try_acquire() else {
                continue;
            };
            m.last_check = Some(Instant::now());
            m.checking = true;
            (
                m.session_id.clone(),
                m.name.clone(),
                m.path.clone(),
                m.remote,
                m.client.clone(),
                check_slot,
            )
        };
        let _ = (session_id, name);
        let monitor = Arc::clone(&monitor);
        std::thread::spawn(move || {
            let _slot = check_slot;
            let result = if remote {
                match client {
                    Some(client) => remote_file_meta(&client, &path),
                    None => Err("SFTP client unavailable".into()),
                }
            } else {
                local_file_meta(Path::new(&path))
            };
            let mut m = monitor.lock_recover();
            m.checking = false;
            apply_monitor_result(&mut m, result, remote);
        });
    }
    events
}

#[cfg(test)]
mod tests {
    use super::*;

    fn wait_until(mut condition: impl FnMut() -> bool) {
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if condition() {
                return;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        panic!("condition was not met before timeout");
    }

    #[test]
    fn local_monitor_checks_run_in_background_and_report_changes() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-edit-monitor-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("doc.txt");
        std::fs::write(&path, b"one").unwrap();
        let initial = local_file_meta(&path).expect("initial metadata");
        let monitor = Arc::new(Mutex::new(EditMonitor {
            source_key: "local".into(),
            session_id: "s1".into(),
            name: "doc.txt".into(),
            path: path.display().to_string(),
            remote: false,
            client: None,
            last_check: None,
            checking: false,
            observed_sig: Some(initial),
            pending_event: None,
            missing: false,
            muted: false,
        }));
        let monitors = Mutex::new(HashMap::from([(
            "edit-1".to_string(),
            Arc::clone(&monitor),
        )]));

        let events = poll_text_edit_monitors(&monitors, true);
        assert!(events.is_empty());
        assert!(
            monitor.lock_recover().checking,
            "local check should be handed to a background thread without blocking tick"
        );
        wait_until(|| !monitor.lock_recover().checking);
        assert!(poll_text_edit_monitors(&monitors, true).is_empty());

        std::fs::write(&path, b"two changed").unwrap();
        {
            let mut m = monitor.lock_recover();
            m.last_check = None;
        }
        poll_text_edit_monitors(&monitors, true);
        wait_until(|| !monitor.lock_recover().checking);
        let events = poll_text_edit_monitors(&monitors, true);
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].edit_id, "edit-1");
        assert_eq!(events[0].kind, "modified");
        let _ = std::fs::remove_dir_all(dir);
    }
}

//! External-change polling for files opened in the built-in editor.

use super::*;

pub(super) fn apply_monitor_result(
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
pub(super) fn poll_text_edit_monitors(
    monitors: &Mutex<MonitorStore>,
    monitor_remote: bool,
) -> Vec<TextEditEventData> {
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
        let (session_id, name, path, remote, client, spawn_remote, check_local) = {
            let mut m = monitor.lock_recover();
            if m.muted {
                continue;
            }
            if m.remote && !monitor_remote {
                m.pending_event = None;
                continue;
            }
            if let Some(kind) = m.pending_event.take() {
                events.push(TextEditEventData {
                    session_id: m.session_id.clone(),
                    edit_id,
                    name: m.name.clone(),
                    kind,
                    message: None,
                });
                continue;
            }
            if m.checking {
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
            m.last_check = Some(Instant::now());
            let spawn_remote = m.remote && m.client.is_some();
            let check_local = !m.remote;
            if spawn_remote {
                m.checking = true;
            }
            (
                m.session_id.clone(),
                m.name.clone(),
                m.path.clone(),
                m.remote,
                m.client.clone(),
                spawn_remote,
                check_local,
            )
        };
        let _ = (session_id, name);
        if spawn_remote {
            if let Some(client) = client {
                let monitor = Arc::clone(&monitor);
                std::thread::spawn(move || {
                    let result = remote_file_meta(&client, &path);
                    let mut m = monitor.lock_recover();
                    m.checking = false;
                    apply_monitor_result(&mut m, result, true);
                });
            } else if let Ok(mut m) = monitor.lock() {
                m.checking = false;
            }
        } else if check_local {
            let result = local_file_meta(Path::new(&path));
            let mut m = monitor.lock_recover();
            apply_monitor_result(&mut m, result, remote);
        }
    }
    events
}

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

pub(super) fn poll_text_edit_monitors(
    sessions: &[SessionEntry],
    monitors: &mut HashMap<String, Arc<Mutex<EditMonitor>>>,
    monitor_remote: bool,
) -> Vec<TextEditEventData> {
    struct EditSnapshot {
        edit_id: String,
        session_id: String,
        name: String,
        remote: bool,
        path: String,
        client: Option<Arc<SftpClient>>,
    }
    let mut edits = Vec::new();
    for entry in sessions {
        match entry {
            SessionEntry::Files(fm) => {
                for edit in &fm.text_edits {
                    if monitors.contains_key(&edit.id) {
                        edits.push(EditSnapshot {
                            edit_id: edit.id.clone(),
                            session_id: fm.id.clone(),
                            name: edit.name.clone(),
                            remote: edit.remote,
                            path: edit.path.clone(),
                            client: edit.client.clone(),
                        });
                    }
                }
            }
            SessionEntry::Terminal(term) => {
                for edit in &term.core.text_edits {
                    if monitors.contains_key(&edit.id) {
                        edits.push(EditSnapshot {
                            edit_id: edit.id.clone(),
                            session_id: term.core.id.clone(),
                            name: edit.name.clone(),
                            remote: edit.remote,
                            path: edit.path.clone(),
                            client: edit.client.clone(),
                        });
                    }
                }
            }
        }
    }
    let live: HashSet<String> = edits.iter().map(|e| e.edit_id.clone()).collect();
    monitors.retain(|id, _| live.contains(id));
    let mut events = Vec::new();
    for edit in edits {
        let Some(monitor) = monitors.get(&edit.edit_id).cloned() else {
            continue;
        };
        let mut spawn_remote = false;
        let mut check_local = false;
        {
            let mut m = monitor.lock().unwrap();
            if m.muted {
                continue;
            }
            if edit.remote && !monitor_remote {
                m.pending_event = None;
                continue;
            }
            if let Some(kind) = m.pending_event.take() {
                events.push(TextEditEventData {
                    session_id: edit.session_id.clone(),
                    edit_id: edit.edit_id.clone(),
                    name: edit.name.clone(),
                    kind,
                    message: None,
                });
                continue;
            }
            if m.checking {
                continue;
            }
            let interval = if edit.remote {
                Duration::from_millis(1800)
            } else {
                Duration::from_millis(900)
            };
            if m.last_check.is_some_and(|t| t.elapsed() < interval) {
                continue;
            }
            m.last_check = Some(Instant::now());
            if edit.remote {
                m.checking = true;
                spawn_remote = true;
            } else {
                check_local = true;
            }
        }
        if spawn_remote {
            if let Some(client) = edit.client {
                let monitor = monitor.clone();
                let path = edit.path;
                std::thread::spawn(move || {
                    let result = remote_file_meta(&client, &path);
                    let mut m = monitor.lock().unwrap();
                    m.checking = false;
                    apply_monitor_result(&mut m, result, true);
                });
            } else if let Ok(mut m) = monitor.lock() {
                m.checking = false;
            }
        } else if check_local {
            let result = local_file_meta(Path::new(&edit.path));
            let mut m = monitor.lock().unwrap();
            apply_monitor_result(&mut m, result, false);
        }
    }
    events
}

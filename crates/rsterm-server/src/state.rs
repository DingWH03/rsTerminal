//! Projection caches that keep browser polls cheap without duplicating engine
//! ownership. The engine remains the single source of session state; the cache
//! only tracks revisions and recently emitted frames.

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use rust_lib_rsterm::api::engine::Engine;
use rust_lib_rsterm::api::types::{
    FileManagerFrame, MonitorData, SessionFilesData, SessionInfo, TerminalFrame, TextEditEventData,
};

#[derive(Default)]
/// Incremental poll cursor for one browser tab.
pub(crate) struct ClientCursor {
    pub(crate) initialized: bool,
    pub(crate) session_version: u64,
    pub(crate) known_sessions: HashSet<String>,
    pub(crate) frame_revs: HashMap<String, u64>,
    pub(crate) terminal_file_revs: HashMap<String, u64>,
    pub(crate) files_revs: HashMap<String, u64>,
    pub(crate) monitor_revs: HashMap<String, u64>,
    pub(crate) event_seq: u64,
    pub(crate) host_key_prompt_ids: HashSet<String>,
    pub(crate) last_seen: Option<Instant>,
}

/// Server-side projection of the Rust engine consumed by web clients.
#[derive(Default)]
pub(crate) struct WebCache {
    pub(crate) sessions: Vec<SessionInfo>,
    pub(crate) session_version: u64,
    pub(crate) focused: Option<String>,
    pub(crate) frames: HashMap<String, TerminalFrame>,
    pub(crate) terminal_files: HashMap<String, (u64, SessionFilesData)>,
    pub(crate) files_frames: HashMap<String, (u64, FileManagerFrame)>,
    pub(crate) monitors: HashMap<String, (u64, MonitorData)>,
    pub(crate) has_transfers: bool,
    pub(crate) text_events: Vec<(u64, TextEditEventData)>,
    pub(crate) next_event_seq: u64,
    pub(crate) clients: HashMap<String, ClientCursor>,
    /// Bumped whenever any projected data changes; long-poll waiters watch it.
    pub(crate) generation: u64,
}

/// Shared HTTP/RPC server dependencies.
pub(crate) struct ServerContext {
    pub(crate) engine: Arc<Engine>,
    pub(crate) cache: Arc<Mutex<WebCache>>,
    pub(crate) web_dir: PathBuf,
    pub(crate) token: Option<String>,
    pub(crate) host_policy: crate::http::HostPolicy,
    pub(crate) poll_wake: Arc<Condvar>,
}

fn lock_guard<T>(mutex: &Mutex<T>) -> Result<MutexGuard<'_, T>, String> {
    mutex
        .lock()
        .map_err(|_| "web server cache lock poisoned".to_string())
}

pub(crate) fn lock_cache(cache: &Mutex<WebCache>) -> Result<MutexGuard<'_, WebCache>, String> {
    lock_guard(cache)
}

/// Wait until the projection generation changes or `timeout` elapses.
/// Returns true when a newer generation is available.
pub(crate) fn wait_for_generation(
    cache: &Mutex<WebCache>,
    wake: &Condvar,
    generation: u64,
    timeout: Duration,
) -> Result<bool, String> {
    let guard = lock_cache(cache)?;
    if guard.generation != generation {
        return Ok(true);
    }
    let (guard, _) = wake
        .wait_timeout_while(guard, timeout, |cache| cache.generation == generation)
        .map_err(|_| "web cache lock poisoned while waiting".to_string())?;
    Ok(guard.generation != generation)
}

/// True when the session list or its summary metadata changed.
pub(crate) fn sessions_metadata_changed(old: &[SessionInfo], new: &[SessionInfo]) -> bool {
    old.len() != new.len()
        || old.iter().zip(new.iter()).any(|(a, b)| {
            a.id != b.id || a.state != b.state || a.title != b.title || a.label != b.label
        })
}

/// Refresh session/frame projections immediately after a mutating command.
pub(crate) fn refresh_cache(
    engine: &Engine,
    cache: &Mutex<WebCache>,
    poll_wake: &Condvar,
) -> Result<(), String> {
    let sessions = engine.sessions();
    let mut cache = lock_cache(cache)?;
    if sessions_metadata_changed(&cache.sessions, &sessions) {
        cache.session_version = cache.session_version.wrapping_add(1);
    }
    cache.sessions = sessions.clone();
    cache.focused = engine.focused_session_id();
    for session in sessions.iter().filter(|s| s.kind == "terminal") {
        if let Some(frame) = engine.terminal_frame(session.id.clone()) {
            cache.frames.insert(session.id.clone(), frame);
        }
    }
    refresh_slow_caches(engine, &mut cache);
    cache.generation = cache.generation.wrapping_add(1);
    poll_wake.notify_all();
    Ok(())
}

/// Refresh file listings, file-manager frames and monitor snapshots.
/// Returns true when any projected entry changed.
pub(crate) fn refresh_slow_caches(engine: &Engine, cache: &mut WebCache) -> bool {
    let mut changed = false;
    let sessions = cache.sessions.clone();
    let terminal_ids: HashSet<String> = sessions
        .iter()
        .filter(|s| s.kind == "terminal")
        .map(|s| s.id.clone())
        .collect();
    let files_ids: HashSet<String> = sessions
        .iter()
        .filter(|s| s.kind == "files")
        .map(|s| s.id.clone())
        .collect();
    let all_ids: HashSet<String> = sessions.iter().map(|s| s.id.clone()).collect();
    for id in &terminal_ids {
        let revision = engine.terminal_files_revision(id.clone());
        if cache.terminal_files.get(id).map(|entry| entry.0) != Some(revision)
            && let Some(data) = engine.terminal_files(id.clone())
        {
            cache.terminal_files.insert(id.clone(), (revision, data));
            changed = true;
        }
    }
    for id in &files_ids {
        let revision = engine.files_revision(id.clone());
        if cache.files_frames.get(id).map(|entry| entry.0) != Some(revision)
            && let Some(frame) = engine.files_frame(id.clone())
        {
            cache.files_frames.insert(id.clone(), (revision, frame));
            changed = true;
        }
    }
    for id in &all_ids {
        let revision = engine.monitor_revision(id.clone());
        if cache.monitors.get(id).map(|entry| entry.0) != Some(revision) {
            cache
                .monitors
                .insert(id.clone(), (revision, engine.monitor(id.clone())));
            changed = true;
        }
    }
    cache
        .terminal_files
        .retain(|id, _| terminal_ids.contains(id));
    cache.files_frames.retain(|id, _| files_ids.contains(id));
    cache.monitors.retain(|id, _| all_ids.contains(id));
    changed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn session_metadata_changes_only_on_structure_or_summary_fields() {
        let base = SessionInfo {
            id: "s1".into(),
            kind: "terminal".into(),
            title: "shell".into(),
            label: "bash".into(),
            state: "running".into(),
            conn_type: "local".into(),
            ..SessionInfo::default()
        };
        assert!(!sessions_metadata_changed(
            std::slice::from_ref(&base),
            std::slice::from_ref(&base)
        ));
        let mut renamed = base.clone();
        renamed.title = "vim".into();
        assert!(sessions_metadata_changed(
            std::slice::from_ref(&base),
            std::slice::from_ref(&renamed)
        ));
        let one = [base];
        assert!(sessions_metadata_changed(&one, &[]));
    }

    #[test]
    fn long_poll_waiter_wakes_on_generation_change_and_times_out() {
        let cache = Arc::new(Mutex::new(WebCache::default()));
        let wake = Arc::new(Condvar::new());
        let writer_cache = Arc::clone(&cache);
        let writer_wake = Arc::clone(&wake);
        let writer = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(25));
            let mut guard = writer_cache.lock().unwrap();
            guard.generation = guard.generation.wrapping_add(1);
            writer_wake.notify_all();
        });
        assert!(wait_for_generation(&cache, &wake, 0, Duration::from_millis(500)).unwrap());
        writer.join().unwrap();
        let timed_out = wait_for_generation(&cache, &wake, 1, Duration::from_millis(10)).unwrap();
        assert!(!timed_out);
    }

    #[test]
    fn poisoned_lock_is_reported_instead_of_panicking() {
        let mutex = Mutex::new(1u32);
        let _ = std::panic::catch_unwind(|| {
            let _guard = mutex.lock().unwrap();
            panic!("poison cache");
        });
        assert!(lock_guard(&mutex).is_err());
    }
}

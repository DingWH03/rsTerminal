//! Projection caches that keep browser polls cheap without duplicating engine
//! ownership. The engine remains the single source of session state; the cache
//! only tracks revisions and recently emitted frames.

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use rust_lib_rsterm::api::engine::Engine;
use rust_lib_rsterm::api::types::{MemoryDiagnosticsData, SessionInfo, TextEditEventData};

use crate::wire::{CachedTerminalFrame, encode_terminal_frame};
use serde::Serialize;
use serde_json::value::RawValue;

#[derive(Default, Clone, Copy, PartialEq, Eq)]
pub(crate) struct CacheGenerations {
    pub(crate) sessions: u64,
    pub(crate) frames: u64,
    pub(crate) terminal_files: u64,
    pub(crate) files_frames: u64,
    pub(crate) monitors: u64,
    pub(crate) transfers: u64,
    pub(crate) events: u64,
    pub(crate) prompts: u64,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct WaitKey {
    editor_only: bool,
    generations: CacheGenerations,
}

#[derive(Serialize)]
struct DataEnvelope<'a, T: Serialize> {
    revision: u64,
    data: &'a T,
}

#[derive(Serialize)]
struct FrameEnvelope<'a, T: Serialize> {
    revision: u64,
    frame: &'a T,
}

fn encode_slow_envelope<T: Serialize>(value: &T) -> Option<Arc<RawValue>> {
    let raw = serde_json::value::to_raw_value(value).ok()?;
    Some(Arc::from(raw))
}

#[derive(Default)]
pub(crate) struct SlowCacheChanges {
    pub(crate) terminal_files: bool,
    pub(crate) files_frames: bool,
    pub(crate) monitors: bool,
}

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
    pub(crate) focused: Option<String>,
    pub(crate) open_jobs_signature: String,
    pub(crate) last_seen: Option<Instant>,
}

/// Server-side projection of the Rust engine consumed by web clients.
pub(crate) const DEFAULT_MAX_WEB_FRAME_BYTES: usize = 32 * 1024 * 1024;

#[derive(Default)]
pub(crate) struct WebCache {
    pub(crate) sessions: Vec<SessionInfo>,
    pub(crate) session_version: u64,
    pub(crate) focused: Option<String>,
    pub(crate) frames: HashMap<String, CachedTerminalFrame>,
    /// Latest known frame revision per session, kept even when the encoded
    /// frame was evicted for byte budget so unchanged frames are not re-encoded.
    pub(crate) frame_revisions: HashMap<String, u64>,
    pub(crate) frames_bytes: usize,
    pub(crate) frame_clock: u64,
    /// 0 means use DEFAULT_MAX_WEB_FRAME_BYTES; tests may override directly.
    pub(crate) max_frame_bytes: usize,
    /// Pre-encoded `{revision, data}` envelopes shared by all web clients.
    pub(crate) terminal_files: HashMap<String, (u64, Arc<RawValue>)>,
    pub(crate) files_frames: HashMap<String, (u64, Arc<RawValue>)>,
    pub(crate) monitors: HashMap<String, (u64, Arc<RawValue>)>,
    pub(crate) has_transfers: bool,
    pub(crate) text_events: Vec<(u64, TextEditEventData)>,
    pub(crate) next_event_seq: u64,
    pub(crate) clients: HashMap<String, ClientCursor>,
    /// Per-domain generations so unrelated changes do not wake every client.
    pub(crate) generations: CacheGenerations,
}

impl WebCache {
    pub(crate) fn frame_budget(&self) -> usize {
        if self.max_frame_bytes == 0 {
            DEFAULT_MAX_WEB_FRAME_BYTES
        } else {
            self.max_frame_bytes
        }
    }

    pub(crate) fn insert_cached_frame(&mut self, id: String, mut frame: CachedTerminalFrame) {
        self.frame_clock = self.frame_clock.wrapping_add(1).max(1);
        frame.last_used = self.frame_clock;
        if let Some(old) = self.frames.remove(&id) {
            self.frames_bytes = self.frames_bytes.saturating_sub(old.bytes);
        }
        self.frames_bytes = self.frames_bytes.saturating_add(frame.bytes);
        self.frames.insert(id, frame);
        self.evict_frames_to_budget();
    }

    pub(crate) fn evict_frames_to_budget(&mut self) {
        let budget = self.frame_budget();
        while self.frames.len() > 1 && self.frames_bytes > budget {
            let Some(oldest) = self
                .frames
                .iter()
                .min_by_key(|(_, frame)| frame.last_used)
                .map(|(id, _)| id.clone())
            else {
                break;
            };
            if let Some(removed) = self.frames.remove(&oldest) {
                self.frames_bytes = self.frames_bytes.saturating_sub(removed.bytes);
            }
        }
    }

    pub(crate) fn touch_frame(&mut self, id: &str) {
        self.frame_clock = self.frame_clock.wrapping_add(1).max(1);
        let clock = self.frame_clock;
        if let Some(frame) = self.frames.get_mut(id) {
            frame.last_used = clock;
        }
    }

    pub(crate) fn retain_frames(&mut self, keep: &HashSet<String>) {
        self.frames.retain(|id, frame| {
            let keep_frame = keep.contains(id);
            if !keep_frame {
                self.frames_bytes = self.frames_bytes.saturating_sub(frame.bytes);
            }
            keep_frame
        });
        self.frame_revisions.retain(|id, _| keep.contains(id));
    }

    /// Add server-side projection cache occupancy to an engine snapshot.
    pub(crate) fn apply_memory_diagnostics(&self, data: &mut MemoryDiagnosticsData) {
        data.web_cache_available = true;
        data.web_frame_cache_entries = self.frames.len() as u32;
        data.web_frame_cache_bytes = self.frames_bytes as u64;
        data.web_frame_cache_limit = self.frame_budget() as u64;
        data.web_session_entries = self.sessions.len() as u32;
        data.web_terminal_files_entries = self.terminal_files.len() as u32;
        data.web_files_frame_entries = self.files_frames.len() as u32;
        data.web_monitor_entries = self.monitors.len() as u32;
        data.web_client_cursors = self.clients.len() as u32;
        data.web_cached_text_events = self.text_events.len() as u32;
        data.accounted_bytes = data
            .engine_accounted_bytes
            .saturating_add(self.frames_bytes as u64);
    }

    pub(crate) fn wait_key(&self, editor_only: bool) -> WaitKey {
        let mut generations = self.generations;
        if editor_only {
            generations.frames = 0;
            generations.terminal_files = 0;
            generations.files_frames = 0;
            generations.monitors = 0;
            generations.transfers = 0;
        }
        WaitKey {
            editor_only,
            generations,
        }
    }

    pub(crate) fn bump_sessions(&mut self) {
        self.generations.sessions = self.generations.sessions.wrapping_add(1);
    }

    pub(crate) fn bump_frames(&mut self) {
        self.generations.frames = self.generations.frames.wrapping_add(1);
    }

    pub(crate) fn bump_terminal_files(&mut self) {
        self.generations.terminal_files = self.generations.terminal_files.wrapping_add(1);
    }

    pub(crate) fn bump_files_frames(&mut self) {
        self.generations.files_frames = self.generations.files_frames.wrapping_add(1);
    }

    pub(crate) fn bump_monitors(&mut self) {
        self.generations.monitors = self.generations.monitors.wrapping_add(1);
    }

    pub(crate) fn bump_transfers(&mut self) {
        self.generations.transfers = self.generations.transfers.wrapping_add(1);
    }

    pub(crate) fn bump_events(&mut self) {
        self.generations.events = self.generations.events.wrapping_add(1);
    }

    pub(crate) fn bump_prompts(&mut self) {
        self.generations.prompts = self.generations.prompts.wrapping_add(1);
    }
}

#[derive(Clone)]
pub(crate) struct LongPollLimiter {
    active: Arc<AtomicUsize>,
    limit: usize,
}

pub(crate) struct LongPollGuard {
    active: Arc<AtomicUsize>,
}

impl Drop for LongPollGuard {
    fn drop(&mut self) {
        self.active.fetch_sub(1, Ordering::AcqRel);
    }
}

impl LongPollLimiter {
    pub(crate) fn new(limit: usize) -> Self {
        Self {
            active: Arc::new(AtomicUsize::new(0)),
            limit: limit.max(1),
        }
    }

    pub(crate) fn try_acquire(&self) -> Option<LongPollGuard> {
        let current = self.active.fetch_add(1, Ordering::AcqRel) + 1;
        if current > self.limit {
            self.active.fetch_sub(1, Ordering::AcqRel);
            None
        } else {
            Some(LongPollGuard {
                active: Arc::clone(&self.active),
            })
        }
    }

    #[cfg(test)]
    pub(crate) fn active(&self) -> usize {
        self.active.load(Ordering::Acquire)
    }
}

const AUTH_FAILURE_LIMIT: usize = 20;
const AUTH_FAILURE_WINDOW: Duration = Duration::from_secs(60);

#[derive(Default)]
struct AuthFailureState {
    window_started: Option<Instant>,
    failures: usize,
}

/// Small fixed-window throttle for failed token authentication attempts.
pub(crate) struct AuthLimiter {
    state: Mutex<AuthFailureState>,
}

impl AuthLimiter {
    pub(crate) fn new() -> Self {
        Self {
            state: Mutex::new(AuthFailureState::default()),
        }
    }

    fn lock(&self) -> MutexGuard<'_, AuthFailureState> {
        self.state
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    fn reset_if_expired(&self, state: &mut AuthFailureState, now: Instant) {
        if state
            .window_started
            .is_some_and(|started| now.duration_since(started) >= AUTH_FAILURE_WINDOW)
        {
            state.window_started = None;
            state.failures = 0;
        }
    }

    pub(crate) fn is_limited(&self, now: Instant) -> bool {
        let mut state = self.lock();
        self.reset_if_expired(&mut state, now);
        state.failures >= AUTH_FAILURE_LIMIT
    }

    pub(crate) fn record_failure(&self, now: Instant) {
        let mut state = self.lock();
        self.reset_if_expired(&mut state, now);
        if state.window_started.is_none() {
            state.window_started = Some(now);
        }
        state.failures = state.failures.saturating_add(1);
    }

    pub(crate) fn record_success(&self) {
        let mut state = self.lock();
        state.window_started = None;
        state.failures = 0;
    }
}

/// Shared HTTP/RPC server dependencies.
pub(crate) struct ServerContext {
    pub(crate) engine: Arc<Engine>,
    pub(crate) cache: Arc<Mutex<WebCache>>,
    pub(crate) web_dir: PathBuf,
    pub(crate) token: Option<String>,
    pub(crate) secure_cookie: bool,
    pub(crate) host_policy: crate::http::HostPolicy,
    pub(crate) poll_wake: Arc<Condvar>,
    pub(crate) long_polls: LongPollLimiter,
    pub(crate) max_poll_wait_ms: u64,
    pub(crate) update_lock: Arc<Mutex<()>>,
    pub(crate) auth_limiter: AuthLimiter,
}

fn lock_guard<T>(mutex: &Mutex<T>) -> Result<MutexGuard<'_, T>, String> {
    match mutex.lock() {
        Ok(guard) => Ok(guard),
        Err(poisoned) => {
            log::error!("web server cache lock poisoned; recovering");
            Ok(poisoned.into_inner())
        }
    }
}

pub(crate) fn lock_cache(cache: &Mutex<WebCache>) -> Result<MutexGuard<'_, WebCache>, String> {
    lock_guard(cache)
}

/// Wait until a client-visible projection domain changes or `timeout` elapses.
/// Returns true when the relevant wait key changed.
pub(crate) fn wait_for_change(
    cache: &Mutex<WebCache>,
    wake: &Condvar,
    key: WaitKey,
    timeout: Duration,
) -> Result<bool, String> {
    let guard = lock_cache(cache)?;
    if guard.wait_key(key.editor_only) != key {
        return Ok(true);
    }
    let (guard, _) = wake
        .wait_timeout_while(guard, timeout, |cache| {
            cache.wait_key(key.editor_only) == key
        })
        .map_err(|_| "web cache lock poisoned while waiting".to_string())?;
    Ok(guard.wait_key(key.editor_only) != key)
}

/// True when the session list or its summary metadata changed.
pub(crate) fn sessions_metadata_changed(old: &[SessionInfo], new: &[SessionInfo]) -> bool {
    old != new
}

/// Refresh session/frame projections immediately after a mutating command.
pub(crate) fn refresh_cache(
    engine: &Engine,
    cache: &Mutex<WebCache>,
    poll_wake: &Condvar,
    update_lock: &Mutex<()>,
) -> Result<(), String> {
    let _apply = lock_guard(update_lock)?;
    let sessions = engine.sessions();
    let focused = engine.focused_session_id();
    let mut changed = false;
    {
        let mut cache = lock_cache(cache)?;
        let sessions_changed = sessions_metadata_changed(&cache.sessions, &sessions);
        let focused_changed = cache.focused != focused;
        if sessions_changed || focused_changed {
            cache.session_version = cache.session_version.wrapping_add(1);
            cache.bump_sessions();
            changed = true;
        }
        cache.focused = focused;
        cache.sessions = sessions;
        let terminal_ids: std::collections::HashSet<String> = cache
            .sessions
            .iter()
            .filter(|s| s.kind == "terminal")
            .map(|s| s.id.clone())
            .collect();
        cache.retain_frames(&terminal_ids);
    }
    if refresh_terminal_frames_unlocked(engine, cache, poll_wake)? {
        changed = true;
    }
    let slow = refresh_slow_caches_unlocked(engine, cache)?;
    let mut cache = lock_cache(cache)?;
    if slow.terminal_files {
        cache.bump_terminal_files();
        changed = true;
    }
    if slow.files_frames {
        cache.bump_files_frames();
        changed = true;
    }
    if slow.monitors {
        cache.bump_monitors();
        changed = true;
    }
    if changed {
        poll_wake.notify_all();
    }
    Ok(())
}

/// Update one cached terminal frame from the engine projection. Returns true
/// when the frame's session revision changed and the cache was replaced.
pub(crate) fn install_encoded_terminal_frame(
    cache: &mut WebCache,
    session_id: String,
    revision: u64,
    encoded: CachedTerminalFrame,
) -> bool {
    if cache.frame_revisions.get(&session_id) == Some(&revision) {
        return false;
    }
    cache.frame_revisions.insert(session_id.clone(), revision);
    cache.insert_cached_frame(session_id, encoded);
    cache.bump_frames();
    true
}

pub(crate) fn update_cached_terminal_frame(
    cache: &mut WebCache,
    frame: &rust_lib_rsterm::api::types::TerminalFrame,
) -> bool {
    let changed = cache
        .frame_revisions
        .get(&frame.session_id)
        .is_none_or(|revision| *revision != frame.revision);
    if changed {
        cache
            .frame_revisions
            .insert(frame.session_id.clone(), frame.revision);
        cache.insert_cached_frame(frame.session_id.clone(), encode_terminal_frame(frame));
        cache.bump_frames();
    }
    changed
}

/// Fetch and encode changed terminal frames outside the global cache lock,
/// then install them with a short lock hold.
pub(crate) fn refresh_terminal_frames_unlocked(
    engine: &Engine,
    cache: &Mutex<WebCache>,
    poll_wake: &Condvar,
) -> Result<bool, String> {
    let (terminal_ids, since_map) = {
        let cache = lock_cache(cache)?;
        let ids: Vec<String> = cache
            .sessions
            .iter()
            .filter(|session| session.kind == "terminal")
            .map(|session| session.id.clone())
            .collect();
        let since = ids
            .iter()
            .map(|id| (id.clone(), cache.frame_revisions.get(id).copied()))
            .collect::<Vec<_>>();
        (ids, since)
    };
    let mut encoded = Vec::new();
    for (id, since) in since_map {
        if let Some(frame) =
            rust_lib_rsterm::server_support::terminal_frame_if_changed(engine, &id, since)
        {
            encoded.push((
                id,
                frame.revision,
                crate::wire::encode_terminal_frame(&frame),
            ));
        }
    }
    if encoded.is_empty() {
        return Ok(false);
    }
    let mut cache = lock_cache(cache)?;
    let mut changed = false;
    for (id, revision, encoded_frame) in encoded {
        if terminal_ids.contains(&id)
            && install_encoded_terminal_frame(&mut cache, id, revision, encoded_frame)
        {
            changed = true;
        }
    }
    if changed {
        poll_wake.notify_all();
    }
    Ok(changed)
}

/// Refresh only terminal frame projections after viewport/input mutations.
pub(crate) fn refresh_frame_cache(
    engine: &Engine,
    cache: &Mutex<WebCache>,
    poll_wake: &Condvar,
    update_lock: &Mutex<()>,
) -> Result<(), String> {
    let _apply = lock_guard(update_lock)?;
    let _ = refresh_terminal_frames_unlocked(engine, cache, poll_wake)?;
    Ok(())
}

/// Refresh file listings, file-manager frames and monitor snapshots.
/// Engine reads and JSON encoding happen outside the global cache lock; only
/// the final cache installation takes a short lock.
pub(crate) fn refresh_slow_caches_unlocked(
    engine: &Engine,
    cache: &Mutex<WebCache>,
) -> Result<SlowCacheChanges, String> {
    let (terminal_revs, files_revs, monitor_revs) = {
        let cache = lock_cache(cache)?;
        let terminal_ids: HashSet<String> = cache
            .sessions
            .iter()
            .filter(|s| s.kind == "terminal")
            .map(|s| s.id.clone())
            .collect();
        let files_ids: HashSet<String> = cache
            .sessions
            .iter()
            .filter(|s| s.kind == "files")
            .map(|s| s.id.clone())
            .collect();
        let all_ids: HashSet<String> = cache.sessions.iter().map(|s| s.id.clone()).collect();
        let terminal_revs: Vec<(String, Option<u64>)> = terminal_ids
            .iter()
            .map(|id| {
                (
                    id.clone(),
                    cache.terminal_files.get(id).map(|entry| entry.0),
                )
            })
            .collect();
        let files_revs: Vec<(String, Option<u64>)> = files_ids
            .iter()
            .map(|id| (id.clone(), cache.files_frames.get(id).map(|entry| entry.0)))
            .collect();
        let monitor_revs: Vec<(String, Option<u64>)> = all_ids
            .iter()
            .map(|id| (id.clone(), cache.monitors.get(id).map(|entry| entry.0)))
            .collect();
        (terminal_revs, files_revs, monitor_revs)
    };
    let mut terminal_files = Vec::new();
    for (id, previous) in terminal_revs {
        let revision = engine.terminal_files_revision(id.clone());
        if previous == Some(revision) {
            continue;
        }
        if let Some(data) = engine.terminal_files(id.clone())
            && let Some(encoded) = encode_slow_envelope(&DataEnvelope {
                revision,
                data: &data,
            })
        {
            terminal_files.push((id, revision, encoded));
        }
    }
    let mut files_frames = Vec::new();
    for (id, previous) in files_revs {
        let revision = engine.files_revision(id.clone());
        if previous == Some(revision) {
            continue;
        }
        if let Some(frame) = engine.files_frame(id.clone())
            && let Some(encoded) = encode_slow_envelope(&FrameEnvelope {
                revision,
                frame: &frame,
            })
        {
            files_frames.push((id, revision, encoded));
        }
    }
    let mut monitors = Vec::new();
    for (id, previous) in monitor_revs {
        let revision = engine.monitor_revision(id.clone());
        if previous == Some(revision) {
            continue;
        }
        let data = engine.monitor(id.clone());
        if let Some(encoded) = encode_slow_envelope(&DataEnvelope {
            revision,
            data: &data,
        }) {
            monitors.push((id, revision, encoded));
        }
    }
    let mut changed = SlowCacheChanges::default();
    let mut cache = lock_cache(cache)?;
    let terminal_ids: HashSet<String> = cache
        .sessions
        .iter()
        .filter(|s| s.kind == "terminal")
        .map(|s| s.id.clone())
        .collect();
    let files_ids: HashSet<String> = cache
        .sessions
        .iter()
        .filter(|s| s.kind == "files")
        .map(|s| s.id.clone())
        .collect();
    let all_ids: HashSet<String> = cache.sessions.iter().map(|s| s.id.clone()).collect();
    for (id, revision, encoded) in terminal_files {
        if terminal_ids.contains(&id)
            && cache.terminal_files.get(&id).map(|entry| entry.0) != Some(revision)
        {
            cache.terminal_files.insert(id, (revision, encoded));
            changed.terminal_files = true;
        }
    }
    for (id, revision, encoded) in files_frames {
        if files_ids.contains(&id)
            && cache.files_frames.get(&id).map(|entry| entry.0) != Some(revision)
        {
            cache.files_frames.insert(id, (revision, encoded));
            changed.files_frames = true;
        }
    }
    for (id, revision, encoded) in monitors {
        if all_ids.contains(&id) && cache.monitors.get(&id).map(|entry| entry.0) != Some(revision) {
            cache.monitors.insert(id, (revision, encoded));
            changed.monitors = true;
        }
    }
    cache
        .terminal_files
        .retain(|id, _| terminal_ids.contains(id));
    cache.files_frames.retain(|id, _| files_ids.contains(id));
    cache.monitors.retain(|id, _| all_ids.contains(id));
    Ok(changed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cached_terminal_frame_is_reused_without_reencode_when_revision_matches() {
        use rust_lib_rsterm::api::types::{TerminalCellData, TerminalFrame};

        let make = |rev: u64| TerminalFrame {
            session_id: "s1".into(),
            revision: rev,
            rows: 1,
            cols: 1,
            cells: vec![TerminalCellData {
                code: 'A' as u32,
                fg: 1,
                bg: 2,
                flags: 0,
                ..Default::default()
            }],
            ..Default::default()
        };
        let mut cache = WebCache::default();
        assert!(update_cached_terminal_frame(&mut cache, &make(1)));
        let first = std::sync::Arc::clone(&cache.frames["s1"].value);
        let bump = cache.generations.frames;
        assert!(!update_cached_terminal_frame(&mut cache, &make(1)));
        assert_eq!(cache.generations.frames, bump);
        assert!(
            std::sync::Arc::ptr_eq(&first, &cache.frames["s1"].value),
            "unchanged revision must reuse shared pre-encoded frame"
        );
        assert!(update_cached_terminal_frame(&mut cache, &make(2)));
        assert_eq!(cache.generations.frames, bump.wrapping_add(1));
        assert_eq!(cache.frames["s1"].revision, 2);
    }

    #[test]
    fn web_frame_cache_evicts_oldest_frames_over_byte_budget() {
        use rust_lib_rsterm::api::types::{TerminalCellData, TerminalFrame};

        let make = |id: &str, cols: usize| TerminalFrame {
            session_id: id.into(),
            revision: 1,
            rows: 1,
            cols: cols as u32,
            cells: vec![
                TerminalCellData {
                    code: 'A' as u32,
                    fg: 1,
                    bg: 2,
                    flags: 0,
                    ..Default::default()
                };
                cols
            ],
            ..Default::default()
        };
        let first = make("first", 400);
        let second = make("second", 400);
        let first_bytes = encode_terminal_frame(&first).bytes;
        assert!(first_bytes > 100);
        let mut cache = WebCache {
            max_frame_bytes: first_bytes + 1,
            ..Default::default()
        };
        assert!(update_cached_terminal_frame(&mut cache, &first));
        assert!(cache.frames.contains_key("first"));
        assert_eq!(cache.frames_bytes, first_bytes);
        // Touching the first frame makes it recently used, then adding the
        // second overflows the budget and evicts the untouched/recent policy
        // appropriately: the newly inserted frame is newest, so only one can
        // remain and `first` is older after second insert? touch first first.
        cache.touch_frame("first");
        assert!(update_cached_terminal_frame(&mut cache, &second));
        assert_eq!(cache.frames.len(), 1);
        assert!(cache.frames_bytes <= cache.frame_budget());
        assert!(cache.frames.contains_key("second"));
        assert!(!cache.frames.contains_key("first"));
        // An evicted frame with an unchanged revision is not re-encoded.
        assert!(!update_cached_terminal_frame(&mut cache, &first));
        assert!(!cache.frames.contains_key("first"));
        assert_eq!(cache.frames.len(), 1);
        // Removing the session subtracts the cached frame size and revisions.
        cache.retain_frames(&HashSet::new());
        assert!(cache.frames.is_empty());
        assert!(cache.frame_revisions.is_empty());
        assert_eq!(cache.frames_bytes, 0);
    }

    #[test]
    fn slow_projection_envelope_is_preencoded_with_revision() {
        let raw = encode_slow_envelope(&DataEnvelope {
            revision: 7,
            data: &vec![1, 2, 3],
        })
        .expect("encode envelope");
        assert_eq!(raw.get(), r#"{"revision":7,"data":[1,2,3]}"#);
    }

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
        let mut cwd_changed = base.clone();
        cwd_changed.cwd = Some("/tmp".into());
        cwd_changed.unread = 2;
        assert!(sessions_metadata_changed(
            std::slice::from_ref(&base),
            std::slice::from_ref(&cwd_changed)
        ));
        let mut activity_changed = base.clone();
        activity_changed.activity = Some("vim".into());
        assert!(sessions_metadata_changed(
            std::slice::from_ref(&base),
            std::slice::from_ref(&activity_changed)
        ));
        let one = [base];
        assert!(sessions_metadata_changed(&one, &[]));
    }

    #[test]
    fn long_poll_waiter_wakes_on_relevant_domain_change_and_times_out() {
        let cache = Arc::new(Mutex::new(WebCache::default()));
        let wake = Arc::new(Condvar::new());
        let key = cache.lock().unwrap().wait_key(false);
        let writer_cache = Arc::clone(&cache);
        let writer_wake = Arc::clone(&wake);
        let writer = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(25));
            let mut guard = writer_cache.lock().unwrap();
            guard.bump_frames();
            writer_wake.notify_all();
        });
        assert!(wait_for_change(&cache, &wake, key, Duration::from_millis(500)).unwrap());
        writer.join().unwrap();
        let latest = cache.lock().unwrap().wait_key(false);
        let timed_out = wait_for_change(&cache, &wake, latest, Duration::from_millis(10)).unwrap();
        assert!(!timed_out);
    }

    #[test]
    fn editor_only_waits_ignore_unrelated_terminal_changes() {
        let cache = Arc::new(Mutex::new(WebCache::default()));
        let wake = Arc::new(Condvar::new());
        let key = cache.lock().unwrap().wait_key(true);
        {
            let mut guard = cache.lock().unwrap();
            guard.bump_frames();
            guard.bump_monitors();
            wake.notify_all();
        }
        let changed = wait_for_change(&cache, &wake, key, Duration::from_millis(20)).unwrap();
        assert!(!changed);
        {
            let mut guard = cache.lock().unwrap();
            guard.bump_events();
            wake.notify_all();
        }
        let changed = wait_for_change(&cache, &wake, key, Duration::from_millis(200)).unwrap();
        assert!(changed);
    }

    #[test]
    fn long_poll_limiter_rejects_over_limit_and_releases_guard() {
        let limiter = LongPollLimiter::new(2);
        let first = limiter.try_acquire().expect("first long poll");
        let second = limiter.try_acquire().expect("second long poll");
        assert!(limiter.try_acquire().is_none());
        assert_eq!(limiter.active(), 2);
        drop(first);
        assert_eq!(limiter.active(), 1);
        let third = limiter.try_acquire().expect("slot released");
        drop(second);
        drop(third);
        assert_eq!(limiter.active(), 0);
    }

    #[test]
    fn poisoned_lock_is_recovered_instead_of_failing_forever() {
        let mutex = Mutex::new(1u32);
        let _ = std::panic::catch_unwind(|| {
            let _guard = mutex.lock().unwrap();
            panic!("poison cache");
        });
        let guard = lock_guard(&mutex).expect("poisoned cache should recover");
        assert_eq!(*guard, 1);
    }
    #[test]
    fn auth_limiter_throttles_failures_and_resets_after_window() {
        let limiter = AuthLimiter::new();
        let start = Instant::now();
        for _ in 0..AUTH_FAILURE_LIMIT {
            assert!(!limiter.is_limited(start));
            limiter.record_failure(start);
        }
        assert!(limiter.is_limited(start));
        assert!(limiter.is_limited(start + Duration::from_secs(30)));
        assert!(!limiter.is_limited(start + AUTH_FAILURE_WINDOW));
        limiter.record_failure(start + AUTH_FAILURE_WINDOW);
        limiter.record_success();
        assert!(!limiter.is_limited(start + AUTH_FAILURE_WINDOW));
    }
}

//! Shared engine state primitives kept independent from Flutter/FRB DTOs.
//!
//! Projection/frame and summary types are generic parameters supplied by the
//! transport boundary (`rust_lib_rsterm` or a headless host), while session
//! scheduling, locking and lifecycle live here.

use std::collections::{HashMap, HashSet};
use std::ops::{Deref, DerefMut};
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, TryLockError};
use std::time::{SystemTime, UNIX_EPOCH};

use rsterm_data::Persist;
use rsterm_data::persist::types::{
    AuthUser, ConnectionType, FavoriteCommand, SavedConnection, SshKey, TerminalProfile,
};
use rsterm_data::prefs::Prefs;
use rsterm_session_core::{ActiveSession, FileManagerSession};
use rsterm_terminal::frame::FrameRowCache;

use crate::runtime_wake::{RuntimeWake, attach_runtime_wake_for};

fn lock_recover<T>(lock: &Mutex<T>) -> MutexGuard<'_, T> {
    lock.lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// Cached projection for one terminal view revision.
pub struct CachedTerminalFrame<F> {
    pub view_revision: u64,
    pub frame: Arc<F>,
}

/// Per-terminal runtime state. The frame cache is owned by the session so
/// frame fetches only lock that terminal instead of a global cache map.
pub struct TerminalEntry<F> {
    pub session: ActiveSession,
    pub frame_cache: Option<CachedTerminalFrame<F>>,
    pub row_cache: FrameRowCache,
}

impl<F> TerminalEntry<F> {
    pub fn new(session: ActiveSession) -> Self {
        Self {
            session,
            frame_cache: None,
            row_cache: FrameRowCache::new(),
        }
    }
}

impl<F> Deref for TerminalEntry<F> {
    type Target = ActiveSession;

    fn deref(&self) -> &Self::Target {
        &self.session
    }
}

impl<F> DerefMut for TerminalEntry<F> {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.session
    }
}

/// One open session tracked by the engine.
pub enum SessionEntry<F> {
    Terminal(Box<TerminalEntry<F>>),
    Files(Box<FileManagerSession>),
}

impl<F> SessionEntry<F> {
    pub fn id(&self) -> &str {
        match self {
            SessionEntry::Terminal(term) => &term.core.id,
            SessionEntry::Files(fm) => &fm.id,
        }
    }

    pub fn as_terminal(&self) -> Option<&ActiveSession> {
        match self {
            SessionEntry::Terminal(term) => Some(&term.session),
            SessionEntry::Files(_) => None,
        }
    }

    pub fn as_terminal_mut(&mut self) -> Option<&mut TerminalEntry<F>> {
        match self {
            SessionEntry::Terminal(term) => Some(term),
            SessionEntry::Files(_) => None,
        }
    }

    pub fn as_terminal_session_mut(&mut self) -> Option<&mut ActiveSession> {
        self.as_terminal_mut().map(|term| &mut term.session)
    }

    pub fn as_files(&self) -> Option<&FileManagerSession> {
        match self {
            SessionEntry::Files(fm) => Some(fm),
            SessionEntry::Terminal(_) => None,
        }
    }

    pub fn as_files_mut(&mut self) -> Option<&mut FileManagerSession> {
        match self {
            SessionEntry::Files(fm) => Some(fm),
            SessionEntry::Terminal(_) => None,
        }
    }
}

/// Locking a session slot only locks that session; other sessions and the
/// global runtime/config locks are unaffected.
/// Maximum number of concurrently open numbered sessions.
pub const MAX_SESSION_NUMBER: u32 = 255;

fn next_session_number(used: &HashSet<u32>) -> Option<u32> {
    (1..=MAX_SESSION_NUMBER).find(|number| !used.contains(number))
}

pub struct SessionSlot<F> {
    pub id: String,
    number: u32,
    /// Cached metadata for lock-free scheduling decisions.
    local_terminal: AtomicBool,
    /// Latest published immutable frame snapshot for lock-free readers.
    frame_snapshot: Mutex<Option<Arc<F>>>,
    /// Current frame revision (updated whenever the session mutates its view).
    frame_revision: AtomicU64,
    /// Epoch millis until which a consumer recently requested frames; allows
    /// session workers to eagerly publish snapshots for visible terminals.
    frame_wanted_until_ms: AtomicU64,
    /// Cached terminal mouse-reporting flags for lock-free input encoding:
    /// bit 0 = tracking active, bits 1..=3 = encoding (0=x10..4=sgr pixels).
    mouse_flags: AtomicU8,
    /// Latest scroll request queued while the session lock was contended.
    pending_scroll: AtomicU64,
    entry: Mutex<SessionEntry<F>>,
}

impl<F: Send> SessionSlot<F> {
    pub fn new(entry: SessionEntry<F>, number: u32) -> Arc<Self> {
        let id = entry.id().to_string();
        let local_terminal = matches!(
            &entry,
            SessionEntry::Terminal(term) if term.core.conn_type == ConnectionType::Local
        );
        Arc::new(Self {
            id,
            number,
            local_terminal: AtomicBool::new(local_terminal),
            frame_snapshot: Mutex::new(None),
            frame_revision: AtomicU64::new(0),
            frame_wanted_until_ms: AtomicU64::new(0),
            mouse_flags: AtomicU8::new(0),
            pending_scroll: AtomicU64::new(u64::MAX),
            entry: Mutex::new(entry),
        })
    }

    pub fn id(&self) -> &str {
        &self.id
    }

    /// Stable 1-based session number assigned at creation; never renumbered.
    pub fn number(&self) -> u32 {
        self.number
    }

    pub fn is_local_terminal(&self) -> bool {
        self.local_terminal.load(Ordering::Relaxed)
    }

    pub fn set_local_terminal(&self, local: bool) {
        self.local_terminal.store(local, Ordering::Relaxed);
    }

    pub fn lock(&self) -> MutexGuard<'_, SessionEntry<F>> {
        lock_recover(&self.entry)
    }

    /// Try to lock without blocking; used by ordered UI input paths so a busy
    /// session can never block the Flutter UI isolate.
    pub fn try_lock(&self) -> Option<MutexGuard<'_, SessionEntry<F>>> {
        match self.entry.try_lock() {
            Ok(guard) => Some(guard),
            Err(TryLockError::Poisoned(poisoned)) => Some(poisoned.into_inner()),
            Err(TryLockError::WouldBlock) => None,
        }
    }

    /// Cached `(mouse_tracking_active, mouse_encoding)` flags.
    pub fn mouse_state(&self) -> (bool, u8) {
        let flags = self.mouse_flags.load(Ordering::Relaxed);
        (flags & 1 != 0, (flags >> 1) & 0x7)
    }

    pub fn set_mouse_state(&self, active: bool, encoding: u8) {
        let mut flags = (encoding.min(7)) << 1;
        if active {
            flags |= 1;
        }
        self.mouse_flags.store(flags, Ordering::Relaxed);
    }

    pub fn queue_scroll(&self, offset: u32) {
        self.pending_scroll
            .store(u64::from(offset), Ordering::Release);
    }

    pub fn has_pending_scroll(&self) -> bool {
        self.pending_scroll.load(Ordering::Acquire) != u64::MAX
    }

    pub fn take_pending_scroll(&self) -> Option<u32> {
        let value = self.pending_scroll.swap(u64::MAX, Ordering::AcqRel);
        if value == u64::MAX {
            None
        } else {
            Some(value.min(u64::from(u32::MAX)) as u32)
        }
    }

    pub fn frame_revision(&self) -> u64 {
        self.frame_revision.load(Ordering::Relaxed)
    }

    pub fn set_frame_revision(&self, revision: u64) {
        self.frame_revision.store(revision, Ordering::Relaxed);
    }

    pub fn note_frame_request(&self) {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0);
        self.frame_wanted_until_ms
            .store(now.saturating_add(5_000), Ordering::Relaxed);
    }

    pub fn frame_wanted(&self) -> bool {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0);
        now < self.frame_wanted_until_ms.load(Ordering::Relaxed)
    }

    /// Mark this slot as hidden immediately (used by tests/tools; production
    /// visibility expires naturally after the request window).
    pub fn clear_frame_request(&self) {
        self.frame_wanted_until_ms.store(0, Ordering::Relaxed);
    }

    pub fn published_frame(&self) -> Option<Arc<F>> {
        lock_recover(&self.frame_snapshot).clone()
    }

    pub fn publish_frame(&self, frame: Arc<F>, revision: u64) {
        self.frame_revision.store(revision, Ordering::Relaxed);
        *lock_recover(&self.frame_snapshot) = Some(frame);
    }

    /// Drop an unpublished-while-hidden frame snapshot so background tabs do
    /// not retain a full grid indefinitely. Readers fall back to rebuilding it.
    pub fn clear_published_frame(&self) {
        *lock_recover(&self.frame_snapshot) = None;
    }
}

/// Ordered per-session registry; the registry mutex is held only for slot
/// lookup/snapshot/insert/remove, never while parsing output or building frames.
pub struct SessionRegistry<F> {
    inner: Mutex<Vec<Arc<SessionSlot<F>>>>,
}

impl<F: Send> Default for SessionRegistry<F> {
    fn default() -> Self {
        Self::new()
    }
}

impl<F: Send> SessionRegistry<F> {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(Vec::new()),
        }
    }

    pub fn get(&self, id: &str) -> Option<Arc<SessionSlot<F>>> {
        let inner = lock_recover(&self.inner);
        inner.iter().find(|slot| slot.id == id).map(Arc::clone)
    }

    pub fn snapshot(&self) -> Vec<Arc<SessionSlot<F>>> {
        lock_recover(&self.inner).clone()
    }

    pub fn push(&self, entry: SessionEntry<F>) -> Result<Arc<SessionSlot<F>>, String> {
        let mut inner = lock_recover(&self.inner);
        let used: HashSet<u32> = inner.iter().map(|slot| slot.number).collect();
        let Some(number) = next_session_number(&used) else {
            return Err(format!(
                "Maximum {MAX_SESSION_NUMBER} terminal sessions reached"
            ));
        };
        let slot = SessionSlot::new(entry, number);
        inner.push(Arc::clone(&slot));
        Ok(slot)
    }

    pub fn remove(&self, id: &str) -> Option<Arc<SessionSlot<F>>> {
        let mut inner = lock_recover(&self.inner);
        let pos = inner.iter().position(|slot| slot.id == id)?;
        Some(inner.remove(pos))
    }

    /// Move an existing session to `target_index` in the ordered registry.
    /// The index is the final zero-based position after removal and is clamped
    /// to the last valid slot. Session numbers and identities never change.
    pub fn move_to(&self, id: &str, target_index: usize) -> Result<(), String> {
        let mut inner = lock_recover(&self.inner);
        let from = inner
            .iter()
            .position(|slot| slot.id == id)
            .ok_or_else(|| "session not found".to_string())?;
        let last = inner.len().saturating_sub(1);
        let to = target_index.min(last);
        if from == to {
            return Ok(());
        }
        let slot = inner.remove(from);
        inner.insert(to, slot);
        Ok(())
    }
}

/// Persisted/read-heavy configuration shared across the app.
///
/// Stored as copy-on-write `Arc<Catalog>` so hot runtime paths can take a
/// cheap snapshot without holding the catalog lock during tick/frame work,
/// while catalog writes clone only the small config vectors (never runtime
/// sessions or frame caches).
#[derive(Clone)]
pub struct Catalog {
    pub persist: Arc<Persist>,
    pub prefs: Prefs,
    pub profiles: Vec<TerminalProfile>,
    pub connections: Vec<SavedConnection>,
    pub commands: Vec<FavoriteCommand>,
    pub users: Vec<AuthUser>,
    pub ssh_keys: Vec<SshKey>,
    /// Serializes persisted read-modify-write catalog/key mutations without
    /// holding the main state lock across database or filesystem I/O.
    pub persistence_gate: Arc<Mutex<()>>,
}

/// Guard for copy-on-write catalog access. Mutable access clones the Arc only
/// when a read snapshot is still alive; drop publishes the new snapshot.
pub struct CatalogGuard<'a>(pub MutexGuard<'a, Arc<Catalog>>);

impl Deref for CatalogGuard<'_> {
    type Target = Catalog;

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl DerefMut for CatalogGuard<'_> {
    fn deref_mut(&mut self) -> &mut Self::Target {
        Arc::make_mut(&mut self.0)
    }
}

/// Shared hot runtime metadata; generic over the transport summary DTO.
pub struct RuntimeState<Info> {
    pub focused: Option<String>,
    pub sessions_dirty: bool,
    pub command_finish_seen: HashMap<String, u64>,
    /// Last projected session summary per session; updated inside session
    /// workers so tick merge does not need to re-lock every session.
    pub session_info_cache: HashMap<String, Info>,
    pub runtime_wake: Arc<RuntimeWake>,
}

impl<Info> Default for RuntimeState<Info> {
    fn default() -> Self {
        Self::new()
    }
}

impl<Info> RuntimeState<Info> {
    pub fn new() -> Self {
        Self {
            focused: None,
            sessions_dirty: false,
            command_finish_seen: HashMap::new(),
            session_info_cache: HashMap::new(),
            runtime_wake: Arc::new(RuntimeWake::default()),
        }
    }

    pub fn attach_wake(&self, session_id: &str, repaint: &rsterm_connection::RepaintNotifier) {
        attach_runtime_wake_for(&self.runtime_wake, repaint, session_id);
        self.runtime_wake.notify_session(session_id);
    }
}

/// Asynchronous file-open job registry, isolated from runtime/frame metadata.
pub struct JobStore<J> {
    pub jobs: HashMap<String, Arc<J>>,
    pub by_session: HashMap<String, String>,
}

impl<J> Default for JobStore<J> {
    fn default() -> Self {
        Self::new()
    }
}

impl<J> JobStore<J> {
    pub fn new() -> Self {
        Self {
            jobs: HashMap::new(),
            by_session: HashMap::new(),
        }
    }
}

/// Pending interactive prompt entry generic over its transport payload.
pub struct PendingPrompt<D> {
    pub data: D,
    pub reply: std::sync::mpsc::SyncSender<bool>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn session_numbers_allocate_smallest_free_and_cap_at_255() {
        let mut used = HashSet::new();
        assert_eq!(next_session_number(&used), Some(1));
        used.insert(1);
        used.insert(2);
        used.insert(4);
        assert_eq!(next_session_number(&used), Some(3));
        // Closing #1 frees it and the next session reuses the smallest gap.
        used.remove(&1);
        assert_eq!(next_session_number(&used), Some(1));
        let full: HashSet<u32> = (1..=255).collect();
        assert_eq!(next_session_number(&full), None);
    }
}

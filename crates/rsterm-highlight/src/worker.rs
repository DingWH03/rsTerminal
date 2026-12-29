//! Per-page background highlight worker and append-only span cache.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant};

use crate::{SyntaxToken, TokenKind, global_registry};

const MAX_HIGHLIGHT_SPANS: usize = 250_000;
const PUBLISH_BATCH_SPANS: usize = 1024;
const PUBLISH_INTERVAL: Duration = Duration::from_millis(8);
const MAX_WORKERS: usize = 4;

/// One syntax token span in UTF-16 code units relative to the page start.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HighlightSpan {
    pub start: u32,
    pub end: u32,
    pub kind: TokenKind,
}

/// Query result for a visible page range.
#[derive(Clone, Debug)]
pub struct HighlightSnapshot {
    pub revision: u64,
    pub spans: Vec<HighlightSpan>,
    pub complete: bool,
    /// True when tokenization stopped at the span cap.
    pub truncated: bool,
}

#[derive(Default)]
struct HighlightCache {
    spans: Vec<HighlightSpan>,
    complete: bool,
    truncated: bool,
}

struct HighlightJob {
    text: String,
    provider: Option<Arc<dyn crate::SyntaxProvider>>,
    cache: Arc<Mutex<HighlightCache>>,
    cancel: Arc<AtomicBool>,
}

struct WorkSlotState {
    pending: Option<HighlightJob>,
    queued: bool,
}

/// One latest-job slot per page. Replacing the pending job drops older text
/// immediately, so fast edits/page flips cannot grow the work queue without
/// bound.
///
/// `pending` and `queued` share one lock so a worker finishing `take()` can
/// never clear `queued` after a new replacement was silently merged into the
/// slot (which would lose the wakeup).
struct WorkSlot {
    state: Mutex<WorkSlotState>,
}

fn lock_recover<T>(lock: &Mutex<T>) -> MutexGuard<'_, T> {
    lock.lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

impl WorkSlot {
    fn new() -> Self {
        Self {
            state: Mutex::new(WorkSlotState {
                pending: None,
                queued: false,
            }),
        }
    }

    fn replace(&self, job: HighlightJob) -> bool {
        let mut state = lock_recover(&self.state);
        state.pending = Some(job);
        if state.queued {
            false
        } else {
            state.queued = true;
            true
        }
    }

    fn clear(&self) {
        let mut state = lock_recover(&self.state);
        state.pending = None;
    }

    fn take(&self) -> Option<HighlightJob> {
        let mut state = lock_recover(&self.state);
        state.queued = false;
        state.pending.take()
    }
}

struct HighlightQueue {
    slots: Mutex<VecDeque<Arc<WorkSlot>>>,
    wake: Condvar,
}

/// Shared handle for one page's background highlight worker.
pub struct HighlightHandle {
    revision: u64,
    started: bool,
    cache: Arc<Mutex<HighlightCache>>,
    cancel: Arc<AtomicBool>,
    slot: Arc<WorkSlot>,
}

fn worker_pool() -> Arc<HighlightQueue> {
    static POOL: OnceLock<Arc<HighlightQueue>> = OnceLock::new();
    Arc::clone(POOL.get_or_init(|| {
        let queue = Arc::new(HighlightQueue {
            slots: Mutex::new(VecDeque::new()),
            wake: Condvar::new(),
        });
        let workers = std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(2)
            .clamp(2, MAX_WORKERS);
        for index in 0..workers {
            let queue = Arc::clone(&queue);
            let _ = std::thread::Builder::new()
                .name(format!("rsterm-highlight-{index}"))
                .spawn(move || worker_loop(&queue));
        }
        queue
    }))
}

fn worker_loop(queue: &HighlightQueue) {
    loop {
        let slot = {
            let mut slots = lock_recover(&queue.slots);
            loop {
                if let Some(slot) = slots.pop_front() {
                    break slot;
                }
                slots = queue
                    .wake
                    .wait(slots)
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
            }
        };
        let Some(job) = slot.take() else {
            continue;
        };
        if job.cancel.load(Ordering::Relaxed) {
            continue;
        }
        let cache = Arc::clone(&job.cache);
        let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            highlight_worker(job, MAX_HIGHLIGHT_SPANS);
        }));
        if result.is_err() {
            // A panic in a third-party syntax provider must still settle the
            // query state; otherwise the editor polls forever.
            let mut cache = lock_recover(&cache);
            cache.complete = true;
        }
    }
}

impl Default for HighlightHandle {
    fn default() -> Self {
        Self::new(0)
    }
}

impl HighlightHandle {
    pub fn new(revision: u64) -> Self {
        Self {
            revision,
            started: false,
            cache: Arc::new(Mutex::new(HighlightCache::default())),
            cancel: Arc::new(AtomicBool::new(false)),
            slot: Arc::new(WorkSlot::new()),
        }
    }

    pub fn revision(&self) -> u64 {
        self.revision
    }

    pub fn is_complete(&self) -> bool {
        lock_recover(&self.cache).complete
    }

    /// Drop cached spans and cancel any worker for a new page revision.
    ///
    /// The work slot is reused so rapid edits/page flips do not accumulate
    /// empty queue entries for abandoned slots.
    pub fn reset(&mut self, revision: u64) {
        self.cancel.store(true, Ordering::Relaxed);
        self.slot.clear();
        self.revision = revision;
        self.started = false;
        self.cache = Arc::new(Mutex::new(HighlightCache::default()));
        self.cancel = Arc::new(AtomicBool::new(false));
    }

    /// Start background tokenization if needed. Returns immediately.
    pub fn start(&mut self, text: &str, file_name: &str, revision: u64) {
        if self.revision != revision {
            self.reset(revision);
        }
        if self.started {
            return;
        }
        self.started = true;
        let cache = Arc::clone(&self.cache);
        let cancel = Arc::clone(&self.cancel);
        let text = text.to_owned();
        let provider = global_registry().for_file(file_name);
        let job = HighlightJob {
            text,
            provider,
            cache: Arc::clone(&cache),
            cancel,
        };
        let slot = Arc::clone(&self.slot);
        let should_queue = slot.replace(job);
        if should_queue {
            let queue = worker_pool();
            lock_recover(&queue.slots).push_back(slot);
            queue.wake.notify_one();
        }
    }

    /// Query cached spans intersecting `[range_start, range_end)`.
    pub fn query(
        &mut self,
        text: &str,
        file_name: &str,
        revision: u64,
        range_start: u32,
        range_end: u32,
    ) -> HighlightSnapshot {
        self.start(text, file_name, revision);
        let start = range_start;
        let end = range_end.max(start);
        let cache = lock_recover(&self.cache);
        let mut lo = 0usize;
        let mut hi = cache.spans.len();
        while lo < hi {
            let mid = (lo + hi) / 2;
            if cache.spans[mid].end <= start {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        let mut spans = Vec::new();
        for span in cache.spans.iter().skip(lo) {
            if span.start >= end {
                break;
            }
            if span.end > start {
                spans.push(span.clone());
            }
        }
        HighlightSnapshot {
            revision: self.revision,
            spans,
            complete: cache.complete,
            truncated: cache.truncated,
        }
    }
}

impl Drop for HighlightHandle {
    fn drop(&mut self) {
        self.cancel.store(true, Ordering::Relaxed);
        self.slot.clear();
    }
}

fn publish(
    cache: &Arc<Mutex<HighlightCache>>,
    buffer: &mut Vec<HighlightSpan>,
    complete: bool,
    truncated: bool,
) {
    if buffer.is_empty() && !complete && !truncated {
        return;
    }
    let mut cache = lock_recover(cache);
    cache.spans.append(buffer);
    if truncated {
        cache.truncated = true;
    }
    if complete {
        cache.complete = true;
    }
}

fn highlight_worker(job: HighlightJob, max_spans: usize) {
    let HighlightJob {
        text,
        provider,
        cache,
        cancel,
    } = job;
    let Some(provider) = provider else {
        lock_recover(&cache).complete = true;
        return;
    };
    if cancel.load(Ordering::Relaxed) {
        return;
    }
    let mut buffer = Vec::with_capacity(PUBLISH_BATCH_SPANS);
    let mut total = 0usize;
    let mut stopped_by_cancel = false;
    let mut truncated = false;
    let mut last_publish = Instant::now();
    let mut emit = |token: SyntaxToken| -> bool {
        if cancel.load(Ordering::Relaxed) {
            stopped_by_cancel = true;
            return false;
        }
        if token.end <= token.start {
            return true;
        }
        if total >= max_spans {
            truncated = true;
            return false;
        }
        buffer.push(HighlightSpan {
            start: token.start,
            end: token.end,
            kind: token.kind,
        });
        total += 1;
        if buffer.len() >= PUBLISH_BATCH_SPANS || last_publish.elapsed() >= PUBLISH_INTERVAL {
            publish(&cache, &mut buffer, false, false);
            last_publish = Instant::now();
            std::thread::yield_now();
        }
        true
    };
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        provider.tokenize(&text, &mut emit);
    }));
    drop(emit);
    if result.is_err() {
        let mut cache = lock_recover(&cache);
        cache.spans.append(&mut buffer);
        cache.complete = true;
        return;
    }
    if stopped_by_cancel || cancel.load(Ordering::Relaxed) {
        return;
    }
    if truncated {
        lock_recover(&cache).truncated = true;
    }
    publish(&cache, &mut buffer, true, truncated);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::SyntaxProvider;
    use std::time::Duration;

    fn wait_snapshot(
        handle: &mut HighlightHandle,
        text: &str,
        file: &str,
        revision: u64,
        start: u32,
        end: u32,
    ) -> HighlightSnapshot {
        let deadline = Instant::now() + Duration::from_secs(3);
        loop {
            let snapshot = handle.query(text, file, revision, start, end);
            if snapshot.complete || Instant::now() >= deadline {
                return snapshot;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
    }

    #[test]
    fn tokenizes_rust_and_converts_utf16_offsets() {
        let text = "// 注释\nlet 中文 = 42;\nfn main() {}";
        let mut handle = HighlightHandle::new(1);
        let snapshot = wait_snapshot(&mut handle, text, "main.rs", 1, 0, u32::MAX);
        assert!(snapshot.complete);
        assert!(snapshot.spans.iter().any(|s| s.kind == TokenKind::Comment));
        assert!(snapshot.spans.iter().any(|s| s.kind == TokenKind::Keyword));
        assert!(snapshot.spans.iter().any(|s| s.kind == TokenKind::Number));
        let fn_start = text.find("fn").unwrap();
        let expected = text[..fn_start].encode_utf16().count() as u32;
        assert!(
            snapshot
                .spans
                .iter()
                .any(|s| s.kind == TokenKind::Keyword && s.start == expected)
        );
    }

    #[test]
    fn range_queries_share_append_only_cache() {
        let text = "fn one() {}\n".repeat(200);
        let mut handle = HighlightHandle::new(1);
        let first = wait_snapshot(&mut handle, &text, "lib.rs", 1, 0, 64);
        assert!(first.complete);
        assert!(!first.spans.is_empty());
        let middle = handle.query(&text, "lib.rs", 1, (text.len() / 2) as u32, u32::MAX);
        assert!(middle.complete);
        assert!(!middle.spans.is_empty());
        let again = handle.query(&text, "lib.rs", 1, 0, 64);
        assert_eq!(again.spans, first.spans);
    }

    #[test]
    fn reset_cancels_and_replaces_revision_cache() {
        let old = "fn old() {}\n".repeat(50);
        let mut handle = HighlightHandle::new(1);
        let first = wait_snapshot(&mut handle, &old, "lib.rs", 1, 0, u32::MAX);
        assert!(!first.spans.is_empty());
        handle.reset(2);
        let new = "let value = 7;";
        let second = wait_snapshot(&mut handle, new, "lib.rs", 2, 0, u32::MAX);
        assert_eq!(second.revision, 2);
        assert!(second.complete);
        assert!(second.spans.iter().any(|s| s.kind == TokenKind::Number));
    }

    struct PanicProvider;

    impl SyntaxProvider for PanicProvider {
        fn id(&self) -> &str {
            "test-panic"
        }

        fn supports(&self, file_name: &str) -> bool {
            file_name == "panic.test"
        }

        fn tokenize(&self, _text: &str, _emit: &mut dyn FnMut(SyntaxToken) -> bool) {
            panic!("provider panic");
        }
    }

    #[test]
    fn provider_panic_settles_complete_state() {
        global_registry().register(Arc::new(PanicProvider));
        let mut handle = HighlightHandle::new(1);
        let snapshot = wait_snapshot(&mut handle, "boom", "panic.test", 1, 0, u32::MAX);
        assert!(snapshot.complete);
        assert!(snapshot.spans.is_empty());
    }

    #[test]
    fn reset_reuses_slot_without_queuing_abandoned_entries() {
        let mut handle = HighlightHandle::new(1);
        for revision in 2..40 {
            handle.reset(revision);
            let snapshot =
                wait_snapshot(&mut handle, "let x = 1;", "lib.rs", revision, 0, u32::MAX);
            assert_eq!(snapshot.revision, revision);
            assert!(snapshot.complete);
        }
    }
}

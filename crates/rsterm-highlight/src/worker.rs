//! Per-page background highlight worker and append-only span cache.

use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use crate::{SyntaxToken, TokenKind, global_registry};

const MAX_HIGHLIGHT_SPANS: usize = 250_000;
const PUBLISH_BATCH_SPANS: usize = 1024;
const PUBLISH_INTERVAL: Duration = Duration::from_millis(8);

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
        match self.state.lock() {
            Ok(mut state) => {
                state.pending = Some(job);
                if state.queued {
                    false
                } else {
                    state.queued = true;
                    true
                }
            }
            Err(_) => false,
        }
    }

    fn clear(&self) {
        if let Ok(mut state) = self.state.lock() {
            state.pending = None;
        }
    }

    fn take(&self) -> Option<HighlightJob> {
        match self.state.lock() {
            Ok(mut state) => {
                state.queued = false;
                state.pending.take()
            }
            Err(_) => None,
        }
    }

    #[cfg(test)]
    fn take_with_hook(&self, hook: impl FnOnce()) -> Option<HighlightJob> {
        match self.state.lock() {
            Ok(mut state) => {
                state.queued = false;
                let job = state.pending.take();
                hook();
                job
            }
            Err(_) => None,
        }
    }
}

/// Shared handle for one page's background highlight worker.
pub struct HighlightHandle {
    revision: u64,
    started: bool,
    cache: Arc<Mutex<HighlightCache>>,
    cancel: Arc<AtomicBool>,
    slot: Arc<WorkSlot>,
}

fn worker_pool() -> &'static Sender<Arc<WorkSlot>> {
    static POOL: OnceLock<Sender<Arc<WorkSlot>>> = OnceLock::new();
    POOL.get_or_init(|| {
        let (tx, rx) = mpsc::channel::<Arc<WorkSlot>>();
        let rx = Arc::new(Mutex::new(rx));
        let workers = std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(4)
            .max(1);
        for index in 0..workers {
            let rx = Arc::clone(&rx);
            let _ = std::thread::Builder::new()
                .name(format!("rsterm-highlight-{index}"))
                .spawn(move || {
                    loop {
                        let slot = {
                            let Ok(guard) = rx.lock() else {
                                return;
                            };
                            match guard.recv() {
                                Ok(slot) => slot,
                                Err(_) => return,
                            }
                        };
                        let Some(job) = slot.take() else {
                            continue;
                        };
                        if job.cancel.load(Ordering::Relaxed) {
                            continue;
                        }
                        highlight_worker(job, MAX_HIGHLIGHT_SPANS);
                    }
                });
        }
        tx
    })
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
        self.cache.lock().map(|c| c.complete).unwrap_or(true)
    }

    /// Drop cached spans and cancel any worker for a new page revision.
    pub fn reset(&mut self, revision: u64) {
        self.cancel.store(true, Ordering::Relaxed);
        self.slot.clear();
        self.revision = revision;
        self.started = false;
        self.cache = Arc::new(Mutex::new(HighlightCache::default()));
        self.cancel = Arc::new(AtomicBool::new(false));
        self.slot = Arc::new(WorkSlot::new());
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
        if should_queue
            && worker_pool().send(slot).is_err()
            && let Ok(mut c) = cache.lock()
        {
            c.complete = true;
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
        let cache = self.cache.lock().unwrap();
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
    if let Ok(mut cache) = cache.lock() {
        cache.spans.append(buffer);
        if truncated {
            cache.truncated = true;
        }
        if complete {
            cache.complete = true;
        }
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
        if let Ok(mut cache) = cache.lock() {
            cache.complete = true;
        }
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
    provider.tokenize(&text, &mut emit);
    drop(emit);
    if stopped_by_cancel || cancel.load(Ordering::Relaxed) {
        return;
    }
    publish(&cache, &mut buffer, true, truncated);
}

#[cfg(test)]
mod tests {
    use super::*;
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

    #[test]
    fn rapid_revisions_keep_only_latest_result() {
        let mut handle = HighlightHandle::new(1);
        for i in 0..100u64 {
            let revision = i + 2;
            let text = format!("let value = {i};");
            handle.reset(revision);
            handle.start(&text, "lib.rs", revision);
        }
        let latest = "let value = 99;";
        let snapshot = wait_snapshot(&mut handle, latest, "lib.rs", 101, 0, u32::MAX);
        assert!(snapshot.complete);
        assert!(!snapshot.truncated);
        assert_eq!(snapshot.revision, 101);
        assert_eq!(snapshot.spans.len(), 3);
        assert!(snapshot.spans.iter().any(|s| s.kind == TokenKind::Keyword));
        assert!(snapshot.spans.iter().any(|s| s.kind == TokenKind::Number));
        assert!(
            handle
                .slot
                .state
                .lock()
                .map(|state| state.pending.is_none())
                .unwrap_or(false)
        );
    }

    #[test]
    fn truncation_is_reported_explicitly() {
        let text = "fn one() {}\n".repeat(20);
        let provider = global_registry().for_file("lib.rs");
        let cache = Arc::new(Mutex::new(HighlightCache::default()));
        let cancel = Arc::new(AtomicBool::new(false));
        highlight_worker(
            HighlightJob {
                text,
                provider,
                cache: Arc::clone(&cache),
                cancel,
            },
            3,
        );
        let cache = cache.lock().unwrap();
        assert!(cache.complete);
        assert!(cache.truncated);
        assert_eq!(cache.spans.len(), 3);
    }

    fn test_job(text: &str) -> HighlightJob {
        HighlightJob {
            text: text.to_string(),
            provider: None,
            cache: Arc::new(Mutex::new(HighlightCache::default())),
            cancel: Arc::new(AtomicBool::new(false)),
        }
    }

    #[test]
    fn replace_during_take_is_requeued_without_lost_wakeup() {
        use std::sync::mpsc;

        let slot = Arc::new(WorkSlot::new());
        assert!(slot.replace(test_job("first")));
        let (take_started_tx, take_started_rx) = mpsc::channel();
        let (proceed_tx, proceed_rx) = mpsc::channel();
        let worker_slot = Arc::clone(&slot);
        let worker = std::thread::spawn(move || {
            worker_slot.take_with_hook(|| {
                take_started_tx.send(()).unwrap();
                proceed_rx.recv().unwrap();
            })
        });
        take_started_rx.recv().unwrap();
        let producer_slot = Arc::clone(&slot);
        let producer = std::thread::spawn(move || producer_slot.replace(test_job("second")));
        // The producer's replace blocks on the same lock while take holds it.
        std::thread::sleep(Duration::from_millis(20));
        proceed_tx.send(()).unwrap();
        assert!(worker.join().unwrap().is_some());
        assert!(producer.join().unwrap());
        let latest = slot.take().expect("replacement job must be queued");
        assert_eq!(latest.text, "second");
        assert!(
            slot.state
                .lock()
                .map(|state| !state.queued && state.pending.is_none())
                .unwrap_or(false)
        );
    }

    #[test]
    fn cancelled_worker_publishes_no_complete_or_spans() {
        let cache = Arc::new(Mutex::new(HighlightCache::default()));
        let cancel = Arc::new(AtomicBool::new(true));
        highlight_worker(
            HighlightJob {
                text: "fn main() {}".into(),
                provider: global_registry().for_file("lib.rs"),
                cache: Arc::clone(&cache),
                cancel,
            },
            250_000,
        );
        let cache = cache.lock().unwrap();
        assert!(!cache.complete);
        assert!(!cache.truncated);
        assert!(cache.spans.is_empty());
    }

    #[test]
    fn registry_supports_custom_providers_and_builtins() {
        let registry = crate::SyntaxRegistry::new();
        registry.register(Arc::new(
            crate::RegexSyntaxProvider::try_new(
                "custom",
                &[".custom"],
                &["magic"],
                r"#[^\n]*",
                false,
                true,
            )
            .unwrap(),
        ));
        let provider = registry.for_file("test.custom").unwrap();
        assert_eq!(provider.id(), "custom");
        let provider = registry.for_file("app.tsx").unwrap();
        assert_eq!(provider.id(), "javascript");
        let fallback = registry.for_file("README.md").unwrap();
        assert_eq!(fallback.id(), "log");
    }
}

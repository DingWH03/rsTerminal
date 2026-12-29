//! Coalesced push notifications from connection/background threads to UI or
//! headless consumers.

use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

type Deliver = Arc<dyn Fn(u32) -> bool + Send + Sync>;

struct Listener {
    id: u64,
    deliver: Deliver,
}

/// Maintains stream/callback listeners; `RepaintNotifier` on connection
/// handles calls [`RuntimeWake::notify_session`] when output/state arrives.
#[derive(Default)]
pub struct RuntimeWake {
    seq: AtomicU64,
    next_listener_id: AtomicU64,
    listeners: Mutex<Vec<Listener>>,
    callbacks: Mutex<Vec<Arc<dyn Fn() + Send + Sync>>>,
    dirty_sessions: Mutex<HashSet<String>>,
    dirty_all: AtomicBool,
}

impl RuntimeWake {
    /// Subscribe a transport sink. `deliver` returns false when the sink is
    /// closed and should be dropped.
    pub fn subscribe_sink(&self, deliver: impl Fn(u32) -> bool + Send + Sync + 'static) {
        let id = self.next_listener_id.fetch_add(1, Ordering::Relaxed);
        let mut listeners = self
            .listeners
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        listeners.push(Listener {
            id,
            deliver: Arc::new(deliver),
        });
    }

    /// Subscribe a headless consumer (for example the Web server tick
    /// scheduler) to the same coalesced wake notifications as Flutter.
    pub fn subscribe_callback(&self, callback: impl Fn() + Send + Sync + 'static) {
        let mut callbacks = self
            .callbacks
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        callbacks.push(Arc::new(callback));
    }

    /// Mark one session as having pending work and broadcast a coalesced wake.
    pub fn notify_session(&self, id: &str) {
        self.dirty_sessions
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .insert(id.to_string());
        self.broadcast();
    }

    /// Take session ids that received connection/background wakeups since the
    /// last tick. `all` is set by generic (non-session) wakeups.
    pub fn take_dirty(&self) -> (HashSet<String>, bool) {
        let all = self.dirty_all.swap(false, Ordering::AcqRel);
        let ids = std::mem::take(
            &mut *self
                .dirty_sessions
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner),
        );
        (ids, all)
    }

    #[cfg(test)]
    pub fn notify(&self) {
        self.dirty_all.store(true, Ordering::Release);
        self.broadcast();
    }

    fn broadcast(&self) {
        let seq = self.seq.fetch_add(1, Ordering::Relaxed).wrapping_add(1) as u32;
        // Clone handles and release the listeners lock before calling sinks so
        // a slow consumer never blocks other connection threads.
        let targets: Vec<(u64, Deliver)> = {
            let listeners = self
                .listeners
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            listeners
                .iter()
                .map(|listener| (listener.id, Arc::clone(&listener.deliver)))
                .collect()
        };
        let mut failed = Vec::new();
        for (id, deliver) in targets {
            if !deliver(seq) {
                failed.push(id);
            }
        }
        if !failed.is_empty() {
            let mut listeners = self
                .listeners
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            listeners.retain(|listener| !failed.contains(&listener.id));
        }
        let callbacks: Vec<Arc<dyn Fn() + Send + Sync>> = {
            let callbacks = self
                .callbacks
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            callbacks.clone()
        };
        for callback in callbacks {
            callback();
        }
    }
}

pub fn attach_runtime_wake_for(
    wake: &Arc<RuntimeWake>,
    repaint: &rsterm_connection::RepaintNotifier,
    session_id: &str,
) {
    let wake = Arc::clone(wake);
    let session_id = session_id.to_string();
    repaint.set_wake(move || wake.notify_session(&session_id));
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn callback_listeners_receive_wake_notifications() {
        let wake = RuntimeWake::default();
        let calls = Arc::new(AtomicUsize::new(0));
        let counter = Arc::clone(&calls);
        wake.subscribe_callback(move || {
            counter.fetch_add(1, Ordering::SeqCst);
        });
        wake.notify();
        wake.notify();
        assert_eq!(calls.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn dirty_sessions_merge_and_drain_once() {
        let wake = RuntimeWake::default();
        wake.notify_session("a");
        wake.notify_session("b");
        wake.notify_session("a");
        let (mut dirty, all) = wake.take_dirty();
        assert!(!all);
        assert_eq!(dirty.len(), 2);
        assert!(dirty.remove("a") && dirty.remove("b"));
        let (dirty, all) = wake.take_dirty();
        assert!(dirty.is_empty());
        assert!(!all);
        wake.notify();
        let (dirty, all) = wake.take_dirty();
        assert!(dirty.is_empty());
        assert!(all);
    }

    #[test]
    fn closed_stream_listener_is_removed() {
        let wake = RuntimeWake::default();
        let calls = Arc::new(AtomicUsize::new(0));
        let counter = Arc::clone(&calls);
        wake.subscribe_sink(move |_| {
            counter.fetch_add(1, Ordering::SeqCst);
            false
        });
        wake.notify();
        wake.notify();
        assert_eq!(calls.load(Ordering::SeqCst), 1);
    }
}

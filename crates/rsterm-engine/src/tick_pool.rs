//! Small persistent worker pool for parallel per-session tick work.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, OnceLock};

type Job = Box<dyn FnOnce() + Send + 'static>;

struct Queue {
    jobs: Mutex<std::collections::VecDeque<Job>>,
    wake: Condvar,
}

/// Bounded worker pool shared by one Engine/tick scheduler.
pub struct TickPool {
    queue: Arc<Queue>,
    shutdown: Arc<AtomicBool>,
}

impl TickPool {
    pub fn new(workers: usize) -> Self {
        let queue = Arc::new(Queue {
            jobs: Mutex::new(std::collections::VecDeque::new()),
            wake: Condvar::new(),
        });
        let shutdown = Arc::new(AtomicBool::new(false));
        for index in 0..workers.max(1) {
            let queue = Arc::clone(&queue);
            let shutdown = Arc::clone(&shutdown);
            std::thread::Builder::new()
                .name(format!("rsterm-tick-{index}"))
                .spawn(move || worker_loop(&queue, &shutdown))
                .expect("spawn tick worker");
        }
        Self { queue, shutdown }
    }

    pub fn default_workers() -> usize {
        std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(2)
            .clamp(2, 4)
    }

    /// Global pool for adapters that do not own a dedicated engine instance.
    pub fn global() -> &'static TickPool {
        static POOL: OnceLock<TickPool> = OnceLock::new();
        POOL.get_or_init(|| TickPool::new(Self::default_workers()))
    }

    pub fn execute(&self, job: impl FnOnce() + Send + 'static) {
        if self.shutdown.load(Ordering::Relaxed) {
            return;
        }
        let mut jobs = self
            .queue
            .jobs
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        jobs.push_back(Box::new(job));
        self.queue.wake.notify_one();
    }
}

fn worker_loop(queue: &Queue, shutdown: &AtomicBool) {
    loop {
        let job = {
            let mut jobs = queue
                .jobs
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            loop {
                if let Some(job) = jobs.pop_front() {
                    break Some(job);
                }
                if shutdown.load(Ordering::Relaxed) {
                    break None;
                }
                jobs = queue
                    .wake
                    .wait(jobs)
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
            }
        };
        let Some(job) = job else {
            break;
        };
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(job));
    }
}

impl Drop for TickPool {
    fn drop(&mut self) {
        self.shutdown.store(true, Ordering::Relaxed);
        let _jobs = self
            .queue
            .jobs
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        self.queue.wake.notify_all();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Condvar, mpsc};
    use std::time::{Duration, Instant};

    #[test]
    fn tick_pool_runs_jobs_concurrently() {
        let pool = TickPool::new(2);
        let state = Arc::new((Mutex::new(0usize), Condvar::new()));
        let (done_tx, done_rx) = mpsc::channel();
        for _ in 0..2 {
            let state = Arc::clone(&state);
            let done_tx = done_tx.clone();
            pool.execute(move || {
                let (lock, cv) = &*state;
                let mut active = lock.lock().unwrap();
                *active += 1;
                if *active >= 2 {
                    cv.notify_all();
                } else {
                    let deadline = Instant::now() + Duration::from_secs(2);
                    while *active < 2 {
                        let now = Instant::now();
                        if now >= deadline {
                            break;
                        }
                        let (guard, _) = cv
                            .wait_timeout(active, deadline.saturating_duration_since(now))
                            .unwrap();
                        active = guard;
                    }
                }
                let _ = done_tx.send(*active);
            });
        }
        drop(done_tx);
        let first = done_rx.recv_timeout(Duration::from_secs(3)).unwrap();
        let second = done_rx.recv_timeout(Duration::from_secs(3)).unwrap();
        assert_eq!((first, second), (2, 2));
    }
}

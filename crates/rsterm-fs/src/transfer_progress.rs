use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

/// Per-file progress entry for the bottom transfer panel.
#[derive(Clone, Default)]
pub struct TransferFileSnapshot {
    pub name: String,
    pub state: String,
    pub progress: f32,
    pub bytes_done: u64,
    pub total_bytes: u64,
}

/// UI-facing transfer progress snapshot (shared with worker threads).
#[derive(Clone, Default)]
pub struct TransferSnapshot {
    pub active: bool,
    pub progress: f32,
    pub label: String,
    pub finished: bool,
    pub status_message: Option<String>,
    pub clear_clipboard: bool,
    pub refresh_remote: bool,
    pub refresh_local_right: bool,
    pub refresh_local_left: bool,
    pub failed: bool,
    pub cancelled: bool,
    pub files: Vec<TransferFileSnapshot>,
    pub pending_files: u32,
}

/// Byte-accurate transfer progress shared between UI and worker threads.
pub struct ByteProgress {
    pub cancel: Arc<AtomicBool>,
    snapshot: Arc<Mutex<TransferSnapshot>>,
    done_bytes: AtomicU64,
    current_file: Mutex<Option<usize>>,
    pub total_bytes: u64,
}

impl ByteProgress {
    pub fn new(
        cancel: Arc<AtomicBool>,
        snapshot: Arc<Mutex<TransferSnapshot>>,
        total_bytes: u64,
    ) -> Arc<Self> {
        Arc::new(Self {
            cancel,
            snapshot,
            done_bytes: AtomicU64::new(0),
            current_file: Mutex::new(None),
            total_bytes: total_bytes.max(1),
        })
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancel.load(Ordering::Relaxed)
    }

    pub fn set_plan(&self, files: &[(String, u64)]) {
        if let Ok(mut s) = self.snapshot.lock() {
            s.files = files
                .iter()
                .map(|(name, size)| TransferFileSnapshot {
                    name: name.clone(),
                    state: "queued".to_string(),
                    progress: 0.0,
                    bytes_done: 0,
                    total_bytes: *size,
                })
                .collect();
            s.pending_files = s.files.len() as u32;
        }
    }

    /// Allocate a per-file progress slot for concurrent transfers.
    pub fn begin_file_token(&self, name: &str, total: u64) -> usize {
        if let Ok(mut s) = self.snapshot.lock() {
            let index = s
                .files
                .iter()
                .position(|f| f.state == "queued" && f.name == name)
                .or_else(|| s.files.iter().position(|f| f.state == "queued"))
                .unwrap_or_else(|| {
                    s.files.push(TransferFileSnapshot {
                        name: name.to_string(),
                        state: "queued".to_string(),
                        progress: 0.0,
                        bytes_done: 0,
                        total_bytes: total,
                    });
                    s.files.len() - 1
                });
            let entry = &mut s.files[index];
            entry.state = "running".to_string();
            entry.progress = 0.0;
            entry.bytes_done = 0;
            if entry.total_bytes == 0 {
                entry.total_bytes = total;
            }
            s.label = name.to_string();
            s.pending_files = s
                .files
                .iter()
                .filter(|f| f.state == "queued" || f.state == "running")
                .count() as u32;
            index
        } else {
            0
        }
    }

    pub fn add_file_bytes(&self, index: usize, n: u64, label: &str) {
        let done = self.done_bytes.fetch_add(n, Ordering::Relaxed) + n;
        let progress = (done as f64 / self.total_bytes as f64) as f32;
        if let Ok(mut s) = self.snapshot.lock() {
            s.progress = progress.clamp(0.0, 1.0);
            s.label = label.to_string();
            if let Some(entry) = s.files.get_mut(index) {
                entry.bytes_done = entry.bytes_done.saturating_add(n);
                if entry.total_bytes > 0 {
                    entry.progress =
                        (entry.bytes_done as f32 / entry.total_bytes as f32).clamp(0.0, 1.0);
                }
            }
        }
    }

    pub fn finish_file_token(&self, index: usize, state: &str) {
        if let Ok(mut s) = self.snapshot.lock() {
            let remaining = if let Some(entry) = s.files.get_mut(index) {
                entry.state = state.to_string();
                if state == "done" {
                    let remaining = entry.total_bytes.saturating_sub(entry.bytes_done);
                    entry.progress = 1.0;
                    entry.bytes_done = entry.total_bytes;
                    remaining
                } else {
                    0
                }
            } else {
                0
            };
            if remaining > 0 {
                let done = self.done_bytes.fetch_add(remaining, Ordering::Relaxed) + remaining;
                s.progress = (done as f64 / self.total_bytes as f64).clamp(0.0, 1.0) as f32;
            }
            s.pending_files = s
                .files
                .iter()
                .filter(|f| f.state == "queued" || f.state == "running")
                .count() as u32;
        }
    }

    pub fn begin_file(&self, name: &str, total: u64) {
        let index = self.begin_file_token(name, total);
        if let Ok(mut current) = self.current_file.lock() {
            *current = Some(index);
        }
    }

    pub fn finish_file(&self, state: &str) {
        let index = self
            .current_file
            .lock()
            .ok()
            .and_then(|mut current| current.take());
        if let Some(index) = index {
            self.finish_file_token(index, state);
        }
    }

    pub fn add_bytes(&self, n: u64, label: &str) {
        let index = self.current_file.lock().ok().and_then(|current| *current);
        if let Some(index) = index {
            self.add_file_bytes(index, n, label);
        } else {
            let done = self.done_bytes.fetch_add(n, Ordering::Relaxed) + n;
            if let Ok(mut s) = self.snapshot.lock() {
                s.progress = (done as f64 / self.total_bytes as f64).clamp(0.0, 1.0) as f32;
                s.label = label.to_string();
            }
        }
    }

    pub fn set_label(&self, label: &str) {
        if let Ok(mut s) = self.snapshot.lock() {
            s.label = label.to_string();
        }
    }
}

pub fn format_bytes(n: u64) -> String {
    const KB: u64 = 1024;
    const MB: u64 = KB * 1024;
    const GB: u64 = MB * 1024;
    if n >= GB {
        format!("{:.2} GB", n as f64 / GB as f64)
    } else if n >= MB {
        format!("{:.2} MB", n as f64 / MB as f64)
    } else if n >= KB {
        format!("{:.1} KB", n as f64 / KB as f64)
    } else {
        format!("{n} B")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn concurrent_file_tokens_track_independent_progress() {
        let snapshot = Arc::new(Mutex::new(TransferSnapshot::default()));
        let cancel = Arc::new(AtomicBool::new(false));
        let progress = ByteProgress::new(cancel, snapshot.clone(), 100);
        progress.set_plan(&[("a.bin".into(), 40), ("b.bin".into(), 60)]);
        let a = progress.begin_file_token("a.bin", 40);
        let b = progress.begin_file_token("b.bin", 60);
        assert_ne!(a, b);
        progress.add_file_bytes(a, 10, "a.bin");
        progress.add_file_bytes(b, 20, "b.bin");
        {
            let snap = snapshot.lock().unwrap();
            assert_eq!(snap.files[a].bytes_done, 10);
            assert_eq!(snap.files[b].bytes_done, 20);
            assert!((snap.progress - 0.30).abs() < 0.001);
        }
        progress.finish_file_token(a, "done");
        progress.finish_file_token(b, "done");
        let snap = snapshot.lock().unwrap();
        assert_eq!(snap.pending_files, 0);
        assert_eq!(snap.files[a].state, "done");
        assert_eq!(snap.files[b].state, "done");
        assert!((snap.progress - 1.0).abs() < 0.001);
    }

    #[test]
    fn tracks_pending_files_and_per_file_progress() {
        let snapshot = Arc::new(Mutex::new(TransferSnapshot::default()));
        let cancel = Arc::new(AtomicBool::new(false));
        let progress = ByteProgress::new(cancel, snapshot.clone(), 100);
        progress.set_plan(&[("a.bin".into(), 40), ("b.bin".into(), 60)]);

        {
            let snap = snapshot.lock().unwrap();
            assert_eq!(snap.pending_files, 2);
            assert_eq!(snap.files.len(), 2);
            assert_eq!(snap.files[0].state, "queued");
        }

        progress.begin_file("a.bin", 40);
        progress.add_bytes(20, "a.bin");
        {
            let snap = snapshot.lock().unwrap();
            assert_eq!(snap.files[0].state, "running");
            assert!((snap.files[0].progress - 0.5).abs() < 0.001);
            assert_eq!(snap.files[0].bytes_done, 20);
            assert_eq!(snap.pending_files, 2);
        }
        progress.finish_file("done");
        progress.begin_file("b.bin", 60);
        progress.add_bytes(60, "b.bin");
        progress.finish_file("done");
        {
            let snap = snapshot.lock().unwrap();
            assert_eq!(snap.pending_files, 0);
            assert_eq!(snap.files[0].progress, 1.0);
            assert_eq!(snap.files[1].progress, 1.0);
            assert_eq!(snap.files[1].state, "done");
            assert_eq!(snap.progress, 1.0);
        }
    }
}

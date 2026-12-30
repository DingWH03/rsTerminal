use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::time::SystemTime;

use super::RepaintNotifier;

#[derive(Clone)]
pub enum SftpStatus {
    Connecting,
    Connected,
    Error(String),
}

#[derive(Debug, Clone)]
pub struct SftpDirEntry {
    pub name: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    pub modified: Option<SystemTime>,
    pub permissions: Option<u32>,
    pub owner: Option<String>,
    pub group: Option<String>,
}

pub type DiskUsageResult = Result<(u64, u64), String>;

impl SftpDirEntry {
    pub fn sort_key(&self) -> (u8, String) {
        (if self.is_dir { 0 } else { 1 }, self.name.to_lowercase())
    }
}

#[derive(Clone, Debug)]
pub struct SftpStatInfo {
    pub path: String,
    pub name: String,
    pub kind: String,
    pub size: u64,
    pub permissions: String,
    pub owner: String,
    pub group: String,
    pub mode: Option<u32>,
    pub modified: String,
}

pub trait SftpProgress: Send + Sync {
    fn is_cancelled(&self) -> bool;
    fn add_bytes(&self, n: u64, label: &str);
    fn set_label(&self, label: &str);
    fn begin_file(&self, _name: &str, _total: u64) {}
    fn finish_file(&self, _state: &str) {}
    /// Concurrent-safe per-file progress hooks.
    fn begin_file_token(&self, name: &str, total: u64) -> usize {
        self.begin_file(name, total);
        0
    }
    fn add_bytes_token(&self, token: usize, n: u64, label: &str) {
        let _ = token;
        self.add_bytes(n, label);
    }
    fn finish_file_token(&self, token: usize, state: &str) {
        let _ = token;
        self.finish_file(state);
    }
}

pub enum SftpRequest {
    List {
        path: String,
        reply: mpsc::SyncSender<Result<Vec<SftpDirEntry>, String>>,
    },
    Upload {
        local: std::path::PathBuf,
        remote: String,
        progress: Option<Arc<dyn SftpProgress>>,
        label: String,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    Download {
        remote: String,
        local: std::path::PathBuf,
        progress: Option<Arc<dyn SftpProgress>>,
        label: String,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    ReadBytes {
        path: String,
        max_bytes: u64,
        reply: mpsc::SyncSender<Result<Vec<u8>, String>>,
    },
    ReadBytesProgress {
        path: String,
        max_bytes: u64,
        progress: Option<Arc<dyn SftpProgress>>,
        reply: mpsc::SyncSender<Result<Vec<u8>, String>>,
    },
    /// Probe whether a remote path is a directory and its file size.
    FileProbe {
        path: String,
        reply: mpsc::SyncSender<Result<(bool, u64), String>>,
    },
    /// Open a persistent sequential read stream for drag-out.
    OpenReadStream {
        stream_id: String,
        path: String,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    /// Read the next bounded chunk from a persistent drag-out stream.
    ReadStream {
        stream_id: String,
        max_bytes: u64,
        reply: mpsc::SyncSender<Result<Vec<u8>, String>>,
    },
    /// Release a persistent drag-out stream.
    CloseReadStream {
        stream_id: String,
    },
    Stat {
        path: String,
        reply: mpsc::SyncSender<Result<SftpStatInfo, String>>,
    },
    PathBytes {
        path: String,
        reply: mpsc::SyncSender<Result<u64, String>>,
    },
    Remove {
        path: String,
        is_dir: bool,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    Mkdir {
        path: String,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    Rename {
        from: String,
        to: String,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    Home {
        reply: mpsc::SyncSender<Result<String, String>>,
    },
    /// Update Unix permission bits and/or owner/group on a remote entry.
    SetMetadata {
        path: String,
        permissions: Option<u32>,
        owner: Option<String>,
        group: Option<String>,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    /// Filesystem total/available bytes for the volume containing `path`.
    DiskUsage {
        path: String,
        reply: mpsc::SyncSender<DiskUsageResult>,
    },
    /// Write raw bytes (agent script deploy on a shared session).
    #[allow(dead_code)]
    WriteBytes {
        remote: String,
        data: Vec<u8>,
        reply: mpsc::SyncSender<Result<(), String>>,
    },
    Shutdown,
}

pub struct SftpEndpoint {
    pub request_tx: mpsc::Sender<SftpRequest>,
    pub status: Arc<Mutex<SftpStatus>>,
    pub repaint: RepaintNotifier,
}

impl SftpEndpoint {
    pub fn new(repaint: RepaintNotifier) -> (Self, mpsc::Receiver<SftpRequest>) {
        let (request_tx, request_rx) = mpsc::channel();
        let status = new_status_handle();
        (
            Self {
                request_tx,
                status,
                repaint,
            },
            request_rx,
        )
    }
}

pub fn new_status_handle() -> Arc<Mutex<SftpStatus>> {
    Arc::new(Mutex::new(SftpStatus::Connecting))
}

pub fn mark_connected(status: &Arc<Mutex<SftpStatus>>) {
    let mut guard = status
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    *guard = SftpStatus::Connected;
}

pub fn mark_error(status: &Arc<Mutex<SftpStatus>>, msg: impl Into<String>) {
    let mut guard = status
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    *guard = SftpStatus::Error(msg.into());
}

pub fn reply_sftp_gone(req: SftpRequest) {
    let err = "shared SFTP unavailable";
    match req {
        SftpRequest::List { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::Upload { reply, .. }
        | SftpRequest::Download { reply, .. }
        | SftpRequest::Remove { reply, .. }
        | SftpRequest::Mkdir { reply, .. }
        | SftpRequest::Rename { reply, .. }
        | SftpRequest::SetMetadata { reply, .. }
        | SftpRequest::WriteBytes { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::ReadBytes { reply, .. } | SftpRequest::ReadBytesProgress { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::FileProbe { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::OpenReadStream { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::ReadStream { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::CloseReadStream { .. } => {}
        SftpRequest::Stat { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::PathBytes { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::DiskUsage { reply, .. } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::Home { reply } => {
            let _ = reply.send(Err(err.into()));
        }
        SftpRequest::Shutdown => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn status_handle_marks_connected_and_error() {
        let status = new_status_handle();
        assert!(matches!(*status.lock().unwrap(), SftpStatus::Connecting));
        mark_error(&status, "boom");
        assert!(matches!(&*status.lock().unwrap(), SftpStatus::Error(msg) if msg == "boom"));
        mark_connected(&status);
        assert!(matches!(*status.lock().unwrap(), SftpStatus::Connected));
    }

    #[test]
    fn reply_sftp_gone_fails_pending_requests() {
        let (tx, rx) = mpsc::sync_channel(1);
        reply_sftp_gone(SftpRequest::List {
            path: "/".into(),
            reply: tx,
        });
        assert_eq!(rx.recv().unwrap().unwrap_err(), "shared SFTP unavailable");

        let (tx, rx) = mpsc::sync_channel(1);
        reply_sftp_gone(SftpRequest::Stat {
            path: "/a".into(),
            reply: tx,
        });
        assert_eq!(rx.recv().unwrap().unwrap_err(), "shared SFTP unavailable");

        let (tx, rx) = mpsc::sync_channel(1);
        reply_sftp_gone(SftpRequest::DiskUsage {
            path: "/".into(),
            reply: tx,
        });
        assert_eq!(rx.recv().unwrap().unwrap_err(), "shared SFTP unavailable");

        let (tx, rx) = mpsc::sync_channel(1);
        reply_sftp_gone(SftpRequest::FileProbe {
            path: "/a".into(),
            reply: tx,
        });
        assert_eq!(rx.recv().unwrap().unwrap_err(), "shared SFTP unavailable");

        let (tx, rx) = mpsc::sync_channel(1);
        reply_sftp_gone(SftpRequest::OpenReadStream {
            stream_id: "s1".into(),
            path: "/a".into(),
            reply: tx,
        });
        assert_eq!(rx.recv().unwrap().unwrap_err(), "shared SFTP unavailable");

        let (tx, rx) = mpsc::sync_channel(1);
        reply_sftp_gone(SftpRequest::ReadStream {
            stream_id: "s1".into(),
            max_bytes: 1024,
            reply: tx,
        });
        assert_eq!(rx.recv().unwrap().unwrap_err(), "shared SFTP unavailable");

        reply_sftp_gone(SftpRequest::CloseReadStream {
            stream_id: "s1".into(),
        });
    }
}

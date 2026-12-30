//! File source resolution, private temp directories and async file-open jobs.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};

use std::time::{Duration, Instant};

use rsterm_connection::SftpProgress;
use rsterm_data::persist::types::ConnectionType;
use rsterm_data::prefs::TextOpenMode;
use rsterm_fs::local as local_fs;
use rsterm_fs::sftp::{SftpClient, join_remote};
use rsterm_session_core::{ActiveSession, FileActivePane, FileManagerSession};

use crate::file_panes::pane_kind;
use crate::state::Catalog;
use crate::text::{
    MAX_TEXT_FILE_BYTES, TEXT_PROBE_BYTES, check_external_open_size, decode_text_file,
    local_file_meta, looks_binary_bytes, remote_file_meta, split_text_pages,
};

trait LockRecover<T> {
    fn lock_recover(&self) -> MutexGuard<'_, T>;
}

impl<T> LockRecover<T> for Mutex<T> {
    fn lock_recover(&self) -> MutexGuard<'_, T> {
        self.lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }
}

pub fn create_private_temp_dir(prefix: &str) -> Result<PathBuf, String> {
    let dir = std::env::temp_dir().join(format!("{prefix}{}", uuid::Uuid::new_v4()));
    let mut builder = std::fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(&dir).map_err(|e| e.to_string())?;
    Ok(dir)
}

pub enum FileSource {
    Local(PathBuf),
    Remote(Arc<SftpClient>, String),
}

/// Resolve local symlinks to their target before opening/saving so relative
/// targets (and links into symlinked parent directories) work consistently.
pub fn resolve_local_source_path(path: PathBuf) -> PathBuf {
    let is_symlink = std::fs::symlink_metadata(&path)
        .map(|meta| meta.file_type().is_symlink())
        .unwrap_or(false);
    if is_symlink {
        std::fs::canonicalize(&path).unwrap_or(path)
    } else {
        path
    }
}

pub fn resolve_file_source(
    fm: &FileManagerSession,
    pane: &str,
    name: &str,
) -> Result<FileSource, String> {
    rsterm_fs::validate_relative_path(name)?;
    match pane_kind(pane) {
        Some(FileActivePane::Remote) => {
            let remote = fm
                .remote
                .as_ref()
                .ok_or_else(|| "no remote pane".to_string())?;
            Ok(FileSource::Remote(
                Arc::clone(&remote.client),
                join_remote(&remote.cwd, name),
            ))
        }
        Some(FileActivePane::LeftLocal) => {
            let left = fm
                .left_local
                .as_ref()
                .ok_or_else(|| "no left pane".to_string())?;
            Ok(FileSource::Local(resolve_local_source_path(
                local_fs::join_path(&left.cwd, name),
            )))
        }
        Some(FileActivePane::Right) => Ok(FileSource::Local(resolve_local_source_path(
            local_fs::join_path(&fm.right.cwd, name),
        ))),
        None => Err("unknown pane".into()),
    }
}

pub fn resolve_terminal_file_source(
    term: &ActiveSession,
    name: &str,
) -> Result<FileSource, String> {
    rsterm_fs::validate_relative_path(name)?;
    let cwd = term
        .core
        .files
        .effective_cwd()
        .ok_or_else(|| "current directory not ready".to_string())?
        .to_string();
    match term.core.conn_type {
        ConnectionType::Local => Ok(FileSource::Local(resolve_local_source_path(
            local_fs::join_path(Path::new(&cwd), name),
        ))),
        ConnectionType::Ssh => {
            let client = term
                .core
                .session_sftp
                .clone()
                .ok_or_else(|| "SFTP not connected".to_string())?;
            Ok(FileSource::Remote(client, join_remote(&cwd, name)))
        }
        _ => Err("this session has no filesystem".into()),
    }
}

pub fn file_source_key(source: &FileSource) -> String {
    match source {
        FileSource::Local(path) => {
            let canonical = path.canonicalize().unwrap_or_else(|_| path.clone());
            format!("local:{}", canonical.display())
        }
        FileSource::Remote(client, path) => {
            format!("remote:{:p}:{}", Arc::as_ptr(client), path)
        }
    }
}

pub fn resolve_text_open_mode(state: &Catalog, mode: &str) -> bool {
    match mode {
        "internal" => true,
        "external" => false,
        _ => matches!(state.prefs.general.text_open_mode, TextOpenMode::Internal),
    }
}

pub const JOB_STAGE_PREPARING: u8 = 0;
pub const JOB_STAGE_READING: u8 = 1;
pub const JOB_STAGE_DECODING: u8 = 2;
pub const JOB_STAGE_DONE: u8 = 3;
pub const JOB_STAGE_ERROR: u8 = 4;
pub const JOB_STAGE_CANCELLED: u8 = 5;

/// Global cap on concurrently running file-open jobs across all sessions.
pub const MAX_CONCURRENT_OPEN_JOBS: usize = 8;

/// Maximum time an unfinished file-open job may make no progress before it is
/// failed and its worker is asked to cancel. Active transfers keep resetting
/// this timer as bytes arrive, so large slow opens are not cut off by age.
pub const OPEN_JOB_IDLE_TIMEOUT: Duration = Duration::from_secs(180);

/// How long a finished open job result stays available for the UI after it
/// completes. Cleanup uses completion time, never the job's original start
/// time, so long-running opens that finish slowly still deliver their result.
pub const OPEN_JOB_RESULT_RETENTION: Duration = Duration::from_secs(300);

pub enum OpenJobPayload {
    Text {
        pages: Vec<String>,
        size: u64,
        modified: String,
        remote: bool,
        path: String,
        client: Option<Arc<SftpClient>>,
    },
    External {
        local_path: PathBuf,
        remote_path: String,
        temp_dir: PathBuf,
        remote: bool,
        size: u64,
        modified: String,
    },
}

pub struct FileOpenJob {
    pub id: String,
    pub session_id: String,
    pub pane: String,
    pub name: String,
    pub remote: bool,
    pub with_chooser: bool,
    pub source_key: String,
    pub stage: AtomicU8,
    pub bytes_done: AtomicU64,
    pub total_bytes: AtomicU64,
    pub cancel: AtomicBool,
    pub done: AtomicBool,
    pub error: Mutex<Option<String>>,
    pub payload: Mutex<Option<OpenJobPayload>>,
    pub created_at: Instant,
    pub completed_at: Mutex<Option<Instant>>,
    pub last_activity: Mutex<Instant>,
}

impl FileOpenJob {
    pub fn new(
        session_id: String,
        pane: String,
        name: String,
        remote: bool,
        with_chooser: bool,
        source_key: String,
    ) -> Arc<Self> {
        Arc::new(Self {
            id: uuid::Uuid::new_v4().to_string(),
            session_id,
            pane,
            name,
            remote,
            with_chooser,
            source_key,
            stage: AtomicU8::new(JOB_STAGE_PREPARING),
            bytes_done: AtomicU64::new(0),
            total_bytes: AtomicU64::new(0),
            cancel: AtomicBool::new(false),
            done: AtomicBool::new(false),
            error: Mutex::new(None),
            payload: Mutex::new(None),
            created_at: Instant::now(),
            completed_at: Mutex::new(None),
            last_activity: Mutex::new(Instant::now()),
        })
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancel.load(Ordering::Relaxed)
    }

    /// Refresh the activity timestamp whenever a job makes observable progress.
    pub fn touch(&self) {
        *self.last_activity.lock_recover() = Instant::now();
    }

    /// True when the job has been unfinished with no progress for `timeout`.
    pub fn is_stalled(&self, timeout: Duration) -> bool {
        self.last_activity.lock_recover().elapsed() >= timeout
    }

    /// True once a finished job's result has waited longer than `retention`.
    pub fn is_result_expired(&self, retention: Duration) -> bool {
        if !self.done.load(Ordering::Acquire) {
            return false;
        }
        self.completed_at
            .lock_recover()
            .is_some_and(|completed| completed.elapsed() >= retention)
    }

    fn mark_done(&self) {
        *self.completed_at.lock_recover() = Some(Instant::now());
        self.done.store(true, Ordering::Release);
    }

    pub fn fail(&self, message: impl Into<String>) {
        if self.done.load(Ordering::Relaxed) {
            return;
        }
        if self.is_cancelled() {
            self.mark_cancelled();
            return;
        }
        *self.error.lock_recover() = Some(message.into());
        self.stage.store(JOB_STAGE_ERROR, Ordering::Relaxed);
        self.mark_done();
    }

    pub fn mark_cancelled(&self) {
        if self.done.load(Ordering::Relaxed) {
            return;
        }
        self.stage.store(JOB_STAGE_CANCELLED, Ordering::Relaxed);
        *self.error.lock_recover() = Some("cancelled".to_string());
        self.mark_done();
    }

    pub fn mark_timed_out(&self) {
        if self.done.load(Ordering::Relaxed) {
            return;
        }
        self.cancel.store(true, Ordering::Relaxed);
        *self.error.lock_recover() = Some("File open timed out".to_string());
        self.stage.store(JOB_STAGE_ERROR, Ordering::Relaxed);
        self.mark_done();
    }

    pub fn complete(&self, payload: OpenJobPayload) {
        if self.done.load(Ordering::Relaxed) || self.is_cancelled() {
            if let OpenJobPayload::External { temp_dir, .. } = &payload
                && !temp_dir.as_os_str().is_empty()
            {
                let _ = std::fs::remove_dir_all(temp_dir);
            }
            if self.is_cancelled() {
                self.mark_cancelled();
            }
            return;
        }
        *self.payload.lock_recover() = Some(payload);
        self.stage.store(JOB_STAGE_DONE, Ordering::Relaxed);
        self.mark_done();
    }

    pub fn discard(&self) -> Option<PathBuf> {
        self.cancel.store(true, Ordering::Relaxed);
        self.payload
            .lock_recover()
            .take()
            .and_then(|payload| match payload {
                OpenJobPayload::External { temp_dir, .. } if !temp_dir.as_os_str().is_empty() => {
                    Some(temp_dir)
                }
                _ => None,
            })
    }
}

pub struct JobSftpProgress {
    job: Arc<FileOpenJob>,
}

impl SftpProgress for JobSftpProgress {
    fn is_cancelled(&self) -> bool {
        self.job.is_cancelled()
    }

    fn add_bytes(&self, n: u64, _label: &str) {
        self.job.bytes_done.fetch_add(n, Ordering::Relaxed);
        self.job.touch();
    }

    fn set_label(&self, _label: &str) {}
}

pub fn run_open_job(job: Arc<FileOpenJob>, source: FileSource, prefer_internal: bool) {
    match source {
        FileSource::Local(path) => run_local_open_job(job, path, prefer_internal),
        FileSource::Remote(client, remote_path) => {
            run_remote_open_job(job, client, remote_path, prefer_internal)
        }
    }
}

pub fn run_local_open_job(job: Arc<FileOpenJob>, path: PathBuf, prefer_internal: bool) {
    use std::io::Read;
    job.touch();
    job.stage.store(JOB_STAGE_READING, Ordering::Relaxed);
    let meta = match std::fs::metadata(&path) {
        Ok(meta) => meta,
        Err(e) => {
            job.fail(e.to_string());
            return;
        }
    };
    if meta.is_dir() {
        job.fail("Not a file");
        return;
    }
    let size = meta.len();
    job.total_bytes.store(size, Ordering::Relaxed);
    let modified = local_file_meta(&path)
        .map(|(_, modified)| modified)
        .unwrap_or_default();
    job.touch();
    if job.is_cancelled() {
        job.mark_cancelled();
        return;
    }
    if prefer_internal && size <= MAX_TEXT_FILE_BYTES {
        let mut file = match std::fs::File::open(&path) {
            Ok(file) => file,
            Err(e) => {
                job.fail(e.to_string());
                return;
            }
        };
        let mut bytes = Vec::with_capacity(size.min(16 * 1024 * 1024) as usize);
        let mut buf = vec![0u8; 64 * 1024];
        let mut binary = false;
        loop {
            if job.is_cancelled() {
                job.mark_cancelled();
                return;
            }
            let n = match file.read(&mut buf) {
                Ok(n) => n,
                Err(e) => {
                    job.fail(e.to_string());
                    return;
                }
            };
            if n == 0 {
                break;
            }
            if bytes.is_empty() && looks_binary_bytes(&buf[..n]) {
                binary = true;
                break;
            }
            if bytes.len().saturating_add(n) as u64 > MAX_TEXT_FILE_BYTES {
                job.fail("File is too large to open".to_string());
                return;
            }
            bytes.extend_from_slice(&buf[..n]);
            job.bytes_done.store(bytes.len() as u64, Ordering::Relaxed);
            job.touch();
        }
        if !binary {
            job.touch();
            job.stage.store(JOB_STAGE_DECODING, Ordering::Relaxed);
            if let Some(content) = decode_text_file(bytes) {
                let pages = split_text_pages(content);
                job.complete(OpenJobPayload::Text {
                    pages,
                    size,
                    modified,
                    remote: false,
                    path: path.display().to_string(),
                    client: None,
                });
                return;
            }
        }
    }
    job.complete(OpenJobPayload::External {
        remote_path: path.display().to_string(),
        local_path: path,
        temp_dir: PathBuf::new(),
        remote: false,
        size,
        modified,
    });
}

pub fn run_remote_open_job(
    job: Arc<FileOpenJob>,
    client: Arc<SftpClient>,
    remote_path: String,
    prefer_internal: bool,
) {
    job.touch();
    job.stage.store(JOB_STAGE_READING, Ordering::Relaxed);
    let (size, modified) = match remote_file_meta(&client, &remote_path) {
        Ok(meta) => meta,
        Err(e) => {
            job.fail(e);
            return;
        }
    };
    job.total_bytes.store(size, Ordering::Relaxed);
    job.touch();
    if job.is_cancelled() {
        job.mark_cancelled();
        return;
    }
    if prefer_internal && size <= MAX_TEXT_FILE_BYTES {
        let probe_len = size.min(TEXT_PROBE_BYTES);
        let probe = if probe_len == 0 {
            Vec::new()
        } else {
            match client.read_bytes(&remote_path, probe_len) {
                Ok(bytes) => bytes,
                Err(e) => {
                    job.fail(e);
                    return;
                }
            }
        };
        job.touch();
        if job.is_cancelled() {
            job.mark_cancelled();
            return;
        }
        if !looks_binary_bytes(&probe) {
            let bytes = if size <= TEXT_PROBE_BYTES {
                job.bytes_done.store(size, Ordering::Relaxed);
                probe
            } else {
                job.bytes_done.store(0, Ordering::Relaxed);
                let progress: Arc<dyn SftpProgress> =
                    Arc::new(JobSftpProgress { job: job.clone() });
                match client.read_bytes_with_progress(&remote_path, size, Some(progress)) {
                    Ok(bytes) => bytes,
                    Err(e) => {
                        if e.contains("cancelled") || job.is_cancelled() {
                            job.mark_cancelled();
                        } else {
                            job.fail(e);
                        }
                        return;
                    }
                }
            };
            job.touch();
            if job.is_cancelled() {
                job.mark_cancelled();
                return;
            }
            job.stage.store(JOB_STAGE_DECODING, Ordering::Relaxed);
            if let Some(content) = decode_text_file(bytes) {
                let pages = split_text_pages(content);
                job.complete(OpenJobPayload::Text {
                    pages,
                    size,
                    modified,
                    remote: true,
                    path: remote_path,
                    client: Some(client),
                });
                return;
            }
        }
    }
    if let Err(error) = check_external_open_size(size) {
        job.fail(error);
        return;
    }
    job.touch();
    let temp_dir = match create_private_temp_dir("rsterm-open-") {
        Ok(dir) => dir,
        Err(error) => {
            job.fail(error);
            return;
        }
    };
    let base = remote_path
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(&remote_path);
    let local_path = temp_dir.join(base);
    if job.is_cancelled() {
        let _ = std::fs::remove_dir_all(&temp_dir);
        job.mark_cancelled();
        return;
    }
    let progress: Arc<dyn SftpProgress> = Arc::new(JobSftpProgress { job: job.clone() });
    let label = format!("Downloading {base}");
    if let Err(e) =
        client.download_with_sftp_progress(&remote_path, &local_path, Some(progress), &label)
    {
        let _ = std::fs::remove_dir_all(&temp_dir);
        if e.contains("cancelled") || job.is_cancelled() {
            job.mark_cancelled();
        } else {
            job.fail(e);
        }
        return;
    }
    if job.is_cancelled() {
        let _ = std::fs::remove_dir_all(&temp_dir);
        job.mark_cancelled();
        return;
    }
    job.bytes_done.store(size, Ordering::Relaxed);
    job.complete(OpenJobPayload::External {
        local_path,
        remote_path,
        temp_dir,
        remote: true,
        size,
        modified,
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    #[test]
    fn private_temp_dir_uses_owner_only_permissions_and_can_be_removed() {
        use std::os::unix::fs::PermissionsExt;
        let dir = create_private_temp_dir("rsterm-test-").expect("temp dir");
        let mode = std::fs::metadata(&dir).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o700);
        std::fs::remove_dir_all(&dir).unwrap();
    }
    #[test]
    fn timed_out_or_cancelled_job_cleans_late_payload_temp_dir() {
        let job = FileOpenJob::new(
            "s1".into(),
            "right".into(),
            "a.txt".into(),
            true,
            false,
            "remote:/a.txt".into(),
        );
        let temp = std::env::temp_dir().join(format!(
            "rsterm-job-cleanup-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&temp).unwrap();
        std::fs::write(temp.join("a.txt"), b"x").unwrap();
        job.mark_timed_out();
        assert!(job.done.load(Ordering::Relaxed));
        assert_eq!(
            job.error.lock_recover().as_deref(),
            Some("File open timed out")
        );
        job.complete(OpenJobPayload::External {
            local_path: temp.join("a.txt"),
            remote_path: "/a.txt".into(),
            temp_dir: temp.clone(),
            remote: true,
            size: 1,
            modified: String::new(),
        });
        assert!(!temp.exists(), "late completion must clean its temp dir");
        assert_eq!(
            job.error.lock_recover().as_deref(),
            Some("File open timed out")
        );
    }
}

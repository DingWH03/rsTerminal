//! Asynchronous file-open jobs and text-edit monitor helpers.

use super::*;

pub(super) const JOB_STAGE_PREPARING: u8 = 0;
pub(super) const JOB_STAGE_READING: u8 = 1;
pub(super) const JOB_STAGE_DECODING: u8 = 2;
pub(super) const JOB_STAGE_DONE: u8 = 3;
pub(super) const JOB_STAGE_ERROR: u8 = 4;
pub(super) const JOB_STAGE_CANCELLED: u8 = 5;

pub(super) enum OpenJobPayload {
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

pub(super) struct FileOpenJob {
    pub(super) id: String,
    pub(super) session_id: String,
    pub(super) pane: String,
    pub(super) name: String,
    pub(super) remote: bool,
    pub(super) with_chooser: bool,
    pub(super) source_key: String,
    pub(super) stage: AtomicU8,
    pub(super) bytes_done: AtomicU64,
    pub(super) total_bytes: AtomicU64,
    pub(super) cancel: AtomicBool,
    pub(super) done: AtomicBool,
    pub(super) error: Mutex<Option<String>>,
    pub(super) payload: Mutex<Option<OpenJobPayload>>,
    pub(super) created_at: Instant,
}

impl FileOpenJob {
    pub(super) fn new(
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
        })
    }

    pub(super) fn is_cancelled(&self) -> bool {
        self.cancel.load(Ordering::Relaxed)
    }

    pub(super) fn fail(&self, message: impl Into<String>) {
        if self.is_cancelled() {
            self.mark_cancelled();
            return;
        }
        *self.error.lock_recover() = Some(message.into());
        self.stage.store(JOB_STAGE_ERROR, Ordering::Relaxed);
        self.done.store(true, Ordering::Relaxed);
    }

    pub(super) fn mark_cancelled(&self) {
        self.stage.store(JOB_STAGE_CANCELLED, Ordering::Relaxed);
        *self.error.lock_recover() = Some("cancelled".to_string());
        self.done.store(true, Ordering::Relaxed);
    }

    pub(super) fn complete(&self, payload: OpenJobPayload) {
        if self.is_cancelled() {
            self.mark_cancelled();
            return;
        }
        *self.payload.lock_recover() = Some(payload);
        self.stage.store(JOB_STAGE_DONE, Ordering::Relaxed);
        self.done.store(true, Ordering::Relaxed);
    }

    pub(super) fn discard(&self) -> Option<PathBuf> {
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

    pub(super) fn snapshot(&self) -> FileOpenJobData {
        let stage = match self.stage.load(Ordering::Relaxed) {
            JOB_STAGE_PREPARING => "preparing",
            JOB_STAGE_READING => "reading",
            JOB_STAGE_DECODING => "decoding",
            JOB_STAGE_DONE => "done",
            JOB_STAGE_ERROR => "error",
            JOB_STAGE_CANCELLED => "cancelled",
            _ => "preparing",
        };
        FileOpenJobData {
            job_id: self.id.clone(),
            session_id: self.session_id.clone(),
            pane: self.pane.clone(),
            name: self.name.clone(),
            remote: self.remote,
            stage: stage.to_string(),
            bytes_done: self.bytes_done.load(Ordering::Relaxed),
            total_bytes: self.total_bytes.load(Ordering::Relaxed),
            cancel_requested: self.is_cancelled(),
            done: self.done.load(Ordering::Relaxed),
            error: self.error.lock_recover().clone(),
        }
    }
}

pub(super) struct JobSftpProgress {
    job: Arc<FileOpenJob>,
}

impl SftpProgress for JobSftpProgress {
    fn is_cancelled(&self) -> bool {
        self.job.is_cancelled()
    }

    fn add_bytes(&self, n: u64, _label: &str) {
        self.job.bytes_done.fetch_add(n, Ordering::Relaxed);
    }

    fn set_label(&self, _label: &str) {}
}

pub(super) struct EditMonitor {
    pub(super) source_key: String,
    pub(super) session_id: String,
    pub(super) name: String,
    pub(super) path: String,
    pub(super) remote: bool,
    pub(super) client: Option<Arc<SftpClient>>,
    pub(super) last_check: Option<Instant>,
    pub(super) checking: bool,
    pub(super) observed_sig: Option<(u64, String)>,
    pub(super) pending_event: Option<String>,
    pub(super) missing: bool,
    pub(super) muted: bool,
}

/// Snapshot active async open jobs in stable order without scanning sessions/docs.
pub(super) fn open_job_snapshots(state: &JobStore) -> Vec<FileOpenJobData> {
    let mut jobs: Vec<FileOpenJobData> = state.jobs.values().map(|job| job.snapshot()).collect();
    jobs.sort_by(|a, b| a.job_id.cmp(&b.job_id));
    jobs
}

pub(super) fn file_source_key(source: &FileSource) -> String {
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

pub(super) fn text_edit_open_data(
    session_id: &str,
    edit: &TextEditState,
    include_content: bool,
) -> FileOpenData {
    let inner = edit.inner.lock_recover();
    FileOpenData {
        kind: "text".into(),
        session_id: session_id.to_string(),
        pane: edit.pane.clone(),
        name: edit.name.clone(),
        local_path: if edit.remote {
            String::new()
        } else {
            edit.path.clone()
        },
        content: if include_content {
            inner.pages.first().cloned().unwrap_or_default()
        } else {
            String::new()
        },
        size: inner.size,
        modified: inner.modified.clone(),
        remote: edit.remote,
        edit_id: edit.id.clone(),
        page_count: inner.pages.len().max(1) as u32,
        page_size: TEXT_PAGE_BYTES as u32,
        page_revision: inner.page_revisions.first().copied().unwrap_or(1),
        ..Default::default()
    }
}

pub(super) fn existing_text_open_data(
    sessions: &SessionRegistry,
    monitors: &MonitorStore,
    source_key: &str,
    pane: &str,
    name: &str,
) -> Option<FileOpenData> {
    for slot in sessions.snapshot() {
        let entry = slot.lock();
        let (session_id, edits): (&str, &[TextEditState]) = match &*entry {
            SessionEntry::Files(fm) => (&fm.id, &fm.text_edits),
            SessionEntry::Terminal(term) => (&term.core.id, &term.core.text_edits),
        };
        for edit in edits {
            let Some(monitor) = monitors.get(&edit.id) else {
                continue;
            };
            if monitor.lock_recover().source_key != source_key {
                continue;
            }
            let inner = edit.inner.lock_recover();
            let page_count = inner.pages.len().max(1) as u32;
            return Some(FileOpenData {
                kind: "text".into(),
                session_id: session_id.to_string(),
                pane: pane.to_string(),
                name: name.to_string(),
                local_path: if edit.remote {
                    String::new()
                } else {
                    edit.path.clone()
                },
                content: inner.pages.first().cloned().unwrap_or_default(),
                size: inner.size,
                modified: inner.modified.clone(),
                remote: edit.remote,
                edit_id: edit.id.clone(),
                page_count,
                page_size: TEXT_PAGE_BYTES as u32,
                page_revision: inner.page_revisions.first().copied().unwrap_or(1),
                ..Default::default()
            });
        }
    }
    None
}

pub(super) fn resolve_text_open_mode(state: &Catalog, mode: &str) -> bool {
    match mode {
        "internal" => true,
        "external" => false,
        _ => matches!(state.prefs.general.text_open_mode, TextOpenMode::Internal),
    }
}

pub(super) fn begin_file_open_locked(
    state: &mut JobStore,
    sessions: &SessionRegistry,
    monitors: &MonitorStore,
    session_id: String,
    pane: String,
    name: String,
    prefer_internal: bool,
    source: Result<FileSource, String>,
) -> FileOpenStartData {
    let source = match source {
        Ok(source) => source,
        Err(e) => {
            return FileOpenStartData {
                status: "error".into(),
                message: Some(e),
                ..Default::default()
            };
        }
    };
    let remote = matches!(source, FileSource::Remote(..));
    let key = file_source_key(&source);
    if prefer_internal
        && let Some(data) = existing_text_open_data(sessions, monitors, &key, &pane, &name)
    {
        return FileOpenStartData {
            status: "existing".into(),
            data: Some(data),
            ..Default::default()
        };
    }
    if let Some(job_id) = state.by_session.get(&session_id)
        && let Some(job) = state.jobs.get(job_id).cloned()
    {
        return FileOpenStartData {
            status: "busy".into(),
            job_id: job.id.clone(),
            job: Some(job.snapshot()),
            message: Some(job.name.clone()),
            ..Default::default()
        };
    }
    if let Some(job) = state
        .jobs
        .values()
        .find(|job| job.source_key == key)
        .cloned()
    {
        return FileOpenStartData {
            status: "busy".into(),
            job_id: job.id.clone(),
            job: Some(job.snapshot()),
            message: Some(job.name.clone()),
            ..Default::default()
        };
    }
    let job = FileOpenJob::new(session_id.clone(), pane, name, remote, false, key);
    let job_id = job.id.clone();
    state.jobs.insert(job_id.clone(), job.clone());
    state.by_session.insert(session_id, job_id.clone());
    let worker_job = job.clone();
    std::thread::spawn(move || run_open_job(worker_job, source, prefer_internal));
    FileOpenStartData {
        status: "started".into(),
        job_id,
        job: Some(job.snapshot()),
        ..Default::default()
    }
}

pub(super) fn run_open_job(job: Arc<FileOpenJob>, source: FileSource, prefer_internal: bool) {
    match source {
        FileSource::Local(path) => run_local_open_job(job, path, prefer_internal),
        FileSource::Remote(client, remote_path) => {
            run_remote_open_job(job, client, remote_path, prefer_internal)
        }
    }
}

pub(super) fn run_local_open_job(job: Arc<FileOpenJob>, path: PathBuf, prefer_internal: bool) {
    use std::io::Read;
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
        }
        if !binary {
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

pub(super) fn run_remote_open_job(
    job: Arc<FileOpenJob>,
    client: Arc<SftpClient>,
    remote_path: String,
    prefer_internal: bool,
) {
    job.stage.store(JOB_STAGE_READING, Ordering::Relaxed);
    let (size, modified) = match remote_file_meta(&client, &remote_path) {
        Ok(meta) => meta,
        Err(e) => {
            job.fail(e);
            return;
        }
    };
    job.total_bytes.store(size, Ordering::Relaxed);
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

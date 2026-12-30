//! Asynchronous file-open job projection and text-edit monitor helpers.

use super::*;

pub(super) fn file_open_job_snapshot(job: &FileOpenJob) -> FileOpenJobData {
    let stage = match job.stage.load(Ordering::Relaxed) {
        JOB_STAGE_PREPARING => "preparing",
        JOB_STAGE_READING => "reading",
        JOB_STAGE_DECODING => "decoding",
        JOB_STAGE_DONE => "done",
        JOB_STAGE_ERROR => "error",
        JOB_STAGE_CANCELLED => "cancelled",
        _ => "preparing",
    };
    FileOpenJobData {
        job_id: job.id.clone(),
        session_id: job.session_id.clone(),
        pane: job.pane.clone(),
        name: job.name.clone(),
        remote: job.remote,
        stage: stage.to_string(),
        bytes_done: job.bytes_done.load(Ordering::Relaxed),
        total_bytes: job.total_bytes.load(Ordering::Relaxed),
        cancel_requested: job.is_cancelled(),
        done: job.done.load(Ordering::Relaxed),
        error: job.error.lock_recover().clone(),
    }
}

/// Snapshot active async open jobs in stable order without scanning sessions/docs.
pub(super) fn open_job_snapshots(state: &JobStore) -> Vec<FileOpenJobData> {
    let mut jobs: Vec<FileOpenJobData> = state
        .jobs
        .values()
        .map(|job| file_open_job_snapshot(job))
        .collect();
    jobs.sort_by(|a, b| a.job_id.cmp(&b.job_id));
    jobs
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
            job: Some(file_open_job_snapshot(&job)),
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
            job: Some(file_open_job_snapshot(&job)),
            message: Some(job.name.clone()),
            ..Default::default()
        };
    }
    let active_jobs = state
        .jobs
        .values()
        .filter(|job| !job.done.load(Ordering::Relaxed))
        .count();
    if active_jobs >= MAX_CONCURRENT_OPEN_JOBS {
        return FileOpenStartData {
            status: "error".into(),
            message: Some("Too many files are opening at once; wait for one to finish.".into()),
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
        job: Some(file_open_job_snapshot(&job)),
        ..Default::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn concurrent_open_jobs_are_globally_capped() {
        let mut state = JobStore::new();
        for index in 0..MAX_CONCURRENT_OPEN_JOBS {
            let job = FileOpenJob::new(
                format!("session-{index}"),
                "right".into(),
                format!("file-{index}.txt"),
                false,
                false,
                format!("local:/tmp/file-{index}.txt"),
            );
            state.jobs.insert(job.id.clone(), job);
        }
        let sessions = SessionRegistry::new();
        let monitors = HashMap::new();
        let result = begin_file_open_locked(
            &mut state,
            &sessions,
            &monitors,
            "new-session".into(),
            "right".into(),
            "new-file.txt".into(),
            true,
            Ok(FileSource::Local(PathBuf::from("/tmp/new-file.txt"))),
        );
        assert_eq!(result.status, "error");
        assert!(
            result
                .message
                .unwrap_or_default()
                .contains("Too many files")
        );
        assert_eq!(state.jobs.len(), MAX_CONCURRENT_OPEN_JOBS);
    }
}

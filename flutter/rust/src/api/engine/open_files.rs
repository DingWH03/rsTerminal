//! Asynchronous text/external file-open jobs and editor snapshot handoff.

use super::*;

impl Engine {
    // ───────────────────────── asynchronous file open ─────────────────────────

    /// Shared editor window snapshot: open text documents + open jobs.
    pub fn editor_snapshot(&self) -> EditorSnapshotData {
        let mut documents = Vec::new();
        for slot in self.sessions.snapshot() {
            let entry = slot.lock();
            match &*entry {
                SessionEntry::Files(fm) => {
                    for edit in &fm.text_edits {
                        documents.push(text_edit_open_data(&fm.id, edit, false));
                    }
                }
                SessionEntry::Terminal(term) => {
                    for edit in &term.core.text_edits {
                        documents.push(text_edit_open_data(&term.core.id, edit, false));
                    }
                }
            }
        }
        let jobs = {
            let jobs = self.jobs.lock_recover();
            open_job_snapshots(&jobs)
        };
        EditorSnapshotData { documents, jobs }
    }

    /// Cheap poll payload for active file-open jobs.
    pub fn open_jobs(&self) -> Vec<FileOpenJobData> {
        open_job_snapshots(&self.jobs.lock_recover())
    }

    /// Begin opening a file from a terminal sidebar file list. Serialized per session.
    pub fn begin_terminal_file_open(
        &self,
        id: String,
        name: String,
        open_mode: String,
    ) -> FileOpenStartData {
        let catalog = self.catalog_snapshot();
        let prefer_internal = resolve_text_open_mode(&catalog, &open_mode);
        let source = match self.sessions.get(&id) {
            Some(slot) => {
                let entry = slot.lock();
                match entry.as_terminal() {
                    Some(term) => resolve_terminal_file_source(term, &name),
                    None => Err("session not found".to_string()),
                }
            }
            None => Err("session not found".to_string()),
        };
        let mut jobs = self.jobs.lock_recover();
        let monitors = self.monitors.lock_recover();
        begin_file_open_locked(
            &mut jobs,
            &self.sessions,
            &monitors,
            id,
            "terminal".to_string(),
            name,
            prefer_internal,
            source,
        )
    }

    /// Begin opening a file from a file-manager pane. Serialized per session.
    pub fn begin_files_open(
        &self,
        id: String,
        pane: String,
        name: String,
        open_mode: String,
    ) -> FileOpenStartData {
        let catalog = self.catalog_snapshot();
        let prefer_internal = resolve_text_open_mode(&catalog, &open_mode);
        let source = match self.sessions.get(&id) {
            Some(slot) => {
                let entry = slot.lock();
                match entry.as_files() {
                    Some(fm) => resolve_file_source(fm, &pane, &name),
                    None => Err("file session not found".to_string()),
                }
            }
            None => Err("file session not found".to_string()),
        };
        let mut jobs = self.jobs.lock_recover();
        let monitors = self.monitors.lock_recover();
        begin_file_open_locked(
            &mut jobs,
            &self.sessions,
            &monitors,
            id,
            pane,
            name,
            prefer_internal,
            source,
        )
    }

    /// Fetch the completed open result. Registers the text edit session or
    /// external-open tracking and removes the job.
    pub fn take_file_open_result(&self, job_id: String, include_content: bool) -> FileOpenData {
        let job = {
            let mut jobs = self.jobs.lock_recover();
            let Some(job) = jobs.jobs.get(&job_id).cloned() else {
                return file_open_error("", "", "open job not found");
            };
            if !job.done.load(Ordering::Relaxed) {
                return file_open_error(&job.pane, &job.name, "file open is still in progress");
            }
            jobs.jobs.remove(&job_id);
            if jobs.by_session.get(&job.session_id) == Some(&job_id) {
                jobs.by_session.remove(&job.session_id);
            }
            job
        };
        if let Some(err) = job.error.lock_recover().clone() {
            return file_open_error(&job.pane, &job.name, &err);
        }
        let payload = job.payload.lock_recover().take();
        let Some(payload) = payload else {
            return file_open_error(&job.pane, &job.name, "file open produced no result");
        };
        match payload {
            OpenJobPayload::Text {
                pages,
                size,
                modified,
                remote,
                path,
                client,
            } => {
                let first_page = if include_content {
                    pages.first().cloned().unwrap_or_default()
                } else {
                    String::new()
                };
                let page_count = pages.len().max(1) as u32;
                let edit_id = uuid::Uuid::new_v4().to_string();
                let monitor_client = if remote { client.clone() } else { None };
                let edit = TextEditState {
                    id: edit_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    remote,
                    path: path.clone(),
                    client,
                    inner: Arc::new(Mutex::new(TextEditInner::new(
                        pages,
                        size,
                        modified.clone(),
                    ))),
                };
                if let Ok(mut inner) = edit.inner.lock() {
                    inner.start_page_highlight(0, &edit.name);
                }
                let inserted = if let Some(slot) = self.sessions.get(&job.session_id) {
                    let mut entry = slot.lock();
                    match &mut *entry {
                        SessionEntry::Files(fm) => {
                            fm.text_edits.push(edit);
                            true
                        }
                        SessionEntry::Terminal(term) => {
                            term.core.text_edits.push(edit);
                            true
                        }
                    }
                } else {
                    false
                };
                if !inserted {
                    return file_open_error(&job.pane, &job.name, "session not found");
                }
                self.monitors.lock_recover().insert(
                    edit_id.clone(),
                    Arc::new(Mutex::new(EditMonitor {
                        source_key: job.source_key.clone(),
                        session_id: job.session_id.clone(),
                        name: job.name.clone(),
                        path: path.clone(),
                        remote,
                        client: monitor_client,
                        last_check: Some(Instant::now()),
                        checking: false,
                        observed_sig: Some((size, modified.clone())),
                        pending_event: None,
                        missing: false,
                        muted: false,
                    })),
                );
                FileOpenData {
                    kind: "text".into(),
                    session_id: job.session_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    local_path: if remote { String::new() } else { path },
                    content: first_page,
                    size,
                    modified,
                    remote,
                    edit_id,
                    page_count,
                    page_size: TEXT_PAGE_BYTES as u32,
                    page_revision: 1,
                    ..Default::default()
                }
            }
            OpenJobPayload::External {
                local_path,
                remote_path,
                temp_dir,
                remote,
                size,
                modified,
            } => {
                let Some(slot) = self.sessions.get(&job.session_id) else {
                    if !temp_dir.as_os_str().is_empty() {
                        let _ = std::fs::remove_dir_all(&temp_dir);
                    }
                    return file_open_error(&job.pane, &job.name, "session not found");
                };
                let (is_terminal, existing) = {
                    let entry = slot.lock();
                    let is_terminal = matches!(&*entry, SessionEntry::Terminal(_));
                    let existing = if !remote {
                        match &*entry {
                            SessionEntry::Terminal(term) => term
                                .core
                                .external_opens
                                .iter()
                                .find(|o| !o.remote && o.local_path == local_path)
                                .map(|o| o.id.clone()),
                            SessionEntry::Files(fm) => fm
                                .external_opens
                                .iter()
                                .find(|o| !o.remote && o.local_path == local_path)
                                .map(|o| o.id.clone()),
                        }
                    } else {
                        None
                    };
                    (is_terminal, existing)
                };
                if !remote && let Some(open_id) = existing {
                    let _ = rsterm_platform::open::open_file(&local_path, job.with_chooser);
                    return FileOpenData {
                        kind: "external".into(),
                        session_id: job.session_id.clone(),
                        pane: job.pane.clone(),
                        name: job.name.clone(),
                        local_path: local_path.display().to_string(),
                        remote: false,
                        open_id,
                        ..Default::default()
                    };
                }
                if let Err(e) = rsterm_platform::open::open_file(&local_path, job.with_chooser) {
                    if !temp_dir.as_os_str().is_empty() {
                        let _ = std::fs::remove_dir_all(&temp_dir);
                    }
                    return file_open_error(&job.pane, &job.name, &e);
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let baseline = local_file_sig(&local_path).ok();
                let state = ExternalOpenState {
                    id: open_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    remote_path: if remote {
                        remote_path
                    } else {
                        local_path.display().to_string()
                    },
                    local_path: local_path.clone(),
                    temp_dir,
                    remote,
                    remote_size: size,
                    remote_modified: modified.clone(),
                    local_baseline: baseline,
                };
                {
                    let mut entry = slot.lock();
                    if is_terminal {
                        if let SessionEntry::Terminal(term) = &mut *entry {
                            term.core.external_opens.push(state);
                        }
                    } else if let SessionEntry::Files(fm) = &mut *entry {
                        fm.external_opens.push(state);
                    }
                }
                FileOpenData {
                    kind: "external".into(),
                    session_id: job.session_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    local_path: local_path.display().to_string(),
                    content: String::new(),
                    size,
                    modified,
                    remote,
                    open_id,
                    edit_id: String::new(),
                    page_count: 0,
                    page_size: 0,
                    page_revision: 0,
                    message: None,
                }
            }
        }
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn cancel_file_open(&self, job_id: String) -> OpResult {
        let temp_dir = {
            let mut jobs = self.jobs.lock_recover();
            if let Some(job) = jobs.jobs.remove(&job_id) {
                let session_id = job.session_id.clone();
                if jobs.by_session.get(&session_id) == Some(&job_id) {
                    jobs.by_session.remove(&session_id);
                }
                job.discard()
            } else {
                None
            }
        };
        if let Some(dir) = temp_dir {
            let _ = std::fs::remove_dir_all(dir);
        }
        ok_result()
    }

    /// Stop monitoring one open edit for external changes until it is closed.
    pub fn mute_text_edit_monitor(&self, session_id: String, edit_id: String) -> OpResult {
        let monitors = self.monitors.lock_recover();
        let Some(monitor) = monitors.get(&edit_id) else {
            return err_result("text edit session not found");
        };
        let mut m = monitor.lock_recover();
        if m.session_id != session_id {
            return err_result("text edit session not found");
        }
        m.muted = true;
        m.pending_event = None;
        ok_result()
    }

    /// Reload an open text edit from its source file (after an external change).
    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_text_reload(&self, id: String, edit_id: String) -> FileOpenData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return file_open_error("", "", "text edit session not found");
        };
        let result = if handle.remote {
            let Some(client) = handle.client.as_ref() else {
                return file_open_error(&handle.pane, &handle.name, "no remote connection");
            };
            match remote_file_meta(client, &handle.path) {
                Ok((size, modified)) => {
                    if size > MAX_TEXT_FILE_BYTES {
                        return file_open_error(&handle.pane, &handle.name, "file is too large");
                    }
                    match read_remote_text(client, &handle.path, size) {
                        Ok(Some(content)) => Ok((content, size, modified)),
                        Ok(None) => Err("file is not valid text".to_string()),
                        Err(e) => Err(e),
                    }
                }
                Err(e) => Err(e),
            }
        } else {
            match local_file_meta(Path::new(&handle.path)) {
                Ok((size, modified)) => {
                    if size > MAX_TEXT_FILE_BYTES {
                        return file_open_error(&handle.pane, &handle.name, "file is too large");
                    }
                    match read_local_text(Path::new(&handle.path), size) {
                        Ok(Some(content)) => Ok((content, size, modified)),
                        Ok(None) => Err("file is not valid text".to_string()),
                        Err(e) => Err(e),
                    }
                }
                Err(e) => Err(e),
            }
        };
        let (content, size, modified) = match result {
            Ok(v) => v,
            Err(e) => {
                let message: &str = e.as_str();
                return file_open_error(&handle.pane, &handle.name, message);
            }
        };
        let pages = split_text_pages(content);
        let first_page = pages.first().cloned().unwrap_or_default();
        let page_count = pages.len() as u32;
        let page_revision = {
            let mut inner = handle.inner.lock_recover();
            inner.replace_pages(pages);
            inner.size = size;
            inner.modified = modified.clone();
            inner.start_page_highlight(0, &handle.name);
            inner.page_revisions.first().copied().unwrap_or(1)
        };
        let monitors = self.monitors.lock_recover();
        if let Some(monitor) = monitors.get(&edit_id) {
            let mut m = monitor.lock_recover();
            m.observed_sig = Some((size, modified.clone()));
            m.pending_event = None;
            m.missing = false;
        }
        FileOpenData {
            kind: "text".into(),
            session_id: id.clone(),
            pane: handle.pane.clone(),
            name: handle.name.clone(),
            local_path: if handle.remote {
                String::new()
            } else {
                handle.path.clone()
            },
            content: first_page,
            size,
            modified,
            remote: handle.remote,
            edit_id,
            page_count,
            page_size: TEXT_PAGE_BYTES as u32,
            page_revision,
            ..Default::default()
        }
    }
}

impl Engine {
    pub async fn cancel_file_open_offload(&self, job_id: String) -> OpResult {
        let engine = self.clone();
        super::offload(move || engine.cancel_file_open(job_id)).await
    }

    pub async fn files_text_reload_offload(&self, id: String, edit_id: String) -> FileOpenData {
        let engine = self.clone();
        super::offload(move || engine.files_text_reload(id, edit_id)).await
    }
}

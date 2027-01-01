//! `ENGINE-FILES-*`: local file-manager operations moved outside the state lock.

use super::super::*;
use super::{TempDir, test_engine};

/// `ENGINE-FILES-01`: local create/rename/delete mutate the filesystem, reject
/// traversal names, bump the session revision, and `close_session` removes
/// external-open temp directories after releasing state.
#[test]
fn local_file_operations_update_filesystem_and_close_cleans_temp() {
    let dir = TempDir::new("files");
    let work = dir.path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    std::fs::write(work.join("remove-me.txt"), "x").unwrap();

    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let revision_before = engine.files_revision(session_id.clone());

    // Operations target the right local pane and must update the real filesystem.
    let created = engine.files_create_dir(session_id.clone(), "right".into(), "newdir".into());
    assert!(created.ok, "{:?}", created.message);
    assert!(work.join("newdir").is_dir());

    let rejected = engine.files_create_dir(session_id.clone(), "right".into(), "../escape".into());
    assert!(!rejected.ok);
    assert!(!dir.path().join("escape").exists());

    let renamed = engine.files_rename(
        session_id.clone(),
        "right".into(),
        "newdir".into(),
        "renamed".into(),
    );
    assert!(renamed.ok, "{:?}", renamed.message);
    assert!(!work.join("newdir").exists());
    assert!(work.join("renamed").is_dir());

    let deleted = engine.files_delete(
        session_id.clone(),
        "right".into(),
        vec!["renamed".into(), "remove-me.txt".into()],
    );
    assert!(deleted.ok, "{:?}", deleted.message);
    assert!(!work.join("renamed").exists());
    assert!(!work.join("remove-me.txt").exists());
    assert!(engine.files_revision(session_id.clone()) > revision_before);

    // Attach an external-open temp directory and verify close_session removes
    // it after dropping the state lock.
    let external_temp = dir.path().join("external-open-temp");
    std::fs::create_dir_all(&external_temp).unwrap();
    std::fs::write(external_temp.join("copy.txt"), "temp").unwrap();
    let drag_temp = dir.path().join("drag-temp");
    std::fs::create_dir_all(&drag_temp).unwrap();
    std::fs::write(drag_temp.join("materialized.txt"), "drag").unwrap();
    engine.track_drag_temp_dir(&session_id, &drag_temp);
    {
        let slot = engine
            .sessions
            .get(&session_id)
            .expect("file manager session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file manager session");
        fm.external_opens.push(ExternalOpenState {
            id: "external-open".into(),
            pane: "right".into(),
            name: "copy.txt".into(),
            remote_path: String::new(),
            local_path: external_temp.join("copy.txt"),
            temp_dir: external_temp.clone(),
            remote: false,
            remote_size: 0,
            remote_modified: String::new(),
            local_baseline: None,
        });
    }

    let closed = engine.close_session(session_id.clone());
    assert!(closed.ok, "{:?}", closed.message);
    assert!(!external_temp.exists());
    assert!(!drag_temp.exists());
    assert!(engine.sessions().is_empty());
    let after_close = engine.files_create_dir(session_id, "right".into(), "late".into());
    assert!(!after_close.ok);
    assert!(
        after_close
            .message
            .unwrap_or_default()
            .contains("not found")
    );
}

/// `ENGINE-FILES-05`: local pane enumeration runs on background threads and
/// is committed by later ticks without holding the Engine lock during I/O.
#[test]
fn local_pane_listing_completes_asynchronously() {
    let dir = TempDir::new("async-local-listing");
    let work = dir.path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    std::fs::write(work.join("visible.txt"), "x").unwrap();
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let id = opened.id.expect("file manager session id");

    let deadline = Instant::now() + Duration::from_secs(2);
    let mut loaded = false;
    while Instant::now() < deadline {
        engine.tick();
        if let Some(frame) = engine.files_frame(id.clone()) {
            let right = frame
                .panes
                .iter()
                .find(|pane| pane.pane == "right")
                .expect("right pane");
            if !right.loading
                && right
                    .entries
                    .iter()
                    .any(|entry| entry.name == "visible.txt")
            {
                loaded = true;
                break;
            }
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    assert!(loaded, "local pane listing never completed");
}

/// `ENGINE-FILES-08`: local navigation enumerates the directory before
/// locking the session slot, so a session lock held by a long tick/operation
/// cannot make a failed/blocked navigation freeze other work.
#[test]
fn files_navigate_local_error_does_not_wait_for_session_lock() {
    let dir = TempDir::new("navigate-lock");
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(dir.path().to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let slot = engine
        .sessions
        .get(&session_id)
        .expect("file manager session");
    let _guard = slot.lock();
    let missing = dir.path().join("does-not-exist");
    let (tx, rx) = std::sync::mpsc::channel();
    let worker_engine = engine.clone();
    let worker_id = session_id.clone();
    std::thread::spawn(move || {
        let result = worker_engine.files_navigate(
            worker_id,
            "right".into(),
            missing.to_string_lossy().into_owned(),
        );
        let _ = tx.send(result);
    });
    let result = rx
        .recv_timeout(Duration::from_secs(2))
        .expect("local filesystem error must be reported without waiting for the session lock");
    assert!(!result.ok);
    drop(_guard);
    assert!(engine.sessions().iter().any(|s| s.id == session_id));
}

/// `ENGINE-FILES-10`: external-open polling probes local files before taking
/// the session lock and acknowledges local changes once.
#[test]
fn files_poll_external_updates_local_baseline_once() {
    let dir = TempDir::new("poll-external");
    let work = dir.path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    let file = work.join("ext.txt");
    std::fs::write(&file, b"hello").unwrap();
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let id = opened.id.expect("file manager session id");
    {
        let slot = engine.sessions.get(&id).expect("file session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file session");
        fm.external_opens.push(ExternalOpenState {
            id: "ext-1".into(),
            pane: "right".into(),
            name: "ext.txt".into(),
            remote_path: String::new(),
            local_path: file.clone(),
            temp_dir: PathBuf::new(),
            remote: false,
            remote_size: 0,
            remote_modified: String::new(),
            local_baseline: Some((0, None)),
        });
    }
    let first = engine.files_poll_external(id.clone());
    assert_eq!(first.len(), 1);
    assert!(first[0].modified);
    let second = engine.files_poll_external(id);
    assert_eq!(second.len(), 1);
    assert!(!second[0].modified);
}

/// `ENGINE-FILES-11`: unfinished open jobs stalled without progress are
/// failed once and surfaced to the UI, retained for result pickup, then
/// removed only after the completion retention window.
#[test]
fn stalled_open_job_times_out_and_is_retained_for_result_pickup() {
    let dir = TempDir::new("open-job-timeout");
    let engine = test_engine(&dir.path().join("config"));
    let mut job = FileOpenJob::new(
        "session-1".into(),
        "right".into(),
        "slow.bin".into(),
        true,
        false,
        "remote:/slow.bin".into(),
    );
    Arc::get_mut(&mut job).expect("unique job").created_at =
        Instant::now() - Duration::from_secs(3600);
    *job.last_activity.lock().unwrap() =
        Instant::now() - OPEN_JOB_IDLE_TIMEOUT - Duration::from_secs(1);
    let job_id = job.id.clone();
    let job_handle = job.clone();
    {
        let mut jobs = engine.jobs.lock_recover();
        jobs.jobs.insert(job_id.clone(), job);
        jobs.by_session.insert("session-1".into(), job_id.clone());
    }
    let delta = engine.tick();
    let reported = delta
        .file_open_jobs
        .iter()
        .find(|job| job.job_id == job_id)
        .expect("timed-out job should be reported on this tick");
    assert_eq!(reported.stage, "error");
    assert_eq!(reported.error.as_deref(), Some("File open timed out"));
    assert!(reported.done);
    let next = engine.tick();
    assert!(
        next.file_open_jobs.iter().any(|job| job.job_id == job_id),
        "timed-out result should remain available for pickup"
    );
    *job_handle.completed_at.lock().unwrap() =
        Some(Instant::now() - OPEN_JOB_RESULT_RETENTION - Duration::from_secs(1));
    let expired = engine.tick();
    assert!(
        expired
            .file_open_jobs
            .iter()
            .all(|job| job.job_id != job_id),
        "expired completed job should be removed"
    );
}

/// `ENGINE-FILES-13`: an open job that ran longer than the result retention
/// window still surfaces its completion when it finishes; cleanup must use
/// completion time rather than the original creation time.
#[test]
fn long_running_job_completion_is_reported_before_cleanup() {
    let dir = TempDir::new("open-job-long-complete");
    let engine = test_engine(&dir.path().join("config"));
    let mut job = FileOpenJob::new(
        "session-1".into(),
        "right".into(),
        "slow.txt".into(),
        true,
        false,
        "remote:/slow.txt".into(),
    );
    Arc::get_mut(&mut job).expect("unique job").created_at =
        Instant::now() - Duration::from_secs(3600);
    let job_id = job.id.clone();
    job.complete(OpenJobPayload::Text {
        pages: vec!["done".into()],
        size: 4,
        modified: String::new(),
        remote: true,
        path: "/slow.txt".into(),
        client: None,
    });
    {
        let mut jobs = engine.jobs.lock_recover();
        jobs.jobs.insert(job_id.clone(), job);
        jobs.by_session.insert("session-1".into(), job_id.clone());
    }
    let delta = engine.tick();
    let reported = delta
        .file_open_jobs
        .iter()
        .find(|job| job.job_id == job_id)
        .expect("slow completed job must be reported before cleanup");
    assert!(reported.done);
    assert_eq!(reported.stage, "done");
}

/// `ENGINE-FILES-12`: a long-running open job that keeps reporting progress is
/// not timed out just because its total age exceeds the idle threshold.
#[test]
fn actively_progressing_open_job_is_not_timed_out() {
    let dir = TempDir::new("open-job-active");
    let engine = test_engine(&dir.path().join("config"));
    let mut job = FileOpenJob::new(
        "session-1".into(),
        "right".into(),
        "large.bin".into(),
        true,
        false,
        "remote:/large.bin".into(),
    );
    Arc::get_mut(&mut job).expect("unique job").created_at =
        Instant::now() - Duration::from_secs(3600);
    let job_id = job.id.clone();
    {
        let mut jobs = engine.jobs.lock_recover();
        jobs.jobs.insert(job_id.clone(), job.clone());
        jobs.by_session.insert("session-1".into(), job_id.clone());
    }
    job.touch();
    let delta = engine.tick();
    let reported = delta
        .file_open_jobs
        .iter()
        .find(|reported| reported.job_id == job_id)
        .expect("active job remains listed");
    assert!(!reported.done);
    assert!(reported.error.is_none());
    assert!(!job.done.load(Ordering::Relaxed));
}

/// `ENGINE-FILES-02`: grid directory previews are bounded per directory and
/// per batch while still reporting accurate total counts and per-path errors.
#[test]
fn preview_children_is_bounded_and_reports_counts() {
    let dir = TempDir::new("preview");
    let work = dir.path().join("work");
    let folder = work.join("folder");
    std::fs::create_dir_all(&folder).unwrap();
    for name in ["d.txt", "b.txt", "c.txt", "a.txt", ".hidden.txt"] {
        std::fs::write(folder.join(name), "x").unwrap();
    }
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let folder_path = folder.to_string_lossy().into_owned();
    let missing_path = work.join("missing").to_string_lossy().into_owned();

    let previews = engine.files_preview_children(
        session_id.clone(),
        "right".into(),
        vec![
            folder_path.clone(),
            missing_path.clone(),
            folder_path.clone(),
        ],
        2,
    );
    assert_eq!(previews.len(), 2, "deduplicated and order-preserving");
    assert_eq!(previews[0].path, folder_path);
    assert_eq!(previews[0].total, 4, "hidden entry filtered by default");
    assert_eq!(
        previews[0].names,
        vec!["a.txt".to_string(), "b.txt".to_string()]
    );
    assert!(previews[0].truncated);
    assert!(previews[0].error.is_none());
    assert_eq!(previews[1].path, missing_path);
    assert!(previews[1].error.is_some());
    assert_eq!(previews[1].total, 0);

    // The batch accepts at most 12 paths even if the caller sends more.
    let many: Vec<String> = (0..20).map(|_| folder_path.clone()).collect();
    assert_eq!(
        engine
            .files_preview_children(session_id, "right".into(), many, 99)
            .len(),
        1
    );
}

/// `ENGINE-FILES-03`: page edits are incremental UTF-16 operations and search
/// highlights use the same Rust regex semantics as full-text search.
#[test]
fn incremental_text_edit_syncs_and_backend_search_highlights() {
    let dir = TempDir::new("text-edit");
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(dir.path().to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let content = "Hello foo 中\r\nsecond foo".to_string();
    let (edit, _, first_page) = build_text_edit(
        "right",
        "test.txt",
        false,
        dir.path().join("test.txt").to_string_lossy().into_owned(),
        None,
        content.clone(),
        content.len() as u64,
        "m1".into(),
    );
    let edit_id = edit.id.clone();
    assert_eq!(first_page, content);
    {
        let slot = engine
            .sessions
            .get(&session_id)
            .expect("file manager session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file manager session");
        fm.text_edits.push(edit);
    }

    let page = engine.files_text_page(session_id.clone(), edit_id.clone(), 0);
    assert_eq!(page.revision, 1);
    let applied = engine.files_text_apply_edit(
        session_id.clone(),
        edit_id.clone(),
        0,
        6,
        9,
        "bar".into(),
        1,
    );
    assert!(applied.ok, "{:?}", applied.error);
    assert_eq!(applied.revision, 2);
    assert_eq!(applied.line_count, 2);
    assert_eq!(applied.newlines, 1);
    let conflict =
        engine.files_text_apply_edit(session_id.clone(), edit_id.clone(), 0, 0, 1, "X".into(), 1);
    assert!(!conflict.ok);
    assert_eq!(conflict.revision, 2);
    assert!(
        conflict
            .error
            .unwrap_or_default()
            .contains("revision changed")
    );
    let page = engine.files_text_page(session_id.clone(), edit_id.clone(), 0);
    assert_eq!(page.content, "Hello bar 中\r\nsecond foo");

    let spans = engine.files_text_search_highlights(
        session_id.clone(),
        edit_id.clone(),
        0,
        "(?i)FOO".into(),
        true,
        false,
        true,
        0,
        page.content.encode_utf16().count() as u32,
        100,
    );
    assert_eq!(
        spans.len(),
        1,
        "Rust-only inline flag must match: {spans:?}"
    );
    assert_eq!(spans[0].start, 20);
    assert_eq!(spans[0].end, 23);

    // Invalid/unsupported regex syntax yields no spans without panicking.
    assert!(
        engine
            .files_text_search_highlights(
                session_id.clone(),
                edit_id.clone(),
                0,
                "(?=foo)".into(),
                true,
                false,
                true,
                0,
                page.content.encode_utf16().count() as u32,
                100,
            )
            .is_empty()
    );

    let invalid =
        engine.files_text_apply_edit(session_id.clone(), edit_id.clone(), 0, 99, 1, "x".into(), 2);
    assert!(!invalid.ok);
    assert!(invalid.error.is_some());
    let missing_revision =
        engine.files_text_apply_edit(session_id.clone(), edit_id.clone(), 0, 0, 1, "x".into(), 0);
    assert!(!missing_revision.ok);
    assert!(
        missing_revision
            .error
            .unwrap_or_default()
            .contains("expected revision")
    );
}

/// `ENGINE-FILES-04`: batched edits apply atomically once per revision, and
/// reload keeps page revisions monotonic so stale clients cannot overwrite
/// newly loaded content or bypass revision checks.
#[test]
fn batched_edits_and_reload_keep_revisions_monotonic() {
    let dir = TempDir::new("text-batch-reload");
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(dir.path().to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let file_path = dir.path().join("batch.txt");
    let content = "one\ntwo\n".to_string();
    std::fs::write(&file_path, &content).unwrap();
    let (edit, _, _) = build_text_edit(
        "right",
        "batch.txt",
        false,
        file_path.to_string_lossy().into_owned(),
        None,
        content.clone(),
        content.len() as u64,
        "m1".into(),
    );
    let edit_id = edit.id.clone();
    {
        let slot = engine
            .sessions
            .get(&session_id)
            .expect("file manager session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file manager session");
        fm.text_edits.push(edit);
    }

    let batch = engine.files_text_apply_edits(
        session_id.clone(),
        edit_id.clone(),
        0,
        vec![
            TextEditOperationData {
                start: 0,
                end: 3,
                replacement: "ONE".into(),
            },
            TextEditOperationData {
                start: 4,
                end: 4,
                replacement: "X".into(),
            },
        ],
        1,
    );
    assert!(batch.ok, "{:?}", batch.error);
    assert_eq!(batch.revision, 2);
    assert_eq!(batch.line_count, 3);
    assert_eq!(batch.newlines, 2);
    assert_eq!(batch.max_columns, 4);
    let page = engine.files_text_page(session_id.clone(), edit_id.clone(), 0);
    assert_eq!(page.content, "ONE\nXtwo\n");
    assert_eq!(page.revision, 2);

    let conflict = engine.files_text_apply_edits(
        session_id.clone(),
        edit_id.clone(),
        0,
        vec![TextEditOperationData {
            start: 0,
            end: 1,
            replacement: "Z".into(),
        }],
        1,
    );
    assert!(!conflict.ok);
    assert_eq!(conflict.revision, 2);
    assert!(
        conflict
            .error
            .unwrap_or_default()
            .contains("revision changed")
    );
    let page = engine.files_text_page(session_id.clone(), edit_id.clone(), 0);
    assert_eq!(page.content, "ONE\nXtwo\n", "failed batch must be atomic");

    let zero = engine.files_text_apply_edits(
        session_id.clone(),
        edit_id.clone(),
        0,
        vec![TextEditOperationData {
            start: 0,
            end: 1,
            replacement: "Z".into(),
        }],
        0,
    );
    assert!(!zero.ok);
    assert_eq!(zero.revision, 2);

    std::fs::write(&file_path, "reloaded\ncontent\n").unwrap();
    let reloaded = engine.files_text_reload(session_id.clone(), edit_id.clone());
    assert_eq!(reloaded.kind, "text");
    assert_eq!(reloaded.page_revision, 3);
    let page = engine.files_text_page(session_id.clone(), edit_id.clone(), 0);
    assert_eq!(page.revision, 3);
    assert_eq!(page.content, "reloaded\ncontent\n");

    let stale =
        engine.files_text_apply_edit(session_id.clone(), edit_id.clone(), 0, 0, 1, "S".into(), 2);
    assert!(!stale.ok);
    assert_eq!(stale.revision, 3);
    assert!(stale.error.unwrap_or_default().contains("revision changed"));
    let applied =
        engine.files_text_apply_edit(session_id.clone(), edit_id.clone(), 0, 0, 1, "R".into(), 3);
    assert!(applied.ok, "{:?}", applied.error);
    assert_eq!(applied.revision, 4);

    let snapshot = engine.editor_snapshot();
    let doc = snapshot
        .documents
        .iter()
        .find(|doc| doc.edit_id == edit_id)
        .expect("open document in snapshot");
    assert_eq!(doc.page_revision, 4);
}

/// `ENGINE-FILES-06`: unknown drag stream ids fail cleanly and close is idempotent.
#[test]
fn drag_stream_missing_id_reports_error_and_close_is_idempotent() {
    let dir = TempDir::new("drag-stream");
    let engine = test_engine(&dir.path().join("config"));
    let chunk = engine.files_drag_stream_read("missing".into(), 1024);
    assert!(chunk.done);
    assert!(chunk.data.is_empty());
    assert!(chunk.error.unwrap_or_default().contains("not found"));
    engine.files_drag_stream_close("missing".into());
    engine.files_drag_stream_close("missing".into());
}

/// `ENGINE-FILES-07`: materialized drag-out temp directories live with their
/// source session; closing one session removes only that session's directories.
#[test]
fn drag_temp_dirs_are_cleaned_only_when_their_session_closes() {
    let dir = TempDir::new("drag-session-lifetime");
    let work = dir.path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    let engine = test_engine(&dir.path().join("config"));
    let first = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    let second = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(first.ok, "{:?}", first.message);
    assert!(second.ok, "{:?}", second.message);
    let first_id = first.id.expect("first file manager id");
    let second_id = second.id.expect("second file manager id");

    let first_drag = dir.path().join("drag-first");
    let second_drag = dir.path().join("drag-second");
    std::fs::create_dir_all(&first_drag).unwrap();
    std::fs::write(first_drag.join("a.txt"), "a").unwrap();
    std::fs::create_dir_all(&second_drag).unwrap();
    std::fs::write(second_drag.join("b.txt"), "b").unwrap();
    engine.track_drag_temp_dir(&first_id, &first_drag);
    engine.track_drag_temp_dir(&second_id, &second_drag);

    // Closing an unrelated session must leave the first session's materialized
    // files available to an in-progress target copy.
    let closed_second = engine.close_session(second_id.clone());
    assert!(closed_second.ok, "{:?}", closed_second.message);
    assert!(!second_drag.exists());
    assert!(first_drag.exists());
    assert!(first_drag.join("a.txt").exists());

    let closed_first = engine.close_session(first_id);
    assert!(closed_first.ok, "{:?}", closed_first.message);
    assert!(!first_drag.exists());
}

/// `ENGINE-FILES-08`: in-place batched edits keep line-count and max-column
/// metrics accurate, including when the longest line shrinks and is replaced.
#[test]
fn incremental_text_edits_track_longest_line_and_highlight_ranges() {
    let dir = TempDir::new("text-metrics-range");
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(dir.path().to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let file_path = dir.path().join("metrics.txt");
    let content = "short\na very long line\nmid\nline end\n".to_string();
    std::fs::write(&file_path, &content).unwrap();
    let (edit, _, _) = build_text_edit(
        "right",
        "metrics.txt",
        false,
        file_path.to_string_lossy().into_owned(),
        None,
        content.clone(),
        content.len() as u64,
        "m1".into(),
    );
    let edit_id = edit.id.clone();
    {
        let slot = engine
            .sessions
            .get(&session_id)
            .expect("file manager session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file manager session");
        fm.text_edits.push(edit);
    }

    let last_line = content.find("line end").unwrap() as u32;
    let spans = engine.files_text_search_highlights(
        session_id.clone(),
        edit_id.clone(),
        0,
        "line".into(),
        true,
        false,
        false,
        last_line,
        content.encode_utf16().count() as u32,
        100,
    );
    assert_eq!(
        spans.len(),
        1,
        "only spans in the requested range: {spans:?}"
    );
    assert_eq!(spans[0].start, last_line);

    let long_start = content.find("a very long line").unwrap() as u32;
    let long_end = long_start + "a very long line".encode_utf16().count() as u32;
    let shrunk = engine.files_text_apply_edit(
        session_id.clone(),
        edit_id.clone(),
        0,
        long_start,
        long_end,
        "x".into(),
        1,
    );
    assert!(shrunk.ok, "{:?}", shrunk.error);
    assert_eq!(shrunk.revision, 2);
    assert_eq!(shrunk.line_count, 5);
    assert_eq!(shrunk.max_columns, 8);

    let expanded = engine.files_text_apply_edit(
        session_id.clone(),
        edit_id.clone(),
        0,
        0,
        5,
        "abcdefghij".into(),
        2,
    );
    assert!(expanded.ok, "{:?}", expanded.error);
    assert_eq!(expanded.max_columns, 10);
    assert_eq!(expanded.line_count, 5);

    let unchanged = engine.files_text_apply_edit(
        session_id.clone(),
        edit_id.clone(),
        0,
        0,
        10,
        "abcdefghij".into(),
        3,
    );
    assert!(unchanged.ok, "{:?}", unchanged.error);
    assert_eq!(unchanged.revision, 3, "identical replacement is a no-op");
    assert_eq!(unchanged.max_columns, 10);
}

/// `ENGINE-FILES-09`: transfer progress updates stay on the lightweight
/// transfer projection and do not invalidate the full directory frame.
#[test]
fn transfer_progress_does_not_bump_listing_frame_revision() {
    let dir = TempDir::new("transfer-revision");
    let work = dir.path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    std::fs::write(work.join("file.txt"), "x").unwrap();
    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let before_revision = engine.files_revision(session_id.clone());
    let before_transfer = engine
        .files_transfer(session_id.clone())
        .expect("transfer projection");
    assert!(!before_transfer.active);

    {
        let slot = engine.sessions.get(&session_id).expect("file session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file session");
        fm.transfer.snapshot.lock().unwrap().active = true;
        fm.transfer.snapshot.lock().unwrap().progress = 0.5;
    }
    let delta = engine.tick();
    assert!(delta.has_transfers);
    assert_eq!(
        engine.files_revision(session_id.clone()),
        before_revision,
        "transfer progress must not rebuild the full directory frame"
    );
    let transfer = engine
        .files_transfer(session_id)
        .expect("transfer projection");
    assert!(transfer.active);
    assert!((transfer.progress - 0.5).abs() < 0.001);
}

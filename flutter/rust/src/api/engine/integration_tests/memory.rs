//! `ENGINE-MEMORY-*`: structured memory diagnostics across runtime domains.

use super::super::*;
use super::TempDir;
use super::terminal::{inject_input, install_terminal};
use super::test_engine;
use rsterm_connection::ConnIn;
use rsterm_session_core::{TextEditInner, TextEditState, TextSearchCache, TextSearchMatchSpan};
use std::sync::Arc;

#[test]
fn memory_diagnostics_reports_structured_engine_domains() {
    let dir = TempDir::new("memory-diagnostics");
    let work = dir.path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    std::fs::write(work.join("alpha.txt"), "hello").unwrap();

    let engine = test_engine(&dir.path().join("config"));
    let id = "memory-terminal";
    let input = install_terminal(&engine, id);

    // Queue data before ticking: channel occupancy must be visible without
    // draining or losing it.
    input
        .send(ConnIn::Data(vec![b'q'; 64]))
        .expect("queue input");
    let queued = engine.memory_diagnostics();
    assert_eq!(queued.terminal_sessions, 1);
    assert_eq!(queued.sessions, 1);
    assert_eq!(queued.active_connections, 1);
    assert_eq!(
        queued.connection_queue_capacity,
        rsterm_connection::CONN_OUTPUT_QUEUE_CAPACITY as u64
    );
    assert!(queued.connection_queued_events >= 1);
    assert!(queued.connection_queued_bytes >= 64);
    assert_eq!(queued.session_details.len(), 1);
    assert_eq!(queued.session_details[0].kind, "terminal");
    assert!(queued.session_details[0].connection_queue_bytes >= 64);

    // Drain, scroll history, and publish a frame cache so terminal counters
    // cover scrollback, frame cache and hidden/public state.
    engine.tick();
    let payload = b"line content for memory diagnostics\r\n".repeat(120);
    inject_input(&engine, id, &input, ConnIn::Data(payload));
    engine.tick();
    let _ = engine.terminal_frame(id.to_string());

    // Open a file manager and wait for its background local listing.
    let opened = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let files_id = opened.id.expect("file manager id");
    let deadline = Instant::now() + Duration::from_secs(2);
    loop {
        engine.tick();
        let frame = engine.files_frame(files_id.clone());
        let loaded = frame.is_some_and(|frame| {
            frame
                .panes
                .iter()
                .any(|pane| pane.entries.iter().any(|entry| entry.name == "alpha.txt"))
        });
        if loaded || Instant::now() >= deadline {
            break;
        }
        std::thread::sleep(Duration::from_millis(10));
    }

    // Attach an editor document with page content and cached search matches.
    {
        let slot = engine.sessions.get(&files_id).expect("files session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file manager entry");
        let mut inner = TextEditInner::new(vec!["hello world\n".repeat(64)], 768, "0".into());
        inner.search_cache = Some(TextSearchCache {
            query: "hello".into(),
            case_sensitive: false,
            whole_word: false,
            regex: false,
            all_pages: false,
            page_index: 0,
            matches: vec![
                TextSearchMatchSpan {
                    page_index: 0,
                    byte_start: 0,
                    byte_end: 5,
                    offset: 0,
                    length: 5,
                };
                3
            ],
            total: 3,
            complete: true,
        });
        fm.text_edits.push(TextEditState {
            id: "edit-memory".into(),
            pane: "right".into(),
            name: "alpha.txt".into(),
            remote: false,
            path: work.join("alpha.txt").to_string_lossy().into_owned(),
            client: None,
            inner: Arc::new(Mutex::new(inner)),
        });
    }

    let data = engine.memory_diagnostics();
    assert_eq!(data.sessions, 2);
    assert_eq!(data.terminal_sessions, 1);
    assert_eq!(data.file_sessions, 1);
    assert!(data.scrollback_lines > 0);
    assert!(data.scrollback_bytes > 0);
    assert!(data.row_cache_cells > 0);
    assert!(data.row_cache_bytes > 0);
    assert!(data.frame_cache_cells > 0);
    assert!(data.frame_cache_bytes > 0);
    assert_eq!(data.published_frames, 1);
    assert!(data.cached_frames >= 1);
    assert!(data.image_budget_limit > 0);
    assert!(data.file_listing_entries > 0);
    assert!(data.file_listing_bytes > 0);
    assert_eq!(data.open_text_documents, 1);
    assert_eq!(data.text_pages, 1);
    assert!(data.text_content_bytes > 0);
    assert_eq!(data.text_search_cache_matches, 3);
    assert!(data.text_search_cache_bytes > 0);
    assert!(data.engine_accounted_bytes >= data.scrollback_bytes);
    assert_eq!(data.accounted_bytes, data.engine_accounted_bytes);
    assert!(!data.web_cache_available);
    assert!(data.captured_at_ms > 0);
    assert!(data.session_details.len() == 2);
    assert!(data.session_details[0].estimated_bytes >= data.session_details[1].estimated_bytes);
    assert_eq!(data.session_details[0].kind, "terminal");
    let files = data
        .session_details
        .iter()
        .find(|session| session.kind == "files")
        .expect("files detail");
    assert!(files.file_listing_entries > 0);
    assert_eq!(files.open_text_documents, 1);
    assert_eq!(files.text_pages, 1);
    assert!(files.text_search_cache_matches == 3);

    // Sanity: the path autocomplete cache also contributes when populated.
    {
        let slot = engine.sessions.get(&files_id).expect("files session");
        let mut entry = slot.lock();
        let fm = entry.as_files_mut().expect("file manager entry");
        fm.path_autocomplete.cache.push_back((
            "/tmp".into(),
            vec![rsterm_fs::FileEntry {
                name: "alpha.txt".into(),
                is_dir: false,
                is_symlink: false,
                size: 5,
                modified: None,
                permissions: None,
                owner: None,
                group: None,
            }],
        ));
    }
    let after_autocomplete = engine.memory_diagnostics();
    assert!(after_autocomplete.path_autocomplete_entries >= 2);
    assert!(after_autocomplete.path_autocomplete_bytes > 0);
}

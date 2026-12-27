//! `WEB-POLL-*`: long-poll per-domain wake, editor-only filtering and the
//! bounded long-poll limiter.

use std::sync::mpsc;
use std::sync::{Arc, Barrier};
use std::thread;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::support::{HttpResponse, TestEnv, TestServer, rpc_ok, rpc_raw};

/// Create a local file-manager session with both panes synchronously loaded so
/// no pending initial-loading tick can later change the files revision.
fn open_settled_file_manager(env: &TestEnv, server: &TestServer) -> String {
    let work = env.root_path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    let work_path = work.to_string_lossy().into_owned();

    let opened = rpc_ok(
        &server.base,
        "openFileManager",
        json!({ "initialPath": work_path }),
    );
    assert_eq!(opened["ok"], json!(true), "{opened}");
    let session_id = opened["id"].as_str().expect("file manager id").to_string();
    for pane in ["left", "right"] {
        let navigated = rpc_ok(
            &server.base,
            "filesNavigate",
            json!({ "id": session_id, "pane": pane, "path": work_path }),
        );
        assert_eq!(navigated["ok"], json!(true), "{navigated}");
    }
    session_id
}

fn assert_woke_for_files_frame(response: HttpResponse, session_id: &str) {
    assert_eq!(response.status, 200);
    let body = response.json();
    assert_eq!(body["ok"], json!(true));
    let result = &body["result"];
    let frames = result["filesFrames"]
        .as_object()
        .expect("wake payload must include filesFrames");
    assert!(
        frames.contains_key(session_id),
        "woken poll missing refreshed files frame: {result}"
    );
}

fn assert_editor_timeout_excludes_ignored_domains(response: HttpResponse) {
    assert_eq!(response.status, 200);
    let body = response.json();
    assert_eq!(body["ok"], json!(true));
    let result = &body["result"];
    assert_eq!(result["filesFrames"], json!({}));
    assert_eq!(result["monitors"], json!({}));
    assert_eq!(result["terminalFiles"], json!({}));
}

/// `WEB-POLL-01`: a normal client waiting in `webPoll` wakes promptly when
/// the files-frame projection domain changes and receives the refreshed frame.
#[test]
fn long_poll_wakes_when_files_frame_changes() {
    let env = TestEnv::new("poll-wake");
    let server = env.start_server(&[]);
    let session_id = open_settled_file_manager(&env, &server);

    let _ = rpc_ok(
        &server.base,
        "webPoll",
        json!({ "clientId": "normal-client", "waitMs": 0 }),
    );

    let (tx, rx) = mpsc::channel();
    let poll_base = server.base.clone();
    let start = Instant::now();
    thread::spawn(move || {
        tx.send(rpc_raw(
            &poll_base,
            "webPoll",
            json!({ "clientId": "normal-client", "waitMs": 4000 }),
        ))
        .unwrap();
    });

    let refreshed = rpc_ok(&server.base, "filesRefresh", json!({ "id": session_id }));
    assert_eq!(refreshed["ok"], json!(true), "{refreshed}");

    let response = rx
        .recv_timeout(Duration::from_secs(3))
        .expect("normal long poll did not wake for files-frame change");
    assert_woke_for_files_frame(response, &session_id);
    assert!(
        start.elapsed() < Duration::from_secs(2),
        "normal poll waited too long instead of waking: {:?}",
        start.elapsed()
    );
}

/// `WEB-POLL-02`: an `editorOnly` client does not wake for a files-frame-only
/// change; it waits for its timeout and returns no terminal/file projections.
#[test]
fn editor_only_long_poll_ignores_files_frame_changes() {
    let env = TestEnv::new("poll-editor");
    let server = env.start_server(&[]);
    let session_id = open_settled_file_manager(&env, &server);

    let _ = rpc_ok(
        &server.base,
        "webPoll",
        json!({ "clientId": "editor-client", "editorOnly": true, "waitMs": 0 }),
    );

    let (tx, rx) = mpsc::channel();
    let poll_base = server.base.clone();
    let start = Instant::now();
    thread::spawn(move || {
        tx.send(rpc_raw(
            &poll_base,
            "webPoll",
            json!({
                "clientId": "editor-client",
                "editorOnly": true,
                "waitMs": 500
            }),
        ))
        .unwrap();
    });

    let refreshed = rpc_ok(&server.base, "filesRefresh", json!({ "id": session_id }));
    assert_eq!(refreshed["ok"], json!(true), "{refreshed}");

    let response = rx
        .recv_timeout(Duration::from_secs(3))
        .expect("editor-only poll did not finish after timeout");
    assert_editor_timeout_excludes_ignored_domains(response);
    assert!(
        start.elapsed() >= Duration::from_millis(300),
        "editor-only poll woke early for ignored files-frame change after {:?}",
        start.elapsed()
    );
}

/// `WEB-POLL-03`: with `--max-long-polls 1`, concurrent wait requests beyond
/// the limit receive HTTP 503; after the accepted wait completes its slot is
/// available again.
#[test]
fn long_poll_limiter_returns_503_and_releases_slot() {
    let env = TestEnv::new("poll-limiter");
    let server = env.start_server(&["--max-long-polls", "1", "--max-poll-wait-ms", "2000"]);

    for index in 0..5 {
        let _ = rpc_ok(
            &server.base,
            "webPoll",
            json!({
                "clientId": format!("limited-{index}"),
                "waitMs": 0
            }),
        );
    }

    let barrier = Arc::new(Barrier::new(5));
    let mut threads = Vec::new();
    for index in 0..5 {
        let base = server.base.clone();
        let barrier = Arc::clone(&barrier);
        threads.push(thread::spawn(move || {
            barrier.wait();
            rpc_raw(
                &base,
                "webPoll",
                json!({
                    "clientId": format!("limited-{index}"),
                    "waitMs": 700
                }),
            )
        }));
    }
    let responses: Vec<HttpResponse> = threads
        .into_iter()
        .map(|thread| thread.join().expect("long-poll worker"))
        .collect();
    let accepted = responses
        .iter()
        .filter(|response| response.status == 200)
        .count();
    let rejected: Vec<&HttpResponse> = responses
        .iter()
        .filter(|response| response.status == 503)
        .collect();
    assert_eq!(accepted, 1, "expected exactly one accepted long poll");
    assert_eq!(
        rejected.len(),
        4,
        "expected four limited long polls to be 503"
    );
    for response in rejected {
        let body = response.json();
        assert_eq!(body["ok"], json!(false));
        assert!(
            body["error"]
                .as_str()
                .unwrap_or_default()
                .contains("too many long polls"),
            "unexpected 503 payload: {body}"
        );
    }

    // Once the accepted wait finishes, its guard must be released for reuse.
    let deadline = Instant::now() + Duration::from_secs(3);
    loop {
        let response = rpc_raw(
            &server.base,
            "webPoll",
            json!({ "clientId": "after-release", "waitMs": 50 }),
        );
        if response.status == 200 {
            assert_eq!(response.json()["ok"], Value::Bool(true));
            break;
        }
        assert_eq!(response.status, 503);
        assert!(
            Instant::now() < deadline,
            "long-poll slot was not released after accepted wait finished"
        );
        thread::sleep(Duration::from_millis(25));
    }
}

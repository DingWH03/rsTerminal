//! `WEB-RPC-*`: parameter validation on editor edit endpoints.

use crate::support::{TestEnv, rpc_ok, rpc_raw};
use serde_json::json;

/// `WEB-RPC-01`: revision-protected edit RPCs reject missing/zero revisions,
/// malformed batches and the removed legacy full-page update endpoint.
#[test]
fn editor_edit_rpc_requires_positive_revision_and_batch_payload() {
    let env = TestEnv::new("rpc-edit-validation");
    let server = env.start_server(&[]);
    for expected_revision in [None, Some(json!(0)), Some(json!("0")), Some(json!(-1))] {
        let mut params = json!({
            "id": "missing",
            "editId": "missing",
            "pageIndex": 0,
            "start": 0,
            "end": 0,
            "replacement": "x"
        });
        if let Some(revision) = expected_revision {
            params["expectedRevision"] = revision;
        }
        let response = rpc_raw(&server.base, "filesTextApplyEdit", params);
        assert_eq!(response.status, 200);
        let body = response.json();
        assert_eq!(body["ok"], json!(false), "{body}");
        assert!(
            body["error"]
                .as_str()
                .is_some_and(|error| error.contains("expectedRevision")),
            "{body}"
        );
    }

    let empty_batch = rpc_raw(
        &server.base,
        "filesTextApplyEdits",
        json!({
            "id": "missing",
            "editId": "missing",
            "pageIndex": 0,
            "edits": [],
            "expectedRevision": 1
        }),
    );
    let body = empty_batch.json();
    assert_eq!(body["ok"], json!(false), "{body}");
    assert!(body["error"].as_str().is_some_and(|e| e.contains("edits")));

    let malformed_batch = rpc_raw(
        &server.base,
        "filesTextApplyEdits",
        json!({
            "id": "missing",
            "editId": "missing",
            "pageIndex": 0,
            "edits": [{"start": "bad", "end": 0, "replacement": ""}],
            "expectedRevision": 1
        }),
    );
    let body = malformed_batch.json();
    assert_eq!(body["ok"], json!(false), "{body}");

    let legacy = rpc_raw(
        &server.base,
        "filesTextUpdatePage",
        json!({
            "id": "missing",
            "editId": "missing",
            "pageIndex": 0,
            "content": "overwrite"
        }),
    );
    let body = legacy.json();
    assert_eq!(body["ok"], json!(false), "{body}");
    assert!(
        body["error"]
            .as_str()
            .is_some_and(|error| error.contains("unknown")),
        "{body}"
    );
}

/// `WEB-RPC-02`: session reorder RPC updates the shared session order used by
/// sidebar/task-switcher projections and rejects unknown sessions.
#[test]
fn session_reorder_rpc_updates_shared_order() {
    let env = TestEnv::new("rpc-session-order");
    let server = env.start_server(&[]);
    let open = || {
        let result = rpc_ok(&server.base, "openFileManager", json!({}));
        assert_eq!(result["ok"], json!(true), "{result}");
        result["id"].as_str().unwrap().to_string()
    };
    let first = open();
    let second = open();
    let third = open();

    let moved = rpc_ok(
        &server.base,
        "reorderSession",
        json!({"id": third, "index": 0}),
    );
    assert_eq!(moved["ok"], json!(true), "{moved}");
    let sessions = rpc_ok(&server.base, "sessions", json!({}));
    let ids: Vec<String> = sessions
        .as_array()
        .unwrap()
        .iter()
        .map(|session| session["id"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(ids, vec![third, first, second]);

    let invalid = rpc_raw(
        &server.base,
        "reorderSession",
        json!({"id": "missing-session", "index": 0}),
    );
    assert_eq!(invalid.status, 200);
    let body = invalid.json();
    assert_eq!(body["ok"], json!(true), "{body}");
    assert_eq!(body["result"]["ok"], json!(false), "{body}");
}

/// `WEB-RPC-03`: memory diagnostics includes both engine counts and server
/// projection cache occupancy without exposing sensitive session content.
#[test]
fn memory_diagnostics_rpc_includes_web_cache_projection() {
    let env = TestEnv::new("rpc-memory-diagnostics");
    let server = env.start_server(&[]);
    let opened = rpc_ok(&server.base, "openFileManager", json!({}));
    assert_eq!(opened["ok"], json!(true), "{opened}");

    let diagnostics = rpc_ok(&server.base, "memoryDiagnostics", json!({}));
    assert_eq!(diagnostics["webCacheAvailable"], json!(true));
    assert_eq!(diagnostics["webFrameCacheLimit"], json!(33_554_432u64));
    assert_eq!(diagnostics["fileSessions"], json!(1));
    assert!(
        diagnostics["webSessionEntries"].as_u64().unwrap_or(0) >= 1,
        "{diagnostics}"
    );
    assert!(
        diagnostics["delegatedFields"].is_null(),
        "diagnostics must stay a flat structured DTO: {diagnostics}"
    );
    assert!(diagnostics["sessionDetails"].is_array(), "{diagnostics}");
    assert!(
        diagnostics["engineAccountedBytes"].is_number(),
        "{diagnostics}"
    );
    assert!(diagnostics["accountedBytes"].is_number(), "{diagnostics}");
}

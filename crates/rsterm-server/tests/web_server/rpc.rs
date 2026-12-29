//! `WEB-RPC-*`: parameter validation on editor edit endpoints.

use crate::support::{TestEnv, rpc_raw};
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

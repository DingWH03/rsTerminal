//! `WEB-DIAG-*`: diagnostics log path/tail through authenticated RPC.

use std::fs;

use serde_json::json;

use crate::support::{TestEnv, rpc_ok, rpc_raw};

/// `WEB-DIAG-01`: RPC uses the server's `RSTERM_LOG_DIR`, returns the resolved
/// path, bounded redacted tail and null for a missing file; auth is enforced.
#[test]
fn diagnostics_log_path_and_tail_follow_server_env() {
    let env = TestEnv::new("diagnostics");
    let logs = env.root_path().join("custom-logs");
    fs::create_dir_all(&logs).unwrap();
    let log_file = logs.join("rsterm.log");
    let mut content: String = (0..60)
        .map(|i| format!("line {i} token=secret{i}\n"))
        .collect();
    content.push_str("last diagnostics line\n");
    fs::write(&log_file, content).unwrap();
    let logs_str = logs.to_string_lossy().into_owned();
    let server = env.start_server_with_env(&[], &[("RSTERM_LOG_DIR", &logs_str)]);

    let path = rpc_ok(&server.base, "diagnosticsLogPath", json!({}));
    assert_eq!(path, json!(log_file.to_string_lossy()));

    let tail = rpc_ok(
        &server.base,
        "diagnosticsLogTail",
        json!({ "maxLines": 5, "maxBytes": 4096 }),
    );
    let text = tail.as_str().expect("tail string");
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines.len(), 5);
    assert_eq!(*lines.last().unwrap(), "last diagnostics line");
    assert!(text.contains("token=<redacted>"));
    assert!(!text.contains("secret55"));

    let byte_limited = rpc_ok(
        &server.base,
        "diagnosticsLogTail",
        json!({ "maxLines": 50, "maxBytes": 64 }),
    );
    assert!(byte_limited.as_str().unwrap().len() <= 64);

    // A token-protected server rejects unauthenticated diagnostics requests.
    let protected = env.start_server(&["--token", "diag-secret"]);
    let denied = rpc_raw(&protected.base, "diagnosticsLogTail", json!({}));
    assert_eq!(denied.status, 403);

    fs::remove_file(&log_file).unwrap();
    let missing = rpc_ok(
        &server.base,
        "diagnosticsLogTail",
        json!({ "maxLines": 5, "maxBytes": 4096 }),
    );
    assert!(missing.is_null());
}

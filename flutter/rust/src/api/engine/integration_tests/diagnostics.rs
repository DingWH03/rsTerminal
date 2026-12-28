//! `ENGINE-DIAG-*`: diagnostics log path/tail use Rust as single source.

use std::ffi::OsString;
use std::sync::Mutex;

use super::{TempDir, test_engine};

static ENV_LOCK: Mutex<()> = Mutex::new(());

struct RestoreLogDir(Option<OsString>);

impl Drop for RestoreLogDir {
    fn drop(&mut self) {
        match self.0.take() {
            Some(value) => unsafe { std::env::set_var("RSTERM_LOG_DIR", value) },
            None => unsafe { std::env::remove_var("RSTERM_LOG_DIR") },
        }
    }
}

#[test]
fn diagnostics_log_path_and_tail_follow_override_and_redact() {
    let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = TempDir::new("diagnostics");
    let logs = dir.path().join("custom-logs");
    std::fs::create_dir_all(&logs).unwrap();
    let log_file = logs.join("rsterm.log");
    let private_key =
        "-----BEGIN OPENSSH PRIVATE KEY-----\nsecret-body\n-----END OPENSSH PRIVATE KEY-----";
    let mut content: String = (0..40)
        .map(|i| format!("line {i} password=secret{i}\n"))
        .collect();
    content.push_str(private_key);
    content.push_str("\nlast line normal\n");
    std::fs::write(&log_file, content).unwrap();

    let saved = std::env::var_os("RSTERM_LOG_DIR");
    let _restore = RestoreLogDir(saved);
    unsafe { std::env::set_var("RSTERM_LOG_DIR", &logs) };

    let engine = test_engine(dir.path());
    assert_eq!(
        engine.diagnostics_log_path().as_deref(),
        Some(log_file.to_string_lossy().as_ref())
    );
    let tail = engine.diagnostics_log_tail(10, 4096).expect("log tail");
    let lines: Vec<&str> = tail.lines().collect();
    assert!(lines.len() <= 10, "tail exceeded max lines: {lines:?}");
    assert!(tail.contains("last line normal"));
    assert!(tail.contains("password=<redacted>"));
    assert!(tail.contains("<redacted private key>"));
    assert!(!tail.contains("secret-body"));
    assert!(!tail.contains("secret3"));

    let bounded = engine.diagnostics_log_tail(160, 64).expect("bounded tail");
    assert!(
        bounded.len() <= 64,
        "tail exceeded byte budget: {bounded:?}"
    );

    std::fs::remove_file(&log_file).unwrap();
    assert!(engine.diagnostics_log_tail(10, 1024).is_none());
}

//! SSH host key verification against OpenSSH `known_hosts`.
//!
//! Unknown hosts are rejected unless a prompt handler explicitly accepts them;
//! accepted keys are persisted immediately. A changed known key is always
//! rejected with a fingerprint/risk error.

use std::collections::HashMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Condvar, Mutex, OnceLock, RwLock};
use std::time::Duration;

use russh::keys::known_hosts::check_known_hosts_path;
use russh::keys::{HashAlg, PublicKey};

/// Host key details shown to the user for a first-time trust decision.
#[derive(Clone, Debug)]
pub struct HostKeyProbe {
    pub host: String,
    pub port: u16,
    pub key_type: String,
    pub fingerprint: String,
}

pub type HostKeyPromptHandler = Arc<dyn Fn(HostKeyProbe) -> bool + Send + Sync>;

static PROMPT_HANDLER: OnceLock<RwLock<Option<HostKeyPromptHandler>>> = OnceLock::new();

fn prompt_handler_slot() -> &'static RwLock<Option<HostKeyPromptHandler>> {
    PROMPT_HANDLER.get_or_init(|| RwLock::new(None))
}

/// Install (or replace) the process-wide first-use trust prompt callback.
pub fn set_prompt_handler(handler: HostKeyPromptHandler) -> bool {
    *prompt_handler_slot()
        .write()
        .unwrap_or_else(std::sync::PoisonError::into_inner) = Some(handler);
    true
}

/// Remove the prompt callback (used when an engine shuts down or in tests).
pub fn clear_prompt_handler() {
    *prompt_handler_slot()
        .write()
        .unwrap_or_else(std::sync::PoisonError::into_inner) = None;
}

pub fn prompt_handler() -> Option<HostKeyPromptHandler> {
    prompt_handler_slot()
        .read()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .clone()
}

type PromptKey = (String, u16, String);

struct PendingPrompt {
    result: Mutex<Option<bool>>,
    wake: Condvar,
}

fn prompt_once(handler: &HostKeyPromptHandler, probe: HostKeyProbe) -> bool {
    static PENDING: OnceLock<Mutex<HashMap<PromptKey, Arc<PendingPrompt>>>> = OnceLock::new();
    let pending = PENDING.get_or_init(|| Mutex::new(HashMap::new()));
    let key = (
        probe.host.trim().to_ascii_lowercase(),
        probe.port,
        probe.fingerprint.clone(),
    );
    enum Role {
        Leader(Arc<PendingPrompt>),
        Waiter(Arc<PendingPrompt>),
    }
    let role = {
        let mut map = pending
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(existing) = map.get(&key) {
            Role::Waiter(Arc::clone(existing))
        } else {
            let state = Arc::new(PendingPrompt {
                result: Mutex::new(None),
                wake: Condvar::new(),
            });
            map.insert(key.clone(), Arc::clone(&state));
            Role::Leader(state)
        }
    };
    match role {
        Role::Waiter(state) => {
            let mut result = state
                .result
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            loop {
                if let Some(accepted) = *result {
                    return accepted;
                }
                let (guard, timed_out) = state
                    .wake
                    .wait_timeout(result, Duration::from_secs(130))
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                result = guard;
                if result.is_none() && timed_out.timed_out() {
                    return false;
                }
            }
        }
        Role::Leader(state) => {
            let accepted =
                std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| handler(probe)))
                    .unwrap_or(false);
            {
                let mut slot = state
                    .result
                    .lock()
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                *slot = Some(accepted);
                state.wake.notify_all();
            }
            if let Ok(mut map) = pending.lock() {
                map.remove(&key);
            }
            accepted
        }
    }
}

/// Resolve the known_hosts path, honoring `RSTERM_KNOWN_HOSTS`.
pub fn default_known_hosts_path() -> Option<PathBuf> {
    if let Some(path) = std::env::var_os("RSTERM_KNOWN_HOSTS")
        && !path.is_empty()
    {
        return Some(PathBuf::from(path));
    }
    crate::ssh_keys::ssh_home_dir().map(|home| home.join(".ssh").join("known_hosts"))
}

pub fn fingerprint(key: &PublicKey) -> String {
    format!("{}", key.fingerprint(HashAlg::Sha256))
}

fn ensure_known_hosts_parent(path: &Path) -> Result<(), String> {
    let Some(parent) = path.parent() else {
        return Ok(());
    };
    std::fs::create_dir_all(parent)
        .map_err(|e| format!("Failed to create {}: {e}", parent.display()))?;
    #[cfg(unix)]
    if parent.file_name().and_then(|name| name.to_str()) == Some(".ssh") {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700))
            .map_err(|e| format!("Failed to secure {}: {e}", parent.display()))?;
    }
    Ok(())
}

/// Record an accepted host key with a private file mode and an exclusive file
/// lock so concurrent first-use confirmations cannot interleave or duplicate.
fn record_known_host(host: &str, port: u16, key: &PublicKey, path: &Path) -> Result<(), String> {
    ensure_known_hosts_parent(path)?;
    let mut options = std::fs::OpenOptions::new();
    options.read(true).append(true).create(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options
        .open(path)
        .map_err(|e| format!("Failed to open {}: {e}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = file
            .metadata()
            .map_err(|e| format!("Failed to stat {}: {e}", path.display()))?
            .permissions()
            .mode()
            & 0o777;
        if mode != 0o600 {
            file.set_permissions(std::fs::Permissions::from_mode(0o600))
                .map_err(|e| format!("Failed to secure {}: {e}", path.display()))?;
        }
    }
    file.lock()
        .map_err(|e| format!("Failed to lock {}: {e}", path.display()))?;
    match check_known_hosts_path(host, port, key, path) {
        Ok(true) => return Ok(()),
        Ok(false) => {}
        Err(e) => {
            return Err(format!(
                "Failed to verify SSH host key for {host}:{port}: {e}"
            ));
        }
    }
    let existing = std::fs::read(path).unwrap_or_default();
    let mut line = String::new();
    if !existing.is_empty() && !existing.ends_with(b"\n") {
        line.push('\n');
    }
    if port == 22 {
        line.push_str(&format!("{host} "));
    } else {
        line.push_str(&format!("[{host}]:{port} "));
    }
    line.push_str(
        &key.to_openssh()
            .map_err(|e| format!("Failed to encode SSH host key: {e}"))?,
    );
    line.push('\n');
    file.write_all(line.as_bytes())
        .map_err(|e| format!("Failed to write {}: {e}", path.display()))?;
    file.sync_all()
        .map_err(|e| format!("Failed to sync {}: {e}", path.display()))?;
    Ok(())
}

/// Verify a server key against an explicit known_hosts path.
pub fn verify_known_host_key_path(
    host: &str,
    port: u16,
    key: &PublicKey,
    path: &Path,
    prompt: Option<&HostKeyPromptHandler>,
) -> Result<(), String> {
    // OpenSSH known_hosts does not store comments, while `PublicKey`
    // equality includes the comment; normalize before comparing/recording.
    let key = PublicKey::new(key.key_data().clone(), "");
    let fingerprint = fingerprint(&key);
    let key_type = key.algorithm().to_string();
    match check_known_hosts_path(host, port, &key, path) {
        Ok(true) => Ok(()),
        Ok(false) => {
            let Some(handler) = prompt else {
                return Err(format!(
                    "Unknown SSH host key for {host}:{port} ({key_type}). Fingerprint: {fingerprint}. \
                     Add it to known_hosts to trust this host."
                ));
            };
            let probe = HostKeyProbe {
                host: host.to_string(),
                port,
                key_type: key_type.clone(),
                fingerprint: fingerprint.clone(),
            };
            if !prompt_once(handler, probe) {
                return Err(format!(
                    "SSH host key for {host}:{port} was not trusted ({key_type}). Fingerprint: {fingerprint}."
                ));
            }
            record_known_host(host, port, &key, path)
                .map_err(|e| format!("Failed to record SSH host key for {host}:{port}: {e}"))
        }
        Err(russh::keys::Error::KeyChanged { line }) => Err(format!(
            "SSH host key changed for {host}:{port} at known_hosts line {line} ({key_type}). \
             Server fingerprint: {fingerprint}. Connection refused to prevent a MITM attack."
        )),
        Err(e) => Err(format!(
            "Failed to verify SSH host key for {host}:{port}: {e}"
        )),
    }
}

/// Verify a server key using the user's known_hosts and the installed prompt handler.
pub fn verify_server_key(host: &str, port: u16, key: &PublicKey) -> Result<(), String> {
    let path = default_known_hosts_path()
        .ok_or_else(|| "Could not locate known_hosts file (set RSTERM_KNOWN_HOSTS)".to_string())?;
    let handler = prompt_handler();
    verify_known_host_key_path(host, port, key, &path, handler.as_ref())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ssh_keys::generate_key_pair;
    use std::sync::atomic::{AtomicU64, Ordering};

    static NEXT_TEST: AtomicU64 = AtomicU64::new(0);

    fn public_key(material: &crate::ssh_keys::KeyMaterial) -> PublicKey {
        PublicKey::from_openssh(&material.public_key).expect("public key")
    }

    #[test]
    fn verifies_known_unknown_changed_keys() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-known-hosts-{}-{}",
            std::process::id(),
            NEXT_TEST.fetch_add(1, Ordering::Relaxed)
        ));
        // Use a not-yet-created nested path to cover Android sandbox first use.
        let path = dir.join(".ssh").join("known_hosts");
        let key_a = public_key(&generate_key_pair("ed25519", "a", None).unwrap());
        let key_b = public_key(&generate_key_pair("ed25519", "b", None).unwrap());

        let err = verify_known_host_key_path("example.com", 22, &key_a, &path, None).unwrap_err();
        assert!(err.contains("Unknown SSH host key"));
        assert!(err.contains(&fingerprint(&key_a)));

        let reject: HostKeyPromptHandler = Arc::new(|_: HostKeyProbe| false);
        assert!(
            verify_known_host_key_path("example.com", 22, &key_a, &path, Some(&reject)).is_err()
        );
        assert!(!path.exists());

        let accept: HostKeyPromptHandler = Arc::new(|probe: HostKeyProbe| {
            assert_eq!(probe.host, "example.com");
            assert_eq!(probe.port, 2222);
            assert!(probe.fingerprint.starts_with("SHA256:"));
            true
        });
        verify_known_host_key_path("example.com", 2222, &key_a, &path, Some(&accept)).unwrap();
        verify_known_host_key_path("example.com", 2222, &key_a, &path, None).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let dir_mode = std::fs::metadata(path.parent().unwrap())
                .unwrap()
                .permissions()
                .mode()
                & 0o777;
            let file_mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
            assert_eq!(dir_mode, 0o700);
            assert_eq!(file_mode, 0o600);
        }

        let changed = verify_known_host_key_path("example.com", 2222, &key_b, &path, Some(&accept))
            .unwrap_err();
        assert!(changed.contains("changed"));
        assert!(changed.contains(&fingerprint(&key_b)));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn concurrent_records_are_serialized_without_interleaving() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-known-hosts-concurrent-{}-{}",
            std::process::id(),
            NEXT_TEST.fetch_add(1, Ordering::Relaxed)
        ));
        let path = dir.join(".ssh").join("known_hosts");
        let key = public_key(&generate_key_pair("ed25519", "c", None).unwrap());
        let accept: HostKeyPromptHandler = Arc::new(|_| true);
        let mut threads = Vec::new();
        for index in 0..8u16 {
            let path = path.clone();
            let key = key.clone();
            let accept = Arc::clone(&accept);
            threads.push(std::thread::spawn(move || {
                let host = format!("host{index}.example.com");
                verify_known_host_key_path(&host, 2200 + index, &key, &path, Some(&accept))
            }));
        }
        for thread in threads {
            thread.join().unwrap().unwrap();
        }
        let content = std::fs::read_to_string(&path).unwrap();
        for index in 0..8u16 {
            assert!(content.contains(&format!("[host{index}.example.com]:{}", 2200 + index)));
        }
        assert_eq!(content.lines().filter(|l| !l.is_empty()).count(), 8);
        assert!(content.ends_with('\n'));
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(
                std::fs::metadata(&path).unwrap().permissions().mode() & 0o777,
                0o600
            );
        }
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn concurrent_same_probe_is_prompted_only_once() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let dir = std::env::temp_dir().join(format!(
            "rsterm-known-hosts-dedup-{}-{}",
            std::process::id(),
            NEXT_TEST.fetch_add(1, Ordering::Relaxed)
        ));
        let path = dir.join(".ssh").join("known_hosts");
        let key = public_key(&generate_key_pair("ed25519", "dedup", None).unwrap());
        let calls = Arc::new(AtomicUsize::new(0));
        let prompt_calls = Arc::clone(&calls);
        let handler: HostKeyPromptHandler = Arc::new(move |_| {
            prompt_calls.fetch_add(1, Ordering::SeqCst);
            std::thread::sleep(Duration::from_millis(50));
            true
        });
        let mut threads = Vec::new();
        for _ in 0..8 {
            let path = path.clone();
            let key = key.clone();
            let handler = Arc::clone(&handler);
            threads.push(std::thread::spawn(move || {
                verify_known_host_key_path("same.example", 2222, &key, &path, Some(&handler))
            }));
        }
        for thread in threads {
            thread.join().unwrap().unwrap();
        }
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        let content = std::fs::read_to_string(&path).unwrap();
        assert_eq!(content.lines().filter(|line| !line.is_empty()).count(), 1);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn prompt_handler_can_be_replaced_and_cleared() {
        let first: HostKeyPromptHandler = Arc::new(|_| true);
        let second: HostKeyPromptHandler = Arc::new(|_| false);
        assert!(set_prompt_handler(first));
        assert!(prompt_handler().is_some());
        assert!(set_prompt_handler(second));
        assert!(prompt_handler().is_some());
        clear_prompt_handler();
        assert!(prompt_handler().is_none());
    }
}

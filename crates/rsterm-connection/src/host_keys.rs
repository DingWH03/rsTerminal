//! SSH host key verification against OpenSSH `known_hosts`.
//!
//! Unknown hosts are rejected unless a prompt handler explicitly accepts them;
//! accepted keys are persisted immediately. A changed known key is always
//! rejected with a fingerprint/risk error.

use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};

use russh::keys::known_hosts::{check_known_hosts_path, learn_known_hosts_path};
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

static PROMPT_HANDLER: OnceLock<HostKeyPromptHandler> = OnceLock::new();

/// Install the process-wide first-use trust prompt callback.
pub fn set_prompt_handler(handler: HostKeyPromptHandler) -> bool {
    PROMPT_HANDLER.set(handler).is_ok()
}

pub fn prompt_handler() -> Option<&'static HostKeyPromptHandler> {
    PROMPT_HANDLER.get()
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
            if !handler(probe) {
                return Err(format!(
                    "SSH host key for {host}:{port} was not trusted ({key_type}). Fingerprint: {fingerprint}."
                ));
            }
            learn_known_hosts_path(host, port, &key, path)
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
    verify_known_host_key_path(host, port, key, &path, prompt_handler())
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

        let changed = verify_known_host_key_path("example.com", 2222, &key_b, &path, Some(&accept))
            .unwrap_err();
        assert!(changed.contains("changed"));
        assert!(changed.contains(&fingerprint(&key_b)));
        let _ = std::fs::remove_dir_all(dir);
    }
}

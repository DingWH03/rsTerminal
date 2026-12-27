//! Resolved SSH credentials and shared SSH authentication helpers.

use std::sync::{Arc, Mutex};

use russh::client::{Handle, KeyboardInteractiveAuthResponse};
use russh::keys::agent::AgentIdentity;
use russh::keys::agent::client::AgentClient;
use russh::keys::{PrivateKeyWithHashAlg, decode_secret_key, load_secret_key};

use crate::ssh_keys;

/// Authentication material for one SSH connect attempt.
#[derive(Clone, Default)]
pub struct ResolvedSshAuth {
    pub username: String,
    pub password: Option<String>,
    pub private_key_pem: Option<String>,
    pub key_passphrase: Option<String>,
    /// When true, also try `~/.ssh` default keys.
    pub allow_default_keys: bool,
    /// When true, also try `SSH_PASSWORD`/`RSTERMINAL_SSH_PASSWORD` env vars.
    pub allow_env_passwords: bool,
}

impl std::fmt::Debug for ResolvedSshAuth {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ResolvedSshAuth")
            .field("username", &self.username)
            .field("has_password", &self.password.is_some())
            .field("has_private_key", &self.private_key_pem.is_some())
            .field("has_key_passphrase", &self.key_passphrase.is_some())
            .field("allow_default_keys", &self.allow_default_keys)
            .field("allow_env_passwords", &self.allow_env_passwords)
            .finish()
    }
}

impl Drop for ResolvedSshAuth {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        if let Some(password) = self.password.as_mut() {
            password.zeroize();
        }
        if let Some(pem) = self.private_key_pem.as_mut() {
            pem.zeroize();
        }
        if let Some(passphrase) = self.key_passphrase.as_mut() {
            passphrase.zeroize();
        }
    }
}

impl ResolvedSshAuth {
    /// Legacy connection fields when no AuthUser is linked.
    pub fn from_legacy(username: Option<&str>, password: Option<&str>) -> Self {
        Self {
            username: username.unwrap_or("root").to_string(),
            password: password.map(|s| s.to_string()),
            private_key_pem: None,
            key_passphrase: None,
            allow_default_keys: true,
            allow_env_passwords: true,
        }
    }

    /// True when a configured private key should be attempted first.
    pub fn has_private_key(&self) -> bool {
        self.private_key_pem
            .as_deref()
            .is_some_and(|pem| !pem.trim().is_empty())
    }
}

/// Which method actually authenticated an SSH connection.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SshAuthMethod {
    PublicKey,
    Agent,
    DefaultKey,
    Password,
    KeyboardInteractive,
    None,
}

/// Result details reported by the authentication helper.
#[derive(Debug, Clone)]
pub struct SshAuthOutcome {
    pub method: SshAuthMethod,
    pub key_attempted: bool,
    pub key_accepted: bool,
}

#[derive(Debug, Clone, Default)]
struct SshAuthReport {
    completed: bool,
    success: bool,
    method: Option<SshAuthMethod>,
    key_configured: bool,
    key_attempted: bool,
    key_accepted: bool,
    error: Option<String>,
}

/// Thread-safe authentication report shared between the SSH worker and the
/// engine session. Used to detect password fallback when a key is configured.
#[derive(Debug, Clone, Default)]
pub struct SshAuthState {
    inner: Arc<Mutex<SshAuthReport>>,
}

impl SshAuthState {
    pub fn new(key_configured: bool) -> Self {
        Self {
            inner: Arc::new(Mutex::new(SshAuthReport {
                key_configured,
                ..Default::default()
            })),
        }
    }

    fn lock_report(&self) -> std::sync::MutexGuard<'_, SshAuthReport> {
        self.inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    pub fn complete_ok(&self, outcome: SshAuthOutcome) {
        let mut report = self.lock_report();
        report.completed = true;
        report.success = true;
        report.method = Some(outcome.method);
        report.key_attempted = outcome.key_attempted;
        report.key_accepted = outcome.key_accepted;
        report.error = None;
    }

    pub fn fail(&self, error: impl Into<String>) {
        let mut report = self.lock_report();
        report.completed = true;
        report.success = false;
        report.error = Some(error.into());
    }

    /// True when a key was configured, key auth did not succeed, and a
    /// password-based method actually authenticated the connection.
    pub fn password_fallback(&self) -> bool {
        let report = self.lock_report();
        report.completed
            && report.success
            && report.key_configured
            && report.key_attempted
            && !report.key_accepted
            && matches!(
                report.method,
                Some(SshAuthMethod::Password | SshAuthMethod::KeyboardInteractive)
            )
    }

    pub fn error(&self) -> Option<String> {
        self.lock_report().error.clone()
    }
}

/// Authenticate an SSH handle. Configured private keys are always attempted
/// before the password fallback; `none` is tried last.
pub async fn authenticate_handle<H: russh::client::Handler>(
    handle: &mut Handle<H>,
    auth: &ResolvedSshAuth,
) -> Result<SshAuthOutcome, String> {
    let user = auth.username.as_str();
    let mut key_attempted = false;
    let mut key_error: Option<String> = None;

    if let Some(pem) = auth
        .private_key_pem
        .as_deref()
        .filter(|pem| !pem.trim().is_empty())
    {
        key_attempted = true;
        let passphrase = auth.key_passphrase.as_deref().filter(|p| !p.is_empty());
        match decode_secret_key(pem, passphrase) {
            Ok(key) => {
                if try_public_key(handle, user, key).await? {
                    return Ok(SshAuthOutcome {
                        method: SshAuthMethod::PublicKey,
                        key_attempted,
                        key_accepted: true,
                    });
                }
            }
            Err(e) => {
                let message = if e.to_string().contains("encrypted") {
                    "Private key is encrypted; enter its passphrase".to_string()
                } else if passphrase.is_some() {
                    format!("Failed to decrypt private key (check the passphrase): {e}")
                } else {
                    format!("Failed to decode private key: {e}")
                };
                log::warn!("configured SSH key could not be used: {message}");
                key_error = Some(message);
            }
        }
    }

    if try_agent_auth(handle, user, &mut key_attempted).await {
        return Ok(SshAuthOutcome {
            method: SshAuthMethod::Agent,
            key_attempted,
            key_accepted: true,
        });
    }

    if auth.allow_default_keys {
        for path in ssh_keys::default_key_paths() {
            if !path.is_file() {
                continue;
            }
            let Ok(key) = load_secret_key(&path, None) else {
                continue;
            };
            if try_public_key(handle, user, key).await? {
                return Ok(SshAuthOutcome {
                    method: SshAuthMethod::DefaultKey,
                    key_attempted,
                    key_accepted: true,
                });
            }
        }
    }

    let mut password = auth.password.clone().filter(|p| !p.is_empty());
    if auth.allow_env_passwords {
        password = password
            .or_else(|| std::env::var("SSH_PASSWORD").ok().filter(|p| !p.is_empty()))
            .or_else(|| {
                std::env::var("RSTERMINAL_SSH_PASSWORD")
                    .ok()
                    .filter(|p| !p.is_empty())
            });
    }

    if let Some(pw) = password.as_deref() {
        if handle
            .authenticate_password(user, pw)
            .await
            .map(|r| r.success())
            .unwrap_or(false)
        {
            return Ok(SshAuthOutcome {
                method: SshAuthMethod::Password,
                key_attempted,
                key_accepted: false,
            });
        }
        if try_keyboard_interactive(handle, user, pw).await {
            return Ok(SshAuthOutcome {
                method: SshAuthMethod::KeyboardInteractive,
                key_attempted,
                key_accepted: false,
            });
        }
    }

    if handle
        .authenticate_none(user)
        .await
        .map(|r| r.success())
        .unwrap_or(false)
    {
        return Ok(SshAuthOutcome {
            method: SshAuthMethod::None,
            key_attempted,
            key_accepted: false,
        });
    }

    let base = "SSH authentication failed (tried public keys, password, and keyboard-interactive)";
    Err(match key_error {
        Some(err) => format!("{base}: {err}"),
        None => base.to_string(),
    })
}

async fn try_agent_auth<H: russh::client::Handler>(
    handle: &mut Handle<H>,
    user: &str,
    key_attempted: &mut bool,
) -> bool {
    #[cfg(unix)]
    let client = {
        let Some(sock) = std::env::var_os("SSH_AUTH_SOCK").filter(|value| !value.is_empty()) else {
            return false;
        };
        match AgentClient::connect_uds(std::path::PathBuf::from(sock)).await {
            Ok(client) => client,
            Err(error) => {
                log::debug!("SSH agent unavailable: {error}");
                return false;
            }
        }
    };
    #[cfg(windows)]
    let client = match AgentClient::connect_named_pipe(r"\\.\pipe\openssh-ssh-agent").await {
        Ok(client) => client,
        Err(error) => {
            log::debug!("SSH agent unavailable: {error}");
            return false;
        }
    };
    #[cfg(not(any(unix, windows)))]
    {
        let _ = (handle, user, key_attempted);
        return false;
    }
    #[cfg(any(unix, windows))]
    {
        let mut agent = client.dynamic();
        if let Some(binding) = handle.agent_session_binding().cloned() {
            let _ = agent.bind_session(&binding, false).await;
        }
        let identities = match agent.request_identities().await {
            Ok(identities) => identities,
            Err(error) => {
                log::debug!("SSH agent identity request failed: {error}");
                return false;
            }
        };
        if identities.is_empty() {
            return false;
        }
        *key_attempted = true;
        let hash = handle
            .best_supported_rsa_hash()
            .await
            .ok()
            .flatten()
            .flatten();
        for identity in identities {
            let success = match identity {
                AgentIdentity::PublicKey { key, .. } => handle
                    .authenticate_publickey_with(user, key, hash, &mut agent)
                    .await
                    .map(|result| result.success())
                    .unwrap_or(false),
                AgentIdentity::Certificate { certificate, .. } => handle
                    .authenticate_certificate_with(user, certificate, hash, &mut agent)
                    .await
                    .map(|result| result.success())
                    .unwrap_or(false),
            };
            if success {
                return true;
            }
        }
        false
    }
}

async fn try_public_key<H: russh::client::Handler>(
    handle: &mut Handle<H>,
    user: &str,
    key: russh::keys::PrivateKey,
) -> Result<bool, String> {
    let hash = handle
        .best_supported_rsa_hash()
        .await
        .map_err(|e| e.to_string())?
        .flatten();
    let key = PrivateKeyWithHashAlg::new(Arc::new(key), hash);
    Ok(handle
        .authenticate_publickey(user, key)
        .await
        .map(|r| r.success())
        .unwrap_or(false))
}

async fn try_keyboard_interactive<H: russh::client::Handler>(
    handle: &mut Handle<H>,
    user: &str,
    password: &str,
) -> bool {
    let mut resp = match handle
        .authenticate_keyboard_interactive_start(user, None::<String>)
        .await
    {
        Ok(r) => r,
        Err(_) => return false,
    };

    loop {
        match resp {
            KeyboardInteractiveAuthResponse::Success => return true,
            KeyboardInteractiveAuthResponse::Failure { .. } => return false,
            KeyboardInteractiveAuthResponse::InfoRequest { prompts, .. } => {
                let answers: Vec<String> = prompts.iter().map(|_| password.to_string()).collect();
                resp = match handle
                    .authenticate_keyboard_interactive_respond(answers)
                    .await
                {
                    Ok(r) => r,
                    Err(_) => return false,
                };
            }
        }
    }
}

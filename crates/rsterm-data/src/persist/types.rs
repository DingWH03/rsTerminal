//! Domain types for persisted connections, profiles, secrets, and commands.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use rsterm_config::{
    BellStyle, CursorStyle, KeyboardMode, SSH_OSC7_PROMPT_COMMAND, TerminalTheme, TerminalType,
};

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq)]
pub enum ConnectionType {
    Local,
    Ssh,
    Serial,
    Ble,
}

impl ConnectionType {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Local => "local",
            Self::Ssh => "ssh",
            Self::Serial => "serial",
            Self::Ble => "ble",
        }
    }

    pub fn from_str_db(s: &str) -> Option<Self> {
        match s {
            "local" | "Local" => Some(Self::Local),
            "ssh" | "Ssh" => Some(Self::Ssh),
            "serial" | "Serial" => Some(Self::Serial),
            "ble" | "Ble" => Some(Self::Ble),
            _ => None,
        }
    }
}

/// Default env for a new local connection.
pub fn default_local_env_vars() -> HashMap<String, String> {
    let term = std::env::var("TERM")
        .ok()
        .filter(|s| !s.is_empty() && s != "dumb" && s != "unknown")
        .unwrap_or_else(|| "xterm-256color".to_string());
    let colorterm = std::env::var("COLORTERM")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "truecolor".to_string());
    HashMap::from([
        ("TERM".to_string(), term),
        ("COLORTERM".to_string(), colorterm),
        (
            "LC_ALL".to_string(),
            std::env::var("LC_ALL").unwrap_or_else(|_| "en_US.UTF-8".to_string()),
        ),
    ])
}

/// Default env for a new SSH connection (includes OSC7 prompt hook).
pub fn default_ssh_env_vars() -> HashMap<String, String> {
    HashMap::from([
        ("TERM".to_string(), "xterm-256color".to_string()),
        ("LANG".to_string(), "en_US.UTF-8".to_string()),
        (
            "PROMPT_COMMAND".to_string(),
            SSH_OSC7_PROMPT_COMMAND.to_string(),
        ),
    ])
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct SavedPortForward {
    /// `local` (-L), `remote` (-R), or `dynamic` (-D/SOCKS5).
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    pub bind_host: String,
    #[serde(default)]
    pub bind_port: u16,
    #[serde(default)]
    pub target_host: String,
    #[serde(default)]
    pub target_port: u16,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct SavedConnection {
    pub id: String,
    pub name: String,
    pub conn_type: ConnectionType,
    #[serde(default)]
    pub favorite: bool,
    pub last_connected: Option<String>,
    pub shell: Option<String>,
    #[serde(default)]
    pub working_dir: Option<String>,
    pub ssh_host: Option<String>,
    pub ssh_port: Option<u16>,
    pub ssh_user: Option<String>,
    pub ssh_password: Option<String>,
    /// Optional `[user@]host[:port]` or saved-connection-name chain (comma separated).
    #[serde(default)]
    pub proxy_jump: Option<String>,
    /// Configured port forwards active while this SSH session is connected.
    #[serde(default)]
    pub port_forwards: Vec<SavedPortForward>,
    #[serde(default)]
    pub auth_user_id: Option<String>,
    /// FK → [`TerminalProfile::id`]; `None` → app default profile.
    #[serde(default)]
    pub profile_id: Option<String>,
    /// Per-connection environment variables (Local PTY / SSH `set_env`).
    #[serde(default)]
    pub env_vars: HashMap<String, String>,
    pub serial_port: Option<String>,
    pub serial_baud: Option<u32>,
    pub ble_device: Option<String>,
}

impl SavedConnection {
    pub fn new_local(name: &str, shell: Option<&str>) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            conn_type: ConnectionType::Local,
            favorite: false,
            last_connected: None,
            shell: shell.map(|s| s.to_string()),
            working_dir: None,
            ssh_host: None,
            ssh_port: None,
            ssh_user: None,
            ssh_password: None,
            proxy_jump: None,
            port_forwards: Vec::new(),
            auth_user_id: None,
            profile_id: None,
            env_vars: default_local_env_vars(),
            serial_port: None,
            serial_baud: None,
            ble_device: None,
        }
    }

    pub fn new_ssh(name: &str, host: &str, port: u16, user: &str) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            conn_type: ConnectionType::Ssh,
            favorite: false,
            last_connected: None,
            shell: None,
            working_dir: None,
            ssh_host: Some(host.to_string()),
            ssh_port: Some(port),
            ssh_user: Some(user.to_string()),
            ssh_password: None,
            proxy_jump: None,
            port_forwards: Vec::new(),
            auth_user_id: None,
            profile_id: None,
            env_vars: default_ssh_env_vars(),
            serial_port: None,
            serial_baud: None,
            ble_device: None,
        }
    }

    pub fn new_serial(name: &str, port: &str, baud: u32) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            conn_type: ConnectionType::Serial,
            favorite: false,
            last_connected: None,
            shell: None,
            working_dir: None,
            ssh_host: None,
            ssh_port: None,
            ssh_user: None,
            ssh_password: None,
            proxy_jump: None,
            port_forwards: Vec::new(),
            auth_user_id: None,
            profile_id: None,
            env_vars: HashMap::new(),
            serial_port: Some(port.to_string()),
            serial_baud: Some(baud),
            ble_device: None,
        }
    }

    pub fn new_ble(name: &str, device: &str) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            conn_type: ConnectionType::Ble,
            favorite: false,
            last_connected: None,
            shell: None,
            working_dir: None,
            ssh_host: None,
            ssh_port: None,
            ssh_user: None,
            ssh_password: None,
            proxy_jump: None,
            port_forwards: Vec::new(),
            auth_user_id: None,
            profile_id: None,
            env_vars: HashMap::new(),
            serial_port: None,
            serial_baud: None,
            ble_device: Some(device.to_string()),
        }
    }
}

/// Terminal appearance/behavior profile (SQLite). No environment variables.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TerminalProfile {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub terminal_font: String,
    pub font_size: f32,
    #[serde(default = "default_line_spacing")]
    pub line_spacing: f32,
    #[serde(default = "default_cell_width_scale")]
    pub cell_width_scale: f32,
    pub theme: TerminalTheme,
    pub cursor_style: CursorStyle,
    #[serde(default = "default_true")]
    pub bold_is_bright: bool,
    pub scrollback_lines: usize,
    #[serde(default)]
    pub terminal_type: TerminalType,
    #[serde(default)]
    pub bell: BellStyle,
    #[serde(default = "default_true")]
    pub enable_bracketed_paste: bool,
    #[serde(default = "default_true")]
    pub enable_sgr_mouse: bool,
    #[serde(default = "default_true")]
    pub auto_wrap: bool,
    #[serde(default)]
    pub word_separators: String,
    pub keyboard_mode: KeyboardMode,
    #[serde(default)]
    pub is_default: bool,
}

fn default_line_spacing() -> f32 {
    1.0
}
fn default_cell_width_scale() -> f32 {
    1.0
}
fn default_true() -> bool {
    true
}

impl Default for TerminalProfile {
    fn default() -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: "Default".to_string(),
            description: String::new(),
            terminal_font: String::new(),
            font_size: 14.0,
            line_spacing: 1.0,
            cell_width_scale: 1.0,
            theme: TerminalTheme::default(),
            cursor_style: CursorStyle::default(),
            bold_is_bright: true,
            scrollback_lines: 5000,
            terminal_type: TerminalType::default(),
            bell: BellStyle::default(),
            enable_bracketed_paste: true,
            enable_sgr_mouse: true,
            auto_wrap: true,
            word_separators: " /\\()\"'-:,.;<>~!@#$%^&*|+=[]{}~?│".to_string(),
            keyboard_mode: KeyboardMode::Special,
            is_default: true,
        }
    }
}

impl TerminalProfile {
    pub fn duplicate(&self, new_name: &str) -> Self {
        let mut copy = self.clone();
        copy.id = uuid::Uuid::new_v4().to_string();
        copy.name = new_name.to_string();
        copy.is_default = false;
        copy
    }
}

/// Resolve a profile by id, or the default / first profile.
pub fn resolve_profile<'a>(
    profiles: &'a [TerminalProfile],
    id: Option<&str>,
) -> &'a TerminalProfile {
    if let Some(id) = id
        && let Some(p) = profiles.iter().find(|p| p.id == id)
    {
        return p;
    }
    profiles
        .iter()
        .find(|p| p.is_default)
        .or_else(|| profiles.first())
        .unwrap_or_else(|| {
            static FALLBACK: std::sync::LazyLock<TerminalProfile> =
                std::sync::LazyLock::new(TerminalProfile::default);
            &FALLBACK
        })
}

/// Shape of a profile entry inside legacy `settings.json`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LegacyProfileJson {
    pub name: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub terminal_font: String,
    #[serde(default = "default_font_size")]
    pub font_size: f32,
    #[serde(default = "default_line_spacing")]
    pub line_spacing: f32,
    #[serde(default = "default_cell_width_scale")]
    pub cell_width_scale: f32,
    #[serde(default)]
    pub theme: TerminalTheme,
    #[serde(default)]
    pub cursor_style: CursorStyle,
    #[serde(default = "default_true")]
    pub bold_is_bright: bool,
    #[serde(default = "default_scrollback")]
    pub scrollback_lines: usize,
    #[serde(default)]
    pub terminal_type: TerminalType,
    #[serde(default)]
    pub bell: BellStyle,
    #[serde(default = "default_true")]
    pub enable_bracketed_paste: bool,
    #[serde(default = "default_true")]
    pub enable_sgr_mouse: bool,
    #[serde(default = "default_true")]
    pub auto_wrap: bool,
    #[serde(default)]
    pub word_separators: String,
    #[serde(default)]
    pub keyboard_mode: KeyboardMode,
    #[serde(default)]
    pub env_vars: HashMap<String, String>,
}

fn default_font_size() -> f32 {
    14.0
}
fn default_scrollback() -> usize {
    5000
}

impl LegacyProfileJson {
    pub fn into_terminal_profile(self, is_default: bool) -> TerminalProfile {
        TerminalProfile {
            id: uuid::Uuid::new_v4().to_string(),
            name: self.name,
            description: self.description,
            terminal_font: self.terminal_font,
            font_size: self.font_size,
            line_spacing: self.line_spacing,
            cell_width_scale: self.cell_width_scale,
            theme: self.theme,
            cursor_style: self.cursor_style,
            bold_is_bright: self.bold_is_bright,
            scrollback_lines: self.scrollback_lines,
            terminal_type: self.terminal_type,
            bell: self.bell,
            enable_bracketed_paste: self.enable_bracketed_paste,
            enable_sgr_mouse: self.enable_sgr_mouse,
            auto_wrap: self.auto_wrap,
            word_separators: if self.word_separators.is_empty() {
                TerminalProfile::default().word_separators
            } else {
                self.word_separators
            },
            keyboard_mode: self.keyboard_mode,
            is_default,
        }
    }
}

/// Stored SSH key pair. Private material stays in the local database and is
/// never exposed through the UI-facing DTO layer.
#[derive(Clone, Serialize, Deserialize)]
pub struct SshKey {
    pub id: String,
    pub name: String,
    /// `ed25519` | `rsa` | `ecdsa`
    pub algorithm: String,
    /// OpenSSH `authorized_keys` public key line.
    pub public_key: String,
    /// OpenSSH/PEM private key text (encrypted when `encrypted` is true).
    pub private_key: String,
    /// Passphrase available in memory. Only persisted when `passphrase_saved`.
    pub passphrase: Option<String>,
    /// Whether the key pair itself is encrypted with a passphrase.
    pub encrypted: bool,
    /// Whether `passphrase` may be written to the local database.
    pub passphrase_saved: bool,
    /// SHA-256 fingerprint, e.g. `SHA256:...`.
    pub fingerprint: String,
    pub created_at: i64,
    pub updated_at: i64,
}

impl SshKey {
    pub fn new(
        name: &str,
        algorithm: &str,
        public_key: &str,
        private_key: &str,
        passphrase: Option<&str>,
        encrypted: bool,
        fingerprint: &str,
    ) -> Self {
        let now = now_secs();
        let saved = passphrase.filter(|p| !p.is_empty()).map(str::to_string);
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            algorithm: algorithm.to_string(),
            public_key: public_key.to_string(),
            private_key: private_key.to_string(),
            passphrase_saved: saved.is_some(),
            passphrase: saved,
            encrypted,
            fingerprint: fingerprint.to_string(),
            created_at: now,
            updated_at: now,
        }
    }
}

/// SSH login credentials. Password and key reference may both be present;
/// key auth is attempted first and password is the fallback.
#[derive(Clone, Serialize, Deserialize)]
pub struct AuthUser {
    pub id: String,
    pub name: String,
    pub username: String,
    pub password: Option<String>,
    pub ssh_key_id: Option<String>,
}

impl AuthUser {
    pub fn new(
        name: &str,
        username: &str,
        password: Option<&str>,
        ssh_key_id: Option<&str>,
    ) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            username: username.to_string(),
            password: password.filter(|p| !p.is_empty()).map(str::to_string),
            ssh_key_id: ssh_key_id.filter(|k| !k.is_empty()).map(str::to_string),
        }
    }
}

/// Legacy inline private key stored on an old `auth_users` row.
#[derive(Clone, Serialize, Deserialize)]
pub struct LegacyAuthUserKey {
    pub user_id: String,
    pub user_name: String,
    pub private_key: String,
    pub key_passphrase: Option<String>,
}

impl Drop for SavedConnection {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        if let Some(password) = self.ssh_password.as_mut() {
            password.zeroize();
        }
    }
}

impl Drop for SshKey {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        self.private_key.zeroize();
        if let Some(passphrase) = self.passphrase.as_mut() {
            passphrase.zeroize();
        }
    }
}

impl Drop for AuthUser {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        if let Some(password) = self.password.as_mut() {
            password.zeroize();
        }
    }
}

impl Drop for LegacyAuthUserKey {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        self.private_key.zeroize();
        if let Some(passphrase) = self.key_passphrase.as_mut() {
            passphrase.zeroize();
        }
    }
}

impl std::fmt::Debug for SavedConnection {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SavedConnection")
            .field("id", &self.id)
            .field("name", &self.name)
            .field("conn_type", &self.conn_type)
            .field("ssh_host", &self.ssh_host)
            .field("ssh_port", &self.ssh_port)
            .field("ssh_user", &self.ssh_user)
            .field("has_ssh_password", &self.ssh_password.is_some())
            .finish_non_exhaustive()
    }
}

impl std::fmt::Debug for SshKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SshKey")
            .field("id", &self.id)
            .field("name", &self.name)
            .field("algorithm", &self.algorithm)
            .field("fingerprint", &self.fingerprint)
            .field("encrypted", &self.encrypted)
            .field("passphrase_saved", &self.passphrase_saved)
            .field("has_passphrase", &self.passphrase.is_some())
            .field("private_key", &"<redacted>")
            .finish_non_exhaustive()
    }
}

impl std::fmt::Debug for AuthUser {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("AuthUser")
            .field("id", &self.id)
            .field("name", &self.name)
            .field("username", &self.username)
            .field("has_password", &self.password.is_some())
            .field("ssh_key_id", &self.ssh_key_id)
            .finish()
    }
}

impl std::fmt::Debug for LegacyAuthUserKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LegacyAuthUserKey")
            .field("user_id", &self.user_id)
            .field("user_name", &self.user_name)
            .field("private_key", &"<redacted>")
            .field("has_key_passphrase", &self.key_passphrase.is_some())
            .finish()
    }
}

fn now_secs() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FavoriteCommand {
    pub id: String,
    pub name: String,
    pub command: String,
    pub auto_execute: bool,
    pub sort_order: i64,
}

impl FavoriteCommand {
    pub fn new(name: &str, command: &str, auto_execute: bool) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            command: command.to_string(),
            auto_execute,
            sort_order: 0,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
pub enum SecretBackendKind {
    #[default]
    Local,
    System,
}

impl SecretBackendKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Local => "local",
            Self::System => "system",
        }
    }

    pub fn from_str_db(s: &str) -> Self {
        match s {
            "system" => Self::System,
            _ => Self::Local,
        }
    }
}

#[derive(Clone, Serialize, Deserialize)]
pub struct SecretRecord {
    pub id: String,
    pub name: String,
    pub kind: String,
    pub payload: String,
    pub backend: SecretBackendKind,
    pub created_at: i64,
}

impl std::fmt::Debug for SecretRecord {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SecretRecord")
            .field("id", &self.id)
            .field("name", &self.name)
            .field("kind", &self.kind)
            .field("payload", &"<redacted>")
            .field("backend", &self.backend)
            .field("created_at", &self.created_at)
            .finish()
    }
}

impl Drop for SecretRecord {
    fn drop(&mut self) {
        use zeroize::Zeroize;
        self.payload.zeroize();
    }
}

impl SecretRecord {
    pub fn new_local(name: &str, kind: &str, payload: &str) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            name: name.to_string(),
            kind: kind.to_string(),
            payload: payload.to_string(),
            backend: SecretBackendKind::Local,
            created_at: std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_profile_uses_function_key_layout() {
        assert_eq!(
            TerminalProfile::default().keyboard_mode,
            KeyboardMode::Special
        );
    }

    #[test]
    fn sensitive_persisted_types_redact_debug_output() {
        let mut conn = SavedConnection::new_ssh("host", "example.com", 22, "root");
        conn.ssh_password = Some("conn-secret".into());
        let user = AuthUser::new("alice", "alice", Some("user-secret"), None);
        let key = SshKey::new(
            "work",
            "ed25519",
            "ssh-ed25519 AAAA test",
            "PRIVATE-KEY-SECRET",
            Some("pass-secret"),
            true,
            "SHA256:test",
        );
        let legacy = LegacyAuthUserKey {
            user_id: "u".into(),
            user_name: "alice".into(),
            private_key: "LEGACY-KEY-SECRET".into(),
            key_passphrase: Some("legacy-pass-secret".into()),
        };
        let secret = SecretRecord::new_local("name", "token", "payload-secret");
        let output = format!("{conn:?} {user:?} {key:?} {legacy:?} {secret:?}");
        for leaked in [
            "conn-secret",
            "user-secret",
            "PRIVATE-KEY-SECRET",
            "pass-secret",
            "LEGACY-KEY-SECRET",
            "legacy-pass-secret",
            "payload-secret",
        ] {
            assert!(!output.contains(leaked), "debug leaked {leaked}");
        }
        assert!(output.contains("<redacted>"));
    }
}

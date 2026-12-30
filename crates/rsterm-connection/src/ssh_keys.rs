//! OpenSSH key path helpers, key pair generation/import/export, and install
//! command generation. All key material handling lives in Rust.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use russh::keys::decode_secret_key;
use russh::keys::ssh_key::{Algorithm, HashAlg, LineEnding, PrivateKey, PublicKey};

/// Maximum private/public key file size accepted on import.
const MAX_KEY_FILE_BYTES: u64 = 1024 * 1024;

/// Normalized key pair material ready to be stored in the local database.
#[derive(Debug, Clone)]
pub struct KeyMaterial {
    pub algorithm: String,
    pub public_key: String,
    pub private_key: String,
    pub passphrase: Option<String>,
    pub fingerprint: String,
}

/// Candidate private key found under the local `~/.ssh` directory.
#[derive(Debug, Clone)]
pub struct SystemKeyCandidate {
    pub path: String,
    pub name: String,
    pub public_key: Option<String>,
    pub fingerprint: Option<String>,
    pub has_public_key: bool,
}

static SSH_HOME_OVERRIDE: OnceLock<PathBuf> = OnceLock::new();

/// Override the base directory used for `.ssh` lookups (Android app sandbox).
/// Must be called before the first SSH key/host-key access.
pub fn set_ssh_home_dir(path: PathBuf) -> bool {
    SSH_HOME_OVERRIDE.set(path).is_ok()
}

/// User home directory (`$HOME` / `%USERPROFILE%`, or the Android app sandbox).
pub fn ssh_home_dir() -> Option<PathBuf> {
    if let Some(dir) = SSH_HOME_OVERRIDE.get() {
        return Some(dir.clone());
    }
    if let Some(u) = directories::UserDirs::new() {
        return Some(u.home_dir().to_path_buf());
    }
    #[cfg(windows)]
    {
        return std::env::var_os("USERPROFILE").map(PathBuf::from);
    }
    #[cfg(not(windows))]
    {
        None
    }
}

/// Default private keys under `~/.ssh` (same layout as OpenSSH on Windows).
pub fn default_key_paths() -> Vec<PathBuf> {
    let Some(home) = ssh_home_dir() else {
        return Vec::new();
    };
    let ssh_dir = home.join(".ssh");
    ["id_ed25519", "id_rsa", "id_ecdsa"]
        .into_iter()
        .map(|name| ssh_dir.join(name))
        .collect()
}

pub fn system_ssh_dir() -> Result<PathBuf, String> {
    ssh_home_dir()
        .map(|home| home.join(".ssh"))
        .ok_or_else(|| "Could not locate the home directory".to_string())
}

/// Generate a new key pair. `algorithm` accepts `ed25519` (default) or `rsa`.
pub fn generate_key_pair(
    algorithm: &str,
    comment: &str,
    passphrase: Option<&str>,
) -> Result<KeyMaterial, String> {
    let algorithm_kind = match algorithm.trim().to_ascii_lowercase().as_str() {
        "" | "ed25519" => Algorithm::Ed25519,
        "rsa" | "rsa4096" => Algorithm::Rsa { hash: None },
        other => return Err(format!("Unsupported key algorithm: {other}")),
    };
    let mut rng = rand::rng();
    let mut key = PrivateKey::random(&mut rng, algorithm_kind)
        .map_err(|e| format!("Failed to generate SSH key: {e}"))?;
    let name = comment.trim();
    if !name.is_empty() {
        key.set_comment(name);
    }
    let pass = normalize_passphrase(passphrase);
    let private_key = encode_private_key(&key, pass.as_deref(), &mut rng)?;
    let public_key = public_key_line(key.public_key())?;
    Ok(KeyMaterial {
        algorithm: algorithm_name(key.algorithm()).to_string(),
        public_key,
        private_key,
        passphrase: pass,
        fingerprint: fingerprint(key.public_key()),
    })
}

/// Import a private key string, optionally validated against a companion
/// public key. A missing companion public key is derived from the private key.
pub fn import_key_material(
    private_key_text: &str,
    companion_public_key: Option<&str>,
    passphrase: Option<&str>,
    fallback_comment: &str,
) -> Result<KeyMaterial, String> {
    let pass = normalize_passphrase(passphrase);
    if private_key_text.trim().is_empty() {
        return Err("Private key is empty".to_string());
    }
    if private_key_text.contains("BEGIN PUBLIC KEY")
        || private_key_text.trim_start().starts_with("ssh-")
        || private_key_text.trim_start().starts_with("ecdsa-")
    {
        return Err("Only a public key was provided; a private key is required".to_string());
    }
    let mut key = decode_secret_key(private_key_text, pass.as_deref()).map_err(|e| {
        let message = e.to_string();
        if message.contains("encrypted") {
            "Private key is encrypted; enter its passphrase".to_string()
        } else if pass.is_some() {
            format!("Failed to decrypt private key (check the passphrase): {e}")
        } else {
            format!("Failed to parse private key: {e}")
        }
    })?;
    if let Some(public_text) = companion_public_key {
        let public = parse_public_key_text(public_text)?;
        if public.key_data() != key.public_key().key_data() {
            return Err("Public key does not match private key".to_string());
        }
        let comment = public.comment().as_str_lossy();
        if !comment.trim().is_empty() {
            key.set_comment(comment.trim());
        }
    }
    if key.public_key().comment().as_str_lossy().trim().is_empty()
        && !fallback_comment.trim().is_empty()
    {
        key.set_comment(fallback_comment.trim());
    }
    let mut rng = rand::rng();
    let private_key = encode_private_key(&key, pass.as_deref(), &mut rng)?;
    Ok(KeyMaterial {
        algorithm: algorithm_name(key.algorithm()).to_string(),
        public_key: public_key_line(key.public_key())?,
        private_key,
        passphrase: pass,
        fingerprint: fingerprint(key.public_key()),
    })
}

/// Import a key pair from disk. If `<path>.pub` exists it is validated
/// against the private key; otherwise the public key is derived.
pub fn import_key_from_file(
    path: &Path,
    passphrase: Option<&str>,
    fallback_name: &str,
) -> Result<KeyMaterial, String> {
    if path
        .file_name()
        .map(|n| n.to_string_lossy().ends_with(".pub"))
        .unwrap_or(false)
    {
        return Err("Select the private key file, not a .pub public key".to_string());
    }
    let private_text = read_key_file(path)?;
    let companion = companion_public_path(path);
    let public_text = if companion.is_file() {
        Some(read_key_file(&companion)?)
    } else {
        None
    };
    import_key_material(
        &private_text,
        public_text.as_deref(),
        passphrase,
        fallback_name,
    )
}

/// Export a key pair to `<dest>` and `<dest>.pub`. Both files are required.
pub fn export_key_pair_to_path(
    private_key: &str,
    public_key: &str,
    dest: &Path,
    overwrite: bool,
) -> Result<(PathBuf, PathBuf), String> {
    if dest.as_os_str().is_empty() {
        return Err("Export path is empty".to_string());
    }
    if dest
        .file_name()
        .map(|n| n.to_string_lossy().ends_with(".pub"))
        .unwrap_or(false)
    {
        return Err("Export path must not end with .pub".to_string());
    }
    if public_key.trim().is_empty() {
        return Err("Public key is empty".to_string());
    }
    let public_path = companion_public_path(dest);
    if !overwrite && (dest.exists() || public_path.exists()) {
        return Err(format!("File already exists: {}", dest.display()));
    }
    if let Some(parent) = dest.parent()
        && !parent.as_os_str().is_empty()
    {
        fs::create_dir_all(parent).map_err(|e| format!("Failed to create directory: {e}"))?;
    }
    let public_text = format!("{}\n", public_key.trim());
    let private_text = if private_key.ends_with('\n') {
        private_key.to_string()
    } else {
        format!("{private_key}\n")
    };
    let private_existed = dest.exists();
    write_key_file(dest, &private_text, true)?;
    if let Err(e) = write_key_file(&public_path, &public_text, false) {
        if !private_existed {
            let _ = fs::remove_file(dest);
        }
        return Err(e);
    }
    Ok((dest.to_path_buf(), public_path))
}

/// Export a key pair into `~/.ssh/<filename>` and `<filename>.pub`.
pub fn export_key_to_system(
    private_key: &str,
    public_key: &str,
    filename: &str,
    overwrite: bool,
) -> Result<(PathBuf, PathBuf), String> {
    validate_system_filename(filename)?;
    let dir = system_ssh_dir()?;
    ensure_system_ssh_dir(&dir)?;
    export_key_pair_to_path(private_key, public_key, &dir.join(filename), overwrite)
}

/// List candidate private keys in the local `~/.ssh` directory.
pub fn list_system_key_candidates() -> Result<Vec<SystemKeyCandidate>, String> {
    let dir = system_ssh_dir()?;
    Ok(list_system_key_candidates_in(&dir))
}

/// List candidate private keys in an explicit directory (testable).
pub fn list_system_key_candidates_in(dir: &Path) -> Vec<SystemKeyCandidate> {
    let Ok(entries) = fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let Some(name) = path.file_name().map(|n| n.to_string_lossy().to_string()) else {
            continue;
        };
        if name.ends_with(".pub") || name == "authorized_keys" || name == "known_hosts" {
            continue;
        }
        let Ok(private_text) = read_key_file(&path) else {
            continue;
        };
        if !private_text.contains("PRIVATE KEY") {
            continue;
        }
        let companion = companion_public_path(&path);
        let mut public_key = None;
        let mut fingerprint_value = None;
        let has_public_key = companion.is_file();
        if has_public_key
            && let Ok(public_text) = read_key_file(&companion)
            && let Ok(public) = parse_public_key_text(&public_text)
        {
            public_key = Some(public.to_openssh().unwrap_or_default().trim().to_string());
            fingerprint_value = Some(fingerprint(&public));
        }
        if public_key.is_none()
            && let Ok(key) = decode_secret_key(&private_text, None)
        {
            public_key = public_key_line(key.public_key()).ok();
            fingerprint_value = Some(fingerprint(key.public_key()));
        }
        out.push(SystemKeyCandidate {
            path: path.display().to_string(),
            name,
            public_key,
            fingerprint: fingerprint_value,
            has_public_key,
        });
    }
    out.sort_by(|a, b| a.name.cmp(&b.name));
    out
}

/// Verify that `passphrase` can decrypt the stored private key.
pub fn verify_key_passphrase(private_key: &str, passphrase: &str) -> Result<(), String> {
    if passphrase.is_empty() {
        return Err("Key passphrase is required".to_string());
    }
    decode_secret_key(private_key, Some(passphrase))
        .map(|_| ())
        .map_err(|_| "Incorrect key passphrase".to_string())
}

/// POSIX-shell-safe, idempotent command that appends the public key to the
/// remote user's `authorized_keys` with correct permissions.
pub fn install_key_command(public_key: &str) -> String {
    let key = single_quote(public_key.trim());
    format!(
        "(umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && {{ grep -qxF {key} ~/.ssh/authorized_keys 2>/dev/null || printf '%s\\n' {key} >> ~/.ssh/authorized_keys; }} && chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys)"
    )
}

fn normalize_passphrase(passphrase: Option<&str>) -> Option<String> {
    passphrase
        .filter(|p| !p.is_empty())
        .map(ToString::to_string)
}

fn encode_private_key(
    key: &PrivateKey,
    passphrase: Option<&str>,
    rng: &mut impl rand::CryptoRng,
) -> Result<String, String> {
    let encoded = if let Some(pass) = passphrase {
        let encrypted = key
            .encrypt(rng, pass)
            .map_err(|e| format!("Failed to encrypt private key: {e}"))?;
        encrypted.to_openssh(LineEnding::LF)
    } else {
        key.to_openssh(LineEnding::LF)
    };
    encoded
        .map(|text| text.to_string())
        .map_err(|e| format!("Failed to encode private key: {e}"))
}

fn public_key_line(key: &PublicKey) -> Result<String, String> {
    key.to_openssh()
        .map(|line| line.trim().to_string())
        .map_err(|e| format!("Failed to encode public key: {e}"))
}

fn parse_public_key_text(text: &str) -> Result<PublicKey, String> {
    let line = text
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty() && !line.starts_with('#'))
        .ok_or_else(|| "Public key file is empty".to_string())?;
    PublicKey::from_openssh(line).map_err(|e| format!("Invalid public key: {e}"))
}

fn fingerprint(key: &PublicKey) -> String {
    format!("{}", key.fingerprint(HashAlg::Sha256))
}

fn algorithm_name(algorithm: Algorithm) -> &'static str {
    match algorithm {
        Algorithm::Ed25519 => "ed25519",
        Algorithm::Rsa { .. } => "rsa",
        Algorithm::Ecdsa { .. } => "ecdsa",
        _ => "ssh",
    }
}

fn companion_public_path(path: &Path) -> PathBuf {
    let mut name = path.as_os_str().to_os_string();
    name.push(".pub");
    PathBuf::from(name)
}

fn read_key_file(path: &Path) -> Result<String, String> {
    let meta = fs::metadata(path).map_err(|e| format!("Failed to read {}: {e}", path.display()))?;
    if !meta.is_file() {
        return Err(format!("Not a file: {}", path.display()));
    }
    if meta.len() > MAX_KEY_FILE_BYTES {
        return Err(format!("Key file is too large: {}", path.display()));
    }
    fs::read_to_string(path).map_err(|e| format!("Failed to read {}: {e}", path.display()))
}

fn write_key_file(path: &Path, content: &str, private: bool) -> Result<(), String> {
    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        if private {
            options.mode(0o600);
        } else {
            options.mode(0o644);
        }
    }
    let mut file = options
        .open(path)
        .map_err(|e| format!("Failed to write {}: {e}", path.display()))?;
    file.write_all(content.as_bytes())
        .map_err(|e| format!("Failed to write {}: {e}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = if private { 0o600 } else { 0o644 };
        let _ = fs::set_permissions(path, fs::Permissions::from_mode(mode));
    }
    Ok(())
}

fn ensure_system_ssh_dir(dir: &Path) -> Result<(), String> {
    fs::create_dir_all(dir).map_err(|e| format!("Failed to create {}: {e}", dir.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(dir, fs::Permissions::from_mode(0o700))
            .map_err(|e| format!("Failed to secure {}: {e}", dir.display()))?;
    }
    Ok(())
}

fn validate_system_filename(filename: &str) -> Result<(), String> {
    let name = filename.trim();
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.contains('/')
        || name.contains('\\')
        || name.contains('\0')
        || name.ends_with(".pub")
    {
        return Err("Invalid key file name".to_string());
    }
    Ok(())
}

fn single_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "'\\''"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-key-test-{tag}-{}",
            uuid::Uuid::new_v4().simple()
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn generate_ed25519_and_rsa_round_trip() {
        let ed = generate_key_pair("ed25519", "alice@example", None).unwrap();
        assert_eq!(ed.algorithm, "ed25519");
        assert!(ed.public_key.starts_with("ssh-ed25519 "));
        assert!(ed.private_key.contains("BEGIN OPENSSH PRIVATE KEY"));
        assert!(ed.fingerprint.starts_with("SHA256:"));

        let imported =
            import_key_material(&ed.private_key, Some(&ed.public_key), None, "").unwrap();
        assert_eq!(imported.fingerprint, ed.fingerprint);
        assert_eq!(imported.public_key, ed.public_key);

        let rsa = generate_key_pair("rsa", "rsa-key", None).unwrap();
        assert_eq!(rsa.algorithm, "rsa");
        assert!(rsa.public_key.starts_with("ssh-rsa "));
    }

    #[test]
    fn generate_with_passphrase_requires_matching_password() {
        let key = generate_key_pair("ed25519", "secret", Some("hunter2")).unwrap();
        assert_eq!(key.passphrase.as_deref(), Some("hunter2"));
        assert!(import_key_material(&key.private_key, None, None, "").is_err());
        assert!(import_key_material(&key.private_key, None, Some("wrong"), "").is_err());
        let ok = import_key_material(&key.private_key, None, Some("hunter2"), "").unwrap();
        assert_eq!(ok.fingerprint, key.fingerprint);
    }

    #[test]
    fn verify_passphrase_checks_encrypted_private_key() {
        let key = generate_key_pair("ed25519", "verify", Some("open-sesame")).unwrap();
        assert!(verify_key_passphrase(&key.private_key, "open-sesame").is_ok());
        assert!(verify_key_passphrase(&key.private_key, "wrong").is_err());
        assert!(verify_key_passphrase(&key.private_key, "").is_err());

        let plain = generate_key_pair("ed25519", "plain", None).unwrap();
        assert!(verify_key_passphrase(&plain.private_key, "anything").is_ok());
    }

    #[test]
    fn import_accepts_private_only_and_rejects_public_only_or_mismatch() {
        let first = generate_key_pair("ed25519", "first", None).unwrap();
        let second = generate_key_pair("ed25519", "second", None).unwrap();

        let private_only = import_key_material(&first.private_key, None, None, "derived").unwrap();
        assert_eq!(private_only.fingerprint, first.fingerprint);
        assert_eq!(private_only.algorithm, "ed25519");

        let err = import_key_material(&first.public_key, None, None, "").unwrap_err();
        assert!(err.contains("Only a public key"));

        let err = import_key_material(&first.private_key, Some(&second.public_key), None, "")
            .unwrap_err();
        assert!(err.contains("does not match"));
    }

    #[test]
    fn file_roundtrip_derives_public_and_checks_overwrite() {
        let dir = temp_dir("export");
        let key = generate_key_pair("ed25519", "file-key", None).unwrap();
        let private_path = dir.join("id_ed25519");
        let (priv_out, pub_out) =
            export_key_pair_to_path(&key.private_key, &key.public_key, &private_path, false)
                .unwrap();
        assert_eq!(priv_out, private_path);
        assert_eq!(pub_out, dir.join("id_ed25519.pub"));
        assert!(pub_out.is_file());

        let imported = import_key_from_file(&private_path, None, "file-key").unwrap();
        assert_eq!(imported.fingerprint, key.fingerprint);

        let err = export_key_pair_to_path(&key.private_key, &key.public_key, &private_path, false)
            .unwrap_err();
        assert!(err.contains("already exists"));

        let public_path = dir.join("public.pub");
        fs::write(&public_path, &key.public_key).unwrap();
        let err = import_key_from_file(&public_path, None, "").unwrap_err();
        assert!(err.contains("not a .pub"));

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(&private_path).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600);
            let mode = fs::metadata(&pub_out).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o644);
        }
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn system_candidates_and_export_filename_validation() {
        let dir = temp_dir("system");
        let key = generate_key_pair("ed25519", "sys", None).unwrap();
        let created = export_key_pair_to_path(
            &key.private_key,
            &key.public_key,
            &dir.join("id_ed25519"),
            false,
        )
        .unwrap();
        assert!(created.1.is_file());
        fs::write(dir.join("authorized_keys"), "ssh-ed25519 AAAA test\n").unwrap();
        let candidates = list_system_key_candidates_in(&dir);
        assert_eq!(candidates.len(), 1);
        assert_eq!(candidates[0].name, "id_ed25519");
        assert!(candidates[0].has_public_key);
        assert_eq!(
            candidates[0].fingerprint.as_deref(),
            Some(key.fingerprint.as_str())
        );

        assert!(validate_system_filename("../evil").is_err());
        assert!(validate_system_filename("key.pub").is_err());
        assert!(validate_system_filename("id_ed25519").is_ok());
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn install_command_is_idempotent_and_idempotent_for_quotes() {
        let key = generate_key_pair("ed25519", "bob's key", None).unwrap();
        let command = install_key_command(&key.public_key);
        assert!(command.contains("grep -qxF"));
        assert!(command.contains("chmod 600 ~/.ssh/authorized_keys"));
        assert!(!command.contains('\n'));

        #[cfg(unix)]
        {
            let dir = temp_dir("install");
            for _ in 0..2 {
                let status = std::process::Command::new("sh")
                    .arg("-c")
                    .arg(&command)
                    .env("HOME", &dir)
                    .status()
                    .unwrap();
                assert!(status.success());
            }
            let contents = fs::read_to_string(dir.join(".ssh/authorized_keys")).unwrap();
            assert_eq!(contents.lines().count(), 1);
            assert_eq!(contents.trim(), key.public_key.trim());
            let _ = fs::remove_dir_all(dir);
        }
    }
}

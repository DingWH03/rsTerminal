//! Full-database at-rest encryption for `app.db`.
//!
//! The database lives in memory while the app runs and is serialized to disk
//! as an AES-256-GCM encrypted blob on every mutation. When the user sets a
//! database password, a random 256-bit data key is wrapped with an Argon2id
//! key derived from that password. A local permission-restricted key file
//! provides automatic unlock (the fallback path of the system key storage
//! scheme); if that file is unavailable, the password unwraps the data key.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use aes_gcm::aead::{Aead, Payload};
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};
use argon2::{Algorithm, Argon2, Params, Version};
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::paths::config_dir;

const DB_FILE: &str = "app.db";
const META_FILE: &str = "db.meta.json";
const KEY_FILE: &str = "db.key";
const DB_MAGIC: &[u8; 9] = b"RSTERMDB1";
const NONCE_LEN: usize = 12;
const KEY_LEN: usize = 32;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub(crate) struct DbMeta {
    version: u32,
    salt: String,
    nonce: String,
    wrapped_key: String,
}

fn config_root() -> Result<PathBuf, String> {
    config_dir().ok_or_else(|| "Could not locate the config directory".to_string())
}

fn db_path_in(dir: &Path) -> PathBuf {
    dir.join(DB_FILE)
}

fn meta_path(dir: &Path) -> PathBuf {
    dir.join(META_FILE)
}

fn key_path(dir: &Path) -> PathBuf {
    dir.join(KEY_FILE)
}

fn random_key() -> [u8; KEY_LEN] {
    let mut key = [0u8; KEY_LEN];
    for chunk in key.chunks_mut(8) {
        let bytes = rand::random::<u64>().to_le_bytes();
        chunk.copy_from_slice(&bytes[..chunk.len()]);
    }
    key
}

fn random_nonce() -> [u8; NONCE_LEN] {
    let mut nonce = [0u8; NONCE_LEN];
    let a = rand::random::<u64>().to_le_bytes();
    let b = rand::random::<u32>().to_le_bytes();
    nonce[..8].copy_from_slice(&a);
    nonce[8..].copy_from_slice(&b);
    nonce
}

fn derive_kek(password: &str, salt: &[u8]) -> Result<Zeroizing<[u8; KEY_LEN]>, String> {
    let params = Params::new(19 * 1024, 2, 1, Some(KEY_LEN))
        .map_err(|e| format!("Invalid key derivation parameters: {e}"))?;
    let argon2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut kek = Zeroizing::new([0u8; KEY_LEN]);
    argon2
        .hash_password_into(password.as_bytes(), salt, kek.as_mut())
        .map_err(|e| format!("Failed to derive encryption key: {e}"))?;
    Ok(kek)
}

fn to_hex(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &byte in bytes {
        out.push(HEX[(byte >> 4) as usize] as char);
        out.push(HEX[(byte & 0x0f) as usize] as char);
    }
    out
}

fn from_hex(text: &str) -> Result<Vec<u8>, String> {
    if !text.len().is_multiple_of(2) {
        return Err("Invalid hex data".to_string());
    }
    let (pairs, _) = text.as_bytes().as_chunks::<2>();
    let mut out = Vec::with_capacity(pairs.len());
    for pair in pairs {
        let hi = hex_nibble(pair[0])?;
        let lo = hex_nibble(pair[1])?;
        out.push((hi << 4) | lo);
    }
    Ok(out)
}

fn hex_nibble(byte: u8) -> Result<u8, String> {
    match byte {
        b'0'..=b'9' => Ok(byte - b'0'),
        b'a'..=b'f' => Ok(byte - b'a' + 10),
        b'A'..=b'F' => Ok(byte - b'A' + 10),
        _ => Err("Invalid hex data".to_string()),
    }
}

fn encrypt_bytes(key: &[u8; KEY_LEN], aad: &[u8], plaintext: &[u8]) -> Result<Vec<u8>, String> {
    let cipher =
        Aes256Gcm::new_from_slice(key).map_err(|_| "Invalid encryption key".to_string())?;
    let nonce = random_nonce();
    let ciphertext = cipher
        .encrypt(
            Nonce::from_slice(&nonce),
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| "Failed to encrypt database".to_string())?;
    let mut out = Vec::with_capacity(NONCE_LEN + ciphertext.len());
    out.extend_from_slice(&nonce);
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

fn decrypt_bytes(key: &[u8; KEY_LEN], aad: &[u8], data: &[u8]) -> Result<Vec<u8>, String> {
    if data.len() < NONCE_LEN {
        return Err("Encrypted data is truncated".to_string());
    }
    let cipher =
        Aes256Gcm::new_from_slice(key).map_err(|_| "Invalid encryption key".to_string())?;
    let (nonce, ciphertext) = data.split_at(NONCE_LEN);
    cipher
        .decrypt(
            Nonce::from_slice(nonce),
            Payload {
                msg: ciphertext,
                aad,
            },
        )
        .map_err(|_| "Failed to decrypt database (wrong key or corrupted file)".to_string())
}

/// True when the file starts with the encrypted database header.
pub fn is_encrypted_db(bytes: &[u8]) -> bool {
    bytes.starts_with(DB_MAGIC)
}

/// Encrypt serialized SQLite bytes into the on-disk file format.
pub fn encrypt_database(plaintext: &[u8], key: &[u8; KEY_LEN]) -> Result<Vec<u8>, String> {
    let payload = encrypt_bytes(key, DB_MAGIC, plaintext)?;
    let mut out = Vec::with_capacity(DB_MAGIC.len() + payload.len());
    out.extend_from_slice(DB_MAGIC);
    out.extend_from_slice(&payload);
    Ok(out)
}

/// Decrypt the on-disk encrypted database format back to SQLite bytes.
pub fn decrypt_database(bytes: &[u8], key: &[u8; KEY_LEN]) -> Result<Vec<u8>, String> {
    let payload = bytes
        .strip_prefix(DB_MAGIC)
        .ok_or_else(|| "Not an encrypted database".to_string())?;
    decrypt_bytes(key, DB_MAGIC, payload)
}

fn load_meta_from(dir: &Path) -> Result<Option<DbMeta>, String> {
    let path = meta_path(dir);
    if !path.exists() {
        return Ok(None);
    }
    let data = fs::read_to_string(&path).map_err(|e| e.to_string())?;
    let meta: DbMeta = serde_json::from_str(&data).map_err(|e| e.to_string())?;
    if meta.version != 1 {
        return Err("Unsupported database encryption metadata version".to_string());
    }
    Ok(Some(meta))
}

fn save_meta_to(dir: &Path, meta: &DbMeta) -> Result<(), String> {
    let data = serde_json::to_vec(meta).map_err(|e| e.to_string())?;
    write_atomic(&meta_path(dir), &data, true)
}

fn create_meta(dek: &[u8; KEY_LEN], password: &str) -> Result<DbMeta, String> {
    let salt = random_key();
    let kek = derive_kek(password, &salt)?;
    let wrapped = encrypt_bytes(&kek, b"rsterm-db-key", dek)?;
    Ok(DbMeta {
        version: 1,
        salt: to_hex(&salt),
        nonce: to_hex(&wrapped[..NONCE_LEN]),
        wrapped_key: to_hex(&wrapped[NONCE_LEN..]),
    })
}

fn unwrap_meta(meta: &DbMeta, password: &str) -> Result<[u8; KEY_LEN], String> {
    let salt = from_hex(&meta.salt)?;
    let nonce = from_hex(&meta.nonce)?;
    let wrapped_key = from_hex(&meta.wrapped_key)?;
    if nonce.len() != NONCE_LEN {
        return Err("Invalid database key metadata".to_string());
    }
    let kek = derive_kek(password, &salt)?;
    let mut payload = Vec::with_capacity(NONCE_LEN + wrapped_key.len());
    payload.extend_from_slice(&nonce);
    payload.extend_from_slice(&wrapped_key);
    let key = decrypt_bytes(&kek, b"rsterm-db-key", &payload)?;
    if key.len() != KEY_LEN {
        return Err("Invalid database key length".to_string());
    }
    let mut out = [0u8; KEY_LEN];
    out.copy_from_slice(&key);
    Ok(out)
}

fn load_auto_key_from(dir: &Path) -> Result<Option<[u8; KEY_LEN]>, String> {
    let path = key_path(dir);
    if !path.exists() {
        return Ok(None);
    }
    let bytes = fs::read(&path).map_err(|e| e.to_string())?;
    if bytes.len() != KEY_LEN {
        return Ok(None);
    }
    let mut key = [0u8; KEY_LEN];
    key.copy_from_slice(&bytes);
    Ok(Some(key))
}

fn save_auto_key_to(dir: &Path, key: &[u8; KEY_LEN]) -> Result<(), String> {
    write_atomic(&key_path(dir), key, true)
}

pub(crate) fn remove_security_files(dir: &Path) -> Result<(), String> {
    for path in [meta_path(dir), key_path(dir)] {
        if path.exists() {
            fs::remove_file(&path).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

pub(crate) fn load_meta(dir: &Path) -> Result<Option<DbMeta>, String> {
    load_meta_from(dir)
}

pub(crate) fn save_meta(dir: &Path, meta: &DbMeta) -> Result<(), String> {
    save_meta_to(dir, meta)
}

pub(crate) fn new_meta(dek: &[u8; KEY_LEN], password: &str) -> Result<DbMeta, String> {
    create_meta(dek, password)
}

pub(crate) fn unwrap(meta: &DbMeta, password: &str) -> Result<[u8; KEY_LEN], String> {
    unwrap_meta(meta, password)
}

pub(crate) fn load_auto_key(dir: &Path) -> Result<Option<[u8; KEY_LEN]>, String> {
    load_auto_key_from(dir)
}

pub(crate) fn save_auto_key(dir: &Path, key: &[u8; KEY_LEN]) -> Result<(), String> {
    save_auto_key_to(dir, key)
}

pub(crate) fn write_database_file(dir: &Path, bytes: &[u8]) -> Result<(), String> {
    write_atomic(&db_path_in(dir), bytes, true)
}

pub(crate) fn read_database_file(dir: &Path) -> Option<Vec<u8>> {
    let path = db_path_in(dir);
    if !path.is_file() {
        return None;
    }
    fs::read(path).ok()
}

pub(crate) fn generate_data_key() -> [u8; KEY_LEN] {
    random_key()
}

/// Whether startup needs the user to enter the database password.
pub fn database_needs_unlock() -> bool {
    let Ok(dir) = config_root() else {
        return false;
    };
    let Ok(Some(_meta)) = load_meta_from(&dir) else {
        return false;
    };
    let Ok(Some(key)) = load_auto_key_from(&dir) else {
        return true;
    };
    match read_database_file(&dir) {
        Some(bytes) if is_encrypted_db(&bytes) => decrypt_database(&bytes, &key).is_err(),
        _ => false,
    }
}

/// Unlock an encrypted database using the database password and restore the
/// auto-unlock key file for subsequent launches.
pub fn unlock_database_with_password(password: &str) -> Result<(), String> {
    let dir = config_root()?;
    let meta =
        load_meta_from(&dir)?.ok_or_else(|| "Database encryption is not enabled".to_string())?;
    let key = unwrap_meta(&meta, password)?;
    if let Some(bytes) = read_database_file(&dir)
        && is_encrypted_db(&bytes)
    {
        decrypt_database(&bytes, &key)?;
    }
    save_auto_key_to(&dir, &key)?;
    Ok(())
}

fn write_atomic(path: &Path, bytes: &[u8], private: bool) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let mut tmp_name = path.as_os_str().to_os_string();
    tmp_name.push(".tmp");
    let tmp = PathBuf::from(tmp_name);
    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(if private { 0o600 } else { 0o644 });
    }
    let mut file = options.open(&tmp).map_err(|e| e.to_string())?;
    file.write_all(bytes).map_err(|e| e.to_string())?;
    file.flush().map_err(|e| e.to_string())?;
    file.sync_all().map_err(|e| e.to_string())?;
    drop(file);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(
            &tmp,
            fs::Permissions::from_mode(if private { 0o600 } else { 0o644 }),
        );
    }
    #[cfg(windows)]
    if path.exists() {
        let _ = fs::remove_file(path);
    }
    fs::rename(&tmp, path).map_err(|e| e.to_string())?;
    // Persist the directory entry update for crash consistency (best effort on
    // platforms/filesystems that do not support directory fsync).
    if let Some(parent) = path.parent()
        && let Ok(dir) = fs::File::open(parent)
    {
        let _ = dir.sync_all();
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn database_encryption_roundtrip_and_wrong_key_fails() {
        let key = generate_data_key();
        let plain = b"SQLite format 3\0hello secret row";
        let encrypted = encrypt_database(plain, &key).unwrap();
        assert!(is_encrypted_db(&encrypted));
        assert!(!encrypted.windows(6).any(|w| w == b"secret"));
        assert_eq!(decrypt_database(&encrypted, &key).unwrap(), plain);

        let other = generate_data_key();
        assert!(decrypt_database(&encrypted, &other).is_err());
    }

    #[test]
    fn password_meta_wraps_and_unwraps_data_key() {
        let key = generate_data_key();
        let meta = create_meta(&key, "correct horse").unwrap();
        assert_eq!(unwrap_meta(&meta, "correct horse").unwrap(), key);
        assert!(unwrap_meta(&meta, "wrong").is_err());
    }
}

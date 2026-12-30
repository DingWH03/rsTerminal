//! SQLite persistence for connections / profiles / users / commands / secrets.
//!
//! Shell prefs live in [`crate::prefs`]. Do not open `app.db` outside this module.

pub mod db;
pub mod db_security;
pub mod error;
pub mod secret_backend;
pub mod types;

pub use error::PersistError;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard};

use log::info;
use rusqlite::{Connection, MAIN_DB};
use zeroize::Zeroizing;

use crate::paths::config_dir;
use crate::persist::db::schema;
use crate::persist::types::{
    AuthUser, FavoriteCommand, LegacyAuthUserKey, SavedConnection, SecretRecord, SshKey,
    TerminalProfile, default_local_env_vars, default_ssh_env_vars,
};
use crate::prefs::io;

pub use db_security::{database_needs_unlock, unlock_database_with_password};

struct DbCryptoState {
    enabled: bool,
    key: Option<Zeroizing<[u8; 32]>>,
    write_blocked: bool,
}

pub struct Persist {
    db: Mutex<Connection>,
    crypto: Mutex<DbCryptoState>,
    path: Option<PathBuf>,
    flush_count: AtomicU64,
    startup_error: Mutex<Option<String>>,
    _lock: Option<std::fs::File>,
}

fn acquire_process_lock(dir: &Path) -> Result<std::fs::File, String> {
    let path = dir.join("app.db.lock");
    let file = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .open(&path)
        .map_err(|e| format!("Failed to open database lock {}: {e}", path.display()))?;
    file.try_lock().map_err(|_| {
        format!(
            "Database is already in use by another process ({})",
            path.display()
        )
    })?;
    Ok(file)
}

fn purge_migration_backups(dir: &Path) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if name.starts_with("app.db.bak-") {
            let path = entry.path();
            if let Err(error) = std::fs::remove_file(&path) {
                log::warn!(
                    "failed to remove old database migration backup {}: {error}",
                    path.display()
                );
            }
        }
    }
}

impl Persist {
    pub fn open() -> Self {
        Self::open_at(config_dir())
    }

    /// Open or create the database inside an explicit config directory.
    ///
    /// Useful for embedders and tests that must avoid the user's real config
    /// directory. The same cross-process exclusive lock still applies.
    pub fn open_in_dir(dir: impl Into<PathBuf>) -> Self {
        Self::open_at(Some(dir.into()))
    }

    fn open_at(dir: Option<PathBuf>) -> Self {
        let path = dir.as_ref().map(|d| d.join("app.db"));
        let mut startup_error: Option<String> = None;
        let mut write_blocked = false;
        let mut lock_file = None;
        let mut dir_ready = true;
        let mut migration_backup: Option<PathBuf> = None;
        if let Some(dir) = &dir
            && let Err(error) = crate::paths::ensure_private_dir(dir)
        {
            startup_error = Some(error);
            write_blocked = true;
            dir_ready = false;
        }
        if dir_ready && let Some(dir) = &dir {
            match acquire_process_lock(dir) {
                Ok(file) => lock_file = Some(file),
                Err(error) => {
                    startup_error = Some(error);
                    write_blocked = true;
                }
            }
        }
        let (enabled, key) = if let Some(dir) = &dir {
            match db_security::load_meta(dir) {
                Ok(meta) => {
                    let enabled = meta.is_some();
                    let key = if enabled {
                        match db_security::load_auto_key(dir) {
                            Ok(key) => key.map(Zeroizing::new),
                            Err(error) => {
                                startup_error = Some(format!(
                                    "Failed to load database auto-unlock key: {error}"
                                ));
                                write_blocked = true;
                                None
                            }
                        }
                    } else {
                        None
                    };
                    (enabled, key)
                }
                Err(error) => {
                    startup_error = Some(format!("Failed to load database metadata: {error}"));
                    write_blocked = true;
                    (false, None)
                }
            }
        } else {
            (false, None)
        };
        let mut conn = Connection::open_in_memory().expect("in-memory sqlite");
        if let Some(dir) = &dir {
            match db_security::read_database_file(dir) {
                Ok(Some(bytes)) => {
                    let plaintext = if db_security::is_encrypted_db(&bytes) {
                        match key.as_ref() {
                            Some(key) => match db_security::decrypt_database(&bytes, key) {
                                Ok(plain) => Some(plain),
                                Err(e) => {
                                    startup_error = Some(format!(
                                        "Encrypted database could not be unlocked: {e}"
                                    ));
                                    write_blocked = true;
                                    None
                                }
                            },
                            None => {
                                log::info!(
                                    "encrypted database is locked; waiting for password unlock"
                                );
                                write_blocked = true;
                                None
                            }
                        }
                    } else {
                        Some(bytes)
                    };
                    if let Some(plaintext) = plaintext
                        && !plaintext.is_empty()
                        && let Err(e) = conn.deserialize_read_exact(
                            MAIN_DB,
                            &mut &plaintext[..],
                            plaintext.len(),
                            false,
                        )
                    {
                        startup_error = Some(format!("Failed to load database into memory: {e}"));
                        write_blocked = true;
                    }
                }
                Ok(None) => {}
                Err(error) => {
                    startup_error = Some(error);
                    write_blocked = true;
                }
            }
        }
        if !write_blocked {
            match schema::needs_migration(&conn) {
                Ok(true) => {
                    if let Some(dir) = &dir {
                        let db_path = db_security::database_path(dir);
                        if db_path.is_file() {
                            let backup =
                                dir.join(format!("app.db.bak-{}", uuid::Uuid::new_v4().simple()));
                            match std::fs::copy(&db_path, &backup) {
                                Ok(_) => {
                                    log::info!(
                                        "backed up database before migration to {}",
                                        backup.display()
                                    );
                                    migration_backup = Some(backup);
                                }
                                Err(error) => {
                                    startup_error = Some(format!(
                                        "Failed to back up database before migration: {error}"
                                    ));
                                    write_blocked = true;
                                }
                            }
                        }
                    }
                }
                Ok(false) => {}
                Err(error) => {
                    startup_error =
                        Some(format!("Failed to read database schema version: {error}"));
                    write_blocked = true;
                }
            }
        }
        if !write_blocked && let Err(error) = schema::migrate(&conn) {
            startup_error = Some(format!("Database migration failed: {error}"));
            write_blocked = true;
        }
        let persist = Self {
            db: Mutex::new(conn),
            crypto: Mutex::new(DbCryptoState {
                enabled,
                key,
                write_blocked,
            }),
            path: path.clone(),
            flush_count: AtomicU64::new(0),
            startup_error: Mutex::new(startup_error),
            _lock: lock_file,
        };
        if !persist.lock_crypto().write_blocked {
            if let Err(error) = persist.migrate_legacy_data() {
                persist.block_with_error(format!("Legacy data migration failed: {error}"));
            }
            if !persist.lock_crypto().write_blocked
                && let Err(error) = persist.flush()
            {
                persist.block_with_error(format!("Initial database flush failed: {error}"));
            }
        }
        if let Some(error) = persist.startup_error() {
            log::error!("persist startup error: {error}");
            if let Some(backup) = migration_backup {
                log::info!("preserving pre-migration backup at {}", backup.display());
            }
        } else if let Some(dir) = &dir {
            purge_migration_backups(dir);
        }
        info!(
            "Opened persist db at {} (encrypted={enabled})",
            path.as_ref()
                .map(|p| p.display().to_string())
                .unwrap_or_else(|| "memory".to_string())
        );
        persist
    }

    fn block_with_error(&self, message: String) {
        if let Ok(mut slot) = self.startup_error.lock()
            && slot.is_none()
        {
            *slot = Some(message);
        }
        self.lock_crypto().write_blocked = true;
    }

    pub fn startup_error(&self) -> Option<String> {
        self.startup_error.lock().ok().and_then(|slot| slot.clone())
    }

    fn lock_db(&self) -> MutexGuard<'_, Connection> {
        self.db
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    fn lock_crypto(&self) -> MutexGuard<'_, DbCryptoState> {
        self.crypto
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    fn save_locked(&self, conn: &mut Connection) -> Result<(), String> {
        let Some(path) = self.path.as_ref() else {
            return Ok(());
        };
        let blocked_message = self.startup_error();
        let crypto = self.lock_crypto();
        if crypto.write_blocked {
            return Err(blocked_message.unwrap_or_else(|| "Database is locked".to_string()));
        }
        let data = conn.serialize(MAIN_DB).map_err(|e| e.to_string())?.to_vec();
        let bytes = if crypto.enabled {
            let key = crypto
                .key
                .as_ref()
                .ok_or_else(|| "Database encryption key is unavailable".to_string())?;
            db_security::encrypt_database(&data, key)?
        } else {
            data
        };
        let dir = path
            .parent()
            .ok_or_else(|| "Invalid database path".to_string())?;
        db_security::write_database_file(dir, &bytes)?;
        self.flush_count.fetch_add(1, Ordering::Relaxed);
        Ok(())
    }

    /// Flush the current in-memory database to disk.
    pub fn flush(&self) -> Result<(), String> {
        let mut db = self.lock_db();
        self.save_locked(&mut db)
    }

    /// Number of successful full-database writes since opening (diagnostics/tests).
    pub fn flush_count(&self) -> u64 {
        self.flush_count.load(Ordering::Relaxed)
    }

    /// Run several catalog mutations inside one savepoint and persist them with
    /// a single serialization/encryption/write pass. On error the in-memory
    /// changes are rolled back and nothing is written.
    pub fn batch<T>(
        &self,
        f: impl FnOnce(&mut PersistBatch<'_>) -> Result<T, String>,
    ) -> Result<T, String> {
        let mut db = self.lock_db();
        db.execute_batch("SAVEPOINT rsterm_batch")
            .map_err(|e| e.to_string())?;
        let (result, dirty) = {
            let mut batch = PersistBatch {
                db: &mut db,
                dirty: false,
            };
            match f(&mut batch) {
                Ok(value) => (value, batch.dirty),
                Err(error) => {
                    let _ = db.execute_batch("ROLLBACK TO rsterm_batch; RELEASE rsterm_batch");
                    return Err(error);
                }
            }
        };
        if dirty && let Err(error) = self.save_locked(&mut db) {
            let _ = db.execute_batch("ROLLBACK TO rsterm_batch; RELEASE rsterm_batch");
            return Err(error);
        }
        db.execute_batch("RELEASE rsterm_batch")
            .map_err(|e| e.to_string())?;
        Ok(result)
    }

    pub fn encryption_enabled(&self) -> bool {
        self.lock_crypto().enabled
    }

    pub fn enable_encryption(&self, password: &str) -> Result<(), String> {
        if password.is_empty() {
            return Err("Database password is required".to_string());
        }
        let Some(dir) = self
            .path
            .as_ref()
            .and_then(|p| p.parent())
            .map(PathBuf::from)
        else {
            return Err("No writable config directory".to_string());
        };
        let mut db = self.lock_db();
        let mut crypto = self.lock_crypto();
        if crypto.write_blocked {
            return Err("Database is locked".to_string());
        }
        if crypto.enabled {
            return Err("Database encryption is already enabled".to_string());
        }
        let key = db_security::generate_data_key();
        let meta = db_security::new_meta(&key, password)?;
        let plaintext = db.serialize(MAIN_DB).map_err(|e| e.to_string())?.to_vec();
        let encrypted = db_security::encrypt_database(&plaintext, &key)?;
        // Write metadata and auto-unlock key before replacing the database.
        // If the process stops between these writes, the still-plaintext DB
        // opens with encryption enabled and is encrypted on the next flush.
        // If metadata/key writing fails, the original plaintext DB is untouched.
        if let Err(e) = db_security::save_meta(&dir, &meta)
            .and_then(|()| db_security::save_auto_key(&dir, &key))
        {
            let _ = db_security::remove_security_files(&dir);
            return Err(e);
        }
        if let Err(e) = db_security::write_database_file(&dir, &encrypted) {
            let _ = db_security::remove_security_files(&dir);
            return Err(e);
        }
        crypto.enabled = true;
        crypto.key = Some(Zeroizing::new(key));
        Ok(())
    }

    pub fn change_encryption_password(
        &self,
        current_password: &str,
        new_password: &str,
    ) -> Result<(), String> {
        if new_password.is_empty() {
            return Err("New database password is required".to_string());
        }
        let Some(dir) = self
            .path
            .as_ref()
            .and_then(|p| p.parent())
            .map(PathBuf::from)
        else {
            return Err("No writable config directory".to_string());
        };
        let crypto = self.lock_crypto();
        if !crypto.enabled {
            return Err("Database encryption is not enabled".to_string());
        }
        let meta = db_security::load_meta(&dir)?
            .ok_or_else(|| "Database encryption metadata is missing".to_string())?;
        let key = db_security::unwrap(&meta, current_password)?;
        let new_meta = db_security::new_meta(&key, new_password)?;
        db_security::save_meta(&dir, &new_meta)?;
        db_security::save_auto_key(&dir, &key)?;
        Ok(())
    }

    pub fn disable_encryption(&self, current_password: &str) -> Result<(), String> {
        let Some(dir) = self
            .path
            .as_ref()
            .and_then(|p| p.parent())
            .map(PathBuf::from)
        else {
            return Err("No writable config directory".to_string());
        };
        let mut db = self.lock_db();
        let mut crypto = self.lock_crypto();
        if !crypto.enabled {
            return Err("Database encryption is not enabled".to_string());
        }
        let meta = db_security::load_meta(&dir)?
            .ok_or_else(|| "Database encryption metadata is missing".to_string())?;
        let _key = db_security::unwrap(&meta, current_password)?;
        let plaintext = db.serialize(MAIN_DB).map_err(|e| e.to_string())?.to_vec();
        db_security::write_database_file(&dir, &plaintext)?;
        // Removing metadata first makes the on-disk database authoritative as
        // plaintext even if deleting the now-unused auto key fails.
        db_security::remove_meta_file(&dir)?;
        if let Err(error) = db_security::remove_auto_key_file(&dir) {
            log::warn!("failed to remove database auto-unlock key: {error}");
        }
        crypto.enabled = false;
        crypto.key = None;
        Ok(())
    }

    /// Import profiles / env from legacy settings.json; seed default profile; map connections.
    fn migrate_legacy_data(&self) -> Result<(), String> {
        let db = self.lock_db();
        let count = db::profiles::count(&db).map_err(|e| e.to_string())?;
        let legacy = io::load_legacy_settings();

        if count == 0 {
            if let Some(legacy) = &legacy {
                let default_name = if legacy.default_profile_name.is_empty() {
                    "Default".to_string()
                } else {
                    legacy.default_profile_name.clone()
                };
                if legacy.profiles.is_empty() {
                    let p = TerminalProfile::default();
                    db::profiles::upsert(&db, &p).map_err(|e| e.to_string())?;
                } else {
                    for lp in &legacy.profiles {
                        let is_default = lp.name == default_name;
                        let p = lp.clone().into_terminal_profile(is_default);
                        db::profiles::upsert(&db, &p).map_err(|e| e.to_string())?;
                    }
                    // Ensure exactly one default.
                    if db::profiles::get_default(&db)
                        .map_err(|e| e.to_string())?
                        .is_none()
                        && let Some(first) = db::profiles::list_all(&db)
                            .map_err(|e| e.to_string())?
                            .first()
                    {
                        db::profiles::set_default(&db, &first.id).map_err(|e| e.to_string())?;
                    }
                }
            } else {
                let p = TerminalProfile::default();
                db::profiles::upsert(&db, &p).map_err(|e| e.to_string())?;
            }
        }

        let default_id = db::profiles::get_default(&db)
            .map_err(|e| e.to_string())?
            .map(|p| p.id)
            .or_else(|| {
                db::profiles::list_all(&db)
                    .ok()
                    .and_then(|v| v.first().map(|p| p.id.clone()))
            });

        // Name → id map for profile_name migration.
        let profiles = db::profiles::list_all(&db).map_err(|e| e.to_string())?;
        let name_to_id: HashMap<String, String> = profiles
            .iter()
            .map(|p| (p.name.clone(), p.id.clone()))
            .collect();

        let ssh_env = legacy
            .as_ref()
            .map(|l| l.ssh_env_vars.clone())
            .unwrap_or_else(default_ssh_env_vars);

        // Apply profile_id from _migrate_profile_names if present.
        let migrate_names: Vec<(String, String)> = {
            let exists: bool = db
                .prepare("SELECT name FROM sqlite_master WHERE type='table' AND name='_migrate_profile_names'")
                .and_then(|mut s| s.query_row([], |_| Ok(true)))
                .unwrap_or(false);
            if !exists {
                Vec::new()
            } else {
                let mut stmt = db
                    .prepare("SELECT conn_id, profile_name FROM _migrate_profile_names")
                    .map_err(|e| e.to_string())?;
                let rows = stmt
                    .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
                    .map_err(|e| e.to_string())?;
                let mut out = Vec::new();
                for r in rows {
                    out.push(r.map_err(|e| e.to_string())?);
                }
                out
            }
        };

        let mut conns = db::connections::list_all(&db).map_err(|e| e.to_string())?;
        for c in &mut conns {
            let mut changed = false;
            if c.profile_id.is_none() {
                if let Some((_, name)) = migrate_names.iter().find(|(id, _)| id == &c.id)
                    && let Some(pid) = name_to_id.get(name)
                {
                    c.profile_id = Some(pid.clone());
                    changed = true;
                }
                if c.profile_id.is_none() {
                    c.profile_id = default_id.clone();
                    changed = true;
                }
            }
            if c.env_vars.is_empty() || c.env_vars == HashMap::new() {
                c.env_vars = match c.conn_type {
                    types::ConnectionType::Local => default_local_env_vars(),
                    types::ConnectionType::Ssh => {
                        let mut e = ssh_env.clone();
                        if e.is_empty() {
                            e = default_ssh_env_vars();
                        }
                        e
                    }
                    _ => HashMap::new(),
                };
                changed = true;
            } else if matches!(c.conn_type, types::ConnectionType::Ssh) {
                for (k, v) in &ssh_env {
                    c.env_vars.entry(k.clone()).or_insert_with(|| v.clone());
                }
                changed = true;
            }
            if changed {
                db::connections::upsert(&db, c).map_err(|e| e.to_string())?;
            }
        }

        let _ = db.execute_batch("DROP TABLE IF EXISTS _migrate_profile_names");
        Ok(())
    }

    pub fn list_connections(&self) -> Vec<SavedConnection> {
        let db = self.lock_db();
        db::connections::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_connection(&self, conn: &SavedConnection) -> Result<(), String> {
        let mut db = self.lock_db();
        db::connections::upsert(&db, conn).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn delete_connection(&self, id: &str) -> Result<(), String> {
        let mut db = self.lock_db();
        db::connections::delete(&db, id).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn list_profiles(&self) -> Vec<TerminalProfile> {
        let db = self.lock_db();
        db::profiles::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_profile(&self, profile: &TerminalProfile) -> Result<(), String> {
        let mut db = self.lock_db();
        db::profiles::upsert(&db, profile).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn delete_profile(&self, id: &str) -> Result<(), PersistError> {
        let mut db = self.lock_db();
        let n = db::connections::count_using_profile(&db, id).unwrap_or(0);
        if n > 0 {
            return Err(PersistError::ProfileInUse { count: n });
        }
        db::profiles::delete(&db, id).map_err(|e| PersistError::other(e.to_string()))?;
        self.save_locked(&mut db).map_err(PersistError::other)
    }

    pub fn set_default_profile(&self, id: &str) -> Result<(), String> {
        let mut db = self.lock_db();
        db::profiles::set_default(&db, id).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn list_commands(&self) -> Vec<FavoriteCommand> {
        let db = self.lock_db();
        db::commands::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_command(&self, cmd: &FavoriteCommand) -> Result<(), String> {
        let mut db = self.lock_db();
        db::commands::upsert(&db, cmd).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn delete_command(&self, id: &str) -> Result<(), String> {
        let mut db = self.lock_db();
        db::commands::delete(&db, id).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn list_secrets(&self) -> Vec<SecretRecord> {
        let db = self.lock_db();
        db::secrets::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_secret(&self, secret: &SecretRecord) -> Result<(), String> {
        let mut db = self.lock_db();
        db::secrets::upsert(&db, secret).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn delete_secret(&self, id: &str) -> Result<(), String> {
        let mut db = self.lock_db();
        db::secrets::delete(&db, id).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn list_auth_users(&self) -> Vec<AuthUser> {
        let db = self.lock_db();
        db::auth_users::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_auth_user(&self, user: &AuthUser) -> Result<(), String> {
        let mut db = self.lock_db();
        db::auth_users::upsert(&db, user).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn list_legacy_auth_user_keys(&self) -> Vec<LegacyAuthUserKey> {
        let db = self.lock_db();
        db::auth_users::list_legacy_keys(&db).unwrap_or_default()
    }

    pub fn link_legacy_auth_user_key(&self, user_id: &str, key: &SshKey) -> Result<(), String> {
        let mut db = self.lock_db();
        db::ssh_keys::upsert(&db, &stored_key(key)).map_err(|e| e.to_string())?;
        db::auth_users::link_legacy_key(&db, user_id, &key.id).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn list_ssh_keys(&self) -> Vec<SshKey> {
        let db = self.lock_db();
        db::ssh_keys::list_all(&db).unwrap_or_default()
    }

    pub fn get_ssh_key(&self, id: &str) -> Option<SshKey> {
        let db = self.lock_db();
        db::ssh_keys::get(&db, id).ok().flatten()
    }

    pub fn upsert_ssh_key(&self, key: &SshKey) -> Result<(), String> {
        let mut db = self.lock_db();
        db::ssh_keys::upsert(&db, &stored_key(key)).map_err(|e| e.to_string())?;
        self.save_locked(&mut db)
    }

    pub fn delete_ssh_key(&self, id: &str) -> Result<(), PersistError> {
        let mut db = self.lock_db();
        let count = db::ssh_keys::count_using(&db, id).unwrap_or(0);
        if count > 0 {
            return Err(PersistError::SshKeyInUse { count });
        }
        db::ssh_keys::delete(&db, id).map_err(|e| {
            let msg = e.to_string();
            if msg.contains("FOREIGN KEY") || msg.contains("constraint") {
                PersistError::SshKeyInUse {
                    count: count.max(1),
                }
            } else {
                PersistError::other(msg)
            }
        })?;
        self.save_locked(&mut db).map_err(PersistError::other)
    }

    pub fn delete_auth_user(&self, id: &str) -> Result<(), PersistError> {
        let mut db = self.lock_db();
        let n = db::connections::count_using_auth_user(&db, id).unwrap_or(0);
        if n > 0 {
            return Err(PersistError::AuthUserInUse { count: n });
        }
        match db::auth_users::delete(&db, id) {
            Ok(()) => self.save_locked(&mut db).map_err(PersistError::other),
            Err(e) => {
                let msg = e.to_string();
                if msg.contains("FOREIGN KEY") || msg.contains("constraint") {
                    Err(PersistError::AuthUserInUse { count: n.max(1) })
                } else {
                    Err(PersistError::other(msg))
                }
            }
        }
    }
}

/// Batched write handle used by [`Persist::batch`].
pub struct PersistBatch<'a> {
    db: &'a mut Connection,
    dirty: bool,
}

impl PersistBatch<'_> {
    fn mark_dirty(&mut self) {
        self.dirty = true;
    }

    pub fn upsert_connection(&mut self, conn: &SavedConnection) -> Result<(), String> {
        db::connections::upsert(self.db, conn).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn delete_connection(&mut self, id: &str) -> Result<(), String> {
        db::connections::delete(self.db, id).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn upsert_profile(&mut self, profile: &TerminalProfile) -> Result<(), String> {
        db::profiles::upsert(self.db, profile).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn delete_profile(&mut self, id: &str) -> Result<(), String> {
        db::profiles::delete(self.db, id).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn upsert_auth_user(&mut self, user: &AuthUser) -> Result<(), String> {
        db::auth_users::upsert(self.db, user).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn delete_auth_user(&mut self, id: &str) -> Result<(), String> {
        db::auth_users::delete(self.db, id).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn upsert_ssh_key(&mut self, key: &SshKey) -> Result<(), String> {
        db::ssh_keys::upsert(self.db, &stored_key(key)).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn link_legacy_auth_user_key(&mut self, user_id: &str, key: &SshKey) -> Result<(), String> {
        db::ssh_keys::upsert(self.db, &stored_key(key)).map_err(|e| e.to_string())?;
        db::auth_users::link_legacy_key(self.db, user_id, &key.id).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn delete_ssh_key(&mut self, id: &str) -> Result<(), String> {
        db::ssh_keys::delete(self.db, id).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn upsert_command(&mut self, cmd: &FavoriteCommand) -> Result<(), String> {
        db::commands::upsert(self.db, cmd).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn delete_command(&mut self, id: &str) -> Result<(), String> {
        db::commands::delete(self.db, id).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn upsert_secret(&mut self, secret: &SecretRecord) -> Result<(), String> {
        db::secrets::upsert(self.db, secret).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }

    pub fn delete_secret(&mut self, id: &str) -> Result<(), String> {
        db::secrets::delete(self.db, id).map_err(|e| e.to_string())?;
        self.mark_dirty();
        Ok(())
    }
}

fn stored_key(key: &SshKey) -> SshKey {
    let mut stored = key.clone();
    if !key.passphrase_saved {
        stored.passphrase = None;
    }
    stored
}

impl Default for Persist {
    fn default() -> Self {
        Self::open()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn in_memory_persist() -> Persist {
        let conn = Connection::open_in_memory().expect("open in-memory database");
        schema::migrate(&conn).expect("migrate in-memory database");
        Persist {
            db: Mutex::new(conn),
            crypto: Mutex::new(DbCryptoState {
                enabled: false,
                key: None,
                write_blocked: false,
            }),
            path: None,
            flush_count: AtomicU64::new(0),
            startup_error: Mutex::new(None),
            _lock: None,
        }
    }

    #[test]
    fn ssh_key_crud_blocks_delete_when_user_references_it() {
        let persist = in_memory_persist();
        let key = SshKey::new(
            "work",
            "ed25519",
            "ssh-ed25519 AAAA test",
            "PRIVATE",
            Some("pass"),
            true,
            "SHA256:test",
        );
        let key_id = key.id.clone();
        persist.upsert_ssh_key(&key).expect("create key");
        let loaded = persist.get_ssh_key(&key_id).expect("key exists");
        assert_eq!(loaded.name, "work");
        assert_eq!(loaded.passphrase.as_deref(), Some("pass"));
        assert_eq!(persist.list_ssh_keys().len(), 1);

        let user = AuthUser::new("alice", "alice", Some("pw"), Some(&key_id));
        persist.upsert_auth_user(&user).expect("create user");
        let users = persist.list_auth_users();
        assert_eq!(users[0].ssh_key_id.as_deref(), Some(key_id.as_str()));
        assert_eq!(users[0].password.as_deref(), Some("pw"));
        let err = persist.delete_ssh_key(&key_id).unwrap_err();
        assert!(matches!(err, PersistError::SshKeyInUse { count: 1 }));

        persist.delete_auth_user(&user.id).expect("delete user");
        persist.delete_ssh_key(&key_id).expect("delete key");
        assert!(persist.get_ssh_key(&key_id).is_none());
    }

    #[test]
    fn auth_user_upsert_clears_legacy_inline_key_columns() {
        let persist = in_memory_persist();
        let user = AuthUser::new("bob", "bob", None, None);
        persist.upsert_auth_user(&user).expect("create user");
        let user = AuthUser::new("bob", "bob", Some("pw"), None);
        persist.upsert_auth_user(&user).expect("update user");
        let legacy = persist.list_legacy_auth_user_keys();
        assert!(legacy.is_empty());
    }

    #[test]
    fn passphrase_is_only_persisted_when_marked_saved() {
        let persist = in_memory_persist();
        let mut key = SshKey::new(
            "encrypted",
            "ed25519",
            "ssh-ed25519 AAAA test",
            "ENCRYPTED",
            None,
            true,
            "SHA256:test",
        );
        let id = key.id.clone();
        persist.upsert_ssh_key(&key).unwrap();
        key.passphrase = Some("session-only".into());
        key.passphrase_saved = false;
        persist.upsert_ssh_key(&key).unwrap();
        let loaded = persist.get_ssh_key(&id).unwrap();
        assert!(loaded.encrypted);
        assert!(loaded.passphrase.is_none());
        assert!(!loaded.passphrase_saved);

        key.passphrase_saved = true;
        persist.upsert_ssh_key(&key).unwrap();
        let loaded = persist.get_ssh_key(&id).unwrap();
        assert_eq!(loaded.passphrase.as_deref(), Some("session-only"));
        assert!(loaded.passphrase_saved);
    }

    #[test]
    fn database_file_encryption_enable_change_and_disable() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-db-enc-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let conn = Connection::open_in_memory().unwrap();
        schema::migrate(&conn).unwrap();
        let persist = Persist {
            db: Mutex::new(conn),
            crypto: Mutex::new(DbCryptoState {
                enabled: false,
                key: None,
                write_blocked: false,
            }),
            path: Some(dir.join("app.db")),
            flush_count: AtomicU64::new(0),
            startup_error: Mutex::new(None),
            _lock: None,
        };
        let conn_item = SavedConnection::new_local("Plain first", Some("/bin/sh"));
        persist.upsert_connection(&conn_item).unwrap();
        let plain = std::fs::read(dir.join("app.db")).unwrap();
        assert!(!db_security::is_encrypted_db(&plain));
        assert!(plain.windows(11).any(|w| w == b"Plain first"));

        persist.enable_encryption("secret").unwrap();
        assert!(persist.encryption_enabled());
        let encrypted = std::fs::read(dir.join("app.db")).unwrap();
        assert!(db_security::is_encrypted_db(&encrypted));
        assert!(!encrypted.windows(11).any(|w| w == b"Plain first"));
        let meta = db_security::load_meta(&dir).unwrap().unwrap();
        let unwrapped = db_security::unwrap(&meta, "secret").unwrap();
        let decrypted = db_security::decrypt_database(&encrypted, &unwrapped).unwrap();
        assert!(decrypted.windows(11).any(|w| w == b"Plain first"));
        assert!(db_security::load_auto_key(&dir).unwrap().is_some());

        let mut updated = conn_item.clone();
        updated.name = "Encrypted update".into();
        persist.upsert_connection(&updated).unwrap();
        let encrypted = std::fs::read(dir.join("app.db")).unwrap();
        assert!(db_security::is_encrypted_db(&encrypted));
        assert!(!encrypted.windows(16).any(|w| w == b"Encrypted update"));

        assert!(persist.change_encryption_password("wrong", "new").is_err());
        persist.change_encryption_password("secret", "new").unwrap();
        let meta = db_security::load_meta(&dir).unwrap().unwrap();
        assert!(db_security::unwrap(&meta, "secret").is_err());
        assert!(db_security::unwrap(&meta, "new").is_ok());

        assert!(persist.disable_encryption("secret").is_err());
        persist.disable_encryption("new").unwrap();
        assert!(!persist.encryption_enabled());
        let plain = std::fs::read(dir.join("app.db")).unwrap();
        assert!(!db_security::is_encrypted_db(&plain));
        assert!(db_security::load_meta(&dir).unwrap().is_none());
        assert!(db_security::load_auto_key(&dir).unwrap().is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn connection_facade_supports_create_update_list_and_delete() {
        let persist = in_memory_persist();
        let mut connection = SavedConnection::new_local("Local shell", Some("/bin/sh"));
        let id = connection.id.clone();

        persist
            .upsert_connection(&connection)
            .expect("create connection");
        let stored = persist
            .list_connections()
            .into_iter()
            .find(|item| item.id == id)
            .expect("created connection is listed");
        assert_eq!(stored.name, "Local shell");
        assert_eq!(stored.shell.as_deref(), Some("/bin/sh"));

        connection.name = "Updated shell".to_string();
        connection.favorite = true;
        persist
            .upsert_connection(&connection)
            .expect("update connection");
        let stored = persist
            .list_connections()
            .into_iter()
            .find(|item| item.id == id)
            .expect("updated connection is listed");
        assert_eq!(stored.name, "Updated shell");
        assert!(stored.favorite);

        persist.delete_connection(&id).expect("delete connection");
        assert!(
            persist
                .list_connections()
                .into_iter()
                .all(|item| item.id != id)
        );
    }

    #[test]
    fn batch_persists_many_records_with_one_flush_and_rolls_back_on_error() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-db-batch-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let conn = Connection::open_in_memory().unwrap();
        schema::migrate(&conn).unwrap();
        let persist = Persist {
            db: Mutex::new(conn),
            crypto: Mutex::new(DbCryptoState {
                enabled: false,
                key: None,
                write_blocked: false,
            }),
            path: Some(dir.join("app.db")),
            flush_count: AtomicU64::new(0),
            startup_error: Mutex::new(None),
            _lock: None,
        };
        for i in 0..5 {
            let c = SavedConnection::new_local(&format!("single-{i}"), None);
            persist.upsert_connection(&c).unwrap();
        }
        assert_eq!(persist.flush_count(), 5);

        persist
            .batch(|batch| {
                for i in 0..20 {
                    batch.upsert_connection(&SavedConnection::new_local(
                        &format!("batch-{i}"),
                        None,
                    ))?;
                }
                Ok(())
            })
            .unwrap();
        assert_eq!(persist.flush_count(), 6);
        assert_eq!(persist.list_connections().len(), 25);

        let aborted = SavedConnection::new_local("rolled-back", None);
        let err = persist
            .batch(|batch| -> Result<(), String> {
                batch.upsert_connection(&aborted)?;
                Err("abort batch".to_string())
            })
            .unwrap_err();
        assert_eq!(err, "abort batch");
        assert_eq!(persist.flush_count(), 6);
        assert!(
            persist
                .list_connections()
                .iter()
                .all(|c| c.name != "rolled-back")
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn poisoned_database_lock_recovers() {
        let persist = in_memory_persist();
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _guard = persist.db.lock().unwrap();
            panic!("poison database lock");
        }));
        assert!(persist.list_connections().is_empty());
        assert!(!persist.encryption_enabled());
    }

    #[test]
    fn open_fails_closed_on_corrupt_database_and_preserves_bytes() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-db-corrupt-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let db_path = dir.join("app.db");
        let corrupt = b"not a sqlite database";
        std::fs::write(&db_path, corrupt).unwrap();
        let persist = Persist::open_at(Some(dir.clone()));
        let error = persist.startup_error().unwrap_or_default();
        assert!(
            error.contains("Failed to load database")
                || error.contains("Failed to read database schema version"),
            "{error:?}"
        );
        assert_eq!(std::fs::read(&db_path).unwrap(), corrupt);
        let item = SavedConnection::new_local("should fail", None);
        assert!(persist.upsert_connection(&item).is_err());
        drop(persist);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn open_rejects_newer_schema_without_overwriting() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-db-newer-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let mut conn = Connection::open_in_memory().unwrap();
        schema::migrate(&conn).unwrap();
        conn.pragma_update(None, "user_version", schema::SCHEMA_VERSION + 1)
            .unwrap();
        let bytes = conn.serialize(MAIN_DB).unwrap().to_vec();
        let db_path = dir.join("app.db");
        std::fs::write(&db_path, &bytes).unwrap();
        let persist = Persist::open_at(Some(dir.clone()));
        let error = persist.startup_error().unwrap_or_default();
        assert!(error.contains("newer than supported"), "{error}");
        assert_eq!(std::fs::read(&db_path).unwrap(), bytes);
        drop(persist);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn second_process_writer_is_blocked_by_database_lock() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-db-lock-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let first = Persist::open_at(Some(dir.clone()));
        assert!(
            first.startup_error().is_none(),
            "{:?}",
            first.startup_error()
        );
        let second = Persist::open_at(Some(dir.clone()));
        assert!(
            second
                .startup_error()
                .unwrap_or_default()
                .contains("already in use")
        );
        let item = SavedConnection::new_local("second writer", None);
        let error = second.upsert_connection(&item).unwrap_err();
        assert!(error.contains("already in use"), "{error}");
        assert!(first.upsert_connection(&item).is_ok());
        drop(second);
        drop(first);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn batch_success_is_persisted_and_visible_after_reopen() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-db-batch-reopen-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let persist = Persist::open_at(Some(dir.clone()));
        persist
            .batch(|batch| {
                for index in 0..3 {
                    batch.upsert_connection(&SavedConnection::new_local(
                        &format!("batch-{index}"),
                        None,
                    ))?;
                }
                Ok(())
            })
            .unwrap();
        drop(persist);
        let reopened = Persist::open_at(Some(dir.clone()));
        assert!(
            reopened.startup_error().is_none(),
            "{:?}",
            reopened.startup_error()
        );
        let names: Vec<String> = reopened
            .list_connections()
            .into_iter()
            .map(|connection| connection.name.clone())
            .collect();
        for index in 0..3 {
            assert!(names.contains(&format!("batch-{index}")), "{names:?}");
        }
        drop(reopened);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn deleted_credentials_do_not_remain_in_serialized_database() {
        let persist = in_memory_persist();
        let marker = b"UNIQUE_SECRET_MARKER_42";
        let user = AuthUser::new("alice", "alice", Some("UNIQUE_SECRET_MARKER_42"), None);
        persist.upsert_auth_user(&user).unwrap();
        let before = {
            let mut conn = persist.lock_db();
            conn.serialize(MAIN_DB).unwrap().to_vec()
        };
        assert!(before.windows(marker.len()).any(|window| window == marker));
        persist.delete_auth_user(&user.id).unwrap();
        let after = {
            let mut conn = persist.lock_db();
            conn.serialize(MAIN_DB).unwrap().to_vec()
        };
        assert!(!after.windows(marker.len()).any(|window| window == marker));
    }
    #[test]
    fn uncreatable_config_dir_fails_closed_without_writing() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-persist-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let blocked_path = dir.join("not-a-directory");
        std::fs::write(&blocked_path, b"file").unwrap();
        let persist = Persist::open_in_dir(&blocked_path);
        assert!(persist.startup_error().is_some());
        let result = persist.upsert_connection(&SavedConnection::new_local("x", None));
        assert!(
            result.is_err(),
            "write must be blocked after dir setup failure"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }
    #[test]
    fn successful_startup_removes_stale_migration_backups() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-persist-backup-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let backup = dir.join("app.db.bak-stale");
        std::fs::write(&backup, b"old secrets").unwrap();
        let persist = Persist::open_in_dir(&dir);
        assert!(persist.startup_error().is_none());
        assert!(
            !backup.exists(),
            "stale backup should be purged after clean startup"
        );
        drop(persist);
        let _ = std::fs::remove_dir_all(&dir);
    }
    #[test]
    fn failed_enable_encryption_leaves_plaintext_database_usable() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-persist-enable-fail-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let persist = Persist::open_in_dir(&dir);
        assert!(persist.startup_error().is_none());
        let conn = SavedConnection::new_local("kept", None);
        let id = conn.id.clone();
        persist.upsert_connection(&conn).unwrap();
        // Make the metadata path un-writable by occupying it with a directory.
        let meta_path = dir.join("db.meta.json");
        std::fs::create_dir_all(&meta_path).unwrap();
        let error = persist.enable_encryption("password").unwrap_err();
        assert!(!error.is_empty());
        assert!(!persist.encryption_enabled());
        drop(persist);
        std::fs::remove_dir_all(&meta_path).unwrap();
        let reopened = Persist::open_in_dir(&dir);
        assert!(reopened.startup_error().is_none());
        assert!(
            reopened
                .list_connections()
                .iter()
                .any(|connection| connection.id == id)
        );
        drop(reopened);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn disable_encryption_succeeds_even_if_unused_auto_key_removal_fails() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-persist-disable-key-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let persist = Persist::open_in_dir(&dir);
        assert!(persist.startup_error().is_none());
        persist.enable_encryption("password").unwrap();
        assert!(persist.encryption_enabled());
        // Replace db.key with a directory so removing the file fails.
        let key_path = dir.join("db.key");
        std::fs::remove_file(&key_path).unwrap();
        std::fs::create_dir_all(&key_path).unwrap();
        persist.disable_encryption("password").unwrap();
        assert!(!persist.encryption_enabled());
        drop(persist);
        std::fs::remove_dir_all(&key_path).unwrap();
        let reopened = Persist::open_in_dir(&dir);
        assert!(reopened.startup_error().is_none());
        assert!(!reopened.encryption_enabled());
        drop(reopened);
        let _ = std::fs::remove_dir_all(&dir);
    }
}

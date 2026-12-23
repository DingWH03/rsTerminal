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
use std::path::PathBuf;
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
}

impl Persist {
    pub fn open() -> Self {
        let dir = config_dir();
        if let Some(dir) = &dir {
            let _ = std::fs::create_dir_all(dir);
        }
        let path = dir.as_ref().map(|d| d.join("app.db"));
        let meta = dir
            .as_ref()
            .and_then(|d| db_security::load_meta(d).ok().flatten());
        let enabled = meta.is_some();
        let key = if enabled {
            dir.as_ref()
                .and_then(|d| db_security::load_auto_key(d).ok().flatten())
                .map(Zeroizing::new)
        } else {
            None
        };
        let mut write_blocked = false;
        let mut conn = Connection::open_in_memory().expect("in-memory sqlite");
        if let Some(dir) = &dir
            && let Some(bytes) = db_security::read_database_file(dir)
        {
            let plaintext = if db_security::is_encrypted_db(&bytes) {
                match key.as_ref() {
                    Some(key) => match db_security::decrypt_database(&bytes, key) {
                        Ok(plain) => Some(plain),
                        Err(e) => {
                            info!("encrypted database could not be unlocked: {e}");
                            write_blocked = true;
                            None
                        }
                    },
                    None => {
                        info!("encrypted database is locked; waiting for password unlock");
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
                info!("failed to load app.db into memory: {e}");
            }
        }
        if !write_blocked && let Err(e) = schema::migrate(&conn) {
            info!("persist schema migrate failed: {e}");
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
        };
        if !write_blocked {
            if let Err(e) = persist.migrate_legacy_data() {
                info!("legacy data migrate: {e}");
            }
            if let Err(e) = persist.flush() {
                info!("persist initial flush failed: {e}");
            }
        }
        info!(
            "Opened persist db at {} (encrypted={enabled})",
            path.as_ref()
                .map(|p| p.display().to_string())
                .unwrap_or_else(|| "memory".to_string())
        );
        persist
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
        let crypto = self.lock_crypto();
        if crypto.write_blocked {
            return Err("Database is locked".to_string());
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
        db.execute_batch("RELEASE rsterm_batch")
            .map_err(|e| e.to_string())?;
        if dirty {
            self.save_locked(&mut db)?;
        }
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
        db_security::write_database_file(&dir, &encrypted)?;
        if let Err(e) = db_security::save_meta(&dir, &meta)
            .and_then(|()| db_security::save_auto_key(&dir, &key))
        {
            let _ = db_security::write_database_file(&dir, &plaintext);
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
        db_security::remove_security_files(&dir)?;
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
}

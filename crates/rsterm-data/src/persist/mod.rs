//! SQLite persistence for connections / profiles / users / commands / secrets.
//!
//! Shell prefs live in [`crate::prefs`]. Do not open `app.db` outside this module.

pub mod db;
pub mod error;
pub mod secret_backend;
pub mod types;

pub use error::PersistError;

use std::collections::HashMap;
use std::sync::Mutex;

use log::info;
use rusqlite::Connection;

use crate::paths::config_dir;
use crate::persist::db::schema;
use crate::persist::types::{
    AuthUser, FavoriteCommand, LegacyAuthUserKey, SavedConnection, SecretRecord, SshKey,
    TerminalProfile, default_local_env_vars, default_ssh_env_vars,
};
use crate::prefs::io;

pub struct Persist {
    db: Mutex<Connection>,
}

impl Persist {
    pub fn open() -> Self {
        let conn = match config_dir() {
            Some(dir) => {
                let _ = std::fs::create_dir_all(&dir);
                let path = dir.join("app.db");
                match Connection::open(&path) {
                    Ok(c) => {
                        if let Err(e) = schema::migrate(&c) {
                            info!("persist schema migrate failed: {e}");
                        }
                        info!("Opened persist db at {}", path.display());
                        c
                    }
                    Err(e) => {
                        info!("Failed to open app.db ({e}); using in-memory db");
                        let c = Connection::open_in_memory().expect("in-memory sqlite");
                        let _ = schema::migrate(&c);
                        c
                    }
                }
            }
            None => {
                info!("No config dir; using in-memory persist db");
                let c = Connection::open_in_memory().expect("in-memory sqlite");
                let _ = schema::migrate(&c);
                c
            }
        };
        let persist = Self {
            db: Mutex::new(conn),
        };
        if let Err(e) = persist.migrate_legacy_data() {
            info!("legacy data migrate: {e}");
        }
        persist
    }

    /// Import profiles / env from legacy settings.json; seed default profile; map connections.
    fn migrate_legacy_data(&self) -> Result<(), String> {
        let db = self.db.lock().unwrap();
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
        let db = self.db.lock().unwrap();
        db::connections::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_connection(&self, conn: &SavedConnection) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::connections::upsert(&db, conn).map_err(|e| e.to_string())
    }

    pub fn delete_connection(&self, id: &str) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::connections::delete(&db, id).map_err(|e| e.to_string())
    }

    pub fn list_profiles(&self) -> Vec<TerminalProfile> {
        let db = self.db.lock().unwrap();
        db::profiles::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_profile(&self, profile: &TerminalProfile) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::profiles::upsert(&db, profile).map_err(|e| e.to_string())
    }

    pub fn delete_profile(&self, id: &str) -> Result<(), PersistError> {
        let db = self.db.lock().unwrap();
        let n = db::connections::count_using_profile(&db, id).unwrap_or(0);
        if n > 0 {
            return Err(PersistError::ProfileInUse { count: n });
        }
        db::profiles::delete(&db, id).map_err(|e| PersistError::other(e.to_string()))
    }

    pub fn set_default_profile(&self, id: &str) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::profiles::set_default(&db, id).map_err(|e| e.to_string())
    }

    pub fn list_commands(&self) -> Vec<FavoriteCommand> {
        let db = self.db.lock().unwrap();
        db::commands::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_command(&self, cmd: &FavoriteCommand) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::commands::upsert(&db, cmd).map_err(|e| e.to_string())
    }

    pub fn delete_command(&self, id: &str) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::commands::delete(&db, id).map_err(|e| e.to_string())
    }

    pub fn list_secrets(&self) -> Vec<SecretRecord> {
        let db = self.db.lock().unwrap();
        db::secrets::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_secret(&self, secret: &SecretRecord) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::secrets::upsert(&db, secret).map_err(|e| e.to_string())
    }

    pub fn delete_secret(&self, id: &str) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::secrets::delete(&db, id).map_err(|e| e.to_string())
    }

    pub fn list_auth_users(&self) -> Vec<AuthUser> {
        let db = self.db.lock().unwrap();
        db::auth_users::list_all(&db).unwrap_or_default()
    }

    pub fn upsert_auth_user(&self, user: &AuthUser) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::auth_users::upsert(&db, user).map_err(|e| e.to_string())
    }

    pub fn list_legacy_auth_user_keys(&self) -> Vec<LegacyAuthUserKey> {
        let db = self.db.lock().unwrap();
        db::auth_users::list_legacy_keys(&db).unwrap_or_default()
    }

    pub fn link_legacy_auth_user_key(&self, user_id: &str, key: &SshKey) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::ssh_keys::upsert(&db, key).map_err(|e| e.to_string())?;
        db::auth_users::link_legacy_key(&db, user_id, &key.id).map_err(|e| e.to_string())
    }

    pub fn list_ssh_keys(&self) -> Vec<SshKey> {
        let db = self.db.lock().unwrap();
        db::ssh_keys::list_all(&db).unwrap_or_default()
    }

    pub fn get_ssh_key(&self, id: &str) -> Option<SshKey> {
        let db = self.db.lock().unwrap();
        db::ssh_keys::get(&db, id).ok().flatten()
    }

    pub fn upsert_ssh_key(&self, key: &SshKey) -> Result<(), String> {
        let db = self.db.lock().unwrap();
        db::ssh_keys::upsert(&db, key).map_err(|e| e.to_string())
    }

    pub fn delete_ssh_key(&self, id: &str) -> Result<(), PersistError> {
        let db = self.db.lock().unwrap();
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
        })
    }

    pub fn delete_auth_user(&self, id: &str) -> Result<(), PersistError> {
        let db = self.db.lock().unwrap();
        let n = db::connections::count_using_auth_user(&db, id).unwrap_or(0);
        if n > 0 {
            return Err(PersistError::AuthUserInUse { count: n });
        }
        match db::auth_users::delete(&db, id) {
            Ok(()) => Ok(()),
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
}

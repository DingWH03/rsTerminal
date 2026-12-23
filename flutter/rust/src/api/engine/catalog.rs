//! Preference, connection, profile, user and command catalogue mutations.
//!
//! These methods lock the shared [`Engine`] state briefly and persist changes
//! through the `rsterm-data` persistence layer.

use super::*;

impl Engine {
    // ───────────────────────── preferences ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn save_prefs(&self, prefs: PrefsData) -> OpResult {
        let mut st = self.state.lock().unwrap();
        apply_prefs_data(&mut st.prefs, &prefs);
        rsterm_data::prefs::save_prefs(&st.prefs);
        st.frame_seq = st.frame_seq.wrapping_add(1);
        OpResult {
            ok: true,
            message: None,
            id: None,
        }
    }

    // ───────────────────────── database encryption ─────────────────────────

    pub fn enable_database_encryption(&self, password: String) -> OpResult {
        let st = self.state.lock().unwrap();
        match st.persist.enable_encryption(&password) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    pub fn change_database_password(
        &self,
        current_password: String,
        new_password: String,
    ) -> OpResult {
        let st = self.state.lock().unwrap();
        match st
            .persist
            .change_encryption_password(&current_password, &new_password)
        {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    pub fn disable_database_encryption(&self, password: String) -> OpResult {
        let st = self.state.lock().unwrap();
        match st.persist.disable_encryption(&password) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    // ───────────────────────── connections CRUD ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn save_connection(&self, data: ConnectionData) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let mut conn = connection_from_data(&data);
        if conn.id.trim().is_empty() {
            conn.id = uuid::Uuid::new_v4().to_string();
        }
        if let Some(pos) = st.connections.iter().position(|c| c.id == conn.id) {
            if data.ssh_password.is_none() {
                conn.ssh_password = st.connections[pos].ssh_password.clone();
            }
            st.connections[pos] = conn.clone();
        } else {
            st.connections.push(conn.clone());
        }
        match st.persist.upsert_connection(&conn) {
            Ok(()) => OpResult {
                ok: true,
                message: None,
                id: Some(conn.id.clone()),
            },
            Err(e) => OpResult {
                ok: false,
                message: Some(e),
                id: None,
            },
        }
    }

    /// Set or clear the stored SSH password for an existing connection.
    /// Passing an empty string clears the stored password.
    #[flutter_rust_bridge::frb(sync)]
    pub fn set_connection_password(&self, id: String, password: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(pos) = st.connections.iter().position(|c| c.id == id) else {
            return err_result("connection not found");
        };
        let mut conn = st.connections[pos].clone();
        conn.ssh_password = if password.is_empty() {
            None
        } else {
            Some(password)
        };
        if let Err(e) = st.persist.upsert_connection(&conn) {
            return err_result(e);
        }
        st.connections[pos] = conn;
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn delete_connection(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        st.connections.retain(|c| c.id != id);
        match st.persist.delete_connection(&id) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn toggle_connection_favorite(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(pos) = st.connections.iter().position(|c| c.id == id) else {
            return err_result("connection not found");
        };
        st.connections[pos].favorite = !st.connections[pos].favorite;
        let conn = st.connections[pos].clone();
        match st.persist.upsert_connection(&conn) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    // ───────────────────────── profiles CRUD ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn save_profile(&self, data: ProfileData) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let mut profile = profile_from_data(&data);
        if profile.id.trim().is_empty() {
            profile.id = uuid::Uuid::new_v4().to_string();
        }
        if let Some(pos) = st.profiles.iter().position(|p| p.id == profile.id) {
            st.profiles[pos] = profile.clone();
        } else {
            st.profiles.push(profile.clone());
        }
        match st.persist.upsert_profile(&profile) {
            Ok(()) => {
                st.frame_seq = st.frame_seq.wrapping_add(1);
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(profile.id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn delete_profile(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        match st.persist.delete_profile(&id) {
            Ok(()) => {
                st.profiles = st.persist.list_profiles();
                st.frame_seq = st.frame_seq.wrapping_add(1);
                ok_result()
            }
            Err(e) => err_result(e.to_string()),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn set_default_profile(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        match st.persist.set_default_profile(&id) {
            Ok(()) => {
                st.profiles = st.persist.list_profiles();
                st.frame_seq = st.frame_seq.wrapping_add(1);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    // ───────────────────────── users CRUD ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn save_user(&self, data: UserData) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let mut user = user_from_data(&data);
        if user.name.trim().is_empty() || user.username.trim().is_empty() {
            return err_result("User name and username are required");
        }
        if data.password.is_none() {
            if let Some(existing) = st.users.iter().find(|u| u.id == user.id) {
                user.password = existing.password.clone();
            }
        }
        if user.password.is_none() && user.ssh_key_id.is_none() {
            return err_result("User needs a password or an SSH key");
        }
        if let Some(key_id) = user.ssh_key_id.as_deref() {
            if !st.ssh_keys.iter().any(|key| key.id == key_id) {
                return err_result("Selected SSH key not found");
            }
        }
        if user.id.trim().is_empty() {
            user.id = uuid::Uuid::new_v4().to_string();
        }
        let id = user.id.clone();
        match st.persist.upsert_auth_user(&user) {
            Ok(()) => {
                st.users = st.persist.list_auth_users();
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    /// Set or clear the stored password for an existing user.
    /// Passing an empty string clears the stored password.
    #[flutter_rust_bridge::frb(sync)]
    pub fn set_user_password(&self, id: String, password: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(pos) = st.users.iter().position(|u| u.id == id) else {
            return err_result("User not found");
        };
        let mut user = st.users[pos].clone();
        user.password = if password.is_empty() {
            None
        } else {
            Some(password)
        };
        if user.password.is_none() && user.ssh_key_id.is_none() {
            return err_result("User needs a password or an SSH key");
        }
        if let Err(e) = st.persist.upsert_auth_user(&user) {
            return err_result(e);
        }
        st.users[pos] = user;
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn delete_user(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        match st.persist.delete_auth_user(&id) {
            Ok(()) => {
                st.users = st.persist.list_auth_users();
                ok_result()
            }
            Err(e) => err_result(e.to_string()),
        }
    }

    // ───────────────────────── commands CRUD ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn save_command(&self, data: CommandData) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let mut cmd = command_from_data(&data);
        if cmd.id.trim().is_empty() {
            cmd.id = uuid::Uuid::new_v4().to_string();
        }
        if cmd.sort_order == 0 {
            cmd.sort_order = st.commands.iter().map(|c| c.sort_order).max().unwrap_or(0) + 1;
        }
        if let Some(pos) = st.commands.iter().position(|c| c.id == cmd.id) {
            st.commands[pos] = cmd.clone();
        } else {
            st.commands.push(cmd.clone());
        }
        match st.persist.upsert_command(&cmd) {
            Ok(()) => OpResult {
                ok: true,
                message: None,
                id: Some(cmd.id),
            },
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn delete_command(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        st.commands.retain(|c| c.id != id);
        match st.persist.delete_command(&id) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }
}

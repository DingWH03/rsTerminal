//! Preference, connection, profile, user and command catalogue mutations.
//!
//! These methods lock the shared [`Engine`] state briefly and persist changes
//! through the `rsterm-data` persistence layer.

use super::*;

impl Engine {
    // ───────────────────────── preferences ─────────────────────────

    pub fn save_prefs(&self, prefs: PrefsData) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let (next, auto_highlight_changed) = {
            let st = self.catalog();
            let mut next = st.prefs.clone();
            apply_prefs_data(&mut next, &prefs);
            let changed =
                next.general.terminal_auto_highlight != st.prefs.general.terminal_auto_highlight;
            (next, changed)
        };
        rsterm_data::prefs::save_prefs(&next);
        {
            let mut st = self.catalog();
            st.prefs = next;
        }
        if auto_highlight_changed {
            self.bump_all_terminal_frame_revisions();
        }
        OpResult {
            ok: true,
            message: None,
            id: None,
        }
    }

    // ───────────────────────── database encryption ─────────────────────────

    pub fn enable_database_encryption(&self, password: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        match persist.enable_encryption(&password) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    pub fn change_database_password(
        &self,
        current_password: String,
        new_password: String,
    ) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        match persist.change_encryption_password(&current_password, &new_password) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    pub fn disable_database_encryption(&self, password: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        match persist.disable_encryption(&password) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    // ───────────────────────── connections CRUD ─────────────────────────

    pub fn save_connection(&self, data: ConnectionData) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut conn = connection_from_data(&data);
        if conn.id.trim().is_empty() {
            conn.id = uuid::Uuid::new_v4().to_string();
        }
        if data.ssh_password.is_none() {
            let st = self.catalog();
            if let Some(existing) = st.connections.iter().find(|c| c.id == conn.id) {
                conn.ssh_password = existing.ssh_password.clone();
            }
        }
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_connection(&conn) {
            return OpResult {
                ok: false,
                message: Some(e),
                id: None,
            };
        }
        let mut st = self.catalog();
        if let Some(pos) = st.connections.iter().position(|c| c.id == conn.id) {
            st.connections[pos] = conn.clone();
        } else {
            st.connections.push(conn.clone());
        }
        OpResult {
            ok: true,
            message: None,
            id: Some(conn.id.clone()),
        }
    }

    /// Import concrete `Host` entries from `~/.ssh/config` as saved
    /// connections. Existing connection names are left untouched; unencrypted
    /// IdentityFile keys are imported together with an auth user.
    pub fn import_ssh_config(&self) -> OpResult {
        let hosts = match rsterm_connection::ssh_config::load_user_ssh_config() {
            Ok(hosts) => hosts,
            Err(e) => return err_result(e),
        };
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut st = self.catalog();
        let mut new_connections = Vec::new();
        let mut new_users = Vec::new();
        let mut new_keys = Vec::new();
        for host in hosts {
            if st.connections.iter().any(|c| c.name == host.alias) {
                continue;
            }
            let target = host.host_name.clone().unwrap_or_else(|| host.alias.clone());
            let username = host
                .user
                .clone()
                .or_else(|| std::env::var("USER").ok())
                .or_else(|| std::env::var("USERNAME").ok())
                .filter(|value| !value.trim().is_empty())
                .unwrap_or_else(|| "root".to_string());
            let mut conn =
                SavedConnection::new_ssh(&host.alias, &target, host.port.unwrap_or(22), &username);
            conn.proxy_jump = host.proxy_jump.clone();
            let mut key_id = None;
            if let Some(identity) = host.identity_file.as_deref() {
                let path = rsterm_connection::ssh_config::expand_identity_path(identity);
                if path.is_file() {
                    match ssh_keys::import_key_from_file(&path, None, &host.alias) {
                        Ok(material) => {
                            if let Some(existing) = st
                                .ssh_keys
                                .iter()
                                .find(|key| key.public_key == material.public_key)
                            {
                                key_id = Some(existing.id.clone());
                            } else {
                                let key = SshKey::new(
                                    &host.alias,
                                    &material.algorithm,
                                    &material.public_key,
                                    &material.private_key,
                                    None,
                                    material.passphrase.is_some(),
                                    &material.fingerprint,
                                );
                                key_id = Some(key.id.clone());
                                new_keys.push(key);
                            }
                        }
                        Err(error) => {
                            log::warn!(
                                "SSH config IdentityFile {} for {} was not imported: {error}",
                                path.display(),
                                host.alias
                            );
                        }
                    }
                }
            }
            if let Some(key_id) = key_id {
                let user = AuthUser::new(&host.alias, &username, None, Some(&key_id));
                conn.auth_user_id = Some(user.id.clone());
                new_users.push(user);
            }
            new_connections.push(conn);
        }
        if new_connections.is_empty() {
            return err_result("No new SSH hosts found in ~/.ssh/config");
        }
        // Prefer saved-connection references for ProxyJump so credentials stay
        // isolated per hop and the editor can display a stable selector.
        let mut connection_ids = std::collections::HashMap::new();
        for connection in st.connections.iter().chain(new_connections.iter()) {
            connection_ids.insert(connection.id.to_ascii_lowercase(), connection.id.clone());
            if !connection.name.trim().is_empty() {
                connection_ids.insert(
                    connection.name.trim().to_ascii_lowercase(),
                    connection.id.clone(),
                );
            }
        }
        for connection in &mut new_connections {
            let Some(raw) = connection.proxy_jump.as_deref().map(str::trim) else {
                continue;
            };
            if raw.is_empty() || raw.eq_ignore_ascii_case("none") {
                connection.proxy_jump = None;
                continue;
            }
            let tokens: Vec<String> = raw
                .split(',')
                .map(str::trim)
                .filter(|token| !token.is_empty())
                .map(|token| {
                    connection_ids
                        .get(&token.to_ascii_lowercase())
                        .cloned()
                        .unwrap_or_else(|| token.to_string())
                })
                .collect();
            connection.proxy_jump = if tokens.is_empty() {
                None
            } else {
                Some(tokens.join(","))
            };
        }
        let imported = new_connections.len();
        if let Err(e) = st.persist.batch(|batch| {
            for key in &new_keys {
                batch.upsert_ssh_key(key)?;
            }
            for user in &new_users {
                batch.upsert_auth_user(user)?;
            }
            for conn in &new_connections {
                batch.upsert_connection(conn)?;
            }
            Ok(())
        }) {
            return err_result(e);
        }
        st.connections.extend(new_connections);
        st.users.extend(new_users);
        st.ssh_keys.extend(new_keys);
        sort_ssh_keys(&mut st.ssh_keys);
        OpResult {
            ok: true,
            message: Some(format!("Imported {imported} SSH host(s)")),
            id: None,
        }
    }

    /// Set or clear the stored SSH password for an existing connection.
    /// Passing an empty string clears the stored password.
    pub fn set_connection_password(&self, id: String, password: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut conn = {
            let st = self.catalog();
            let Some(conn) = st.connections.iter().find(|c| c.id == id).cloned() else {
                return err_result("connection not found");
            };
            conn
        };
        conn.ssh_password = if password.is_empty() {
            None
        } else {
            Some(password)
        };
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_connection(&conn) {
            return err_result(e);
        }
        let mut st = self.catalog();
        if let Some(pos) = st.connections.iter().position(|c| c.id == id) {
            st.connections[pos] = conn;
        }
        ok_result()
    }

    pub fn delete_connection(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.delete_connection(&id) {
            return err_result(e);
        }
        let mut st = self.catalog();
        st.connections.retain(|c| c.id != id);
        ok_result()
    }

    pub fn toggle_connection_favorite(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let conn = {
            let st = self.catalog();
            let Some(mut conn) = st.connections.iter().find(|c| c.id == id).cloned() else {
                return err_result("connection not found");
            };
            conn.favorite = !conn.favorite;
            conn
        };
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_connection(&conn) {
            return err_result(e);
        }
        let mut st = self.catalog();
        if let Some(pos) = st.connections.iter().position(|c| c.id == id) {
            st.connections[pos] = conn;
        }
        ok_result()
    }

    // ───────────────────────── themes / fonts ─────────────────────────

    /// Parse an iTerm2 `.itermcolors` or Windows Terminal JSON theme file.
    pub fn read_terminal_theme(&self, path: String) -> ImportedThemeData {
        let expanded = expand_local_home(path.trim());
        match rsterm_config::theme_import::import_theme_file(Path::new(&expanded)) {
            Ok(imported) => ImportedThemeData {
                name: imported.name,
                theme: theme_to_data(&imported.theme),
                error: None,
            },
            Err(error) => ImportedThemeData {
                name: String::new(),
                theme: theme_to_data(&TerminalTheme::default()),
                error: Some(error),
            },
        }
    }

    /// Validate and copy a terminal font file into the app config directory.
    pub fn import_terminal_font(&self, path: String) -> OpResult {
        let path_text = path.trim();
        if path_text.is_empty() {
            return err_result("Font file path is required");
        }
        let expanded = expand_local_home(path_text);
        let source = PathBuf::from(expanded);
        if !source.is_file() {
            return err_result("Font file not found");
        }
        let extension = source
            .extension()
            .map(|ext| ext.to_string_lossy().to_ascii_lowercase())
            .unwrap_or_default();
        if !matches!(extension.as_str(), "ttf" | "otf" | "ttc") {
            return err_result("Unsupported font format (use .ttf, .otf or .ttc)");
        }
        if std::fs::metadata(&source).is_ok_and(|meta| meta.len() > 64 * 1024 * 1024) {
            return err_result("Font file is too large (limit 64 MiB)");
        }
        let Some(config_dir) = rsterm_data::config_dir() else {
            return err_result("Could not locate the config directory");
        };
        let fonts_dir = config_dir.join("fonts");
        if let Err(e) = std::fs::create_dir_all(&fonts_dir) {
            return err_result(format!("Failed to create fonts directory: {e}"));
        }
        let Some(file_name) = source.file_name() else {
            return err_result("Invalid font path");
        };
        let destination = fonts_dir.join(file_name);
        if source != destination
            && let Err(e) = std::fs::copy(&source, &destination)
        {
            return err_result(format!("Failed to import font: {e}"));
        }
        OpResult {
            ok: true,
            message: None,
            id: Some(destination.display().to_string()),
        }
    }

    // ───────────────────────── profiles CRUD ─────────────────────────

    pub fn save_profile(&self, data: ProfileData) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut profile = profile_from_data(&data);
        if profile.id.trim().is_empty() {
            profile.id = uuid::Uuid::new_v4().to_string();
        }
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_profile(&profile) {
            return err_result(e);
        }
        let previous_profiles = {
            let mut st = self.catalog();
            let previous = st.profiles.clone();
            if let Some(pos) = st.profiles.iter().position(|p| p.id == profile.id) {
                st.profiles[pos] = profile.clone();
            } else {
                st.profiles.push(profile.clone());
            }
            previous
        };
        let current_profiles = self.catalog_snapshot().profiles.clone();
        self.bump_terminal_frame_revisions_for_profile_change(
            &previous_profiles,
            &current_profiles,
        );
        OpResult {
            ok: true,
            message: None,
            id: Some(profile.id),
        }
    }

    pub fn delete_profile(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.delete_profile(&id) {
            return err_result(e.to_string());
        }
        let profiles = persist.list_profiles();
        let previous_profiles = {
            let mut st = self.catalog();
            let previous = st.profiles.clone();
            st.profiles = profiles.clone();
            previous
        };
        self.bump_terminal_frame_revisions_for_profile_change(&previous_profiles, &profiles);
        ok_result()
    }

    pub fn set_default_profile(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.set_default_profile(&id) {
            return err_result(e);
        }
        let profiles = persist.list_profiles();
        let previous_profiles = {
            let mut st = self.catalog();
            let previous = st.profiles.clone();
            st.profiles = profiles.clone();
            previous
        };
        self.bump_terminal_frame_revisions_for_profile_change(&previous_profiles, &profiles);
        ok_result()
    }

    // ───────────────────────── users CRUD ─────────────────────────

    pub fn save_user(&self, data: UserData) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut user = user_from_data(&data);
        if user.name.trim().is_empty() || user.username.trim().is_empty() {
            return err_result("User name and username are required");
        }
        if user.id.trim().is_empty() {
            user.id = uuid::Uuid::new_v4().to_string();
        }
        {
            let st = self.catalog();
            if data.password.is_none()
                && let Some(existing) = st.users.iter().find(|u| u.id == user.id)
            {
                user.password = existing.password.clone();
            }
            if user.password.is_none() && user.ssh_key_id.is_none() {
                return err_result("User needs a password or an SSH key");
            }
            if let Some(key_id) = user.ssh_key_id.as_deref()
                && !st.ssh_keys.iter().any(|key| key.id == key_id)
            {
                return err_result("Selected SSH key not found");
            }
        }
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_auth_user(&user) {
            return err_result(e);
        }
        let users = persist.list_auth_users();
        let mut st = self.catalog();
        st.users = users;
        let id = user.id.clone();
        OpResult {
            ok: true,
            message: None,
            id: Some(id),
        }
    }

    /// Set or clear the stored password for an existing user.
    /// Passing an empty string clears the stored password.
    pub fn set_user_password(&self, id: String, password: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut user = {
            let st = self.catalog();
            let Some(user) = st.users.iter().find(|u| u.id == id).cloned() else {
                return err_result("User not found");
            };
            user
        };
        user.password = if password.is_empty() {
            None
        } else {
            Some(password)
        };
        if user.password.is_none() && user.ssh_key_id.is_none() {
            return err_result("User needs a password or an SSH key");
        }
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_auth_user(&user) {
            return err_result(e);
        }
        let mut st = self.catalog();
        if let Some(pos) = st.users.iter().position(|u| u.id == id) {
            st.users[pos] = user;
        }
        ok_result()
    }

    pub fn delete_user(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.delete_auth_user(&id) {
            return err_result(e.to_string());
        }
        let users = persist.list_auth_users();
        let mut st = self.catalog();
        st.users = users;
        ok_result()
    }

    // ───────────────────────── commands CRUD ─────────────────────────

    pub fn save_command(&self, data: CommandData) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut cmd = command_from_data(&data);
        if cmd.id.trim().is_empty() {
            cmd.id = uuid::Uuid::new_v4().to_string();
        }
        if cmd.sort_order == 0 {
            let st = self.catalog();
            cmd.sort_order = st.commands.iter().map(|c| c.sort_order).max().unwrap_or(0) + 1;
        }
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_command(&cmd) {
            return err_result(e);
        }
        let mut st = self.catalog();
        if let Some(pos) = st.commands.iter().position(|c| c.id == cmd.id) {
            st.commands[pos] = cmd.clone();
        } else {
            st.commands.push(cmd.clone());
        }
        OpResult {
            ok: true,
            message: None,
            id: Some(cmd.id),
        }
    }

    pub fn delete_command(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.delete_command(&id) {
            return err_result(e);
        }
        let mut st = self.catalog();
        st.commands.retain(|c| c.id != id);
        ok_result()
    }
}

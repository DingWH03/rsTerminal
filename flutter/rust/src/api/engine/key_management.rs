//! SSH key generation, import/export, passphrase and deletion operations.

use super::*;

impl Engine {
    // ───────────────────────── SSH keys ─────────────────────────

    /// Generate and store a new OpenSSH key pair (Ed25519 or RSA 4096).
    pub fn generate_ssh_key(
        &self,
        name: String,
        algorithm: String,
        passphrase: Option<String>,
        save_passphrase: bool,
    ) -> OpResult {
        let name = name.trim().to_string();
        if name.is_empty() {
            return err_result("Key name is required");
        }
        let pass = passphrase.as_deref().filter(|p| !p.is_empty());
        let material = match ssh_keys::generate_key_pair(&algorithm, &name, pass) {
            Ok(material) => material,
            Err(e) => return err_result(e),
        };
        let encrypted = material.passphrase.is_some();
        let stored_pass = if save_passphrase {
            material.passphrase.as_deref()
        } else {
            None
        };
        let key = SshKey::new(
            &name,
            &material.algorithm,
            &material.public_key,
            &material.private_key,
            stored_pass,
            encrypted,
            &material.fingerprint,
        );
        let id = key.id.clone();
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_ssh_key(&key) {
            return err_result(e);
        }
        let mut st = self.state.lock_recover();
        st.ssh_keys.push(key);
        sort_ssh_keys(&mut st.ssh_keys);
        OpResult {
            ok: true,
            message: None,
            id: Some(id),
        }
    }

    /// Import a key pair from a private key file. A sibling `.pub` file is
    /// validated when present; otherwise the public key is derived.
    pub fn import_ssh_key(
        &self,
        name: String,
        path: String,
        passphrase: Option<String>,
        save_passphrase: bool,
    ) -> OpResult {
        let path_text = path.trim();
        if path_text.is_empty() {
            return err_result("Private key file path is required");
        }
        let expanded = expand_local_home(path_text);
        let path = PathBuf::from(&expanded);
        let fallback_name = if name.trim().is_empty() {
            path.file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_else(|| "Imported key".to_string())
        } else {
            name.trim().to_string()
        };
        if fallback_name.is_empty() {
            return err_result("Key name is required");
        }
        let material =
            match ssh_keys::import_key_from_file(&path, passphrase.as_deref(), &fallback_name) {
                Ok(material) => material,
                Err(e) => return err_result(e),
            };
        let encrypted = material.passphrase.is_some();
        let stored_pass = if save_passphrase {
            material.passphrase.as_deref()
        } else {
            None
        };
        let key = SshKey::new(
            &fallback_name,
            &material.algorithm,
            &material.public_key,
            &material.private_key,
            stored_pass,
            encrypted,
            &material.fingerprint,
        );
        let id = key.id.clone();
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_ssh_key(&key) {
            return err_result(e);
        }
        let mut st = self.state.lock_recover();
        st.ssh_keys.push(key);
        sort_ssh_keys(&mut st.ssh_keys);
        OpResult {
            ok: true,
            message: None,
            id: Some(id),
        }
    }

    /// Discover key pairs under the local `~/.ssh` directory.
    pub fn list_system_ssh_keys(&self) -> Vec<SystemSshKeyData> {
        ssh_keys::list_system_key_candidates()
            .unwrap_or_default()
            .into_iter()
            .map(|candidate| SystemSshKeyData {
                path: candidate.path,
                name: candidate.name,
                public_key: candidate.public_key,
                fingerprint: candidate.fingerprint,
                has_public_key: candidate.has_public_key,
            })
            .collect()
    }

    /// Validate and cache a key passphrase in memory. When `save` is true the
    /// passphrase is also persisted in the local database.
    pub fn unlock_ssh_key(&self, id: String, passphrase: String, save: bool) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut key = {
            let st = self.state.lock_recover();
            let Some(key) = st.ssh_keys.iter().find(|key| key.id == id).cloned() else {
                return err_result("SSH key not found");
            };
            key
        };
        if let Err(e) = ssh_keys::verify_key_passphrase(&key.private_key, &passphrase) {
            return err_result(e);
        }
        let persist_saved = save || key.passphrase_saved;
        key.passphrase = Some(passphrase);
        key.passphrase_saved = persist_saved;
        if persist_saved {
            let persist = self.persist_handle();
            if let Err(e) = persist.upsert_ssh_key(&key) {
                return err_result(e);
            }
        }
        let mut st = self.state.lock_recover();
        if let Some(current) = st.ssh_keys.iter_mut().find(|key| key.id == id) {
            current.passphrase = key.passphrase.clone();
            current.passphrase_saved = key.passphrase_saved;
        }
        ok_result()
    }

    /// Clear both the saved and in-memory passphrase for a key.
    pub fn clear_ssh_key_passphrase(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let mut stored = {
            let st = self.state.lock_recover();
            let Some(key) = st.ssh_keys.iter().find(|key| key.id == id).cloned() else {
                return err_result("SSH key not found");
            };
            key
        };
        stored.passphrase = None;
        stored.passphrase_saved = false;
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_ssh_key(&stored) {
            return err_result(e);
        }
        let mut st = self.state.lock_recover();
        if let Some(key) = st.ssh_keys.iter_mut().find(|key| key.id == id) {
            key.passphrase = None;
            key.passphrase_saved = false;
        }
        ok_result()
    }

    pub fn rename_ssh_key(&self, id: String, name: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let name = name.trim().to_string();
        if name.is_empty() {
            return err_result("Key name is required");
        }
        let mut key = {
            let st = self.state.lock_recover();
            let Some(key) = st.ssh_keys.iter().find(|key| key.id == id).cloned() else {
                return err_result("SSH key not found");
            };
            key
        };
        key.name = name;
        key.updated_at = now_secs();
        let persist = self.persist_handle();
        if let Err(e) = persist.upsert_ssh_key(&key) {
            return err_result(e);
        }
        let mut st = self.state.lock_recover();
        if let Some(pos) = st.ssh_keys.iter().position(|item| item.id == id) {
            st.ssh_keys[pos] = key;
            sort_ssh_keys(&mut st.ssh_keys);
        }
        ok_result()
    }

    /// Delete a stored key. Keys referenced by any user cannot be deleted.
    pub fn delete_ssh_key(&self, id: String) -> OpResult {
        let gate = self.persistence_gate();
        let _gate = gate.lock_recover();
        let persist = self.persist_handle();
        if let Err(e) = persist.delete_ssh_key(&id) {
            return err_result(e.to_string());
        }
        let mut st = self.state.lock_recover();
        st.ssh_keys.retain(|key| key.id != id);
        ok_result()
    }

    /// Export a key pair to `<path>` and `<path>.pub`.
    pub fn export_ssh_key(&self, id: String, path: String, overwrite: bool) -> OpResult {
        let key = {
            let st = self.state.lock_recover();
            st.ssh_keys.iter().find(|key| key.id == id).cloned()
        };
        let Some(key) = key else {
            return err_result("SSH key not found");
        };
        let path_text = path.trim();
        if path_text.is_empty() {
            return err_result("Export path is required");
        }
        let dest = PathBuf::from(expand_local_home(path_text));
        match ssh_keys::export_key_pair_to_path(&key.private_key, &key.public_key, &dest, overwrite)
        {
            Ok(_) => ok_result(),
            Err(e) => err_result(e),
        }
    }

    /// Export a key pair into the local `~/.ssh/<filename>` directory.
    pub fn export_ssh_key_to_system(
        &self,
        id: String,
        filename: String,
        overwrite: bool,
    ) -> OpResult {
        let key = {
            let st = self.state.lock_recover();
            st.ssh_keys.iter().find(|key| key.id == id).cloned()
        };
        let Some(key) = key else {
            return err_result("SSH key not found");
        };
        match ssh_keys::export_key_to_system(
            &key.private_key,
            &key.public_key,
            filename.trim(),
            overwrite,
        ) {
            Ok(_) => ok_result(),
            Err(e) => err_result(e),
        }
    }
}

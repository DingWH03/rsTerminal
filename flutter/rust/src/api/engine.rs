//! The headless runtime exposed to Flutter through flutter_rust_bridge.
//!
//! One [`Engine`] owns persisted config, the saved-connection catalogue, and
//! every live terminal / file-manager session. Flutter polls `tick()` and then
//! asks for terminal frames or file-manager snapshots.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, Once, OnceLock};
use std::time::{Duration, Instant};

use rsterm_config::{
    BellStyle, CursorStyle, KeyboardMode, Language, Rgba, TerminalTheme, TerminalType, UiTheme,
};
use rsterm_connection::local;
use rsterm_connection::sftp_endpoint::SftpProgress;
use rsterm_connection::{
    ConnectionHandle, ConnectionPortKind, ConnectionState, LocalConnectParams, ble, enumeration,
    serial, ssh, ssh_keys,
};
use rsterm_data::Persist;
use rsterm_data::persist::types::{
    AuthUser, ConnectionType, FavoriteCommand, SavedConnection, SshKey, TerminalProfile,
    default_local_env_vars, default_ssh_env_vars, resolve_profile,
};
use rsterm_data::prefs::{
    FileManagerPrefs, InputInteractionMode, PrefsFileDragMode, PrefsFilePaneLayout,
    PrefsFileViewMode, TextOpenMode,
};
use rsterm_fs::entry_info;
use rsterm_fs::local as local_fs;
use rsterm_fs::sftp::{SftpClient, join_remote};
use rsterm_remote::status::{MetricsEvent, RemoteStatus, SessionMetrics};
use rsterm_session_core::{
    ActiveSession, CellPos, ConflictPolicy, ConnectionViewAction, ExternalOpenState,
    FileActivePane, FileClipboard, FileClipboardMode, FileManagerMode, FileManagerSession,
    FilePaneState, PasteTarget, TerminalSessionCore, TerminalViewState, TextEditInner,
    TextEditState, apply_transfer_done, connect_params, drain_connection, extract_range_text,
    tick_session_files,
};
use rsterm_terminal::Terminal;
use rsterm_terminal::screen::{Cell, Color, Screen};

use super::types::{
    AppCapabilities, BootstrapData, CommandCompletion, CommandData, ConnectionData, DiskStatusData,
    EditorSnapshotData, EntryInfoData, EnvVarData, ExternalOpenData, FileDragData, FileEntryData,
    FileManagerFrame, FileOpenData, FileOpenJobData, FileOpenStartData, FilePaneData,
    FileSaveResultData, FileSearchResultData, MetricsPoint, MonitorData, OpResult, PortInfo,
    PrefsData, ProfileData, RemoteStatusData, RuntimeDelta, SerialPortData, SessionFilesData,
    SessionInfo, ShortcutData, SshKeyData, SystemSshKeyData, TerminalCellData, TerminalFrame,
    TextEditEventData, TextPageData, TextSearchMatchData, TextSearchResultData, ThemeColors,
    TransferData, TransferTaskData, UserData,
};

static PLATFORM_INIT: Once = Once::new();

fn ensure_platform() {
    PLATFORM_INIT.call_once(|| {
        #[cfg(not(target_os = "android"))]
        rsterm_platform::init_platform();
        #[cfg(target_os = "android")]
        rsterm_platform::init_android_headless_platform();
    });
}

enum SessionEntry {
    Terminal(Box<ActiveSession>),
    Files(Box<FileManagerSession>),
}

const JOB_STAGE_PREPARING: u8 = 0;
const JOB_STAGE_READING: u8 = 1;
const JOB_STAGE_DECODING: u8 = 2;
const JOB_STAGE_DONE: u8 = 3;
const JOB_STAGE_ERROR: u8 = 4;
const JOB_STAGE_CANCELLED: u8 = 5;

enum OpenJobPayload {
    Text {
        pages: Vec<String>,
        size: u64,
        modified: String,
        remote: bool,
        path: String,
        client: Option<Arc<SftpClient>>,
    },
    External {
        local_path: PathBuf,
        remote_path: String,
        temp_dir: PathBuf,
        remote: bool,
        size: u64,
        modified: String,
    },
}

struct FileOpenJob {
    id: String,
    session_id: String,
    pane: String,
    name: String,
    remote: bool,
    with_chooser: bool,
    source_key: String,
    stage: AtomicU8,
    bytes_done: AtomicU64,
    total_bytes: AtomicU64,
    cancel: AtomicBool,
    done: AtomicBool,
    error: Mutex<Option<String>>,
    payload: Mutex<Option<OpenJobPayload>>,
}

impl FileOpenJob {
    fn new(
        session_id: String,
        pane: String,
        name: String,
        remote: bool,
        with_chooser: bool,
        source_key: String,
    ) -> Arc<Self> {
        Arc::new(Self {
            id: uuid::Uuid::new_v4().to_string(),
            session_id,
            pane,
            name,
            remote,
            with_chooser,
            source_key,
            stage: AtomicU8::new(JOB_STAGE_PREPARING),
            bytes_done: AtomicU64::new(0),
            total_bytes: AtomicU64::new(0),
            cancel: AtomicBool::new(false),
            done: AtomicBool::new(false),
            error: Mutex::new(None),
            payload: Mutex::new(None),
        })
    }

    fn is_cancelled(&self) -> bool {
        self.cancel.load(Ordering::Relaxed)
    }

    fn fail(&self, message: impl Into<String>) {
        if self.is_cancelled() {
            self.mark_cancelled();
            return;
        }
        *self.error.lock().unwrap() = Some(message.into());
        self.stage.store(JOB_STAGE_ERROR, Ordering::Relaxed);
        self.done.store(true, Ordering::Relaxed);
    }

    fn mark_cancelled(&self) {
        self.stage.store(JOB_STAGE_CANCELLED, Ordering::Relaxed);
        *self.error.lock().unwrap() = Some("cancelled".to_string());
        self.done.store(true, Ordering::Relaxed);
    }

    fn complete(&self, payload: OpenJobPayload) {
        if self.is_cancelled() {
            self.mark_cancelled();
            return;
        }
        *self.payload.lock().unwrap() = Some(payload);
        self.stage.store(JOB_STAGE_DONE, Ordering::Relaxed);
        self.done.store(true, Ordering::Relaxed);
    }

    fn snapshot(&self) -> FileOpenJobData {
        let stage = match self.stage.load(Ordering::Relaxed) {
            JOB_STAGE_PREPARING => "preparing",
            JOB_STAGE_READING => "reading",
            JOB_STAGE_DECODING => "decoding",
            JOB_STAGE_DONE => "done",
            JOB_STAGE_ERROR => "error",
            JOB_STAGE_CANCELLED => "cancelled",
            _ => "preparing",
        };
        FileOpenJobData {
            job_id: self.id.clone(),
            session_id: self.session_id.clone(),
            pane: self.pane.clone(),
            name: self.name.clone(),
            remote: self.remote,
            stage: stage.to_string(),
            bytes_done: self.bytes_done.load(Ordering::Relaxed),
            total_bytes: self.total_bytes.load(Ordering::Relaxed),
            cancel_requested: self.is_cancelled(),
            done: self.done.load(Ordering::Relaxed),
            error: self.error.lock().unwrap().clone(),
        }
    }
}

struct JobSftpProgress {
    job: Arc<FileOpenJob>,
}

impl SftpProgress for JobSftpProgress {
    fn is_cancelled(&self) -> bool {
        self.job.is_cancelled()
    }

    fn add_bytes(&self, n: u64, _label: &str) {
        self.job.bytes_done.fetch_add(n, Ordering::Relaxed);
    }

    fn set_label(&self, _label: &str) {}
}

struct EditMonitor {
    source_key: String,
    session_id: String,
    last_check: Option<Instant>,
    checking: bool,
    observed_sig: Option<(u64, String)>,
    pending_event: Option<String>,
    missing: bool,
    muted: bool,
}

struct State {
    persist: Persist,
    prefs: rsterm_data::prefs::Prefs,
    profiles: Vec<TerminalProfile>,
    connections: Vec<SavedConnection>,
    commands: Vec<FavoriteCommand>,
    users: Vec<AuthUser>,
    ssh_keys: Vec<SshKey>,
    file_open_jobs: HashMap<String, Arc<FileOpenJob>>,
    file_open_by_session: HashMap<String, String>,
    edit_monitors: HashMap<String, Arc<Mutex<EditMonitor>>>,
    sessions: Vec<SessionEntry>,
    focused: Option<String>,
    frame_seq: u64,
    sessions_dirty: bool,
    command_finish_seen: HashMap<String, u64>,
}

#[flutter_rust_bridge::frb(opaque)]
pub struct Engine {
    state: Arc<Mutex<State>>,
}

/// All Flutter engines in the same desktop process (main window + detached
/// editor window) must operate on the same runtime state.
static SHARED_STATE: OnceLock<Arc<Mutex<State>>> = OnceLock::new();

// ───────────────────────────── bootstrap ─────────────────────────────

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Platform config directory used for local IPC discovery files.
#[flutter_rust_bridge::frb(sync)]
pub fn config_dir_path() -> String {
    rsterm_data::config_dir()
        .map(|p| p.display().to_string())
        .unwrap_or_default()
}

/// True when the encrypted database needs the user's password before
/// `create_engine()` can open it.
#[flutter_rust_bridge::frb(sync)]
pub fn database_needs_unlock() -> bool {
    rsterm_data::persist::database_needs_unlock()
}

/// Unlock the encrypted database with the user's database password.
pub fn unlock_database(password: String) -> OpResult {
    match rsterm_data::persist::unlock_database_with_password(&password) {
        Ok(()) => ok_result(),
        Err(e) => err_result(e),
    }
}

/// Android: point persistence at the app's internal data directory before
/// `create_engine()` opens SQLite. Desktop is a no-op.
#[flutter_rust_bridge::frb(sync)]
pub fn set_data_dir(path: String) {
    #[cfg(target_os = "android")]
    {
        rsterm_data::init_android_base_dir(std::path::PathBuf::from(path));
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = path;
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn create_engine() -> Engine {
    let state = SHARED_STATE.get_or_init(|| {
        ensure_platform();
        let log_dir = rsterm_data::config_dir().map(|dir| dir.join("logs"));
        let default_level = if cfg!(debug_assertions) {
            rsterm_logging::LogLevel::Debug
        } else {
            rsterm_logging::LogLevel::Info
        };
        if let Err(err) =
            rsterm_logging::init_from_env(log_dir, default_level, cfg!(debug_assertions))
        {
            eprintln!("[log] initialization failed: {err}");
        }
        log::info!("rsTerminal engine initializing");
        let persist = Persist::open();
        let prefs = rsterm_data::prefs::load_prefs();
        let profiles = persist.list_profiles();
        let connections = persist.list_connections();
        let commands = persist.list_commands();
        migrate_legacy_auth_users(&persist);
        let users = persist.list_auth_users();
        let ssh_keys = persist.list_ssh_keys();
        Arc::new(Mutex::new(State {
            persist,
            prefs,
            profiles,
            connections,
            commands,
            users,
            ssh_keys,
            file_open_jobs: HashMap::new(),
            file_open_by_session: HashMap::new(),
            edit_monitors: HashMap::new(),
            sessions: Vec::new(),
            focused: None,
            frame_seq: 0,
            sessions_dirty: false,
            command_finish_seen: HashMap::new(),
        }))
    });
    Engine {
        state: Arc::clone(state),
    }
}

impl Engine {
    #[flutter_rust_bridge::frb(sync)]
    pub fn bootstrap(&self) -> BootstrapData {
        let st = self.state.lock().unwrap();
        let caps = rsterm_platform::get();
        BootstrapData {
            app_version: env!("CARGO_PKG_VERSION").to_string(),
            config_dir: rsterm_data::config_dir()
                .map(|p| p.display().to_string())
                .unwrap_or_default(),
            home_dir: rsterm_fs::home_dir().display().to_string(),
            default_shell: caps.default_shell(),
            capabilities: AppCapabilities {
                local_terminal: caps.supports_local_terminal(),
                ssh: true,
                serial: caps.supports_serial(),
                ble: caps.supports_ble(),
                platform: std::env::consts::OS.to_string(),
            },
            prefs: prefs_to_data(&st.prefs),
            profiles: st.profiles.iter().map(profile_to_data).collect(),
            connections: st.connections.iter().map(connection_to_data).collect(),
            commands: st.commands.iter().map(command_to_data).collect(),
            users: st.users.iter().map(user_to_data).collect(),
            ssh_keys: st.ssh_keys.iter().map(ssh_key_to_data).collect(),
            db_encrypted: st.persist.encryption_enabled(),
        }
    }

    /// Forward a UI log message into the process-wide persistent logger.
    pub fn log_message(&self, level: String, target: String, message: String) {
        let level =
            rsterm_logging::LogLevel::parse(&level).unwrap_or(rsterm_logging::LogLevel::Info);
        rsterm_logging::log_with_level(level, &target, &message);
    }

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
            st.connections[pos] = conn.clone();
        } else {
            st.connections.push(conn.clone());
        }
        match st.persist.upsert_connection(&conn) {
            Ok(()) => OpResult {
                ok: true,
                message: None,
                id: Some(conn.id),
            },
            Err(e) => OpResult {
                ok: false,
                message: Some(e),
                id: None,
            },
        }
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
        let mut st = self.state.lock().unwrap();
        if let Err(e) = st.persist.upsert_ssh_key(&key) {
            return err_result(e);
        }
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
        let mut st = self.state.lock().unwrap();
        if let Err(e) = st.persist.upsert_ssh_key(&key) {
            return err_result(e);
        }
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
        let mut st = self.state.lock().unwrap();
        let Some(key) = st.ssh_keys.iter_mut().find(|key| key.id == id) else {
            return err_result("SSH key not found");
        };
        if let Err(e) = ssh_keys::verify_key_passphrase(&key.private_key, &passphrase) {
            return err_result(e);
        }
        let persist_saved = save || key.passphrase_saved;
        key.passphrase = Some(passphrase);
        key.passphrase_saved = persist_saved;
        if persist_saved {
            let stored = key.clone();
            if let Err(e) = st.persist.upsert_ssh_key(&stored) {
                return err_result(e);
            }
        }
        ok_result()
    }

    /// Clear both the saved and in-memory passphrase for a key.
    #[flutter_rust_bridge::frb(sync)]
    pub fn clear_ssh_key_passphrase(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(key) = st.ssh_keys.iter_mut().find(|key| key.id == id) else {
            return err_result("SSH key not found");
        };
        key.passphrase = None;
        key.passphrase_saved = false;
        let stored = key.clone();
        if let Err(e) = st.persist.upsert_ssh_key(&stored) {
            return err_result(e);
        }
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn rename_ssh_key(&self, id: String, name: String) -> OpResult {
        let name = name.trim().to_string();
        if name.is_empty() {
            return err_result("Key name is required");
        }
        let mut st = self.state.lock().unwrap();
        let Some(mut key) = st.ssh_keys.iter().find(|key| key.id == id).cloned() else {
            return err_result("SSH key not found");
        };
        key.name = name;
        key.updated_at = now_secs();
        match st.persist.upsert_ssh_key(&key) {
            Ok(()) => {
                if let Some(pos) = st.ssh_keys.iter().position(|item| item.id == id) {
                    st.ssh_keys[pos] = key;
                    sort_ssh_keys(&mut st.ssh_keys);
                }
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    /// Delete a stored key. Keys referenced by any user cannot be deleted.
    #[flutter_rust_bridge::frb(sync)]
    pub fn delete_ssh_key(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        match st.persist.delete_ssh_key(&id) {
            Ok(()) => {
                st.ssh_keys.retain(|key| key.id != id);
                ok_result()
            }
            Err(e) => err_result(e.to_string()),
        }
    }

    /// Export a key pair to `<path>` and `<path>.pub`.
    pub fn export_ssh_key(&self, id: String, path: String, overwrite: bool) -> OpResult {
        let key = {
            let st = self.state.lock().unwrap();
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
            let st = self.state.lock().unwrap();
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

    // ───────────────────────── users CRUD ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn save_user(&self, data: UserData) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let mut user = user_from_data(&data);
        if user.name.trim().is_empty() || user.username.trim().is_empty() {
            return err_result("User name and username are required");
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

    // ───────────────────────── sessions ─────────────────────────

    pub fn connect(&self, connection_id: String) -> OpResult {
        let (config, profile, auth_user, ssh_key) = {
            let st = self.state.lock().unwrap();
            let Some(config) = st
                .connections
                .iter()
                .find(|c| c.id == connection_id)
                .cloned()
            else {
                return err_result("connection not found");
            };
            let profile = resolve_profile_or_default(&st.profiles, config.profile_id.as_deref());
            let auth_user = config
                .auth_user_id
                .as_ref()
                .and_then(|id| st.users.iter().find(|u| u.id == *id).cloned());
            let ssh_key = auth_user
                .as_ref()
                .and_then(|user| user.ssh_key_id.as_ref())
                .and_then(|id| st.ssh_keys.iter().find(|key| key.id == *id).cloned());
            (config, profile, auth_user, ssh_key)
        };
        match open_terminal(&config, &profile, auth_user.as_ref(), ssh_key.as_ref()) {
            Ok(opened) => {
                let active = build_active_session(opened, &config, &profile);
                let id = active.core.id.clone();
                let mut st = self.state.lock().unwrap();
                st.sessions.push(SessionEntry::Terminal(Box::new(active)));
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    /// Connect using ad-hoc parameters without saving a connection.
    pub fn connect_temporary(&self, data: ConnectionData) -> OpResult {
        let (config, profile, auth_user, ssh_key) = {
            let st = self.state.lock().unwrap();
            let mut config = connection_from_data(&data);
            if config.conn_type == ConnectionType::Ssh
                && data.auth_user_id.is_none()
                && config
                    .ssh_user
                    .as_deref()
                    .map(str::trim)
                    .unwrap_or("")
                    .is_empty()
            {
                return err_result("SSH username is required");
            }
            config.id = uuid::Uuid::new_v4().to_string();
            if config.name.trim().is_empty() {
                config.name = match config.conn_type {
                    ConnectionType::Ssh => config
                        .ssh_host
                        .clone()
                        .filter(|host| !host.trim().is_empty())
                        .unwrap_or_else(|| "SSH".to_string()),
                    ConnectionType::Local => "Local Terminal".to_string(),
                    ConnectionType::Serial => config
                        .serial_port
                        .clone()
                        .unwrap_or_else(|| "Serial".to_string()),
                    ConnectionType::Ble => config
                        .ble_device
                        .clone()
                        .unwrap_or_else(|| "BLE".to_string()),
                };
            }
            if config.env_vars.is_empty() {
                config.env_vars = match config.conn_type {
                    ConnectionType::Local => default_local_env_vars(),
                    ConnectionType::Ssh => default_ssh_env_vars(),
                    _ => HashMap::new(),
                };
            }
            let profile = resolve_profile_or_default(&st.profiles, config.profile_id.as_deref());
            let auth_user = config
                .auth_user_id
                .as_ref()
                .and_then(|id| st.users.iter().find(|u| u.id == *id).cloned());
            let ssh_key = auth_user
                .as_ref()
                .and_then(|user| user.ssh_key_id.as_ref())
                .and_then(|id| st.ssh_keys.iter().find(|key| key.id == *id).cloned());
            (config, profile, auth_user, ssh_key)
        };
        match open_terminal(&config, &profile, auth_user.as_ref(), ssh_key.as_ref()) {
            Ok(opened) => {
                let mut active = build_active_session(opened, &config, &profile);
                active.core.saved_conn_id = None;
                let id = active.core.id.clone();
                let mut st = self.state.lock().unwrap();
                st.sessions.push(SessionEntry::Terminal(Box::new(active)));
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    /// Open a local terminal with optional ad-hoc shell / working directory.
    pub fn open_local_terminal(
        &self,
        shell: Option<String>,
        working_dir: Option<String>,
    ) -> OpResult {
        let (profile, saved_local) = {
            let st = self.state.lock().unwrap();
            let saved = if shell.is_none() && working_dir.is_none() {
                st.connections
                    .iter()
                    .find(|c| c.conn_type == ConnectionType::Local)
                    .cloned()
            } else {
                None
            };
            (resolve_profile_or_default(&st.profiles, None), saved)
        };
        let mut config = saved_local.unwrap_or_else(|| {
            let mut config = SavedConnection::new_local("Local Terminal", shell.as_deref());
            // Ad-hoc configs are not persisted; don't pretend they have a saved id.
            config.id.clear();
            config
        });
        if let Some(shell) = shell {
            config.shell = Some(shell);
        }
        if let Some(dir) = working_dir {
            config.working_dir = Some(dir);
        }
        match open_terminal(&config, &profile, None, None) {
            Ok(opened) => {
                let mut active = build_active_session(opened, &config, &profile);
                if config.id.is_empty() {
                    active.core.saved_conn_id = None;
                }
                let id = active.core.id.clone();
                let mut st = self.state.lock().unwrap();
                st.sessions.push(SessionEntry::Terminal(Box::new(active)));
                st.focused = Some(id.clone());
                st.sessions_dirty = true;
                OpResult {
                    ok: true,
                    message: None,
                    id: Some(id),
                }
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn sessions(&self) -> Vec<SessionInfo> {
        let st = self.state.lock().unwrap();
        st.sessions.iter().map(session_info).collect()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn focus_session(&self, id: String) {
        let mut st = self.state.lock().unwrap();
        if st.sessions.iter().any(|s| session_id(s) == id) {
            st.focused = Some(id);
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn focused_session_id(&self) -> Option<String> {
        self.state.lock().unwrap().focused.clone()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn close_session(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        if let Some(pos) = st.sessions.iter().position(|s| session_id(s) == id) {
            let mut edit_ids = Vec::new();
            if let SessionEntry::Terminal(t) = &st.sessions[pos] {
                t.core.handle.close();
                for open in &t.core.external_opens {
                    if !open.temp_dir.as_os_str().is_empty() {
                        let _ = std::fs::remove_dir_all(&open.temp_dir);
                    }
                }
                edit_ids.extend(t.core.text_edits.iter().map(|edit| edit.id.clone()));
            }
            if let SessionEntry::Files(fm) = &st.sessions[pos] {
                for open in &fm.external_opens {
                    if !open.temp_dir.as_os_str().is_empty() {
                        let _ = std::fs::remove_dir_all(&open.temp_dir);
                    }
                }
                edit_ids.extend(fm.text_edits.iter().map(|edit| edit.id.clone()));
            }
            for edit_id in edit_ids {
                st.edit_monitors.remove(&edit_id);
            }
            st.sessions.remove(pos);
            st.sessions_dirty = true;
            if st.focused.as_deref() == Some(id.as_str()) {
                st.focused = st.sessions.first().map(session_id);
            }
            ok_result()
        } else {
            err_result("session not found")
        }
    }

    pub fn duplicate_session(&self, id: String) -> OpResult {
        let plan = {
            let st = self.state.lock().unwrap();
            st.sessions
                .iter()
                .find(|s| session_id(s) == id)
                .map(|s| match s {
                    SessionEntry::Terminal(t) => {
                        (t.core.saved_conn_id.clone(), Some(t.core.conn_type), false)
                    }
                    SessionEntry::Files(f) => (f.saved_conn_id.clone(), None, true),
                })
        };
        match plan {
            Some((Some(conn_id), _, _)) => self.connect(conn_id),
            Some((None, Some(ConnectionType::Local), false)) => {
                self.open_local_terminal(None, None)
            }
            Some((None, _, true)) => self.open_file_manager(None, None),
            _ => err_result("session has no saved connection"),
        }
    }

    /// Advance every session and report changes. Flutter calls this on a timer.
    pub fn tick(&self) -> RuntimeDelta {
        let mut st = self.state.lock().unwrap();
        let State {
            sessions,
            focused,
            frame_seq,
            sessions_dirty,
            command_finish_seen,
            connections,
            users,
            ssh_keys,
            prefs,
            file_open_jobs,
            edit_monitors,
            ..
        } = &mut *st;
        let mut changed_ids = Vec::new();
        let mut closed_ids = Vec::new();
        let mut command_completions = Vec::new();
        let mut has_transfers = false;
        let connections: &[SavedConnection] = connections;
        let users: &[AuthUser] = users;
        let ssh_keys: &[SshKey] = ssh_keys;
        let mut any_terminal_changed = false;
        let has_local_terminal = sessions.iter().any(|s| {
            matches!(
                s,
                SessionEntry::Terminal(t) if t.core.conn_type == ConnectionType::Local
            )
        });
        let local_status = if has_local_terminal {
            rsterm_remote::sample_local_status()
        } else {
            None
        };

        for entry in sessions.iter_mut() {
            match entry {
                SessionEntry::Terminal(term) => {
                    if term.core.conn_type == ConnectionType::Local
                        && let Some(status) = local_status.clone()
                    {
                        term.core.metrics.apply_agent_status(status);
                    }
                    let mut action = ConnectionViewAction::None;
                    let mut changed = false;
                    while drain_connection(term, &mut action) {
                        changed = true;
                    }
                    match action {
                        ConnectionViewAction::CloseSession => {
                            closed_ids.push(term.core.id.clone());
                        }
                        ConnectionViewAction::Reconnect(conn_id) => {
                            changed =
                                reconnect_terminal(term, &conn_id, connections, users, ssh_keys)
                                    || changed;
                        }
                        _ => {}
                    }
                    tick_session_files(term, connections, users, ssh_keys);
                    let finish_seq = term.core.terminal.screen.semantic.command_finish_seq;
                    let previous = command_finish_seen.get(&term.core.id).copied().unwrap_or(0);
                    if finish_seq > previous {
                        command_finish_seen.insert(term.core.id.clone(), finish_seq);
                        command_completions.push(CommandCompletion {
                            session_id: term.core.id.clone(),
                            label: term.tab_label(),
                            conn_type: term.core.conn_type.as_str().to_string(),
                            exit_status: term.core.terminal.screen.semantic.last_exit_status,
                            cwd: term.core.terminal.screen.cwd.clone(),
                        });
                    } else if finish_seq < previous {
                        // A port switch replaces the active Terminal instance.
                        command_finish_seen.insert(term.core.id.clone(), finish_seq);
                    }
                    if changed {
                        changed_ids.push(term.core.id.clone());
                        any_terminal_changed = true;
                    }
                }
                SessionEntry::Files(fm) => {
                    let mut changed = refresh_file_panes(fm);
                    if fm.transfer.is_busy() {
                        has_transfers = true;
                        changed = true;
                    }
                    if let Some(done) = fm.transfer.poll() {
                        apply_transfer_done(fm, done);
                        refresh_file_panes(fm);
                        changed = true;
                    }
                    if changed {
                        fm.revision = fm.revision.wrapping_add(1);
                    }
                }
            }
        }

        if any_terminal_changed {
            *frame_seq = frame_seq.wrapping_add(1);
            *sessions_dirty = true;
        }

        if !closed_ids.is_empty() {
            sessions.retain(|s| !closed_ids.iter().any(|id| *id == session_id(s)));
            *sessions_dirty = true;
            if let Some(current) = focused.clone()
                && closed_ids.contains(&current)
            {
                *focused = sessions.first().map(session_id);
            }
            for id in &closed_ids {
                command_finish_seen.remove(id);
            }
        }

        let file_open_jobs_data: Vec<FileOpenJobData> =
            file_open_jobs.values().map(|job| job.snapshot()).collect();
        let text_edit_events =
            poll_text_edit_monitors(sessions, edit_monitors, prefs.general.monitor_remote_files);

        let sessions_changed = *sessions_dirty;
        let sessions_data = if sessions_changed {
            *sessions_dirty = false;
            sessions.iter().map(session_info).collect()
        } else {
            Vec::new()
        };

        RuntimeDelta {
            sessions: sessions_data,
            sessions_changed,
            closed_ids,
            changed_ids,
            has_transfers,
            command_completions,
            file_open_jobs: file_open_jobs_data,
            text_edit_events,
        }
    }

    // ───────────────────────── terminal frames ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_frame(&self, id: String) -> Option<TerminalFrame> {
        let st = self.state.lock().unwrap();
        let profile = {
            let term = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t),
                _ => None,
            })?;
            let pid = term.view.profile_id.as_str();
            resolve_profile_or_default(&st.profiles, Some(pid))
        };
        let term = st.sessions.iter().find_map(|s| match s {
            SessionEntry::Terminal(t) if t.core.id == id => Some(t),
            _ => None,
        })?;
        Some(build_frame(term, &profile, st.frame_seq))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files_revision(&self, id: String) -> u64 {
        let st = self.state.lock().unwrap();
        st.sessions
            .iter()
            .find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t.core.files.generation),
                _ => None,
            })
            .unwrap_or(0)
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_bytes(&self, id: String, bytes: Vec<u8>) {
        let st = self.state.lock().unwrap();
        if let Some(term) = find_terminal(&st.sessions, &id) {
            term.send_active(bytes);
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_text(&self, id: String, text: String) {
        let st = self.state.lock().unwrap();
        if let Some(term) = find_terminal(&st.sessions, &id) {
            term.send_active(text.into_bytes());
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn paste(&self, id: String, text: String) {
        let mut st = self.state.lock().unwrap();
        if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            let _ = term.paste_text(&text);
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn resize(&self, id: String, rows: u32, cols: u32) {
        let mut st = self.state.lock().unwrap();
        let resized = if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            let rows = rows.max(1) as usize;
            let cols = cols.max(1) as usize;
            if term.view.grid_rows != rows || term.view.grid_cols != cols {
                term.view.grid_rows = rows;
                term.view.grid_cols = cols;
                term.view.layout_font_size = term.view.live_font_size;
                term.core.terminal.resize(rows, cols);
                for state in term.core.inactive_port_states.values_mut() {
                    state.terminal.resize(rows, cols);
                }
                for state in term.view.inactive_port_states.values_mut() {
                    state.scroll_offset = 0;
                }
                term.view.scroll_offset = 0;
                term.view.last_pty_rows = rows as u16;
                term.view.last_pty_cols = cols as u16;
                term.core.handle.resize(rows as u16, cols as u16);
                true
            } else {
                false
            }
        } else {
            false
        };
        if resized {
            st.frame_seq = st.frame_seq.wrapping_add(1);
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn scroll(&self, id: String, offset: u32) -> u32 {
        let mut st = self.state.lock().unwrap();
        let Some(term) = find_terminal_mut(&mut st.sessions, &id) else {
            return 0;
        };
        let max = term
            .core
            .terminal
            .screen
            .max_scroll_offset(term.view.grid_rows);
        let next = (offset as usize).min(max);
        if next != term.view.scroll_offset {
            term.view.scroll_offset = next;
            st.frame_seq = st.frame_seq.wrapping_add(1);
        }
        next as u32
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn switch_port(&self, id: String, port: u32) {
        let mut st = self.state.lock().unwrap();
        let switched = if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            if term.core.active_port != port as u8 {
                term.switch_to_port(port as u8);
                true
            } else {
                false
            }
        } else {
            false
        };
        if switched {
            st.frame_seq = st.frame_seq.wrapping_add(1);
            st.sessions_dirty = true;
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn selection_text(
        &self,
        id: String,
        start_line: u32,
        start_col: u32,
        end_line: u32,
        end_col: u32,
    ) -> String {
        let st = self.state.lock().unwrap();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return String::new();
        };
        extract_range_text(
            &term.core.terminal.screen,
            (
                CellPos {
                    line: start_line as usize,
                    col: start_col as usize,
                },
                CellPos {
                    line: end_line as usize,
                    col: end_col as usize,
                },
            ),
        )
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_mouse(
        &self,
        id: String,
        button: u32,
        col: u32,
        row: u32,
        release: bool,
        motion: bool,
    ) {
        let st = self.state.lock().unwrap();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return;
        };
        let screen = &term.core.terminal.screen;
        let mut b = button;
        if motion {
            b = b.saturating_add(32);
        }
        let bytes = encode_mouse(screen, b, col as usize, row as usize, release);
        term.send_active(bytes);
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn send_wheel(&self, id: String, delta: i32) {
        let st = self.state.lock().unwrap();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return;
        };
        let screen = &term.core.terminal.screen;
        if screen.mouse_tracking_active() {
            let button = if delta > 0 { 64 } else { 65 };
            let count = delta.unsigned_abs().min(8);
            for _ in 0..count {
                let bytes = encode_mouse(screen, button, 0, 0, false);
                term.send_active(bytes);
            }
        }
    }

    // ───────────────────────── asynchronous file open ─────────────────────────

    /// Shared editor window snapshot: open text documents + open jobs.
    #[flutter_rust_bridge::frb(sync)]
    pub fn editor_snapshot(&self) -> EditorSnapshotData {
        let st = self.state.lock().unwrap();
        let mut documents = Vec::new();
        for entry in &st.sessions {
            match entry {
                SessionEntry::Files(fm) => {
                    for edit in &fm.text_edits {
                        documents.push(text_edit_open_data(&fm.id, edit, false));
                    }
                }
                SessionEntry::Terminal(term) => {
                    for edit in &term.core.text_edits {
                        documents.push(text_edit_open_data(&term.core.id, edit, false));
                    }
                }
            }
        }
        let mut jobs: Vec<FileOpenJobData> = st
            .file_open_jobs
            .values()
            .map(|job| job.snapshot())
            .collect();
        jobs.sort_by(|a, b| a.job_id.cmp(&b.job_id));
        EditorSnapshotData { documents, jobs }
    }

    /// Begin opening a file from a terminal sidebar file list. Serialized per session.
    pub fn begin_terminal_file_open(
        &self,
        id: String,
        name: String,
        open_mode: String,
    ) -> FileOpenStartData {
        let mut st = self.state.lock().unwrap();
        let prefer_internal = resolve_text_open_mode(&st, &open_mode);
        let source = match find_terminal(&st.sessions, &id) {
            Some(term) => resolve_terminal_file_source(term, &name),
            None => Err("session not found".to_string()),
        };
        begin_file_open_locked(
            &mut st,
            id,
            "terminal".to_string(),
            name,
            prefer_internal,
            source,
        )
    }

    /// Begin opening a file from a file-manager pane. Serialized per session.
    pub fn begin_files_open(
        &self,
        id: String,
        pane: String,
        name: String,
        open_mode: String,
    ) -> FileOpenStartData {
        let mut st = self.state.lock().unwrap();
        let prefer_internal = resolve_text_open_mode(&st, &open_mode);
        let source = match st.sessions.iter().find_map(|s| match s {
            SessionEntry::Files(f) if f.id == id => Some(&**f),
            _ => None,
        }) {
            Some(fm) => resolve_file_source(fm, &pane, &name),
            None => Err("file session not found".to_string()),
        };
        begin_file_open_locked(&mut st, id, pane, name, prefer_internal, source)
    }

    /// Fetch the completed open result. Registers the text edit session or
    /// external-open tracking and removes the job.
    pub fn take_file_open_result(&self, job_id: String, include_content: bool) -> FileOpenData {
        let mut st = self.state.lock().unwrap();
        let Some(job) = st.file_open_jobs.get(&job_id).cloned() else {
            return file_open_error("", "", "open job not found");
        };
        if !job.done.load(Ordering::Relaxed) {
            return file_open_error(&job.pane, &job.name, "file open is still in progress");
        }
        st.file_open_jobs.remove(&job_id);
        if st.file_open_by_session.get(&job.session_id) == Some(&job_id) {
            st.file_open_by_session.remove(&job.session_id);
        }
        if let Some(err) = job.error.lock().unwrap().clone() {
            return file_open_error(&job.pane, &job.name, &err);
        }
        let payload = job.payload.lock().unwrap().take();
        let Some(payload) = payload else {
            return file_open_error(&job.pane, &job.name, "file open produced no result");
        };
        match payload {
            OpenJobPayload::Text {
                pages,
                size,
                modified,
                remote,
                path,
                client,
            } => {
                let first_page = if include_content {
                    pages.first().cloned().unwrap_or_default()
                } else {
                    String::new()
                };
                let page_count = pages.len().max(1) as u32;
                let edit_id = uuid::Uuid::new_v4().to_string();
                let edit = TextEditState {
                    id: edit_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    remote,
                    path: path.clone(),
                    client,
                    inner: Arc::new(Mutex::new(TextEditInner {
                        pages,
                        size,
                        modified: modified.clone(),
                    })),
                };
                let inserted = if let Some(fm) = find_files_mut(&mut st.sessions, &job.session_id) {
                    fm.text_edits.push(edit);
                    true
                } else if let Some(term) = find_terminal_mut(&mut st.sessions, &job.session_id) {
                    term.core.text_edits.push(edit);
                    true
                } else {
                    false
                };
                if !inserted {
                    return file_open_error(&job.pane, &job.name, "session not found");
                }
                st.edit_monitors.insert(
                    edit_id.clone(),
                    Arc::new(Mutex::new(EditMonitor {
                        source_key: job.source_key.clone(),
                        session_id: job.session_id.clone(),
                        last_check: Some(Instant::now()),
                        checking: false,
                        observed_sig: Some((size, modified.clone())),
                        pending_event: None,
                        missing: false,
                        muted: false,
                    })),
                );
                FileOpenData {
                    kind: "text".into(),
                    session_id: job.session_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    local_path: if remote { String::new() } else { path },
                    content: first_page,
                    size,
                    modified,
                    remote,
                    edit_id,
                    page_count,
                    page_size: TEXT_PAGE_BYTES as u32,
                    ..Default::default()
                }
            }
            OpenJobPayload::External {
                local_path,
                remote_path,
                temp_dir,
                remote,
                size,
                modified,
            } => {
                let is_terminal = find_terminal(&st.sessions, &job.session_id).is_some();
                let is_files = find_files_mut(&mut st.sessions, &job.session_id).is_some();
                if !is_terminal && !is_files {
                    if !temp_dir.as_os_str().is_empty() {
                        let _ = std::fs::remove_dir_all(&temp_dir);
                    }
                    return file_open_error(&job.pane, &job.name, "session not found");
                }
                if !remote {
                    let existing = if is_terminal {
                        find_terminal(&st.sessions, &job.session_id).and_then(|term| {
                            term.core
                                .external_opens
                                .iter()
                                .find(|o| !o.remote && o.local_path == local_path)
                                .map(|o| o.id.clone())
                        })
                    } else {
                        find_files_mut(&mut st.sessions, &job.session_id).and_then(|fm| {
                            fm.external_opens
                                .iter()
                                .find(|o| !o.remote && o.local_path == local_path)
                                .map(|o| o.id.clone())
                        })
                    };
                    if let Some(open_id) = existing {
                        let _ = rsterm_platform::open::open_file(&local_path, job.with_chooser);
                        return FileOpenData {
                            kind: "external".into(),
                            session_id: job.session_id.clone(),
                            pane: job.pane.clone(),
                            name: job.name.clone(),
                            local_path: local_path.display().to_string(),
                            remote: false,
                            open_id,
                            ..Default::default()
                        };
                    }
                }
                if let Err(e) = rsterm_platform::open::open_file(&local_path, job.with_chooser) {
                    if !temp_dir.as_os_str().is_empty() {
                        let _ = std::fs::remove_dir_all(&temp_dir);
                    }
                    return file_open_error(&job.pane, &job.name, &e);
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let baseline = local_file_sig(&local_path).ok();
                let state = ExternalOpenState {
                    id: open_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    remote_path: if remote {
                        remote_path
                    } else {
                        local_path.display().to_string()
                    },
                    local_path: local_path.clone(),
                    temp_dir,
                    remote,
                    remote_size: size,
                    remote_modified: modified.clone(),
                    local_baseline: baseline,
                };
                if is_terminal {
                    if let Some(term) = find_terminal_mut(&mut st.sessions, &job.session_id) {
                        term.core.external_opens.push(state);
                    }
                } else if let Some(fm) = find_files_mut(&mut st.sessions, &job.session_id) {
                    fm.external_opens.push(state);
                }
                FileOpenData {
                    kind: "external".into(),
                    session_id: job.session_id.clone(),
                    pane: job.pane.clone(),
                    name: job.name.clone(),
                    local_path: local_path.display().to_string(),
                    content: String::new(),
                    size,
                    modified,
                    remote,
                    open_id,
                    edit_id: String::new(),
                    page_count: 0,
                    page_size: 0,
                    message: None,
                }
            }
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn cancel_file_open(&self, job_id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        if let Some(job) = st.file_open_jobs.remove(&job_id) {
            job.cancel.store(true, Ordering::Relaxed);
            if st.file_open_by_session.get(&job.session_id) == Some(&job_id) {
                st.file_open_by_session.remove(&job.session_id);
            }
            ok_result()
        } else {
            ok_result()
        }
    }

    /// Stop monitoring one open edit for external changes until it is closed.
    #[flutter_rust_bridge::frb(sync)]
    pub fn mute_text_edit_monitor(&self, session_id: String, edit_id: String) -> OpResult {
        let st = self.state.lock().unwrap();
        let Some(monitor) = st.edit_monitors.get(&edit_id) else {
            return err_result("text edit session not found");
        };
        let mut m = monitor.lock().unwrap();
        if m.session_id != session_id {
            return err_result("text edit session not found");
        }
        m.muted = true;
        m.pending_event = None;
        ok_result()
    }

    /// Reload an open text edit from its source file (after an external change).
    pub fn files_text_reload(&self, id: String, edit_id: String) -> FileOpenData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return file_open_error("", "", "text edit session not found");
        };
        let result = if handle.remote {
            let Some(client) = handle.client.as_ref() else {
                return file_open_error(&handle.pane, &handle.name, "no remote connection");
            };
            match remote_file_meta(client, &handle.path) {
                Ok((size, modified)) => {
                    if size > MAX_TEXT_FILE_BYTES {
                        return file_open_error(&handle.pane, &handle.name, "file is too large");
                    }
                    match read_remote_text(client, &handle.path, size) {
                        Ok(Some(content)) => Ok((content, size, modified)),
                        Ok(None) => Err("file is not valid text".to_string()),
                        Err(e) => Err(e),
                    }
                }
                Err(e) => Err(e),
            }
        } else {
            match local_file_meta(Path::new(&handle.path)) {
                Ok((size, modified)) => {
                    if size > MAX_TEXT_FILE_BYTES {
                        return file_open_error(&handle.pane, &handle.name, "file is too large");
                    }
                    match read_local_text(Path::new(&handle.path), size) {
                        Ok(Some(content)) => Ok((content, size, modified)),
                        Ok(None) => Err("file is not valid text".to_string()),
                        Err(e) => Err(e),
                    }
                }
                Err(e) => Err(e),
            }
        };
        let (content, size, modified) = match result {
            Ok(v) => v,
            Err(e) => return file_open_error(&handle.pane, &handle.name, &e),
        };
        let pages = split_text_pages(content);
        let first_page = pages.first().cloned().unwrap_or_default();
        let page_count = pages.len() as u32;
        {
            let mut inner = handle.inner.lock().unwrap();
            inner.pages = pages;
            inner.size = size;
            inner.modified = modified.clone();
        }
        let st = self.state.lock().unwrap();
        if let Some(monitor) = st.edit_monitors.get(&edit_id) {
            let mut m = monitor.lock().unwrap();
            m.observed_sig = Some((size, modified.clone()));
            m.pending_event = None;
            m.missing = false;
        }
        FileOpenData {
            kind: "text".into(),
            session_id: id.clone(),
            pane: handle.pane.clone(),
            name: handle.name.clone(),
            local_path: if handle.remote {
                String::new()
            } else {
                handle.path.clone()
            },
            content: first_page,
            size,
            modified,
            remote: handle.remote,
            edit_id,
            page_count,
            page_size: TEXT_PAGE_BYTES as u32,
            ..Default::default()
        }
    }

    // ───────────────────────── sidebar files ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files(&self, id: String) -> Option<SessionFilesData> {
        let st = self.state.lock().unwrap();
        let term = find_terminal(&st.sessions, &id)?;
        Some(SessionFilesData {
            cwd: term.core.files.effective_cwd().map(str::to_string),
            entries: term
                .core
                .files
                .entries()
                .iter()
                .map(file_entry_data)
                .collect(),
            error: term.core.files.error().map(str::to_string),
            loading: term.core.files.is_busy(),
            waiting_cwd: term.core.files.is_waiting_cwd(),
            storage_total: term.core.files.storage_usage().0,
            storage_avail: term.core.files.storage_usage().1,
        })
    }

    /// Open a file from a terminal session's sidebar file list.
    pub fn terminal_files_open(
        &self,
        id: String,
        name: String,
        with_chooser: bool,
    ) -> FileOpenData {
        let pane = "terminal".to_string();
        let source = {
            let st = self.state.lock().unwrap();
            let Some(term) = find_terminal(&st.sessions, &id) else {
                return file_open_error(&pane, &name, "session not found");
            };
            match resolve_terminal_file_source(term, &name) {
                Ok(source) => source,
                Err(e) => return file_open_error(&pane, &name, &e),
            }
        };
        if !with_chooser {
            match &source {
                FileSource::Local(path) => {
                    let meta = match std::fs::metadata(path) {
                        Ok(meta) => meta,
                        Err(e) => return file_open_error(&pane, &name, &e.to_string()),
                    };
                    if meta.is_dir() {
                        return file_open_error(&pane, &name, "Not a file");
                    }
                    if meta.len() <= MAX_TEXT_FILE_BYTES
                        && let Ok(Some(content)) = read_local_text(path, meta.len())
                    {
                        let (size, modified) =
                            local_file_meta(path).unwrap_or((meta.len(), String::new()));
                        match register_terminal_text_edit(
                            &self.state,
                            &id,
                            &name,
                            false,
                            path.display().to_string(),
                            None,
                            content,
                            size,
                            modified.clone(),
                        ) {
                            Ok((edit_id, page_count, first_page)) => {
                                return FileOpenData {
                                    kind: "text".into(),
                                    pane,
                                    name,
                                    local_path: path.display().to_string(),
                                    content: first_page,
                                    size,
                                    modified,
                                    remote: false,
                                    edit_id,
                                    page_count,
                                    page_size: TEXT_PAGE_BYTES as u32,
                                    ..Default::default()
                                };
                            }
                            Err(e) => return file_open_error(&pane, &name, &e),
                        }
                    }
                }
                FileSource::Remote(client, remote_path) => {
                    if let Ok((size, modified)) = remote_file_meta(client, remote_path)
                        && size <= MAX_TEXT_FILE_BYTES
                        && let Ok(Some(content)) = read_remote_text(client, remote_path, size)
                    {
                        match register_terminal_text_edit(
                            &self.state,
                            &id,
                            &name,
                            true,
                            remote_path.clone(),
                            Some(Arc::clone(client)),
                            content,
                            size,
                            modified.clone(),
                        ) {
                            Ok((edit_id, page_count, first_page)) => {
                                return FileOpenData {
                                    kind: "text".into(),
                                    pane,
                                    name,
                                    content: first_page,
                                    size,
                                    modified,
                                    remote: true,
                                    edit_id,
                                    page_count,
                                    page_size: TEXT_PAGE_BYTES as u32,
                                    ..Default::default()
                                };
                            }
                            Err(e) => return file_open_error(&pane, &name, &e),
                        }
                    }
                }
            }
        }

        match source {
            FileSource::Local(path) => {
                if let Err(e) = rsterm_platform::open::open_file(&path, with_chooser) {
                    return file_open_error(&pane, &name, &e);
                }
                let existing = {
                    let st = self.state.lock().unwrap();
                    st.sessions.iter().find_map(|s| match s {
                        SessionEntry::Terminal(term) if term.core.id == id => term
                            .core
                            .external_opens
                            .iter()
                            .find(|o| !o.remote && o.local_path == path)
                            .map(|o| o.id.clone()),
                        _ => None,
                    })
                };
                if let Some(open_id) = existing {
                    return FileOpenData {
                        kind: "external".into(),
                        pane,
                        name,
                        local_path: path.display().to_string(),
                        remote: false,
                        open_id,
                        edit_id: String::new(),
                        page_count: 0,
                        page_size: 0,
                        ..Default::default()
                    };
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let baseline = local_file_sig(&path).ok();
                let mut st = self.state.lock().unwrap();
                if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
                    term.core.external_opens.push(ExternalOpenState {
                        id: open_id.clone(),
                        pane: pane.clone(),
                        name: name.clone(),
                        remote_path: path.display().to_string(),
                        local_path: path.clone(),
                        temp_dir: PathBuf::new(),
                        remote: false,
                        remote_size: 0,
                        remote_modified: String::new(),
                        local_baseline: baseline,
                    });
                }
                FileOpenData {
                    kind: "external".into(),
                    session_id: id.clone(),
                    pane,
                    name,
                    local_path: path.display().to_string(),
                    content: String::new(),
                    size: 0,
                    modified: String::new(),
                    remote: false,
                    open_id,
                    edit_id: String::new(),
                    page_count: 0,
                    page_size: 0,
                    message: None,
                }
            }
            FileSource::Remote(client, remote_path) => {
                let existing = {
                    let st = self.state.lock().unwrap();
                    st.sessions.iter().find_map(|s| match s {
                        SessionEntry::Terminal(term) if term.core.id == id => term
                            .core
                            .external_opens
                            .iter()
                            .find(|o| o.remote && o.pane == pane && o.name == name)
                            .cloned(),
                        _ => None,
                    })
                };
                if let Some(open) = existing {
                    if open.local_path.exists() {
                        if let Err(e) =
                            rsterm_platform::open::open_file(&open.local_path, with_chooser)
                        {
                            return file_open_error(&pane, &name, &e);
                        }
                        return FileOpenData {
                            kind: "external".into(),
                            pane,
                            name,
                            local_path: open.local_path.display().to_string(),
                            remote: true,
                            open_id: open.id,
                            edit_id: String::new(),
                            page_count: 0,
                            page_size: 0,
                            ..Default::default()
                        };
                    }
                    let mut st = self.state.lock().unwrap();
                    if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
                        term.core.external_opens.retain(|o| o.id != open.id);
                    }
                }
                let temp_dir =
                    std::env::temp_dir().join(format!("rsterm-open-{}", uuid::Uuid::new_v4()));
                if let Err(e) = std::fs::create_dir_all(&temp_dir) {
                    return file_open_error(&pane, &name, &e.to_string());
                }
                let base = name.rsplit(['/', '\\']).next().unwrap_or(&name);
                let local_path = temp_dir.join(base);
                if let Err(e) = client.download(&remote_path, &local_path) {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, &e);
                }
                let (remote_size, remote_modified) =
                    remote_file_meta(&client, &remote_path).unwrap_or((0, String::new()));
                let local_baseline = local_file_sig(&local_path).ok();
                if let Err(e) = rsterm_platform::open::open_file(&local_path, with_chooser) {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, &e);
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let mut st = self.state.lock().unwrap();
                let Some(term) = find_terminal_mut(&mut st.sessions, &id) else {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, "session not found");
                };
                term.core.external_opens.push(ExternalOpenState {
                    id: open_id.clone(),
                    pane: pane.clone(),
                    name: name.clone(),
                    remote_path: remote_path.clone(),
                    local_path: local_path.clone(),
                    temp_dir,
                    remote: true,
                    remote_size,
                    remote_modified: remote_modified.clone(),
                    local_baseline,
                });
                FileOpenData {
                    kind: "external".into(),
                    session_id: id.clone(),
                    pane,
                    name,
                    local_path: local_path.display().to_string(),
                    content: String::new(),
                    size: remote_size,
                    modified: remote_modified,
                    remote: true,
                    open_id,
                    edit_id: String::new(),
                    page_count: 0,
                    page_size: 0,
                    message: None,
                }
            }
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files_enter(&self, id: String, name: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(term) = find_terminal_mut(&mut st.sessions, &id) else {
            return err_result("session not found");
        };
        let conn_type = term.core.conn_type;
        term.core.files.enter_dir(conn_type, &name);
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files_up(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(term) = find_terminal_mut(&mut st.sessions, &id) else {
            return err_result("session not found");
        };
        let conn_type = term.core.conn_type;
        term.core.files.go_up(conn_type);
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files_info(&self, id: String, name: String) -> Option<EntryInfoData> {
        let st = self.state.lock().unwrap();
        let term = find_terminal(&st.sessions, &id)?;
        let source = resolve_terminal_file_source(term, &name).ok()?;
        let info = match source {
            FileSource::Local(path) => entry_info::local_entry_info(&path).ok()?,
            FileSource::Remote(client, remote_path) => client.entry_info(&remote_path).ok()?,
        };
        Some(entry_info_data(info))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files_set_permissions(&self, id: String, name: String, mode: u32) -> OpResult {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(term) = find_terminal(&st.sessions, &id) else {
                return err_result("session not found");
            };
            match resolve_terminal_file_source(term, &name) {
                Ok(source) => source,
                Err(e) => return err_result(e),
            }
        };
        let result = match &source {
            FileSource::Local(path) => entry_info::local_set_permissions(path, mode),
            FileSource::Remote(client, remote_path) => {
                client.set_metadata(remote_path, Some(mode), None, None)
            }
        };
        match result {
            Ok(()) => {
                self.refresh_terminal_files(&id);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    /// Compute a directory's recursive size on a worker thread so large
    /// folders do not block the properties dialog or engine lock.
    pub fn terminal_files_dir_size(&self, id: String, name: String) -> u64 {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(term) = find_terminal(&st.sessions, &id) else {
                return 0;
            };
            match resolve_terminal_file_source(term, &name) {
                Ok(source) => source,
                Err(_) => return 0,
            }
        };
        match source {
            FileSource::Local(path) => entry_info::dir_size(&path),
            FileSource::Remote(client, remote_path) => client.path_bytes(&remote_path).unwrap_or(0),
        }
    }

    /// Materialize terminal sidebar entries as local paths for dragging out.
    pub fn terminal_files_prepare_drag(&self, id: String, names: Vec<String>) -> FileDragData {
        let info = {
            let st = self.state.lock().unwrap();
            let Some(term) = find_terminal(&st.sessions, &id) else {
                return FileDragData {
                    error: Some("session not found".into()),
                    ..Default::default()
                };
            };
            let cwd = term.core.files.effective_cwd().map(str::to_string);
            (term.core.conn_type, cwd, term.core.session_sftp.clone())
        };
        let (conn_type, cwd, sftp) = info;
        let Some(cwd) = cwd else {
            return FileDragData {
                error: Some("current directory not ready".into()),
                ..Default::default()
            };
        };
        match conn_type {
            ConnectionType::Local => FileDragData {
                paths: names
                    .iter()
                    .map(|name| {
                        local_fs::join_path(Path::new(&cwd), name)
                            .to_string_lossy()
                            .into_owned()
                    })
                    .collect(),
                temp_dir: None,
                error: None,
            },
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return FileDragData {
                        error: Some("SFTP not connected".into()),
                        ..Default::default()
                    };
                };
                let temp_dir =
                    std::env::temp_dir().join(format!("rsterm-drag-{}", uuid::Uuid::new_v4()));
                if let Err(e) = std::fs::create_dir_all(&temp_dir) {
                    return FileDragData {
                        error: Some(e.to_string()),
                        ..Default::default()
                    };
                }
                let mut paths = Vec::new();
                for name in &names {
                    let remote_path = join_remote(&cwd, name);
                    let local_path = temp_dir.join(name);
                    if let Err(e) = client.download(&remote_path, &local_path) {
                        let _ = std::fs::remove_dir_all(&temp_dir);
                        return FileDragData {
                            error: Some(e),
                            ..Default::default()
                        };
                    }
                    paths.push(local_path.to_string_lossy().into_owned());
                }
                FileDragData {
                    paths,
                    temp_dir: Some(temp_dir.to_string_lossy().into_owned()),
                    error: None,
                }
            }
            _ => FileDragData {
                error: Some("this session has no filesystem".into()),
                ..Default::default()
            },
        }
    }

    /// Copy or move external/OS-dropped paths into a terminal sidebar folder.
    pub fn terminal_files_import_external(
        &self,
        id: String,
        dest_dir: String,
        paths: Vec<String>,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        if paths.is_empty() {
            return err_result("No files to import");
        }
        let info = {
            let st = self.state.lock().unwrap();
            let Some(term) = find_terminal(&st.sessions, &id) else {
                return err_result("session not found");
            };
            let cwd = term.core.files.effective_cwd().map(str::to_string);
            (term.core.conn_type, cwd, term.core.session_sftp.clone())
        };
        let (conn_type, cwd, sftp) = info;
        let Some(cwd) = cwd else {
            return err_result("current directory not ready");
        };
        let dest_dir = if dest_dir.trim().is_empty() {
            cwd
        } else {
            dest_dir.trim().to_string()
        };
        let mut errors = Vec::new();
        match conn_type {
            ConnectionType::Local => {
                let dir = Path::new(&dest_dir);
                if let Err(e) = std::fs::create_dir_all(dir) {
                    return err_result(e.to_string());
                }
                for src in &paths {
                    let src = PathBuf::from(src);
                    if !src.exists() {
                        continue;
                    }
                    match local_drop_destination(dir, &src, &conflict) {
                        Ok(Some(dest)) => {
                            let result = if src.is_dir() {
                                copy_local_dir_recursive(&src, &dest)
                            } else {
                                std::fs::copy(&src, &dest)
                                    .map(|_| ())
                                    .map_err(|e| e.to_string())
                            };
                            match result {
                                Ok(()) => {
                                    if cut {
                                        let _ = local_fs::remove_path(&src);
                                    }
                                }
                                Err(e) => errors.push(e),
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return err_result("SFTP not connected");
                };
                for src in &paths {
                    let src_path = PathBuf::from(src);
                    if !src_path.exists() {
                        continue;
                    }
                    let name = src_path
                        .file_name()
                        .map(|n| n.to_string_lossy().into_owned())
                        .unwrap_or_else(|| "dropped".into());
                    match remote_drop_destination(&client, &dest_dir, &name, &conflict) {
                        Ok(Some(remote)) => {
                            if let Err(e) = client.upload(&src_path, &remote) {
                                errors.push(e);
                            } else if cut {
                                let _ = local_fs::remove_path(&src_path);
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            _ => return err_result("this session has no filesystem"),
        }
        self.refresh_terminal_files(&id);
        if errors.is_empty() {
            ok_result()
        } else {
            err_result(errors.join("; "))
        }
    }

    /// Copy or move entries inside the same terminal sidebar (drag to folder).
    pub fn terminal_files_move_copy(
        &self,
        id: String,
        names: Vec<String>,
        dest_dir: String,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        if names.is_empty() {
            return ok_result();
        }
        let info = {
            let st = self.state.lock().unwrap();
            let Some(term) = find_terminal(&st.sessions, &id) else {
                return err_result("session not found");
            };
            let cwd = term.core.files.effective_cwd().map(str::to_string);
            (term.core.conn_type, cwd, term.core.session_sftp.clone())
        };
        let (conn_type, cwd, sftp) = info;
        let Some(cwd) = cwd else {
            return err_result("current directory not ready");
        };
        let dest_dir = if dest_dir.trim().is_empty() {
            cwd.clone()
        } else {
            dest_dir.trim().to_string()
        };
        let mut errors = Vec::new();
        match conn_type {
            ConnectionType::Local => {
                let cwd_path = PathBuf::from(&cwd);
                let dest_root = PathBuf::from(&dest_dir);
                if let Err(e) = std::fs::create_dir_all(&dest_root) {
                    return err_result(e.to_string());
                }
                for name in &names {
                    let src = local_fs::join_path(&cwd_path, name);
                    if !src.exists() {
                        continue;
                    }
                    if src.parent() == Some(dest_root.as_path()) {
                        continue;
                    }
                    match local_drop_destination(&dest_root, &src, &conflict) {
                        Ok(Some(dest)) => {
                            if src.is_dir() && dest.starts_with(&src) {
                                continue;
                            }
                            let result = if cut {
                                local_fs::move_path(&src, &dest)
                            } else if src.is_dir() {
                                copy_local_dir_recursive(&src, &dest)
                            } else {
                                std::fs::copy(&src, &dest)
                                    .map(|_| ())
                                    .map_err(|e| e.to_string())
                            };
                            if let Err(e) = result {
                                errors.push(e);
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return err_result("SFTP not connected");
                };
                for name in &names {
                    let src = join_remote(&cwd, name);
                    let src_parent = Path::new(&src)
                        .parent()
                        .map(|p| p.to_string_lossy().into_owned())
                        .unwrap_or_else(|| "/".into());
                    if src_parent == dest_dir {
                        continue;
                    }
                    match remote_drop_destination(&client, &dest_dir, name, &conflict) {
                        Ok(Some(dest)) => {
                            let result = if cut {
                                client.rename(&src, &dest)
                            } else {
                                let temp_dir = std::env::temp_dir()
                                    .join(format!("rsterm-copy-{}", uuid::Uuid::new_v4()));
                                let local_copy = temp_dir.join(name);
                                let result = if let Err(e) = std::fs::create_dir_all(&temp_dir) {
                                    Err(e.to_string())
                                } else if let Err(e) = client.download(&src, &local_copy) {
                                    Err(e)
                                } else {
                                    client.upload(&local_copy, &dest)
                                };
                                let _ = std::fs::remove_dir_all(&temp_dir);
                                result
                            };
                            if let Err(e) = result {
                                errors.push(e);
                            }
                        }
                        Ok(None) => {}
                        Err(e) => errors.push(e),
                    }
                }
            }
            _ => return err_result("this session has no filesystem"),
        }
        self.refresh_terminal_files(&id);
        if errors.is_empty() {
            ok_result()
        } else {
            err_result(errors.join("; "))
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn terminal_files_set_owner(
        &self,
        id: String,
        name: String,
        owner: String,
        group: String,
    ) -> OpResult {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(term) = find_terminal(&st.sessions, &id) else {
                return err_result("session not found");
            };
            match resolve_terminal_file_source(term, &name) {
                Ok(source) => source,
                Err(e) => return err_result(e),
            }
        };
        let owner = Some(owner).filter(|v| !v.trim().is_empty());
        let group = Some(group).filter(|v| !v.trim().is_empty());
        let result = match &source {
            FileSource::Local(path) => {
                entry_info::local_set_owner(path, owner.as_deref(), group.as_deref())
            }
            FileSource::Remote(client, remote_path) => {
                client.set_metadata(remote_path, None, owner, group)
            }
        };
        match result {
            Ok(()) => {
                self.refresh_terminal_files(&id);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    // ───────────────────────── file managers ─────────────────────────

    pub fn open_file_manager(
        &self,
        connection_id: Option<String>,
        initial_path: Option<String>,
    ) -> OpResult {
        let (config, user, ssh_key) = {
            let st = self.state.lock().unwrap();
            if let Some(id) = connection_id {
                let Some(config) = st.connections.iter().find(|c| c.id == id).cloned() else {
                    return err_result("connection not found");
                };
                let user = config
                    .auth_user_id
                    .as_ref()
                    .and_then(|uid| st.users.iter().find(|u| u.id == *uid).cloned());
                let ssh_key = user
                    .as_ref()
                    .and_then(|u| u.ssh_key_id.as_ref())
                    .and_then(|key_id| st.ssh_keys.iter().find(|k| k.id == *key_id).cloned());
                (Some(config), user, ssh_key)
            } else {
                (None, None, None)
            }
        };

        let mut fm = match config {
            Some(config) if config.conn_type == ConnectionType::Ssh => {
                let host = config.ssh_host.clone().unwrap_or_default();
                let port = config.ssh_port.unwrap_or(22);
                let auth = connect_params::ssh_auth(&config, user.as_ref(), ssh_key.as_ref());
                match FileManagerSession::open_ssh(&host, port, auth, config.id.clone()) {
                    Ok(fm) => fm,
                    Err(e) => return err_result(e),
                }
            }
            Some(config) if config.conn_type == ConnectionType::Local => {
                let mut fm = FileManagerSession::open_local();
                if let Some(dir) = config
                    .working_dir
                    .as_ref()
                    .filter(|d| Path::new(d).is_dir())
                {
                    let p = PathBuf::from(dir);
                    if let Some(left) = fm.left_local.as_mut() {
                        left.cwd = p.clone();
                        left.loading = true;
                    }
                    fm.right.cwd = p;
                    fm.right.loading = true;
                }
                fm
            }
            Some(_) => return err_result("this connection type has no filesystem"),
            None => FileManagerSession::open_local(),
        };

        if let Some(path) = initial_path
            .as_deref()
            .map(str::trim)
            .filter(|p| !p.is_empty())
        {
            if let Some(remote) = fm.remote.as_mut() {
                remote.cwd = path.to_string();
                remote.path_edit = path.to_string();
                remote.needs_home = false;
                remote.loading = true;
            } else if Path::new(path).is_dir() {
                let dir = PathBuf::from(path);
                if let Some(left) = fm.left_local.as_mut() {
                    left.cwd = dir.clone();
                    left.path_edit = path.to_string();
                    left.loading = true;
                }
                fm.right.cwd = dir;
                fm.right.path_edit = path.to_string();
                fm.right.loading = true;
            }
        }

        let show_hidden = self.state.lock().unwrap().prefs.file_manager.show_hidden;
        if let Some(remote) = fm.remote.as_mut() {
            remote.show_hidden = show_hidden;
        }
        if let Some(left) = fm.left_local.as_mut() {
            left.show_hidden = show_hidden;
        }
        fm.right.show_hidden = show_hidden;
        let id = fm.id.clone();
        let mut st = self.state.lock().unwrap();
        st.sessions.push(SessionEntry::Files(Box::new(fm)));
        st.focused = Some(id.clone());
        st.sessions_dirty = true;
        OpResult {
            ok: true,
            message: None,
            id: Some(id),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_frame(&self, id: String) -> Option<FileManagerFrame> {
        let st = self.state.lock().unwrap();
        let fm = st.sessions.iter().find_map(|s| match s {
            SessionEntry::Files(f) if f.id == id => Some(f),
            _ => None,
        })?;
        Some(build_file_frame(fm))
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_revision(&self, id: String) -> u64 {
        let st = self.state.lock().unwrap();
        st.sessions
            .iter()
            .find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(f.revision),
                _ => None,
            })
            .unwrap_or(0)
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_navigate(&self, id: String, pane: String, path: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                let Some(remote) = fm.remote.as_mut() else {
                    return err_result("no remote pane");
                };
                remote.cwd = path;
                remote.sync_path_edit_from_cwd();
                remote.loading = true;
            }
            Some(FileActivePane::LeftLocal) => {
                let Some(left) = fm.left_local.as_mut() else {
                    return err_result("no left pane");
                };
                left.cwd = PathBuf::from(path);
                left.sync_path_edit_from_cwd();
                left.loading = true;
            }
            Some(FileActivePane::Right) => {
                fm.right.cwd = PathBuf::from(path);
                fm.right.sync_path_edit_from_cwd();
                fm.right.loading = true;
            }
            None => return err_result("unknown pane"),
        }
        refresh_file_panes(fm);
        st.sessions_dirty = true;
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_refresh(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        if let Some(remote) = fm.remote.as_mut() {
            remote.loading = true;
        }
        if let Some(left) = fm.left_local.as_mut() {
            left.loading = true;
        }
        fm.right.loading = true;
        refresh_file_panes(fm);
        ok_result()
    }

    /// Suggestions for the active path bar. Returns full paths (directories
    /// get a trailing separator) capped at 20 entries.
    pub fn files_autocomplete(&self, id: String, pane: String, input: String) -> Vec<String> {
        let st = self.state.lock().unwrap();
        let Some(fm) = st.sessions.iter().find_map(|s| match s {
            SessionEntry::Files(f) if f.id == id => Some(f),
            _ => None,
        }) else {
            return Vec::new();
        };
        let (cwd, remote, client) = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => match fm.remote.as_ref() {
                Some(r) => (r.cwd.clone(), true, Some(r.client.clone())),
                None => return Vec::new(),
            },
            Some(FileActivePane::LeftLocal) => match fm.left_local.as_ref() {
                Some(p) => (p.cwd.display().to_string(), false, None),
                None => return Vec::new(),
            },
            Some(FileActivePane::Right) => (fm.right.cwd.display().to_string(), false, None),
            None => return Vec::new(),
        };
        let (parent, prefix) = split_path_input(&input, &cwd, remote);
        let entries = if remote {
            client
                .and_then(|c| c.list_dir(&parent).ok())
                .unwrap_or_default()
        } else {
            local_fs::list_dir(Path::new(&parent)).unwrap_or_default()
        };
        let mut out: Vec<(bool, String)> = entries
            .into_iter()
            .filter(|e| {
                prefix.is_empty() || e.name.to_lowercase().starts_with(&prefix.to_lowercase())
            })
            .map(|e| {
                let path = if remote {
                    join_remote(&parent, &e.name)
                } else {
                    local_fs::join_path(Path::new(&parent), &e.name)
                        .display()
                        .to_string()
                };
                let suffix = if e.is_dir {
                    if remote {
                        "/"
                    } else {
                        std::path::MAIN_SEPARATOR_STR
                    }
                } else {
                    ""
                };
                (!e.is_dir, format!("{path}{suffix}"))
            })
            .collect();
        out.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        out.into_iter().take(20).map(|(_, p)| p).collect()
    }

    /// Recursive name search under the pane cwd. Local walks the filesystem;
    /// remote walks SFTP with a bounded depth/result cap.
    pub fn files_search(
        &self,
        id: String,
        pane: String,
        query: String,
        regex: bool,
        case_sensitive: bool,
        show_hidden: bool,
        recursive: bool,
    ) -> Vec<FileSearchResultData> {
        let filter = rsterm_session_core::ListingFilter {
            query: query.clone(),
            case_sensitive,
            regex,
            show_hidden,
        };
        if query.trim().is_empty() {
            return Vec::new();
        }
        enum SearchSource {
            Remote(Arc<SftpClient>, String),
            Local(PathBuf),
            None,
        }
        let (source, cancel) = {
            let mut st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter_mut().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(f),
                _ => None,
            }) else {
                return Vec::new();
            };
            fm.search_cancel
                .store(false, std::sync::atomic::Ordering::Relaxed);
            let cancel = Arc::clone(&fm.search_cancel);
            let source = match pane_kind(&pane) {
                Some(FileActivePane::Remote) => match fm.remote.as_ref() {
                    Some(remote) => {
                        SearchSource::Remote(Arc::clone(&remote.client), remote.cwd.clone())
                    }
                    None => SearchSource::None,
                },
                Some(FileActivePane::LeftLocal) => match fm.left_local.as_ref() {
                    Some(left) => SearchSource::Local(left.cwd.clone()),
                    None => SearchSource::None,
                },
                Some(FileActivePane::Right) => SearchSource::Local(fm.right.cwd.clone()),
                None => SearchSource::None,
            };
            (source, cancel)
        };
        let mut out = Vec::new();
        match source {
            SearchSource::Remote(client, cwd) => {
                walk_remote_search(
                    &client, &cwd, &cwd, &filter, recursive, &cancel, &mut out, 0,
                );
            }
            SearchSource::Local(cwd) => {
                walk_local_search(&cwd, &cwd, &filter, recursive, &cancel, &mut out, 0);
            }
            SearchSource::None => {}
        }
        out.truncate(2000);
        out
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_search_cancel(&self, id: String) -> OpResult {
        let st = self.state.lock().unwrap();
        let Some(fm) = st.sessions.iter().find_map(|s| match s {
            SessionEntry::Files(f) if f.id == id => Some(f),
            _ => None,
        }) else {
            return err_result("file session not found");
        };
        fm.search_cancel
            .store(true, std::sync::atomic::Ordering::Relaxed);
        ok_result()
    }

    /// List direct children of a folder inside the pane. Used by the inline
    /// folder tree in the Flutter file manager.
    pub fn files_list_children(
        &self,
        id: String,
        pane: String,
        path: String,
    ) -> Vec<FileEntryData> {
        enum PaneSource {
            Remote(Arc<SftpClient>),
            Local,
        }
        let (source, sort_key, sort_asc, filter) = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(f),
                _ => None,
            }) else {
                return Vec::new();
            };
            let cfg = match pane_kind(&pane) {
                Some(FileActivePane::Remote) => fm.remote.as_ref().map(|r| {
                    (
                        PaneSource::Remote(Arc::clone(&r.client)),
                        r.sort_key,
                        r.sort_asc,
                        r.filter_case_sensitive,
                        r.filter_regex,
                        r.filter.clone(),
                        r.show_hidden,
                    )
                }),
                Some(FileActivePane::LeftLocal) => fm.left_local.as_ref().map(|p| {
                    (
                        PaneSource::Local,
                        p.sort_key,
                        p.sort_asc,
                        p.filter_case_sensitive,
                        p.filter_regex,
                        p.filter.clone(),
                        p.show_hidden,
                    )
                }),
                Some(FileActivePane::Right) => Some((
                    PaneSource::Local,
                    fm.right.sort_key,
                    fm.right.sort_asc,
                    fm.right.filter_case_sensitive,
                    fm.right.filter_regex,
                    fm.right.filter.clone(),
                    fm.right.show_hidden,
                )),
                None => None,
            };
            let Some((source, sort_key, sort_asc, case_sensitive, regex, query, hidden)) = cfg
            else {
                return Vec::new();
            };
            (
                source,
                sort_key,
                sort_asc,
                rsterm_session_core::ListingFilter {
                    query,
                    case_sensitive,
                    regex,
                    show_hidden: hidden,
                },
            )
        };
        let entries = match source {
            PaneSource::Remote(client) => client.list_dir(&path).unwrap_or_default(),
            PaneSource::Local => local_fs::list_dir(Path::new(&path)).unwrap_or_default(),
        };
        let visible: Vec<_> = entries
            .into_iter()
            .filter(|e| filter.show_hidden || !e.name.starts_with('.'))
            .collect();
        let filtered: Vec<_> = visible
            .into_iter()
            .filter(|e| {
                let base = e.name.rsplit(['/', '\\']).next().unwrap_or(e.name.as_str());
                rsterm_session_core::name_matches(base, &filter)
            })
            .collect();
        let mut filtered_entries = filtered;
        rsterm_session_core::sort_entries(&mut filtered_entries, sort_key, sort_asc);
        filtered_entries.iter().map(file_entry_data).collect()
    }

    /// Return names from `names` that already exist under `dest_dir`.
    pub fn files_check_conflicts(
        &self,
        id: String,
        target_pane: String,
        dest_dir: String,
        names: Vec<String>,
    ) -> Vec<String> {
        enum DestSource {
            Remote(Arc<SftpClient>),
            Local,
            None,
        }
        let source = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(f),
                _ => None,
            }) else {
                return Vec::new();
            };
            match pane_kind(&target_pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| DestSource::Remote(Arc::clone(&r.client)))
                    .unwrap_or(DestSource::None),
                Some(FileActivePane::LeftLocal) => {
                    if fm.left_local.is_some() {
                        DestSource::Local
                    } else {
                        DestSource::None
                    }
                }
                Some(FileActivePane::Right) => DestSource::Local,
                None => DestSource::None,
            }
        };
        match source {
            DestSource::Remote(client) => names
                .into_iter()
                .filter(|name| client.entry_info(&join_remote(&dest_dir, name)).is_ok())
                .collect(),
            DestSource::Local => {
                let dir = PathBuf::from(&dest_dir);
                names
                    .into_iter()
                    .filter(|name| dir.join(name).exists())
                    .collect()
            }
            DestSource::None => Vec::new(),
        }
    }

    /// Conflict names for the current internal clipboard paste.
    pub fn files_check_clipboard_conflicts(
        &self,
        id: String,
        target_pane: String,
        dest_dir: String,
    ) -> Vec<String> {
        enum ConflictDest {
            Remote(Arc<SftpClient>),
            Local,
            None,
        }
        let (names, source) = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(f),
                _ => None,
            }) else {
                return Vec::new();
            };
            let names: Vec<String> = fm
                .clipboard
                .as_ref()
                .map(|c| {
                    c.paths
                        .iter()
                        .filter_map(|p| {
                            Path::new(p)
                                .file_name()
                                .map(|n| n.to_string_lossy().into_owned())
                        })
                        .collect()
                })
                .unwrap_or_default();
            let source = match pane_kind(&target_pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| ConflictDest::Remote(Arc::clone(&r.client)))
                    .unwrap_or(ConflictDest::None),
                Some(FileActivePane::LeftLocal) => {
                    if fm.left_local.is_some() {
                        ConflictDest::Local
                    } else {
                        ConflictDest::None
                    }
                }
                Some(FileActivePane::Right) => ConflictDest::Local,
                None => ConflictDest::None,
            };
            (names, source)
        };
        match source {
            ConflictDest::Remote(client) => names
                .into_iter()
                .filter(|name| client.entry_info(&join_remote(&dest_dir, name)).is_ok())
                .collect(),
            ConflictDest::Local => {
                let dir = PathBuf::from(&dest_dir);
                names
                    .into_iter()
                    .filter(|name| dir.join(name).exists())
                    .collect()
            }
            ConflictDest::None => Vec::new(),
        }
    }

    /// Import local filesystem paths dropped from another application into a
    /// local or remote pane. Runs through the normal transfer queue.
    pub fn files_import_external(
        &self,
        id: String,
        pane: String,
        dest_dir: String,
        paths: Vec<String>,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        if paths.is_empty() {
            return err_result("No files to import");
        }
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let clip = FileClipboard {
            mode: if cut {
                FileClipboardMode::Cut
            } else {
                FileClipboardMode::Copy
            },
            from_remote: false,
            paths,
        };
        let remote_client = fm.remote.as_ref().map(|r| Arc::clone(&r.client));
        let policy = ConflictPolicy::parse(&conflict);
        match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                fm.transfer.start_paste(
                    PasteTarget::Remote,
                    clip,
                    None,
                    Some(dest_dir),
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::LeftLocal) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalLeft,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::Right) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalRight,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            None => return err_result("unknown target pane"),
        }
        ok_result()
    }

    /// Materialize pane entries as local paths for dragging out of the app.
    /// Local entries are returned directly; remote entries are downloaded to a
    /// temporary directory whose path is returned for cleanup after the drag.
    pub fn files_prepare_drag(&self, id: String, pane: String, names: Vec<String>) -> FileDragData {
        enum DragSource {
            Remote(Arc<SftpClient>, String),
            Local(PathBuf),
            None,
        }
        let source = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(f),
                _ => None,
            }) else {
                return FileDragData {
                    error: Some("file session not found".into()),
                    ..Default::default()
                };
            };
            match pane_kind(&pane) {
                Some(FileActivePane::Remote) => fm
                    .remote
                    .as_ref()
                    .map(|r| DragSource::Remote(Arc::clone(&r.client), r.cwd.clone()))
                    .unwrap_or(DragSource::None),
                Some(FileActivePane::LeftLocal) => fm
                    .left_local
                    .as_ref()
                    .map(|p| DragSource::Local(p.cwd.clone()))
                    .unwrap_or(DragSource::None),
                Some(FileActivePane::Right) => DragSource::Local(fm.right.cwd.clone()),
                None => DragSource::None,
            }
        };
        match source {
            DragSource::Local(cwd) => {
                let paths = names
                    .iter()
                    .map(|name| {
                        local_fs::join_path(&cwd, name)
                            .to_string_lossy()
                            .into_owned()
                    })
                    .collect();
                FileDragData {
                    paths,
                    temp_dir: None,
                    error: None,
                }
            }
            DragSource::Remote(client, cwd) => {
                let temp_dir =
                    std::env::temp_dir().join(format!("rsterm-drag-{}", uuid::Uuid::new_v4()));
                if let Err(e) = std::fs::create_dir_all(&temp_dir) {
                    return FileDragData {
                        error: Some(e.to_string()),
                        ..Default::default()
                    };
                }
                let mut paths = Vec::new();
                for name in &names {
                    let remote_path = join_remote(&cwd, name);
                    let local_path = temp_dir.join(name);
                    let label = format!("Preparing {name}");
                    if let Err(e) =
                        client.download_with_progress(&remote_path, &local_path, None, &label)
                    {
                        let _ = std::fs::remove_dir_all(&temp_dir);
                        return FileDragData {
                            error: Some(e),
                            ..Default::default()
                        };
                    }
                    paths.push(local_path.to_string_lossy().into_owned());
                }
                FileDragData {
                    paths,
                    temp_dir: Some(temp_dir.to_string_lossy().into_owned()),
                    error: None,
                }
            }
            DragSource::None => FileDragData {
                error: Some("pane not found".into()),
                ..Default::default()
            },
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_cleanup_temp_dir(&self, dir: String) -> OpResult {
        let path = PathBuf::from(&dir);
        let temp_root = std::env::temp_dir();
        let canonical_root = temp_root.canonicalize().unwrap_or(temp_root);
        let canonical = match path.canonicalize() {
            Ok(p) => p,
            Err(_) => return ok_result(),
        };
        let name = canonical
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or_default();
        if canonical.parent() != Some(canonical_root.as_path()) || !name.starts_with("rsterm-drag-")
        {
            return err_result("refusing to remove non-drag temporary directory");
        }
        match std::fs::remove_dir_all(&canonical) {
            Ok(()) => ok_result(),
            Err(e) => err_result(e.to_string()),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_set_options(
        &self,
        id: String,
        pane: String,
        sort_key: String,
        sort_asc: bool,
        show_hidden: bool,
        filter: String,
    ) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let key = match sort_key.as_str() {
            "size" => rsterm_session_core::FileSortKey::Size,
            "modified" => rsterm_session_core::FileSortKey::Modified,
            _ => rsterm_session_core::FileSortKey::Name,
        };
        match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                if let Some(remote) = fm.remote.as_mut() {
                    remote.sort_key = key;
                    remote.sort_asc = sort_asc;
                    remote.show_hidden = show_hidden;
                    remote.filter = filter;
                    remote.recompute();
                }
            }
            Some(FileActivePane::LeftLocal) => {
                if let Some(left) = fm.left_local.as_mut() {
                    left.sort_key = key;
                    left.sort_asc = sort_asc;
                    left.show_hidden = show_hidden;
                    left.filter = filter;
                    left.recompute();
                }
            }
            Some(FileActivePane::Right) => {
                fm.right.sort_key = key;
                fm.right.sort_asc = sort_asc;
                fm.right.show_hidden = show_hidden;
                fm.right.filter = filter;
                fm.right.recompute();
            }
            None => return err_result("unknown pane"),
        }
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_create_dir(&self, id: String, pane: String, name: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let result = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => fm
                .remote
                .as_ref()
                .ok_or_else(|| "no remote pane".to_string())
                .and_then(|r| r.client.mkdir(&join_remote(&r.cwd, &name))),
            Some(FileActivePane::LeftLocal) => fm
                .left_local
                .as_ref()
                .ok_or_else(|| "no left pane".to_string())
                .and_then(|p| local_fs::mkdir(&local_fs::join_path(&p.cwd, &name))),
            Some(FileActivePane::Right) => {
                local_fs::mkdir(&local_fs::join_path(&fm.right.cwd, &name))
            }
            None => Err("unknown pane".to_string()),
        };
        match result {
            Ok(()) => {
                mark_pane_loading(fm, &pane);
                refresh_file_panes(fm);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_rename(
        &self,
        id: String,
        pane: String,
        old_name: String,
        new_name: String,
    ) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let trimmed = new_name.trim();
        if trimmed.is_empty()
            || trimmed.starts_with('/')
            || trimmed.starts_with('\\')
            || trimmed
                .split(['/', '\\'])
                .any(|part| part == "." || part == "..")
        {
            return err_result("Invalid name");
        }
        let result = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => fm
                .remote
                .as_ref()
                .ok_or_else(|| "no remote pane".to_string())
                .and_then(|r| {
                    r.client.rename(
                        &join_remote(&r.cwd, &old_name),
                        &join_remote(&r.cwd, trimmed),
                    )
                }),
            Some(FileActivePane::LeftLocal) => fm
                .left_local
                .as_ref()
                .ok_or_else(|| "no left pane".to_string())
                .and_then(|p| {
                    let src = local_fs::join_path(&p.cwd, &old_name);
                    let dst = local_fs::join_path(&p.cwd, trimmed);
                    if !src.exists() {
                        return Err("Source not found".into());
                    }
                    if dst.exists() {
                        return Err("A file with that name already exists".into());
                    }
                    if let Some(parent) = dst.parent() {
                        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
                    }
                    local_fs::move_path(&src, &dst)
                }),
            Some(FileActivePane::Right) => {
                let src = local_fs::join_path(&fm.right.cwd, &old_name);
                let dst = local_fs::join_path(&fm.right.cwd, trimmed);
                if !src.exists() {
                    Err("Source not found".into())
                } else if dst.exists() {
                    Err("A file with that name already exists".into())
                } else {
                    if let Some(parent) = dst.parent() {
                        let _ = std::fs::create_dir_all(parent);
                    }
                    local_fs::move_path(&src, &dst)
                }
            }
            None => Err("unknown pane".to_string()),
        };
        match result {
            Ok(()) => {
                mark_pane_loading(fm, &pane);
                refresh_file_panes(fm);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_delete(&self, id: String, pane: String, names: Vec<String>) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let result = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => fm
                .remote
                .as_ref()
                .ok_or_else(|| "no remote pane".to_string())
                .and_then(|r| {
                    for name in &names {
                        let path = join_remote(&r.cwd, name);
                        let is_dir = r
                            .entries
                            .iter()
                            .find(|e| e.name == *name)
                            .map(|e| e.is_dir)
                            .or_else(|| {
                                r.client
                                    .entry_info(&path)
                                    .ok()
                                    .map(|info| info.kind.to_lowercase().contains("dir"))
                            })
                            .unwrap_or(false);
                        r.client.remove(&path, is_dir)?;
                    }
                    Ok(())
                }),
            Some(FileActivePane::LeftLocal) => fm
                .left_local
                .as_ref()
                .ok_or_else(|| "no left pane".to_string())
                .and_then(|p| {
                    for name in &names {
                        local_fs::remove_path(&local_fs::join_path(&p.cwd, name))?;
                    }
                    Ok(())
                }),
            Some(FileActivePane::Right) => {
                let mut outcome = Ok(());
                for name in &names {
                    if let Err(e) = local_fs::remove_path(&local_fs::join_path(&fm.right.cwd, name))
                    {
                        outcome = Err(e);
                        break;
                    }
                }
                outcome
            }
            None => Err("unknown pane".to_string()),
        };
        match result {
            Ok(()) => {
                mark_pane_loading(fm, &pane);
                refresh_file_panes(fm);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_set_clipboard(
        &self,
        id: String,
        pane: String,
        names: Vec<String>,
        cut: bool,
    ) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let (paths, from_remote) = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                let Some(remote) = fm.remote.as_ref() else {
                    return err_result("no remote pane");
                };
                (
                    names
                        .iter()
                        .map(|n| join_remote(&remote.cwd, n))
                        .collect::<Vec<_>>(),
                    true,
                )
            }
            Some(FileActivePane::LeftLocal) => {
                let Some(left) = fm.left_local.as_ref() else {
                    return err_result("no left pane");
                };
                (
                    names
                        .iter()
                        .map(|n| {
                            local_fs::join_path(&left.cwd, n)
                                .to_string_lossy()
                                .into_owned()
                        })
                        .collect(),
                    false,
                )
            }
            Some(FileActivePane::Right) => (
                names
                    .iter()
                    .map(|n| {
                        local_fs::join_path(&fm.right.cwd, n)
                            .to_string_lossy()
                            .into_owned()
                    })
                    .collect(),
                false,
            ),
            None => return err_result("unknown pane"),
        };
        fm.clipboard = Some(FileClipboard {
            mode: if cut {
                FileClipboardMode::Cut
            } else {
                FileClipboardMode::Copy
            },
            from_remote,
            paths,
        });
        ok_result()
    }

    /// Copy/move entries from one pane into an explicit destination directory.
    /// Used by drag-and-drop onto a folder row.
    #[flutter_rust_bridge::frb(sync)]
    pub fn files_paste_into(
        &self,
        id: String,
        source_pane: String,
        names: Vec<String>,
        target_pane: String,
        dest_dir: String,
        cut: bool,
        conflict: String,
    ) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let (paths, from_remote) = match pane_kind(&source_pane) {
            Some(FileActivePane::Remote) => {
                let Some(remote) = fm.remote.as_ref() else {
                    return err_result("no remote pane");
                };
                (
                    names
                        .iter()
                        .map(|n| join_remote(&remote.cwd, n))
                        .collect::<Vec<_>>(),
                    true,
                )
            }
            Some(FileActivePane::LeftLocal) => {
                let Some(left) = fm.left_local.as_ref() else {
                    return err_result("no left pane");
                };
                (
                    names
                        .iter()
                        .map(|n| {
                            local_fs::join_path(&left.cwd, n)
                                .to_string_lossy()
                                .into_owned()
                        })
                        .collect(),
                    false,
                )
            }
            Some(FileActivePane::Right) => (
                names
                    .iter()
                    .map(|n| {
                        local_fs::join_path(&fm.right.cwd, n)
                            .to_string_lossy()
                            .into_owned()
                    })
                    .collect(),
                false,
            ),
            None => return err_result("unknown pane"),
        };
        let clip = FileClipboard {
            mode: if cut {
                FileClipboardMode::Cut
            } else {
                FileClipboardMode::Copy
            },
            from_remote,
            paths,
        };
        let remote_client = fm.remote.as_ref().map(|r| std::sync::Arc::clone(&r.client));
        let policy = ConflictPolicy::parse(&conflict);
        match pane_kind(&target_pane) {
            Some(FileActivePane::Remote) => {
                fm.transfer.start_paste(
                    PasteTarget::Remote,
                    clip,
                    None,
                    Some(dest_dir),
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::LeftLocal) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalLeft,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::Right) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalRight,
                    clip,
                    Some(PathBuf::from(dest_dir)),
                    None,
                    remote_client,
                    policy,
                );
            }
            None => return err_result("unknown target pane"),
        }
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_paste(&self, id: String, pane: String, conflict: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        let Some(clip) = fm.clipboard.clone() else {
            return err_result("clipboard is empty");
        };
        let remote_client = fm.remote.as_ref().map(|r| std::sync::Arc::clone(&r.client));
        let policy = ConflictPolicy::parse(&conflict);
        match pane_kind(&pane) {
            Some(FileActivePane::Remote) => {
                let Some(remote) = fm.remote.as_ref() else {
                    return err_result("no remote pane");
                };
                fm.transfer.start_paste(
                    PasteTarget::Remote,
                    clip,
                    None,
                    Some(remote.cwd.clone()),
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::LeftLocal) => {
                let Some(left) = fm.left_local.as_ref() else {
                    return err_result("no left pane");
                };
                fm.transfer.start_paste(
                    PasteTarget::LocalLeft,
                    clip,
                    Some(left.cwd.clone()),
                    None,
                    remote_client,
                    policy,
                );
            }
            Some(FileActivePane::Right) => {
                fm.transfer.start_paste(
                    PasteTarget::LocalRight,
                    clip,
                    Some(fm.right.cwd.clone()),
                    None,
                    remote_client,
                    policy,
                );
            }
            None => return err_result("unknown pane"),
        }
        ok_result()
    }

    /// Open a file: text files return their content for the built-in editor;
    /// other files (and "Open With") launch the local OS handler.
    pub fn files_open(
        &self,
        id: String,
        pane: String,
        name: String,
        with_chooser: bool,
    ) -> FileOpenData {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return file_open_error(&pane, &name, "file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return file_open_error(&pane, &name, &e),
            }
        };
        if !with_chooser {
            match &source {
                FileSource::Local(path) => {
                    let meta = match std::fs::metadata(path) {
                        Ok(m) => m,
                        Err(e) => return file_open_error(&pane, &name, &e.to_string()),
                    };
                    if meta.is_dir() {
                        return file_open_error(&pane, &name, "Not a file");
                    }
                    if meta.len() <= MAX_TEXT_FILE_BYTES
                        && let Ok(Some(content)) = read_local_text(path, meta.len())
                    {
                        let (size, modified) =
                            local_file_meta(path).unwrap_or((meta.len(), String::new()));
                        match register_text_edit(
                            &self.state,
                            &id,
                            &pane,
                            &name,
                            false,
                            path.display().to_string(),
                            None,
                            content,
                            size,
                            modified.clone(),
                        ) {
                            Ok((edit_id, page_count, first_page)) => {
                                return FileOpenData {
                                    kind: "text".into(),
                                    pane,
                                    name,
                                    local_path: path.display().to_string(),
                                    content: first_page,
                                    size,
                                    modified,
                                    remote: false,
                                    edit_id,
                                    page_count,
                                    page_size: TEXT_PAGE_BYTES as u32,
                                    ..Default::default()
                                };
                            }
                            Err(e) => return file_open_error(&pane, &name, &e),
                        }
                    }
                }
                FileSource::Remote(client, remote_path) => {
                    if let Ok((size, modified)) = remote_file_meta(client, remote_path)
                        && size <= MAX_TEXT_FILE_BYTES
                        && let Ok(Some(content)) = read_remote_text(client, remote_path, size)
                    {
                        match register_text_edit(
                            &self.state,
                            &id,
                            &pane,
                            &name,
                            true,
                            remote_path.clone(),
                            Some(Arc::clone(client)),
                            content,
                            size,
                            modified.clone(),
                        ) {
                            Ok((edit_id, page_count, first_page)) => {
                                return FileOpenData {
                                    kind: "text".into(),
                                    pane,
                                    name,
                                    content: first_page,
                                    size,
                                    modified,
                                    remote: true,
                                    edit_id,
                                    page_count,
                                    page_size: TEXT_PAGE_BYTES as u32,
                                    ..Default::default()
                                };
                            }
                            Err(e) => return file_open_error(&pane, &name, &e),
                        }
                    }
                }
            }
        }

        match source {
            FileSource::Local(path) => {
                if let Err(e) = rsterm_platform::open::open_file(&path, with_chooser) {
                    return file_open_error(&pane, &name, &e);
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let baseline = local_file_sig(&path).ok();
                let existing = {
                    let st = self.state.lock().unwrap();
                    st.sessions.iter().find_map(|s| match s {
                        SessionEntry::Files(f) if f.id == id => f
                            .external_opens
                            .iter()
                            .find(|o| !o.remote && o.local_path == path)
                            .map(|o| o.id.clone()),
                        _ => None,
                    })
                };
                if let Some(id) = existing {
                    return FileOpenData {
                        kind: "external".into(),
                        pane,
                        name,
                        local_path: path.display().to_string(),
                        remote: false,
                        open_id: id,
                        ..Default::default()
                    };
                }
                let mut st = self.state.lock().unwrap();
                if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
                    fm.external_opens.push(ExternalOpenState {
                        id: open_id.clone(),
                        pane: pane.clone(),
                        name: name.clone(),
                        remote_path: path.display().to_string(),
                        local_path: path.clone(),
                        temp_dir: PathBuf::new(),
                        remote: false,
                        remote_size: 0,
                        remote_modified: String::new(),
                        local_baseline: baseline,
                    });
                }
                FileOpenData {
                    kind: "external".into(),
                    session_id: id.clone(),
                    pane,
                    name,
                    local_path: path.display().to_string(),
                    remote: false,
                    open_id,
                    ..Default::default()
                }
            }
            FileSource::Remote(client, remote_path) => {
                let existing = {
                    let st = self.state.lock().unwrap();
                    st.sessions.iter().find_map(|s| match s {
                        SessionEntry::Files(f) if f.id == id => f
                            .external_opens
                            .iter()
                            .find(|o| o.pane == pane && o.name == name)
                            .cloned(),
                        _ => None,
                    })
                };
                if let Some(open) = existing {
                    if open.local_path.exists() {
                        if let Err(e) =
                            rsterm_platform::open::open_file(&open.local_path, with_chooser)
                        {
                            return file_open_error(&pane, &name, &e);
                        }
                        return FileOpenData {
                            kind: "external".into(),
                            pane,
                            name,
                            local_path: open.local_path.display().to_string(),
                            remote: true,
                            open_id: open.id,
                            ..Default::default()
                        };
                    }
                    let mut st = self.state.lock().unwrap();
                    if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
                        fm.external_opens.retain(|o| o.id != open.id);
                    }
                }
                let temp_dir =
                    std::env::temp_dir().join(format!("rsterm-open-{}", uuid::Uuid::new_v4()));
                if let Err(e) = std::fs::create_dir_all(&temp_dir) {
                    return file_open_error(&pane, &name, &e.to_string());
                }
                let base = name.rsplit(['/', '\\']).next().unwrap_or(&name);
                let local_path = temp_dir.join(base);
                if let Err(e) = client.download(&remote_path, &local_path) {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, &e);
                }
                let (remote_size, remote_modified) =
                    remote_file_meta(&client, &remote_path).unwrap_or((0, String::new()));
                let local_baseline = local_file_sig(&local_path).ok();
                if let Err(e) = rsterm_platform::open::open_file(&local_path, with_chooser) {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, &e);
                }
                let open_id = uuid::Uuid::new_v4().to_string();
                let mut st = self.state.lock().unwrap();
                let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
                    let _ = std::fs::remove_dir_all(&temp_dir);
                    return file_open_error(&pane, &name, "file session not found");
                };
                fm.external_opens.push(ExternalOpenState {
                    id: open_id.clone(),
                    pane: pane.clone(),
                    name: name.clone(),
                    remote_path: remote_path.clone(),
                    local_path: local_path.clone(),
                    temp_dir,
                    remote: true,
                    remote_size,
                    remote_modified: remote_modified.clone(),
                    local_baseline,
                });
                FileOpenData {
                    kind: "external".into(),
                    session_id: id.clone(),
                    pane,
                    name,
                    local_path: local_path.display().to_string(),
                    content: String::new(),
                    size: remote_size,
                    modified: remote_modified,
                    remote: true,
                    open_id,
                    edit_id: String::new(),
                    page_count: 0,
                    page_size: 0,
                    message: None,
                }
            }
        }
    }

    /// Save UTF-8 text content with optional conflict detection.
    pub fn files_save_text(
        &self,
        id: String,
        pane: String,
        name: String,
        content: String,
        expected_size: u64,
        expected_modified: String,
        force: bool,
    ) -> FileSaveResultData {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return save_error("file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return save_error(&e),
            }
        };
        let result = match &source {
            FileSource::Local(path) => {
                let current = match local_file_meta(path) {
                    Ok(meta) => meta,
                    Err(e) => return save_error(&e),
                };
                if !force && (current.0 != expected_size || current.1 != expected_modified) {
                    return FileSaveResultData {
                        ok: false,
                        conflict: true,
                        message: Some("file changed".into()),
                        size: current.0,
                        modified: current.1,
                    };
                }
                std::fs::write(path, content.as_bytes())
                    .map_err(|e| e.to_string())
                    .and_then(|()| local_file_meta(path))
            }
            FileSource::Remote(client, remote_path) => {
                let current = match remote_file_meta(client, remote_path) {
                    Ok(meta) => meta,
                    Err(e) => return save_error(&e),
                };
                if !force && (current.0 != expected_size || current.1 != expected_modified) {
                    return FileSaveResultData {
                        ok: false,
                        conflict: true,
                        message: Some("file changed".into()),
                        size: current.0,
                        modified: current.1,
                    };
                }
                client
                    .write_bytes(remote_path, content.as_bytes())
                    .map_err(|e| e.to_string())
                    .and_then(|()| remote_file_meta(client, remote_path))
            }
        };
        match result {
            Ok((size, modified)) => {
                self.refresh_files_pane(&id, &pane);
                FileSaveResultData {
                    ok: true,
                    conflict: false,
                    message: None,
                    size,
                    modified,
                }
            }
            Err(e) => save_error(&e),
        }
    }

    /// Poll locally modified temporary copies of remote external files.
    pub fn files_poll_external(&self, id: String) -> Vec<ExternalOpenData> {
        let mut st = self.state.lock().unwrap();
        let mut out = Vec::new();
        let mut changed_panes = Vec::new();
        if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
            poll_external_opens(&mut fm.external_opens, &mut out, &mut changed_panes);
            if !changed_panes.is_empty() {
                for pane in &changed_panes {
                    mark_pane_loading(fm, pane);
                }
                fm.revision = fm.revision.wrapping_add(1);
                refresh_file_panes(fm);
            }
        }
        if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            let mut terminal_changed = Vec::new();
            poll_external_opens(
                &mut term.core.external_opens,
                &mut out,
                &mut terminal_changed,
            );
            if !terminal_changed.is_empty() {
                term.core.files.reload();
            }
        }
        out
    }

    /// Write a locally modified temporary copy back to the remote file.
    pub fn files_commit_external(
        &self,
        id: String,
        open_id: String,
        force: bool,
    ) -> FileSaveResultData {
        let (open, client, is_terminal) = {
            let st = self.state.lock().unwrap();
            if let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) {
                let Some(open) = fm.external_opens.iter().find(|o| o.id == open_id).cloned() else {
                    return save_error("open file not found");
                };
                let Some(remote) = fm.remote.as_ref() else {
                    return save_error("no remote pane");
                };
                (open, Arc::clone(&remote.client), false)
            } else if let Some(term) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(&**t),
                _ => None,
            }) {
                let Some(open) = term
                    .core
                    .external_opens
                    .iter()
                    .find(|o| o.id == open_id)
                    .cloned()
                else {
                    return save_error("open file not found");
                };
                let Some(client) = term.core.session_sftp.as_ref() else {
                    return save_error("SFTP not connected");
                };
                (open, Arc::clone(client), true)
            } else {
                return save_error("session not found");
            }
        };
        let current = match remote_file_meta(&client, &open.remote_path) {
            Ok(meta) => meta,
            Err(e) => return save_error(&e),
        };
        if !force && (current.0 != open.remote_size || current.1 != open.remote_modified) {
            return FileSaveResultData {
                ok: false,
                conflict: true,
                message: Some("remote file changed".into()),
                size: current.0,
                modified: current.1,
            };
        }
        if let Err(e) = client.upload(&open.local_path, &open.remote_path) {
            return save_error(&e);
        }
        let (size, modified) =
            remote_file_meta(&client, &open.remote_path).unwrap_or((current.0, current.1));
        let baseline = local_file_sig(&open.local_path).ok();
        {
            let mut st = self.state.lock().unwrap();
            if is_terminal {
                if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
                    if let Some(state) = term
                        .core
                        .external_opens
                        .iter_mut()
                        .find(|o| o.id == open_id)
                    {
                        state.remote_size = size;
                        state.remote_modified = modified.clone();
                        state.local_baseline = baseline;
                    }
                    term.core.files.reload();
                }
            } else if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
                if let Some(state) = fm.external_opens.iter_mut().find(|o| o.id == open_id) {
                    state.remote_size = size;
                    state.remote_modified = modified.clone();
                    state.local_baseline = baseline;
                }
                fm.revision = fm.revision.wrapping_add(1);
                mark_pane_loading(fm, &open.pane);
                refresh_file_panes(fm);
            }
        }
        FileSaveResultData {
            ok: true,
            conflict: false,
            message: None,
            size,
            modified,
        }
    }

    /// Fetch one 2 MiB page of an open text edit session.
    pub fn files_text_page(&self, id: String, edit_id: String, page_index: u32) -> TextPageData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return TextPageData {
                error: Some("text edit session not found".into()),
                ..Default::default()
            };
        };
        let inner = handle.inner.lock().unwrap();
        let count = inner.pages.len();
        let index = page_index as usize;
        if index >= count {
            return TextPageData {
                index: page_index,
                page_count: count as u32,
                size: inner.size,
                modified: inner.modified.clone(),
                error: Some("page out of range".into()),
                ..Default::default()
            };
        }
        TextPageData {
            index: page_index,
            page_count: count as u32,
            content: inner.pages[index].clone(),
            size: inner.size,
            modified: inner.modified.clone(),
            error: None,
        }
    }

    /// Update one page in the working copy (not written to disk until save).
    pub fn files_text_update_page(
        &self,
        id: String,
        edit_id: String,
        page_index: u32,
        content: String,
    ) -> OpResult {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return err_result("text edit session not found");
        };
        let mut inner = handle.inner.lock().unwrap();
        let Some(page) = inner.pages.get_mut(page_index as usize) else {
            return err_result("page out of range");
        };
        *page = content;
        ok_result()
    }

    /// Save all pages of an open text edit session, with conflict detection.
    pub fn files_text_save(
        &self,
        id: String,
        edit_id: String,
        expected_size: u64,
        expected_modified: String,
        force: bool,
    ) -> FileSaveResultData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return save_error("text edit session not found");
        };
        let current = if handle.remote {
            let Some(client) = handle.client.as_ref() else {
                return save_error("no remote connection");
            };
            match remote_file_meta(client, &handle.path) {
                Ok(meta) => meta,
                Err(e) => return save_error(&e),
            }
        } else {
            match local_file_meta(Path::new(&handle.path)) {
                Ok(meta) => meta,
                Err(e) => return save_error(&e),
            }
        };
        if !force && (current.0 != expected_size || current.1 != expected_modified) {
            return FileSaveResultData {
                ok: false,
                conflict: true,
                message: Some("file changed".into()),
                size: current.0,
                modified: current.1,
            };
        }
        let (size, modified) = {
            let mut inner = handle.inner.lock().unwrap();
            let mut content = String::with_capacity(inner.size as usize);
            for page in &inner.pages {
                content.push_str(page);
            }
            let result = if handle.remote {
                let Some(client) = handle.client.as_ref() else {
                    return save_error("no remote connection");
                };
                client
                    .write_bytes(&handle.path, content.as_bytes())
                    .map_err(|e| e.to_string())
                    .and_then(|()| remote_file_meta(client, &handle.path))
            } else {
                std::fs::write(&handle.path, content.as_bytes())
                    .map_err(|e| e.to_string())
                    .and_then(|()| local_file_meta(Path::new(&handle.path)))
            };
            match result {
                Ok((size, modified)) => {
                    inner.size = size;
                    inner.modified = modified.clone();
                    (size, modified)
                }
                Err(e) => return save_error(&e),
            }
        };
        {
            let st = self.state.lock().unwrap();
            if let Some(monitor) = st.edit_monitors.get(&edit_id) {
                let mut m = monitor.lock().unwrap();
                m.observed_sig = Some((size, modified.clone()));
                m.pending_event = None;
                m.missing = false;
            }
        }
        self.refresh_files_pane(&id, &handle.pane);
        self.refresh_terminal_files(&id);
        FileSaveResultData {
            ok: true,
            conflict: false,
            message: None,
            size,
            modified,
        }
    }

    /// Release a Rust text edit session (working copies are discarded).
    #[flutter_rust_bridge::frb(sync)]
    pub fn files_text_close(&self, id: String, edit_id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        if let Some(fm) = find_files_mut(&mut st.sessions, &id) {
            fm.text_edits.retain(|edit| edit.id != edit_id);
        }
        if let Some(term) = find_terminal_mut(&mut st.sessions, &id) {
            term.core.text_edits.retain(|edit| edit.id != edit_id);
        }
        st.edit_monitors.remove(&edit_id);
        ok_result()
    }

    /// Search one page or every page of a text edit session.
    pub fn files_text_search(
        &self,
        id: String,
        edit_id: String,
        query: String,
        case_sensitive: bool,
        whole_word: bool,
        use_regex: bool,
        all_pages: bool,
        page_index: u32,
        offset: u32,
        limit: u32,
    ) -> TextSearchResultData {
        let Some(handle) = self.clone_text_edit(&id, &edit_id) else {
            return TextSearchResultData {
                error: Some("text edit session not found".into()),
                ..Default::default()
            };
        };
        if query.is_empty() {
            return TextSearchResultData::default();
        }
        let inner = handle.inner.lock().unwrap();
        let page_indices: Vec<usize> = if all_pages {
            (0..inner.pages.len()).collect()
        } else {
            vec![page_index as usize]
        };
        if !all_pages && page_index as usize >= inner.pages.len() {
            return TextSearchResultData {
                error: Some("page out of range".into()),
                ..Default::default()
            };
        }
        let options = TextSearchOptions {
            case_sensitive,
            whole_word,
            regex: use_regex,
        };
        let offset = offset as usize;
        let limit = limit.clamp(1, 500) as usize;
        let mut matches = Vec::new();
        let mut total = 0u32;
        for index in page_indices {
            if let Err(e) = search_text_page_window(
                &inner.pages[index],
                index,
                &query,
                options,
                &mut matches,
                &mut total,
                offset,
                limit,
            ) {
                return TextSearchResultData {
                    error: Some(e),
                    ..Default::default()
                };
            }
        }
        TextSearchResultData {
            truncated: offset > 0 || offset + matches.len() < total as usize,
            total,
            offset: offset as u32,
            limit: limit as u32,
            matches,
            error: None,
        }
    }

    fn clone_text_edit(&self, id: &str, edit_id: &str) -> Option<TextEditState> {
        let st = self.state.lock().unwrap();
        st.sessions.iter().find_map(|s| match s {
            SessionEntry::Files(fm) if fm.id == id => fm
                .text_edits
                .iter()
                .find(|edit| edit.id == edit_id)
                .cloned(),
            SessionEntry::Terminal(term) if term.core.id == id => term
                .core
                .text_edits
                .iter()
                .find(|edit| edit.id == edit_id)
                .cloned(),
            _ => None,
        })
    }

    fn refresh_files_pane(&self, id: &str, pane: &str) {
        let mut st = self.state.lock().unwrap();
        if let Some(fm) = find_files_mut(&mut st.sessions, id) {
            fm.revision = fm.revision.wrapping_add(1);
            mark_pane_loading(fm, pane);
            refresh_file_panes(fm);
        }
    }

    fn refresh_terminal_files(&self, id: &str) {
        let mut st = self.state.lock().unwrap();
        if let Some(term) = find_terminal_mut(&mut st.sessions, id) {
            term.core.files.reload();
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_info(&self, id: String, pane: String, name: String) -> Option<EntryInfoData> {
        let st = self.state.lock().unwrap();
        let fm = st.sessions.iter().find_map(|s| match s {
            SessionEntry::Files(f) if f.id == id => Some(f),
            _ => None,
        })?;
        let info = match pane_kind(&pane) {
            Some(FileActivePane::Remote) => fm
                .remote
                .as_ref()
                .and_then(|r| r.client.entry_info(&join_remote(&r.cwd, &name)).ok()),
            Some(FileActivePane::LeftLocal) => fm.left_local.as_ref().and_then(|p| {
                entry_info::local_entry_info(&local_fs::join_path(&p.cwd, &name)).ok()
            }),
            Some(FileActivePane::Right) => {
                entry_info::local_entry_info(&local_fs::join_path(&fm.right.cwd, &name)).ok()
            }
            None => None,
        }?;
        Some(entry_info_data(info))
    }

    /// Compute a directory's recursive size off the main thread.
    pub fn files_dir_size(&self, id: String, pane: String, name: String) -> u64 {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return 0;
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(_) => return 0,
            }
        };
        match source {
            FileSource::Local(path) => entry_info::dir_size(&path),
            FileSource::Remote(client, remote_path) => client.path_bytes(&remote_path).unwrap_or(0),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_set_permissions(
        &self,
        id: String,
        pane: String,
        name: String,
        mode: u32,
    ) -> OpResult {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return err_result("file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return err_result(e),
            }
        };
        let result = match &source {
            FileSource::Local(path) => entry_info::local_set_permissions(path, mode),
            FileSource::Remote(client, remote_path) => {
                client.set_metadata(remote_path, Some(mode), None, None)
            }
        };
        match result {
            Ok(()) => {
                self.refresh_files_pane(&id, &pane);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_set_owner(
        &self,
        id: String,
        pane: String,
        name: String,
        owner: String,
        group: String,
    ) -> OpResult {
        let source = {
            let st = self.state.lock().unwrap();
            let Some(fm) = st.sessions.iter().find_map(|s| match s {
                SessionEntry::Files(f) if f.id == id => Some(&**f),
                _ => None,
            }) else {
                return err_result("file session not found");
            };
            match resolve_file_source(fm, &pane, &name) {
                Ok(source) => source,
                Err(e) => return err_result(e),
            }
        };
        let owner = Some(owner).filter(|v| !v.trim().is_empty());
        let group = Some(group).filter(|v| !v.trim().is_empty());
        let result = match &source {
            FileSource::Local(path) => {
                entry_info::local_set_owner(path, owner.as_deref(), group.as_deref())
            }
            FileSource::Remote(client, remote_path) => {
                client.set_metadata(remote_path, None, owner, group)
            }
        };
        match result {
            Ok(()) => {
                self.refresh_files_pane(&id, &pane);
                ok_result()
            }
            Err(e) => err_result(e),
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_transfer_cancel(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        fm.transfer.request_cancel();
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_transfer_clear(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        fm.transfer.clear_queue();
        ok_result()
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn files_transfer_retry(&self, id: String) -> OpResult {
        let mut st = self.state.lock().unwrap();
        let Some(fm) = find_files_mut(&mut st.sessions, &id) else {
            return err_result("file session not found");
        };
        fm.revision = fm.revision.wrapping_add(1);
        fm.transfer.retry_last_failed();
        ok_result()
    }

    // ───────────────────────── monitor ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn monitor(&self, id: String) -> MonitorData {
        let st = self.state.lock().unwrap();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return MonitorData::default();
        };
        let snapshot = term.core.metrics.snapshot();
        let history: Vec<MetricsPoint> = term
            .core
            .metrics
            .history()
            .into_iter()
            .map(|p| MetricsPoint {
                ts_ms: p.ts_ms,
                load1: p.load1 as f64,
                mem_used_ratio: p.mem_used_ratio as f64,
                disk_used_ratio: p.disk_used_ratio as f64,
            })
            .collect();
        MonitorData {
            available: snapshot.is_some() || !history.is_empty(),
            status: snapshot.as_ref().map(status_to_data),
            history,
        }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn monitor_revision(&self, id: String) -> u64 {
        let st = self.state.lock().unwrap();
        find_terminal(&st.sessions, &id)
            .map(|term| term.core.metrics.revision())
            .unwrap_or(0)
    }

    /// Drain queued remote-agent debug events (currently logged, kept for parity).
    #[flutter_rust_bridge::frb(sync)]
    pub fn drain_metrics_events(&self, id: String) -> Vec<String> {
        let st = self.state.lock().unwrap();
        let Some(term) = find_terminal(&st.sessions, &id) else {
            return Vec::new();
        };
        term.core
            .metrics
            .drain_events()
            .into_iter()
            .map(|e| match e {
                MetricsEvent::AgentStarted { remote_path } => {
                    format!("agent started {remote_path}")
                }
                MetricsEvent::AgentStartFailed { error } => format!("agent failed: {error}"),
                MetricsEvent::Hello { agent, ver } => format!("agent {agent} {ver}"),
                MetricsEvent::Status(_) => "status".to_string(),
                MetricsEvent::AgentClosed { reason } => format!("agent closed: {reason}"),
                MetricsEvent::ParseError { error } => format!("parse error: {error}"),
            })
            .collect()
    }

    // ───────────────────────── devices ─────────────────────────

    #[flutter_rust_bridge::frb(sync)]
    pub fn serial_ports(&self) -> Vec<SerialPortData> {
        enumeration::enumerate_serial_ports()
            .into_iter()
            .map(|d| SerialPortData {
                name: d.path,
                label: d.label,
            })
            .collect()
    }

    pub fn scan_ble(&self) -> Vec<String> {
        enumeration::scan_ble_devices_blocking().unwrap_or_default()
    }
}

// ───────────────────────────── session helpers ─────────────────────────────

fn session_id(entry: &SessionEntry) -> String {
    match entry {
        SessionEntry::Terminal(t) => t.core.id.clone(),
        SessionEntry::Files(f) => f.id.clone(),
    }
}

fn find_terminal<'a>(sessions: &'a [SessionEntry], id: &str) -> Option<&'a ActiveSession> {
    sessions.iter().find_map(|s| match s {
        SessionEntry::Terminal(t) if t.core.id == id => Some(&**t),
        _ => None,
    })
}

fn find_terminal_mut<'a>(
    sessions: &'a mut [SessionEntry],
    id: &str,
) -> Option<&'a mut ActiveSession> {
    sessions.iter_mut().find_map(|s| match s {
        SessionEntry::Terminal(t) if t.core.id == id => Some(&mut **t),
        _ => None,
    })
}

fn find_files_mut<'a>(
    sessions: &'a mut [SessionEntry],
    id: &str,
) -> Option<&'a mut FileManagerSession> {
    sessions.iter_mut().find_map(|s| match s {
        SessionEntry::Files(f) if f.id == id => Some(&mut **f),
        _ => None,
    })
}

fn session_info(entry: &SessionEntry) -> SessionInfo {
    match entry {
        SessionEntry::Terminal(t) => {
            let state = match &t.core.handle.state {
                ConnectionState::Connecting => "connecting",
                ConnectionState::Connected => "connected",
                ConnectionState::Closed => "closed",
                ConnectionState::Lost(_) => "lost",
                ConnectionState::Error(_) => "error",
            };
            let connections = matches!(&t.core.handle.state, ConnectionState::Connected);
            let key_install_command = if connections && t.password_fallback() {
                t.core
                    .install_key_public_key
                    .as_deref()
                    .map(ssh_keys::install_key_command)
            } else {
                None
            };
            SessionInfo {
                id: t.core.id.clone(),
                kind: "terminal".into(),
                label: t.tab_label(),
                conn_type: t.core.conn_type.as_str().to_string(),
                saved_connection_id: t.core.saved_conn_id.clone(),
                profile_id: Some(t.view.profile_id.clone()),
                state: state.into(),
                disconnect_message: t.core.disconnect_message.clone(),
                unread: t.core.port_unread.values().copied().sum::<usize>() as u32,
                ports: t
                    .core
                    .ports
                    .iter()
                    .map(|p| PortInfo {
                        port: p.port as u32,
                        name: p.name.clone(),
                        kind: match p.kind {
                            ConnectionPortKind::Terminal => "terminal",
                            ConnectionPortKind::Serial => "serial",
                            ConnectionPortKind::Log => "log",
                            ConnectionPortKind::Shell => "shell",
                            ConnectionPortKind::Command => "command",
                            ConnectionPortKind::Control => "control",
                            ConnectionPortKind::FileTransfer => "file_transfer",
                            ConnectionPortKind::Unknown => "unknown",
                        }
                        .into(),
                        read_only: p.read_only,
                        write_only: p.write_only,
                        unread: t.core.port_unread.get(&p.port).copied().unwrap_or(0) as u32,
                    })
                    .collect(),
                active_port: t.core.active_port as u32,
                cwd: t.core.terminal.screen.cwd.clone(),
                title: t.core.terminal.screen.title.clone(),
                key_install_command,
            }
        }
        SessionEntry::Files(f) => SessionInfo {
            id: f.id.clone(),
            kind: "files".into(),
            label: f.tab_label(),
            conn_type: "files".into(),
            saved_connection_id: f.saved_conn_id.clone(),
            profile_id: None,
            state: "connected".into(),
            disconnect_message: None,
            unread: 0,
            ports: Vec::new(),
            active_port: 0,
            cwd: f
                .remote
                .as_ref()
                .map(|r| r.cwd.clone())
                .or_else(|| f.left_local.as_ref().map(|p| p.cwd.display().to_string())),
            title: f.title.clone(),
            key_install_command: None,
        },
    }
}

fn local_connect_params(config: &SavedConnection) -> LocalConnectParams {
    #[cfg(not(target_os = "android"))]
    {
        connect_params::local_params(config)
    }
    #[cfg(target_os = "android")]
    {
        let mut params = connect_params::local_params(config);
        // Use the app's private data directory as writable default cwd/HOME.
        let app_home = rsterm_data::config_dir()
            .and_then(|dir| dir.parent().map(Path::to_path_buf))
            .filter(|dir| dir.is_dir());
        if params
            .working_dir
            .as_deref()
            .is_none_or(|dir| !Path::new(dir).is_dir() || std::fs::read_dir(dir).is_err())
        {
            if let Some(home) = &app_home {
                params.working_dir = Some(home.display().to_string());
            }
        }
        let home_ok = std::env::var("HOME")
            .ok()
            .is_some_and(|home| Path::new(&home).is_dir() && std::fs::read_dir(&home).is_ok());
        if !home_ok {
            if let Some(home) = &app_home {
                params
                    .env_vars
                    .insert("HOME".to_string(), home.display().to_string());
            }
        }
        params
    }
}

struct OpenedTerminal {
    handle: ConnectionHandle,
    metrics: SessionMetrics,
    sftp: Option<std::sync::Arc<SftpClient>>,
    ssh_auth: Option<rsterm_connection::ssh_auth::SshAuthState>,
    install_key_public_key: Option<String>,
}

fn open_terminal(
    config: &SavedConnection,
    profile: &TerminalProfile,
    user: Option<&AuthUser>,
    ssh_key: Option<&SshKey>,
) -> Result<OpenedTerminal, String> {
    let _ = profile;
    let rows = 24u16;
    let cols = 80u16;
    match config.conn_type {
        ConnectionType::Local => {
            let handle = local::connect_local(&local_connect_params(config), rows, cols)?;
            Ok(OpenedTerminal {
                handle,
                metrics: SessionMetrics::new(),
                sftp: None,
                ssh_auth: None,
                install_key_public_key: None,
            })
        }
        ConnectionType::Ssh => {
            let params = connect_params::ssh_params(config)?;
            let install_key_public_key = ssh_key.map(|key| key.public_key.clone());
            let auth = connect_params::ssh_auth(config, user, ssh_key);
            let outcome = ssh::connect_ssh_session(&params, auth, rows, cols)?;
            let sftp = std::sync::Arc::new(SftpClient::from_endpoint(outcome.sftp_endpoint));
            Ok(OpenedTerminal {
                handle: outcome.handle,
                metrics: outcome.metrics,
                sftp: Some(sftp),
                ssh_auth: Some(outcome.auth_state),
                install_key_public_key,
            })
        }
        ConnectionType::Serial => {
            let handle = serial::connect_serial(&connect_params::serial_params(config)?)?;
            Ok(OpenedTerminal {
                handle,
                metrics: SessionMetrics::new(),
                sftp: None,
                ssh_auth: None,
                install_key_public_key: None,
            })
        }
        ConnectionType::Ble => {
            let handle = ble::connect_ble(&connect_params::ble_params(config)?)?;
            Ok(OpenedTerminal {
                handle,
                metrics: SessionMetrics::new(),
                sftp: None,
                ssh_auth: None,
                install_key_public_key: None,
            })
        }
    }
}

fn build_active_session(
    opened: OpenedTerminal,
    config: &SavedConnection,
    profile: &TerminalProfile,
) -> ActiveSession {
    let rows = rsterm_terminal::DEFAULT_GRID_ROWS;
    let cols = rsterm_terminal::DEFAULT_GRID_COLS;
    let mut terminal = Terminal::new(rows, cols);
    terminal.set_scrollback_limit(profile.scrollback_lines);
    let user_at_host = match config.conn_type {
        ConnectionType::Local => rsterm_platform::get().local_user_at_host(),
        ConnectionType::Ssh => rsterm_platform::get().ssh_user_at_host(
            config.ssh_user.as_deref().unwrap_or("root"),
            config.ssh_host.as_deref().unwrap_or("host"),
        ),
        _ => String::new(),
    };
    let id = uuid::Uuid::new_v4().to_string();
    ActiveSession::new(
        TerminalSessionCore {
            id,
            conn_type: config.conn_type,
            disconnect_message: None,
            saved_conn_id: Some(config.id.clone()),
            name: config.name.clone(),
            user_at_host,
            handle: opened.handle,
            terminal,
            active_port: 0,
            ports: Vec::new(),
            inactive_port_states: Default::default(),
            port_unread: Default::default(),
            scrollback_lines: profile.scrollback_lines,
            metrics: opened.metrics,
            ssh_auth: opened.ssh_auth,
            install_key_public_key: opened.install_key_public_key,
            session_sftp: opened.sftp,
            files: Default::default(),
            external_opens: Vec::new(),
            text_edits: Vec::new(),
        },
        TerminalViewState {
            profile_id: profile.id.clone(),
            live_font_size: profile.font_size,
            inactive_port_states: Default::default(),
            scroll_offset: 0,
            selection: None,
            selection_pointer: None,
            touch_state: Default::default(),
            want_terminal_focus: true,
            terminal_had_focus: false,
            layout_font_size: profile.font_size,
            last_pty_rows: rows as u16,
            last_pty_cols: cols as u16,
            size_label_dims: (cols, rows),
            size_label_hide_at: None::<Instant>,
            size_label_active: false,
            grid_rows: rows,
            grid_cols: cols,
            mouse_motion_last: None,
            font_generation: 0,
        },
    )
}

fn reconnect_terminal(
    term: &mut ActiveSession,
    conn_id: &str,
    connections: &[SavedConnection],
    users: &[AuthUser],
    ssh_keys: &[SshKey],
) -> bool {
    let Some(config) = connections.iter().find(|c| c.id == conn_id) else {
        return false;
    };
    let user = config
        .auth_user_id
        .as_ref()
        .and_then(|uid| users.iter().find(|u| u.id == *uid));
    let ssh_key = user
        .and_then(|u| u.ssh_key_id.as_ref())
        .and_then(|key_id| ssh_keys.iter().find(|key| key.id == *key_id));
    let profile = term.view.profile_id.clone();
    let _ = profile;
    let result = match config.conn_type {
        ConnectionType::Ssh => {
            let params = match connect_params::ssh_params(config) {
                Ok(p) => p,
                Err(_) => return false,
            };
            let install_key_public_key = ssh_key.map(|key| key.public_key.clone());
            match ssh::connect_ssh_session(
                &params,
                connect_params::ssh_auth(config, user, ssh_key),
                24,
                80,
            ) {
                Ok(out) => Some((
                    out.handle,
                    Some(out.metrics),
                    Some(std::sync::Arc::new(SftpClient::from_endpoint(
                        out.sftp_endpoint,
                    ))),
                    Some(out.auth_state),
                    install_key_public_key,
                )),
                Err(_) => None,
            }
        }
        ConnectionType::Local => {
            match local::connect_local(&local_connect_params(config), 24, 80) {
                Ok(handle) => Some((handle, None, None, None, None)),
                Err(_) => None,
            }
        }
        ConnectionType::Serial => connect_params::serial_params(config)
            .and_then(|p| serial::connect_serial(&p))
            .ok()
            .map(|h| (h, None, None, None, None)),
        ConnectionType::Ble => connect_params::ble_params(config)
            .and_then(|p| ble::connect_ble(&p))
            .ok()
            .map(|h| (h, None, None, None, None)),
    };
    if let Some((handle, metrics, sftp, ssh_auth, install_key_public_key)) = result {
        term.core.handle = handle;
        if let Some(m) = metrics {
            term.core.metrics = m;
        }
        if sftp.is_some() {
            term.core.session_sftp = sftp;
            term.core.files.invalidate_pending();
        }
        term.core.ssh_auth = ssh_auth;
        term.core.install_key_public_key = install_key_public_key;
        term.core.disconnect_message = None;
        term.view.want_terminal_focus = true;
        true
    } else {
        false
    }
}

fn file_source_key(source: &FileSource) -> String {
    match source {
        FileSource::Local(path) => {
            let canonical = path.canonicalize().unwrap_or_else(|_| path.clone());
            format!("local:{}", canonical.display())
        }
        FileSource::Remote(client, path) => {
            format!("remote:{:p}:{}", Arc::as_ptr(client), path)
        }
    }
}

fn text_edit_open_data(
    session_id: &str,
    edit: &TextEditState,
    include_content: bool,
) -> FileOpenData {
    let inner = edit.inner.lock().unwrap();
    FileOpenData {
        kind: "text".into(),
        session_id: session_id.to_string(),
        pane: edit.pane.clone(),
        name: edit.name.clone(),
        local_path: if edit.remote {
            String::new()
        } else {
            edit.path.clone()
        },
        content: if include_content {
            inner.pages.first().cloned().unwrap_or_default()
        } else {
            String::new()
        },
        size: inner.size,
        modified: inner.modified.clone(),
        remote: edit.remote,
        edit_id: edit.id.clone(),
        page_count: inner.pages.len().max(1) as u32,
        page_size: TEXT_PAGE_BYTES as u32,
        ..Default::default()
    }
}

fn existing_text_open_data(
    st: &State,
    source_key: &str,
    pane: &str,
    name: &str,
) -> Option<FileOpenData> {
    for entry in &st.sessions {
        let (session_id, edits): (&str, &[TextEditState]) = match entry {
            SessionEntry::Files(fm) => (&fm.id, &fm.text_edits),
            SessionEntry::Terminal(term) => (&term.core.id, &term.core.text_edits),
        };
        for edit in edits {
            let Some(monitor) = st.edit_monitors.get(&edit.id) else {
                continue;
            };
            if monitor.lock().unwrap().source_key != source_key {
                continue;
            }
            let inner = edit.inner.lock().unwrap();
            let page_count = inner.pages.len().max(1) as u32;
            return Some(FileOpenData {
                kind: "text".into(),
                session_id: session_id.to_string(),
                pane: pane.to_string(),
                name: name.to_string(),
                local_path: if edit.remote {
                    String::new()
                } else {
                    edit.path.clone()
                },
                content: inner.pages.first().cloned().unwrap_or_default(),
                size: inner.size,
                modified: inner.modified.clone(),
                remote: edit.remote,
                edit_id: edit.id.clone(),
                page_count,
                page_size: TEXT_PAGE_BYTES as u32,
                ..Default::default()
            });
        }
    }
    None
}

fn resolve_text_open_mode(state: &State, mode: &str) -> bool {
    match mode {
        "internal" => true,
        "external" => false,
        _ => matches!(state.prefs.general.text_open_mode, TextOpenMode::Internal),
    }
}

fn begin_file_open_locked(
    state: &mut State,
    session_id: String,
    pane: String,
    name: String,
    prefer_internal: bool,
    source: Result<FileSource, String>,
) -> FileOpenStartData {
    let source = match source {
        Ok(source) => source,
        Err(e) => {
            return FileOpenStartData {
                status: "error".into(),
                message: Some(e),
                ..Default::default()
            };
        }
    };
    let remote = matches!(source, FileSource::Remote(..));
    let key = file_source_key(&source);
    if prefer_internal && let Some(data) = existing_text_open_data(state, &key, &pane, &name) {
        return FileOpenStartData {
            status: "existing".into(),
            data: Some(data),
            ..Default::default()
        };
    }
    if let Some(job_id) = state.file_open_by_session.get(&session_id)
        && let Some(job) = state.file_open_jobs.get(job_id).cloned()
    {
        return FileOpenStartData {
            status: "busy".into(),
            job_id: job.id.clone(),
            job: Some(job.snapshot()),
            message: Some(job.name.clone()),
            ..Default::default()
        };
    }
    if let Some(job) = state
        .file_open_jobs
        .values()
        .find(|job| job.source_key == key)
        .cloned()
    {
        return FileOpenStartData {
            status: "busy".into(),
            job_id: job.id.clone(),
            job: Some(job.snapshot()),
            message: Some(job.name.clone()),
            ..Default::default()
        };
    }
    let job = FileOpenJob::new(session_id.clone(), pane, name, remote, false, key);
    let job_id = job.id.clone();
    state.file_open_jobs.insert(job_id.clone(), job.clone());
    state
        .file_open_by_session
        .insert(session_id, job_id.clone());
    let worker_job = job.clone();
    std::thread::spawn(move || run_open_job(worker_job, source, prefer_internal));
    FileOpenStartData {
        status: "started".into(),
        job_id,
        job: Some(job.snapshot()),
        ..Default::default()
    }
}

fn run_open_job(job: Arc<FileOpenJob>, source: FileSource, prefer_internal: bool) {
    match source {
        FileSource::Local(path) => run_local_open_job(job, path, prefer_internal),
        FileSource::Remote(client, remote_path) => {
            run_remote_open_job(job, client, remote_path, prefer_internal)
        }
    }
}

fn run_local_open_job(job: Arc<FileOpenJob>, path: PathBuf, prefer_internal: bool) {
    use std::io::Read;
    job.stage.store(JOB_STAGE_READING, Ordering::Relaxed);
    let meta = match std::fs::metadata(&path) {
        Ok(meta) => meta,
        Err(e) => {
            job.fail(e.to_string());
            return;
        }
    };
    if meta.is_dir() {
        job.fail("Not a file");
        return;
    }
    let size = meta.len();
    job.total_bytes.store(size, Ordering::Relaxed);
    let modified = local_file_meta(&path)
        .map(|(_, modified)| modified)
        .unwrap_or_default();
    if job.is_cancelled() {
        job.mark_cancelled();
        return;
    }
    if prefer_internal && size <= MAX_TEXT_FILE_BYTES {
        let mut file = match std::fs::File::open(&path) {
            Ok(file) => file,
            Err(e) => {
                job.fail(e.to_string());
                return;
            }
        };
        let mut bytes = Vec::with_capacity(size.min(16 * 1024 * 1024) as usize);
        let mut buf = vec![0u8; 64 * 1024];
        let mut binary = false;
        loop {
            if job.is_cancelled() {
                job.mark_cancelled();
                return;
            }
            let n = match file.read(&mut buf) {
                Ok(n) => n,
                Err(e) => {
                    job.fail(e.to_string());
                    return;
                }
            };
            if n == 0 {
                break;
            }
            if bytes.is_empty() && looks_binary_bytes(&buf[..n]) {
                binary = true;
                break;
            }
            bytes.extend_from_slice(&buf[..n]);
            job.bytes_done.store(bytes.len() as u64, Ordering::Relaxed);
        }
        if !binary {
            job.stage.store(JOB_STAGE_DECODING, Ordering::Relaxed);
            if let Some(content) = decode_text_file(bytes) {
                let pages = split_text_pages(content);
                job.complete(OpenJobPayload::Text {
                    pages,
                    size,
                    modified,
                    remote: false,
                    path: path.display().to_string(),
                    client: None,
                });
                return;
            }
        }
    }
    job.complete(OpenJobPayload::External {
        remote_path: path.display().to_string(),
        local_path: path,
        temp_dir: PathBuf::new(),
        remote: false,
        size,
        modified,
    });
}

fn run_remote_open_job(
    job: Arc<FileOpenJob>,
    client: Arc<SftpClient>,
    remote_path: String,
    prefer_internal: bool,
) {
    job.stage.store(JOB_STAGE_READING, Ordering::Relaxed);
    let (size, modified) = match remote_file_meta(&client, &remote_path) {
        Ok(meta) => meta,
        Err(e) => {
            job.fail(e);
            return;
        }
    };
    job.total_bytes.store(size, Ordering::Relaxed);
    if job.is_cancelled() {
        job.mark_cancelled();
        return;
    }
    if prefer_internal && size <= MAX_TEXT_FILE_BYTES {
        let probe_len = size.min(TEXT_PROBE_BYTES);
        let probe = if probe_len == 0 {
            Vec::new()
        } else {
            match client.read_bytes(&remote_path, probe_len) {
                Ok(bytes) => bytes,
                Err(e) => {
                    job.fail(e);
                    return;
                }
            }
        };
        if job.is_cancelled() {
            job.mark_cancelled();
            return;
        }
        if !looks_binary_bytes(&probe) {
            let bytes = if size <= TEXT_PROBE_BYTES {
                job.bytes_done.store(size, Ordering::Relaxed);
                probe
            } else {
                job.bytes_done.store(0, Ordering::Relaxed);
                let progress: Arc<dyn SftpProgress> =
                    Arc::new(JobSftpProgress { job: job.clone() });
                match client.read_bytes_with_progress(&remote_path, size, Some(progress)) {
                    Ok(bytes) => bytes,
                    Err(e) => {
                        if e.contains("cancelled") || job.is_cancelled() {
                            job.mark_cancelled();
                        } else {
                            job.fail(e);
                        }
                        return;
                    }
                }
            };
            if job.is_cancelled() {
                job.mark_cancelled();
                return;
            }
            job.stage.store(JOB_STAGE_DECODING, Ordering::Relaxed);
            if let Some(content) = decode_text_file(bytes) {
                let pages = split_text_pages(content);
                job.complete(OpenJobPayload::Text {
                    pages,
                    size,
                    modified,
                    remote: true,
                    path: remote_path,
                    client: Some(client),
                });
                return;
            }
        }
    }
    let temp_dir = std::env::temp_dir().join(format!("rsterm-open-{}", uuid::Uuid::new_v4()));
    if let Err(e) = std::fs::create_dir_all(&temp_dir) {
        job.fail(e.to_string());
        return;
    }
    let base = remote_path
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(&remote_path);
    let local_path = temp_dir.join(base);
    if job.is_cancelled() {
        let _ = std::fs::remove_dir_all(&temp_dir);
        job.mark_cancelled();
        return;
    }
    let progress: Arc<dyn SftpProgress> = Arc::new(JobSftpProgress { job: job.clone() });
    let label = format!("Downloading {base}");
    if let Err(e) =
        client.download_with_sftp_progress(&remote_path, &local_path, Some(progress), &label)
    {
        let _ = std::fs::remove_dir_all(&temp_dir);
        if e.contains("cancelled") || job.is_cancelled() {
            job.mark_cancelled();
        } else {
            job.fail(e);
        }
        return;
    }
    if job.is_cancelled() {
        let _ = std::fs::remove_dir_all(&temp_dir);
        job.mark_cancelled();
        return;
    }
    job.bytes_done.store(size, Ordering::Relaxed);
    job.complete(OpenJobPayload::External {
        local_path,
        remote_path,
        temp_dir,
        remote: true,
        size,
        modified,
    });
}

fn apply_monitor_result(
    monitor: &mut EditMonitor,
    result: Result<(u64, String), String>,
    remote: bool,
) {
    match result {
        Ok((size, modified)) => {
            let was_missing = monitor.missing;
            monitor.missing = false;
            let sig = (size, modified);
            if monitor.observed_sig.as_ref() != Some(&sig) {
                if monitor.observed_sig.is_some() || was_missing {
                    monitor.pending_event = Some("modified".into());
                }
                monitor.observed_sig = Some(sig);
            }
        }
        Err(e) => {
            let missing = !remote || {
                let lower = e.to_ascii_lowercase();
                lower.contains("no such file")
                    || lower.contains("not found")
                    || lower.contains("does not exist")
            };
            if missing && !monitor.missing {
                monitor.missing = true;
                monitor.observed_sig = None;
                monitor.pending_event = Some("deleted".into());
            }
        }
    }
}

fn poll_text_edit_monitors(
    sessions: &[SessionEntry],
    monitors: &mut HashMap<String, Arc<Mutex<EditMonitor>>>,
    monitor_remote: bool,
) -> Vec<TextEditEventData> {
    struct EditSnapshot {
        edit_id: String,
        session_id: String,
        name: String,
        remote: bool,
        path: String,
        client: Option<Arc<SftpClient>>,
    }
    let mut edits = Vec::new();
    for entry in sessions {
        match entry {
            SessionEntry::Files(fm) => {
                for edit in &fm.text_edits {
                    if monitors.contains_key(&edit.id) {
                        edits.push(EditSnapshot {
                            edit_id: edit.id.clone(),
                            session_id: fm.id.clone(),
                            name: edit.name.clone(),
                            remote: edit.remote,
                            path: edit.path.clone(),
                            client: edit.client.clone(),
                        });
                    }
                }
            }
            SessionEntry::Terminal(term) => {
                for edit in &term.core.text_edits {
                    if monitors.contains_key(&edit.id) {
                        edits.push(EditSnapshot {
                            edit_id: edit.id.clone(),
                            session_id: term.core.id.clone(),
                            name: edit.name.clone(),
                            remote: edit.remote,
                            path: edit.path.clone(),
                            client: edit.client.clone(),
                        });
                    }
                }
            }
        }
    }
    let live: HashSet<String> = edits.iter().map(|e| e.edit_id.clone()).collect();
    monitors.retain(|id, _| live.contains(id));
    let mut events = Vec::new();
    for edit in edits {
        let Some(monitor) = monitors.get(&edit.edit_id).cloned() else {
            continue;
        };
        let mut spawn_remote = false;
        let mut check_local = false;
        {
            let mut m = monitor.lock().unwrap();
            if m.muted {
                continue;
            }
            if edit.remote && !monitor_remote {
                m.pending_event = None;
                continue;
            }
            if let Some(kind) = m.pending_event.take() {
                events.push(TextEditEventData {
                    session_id: edit.session_id.clone(),
                    edit_id: edit.edit_id.clone(),
                    name: edit.name.clone(),
                    kind,
                    message: None,
                });
                continue;
            }
            if m.checking {
                continue;
            }
            let interval = if edit.remote {
                Duration::from_millis(1800)
            } else {
                Duration::from_millis(900)
            };
            if m.last_check.is_some_and(|t| t.elapsed() < interval) {
                continue;
            }
            m.last_check = Some(Instant::now());
            if edit.remote {
                m.checking = true;
                spawn_remote = true;
            } else {
                check_local = true;
            }
        }
        if spawn_remote {
            if let Some(client) = edit.client {
                let monitor = monitor.clone();
                let path = edit.path;
                std::thread::spawn(move || {
                    let result = remote_file_meta(&client, &path);
                    let mut m = monitor.lock().unwrap();
                    m.checking = false;
                    apply_monitor_result(&mut m, result, true);
                });
            } else if let Ok(mut m) = monitor.lock() {
                m.checking = false;
            }
        } else if check_local {
            let result = local_file_meta(Path::new(&edit.path));
            let mut m = monitor.lock().unwrap();
            apply_monitor_result(&mut m, result, false);
        }
    }
    events
}

// ───────────────────────────── terminal frame ─────────────────────────────

fn build_frame(term: &ActiveSession, profile: &TerminalProfile, revision: u64) -> TerminalFrame {
    let rows = term.view.grid_rows.max(1);
    let cols = term.view.grid_cols.max(1);
    let screen = &term.core.terminal.screen;
    let offset = term.view.scroll_offset.min(screen.max_scroll_offset(rows));
    let in_alt = screen.in_alternate_screen();
    let start = if in_alt {
        0
    } else {
        screen.viewport_virtual_start(rows, offset)
    };
    let max_scroll = screen.max_scroll_offset(rows);

    let mut cells = Vec::with_capacity(rows * cols);
    for row in 0..rows {
        let line = if in_alt {
            screen.line_at_virtual(row)
        } else {
            screen.line_at_virtual(start + row)
        };
        for col in 0..cols {
            let cell = line.and_then(|l| l.get(col)).copied().unwrap_or_default();
            let (fg, bg) = resolve_colors(&profile.theme, &cell, profile.bold_is_bright);
            let mut flags = 0u32;
            if cell.bold {
                flags |= 1 << 0;
            }
            if cell.italic {
                flags |= 1 << 1;
            }
            if cell.underline {
                flags |= 1 << 2;
            }
            if cell.blink {
                flags |= 1 << 3;
            }
            if cell.reverse {
                flags |= 1 << 4;
            }
            if cell.dim {
                flags |= 1 << 5;
            }
            if cell.strikethrough {
                flags |= 1 << 6;
            }
            if cell.wide_continuation {
                flags |= 1 << 7;
            }
            cells.push(TerminalCellData {
                code: cell.ch as u32,
                fg,
                bg,
                flags,
            });
        }
    }

    let cursor_row = screen.cursor_viewport_row(rows, offset);
    TerminalFrame {
        session_id: term.core.id.clone(),
        revision,
        rows: rows as u32,
        cols: cols as u32,
        cursor_row: cursor_row.map(|r| r as i32).unwrap_or(-1),
        cursor_col: if screen.cursor_x < cols {
            screen.cursor_x as i32
        } else {
            -1
        },
        cursor_visible: cursor_row.is_some() && screen.cursor_visible,
        scroll_offset: offset as u32,
        max_scroll_offset: max_scroll as u32,
        viewport_start: start as u32,
        alternate_screen: in_alt,
        bracketed_paste: screen.bracketed_paste_enabled(),
        mouse_reporting: screen.mouse_tracking_active(),
        app_cursor_keys: screen.application_cursor_keys(),
        title: screen.title.clone(),
        cwd: screen.cwd.clone(),
        bell_seq: screen.bell_seq,
        cells,
    }
}

fn resolve_colors(theme: &TerminalTheme, cell: &Cell, bold_is_bright: bool) -> (u32, u32) {
    let mut fg = resolve_color(theme, cell.fg, true);
    let mut bg = resolve_color(theme, cell.bg, false);
    if cell.bold
        && bold_is_bright
        && let Color::Indexed(i) = cell.fg
        && i < 8
    {
        fg = rgba_to_argb(theme.ansi_color(i + 8));
    }
    if cell.dim {
        fg = dim(fg);
    }
    if cell.reverse {
        std::mem::swap(&mut fg, &mut bg);
    }
    (fg, bg)
}

fn resolve_color(theme: &TerminalTheme, color: Color, is_fg: bool) -> u32 {
    match color {
        Color::Default => {
            if is_fg {
                rgba_to_argb(theme.fg)
            } else {
                rgba_to_argb(theme.bg)
            }
        }
        Color::Indexed(i) => rgba_to_argb(theme.indexed_color(i)),
        Color::Rgb(r, g, b) => 0xFF00_0000 | ((r as u32) << 16) | ((g as u32) << 8) | b as u32,
    }
}

fn dim(argb: u32) -> u32 {
    let a = argb & 0xFF00_0000;
    let r = ((argb >> 16) & 0xFF) * 2 / 3;
    let g = ((argb >> 8) & 0xFF) * 2 / 3;
    let b = (argb & 0xFF) * 2 / 3;
    a | (r << 16) | (g << 8) | b
}

fn rgba_to_argb(c: Rgba) -> u32 {
    ((c.a as u32) << 24) | ((c.r as u32) << 16) | ((c.g as u32) << 8) | c.b as u32
}

fn argb_to_rgba(v: u32) -> Rgba {
    Rgba {
        a: ((v >> 24) & 0xFF) as u8,
        r: ((v >> 16) & 0xFF) as u8,
        g: ((v >> 8) & 0xFF) as u8,
        b: (v & 0xFF) as u8,
    }
}

fn encode_mouse(screen: &Screen, button: u32, col: usize, row: usize, release: bool) -> Vec<u8> {
    if screen.mouse_sgr_encoding() {
        let suffix = if release { 'm' } else { 'M' };
        format!("\x1b[<{};{};{}{}", button, col + 1, row + 1, suffix).into_bytes()
    } else {
        let mut b = button;
        if release {
            b = b.saturating_add(3);
        }
        let cb = (b + 32).min(255) as u8;
        let cx = (col + 33).min(255) as u8;
        let cy = (row + 33).min(255) as u8;
        vec![0x1b, b'M', cb, cx, cy]
    }
}

// ───────────────────────────── files ─────────────────────────────

fn mark_pane_loading(fm: &mut FileManagerSession, pane: &str) {
    match pane_kind(pane) {
        Some(FileActivePane::Remote) => {
            if let Some(remote) = fm.remote.as_mut() {
                remote.loading = true;
            }
        }
        Some(FileActivePane::LeftLocal) => {
            if let Some(left) = fm.left_local.as_mut() {
                left.loading = true;
            }
        }
        Some(FileActivePane::Right) => fm.right.loading = true,
        None => {}
    }
}

const MAX_TEXT_FILE_BYTES: u64 = 200 * 1024 * 1024;
const TEXT_PROBE_BYTES: u64 = 64 * 1024;
const TEXT_PAGE_BYTES: usize = 128 * 1024;
#[cfg(test)]
const MAX_SEARCH_MATCHES: usize = 1000;

fn split_text_pages(content: String) -> Vec<String> {
    if content.is_empty() {
        return vec![String::new()];
    }
    let mut pages = Vec::new();
    let mut start = 0usize;
    while start < content.len() {
        let mut end = (start + TEXT_PAGE_BYTES).min(content.len());
        if end < content.len() {
            while end > start && !content.is_char_boundary(end) {
                end -= 1;
            }
            let floor = start + TEXT_PAGE_BYTES.saturating_sub(64 * 1024).max(1);
            if end > floor
                && let Some(pos) = content[start..end].rfind('\n')
            {
                let cut = start + pos + 1;
                if cut > start && cut <= end {
                    end = cut;
                }
            }
        }
        if end <= start {
            break;
        }
        pages.push(content[start..end].to_string());
        start = end;
    }
    if pages.is_empty() {
        pages.push(String::new());
    }
    pages
}

fn poll_external_opens(
    opens: &mut [ExternalOpenState],
    out: &mut Vec<ExternalOpenData>,
    changed_panes: &mut Vec<String>,
) {
    for open in opens {
        let (modified, signature) = match local_file_sig(&open.local_path) {
            Ok(sig) => {
                let changed = open
                    .local_baseline
                    .as_ref()
                    .is_none_or(|base| base.0 != sig.0 || base.1 != sig.1);
                (changed, sig_string(&sig))
            }
            Err(_) => (false, String::new()),
        };
        if modified
            && !open.remote
            && let Ok(sig) = local_file_sig(&open.local_path)
        {
            // Local external files are edited in place; acknowledge the change
            // once so the UI refreshes the pane without prompting.
            open.local_baseline = Some(sig);
            changed_panes.push(open.pane.clone());
        }
        out.push(ExternalOpenData {
            id: open.id.clone(),
            pane: open.pane.clone(),
            name: open.name.clone(),
            local_path: open.local_path.display().to_string(),
            remote: open.remote,
            modified,
            signature,
        });
    }
}

#[allow(clippy::too_many_arguments)]
fn build_text_edit(
    pane: &str,
    name: &str,
    remote: bool,
    path: String,
    client: Option<Arc<SftpClient>>,
    content: String,
    size: u64,
    modified: String,
) -> (TextEditState, u32, String) {
    let pages = split_text_pages(content);
    let first_page = pages.first().cloned().unwrap_or_default();
    let page_count = pages.len() as u32;
    let edit_id = uuid::Uuid::new_v4().to_string();
    let state = TextEditState {
        id: edit_id.clone(),
        pane: pane.to_string(),
        name: name.to_string(),
        remote,
        path,
        client,
        inner: Arc::new(Mutex::new(TextEditInner {
            pages,
            size,
            modified,
        })),
    };
    (state, page_count, first_page)
}

#[allow(clippy::too_many_arguments)]
fn register_text_edit(
    state: &Mutex<State>,
    id: &str,
    pane: &str,
    name: &str,
    remote: bool,
    path: String,
    client: Option<Arc<SftpClient>>,
    content: String,
    size: u64,
    modified: String,
) -> Result<(String, u32, String), String> {
    let (edit, page_count, first_page) =
        build_text_edit(pane, name, remote, path, client, content, size, modified);
    let edit_id = edit.id.clone();
    let mut st = state.lock().unwrap();
    let Some(fm) = find_files_mut(&mut st.sessions, id) else {
        return Err("file session not found".into());
    };
    fm.text_edits.push(edit);
    Ok((edit_id, page_count, first_page))
}

#[allow(clippy::too_many_arguments)]
fn register_terminal_text_edit(
    state: &Mutex<State>,
    id: &str,
    name: &str,
    remote: bool,
    path: String,
    client: Option<Arc<SftpClient>>,
    content: String,
    size: u64,
    modified: String,
) -> Result<(String, u32, String), String> {
    let (edit, page_count, first_page) = build_text_edit(
        "terminal", name, remote, path, client, content, size, modified,
    );
    let edit_id = edit.id.clone();
    let mut st = state.lock().unwrap();
    let Some(term) = find_terminal_mut(&mut st.sessions, id) else {
        return Err("terminal session not found".into());
    };
    term.core.text_edits.push(edit);
    Ok((edit_id, page_count, first_page))
}

#[derive(Clone, Copy)]
struct TextSearchOptions {
    case_sensitive: bool,
    whole_word: bool,
    regex: bool,
}

fn is_word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

#[cfg(test)]
fn search_text_page(
    page: &str,
    page_index: usize,
    query: &str,
    options: TextSearchOptions,
    matches: &mut Vec<TextSearchMatchData>,
    total: &mut u32,
) -> Result<(), String> {
    search_text_page_window(
        page,
        page_index,
        query,
        options,
        matches,
        total,
        0,
        MAX_SEARCH_MATCHES,
    )
}

#[allow(clippy::too_many_arguments)]
fn search_text_page_window(
    page: &str,
    page_index: usize,
    query: &str,
    options: TextSearchOptions,
    matches: &mut Vec<TextSearchMatchData>,
    total: &mut u32,
    offset: usize,
    limit: usize,
) -> Result<(), String> {
    if query.is_empty() {
        return Ok(());
    }
    let raw_pattern = if options.regex {
        query.to_string()
    } else {
        regex::escape(query)
    };
    let pattern = if options.case_sensitive {
        raw_pattern
    } else {
        format!("(?i){raw_pattern}")
    };
    let re = regex::Regex::new(&pattern).map_err(|e| format!("Invalid regex: {e}"))?;
    let mut byte_cursor = 0usize;
    let mut utf16_cursor = 0usize;
    for m in re.find_iter(page) {
        let start = m.start();
        let end = m.end();
        if start == end {
            continue;
        }
        if options.whole_word {
            let before_word = page[..start].chars().next_back().is_some_and(is_word_char);
            let after_word = page[end..].chars().next().is_some_and(is_word_char);
            if before_word || after_word {
                continue;
            }
        }
        if start < byte_cursor {
            continue;
        }
        utf16_cursor += page[byte_cursor..start]
            .chars()
            .map(char::len_utf16)
            .sum::<usize>();
        let match_len: usize = page[start..end].chars().map(char::len_utf16).sum();
        let match_index = *total as usize;
        *total = total.saturating_add(1);
        if match_index >= offset && matches.len() < limit {
            matches.push(TextSearchMatchData {
                page_index: page_index as u32,
                offset: utf16_cursor as u32,
                length: match_len as u32,
                preview: text_line_preview(page, start),
            });
        }
        utf16_cursor += match_len;
        byte_cursor = end;
    }
    Ok(())
}

fn text_line_preview(page: &str, byte_index: usize) -> String {
    let line_start = page[..byte_index].rfind('\n').map(|p| p + 1).unwrap_or(0);
    let line_end = page[byte_index..]
        .find('\n')
        .map(|p| byte_index + p)
        .unwrap_or(page.len());
    let line = page[line_start..line_end].trim_end_matches('\r');
    if line.chars().count() > 140 {
        format!("{}…", line.chars().take(139).collect::<String>())
    } else {
        line.to_string()
    }
}

fn split_stem_ext(name: &str) -> (String, String) {
    if let Some(dot) = name.rfind('.')
        && dot > 0
        && dot + 1 < name.len()
    {
        return (name[..dot].to_string(), name[dot..].to_string());
    }
    (name.to_string(), String::new())
}

fn local_drop_destination(
    dir: &Path,
    src: &Path,
    conflict: &str,
) -> Result<Option<PathBuf>, String> {
    let name = src
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "dropped".into());
    let candidate = dir.join(&name);
    if !candidate.exists() {
        return Ok(Some(candidate));
    }
    match conflict {
        "skip" => Ok(None),
        "overwrite" => {
            if candidate.is_dir() {
                std::fs::remove_dir_all(&candidate).map_err(|e| e.to_string())?;
            } else {
                std::fs::remove_file(&candidate).map_err(|e| e.to_string())?;
            }
            Ok(Some(candidate))
        }
        _ => {
            let (stem, ext) = split_stem_ext(&name);
            for index in 1..10_000u32 {
                let next = dir.join(format!("{stem} ({index}){ext}"));
                if !next.exists() {
                    return Ok(Some(next));
                }
            }
            Ok(Some(candidate))
        }
    }
}

fn copy_local_dir_recursive(src: &Path, dest: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dest).map_err(|e| e.to_string())?;
    for entry in std::fs::read_dir(src).map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let from = entry.path();
        let to = dest.join(entry.file_name());
        let meta = std::fs::metadata(&from).map_err(|e| e.to_string())?;
        if meta.is_dir() {
            copy_local_dir_recursive(&from, &to)?;
        } else {
            std::fs::copy(&from, &to).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

fn remote_drop_destination(
    client: &SftpClient,
    dir: &str,
    name: &str,
    conflict: &str,
) -> Result<Option<String>, String> {
    let candidate = join_remote(dir, name);
    if client.entry_info(&candidate).is_err() {
        return Ok(Some(candidate));
    }
    match conflict {
        "skip" => Ok(None),
        "overwrite" => {
            if client.remove(&candidate, true).is_err() {
                let _ = client.remove(&candidate, false);
            }
            Ok(Some(candidate))
        }
        _ => {
            let (stem, ext) = split_stem_ext(name);
            for index in 1..10_000u32 {
                let next = join_remote(dir, &format!("{stem} ({index}){ext}"));
                if client.entry_info(&next).is_err() {
                    return Ok(Some(next));
                }
            }
            Ok(Some(candidate))
        }
    }
}

enum FileSource {
    Local(PathBuf),
    Remote(Arc<SftpClient>, String),
}

fn resolve_file_source(
    fm: &FileManagerSession,
    pane: &str,
    name: &str,
) -> Result<FileSource, String> {
    match pane_kind(pane) {
        Some(FileActivePane::Remote) => {
            let remote = fm
                .remote
                .as_ref()
                .ok_or_else(|| "no remote pane".to_string())?;
            Ok(FileSource::Remote(
                Arc::clone(&remote.client),
                join_remote(&remote.cwd, name),
            ))
        }
        Some(FileActivePane::LeftLocal) => {
            let left = fm
                .left_local
                .as_ref()
                .ok_or_else(|| "no left pane".to_string())?;
            Ok(FileSource::Local(local_fs::join_path(&left.cwd, name)))
        }
        Some(FileActivePane::Right) => {
            Ok(FileSource::Local(local_fs::join_path(&fm.right.cwd, name)))
        }
        None => Err("unknown pane".into()),
    }
}

fn looks_binary_bytes(bytes: &[u8]) -> bool {
    if bytes.contains(&0) {
        return true;
    }
    let total = bytes.len();
    if total == 0 {
        return false;
    }
    let control = bytes
        .iter()
        .filter(|&&b| b < 0x20 && !matches!(b, b'\n' | b'\r' | b'\t'))
        .count();
    control * 20 > total
}

fn resolve_terminal_file_source(term: &ActiveSession, name: &str) -> Result<FileSource, String> {
    let cwd = term
        .core
        .files
        .effective_cwd()
        .ok_or_else(|| "current directory not ready".to_string())?
        .to_string();
    match term.core.conn_type {
        ConnectionType::Local => Ok(FileSource::Local(local_fs::join_path(
            Path::new(&cwd),
            name,
        ))),
        ConnectionType::Ssh => {
            let client = term
                .core
                .session_sftp
                .clone()
                .ok_or_else(|| "SFTP not connected".to_string())?;
            Ok(FileSource::Remote(client, join_remote(&cwd, name)))
        }
        _ => Err("this session has no filesystem".into()),
    }
}

fn decode_text_file(bytes: Vec<u8>) -> Option<String> {
    if bytes.len() as u64 > MAX_TEXT_FILE_BYTES {
        return None;
    }
    let mut text = String::from_utf8(bytes).ok()?;
    if text.contains('\0') {
        return None;
    }
    if text.starts_with('\u{feff}') {
        text.replace_range(0..'\u{feff}'.len_utf8(), "");
    }
    Some(text)
}

fn read_local_text(path: &Path, size: u64) -> Result<Option<String>, String> {
    use std::io::Read;
    if size > MAX_TEXT_FILE_BYTES {
        return Ok(None);
    }
    let mut file = std::fs::File::open(path).map_err(|e| e.to_string())?;
    let probe_len = size.min(TEXT_PROBE_BYTES) as usize;
    let mut bytes = vec![0u8; probe_len];
    file.read_exact(&mut bytes).map_err(|e| e.to_string())?;
    if looks_binary_bytes(&bytes) {
        return Ok(None);
    }
    file.read_to_end(&mut bytes).map_err(|e| e.to_string())?;
    Ok(decode_text_file(bytes))
}

fn read_remote_text(client: &SftpClient, path: &str, size: u64) -> Result<Option<String>, String> {
    if size > MAX_TEXT_FILE_BYTES {
        return Ok(None);
    }
    if size <= TEXT_PROBE_BYTES {
        let bytes = if size == 0 {
            Vec::new()
        } else {
            client.read_bytes(path, size)?
        };
        if looks_binary_bytes(&bytes) {
            return Ok(None);
        }
        return Ok(decode_text_file(bytes));
    }
    let probe = client.read_bytes(path, TEXT_PROBE_BYTES)?;
    if looks_binary_bytes(&probe) {
        return Ok(None);
    }
    let bytes = client.read_bytes(path, size)?;
    Ok(decode_text_file(bytes))
}

fn local_file_meta(path: &Path) -> Result<(u64, String), String> {
    let info = entry_info::local_entry_info(path)?;
    Ok((info.size, info.modified))
}

fn remote_file_meta(client: &SftpClient, path: &str) -> Result<(u64, String), String> {
    let info = client.entry_info(path)?;
    Ok((info.size, info.modified))
}

fn local_file_sig(path: &Path) -> Result<(u64, Option<std::time::SystemTime>), String> {
    let meta = std::fs::metadata(path).map_err(|e| e.to_string())?;
    Ok((meta.len(), meta.modified().ok()))
}

fn sig_string(sig: &(u64, Option<std::time::SystemTime>)) -> String {
    let nanos = sig
        .1
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{}:{nanos}", sig.0)
}

fn file_open_error(pane: &str, name: &str, message: &str) -> FileOpenData {
    FileOpenData {
        kind: "error".into(),
        pane: pane.to_string(),
        name: name.to_string(),
        message: Some(message.to_string()),
        ..Default::default()
    }
}

fn save_error(message: &str) -> FileSaveResultData {
    FileSaveResultData {
        ok: false,
        conflict: false,
        message: Some(message.to_string()),
        ..Default::default()
    }
}

fn refresh_file_panes(fm: &mut FileManagerSession) -> bool {
    let mut changed = false;
    if let Some(remote) = fm.remote.as_mut() {
        if remote
            .client
            .connection_error()
            .is_some_and(|_| remote.loading)
        {
            remote.loading = false;
            remote.error = remote.client.connection_error();
            changed = true;
        } else if remote.client.is_connected() {
            if remote.needs_home {
                if let Some(rx) = remote.home_pending.take() {
                    match rx.try_recv() {
                        Ok(Ok(home)) => {
                            remote.cwd = home.clone();
                            remote.path_edit = home;
                            remote.needs_home = false;
                            remote.loading = true;
                            remote.error = None;
                            changed = true;
                        }
                        Ok(Err(e)) => {
                            remote.error = Some(e);
                            remote.needs_home = false;
                            remote.loading = true;
                            changed = true;
                        }
                        Err(std::sync::mpsc::TryRecvError::Empty) => {
                            remote.home_pending = Some(rx);
                        }
                        Err(std::sync::mpsc::TryRecvError::Disconnected) => {
                            remote.needs_home = false;
                            remote.loading = false;
                            remote.error = Some("SFTP home request disconnected".into());
                            changed = true;
                        }
                    }
                } else if let Ok(rx) = remote.client.begin_home_dir() {
                    remote.home_pending = Some(rx);
                } else {
                    remote.needs_home = false;
                    remote.cwd = "/".to_string();
                    remote.path_edit = "/".to_string();
                    remote.loading = true;
                    changed = true;
                }
            }
            if remote.loading && !remote.needs_home {
                let matching_pending = remote
                    .list_pending
                    .as_ref()
                    .is_some_and(|(path, _)| path == &remote.cwd);
                if !matching_pending {
                    remote.list_pending = None;
                    if let Ok(rx) = remote.client.begin_list_dir(&remote.cwd) {
                        remote.list_pending = Some((remote.cwd.clone(), rx));
                    } else {
                        remote.loading = false;
                        remote.error = Some("SFTP thread stopped".into());
                        changed = true;
                    }
                }
                if let Some((path, rx)) = remote.list_pending.take() {
                    match rx.try_recv() {
                        Ok(Ok(entries)) => {
                            if path == remote.cwd {
                                remote.apply_listing(entries);
                                remote.error = None;
                                remote.loading = false;
                                if let Ok(disk_rx) = remote.client.begin_disk_usage(&remote.cwd) {
                                    remote.disk_pending = Some((path, disk_rx));
                                }
                            }
                            changed = true;
                        }
                        Ok(Err(e)) => {
                            if path == remote.cwd {
                                remote.error = Some(e);
                                remote.loading = false;
                            }
                            changed = true;
                        }
                        Err(std::sync::mpsc::TryRecvError::Empty) => {
                            remote.list_pending = Some((path, rx));
                        }
                        Err(std::sync::mpsc::TryRecvError::Disconnected) => {
                            remote.error = Some("SFTP list request disconnected".into());
                            remote.loading = false;
                            changed = true;
                        }
                    }
                }
            }
            if let Some((path, rx)) = remote.disk_pending.take() {
                match rx.try_recv() {
                    Ok(Ok((total, avail))) => {
                        if path == remote.cwd {
                            remote.storage_total = total;
                            remote.storage_avail = avail;
                            changed = true;
                        }
                    }
                    Ok(Err(_)) => {}
                    Err(std::sync::mpsc::TryRecvError::Empty) => {
                        remote.disk_pending = Some((path, rx));
                    }
                    Err(std::sync::mpsc::TryRecvError::Disconnected) => {}
                }
            }
        }
    }
    if let Some(left) = fm.left_local.as_mut() {
        maybe_auto_refresh_local_pane(left);
        changed = refresh_local_pane(left) || changed;
    }
    maybe_auto_refresh_local_pane(&mut fm.right);
    changed = refresh_local_pane(&mut fm.right) || changed;
    changed
}

fn refresh_local_pane(pane: &mut FilePaneState) -> bool {
    if !pane.loading {
        return false;
    }
    pane.loading = false;
    match local_fs::list_dir(&pane.cwd) {
        Ok(entries) => {
            pane.apply_listing(entries);
            pane.error = None;
        }
        Err(e) => pane.error = Some(e),
    }
    pane.dir_mtime = std::fs::metadata(&pane.cwd).and_then(|m| m.modified()).ok();
    pane.last_poll = Some(Instant::now());
    match entry_info::local_disk_usage(&pane.cwd) {
        Some((total, avail)) => {
            pane.storage_total = total;
            pane.storage_avail = avail;
        }
        None => {
            pane.storage_total = 0;
            pane.storage_avail = 0;
        }
    }
    true
}

/// Cheap directory change detection so external file creation/removal in a
/// local pane refreshes automatically without polling directory contents every
/// animation tick.
fn maybe_auto_refresh_local_pane(pane: &mut FilePaneState) {
    if pane.loading {
        return;
    }
    let now = Instant::now();
    if pane
        .last_poll
        .is_some_and(|last| now.duration_since(last) < std::time::Duration::from_millis(400))
    {
        return;
    }
    pane.last_poll = Some(now);
    let current = std::fs::metadata(&pane.cwd).and_then(|m| m.modified()).ok();
    match (pane.dir_mtime, current) {
        (Some(previous), Some(next)) if previous != next => pane.loading = true,
        (Some(_), None) => pane.loading = true,
        (None, Some(next)) => {
            pane.dir_mtime = Some(next);
            pane.loading = true;
        }
        _ => {}
    }
}

fn pane_kind(pane: &str) -> Option<FileActivePane> {
    match pane {
        "remote" => Some(FileActivePane::Remote),
        "left" => Some(FileActivePane::LeftLocal),
        "right" => Some(FileActivePane::Right),
        _ => None,
    }
}

fn pane_name(pane: FileActivePane) -> &'static str {
    match pane {
        FileActivePane::Remote => "remote",
        FileActivePane::LeftLocal => "left",
        FileActivePane::Right => "right",
    }
}

fn build_file_frame(fm: &FileManagerSession) -> FileManagerFrame {
    let mut panes = Vec::new();
    if let Some(remote) = fm.remote.as_ref() {
        panes.push(file_pane_data(
            "remote",
            &remote.cwd,
            &remote.entries,
            remote.error.as_deref(),
            remote.loading,
            &remote.sort_key,
            remote.sort_asc,
            &remote.filter,
            remote.show_hidden,
            remote.storage_total,
            remote.storage_avail,
        ));
    }
    if let Some(left) = fm.left_local.as_ref() {
        panes.push(local_pane_data("left", left));
    }
    panes.push(local_pane_data("right", &fm.right));

    let transfer_snap = fm.transfer.read_ui();
    FileManagerFrame {
        session_id: fm.id.clone(),
        title: fm.title.clone(),
        mode: match fm.mode {
            FileManagerMode::SshSftp => "ssh_sftp",
            FileManagerMode::LocalDual => "local_dual",
        }
        .into(),
        panes,
        active_pane: pane_name(fm.active_pane).into(),
        clipboard_count: fm
            .clipboard
            .as_ref()
            .map(|c| c.paths.len() as u32)
            .unwrap_or(0),
        clipboard_cut: fm
            .clipboard
            .as_ref()
            .map(|c| c.mode == FileClipboardMode::Cut)
            .unwrap_or(false),
        clipboard_from_remote: fm
            .clipboard
            .as_ref()
            .map(|c| c.from_remote)
            .unwrap_or(false),
        status: fm.status.clone(),
        transfer: TransferData {
            active: transfer_snap.active,
            progress: transfer_snap.progress as f64,
            label: transfer_snap.label,
            status_message: transfer_snap.status_message,
            failed: transfer_snap.failed,
            cancelled: transfer_snap.cancelled,
            queued: fm.transfer.queue.len() as u32,
            pending_files: transfer_snap.pending_files,
            files: transfer_snap
                .files
                .iter()
                .map(|file| super::types::TransferFileData {
                    name: file.name.clone(),
                    state: file.state.clone(),
                    progress: file.progress as f64,
                    bytes_done: file.bytes_done,
                    total_bytes: file.total_bytes,
                })
                .collect(),
            tasks: fm
                .transfer
                .task_entries()
                .into_iter()
                .map(|task| TransferTaskData {
                    id: task.id,
                    label: task.label,
                    state: task.state.as_str().into(),
                    progress: task.progress as f64,
                    message: task.message,
                })
                .collect(),
        },
    }
}

fn local_pane_data(name: &str, pane: &FilePaneState) -> FilePaneData {
    file_pane_data(
        name,
        &pane.cwd.display().to_string(),
        &pane.entries,
        pane.error.as_deref(),
        pane.loading,
        &pane.sort_key,
        pane.sort_asc,
        &pane.filter,
        pane.show_hidden,
        pane.storage_total,
        pane.storage_avail,
    )
}

#[allow(clippy::too_many_arguments)]
fn file_pane_data(
    name: &str,
    cwd: &str,
    entries: &[rsterm_fs::FileEntry],
    error: Option<&str>,
    loading: bool,
    sort_key: &rsterm_session_core::FileSortKey,
    sort_asc: bool,
    filter: &str,
    show_hidden: bool,
    storage_total: u64,
    storage_avail: u64,
) -> FilePaneData {
    FilePaneData {
        pane: name.into(),
        cwd: cwd.to_string(),
        entries: entries.iter().map(file_entry_data).collect(),
        error: error.map(str::to_string),
        loading,
        sort_key: match sort_key {
            rsterm_session_core::FileSortKey::Name => "name",
            rsterm_session_core::FileSortKey::Size => "size",
            rsterm_session_core::FileSortKey::Modified => "modified",
        }
        .into(),
        sort_asc,
        filter: filter.to_string(),
        show_hidden,
        exists: true,
        storage_total,
        storage_avail,
    }
}

fn entry_info_data(info: entry_info::EntryInfo) -> EntryInfoData {
    EntryInfoData {
        path: info.path,
        name: info.name,
        kind: info.kind,
        size: info.size,
        permissions: info.permissions,
        owner: info.owner,
        group: info.group,
        mode: info.mode,
        can_chmod: info.can_chmod,
        can_chown: info.can_chown,
        modified: info.modified,
    }
}

fn file_entry_data(e: &rsterm_fs::FileEntry) -> FileEntryData {
    file_entry_data_named(&e.name, e)
}

fn file_entry_data_named(name: &str, e: &rsterm_fs::FileEntry) -> FileEntryData {
    FileEntryData {
        name: name.to_string(),
        is_dir: e.is_dir,
        is_symlink: e.is_symlink,
        size: e.size,
        modified: e.modified.and_then(|t| {
            t.duration_since(std::time::UNIX_EPOCH)
                .ok()
                .map(|d| d.as_secs() as i64)
        }),
        permissions: e.permissions.clone(),
        owner: e.owner.clone(),
        group: e.group.clone(),
    }
}

fn split_path_input(input: &str, cwd: &str, remote: bool) -> (String, String) {
    let raw = input.trim();
    if raw.is_empty() {
        return (cwd.to_string(), String::new());
    }
    let ends_sep = raw.ends_with('/') || raw.ends_with('\\');
    if remote {
        let full = if raw.starts_with('/') {
            raw.to_string()
        } else {
            join_remote(cwd, raw)
        };
        let trimmed = full.trim_end_matches('/');
        if ends_sep {
            let parent = if trimmed.is_empty() { "/" } else { trimmed };
            return (parent.to_string(), String::new());
        }
        match trimmed.rsplit_once('/') {
            Some((parent, name)) => {
                let parent = if parent.is_empty() { "/" } else { parent };
                (parent.to_string(), name.to_string())
            }
            None => ("/".to_string(), trimmed.to_string()),
        }
    } else {
        let expanded = expand_local_home(raw);
        let path = Path::new(&expanded);
        let absolute = if path.is_absolute() {
            path.to_path_buf()
        } else {
            Path::new(cwd).join(path)
        };
        if ends_sep {
            return (absolute.display().to_string(), String::new());
        }
        match (absolute.parent(), absolute.file_name()) {
            (Some(parent), Some(name)) => (
                parent.display().to_string(),
                name.to_string_lossy().into_owned(),
            ),
            _ => (cwd.to_string(), String::new()),
        }
    }
}

fn expand_local_home(raw: &str) -> String {
    if raw == "~" {
        return rsterm_fs::home_dir().display().to_string();
    }
    if let Some(rest) = raw.strip_prefix("~/") {
        return rsterm_fs::home_dir().join(rest).display().to_string();
    }
    raw.to_string()
}

fn walk_local_search(
    root: &Path,
    dir: &Path,
    filter: &rsterm_session_core::ListingFilter,
    recursive: bool,
    cancel: &Arc<std::sync::atomic::AtomicBool>,
    out: &mut Vec<FileSearchResultData>,
    depth: usize,
) {
    if depth > 8 || out.len() >= 2000 || cancel.load(std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let Ok(entries) = local_fs::list_dir(dir) else {
        return;
    };
    for entry in entries {
        if cancel.load(std::sync::atomic::Ordering::Relaxed) {
            return;
        }
        if !filter.show_hidden && entry.name.starts_with('.') {
            continue;
        }
        let path = local_fs::join_path(dir, &entry.name);
        let relative = path
            .strip_prefix(root)
            .unwrap_or(&path)
            .to_string_lossy()
            .into_owned();
        if rsterm_session_core::name_matches(&entry.name, filter) {
            let parent_path = path
                .parent()
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_default();
            if !entry.is_dir || depth < 8 {
                out.push(FileSearchResultData {
                    name: entry.name.clone(),
                    relative_path: relative.clone(),
                    path: path.to_string_lossy().into_owned(),
                    parent_path,
                    is_dir: entry.is_dir,
                    size: entry.size,
                    modified: entry
                        .modified
                        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                        .map(|d| d.as_secs() as i64),
                });
            }
            if out.len() >= 2000 {
                return;
            }
        }
        if entry.is_dir && recursive {
            walk_local_search(root, &path, filter, true, cancel, out, depth + 1);
        }
    }
}

fn walk_remote_search(
    client: &SftpClient,
    root: &str,
    dir: &str,
    filter: &rsterm_session_core::ListingFilter,
    recursive: bool,
    cancel: &Arc<std::sync::atomic::AtomicBool>,
    out: &mut Vec<FileSearchResultData>,
    depth: usize,
) {
    if depth > 6 || out.len() >= 1000 || cancel.load(std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let Ok(entries) = client.list_dir(dir) else {
        return;
    };
    for entry in entries {
        if cancel.load(std::sync::atomic::Ordering::Relaxed) {
            return;
        }
        if !filter.show_hidden && entry.name.starts_with('.') {
            continue;
        }
        let path = join_remote(dir, &entry.name);
        if rsterm_session_core::name_matches(&entry.name, filter) {
            let relative = path
                .strip_prefix(root)
                .unwrap_or(&path)
                .trim_start_matches('/')
                .to_string();
            let parent_path = path
                .rsplit_once('/')
                .map(|(parent, _)| {
                    if parent.is_empty() {
                        "/".to_string()
                    } else {
                        parent.to_string()
                    }
                })
                .unwrap_or_else(|| root.to_string());
            out.push(FileSearchResultData {
                name: entry.name.clone(),
                relative_path: relative,
                path: path.clone(),
                parent_path,
                is_dir: entry.is_dir,
                size: entry.size,
                modified: entry
                    .modified
                    .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|d| d.as_secs() as i64),
            });
            if out.len() >= 1000 {
                return;
            }
        }
        if entry.is_dir && recursive {
            walk_remote_search(client, root, &path, filter, true, cancel, out, depth + 1);
        }
    }
}

// ───────────────────────────── DTO mapping ─────────────────────────────

fn ok_result() -> OpResult {
    OpResult {
        ok: true,
        message: None,
        id: None,
    }
}

fn err_result(message: impl Into<String>) -> OpResult {
    OpResult {
        ok: false,
        message: Some(message.into()),
        id: None,
    }
}

fn resolve_profile_or_default(profiles: &[TerminalProfile], id: Option<&str>) -> TerminalProfile {
    if profiles.is_empty() {
        return TerminalProfile::default();
    }
    resolve_profile(profiles, id).clone()
}

fn prefs_to_data(p: &rsterm_data::prefs::Prefs) -> PrefsData {
    PrefsData {
        language: match p.general.language {
            Language::System => "system",
            Language::ZhCN => "zh_cn",
            Language::En => "en",
        }
        .into(),
        ui_theme: match p.appearance.ui_theme {
            UiTheme::System => "system",
            UiTheme::Light => "light",
            UiTheme::Dark => "dark",
        }
        .into(),
        input_mode: match p.general.input_mode {
            InputInteractionMode::Pointer => "pointer",
            InputInteractionMode::Touch => "touch",
        }
        .into(),
        monitor_remote_files: p.general.monitor_remote_files,
        text_open_mode: match p.general.text_open_mode {
            TextOpenMode::Internal => "internal",
            TextOpenMode::External => "external",
        }
        .into(),
        editor_font_size: p.general.editor_font_size as f64,
        editor_show_search: p.general.editor_show_search,
        editor_word_wrap: p.general.editor_word_wrap,
        editor_search_width: p.general.editor_search_width as f64,
        file_view_mode: match p.file_manager.view_mode {
            PrefsFileViewMode::List => "list",
            PrefsFileViewMode::Details => "details",
            PrefsFileViewMode::Grid
            | PrefsFileViewMode::IconsSmall
            | PrefsFileViewMode::IconsLarge => "grid",
        }
        .into(),
        file_pane_layout: match p.file_manager.pane_layout {
            PrefsFilePaneLayout::Single => "single",
            PrefsFilePaneLayout::Dual => "dual",
        }
        .into(),
        file_show_hidden: p.file_manager.show_hidden,
        terminal_status_bar: p.chrome.terminal_status_bar,
        file_drag_mode: match p.file_manager.drag_mode {
            PrefsFileDragMode::Copy => "copy",
            PrefsFileDragMode::Move => "move",
        }
        .into(),
        pane_accent_colors: p
            .appearance
            .pane_accent_colors
            .iter()
            .map(|c| 0xFF00_0000 | ((c[0] as u32) << 16) | ((c[1] as u32) << 8) | c[2] as u32)
            .collect(),
        function_pane_width: p.chrome.function_pane_width.map(|v| v as f64),
        config_dir: rsterm_data::config_dir()
            .map(|p| p.display().to_string())
            .unwrap_or_default(),
        shortcuts: p
            .shortcuts
            .overrides
            .iter()
            .map(|(action, chord)| ShortcutData {
                action: action.clone(),
                chord: chord.clone(),
            })
            .collect(),
    }
}

fn apply_prefs_data(p: &mut rsterm_data::prefs::Prefs, d: &PrefsData) {
    p.general.language = match d.language.as_str() {
        "zh_cn" => Language::ZhCN,
        "en" => Language::En,
        _ => Language::System,
    };
    p.appearance.ui_theme = match d.ui_theme.as_str() {
        "light" => UiTheme::Light,
        "dark" => UiTheme::Dark,
        _ => UiTheme::System,
    };
    p.general.input_mode = if d.input_mode == "touch" {
        InputInteractionMode::Touch
    } else {
        InputInteractionMode::Pointer
    };
    p.general.monitor_remote_files = d.monitor_remote_files;
    p.general.text_open_mode = if d.text_open_mode == "external" {
        TextOpenMode::External
    } else {
        TextOpenMode::Internal
    };
    p.general.editor_font_size = d.editor_font_size.clamp(8.0, 32.0) as f32;
    p.general.editor_show_search = d.editor_show_search;
    p.general.editor_word_wrap = d.editor_word_wrap;
    p.general.editor_search_width = d.editor_search_width.clamp(160.0, 720.0) as f32;
    p.file_manager = FileManagerPrefs {
        view_mode: match d.file_view_mode.as_str() {
            "grid" | "icons_small" | "icons_large" => PrefsFileViewMode::Grid,
            "details" => PrefsFileViewMode::Details,
            _ => PrefsFileViewMode::List,
        },
        pane_layout: if d.file_pane_layout == "single" {
            PrefsFilePaneLayout::Single
        } else {
            PrefsFilePaneLayout::Dual
        },
        show_hidden: d.file_show_hidden,
        drag_mode: if d.file_drag_mode == "move" {
            PrefsFileDragMode::Move
        } else {
            PrefsFileDragMode::Copy
        },
    };
    p.appearance.pane_accent_colors = d
        .pane_accent_colors
        .iter()
        .map(|v| {
            [
                ((v >> 16) & 0xFF) as u8,
                ((v >> 8) & 0xFF) as u8,
                (v & 0xFF) as u8,
            ]
        })
        .collect();
    p.chrome.function_pane_width = d.function_pane_width.map(|v| v as f32);
    p.chrome.terminal_status_bar = d.terminal_status_bar;
    p.shortcuts.overrides = d
        .shortcuts
        .iter()
        .map(|s| (s.action.clone(), s.chord.clone()))
        .collect();
}

fn connection_to_data(c: &SavedConnection) -> ConnectionData {
    let mut env_vars: Vec<EnvVarData> = c
        .env_vars
        .iter()
        .map(|(k, v)| EnvVarData {
            key: k.clone(),
            value: v.clone(),
        })
        .collect();
    env_vars.sort_by(|a, b| a.key.cmp(&b.key));
    ConnectionData {
        id: c.id.clone(),
        name: c.name.clone(),
        conn_type: c.conn_type.as_str().to_string(),
        favorite: c.favorite,
        last_connected: c.last_connected.clone(),
        shell: c.shell.clone(),
        working_dir: c.working_dir.clone(),
        ssh_host: c.ssh_host.clone(),
        ssh_port: c.ssh_port.map(|p| p as u32),
        ssh_user: c.ssh_user.clone(),
        ssh_password: c.ssh_password.clone(),
        auth_user_id: c.auth_user_id.clone(),
        profile_id: c.profile_id.clone(),
        env_vars,
        serial_port: c.serial_port.clone(),
        serial_baud: c.serial_baud,
        ble_device: c.ble_device.clone(),
    }
}

fn connection_from_data(d: &ConnectionData) -> SavedConnection {
    let conn_type = match d.conn_type.as_str() {
        "ssh" => ConnectionType::Ssh,
        "serial" => ConnectionType::Serial,
        "ble" => ConnectionType::Ble,
        _ => ConnectionType::Local,
    };
    SavedConnection {
        id: d.id.clone(),
        name: d.name.clone(),
        conn_type,
        favorite: d.favorite,
        last_connected: d.last_connected.clone(),
        shell: d.shell.clone(),
        working_dir: d.working_dir.clone(),
        ssh_host: d.ssh_host.clone(),
        ssh_port: d.ssh_port.map(|p| p.min(u16::MAX as u32) as u16),
        ssh_user: d.ssh_user.clone(),
        ssh_password: d.ssh_password.clone(),
        auth_user_id: d.auth_user_id.clone(),
        profile_id: d.profile_id.clone(),
        env_vars: d
            .env_vars
            .iter()
            .filter(|e| !e.key.trim().is_empty())
            .map(|e| (e.key.clone(), e.value.clone()))
            .collect::<HashMap<_, _>>(),
        serial_port: d.serial_port.clone(),
        serial_baud: d.serial_baud,
        ble_device: d.ble_device.clone(),
    }
}

fn theme_to_data(t: &TerminalTheme) -> ThemeColors {
    ThemeColors {
        bg: rgba_to_argb(t.bg),
        fg: rgba_to_argb(t.fg),
        cursor: rgba_to_argb(t.cursor),
        selection: rgba_to_argb(t.selection),
        scrollbar_thumb: rgba_to_argb(t.scrollbar_thumb),
        scrollbar_thumb_hover: rgba_to_argb(t.scrollbar_thumb_hover),
        black: rgba_to_argb(t.black),
        red: rgba_to_argb(t.red),
        green: rgba_to_argb(t.green),
        yellow: rgba_to_argb(t.yellow),
        blue: rgba_to_argb(t.blue),
        magenta: rgba_to_argb(t.magenta),
        cyan: rgba_to_argb(t.cyan),
        white: rgba_to_argb(t.white),
        bright_black: rgba_to_argb(t.bright_black),
        bright_red: rgba_to_argb(t.bright_red),
        bright_green: rgba_to_argb(t.bright_green),
        bright_yellow: rgba_to_argb(t.bright_yellow),
        bright_blue: rgba_to_argb(t.bright_blue),
        bright_magenta: rgba_to_argb(t.bright_magenta),
        bright_cyan: rgba_to_argb(t.bright_cyan),
        bright_white: rgba_to_argb(t.bright_white),
    }
}

fn theme_from_data(t: &ThemeColors) -> TerminalTheme {
    TerminalTheme {
        bg: argb_to_rgba(t.bg),
        fg: argb_to_rgba(t.fg),
        cursor: argb_to_rgba(t.cursor),
        selection: argb_to_rgba(t.selection),
        scrollbar_thumb: argb_to_rgba(t.scrollbar_thumb),
        scrollbar_thumb_hover: argb_to_rgba(t.scrollbar_thumb_hover),
        black: argb_to_rgba(t.black),
        red: argb_to_rgba(t.red),
        green: argb_to_rgba(t.green),
        yellow: argb_to_rgba(t.yellow),
        blue: argb_to_rgba(t.blue),
        magenta: argb_to_rgba(t.magenta),
        cyan: argb_to_rgba(t.cyan),
        white: argb_to_rgba(t.white),
        bright_black: argb_to_rgba(t.bright_black),
        bright_red: argb_to_rgba(t.bright_red),
        bright_green: argb_to_rgba(t.bright_green),
        bright_yellow: argb_to_rgba(t.bright_yellow),
        bright_blue: argb_to_rgba(t.bright_blue),
        bright_magenta: argb_to_rgba(t.bright_magenta),
        bright_cyan: argb_to_rgba(t.bright_cyan),
        bright_white: argb_to_rgba(t.bright_white),
    }
}

fn profile_to_data(p: &TerminalProfile) -> ProfileData {
    ProfileData {
        id: p.id.clone(),
        name: p.name.clone(),
        description: p.description.clone(),
        terminal_font: p.terminal_font.clone(),
        font_size: p.font_size as f64,
        line_spacing: p.line_spacing as f64,
        cell_width_scale: p.cell_width_scale as f64,
        theme: theme_to_data(&p.theme),
        cursor_style: cursor_style_str(p.cursor_style).into(),
        bold_is_bright: p.bold_is_bright,
        scrollback_lines: p.scrollback_lines as u32,
        terminal_type: terminal_type_str(p.terminal_type).into(),
        bell: bell_str(p.bell).into(),
        enable_bracketed_paste: p.enable_bracketed_paste,
        enable_sgr_mouse: p.enable_sgr_mouse,
        auto_wrap: p.auto_wrap,
        word_separators: p.word_separators.clone(),
        keyboard_mode: match p.keyboard_mode {
            KeyboardMode::Full => "full",
            KeyboardMode::Special => "special",
        }
        .into(),
        is_default: p.is_default,
    }
}

fn profile_from_data(d: &ProfileData) -> TerminalProfile {
    TerminalProfile {
        id: d.id.clone(),
        name: d.name.clone(),
        description: d.description.clone(),
        terminal_font: d.terminal_font.clone(),
        font_size: d.font_size as f32,
        line_spacing: d.line_spacing as f32,
        cell_width_scale: d.cell_width_scale as f32,
        theme: theme_from_data(&d.theme),
        cursor_style: cursor_style_from_str(&d.cursor_style),
        bold_is_bright: d.bold_is_bright,
        scrollback_lines: d.scrollback_lines as usize,
        terminal_type: terminal_type_from_str(&d.terminal_type),
        bell: bell_from_str(&d.bell),
        enable_bracketed_paste: d.enable_bracketed_paste,
        enable_sgr_mouse: d.enable_sgr_mouse,
        auto_wrap: d.auto_wrap,
        word_separators: d.word_separators.clone(),
        keyboard_mode: if d.keyboard_mode == "special" {
            KeyboardMode::Special
        } else {
            KeyboardMode::Full
        },
        is_default: d.is_default,
    }
}

fn now_secs() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

fn ssh_key_to_data(key: &SshKey) -> SshKeyData {
    SshKeyData {
        id: key.id.clone(),
        name: key.name.clone(),
        algorithm: key.algorithm.clone(),
        fingerprint: key.fingerprint.clone(),
        public_key: key.public_key.clone(),
        encrypted: key.encrypted,
        passphrase_saved: key.passphrase_saved,
        passphrase_ready: !key.encrypted || key.passphrase.is_some(),
    }
}

fn sort_ssh_keys(keys: &mut [SshKey]) {
    keys.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then_with(|| a.created_at.cmp(&b.created_at))
    });
}

fn migrate_legacy_auth_users(persist: &Persist) {
    for legacy in persist.list_legacy_auth_user_keys() {
        let name = format!("{} key", legacy.user_name.trim());
        let material = match ssh_keys::import_key_material(
            &legacy.private_key,
            None,
            legacy.key_passphrase.as_deref(),
            &name,
        ) {
            Ok(material) => material,
            Err(e) => {
                log::warn!(
                    "legacy SSH key migration failed for user {}: {e}",
                    legacy.user_name
                );
                continue;
            }
        };
        let encrypted = material.passphrase.is_some();
        let key = SshKey::new(
            &name,
            &material.algorithm,
            &material.public_key,
            &material.private_key,
            material.passphrase.as_deref(),
            encrypted,
            &material.fingerprint,
        );
        if let Err(e) = persist.link_legacy_auth_user_key(&legacy.user_id, &key) {
            log::warn!(
                "legacy SSH key migration persist failed for user {}: {e}",
                legacy.user_name
            );
        }
    }
}

fn user_to_data(u: &AuthUser) -> UserData {
    UserData {
        id: u.id.clone(),
        name: u.name.clone(),
        username: u.username.clone(),
        password: u.password.clone(),
        ssh_key_id: u.ssh_key_id.clone(),
    }
}

fn user_from_data(d: &UserData) -> AuthUser {
    AuthUser {
        id: d.id.clone(),
        name: d.name.trim().to_string(),
        username: d.username.trim().to_string(),
        password: d.password.clone().filter(|password| !password.is_empty()),
        ssh_key_id: d
            .ssh_key_id
            .clone()
            .filter(|key_id| !key_id.trim().is_empty()),
    }
}

fn command_to_data(c: &FavoriteCommand) -> CommandData {
    CommandData {
        id: c.id.clone(),
        name: c.name.clone(),
        command: c.command.clone(),
        auto_execute: c.auto_execute,
        sort_order: c.sort_order,
    }
}

fn command_from_data(d: &CommandData) -> FavoriteCommand {
    FavoriteCommand {
        id: d.id.clone(),
        name: d.name.clone(),
        command: d.command.clone(),
        auto_execute: d.auto_execute,
        sort_order: d.sort_order,
    }
}

fn cursor_style_str(s: CursorStyle) -> &'static str {
    match s {
        CursorStyle::Bar => "bar",
        CursorStyle::Block => "block",
        CursorStyle::Underline => "underline",
        CursorStyle::BarBlink => "bar_blink",
        CursorStyle::BlockBlink => "block_blink",
        CursorStyle::UnderlineBlink => "underline_blink",
    }
}

fn cursor_style_from_str(s: &str) -> CursorStyle {
    match s {
        "block" => CursorStyle::Block,
        "underline" => CursorStyle::Underline,
        "bar_blink" => CursorStyle::BarBlink,
        "block_blink" => CursorStyle::BlockBlink,
        "underline_blink" => CursorStyle::UnderlineBlink,
        _ => CursorStyle::Bar,
    }
}

fn terminal_type_str(t: TerminalType) -> &'static str {
    match t {
        TerminalType::Xterm256 => "xterm256",
        TerminalType::Xterm => "xterm",
        TerminalType::Screen256 => "screen256",
        TerminalType::Screen => "screen",
        TerminalType::Tmux256 => "tmux256",
        TerminalType::Tmux => "tmux",
    }
}

fn terminal_type_from_str(s: &str) -> TerminalType {
    match s {
        "xterm" => TerminalType::Xterm,
        "screen256" => TerminalType::Screen256,
        "screen" => TerminalType::Screen,
        "tmux256" => TerminalType::Tmux256,
        "tmux" => TerminalType::Tmux,
        _ => TerminalType::Xterm256,
    }
}

fn bell_str(b: BellStyle) -> &'static str {
    match b {
        BellStyle::Off => "off",
        BellStyle::Visual => "visual",
        BellStyle::Audible => "audible",
        BellStyle::Both => "both",
    }
}

fn bell_from_str(s: &str) -> BellStyle {
    match s {
        "off" => BellStyle::Off,
        "audible" => BellStyle::Audible,
        "both" => BellStyle::Both,
        _ => BellStyle::Visual,
    }
}

fn status_to_data(s: &RemoteStatus) -> RemoteStatusData {
    let first_disk = s.disk.first();
    RemoteStatusData {
        hostname: s.hostname.clone(),
        cwd: s.cwd.clone(),
        cpu_load1: s.cpu.as_ref().map(|c| c.load1).unwrap_or(0.0),
        cpu_load5: s.cpu.as_ref().map(|c| c.load5).unwrap_or(0.0),
        cpu_load15: s.cpu.as_ref().map(|c| c.load15).unwrap_or(0.0),
        cpu_usage_percent: s.cpu.as_ref().and_then(|c| c.usage_percent),
        mem_total: s.mem.as_ref().map(|m| m.total).unwrap_or(0),
        mem_used: s.mem.as_ref().map(|m| m.used).unwrap_or(0),
        mem_avail: s.mem.as_ref().map(|m| m.avail).unwrap_or(0),
        disk_mount: first_disk.map(|d| d.mount.clone()),
        disk_total: first_disk.map(|d| d.total).unwrap_or(0),
        disk_avail: first_disk.map(|d| d.avail).unwrap_or(0),
        disks: s
            .disk
            .iter()
            .map(|d| DiskStatusData {
                mount: d.mount.clone(),
                total: d.total,
                avail: d.avail,
            })
            .collect(),
        uptime_secs: s.uptime_secs,
    }
}

#[cfg(test)]
mod tests {
    use super::{
        EditMonitor, MAX_TEXT_FILE_BYTES, TEXT_PAGE_BYTES, TextSearchOptions, apply_monitor_result,
        decode_text_file, expand_local_home, looks_binary_bytes, search_text_page,
        split_path_input, split_text_pages,
    };

    #[test]
    fn text_pages_split_and_search_offsets() {
        let mut content = "a".repeat(TEXT_PAGE_BYTES);
        content.push_str("\n中文hello\n");
        let pages = split_text_pages(content.clone());
        assert!(pages.len() >= 2);
        assert_eq!(pages.concat(), content);
        assert!(pages.iter().all(|p| p.len() <= TEXT_PAGE_BYTES));

        let mut matches = Vec::new();
        let mut total = 0;
        search_text_page(
            "中文hello",
            2,
            "hello",
            TextSearchOptions {
                case_sensitive: true,
                whole_word: false,
                regex: false,
            },
            &mut matches,
            &mut total,
        )
        .unwrap();
        assert_eq!(total, 1);
        assert_eq!(matches[0].page_index, 2);
        assert_eq!(matches[0].offset, 2);
        assert_eq!(matches[0].length, 5);

        matches.clear();
        total = 0;
        search_text_page(
            "Hello hello",
            0,
            "hello",
            TextSearchOptions {
                case_sensitive: false,
                whole_word: false,
                regex: false,
            },
            &mut matches,
            &mut total,
        )
        .unwrap();
        assert_eq!(total, 2);
        assert_eq!(matches[1].offset, 6);
    }

    #[test]
    fn text_detection_supports_large_files_and_rejects_binary() {
        assert_eq!(MAX_TEXT_FILE_BYTES, 200 * 1024 * 1024);
        assert!(looks_binary_bytes(b"abc\0def"));
        assert!(looks_binary_bytes(&[1, 2, 3, 4, 5, 6, 7, 8, 9, 10]));
        assert!(!looks_binary_bytes(b"hello\n\tworld"));
        assert_eq!(
            decode_text_file("\u{feff}hello".as_bytes().to_vec()).as_deref(),
            Some("hello")
        );
        assert!(decode_text_file(vec![0xff, 0xfe]).is_none());
        assert!(decode_text_file(b"abc\0def".to_vec()).is_none());
    }

    #[test]
    fn split_remote_path_at_last_slash() {
        let (parent, prefix) = split_path_input("/var/lo", "/home/user", true);
        assert_eq!(parent, "/var");
        assert_eq!(prefix, "lo");
    }

    #[test]
    fn split_remote_relative_path_uses_cwd() {
        let (parent, prefix) = split_path_input("sub/file", "/home/user", true);
        assert_eq!(parent, "/home/user/sub");
        assert_eq!(prefix, "file");
    }

    #[test]
    fn split_local_relative_path_uses_cwd() {
        let (parent, prefix) = split_path_input("sub/file", "/tmp", false);
        assert_eq!(parent, "/tmp/sub");
        assert_eq!(prefix, "file");
    }

    #[test]
    fn expand_home_prefix() {
        let expanded = expand_local_home("~/docs");
        assert!(expanded.ends_with("/docs"));
        assert!(!expanded.starts_with('~'));
    }
    #[test]
    fn monitor_events_emit_once_per_change_and_reset_baseline() {
        let mut monitor = EditMonitor {
            source_key: "remote:test".into(),
            session_id: "s1".into(),
            last_check: None,
            checking: false,
            observed_sig: Some((10, "t1".into())),
            pending_event: None,
            missing: false,
            muted: false,
        };
        apply_monitor_result(&mut monitor, Ok((11, "t2".into())), true);
        assert_eq!(monitor.pending_event.take().as_deref(), Some("modified"));
        assert_eq!(monitor.observed_sig, Some((11, "t2".into())));
        apply_monitor_result(&mut monitor, Ok((11, "t2".into())), true);
        assert!(monitor.pending_event.is_none());

        apply_monitor_result(&mut monitor, Err("no such file".into()), true);
        assert_eq!(monitor.pending_event.take().as_deref(), Some("deleted"));
        assert!(monitor.missing);
        apply_monitor_result(&mut monitor, Err("connection timeout".into()), true);
        assert!(monitor.pending_event.is_none());
        apply_monitor_result(&mut monitor, Ok((11, "t2".into())), true);
        assert_eq!(monitor.pending_event.take().as_deref(), Some("modified"));
        assert!(!monitor.missing);
    }
    #[test]
    fn search_supports_whole_word_case_and_regex() {
        let mut matches = Vec::new();
        let mut total = 0;
        search_text_page(
            "cat scatter Cat",
            0,
            "cat",
            TextSearchOptions {
                case_sensitive: true,
                whole_word: true,
                regex: false,
            },
            &mut matches,
            &mut total,
        )
        .unwrap();
        assert_eq!(total, 1);
        assert_eq!(matches.len(), 1);
        assert_eq!(matches[0].offset, 0);

        matches.clear();
        total = 0;
        search_text_page(
            "cat scatter Cat",
            0,
            "cat",
            TextSearchOptions {
                case_sensitive: false,
                whole_word: true,
                regex: false,
            },
            &mut matches,
            &mut total,
        )
        .unwrap();
        assert_eq!(total, 2);

        matches.clear();
        total = 0;
        search_text_page(
            "abc 123 def 456",
            0,
            r"\d+",
            TextSearchOptions {
                case_sensitive: true,
                whole_word: false,
                regex: true,
            },
            &mut matches,
            &mut total,
        )
        .unwrap();
        assert_eq!(total, 2);
        assert!(matches[1].offset > matches[0].offset);

        assert!(
            search_text_page(
                "abc",
                0,
                "(",
                TextSearchOptions {
                    case_sensitive: true,
                    whole_word: false,
                    regex: true,
                },
                &mut matches,
                &mut total,
            )
            .is_err()
        );
    }
}

//! The headless runtime exposed to Flutter through flutter_rust_bridge.
//!
//! One [`Engine`] owns persisted config, the saved-connection catalogue, and
//! every live terminal / file-manager session. Flutter polls `tick()` and then
//! asks for terminal frames or file-manager snapshots.
//!
//! The implementation is split into focused child modules:
//! `catalog` / `key_management` (persisted entities), `sessions` (lifecycle and
//! tick), `terminal` (frames and input), `open_files` / `open_jobs` (async file
//! opening), `sidebar_files` / `file_manager` / `file_operations` /
//! `file_editor` (file workflows), `monitor`, `dto` (mapping) and helper
//! modules for terminal/frame/file layout logic.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex, Once, OnceLock};
use std::time::{Duration, Instant};

use rsterm_config::{
    BellStyle, CursorStyle, KeyboardMode, Language, Rgba, TerminalTheme, TerminalType, UiTheme,
};
use rsterm_connection::{ConnectionPortKind, ConnectionState, enumeration, ssh_keys};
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
use rsterm_highlight::SyntaxPalette;
use rsterm_remote::status::{MetricsEvent, RemoteStatus};
use rsterm_session_core::{
    ActiveSession, CellPos, ConflictPolicy, ConnectionViewAction, ExternalOpenState,
    FileActivePane, FileClipboard, FileClipboardMode, FileManagerMode, FileManagerSession,
    FilePaneState, PasteTarget, TextEditInner, TextEditState, TextSearchCache, apply_transfer_done,
    connect_params, drain_connection_budgeted, extract_range_text, tick_session_files,
};

use super::types::{
    AppCapabilities, BootstrapData, CommandCompletion, CommandData, ConnectionData,
    DirectoryPreviewData, DiskStatusData, EditorSnapshotData, EntryInfoData, EnvVarData,
    ExternalOpenData, FileDragChunkData, FileDragData, FileDragStreamData, FileEntryData,
    FileManagerFrame, FileOpenData, FileOpenJobData, FileOpenStartData, FilePaneData,
    FileSaveResultData, FileSearchResultData, HostKeyPromptData, ImportedThemeData, MetricsPoint,
    MonitorData, OpResult, PortInfo, PrefsData, ProfileData, RemoteStatusData, RuntimeDelta,
    SerialPortData, SessionFilesData, SessionInfo, ShortcutData, SshKeyData, SyntaxPaletteData,
    SystemSshKeyData, TerminalBidiRowData, TerminalBidiRunData, TerminalCellData,
    TerminalClusterData, TerminalFrame, TerminalImageData, TerminalLinkData,
    TextEditApplyResultData, TextEditEventData, TextEditOperationData, TextHighlightData,
    TextHighlightSpanData, TextPageData, TextSearchMatchData, TextSearchResultData, ThemeColors,
    TransferData, TransferTaskData, UserData,
};

use crate::lock_recover::LockRecover;
use crate::runtime_wake::{RuntimeWake, attach_runtime_wake_for};
#[allow(unused_imports)]
pub(super) use rsterm_engine::file_jobs::{
    FileOpenJob, FileSource, JOB_STAGE_CANCELLED, JOB_STAGE_DECODING, JOB_STAGE_DONE,
    JOB_STAGE_ERROR, JOB_STAGE_PREPARING, JOB_STAGE_READING, JobSftpProgress,
    MAX_CONCURRENT_OPEN_JOBS, OPEN_JOB_IDLE_TIMEOUT, OPEN_JOB_RESULT_RETENTION, OpenJobPayload,
    create_private_temp_dir, file_source_key, resolve_file_source, resolve_local_source_path,
    resolve_terminal_file_source, resolve_text_open_mode, run_local_open_job, run_open_job,
    run_remote_open_job,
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

/// Run a blocking Engine operation on FRB's blocking pool.
///
/// Generated async FFI wrappers use this so slow filesystem/SFTP/database work
/// never occupies the shared FRB thread pool that also services `tick()` and
/// frame polling.
pub(super) async fn offload<F, R>(f: F) -> R
where
    F: FnOnce() -> R + Send + 'static,
    R: Send + 'static,
{
    let handle = flutter_rust_bridge::spawn_blocking_with(
        f,
        crate::frb_generated::FLUTTER_RUST_BRIDGE_HANDLER.thread_pool(),
    );
    match handle.await {
        Ok(value) => value,
        Err(_) => panic!("engine blocking operation failed"),
    }
}

type CachedTerminalFrame = rsterm_engine::state::CachedTerminalFrame<TerminalFrame>;
type TerminalEntry = rsterm_engine::state::TerminalEntry<TerminalFrame>;
type SessionEntry = rsterm_engine::state::SessionEntry<TerminalFrame>;
type SessionSlot = rsterm_engine::state::SessionSlot<TerminalFrame>;
type SessionRegistry = rsterm_engine::state::SessionRegistry<TerminalFrame>;
type RuntimeState = rsterm_engine::state::RuntimeState<SessionInfo>;
type JobStore = rsterm_engine::state::JobStore<FileOpenJob>;
type PendingHostKeyPrompt = rsterm_engine::state::PendingPrompt<HostKeyPromptData>;
type MonitorStore = HashMap<String, Arc<Mutex<EditMonitor>>>;
type PromptStore = Vec<PendingHostKeyPrompt>;
type DragTempDirStore = Arc<Mutex<HashMap<String, Vec<PathBuf>>>>;
type DragStreamStore = drag_stream::DragStreamStore;

use rsterm_engine::state::Catalog;
use rsterm_engine::state::CatalogGuard;

fn profile_frame_settings_eq(a: &TerminalProfile, b: &TerminalProfile) -> bool {
    a.theme == b.theme && a.bold_is_bright == b.bold_is_bright
}

pub(super) use rsterm_engine::input_route::InputRoute;

pub(super) fn input_route_for(session: &ActiveSession) -> InputRoute {
    InputRoute::new(session.core.handle.sender.clone(), session.core.active_port)
}

/// Opaque handle to the shared Rust runtime state exposed to Flutter/Web.
#[flutter_rust_bridge::frb(opaque)]
pub struct Engine {
    catalog: Arc<Mutex<Arc<Catalog>>>,
    runtime: Arc<Mutex<RuntimeState>>,
    sessions: Arc<SessionRegistry>,
    jobs: Arc<Mutex<JobStore>>,
    monitors: Arc<Mutex<MonitorStore>>,
    prompts: Arc<Mutex<PromptStore>>,
    input_routes: Arc<Mutex<HashMap<String, InputRoute>>>,
    /// Temporary directories materialized for remote drag-out, keyed by source
    /// session so they live until the session ends (or the UI releases them).
    drag_temp_dirs: DragTempDirStore,
    /// On-demand SFTP streams backing Windows virtual-file drag-out.
    drag_streams: DragStreamStore,
    /// Serializes complete `tick()` passes while per-session work still runs
    /// in parallel inside a tick.
    tick_gate: Arc<Mutex<()>>,
    /// Engine-wide unique image byte budget shared by all terminal screens.
    image_budget: Arc<rsterm_terminal::screen::ImageBudget>,
}

impl Clone for Engine {
    fn clone(&self) -> Self {
        Self {
            catalog: Arc::clone(&self.catalog),
            runtime: Arc::clone(&self.runtime),
            sessions: Arc::clone(&self.sessions),
            jobs: Arc::clone(&self.jobs),
            monitors: Arc::clone(&self.monitors),
            prompts: Arc::clone(&self.prompts),
            input_routes: Arc::clone(&self.input_routes),
            drag_temp_dirs: Arc::clone(&self.drag_temp_dirs),
            drag_streams: Arc::clone(&self.drag_streams),
            tick_gate: Arc::clone(&self.tick_gate),
            image_budget: Arc::clone(&self.image_budget),
        }
    }
}

/// All Flutter engines in the same desktop process (main window + detached
/// editor window) must operate on the same runtime state.
static SHARED_CATALOG: OnceLock<Arc<Mutex<Arc<Catalog>>>> = OnceLock::new();
static SHARED_RUNTIME: OnceLock<Arc<Mutex<RuntimeState>>> = OnceLock::new();
static SHARED_SESSIONS: OnceLock<Arc<SessionRegistry>> = OnceLock::new();
static SHARED_JOBS: OnceLock<Arc<Mutex<JobStore>>> = OnceLock::new();
static SHARED_MONITORS: OnceLock<Arc<Mutex<MonitorStore>>> = OnceLock::new();
static SHARED_PROMPTS: OnceLock<Arc<Mutex<PromptStore>>> = OnceLock::new();
static SHARED_INPUT_ROUTES: OnceLock<Arc<Mutex<HashMap<String, InputRoute>>>> = OnceLock::new();
static SHARED_DRAG_TEMP_DIRS: OnceLock<DragTempDirStore> = OnceLock::new();
static SHARED_DRAG_STREAMS: OnceLock<DragStreamStore> = OnceLock::new();
static SHARED_TICK_GATE: OnceLock<Arc<Mutex<()>>> = OnceLock::new();
static SHARED_IMAGE_BUDGET: OnceLock<Arc<rsterm_terminal::screen::ImageBudget>> = OnceLock::new();

// ───────────────────────────── bootstrap ─────────────────────────────

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Disable native Windows virtual-file drag streams (used by the headless Web
/// server, whose browser clients cannot consume them).
#[flutter_rust_bridge::frb(ignore)]
pub fn set_direct_file_drag_enabled(enabled: bool) {
    drag_stream::set_direct_file_drag_enabled(enabled);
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
        let base = PathBuf::from(path);
        rsterm_data::init_android_base_dir(base.clone());
        let _ = ssh_keys::set_ssh_home_dir(base);
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = path;
    }
}

static APP_INSTANCE_LOCK: OnceLock<rsterm_data::InstanceLock> = OnceLock::new();

/// Claim the primary application instance lock for this process.
///
/// Detached editor windows and the headless web server do not call this; a
/// second main app window receives an error and refuses to start.
#[flutter_rust_bridge::frb(sync)]
pub fn acquire_app_instance_lock() -> OpResult {
    if APP_INSTANCE_LOCK.get().is_some() {
        return ok_result();
    }
    let Some(dir) = rsterm_data::config_dir() else {
        return err_result("Could not locate the application config directory");
    };
    match rsterm_data::InstanceLock::acquire(&dir) {
        Ok(lock) => {
            let _ = APP_INSTANCE_LOCK.set(lock);
            ok_result()
        }
        Err(message) => err_result(message),
    }
}

/// Open persistence, initialize logging/platform services and return the shared engine handle.
///
/// All callers in a process share one underlying state, which keeps the
/// desktop main window, detached editor and headless server consistent.
#[flutter_rust_bridge::frb(sync)]
pub fn create_engine() -> Engine {
    let catalog = SHARED_CATALOG.get_or_init(|| {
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
        Arc::new(Mutex::new(Arc::new(Catalog {
            persist: Arc::new(persist),
            prefs,
            profiles,
            connections,
            commands,
            users,
            ssh_keys,
            persistence_gate: Arc::new(Mutex::new(())),
        })))
    });
    let runtime = SHARED_RUNTIME.get_or_init(|| {
        Arc::new(Mutex::new(RuntimeState {
            focused: None,
            sessions_dirty: false,
            command_finish_seen: HashMap::new(),
            session_info_cache: HashMap::new(),
            runtime_wake: Arc::new(RuntimeWake::default()),
        }))
    });
    let sessions = SHARED_SESSIONS.get_or_init(|| Arc::new(SessionRegistry::new()));
    let jobs = SHARED_JOBS.get_or_init(|| Arc::new(Mutex::new(JobStore::new())));
    let monitors = SHARED_MONITORS.get_or_init(|| Arc::new(Mutex::new(MonitorStore::new())));
    let prompts = SHARED_PROMPTS.get_or_init(|| Arc::new(Mutex::new(PromptStore::new())));
    let prompt_runtime = Arc::clone(prompts);
    let _ = rsterm_connection::host_keys::set_prompt_handler(Arc::new(move |probe| {
        let (reply, wait) = std::sync::mpsc::sync_channel(1);
        let id = uuid::Uuid::new_v4().to_string();
        {
            let Ok(mut st) = prompt_runtime.lock() else {
                return false;
            };
            st.push(PendingHostKeyPrompt {
                data: HostKeyPromptData {
                    id: id.clone(),
                    host: probe.host,
                    port: u32::from(probe.port),
                    key_type: probe.key_type,
                    fingerprint: probe.fingerprint,
                },
                reply,
            });
        }
        match wait.recv_timeout(Duration::from_secs(120)) {
            Ok(accepted) => accepted,
            Err(_) => {
                if let Ok(mut st) = prompt_runtime.lock() {
                    st.retain(|prompt| prompt.data.id != id);
                }
                false
            }
        }
    }));
    Engine {
        catalog: Arc::clone(catalog),
        runtime: Arc::clone(runtime),
        sessions: Arc::clone(sessions),
        jobs: Arc::clone(jobs),
        monitors: Arc::clone(monitors),
        prompts: Arc::clone(prompts),
        input_routes: Arc::clone(
            SHARED_INPUT_ROUTES.get_or_init(|| Arc::new(Mutex::new(HashMap::new()))),
        ),
        drag_temp_dirs: Arc::clone(
            SHARED_DRAG_TEMP_DIRS.get_or_init(|| Arc::new(Mutex::new(HashMap::new()))),
        ),
        drag_streams: Arc::clone(
            SHARED_DRAG_STREAMS.get_or_init(|| Arc::new(Mutex::new(HashMap::new()))),
        ),
        tick_gate: Arc::clone(SHARED_TICK_GATE.get_or_init(|| Arc::new(Mutex::new(())))),
        image_budget: Arc::clone(SHARED_IMAGE_BUDGET.get_or_init(|| {
            rsterm_terminal::screen::ImageBudget::new(
                rsterm_terminal::screen::DEFAULT_GLOBAL_IMAGE_BYTES,
            )
        })),
    }
}

impl Engine {
    pub(super) fn track_drag_temp_dir(&self, session_id: &str, dir: &Path) {
        self.drag_temp_dirs
            .lock_recover()
            .entry(session_id.to_string())
            .or_default()
            .push(dir.to_path_buf());
    }

    fn take_drag_temp_dirs(&self, session_id: &str) -> Vec<PathBuf> {
        self.drag_temp_dirs
            .lock_recover()
            .remove(session_id)
            .unwrap_or_default()
    }

    fn catalog(&self) -> CatalogGuard<'_> {
        CatalogGuard(self.catalog.lock_recover())
    }

    fn catalog_snapshot(&self) -> Arc<Catalog> {
        Arc::clone(&self.catalog.lock_recover())
    }

    /// A global terminal frame setting (currently auto-color) changed: every
    /// terminal's projected frame revision changes even without new output.
    fn bump_all_terminal_frame_revisions(&self) {
        for slot in self.sessions.snapshot() {
            let mut entry = slot.lock();
            if let Some(term) = entry.as_terminal_session_mut() {
                term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
                slot.set_frame_revision(term.view.frame_revision);
            }
        }
    }

    /// Invalidate only terminals whose resolved profile's frame-affecting
    /// settings (palette / bold-is-bright) actually changed.
    fn bump_terminal_frame_revisions_for_profile_change(
        &self,
        previous_profiles: &[TerminalProfile],
        current_profiles: &[TerminalProfile],
    ) {
        for slot in self.sessions.snapshot() {
            let mut entry = slot.lock();
            if let Some(term) = entry.as_terminal_session_mut() {
                let before =
                    resolve_profile_or_default(previous_profiles, Some(&term.view.profile_id));
                let after =
                    resolve_profile_or_default(current_profiles, Some(&term.view.profile_id));
                if !profile_frame_settings_eq(&before, &after) {
                    term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
                    slot.set_frame_revision(term.view.frame_revision);
                }
            }
        }
    }

    #[cfg(test)]
    pub(super) fn register_input_route(&self, term: &ActiveSession) {
        let route = input_route_for(term);
        let mut routes = self.input_routes.lock_recover();
        routes.insert(term.core.id.clone(), route);
    }

    pub(super) fn remove_input_route(&self, id: &str) {
        let mut routes = self.input_routes.lock_recover();
        routes.remove(id);
    }

    pub(crate) fn subscribe_runtime_wake_callback(
        &self,
        callback: impl Fn() + Send + Sync + 'static,
    ) {
        let wake = Arc::clone(&self.runtime.lock_recover().runtime_wake);
        wake.subscribe_callback(callback);
    }
    pub(super) fn persist_handle(&self) -> Arc<Persist> {
        let catalog = self.catalog();
        Arc::clone(&catalog.persist)
    }

    /// Serialize persisted read-modify-write operations while keeping the
    /// runtime state available to reads, terminal ticks and frames.
    pub(super) fn persistence_gate(&self) -> Arc<Mutex<()>> {
        let catalog = self.catalog();
        Arc::clone(&catalog.persistence_gate)
    }

    pub fn bootstrap(&self) -> BootstrapData {
        let st = self.catalog_snapshot();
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
            syntax_palette_dark: syntax_palette_to_data(&SyntaxPalette::DARK),
            syntax_palette_light: syntax_palette_to_data(&SyntaxPalette::LIGHT),
            db_encrypted: st.persist.encryption_enabled(),
        }
    }

    /// Subscribe to coalesced runtime wake signals from connection/background
    /// threads (terminal output, state changes). Flutter listens and triggers
    /// an immediate `tick()` instead of waiting for the idle poll interval.
    pub fn runtime_wake_stream(&self, sink: crate::frb_generated::StreamSink<u32>) {
        let wake = {
            let st = self.runtime.lock_recover();
            Arc::clone(&st.runtime_wake)
        };
        crate::runtime_wake::subscribe_stream(&wake, sink);
    }

    /// Resolve the active persistent log path using the same rules as the
    /// logger (`RSTERM_LOG_DIR` override or `<config>/logs/rsterm.log`).
    pub fn diagnostics_log_path(&self) -> Option<String> {
        let config_dir = rsterm_data::config_dir();
        rsterm_logging::active_log_path(config_dir.as_deref())
            .map(|path| path.display().to_string())
    }

    /// Read and redact a bounded tail of the active persistent log file.
    pub fn diagnostics_log_tail(&self, max_lines: u32, max_bytes: u32) -> Option<String> {
        let config_dir = rsterm_data::config_dir();
        rsterm_logging::read_redacted_log_tail(
            config_dir.as_deref(),
            max_lines as usize,
            max_bytes as usize,
        )
    }

    /// Forward a UI log message into the process-wide persistent logger.
    pub fn log_message(&self, level: String, target: String, message: String) {
        let level =
            rsterm_logging::LogLevel::parse(&level).unwrap_or(rsterm_logging::LogLevel::Info);
        rsterm_logging::log_with_level(level, &target, &message);
    }
}

mod catalog;
mod drag_stream;
mod dto;
mod edit_monitor;
mod file_editor;
mod file_manager;
mod file_operations;
mod file_panes;
mod file_text;
mod file_text_editor;
#[cfg(test)]
mod integration_tests;
mod key_management;
mod memory;
mod monitor;
mod open_files;
mod open_jobs;
mod session_helpers;
mod sessions;
mod sidebar_files;
mod terminal;
mod terminal_helpers;

use dto::*;
use edit_monitor::*;
use file_panes::*;
use file_text::*;
use open_jobs::*;
pub(super) use rsterm_engine::file_errors::*;
use session_helpers::*;
use terminal_helpers::*;

#[cfg(test)]
mod tests {
    use super::{
        EditMonitor, FilePaneState, MAX_PAGE_LINE_BYTES, MAX_TEXT_FILE_BYTES, TEXT_PAGE_BYTES,
        TextSearchOptions, apply_monitor_result, apply_text_edit, build_text_search_cache,
        decode_text_file, expand_local_home, looks_binary_bytes, navigate_local_pane,
        resolve_local_source_path, search_text_page, split_path_input, split_text_pages,
        text_line_metrics, text_search_window_from_cache,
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
    fn incremental_text_edit_handles_utf16_boundaries_and_metrics() {
        let original = "a\tb 中文\r\n😀 end";
        let inserted = apply_text_edit(original, 5, 5, "X").unwrap();
        assert_eq!(inserted, "a\tb 中X文\r\n😀 end");
        assert!(apply_text_edit(original, 3, 4, "Z").is_ok());
        // Surrogate-pair interior offsets are rejected rather than corrupting
        // the UTF-8 string.
        let emoji_start = original.encode_utf16().collect::<Vec<_>>();
        let emoji_index = original.find('😀').unwrap();
        let _ = emoji_index;
        let units_before = original[..emoji_index].encode_utf16().count() as u32;
        assert!(apply_text_edit(original, units_before + 1, units_before + 1, "x").is_err());
        assert!(apply_text_edit(original, 9, 2, "").is_err());
        assert_eq!(emoji_start.len(), original.encode_utf16().count());

        let (lines, columns) = text_line_metrics(original);
        assert_eq!(lines, 2);
        // "a\tb 中" = 1+3+1+2+1 = 8 display columns using Dart's tab/wide rules.
        assert_eq!(columns, 10); // second line "😀 end" counts UTF-16 surrogate pair as 4 + space + 3.
        let (lines, columns) = text_line_metrics("a\tb\n中文\n");
        assert_eq!(lines, 3);
        assert_eq!(columns, 5);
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

    #[cfg(unix)]
    #[test]
    fn local_symlink_source_path_resolves_relative_target() {
        use std::os::unix::fs::symlink;
        let root = std::env::temp_dir().join(format!(
            "rsterm-symlink-open-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let dir = root.join("dir");
        std::fs::create_dir_all(&dir).unwrap();
        let target = dir.join("real.txt");
        std::fs::write(&target, "content").unwrap();
        symlink("real.txt", dir.join("link.txt")).unwrap();
        let resolved = resolve_local_source_path(dir.join("link.txt"));
        assert_eq!(resolved, std::fs::canonicalize(&target).unwrap());
        assert_eq!(std::fs::read(&resolved).unwrap(), b"content");
        let _ = std::fs::remove_dir_all(root);
    }

    #[test]
    fn failed_local_navigation_keeps_current_directory() {
        let root = std::env::temp_dir().join(format!(
            "rsterm-nav-fail-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let good = root.join("good");
        let child = good.join("child");
        std::fs::create_dir_all(&child).unwrap();
        let file = root.join("plain.txt");
        std::fs::write(&file, "x").unwrap();
        let mut pane = FilePaneState::new_local(good.clone());
        pane.loading = false;
        assert!(navigate_local_pane(&mut pane, file).is_err());
        assert_eq!(pane.cwd, good);
        assert!(navigate_local_pane(&mut pane, root.join("missing")).is_err());
        assert_eq!(pane.cwd, good);
        assert!(navigate_local_pane(&mut pane, child.clone()).is_ok());
        assert_eq!(pane.cwd, child);
        let _ = std::fs::remove_dir_all(root);
    }
    #[test]
    fn monitor_events_emit_once_per_change_and_reset_baseline() {
        let mut monitor = EditMonitor {
            source_key: "remote:test".into(),
            session_id: "s1".into(),
            name: "test.txt".into(),
            path: String::new(),
            remote: true,
            client: None,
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

    #[test]
    fn text_search_cache_serves_match_windows() {
        let pages = vec!["a cat b cat".to_string(), "cat cat".to_string()];
        let cache = build_text_search_cache(
            &pages,
            &[0, 1],
            "cat",
            TextSearchOptions {
                case_sensitive: true,
                whole_word: false,
                regex: false,
            },
            true,
            0,
        )
        .unwrap();
        assert_eq!(cache.total, 4);
        let first = text_search_window_from_cache(&cache, &pages, 1, 2);
        assert_eq!(first.total, 4);
        assert_eq!(first.matches.len(), 2);
        assert_eq!(
            (first.matches[0].page_index, first.matches[0].offset),
            (0, 8)
        );
        assert_eq!(
            (first.matches[1].page_index, first.matches[1].offset),
            (1, 0)
        );
        let second = text_search_window_from_cache(&cache, &pages, 2, 2);
        assert_eq!(second.matches.len(), 2);
        assert_eq!(
            (second.matches[0].page_index, second.matches[0].offset),
            (1, 0)
        );
        assert_eq!(
            (second.matches[1].page_index, second.matches[1].offset),
            (1, 4)
        );
    }

    #[test]
    fn text_pages_balance_large_pages_and_long_lines() {
        let log = "2026 INFO hello world\n".repeat(140_000);
        let pages = split_text_pages(log.clone());
        assert!(pages.len() >= 2);
        assert_eq!(pages.concat(), log);
        assert!(pages.iter().all(|p| p.len() <= TEXT_PAGE_BYTES));
        assert!(
            pages
                .iter()
                .all(|p| p.split('\n').all(|line| line.len() <= MAX_PAGE_LINE_BYTES))
        );

        let long = "x".repeat(MAX_PAGE_LINE_BYTES * 3 + 1024);
        let pages = split_text_pages(long.clone());
        assert_eq!(pages.concat(), long);
        assert!(pages.len() >= 3);
        assert!(pages.iter().all(|p| p.len() <= MAX_PAGE_LINE_BYTES));
        assert!(
            pages
                .first()
                .is_some_and(|p| p.len() == MAX_PAGE_LINE_BYTES)
        );
    }

    #[test]
    fn lock_recover_recovers_poisoned_mutex() {
        use crate::lock_recover::LockRecover;
        let mutex = std::sync::Mutex::new(7u32);
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let _guard = mutex.lock().unwrap();
            panic!("poison mutex");
        }));
        assert_eq!(*mutex.lock_recover(), 7);
    }
}

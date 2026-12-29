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
use rsterm_highlight::SyntaxPalette;
use rsterm_remote::status::{MetricsEvent, RemoteStatus, SessionMetrics};
use rsterm_session_core::{
    ActiveSession, CellPos, ConflictPolicy, ConnectionViewAction, ExternalOpenState,
    FileActivePane, FileClipboard, FileClipboardMode, FileManagerMode, FileManagerSession,
    FilePaneState, PasteTarget, TerminalSessionCore, TerminalViewState, TextEditInner,
    TextEditState, TextSearchCache, TextSearchMatchSpan, apply_transfer_done, connect_params,
    drain_connection, extract_range_text, tick_session_files,
};
use rsterm_terminal::Terminal;
use rsterm_terminal::screen::{AutoColor, Cell, Color, Screen};

use super::types::{
    AppCapabilities, BootstrapData, CommandCompletion, CommandData, ConnectionData,
    DirectoryPreviewData, DiskStatusData, EditorSnapshotData, EntryInfoData, EnvVarData,
    ExternalOpenData, FileDragData, FileEntryData, FileManagerFrame, FileOpenData, FileOpenJobData,
    FileOpenStartData, FilePaneData, FileSaveResultData, FileSearchResultData, HostKeyPromptData,
    ImportedThemeData, MetricsPoint, MonitorData, OpResult, PortInfo, PrefsData, ProfileData,
    RemoteStatusData, RuntimeDelta, SerialPortData, SessionFilesData, SessionInfo, ShortcutData,
    SshKeyData, SyntaxPaletteData, SystemSshKeyData, TerminalCellData, TerminalFrame,
    TerminalLinkData, TextEditApplyResultData, TextEditEventData, TextEditOperationData,
    TextHighlightData, TextHighlightSpanData, TextPageData, TextSearchMatchData,
    TextSearchResultData, ThemeColors, TransferData, TransferTaskData, UserData,
};

use crate::lock_recover::LockRecover;

static PLATFORM_INIT: Once = Once::new();

fn ensure_platform() {
    PLATFORM_INIT.call_once(|| {
        #[cfg(not(target_os = "android"))]
        rsterm_platform::init_platform();
        #[cfg(target_os = "android")]
        rsterm_platform::init_android_headless_platform();
    });
}

pub(super) fn create_private_temp_dir(prefix: &str) -> Result<PathBuf, String> {
    let dir = std::env::temp_dir().join(format!("{prefix}{}", uuid::Uuid::new_v4()));
    let mut builder = std::fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(&dir).map_err(|e| e.to_string())?;
    Ok(dir)
}

/// One open session tracked by the engine.
enum SessionEntry {
    Terminal(Box<ActiveSession>),
    Files(Box<FileManagerSession>),
}

/// Shared mutable runtime state guarded by [`Engine`]'s mutex.
struct State {
    persist: Arc<Persist>,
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
    /// Last projected visible frame per terminal session.
    frame_cache: HashMap<String, CachedTerminalFrame>,
    sessions_dirty: bool,
    command_finish_seen: HashMap<String, u64>,
    host_key_prompts: Vec<PendingHostKeyPrompt>,
    /// Serializes persisted read-modify-write catalog/key mutations without
    /// holding the main state lock across database or filesystem I/O.
    persistence_gate: Arc<Mutex<()>>,
}

struct CachedTerminalFrame {
    view_revision: u64,
    frame: Arc<TerminalFrame>,
}

fn profile_frame_settings_eq(a: &TerminalProfile, b: &TerminalProfile) -> bool {
    a.theme == b.theme && a.bold_is_bright == b.bold_is_bright
}

impl State {
    /// A global terminal frame setting (currently auto-color) changed: every
    /// terminal's projected frame revision changes even without new output.
    fn bump_all_terminal_frame_revisions(&mut self) {
        for entry in &mut self.sessions {
            if let SessionEntry::Terminal(term) = entry {
                term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
            }
        }
    }

    /// Invalidate only terminals whose resolved profile's frame-affecting
    /// settings (palette / bold-is-bright) actually changed.
    fn bump_terminal_frame_revisions_for_profile_change(
        &mut self,
        previous_profiles: &[TerminalProfile],
    ) {
        let changed: Vec<bool> = self
            .sessions
            .iter()
            .map(|entry| match entry {
                SessionEntry::Terminal(term) => {
                    let before =
                        resolve_profile_or_default(previous_profiles, Some(&term.view.profile_id));
                    let after =
                        resolve_profile_or_default(&self.profiles, Some(&term.view.profile_id));
                    !profile_frame_settings_eq(&before, &after)
                }
                SessionEntry::Files(_) => false,
            })
            .collect();
        for (entry, changed) in self.sessions.iter_mut().zip(changed) {
            if changed && let SessionEntry::Terminal(term) = entry {
                term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
            }
        }
    }
}

struct PendingHostKeyPrompt {
    data: HostKeyPromptData,
    reply: std::sync::mpsc::SyncSender<bool>,
}

/// Opaque handle to the shared Rust runtime state exposed to Flutter/Web.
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
        let base = PathBuf::from(path);
        rsterm_data::init_android_base_dir(base.clone());
        let _ = ssh_keys::set_ssh_home_dir(base);
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = path;
    }
}

/// Open persistence, initialize logging/platform services and return the shared engine handle.
///
/// All callers in a process share one underlying state, which keeps the
/// desktop main window, detached editor and headless server consistent.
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
            persist: Arc::new(persist),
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
            frame_cache: HashMap::new(),
            sessions_dirty: false,
            command_finish_seen: HashMap::new(),
            host_key_prompts: Vec::new(),
            persistence_gate: Arc::new(Mutex::new(())),
        }))
    });
    let prompt_state = Arc::clone(&state);
    let _ = rsterm_connection::host_keys::set_prompt_handler(Arc::new(move |probe| {
        let (reply, wait) = std::sync::mpsc::sync_channel(1);
        let id = uuid::Uuid::new_v4().to_string();
        {
            let Ok(mut st) = prompt_state.lock() else {
                return false;
            };
            st.host_key_prompts.push(PendingHostKeyPrompt {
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
                if let Ok(mut st) = prompt_state.lock() {
                    st.host_key_prompts.retain(|prompt| prompt.data.id != id);
                }
                false
            }
        }
    }));
    Engine {
        state: Arc::clone(state),
    }
}

impl Engine {
    pub(super) fn persist_handle(&self) -> Arc<Persist> {
        Arc::clone(&self.state.lock_recover().persist)
    }

    /// Serialize persisted read-modify-write operations while keeping the
    /// global runtime state available to reads, terminal ticks and frames.
    pub(super) fn persistence_gate(&self) -> Arc<Mutex<()>> {
        Arc::clone(&self.state.lock_recover().persistence_gate)
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn bootstrap(&self) -> BootstrapData {
        let st = self.state.lock_recover();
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
        let log = "2026 INFO hello world\n".repeat(40_000);
        let pages = split_text_pages(log.clone());
        assert!(pages.len() >= 2);
        assert_eq!(pages.concat(), log);
        assert!(pages.iter().all(|p| p.len() <= TEXT_PAGE_BYTES));
        assert!(
            pages
                .iter()
                .all(|p| p.split('\n').all(|line| line.len() <= MAX_PAGE_LINE_BYTES))
        );

        let long = "x".repeat(TEXT_PAGE_BYTES + 1024);
        let pages = split_text_pages(long.clone());
        assert_eq!(pages.concat(), long);
        assert!(pages.len() >= 2);
        assert!(pages.iter().all(|p| p.len() <= TEXT_PAGE_BYTES));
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

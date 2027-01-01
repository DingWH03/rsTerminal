//! FRB-facing DTOs.
//!
//! All types here are plain data. They are mirrored to Dart by
//! `flutter_rust_bridge_codegen`; the runtime never leaks egui / Flutter types.

// ───────────────────────────── Bootstrap ─────────────────────────────

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppCapabilities {
    pub local_terminal: bool,
    pub ssh: bool,
    pub serial: bool,
    pub ble: bool,
    pub platform: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BootstrapData {
    pub app_version: String,
    pub config_dir: String,
    pub home_dir: String,
    pub default_shell: String,
    pub capabilities: AppCapabilities,
    pub prefs: PrefsData,
    pub profiles: Vec<ProfileData>,
    pub connections: Vec<ConnectionData>,
    pub commands: Vec<CommandData>,
    pub users: Vec<UserData>,
    pub ssh_keys: Vec<SshKeyData>,
    /// Editor/terminal syntax palette for dark themes.
    pub syntax_palette_dark: SyntaxPaletteData,
    /// Editor/terminal syntax palette for light themes.
    pub syntax_palette_light: SyntaxPaletteData,
    /// Whether the local SQLite database is currently encrypted.
    pub db_encrypted: bool,
}

/// Shared ARGB syntax/log color palette mirrored to the editor UI.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SyntaxPaletteData {
    pub keyword: u32,
    pub type_name: u32,
    pub string: u32,
    pub comment: u32,
    pub number: u32,
    pub operator_color: u32,
    pub bracket: u32,
    pub key: u32,
    pub log_error: u32,
    pub log_warning: u32,
    pub log_info: u32,
    pub log_success: u32,
    pub log_debug: u32,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShortcutData {
    pub action: String,
    /// Canonical chord string (e.g. `Ctrl+Shift+C`); empty disables the action.
    pub chord: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PrefsData {
    /// `system` | `zh_cn` | `en`
    pub language: String,
    /// `system` | `light` | `dark`
    pub ui_theme: String,
    /// `pointer` | `touch`
    pub input_mode: String,
    /// Monitor remote files open in the built-in text editor.
    pub monitor_remote_files: bool,
    /// Check GitHub for a newer stable release on startup (opt-in).
    pub check_updates: bool,
    /// Whether the user has answered the first-run update-check prompt.
    pub update_check_prompted: bool,
    /// `internal` | `external` — remembered file opening method.
    pub text_open_mode: String,
    /// Built-in editor font size in logical pixels.
    pub editor_font_size: f64,
    /// Whether the editor search sidebar is open.
    pub editor_show_search: bool,
    /// Whether long lines wrap in the editor viewport.
    pub editor_word_wrap: bool,
    /// Width of the editor search sidebar in logical pixels.
    pub editor_search_width: f64,
    /// `list` | `details` | `icons_small` | `icons_large`
    pub file_view_mode: String,
    /// `single` | `dual`
    pub file_pane_layout: String,
    pub file_show_hidden: bool,
    /// Slim one-line host metrics bar at the bottom of terminal sessions.
    pub terminal_status_bar: bool,
    /// Auto-color terminal cells without explicit ANSI foreground colors using
    /// the built-in editor syntax/log highlighting palette.
    pub terminal_auto_highlight: bool,
    /// Show a confirmation dialog before terminal applications write to the
    /// system clipboard via OSC 52.
    pub terminal_confirm_copy: bool,
    /// Show a confirmation dialog before pasting multiple lines.
    pub terminal_confirm_paste: bool,
    /// `copy` | `move`
    pub file_drag_mode: String,
    pub pane_accent_colors: Vec<u32>,
    pub function_pane_width: Option<f64>,
    pub config_dir: String,
    pub shortcuts: Vec<ShortcutData>,
}

#[derive(Clone, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ConnectionData {
    pub id: String,
    pub name: String,
    /// `local` | `ssh` | `serial` | `ble`
    pub conn_type: String,
    pub favorite: bool,
    pub last_connected: Option<String>,
    pub shell: Option<String>,
    pub working_dir: Option<String>,
    pub ssh_host: Option<String>,
    pub ssh_port: Option<u32>,
    pub ssh_user: Option<String>,
    /// Optional `[user@]host[:port]` or saved-connection-name chain (comma separated).
    pub proxy_jump: Option<String>,
    /// Configured port forwards active while this SSH session is connected.
    pub port_forwards: Vec<PortForwardData>,
    /// New password supplied explicitly by the client when saving/connecting.
    /// Never populated from persistence/bootstrap responses.
    pub ssh_password: Option<String>,
    /// True when a password is already stored in the Rust core.
    pub has_ssh_password: bool,
    pub auth_user_id: Option<String>,
    pub profile_id: Option<String>,
    pub env_vars: Vec<EnvVarData>,
    pub serial_port: Option<String>,
    pub serial_baud: Option<u32>,
    pub ble_device: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PortForwardData {
    /// `local` (-L), `remote` (-R), or `dynamic` (-D/SOCKS5).
    pub kind: String,
    pub bind_host: String,
    pub bind_port: u32,
    pub target_host: String,
    pub target_port: u32,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EnvVarData {
    pub key: String,
    pub value: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ThemeColors {
    pub bg: u32,
    pub fg: u32,
    pub cursor: u32,
    pub selection: u32,
    pub scrollbar_thumb: u32,
    pub scrollbar_thumb_hover: u32,
    pub black: u32,
    pub red: u32,
    pub green: u32,
    pub yellow: u32,
    pub blue: u32,
    pub magenta: u32,
    pub cyan: u32,
    pub white: u32,
    pub bright_black: u32,
    pub bright_red: u32,
    pub bright_green: u32,
    pub bright_yellow: u32,
    pub bright_blue: u32,
    pub bright_magenta: u32,
    pub bright_cyan: u32,
    pub bright_white: u32,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProfileData {
    pub id: String,
    pub name: String,
    pub description: String,
    pub terminal_font: String,
    pub font_size: f64,
    pub line_spacing: f64,
    pub cell_width_scale: f64,
    pub theme: ThemeColors,
    /// `bar` | `block` | `underline` + optional `_blink`
    pub cursor_style: String,
    pub bold_is_bright: bool,
    pub scrollback_lines: u32,
    /// `xterm_256color` etc. (see rsterm-config)
    pub terminal_type: String,
    /// `off` | `visual` | `audible` | `both`
    pub bell: String,
    pub enable_bracketed_paste: bool,
    pub enable_sgr_mouse: bool,
    pub auto_wrap: bool,
    pub word_separators: String,
    /// `full` | `special`
    pub keyboard_mode: String,
    pub is_default: bool,
}

#[derive(Clone, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UserData {
    pub id: String,
    pub name: String,
    pub username: String,
    /// New password supplied explicitly by the client when saving.
    /// Never populated from persistence/bootstrap responses.
    pub password: Option<String>,
    /// True when a password is already stored in the Rust core.
    pub has_password: bool,
    /// Optional reference to an [`SshKeyData`] entry; tried before the password.
    pub ssh_key_id: Option<String>,
}

/// UI-facing SSH key metadata. Private key material and passphrases stay in Rust.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SshKeyData {
    pub id: String,
    pub name: String,
    /// `ed25519` | `rsa` | `ecdsa`
    pub algorithm: String,
    pub fingerprint: String,
    /// OpenSSH authorized_keys line.
    pub public_key: String,
    /// True when the private key itself is encrypted with a passphrase.
    pub encrypted: bool,
    /// True when the passphrase is persisted in the local database.
    pub passphrase_saved: bool,
    /// True when the passphrase is saved or currently cached in memory.
    pub passphrase_ready: bool,
}

/// Candidate key pair discovered under the local `~/.ssh` directory.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SystemSshKeyData {
    pub path: String,
    pub name: String,
    pub public_key: Option<String>,
    pub fingerprint: Option<String>,
    pub has_public_key: bool,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandData {
    pub id: String,
    pub name: String,
    pub command: String,
    pub auto_execute: bool,
    pub sort_order: i64,
}

// ───────────────────────────── Sessions ─────────────────────────────

#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PortInfo {
    pub port: u32,
    pub name: String,
    pub kind: String,
    pub read_only: bool,
    pub write_only: bool,
    pub unread: u32,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionInfo {
    pub id: String,
    /// Stable 1-based session number assigned at creation (1..=255).
    ///
    /// Existing sessions keep their number for their entire lifetime; closed
    /// numbers are reused by the next newly created session.
    pub number: u32,
    /// `terminal` | `files`
    pub kind: String,
    /// Backward-compatible dynamic label (activity when busy, otherwise name).
    pub label: String,
    /// Stable session identity shown on the first UI line.
    pub name: String,
    /// Remote SSH host/IP from the connection configuration (`ssh_host`),
    /// not read from the local OS hostname or remote terminal title.
    pub host: Option<String>,
    /// Foreground command or meaningful terminal title while active.
    pub activity: Option<String>,
    /// `local` | `ssh` | `serial` | `ble` | `files`
    pub conn_type: String,
    pub saved_connection_id: Option<String>,
    pub profile_id: Option<String>,
    /// `connecting` | `connected` | `closed` | `lost` | `error`
    pub state: String,
    pub disconnect_message: Option<String>,
    pub unread: u32,
    pub ports: Vec<PortInfo>,
    pub active_port: u32,
    pub cwd: Option<String>,
    pub title: String,
    /// Present when the session logged in with the password fallback while a
    /// key was configured: idempotent shell command that installs the key.
    pub key_install_command: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandCompletion {
    pub session_id: String,
    pub label: String,
    pub conn_type: String,
    pub exit_status: Option<i32>,
    pub cwd: Option<String>,
}

/// Pending first-use SSH host key confirmation shown by the UI.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HostKeyPromptData {
    pub id: String,
    pub host: String,
    pub port: u32,
    pub key_type: String,
    pub fingerprint: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RuntimeDelta {
    /// Present only when `sessions_changed` is true.
    pub sessions: Vec<SessionInfo>,
    pub sessions_changed: bool,
    pub closed_ids: Vec<String>,
    /// Terminal sessions whose frame changed since the previous tick.
    pub changed_ids: Vec<String>,
    pub has_transfers: bool,
    /// Commands that finished since the previous tick (OSC 133 `D`).
    pub command_completions: Vec<CommandCompletion>,
    /// Active asynchronous file-open jobs (one per session at most).
    pub file_open_jobs: Vec<FileOpenJobData>,
    /// External-change notifications for open text editor files.
    pub text_edit_events: Vec<TextEditEventData>,
    /// First-use SSH host keys waiting for user confirmation.
    pub host_key_prompts: Vec<HostKeyPromptData>,
    /// Currently focused session when it changed for this poll.
    pub focused_session_id: Option<String>,
}

// ───────────────────────────── Terminal ─────────────────────────────

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TerminalCellData {
    /// Unicode scalar value (space for blank cells).
    pub code: u32,
    /// 0xAARRGGBB resolved foreground.
    pub fg: u32,
    /// 0xAARRGGBB resolved background.
    pub bg: u32,
    /// bit 0 bold, 1 italic, 2 underline, 3 blink, 4 reverse,
    /// 5 dim, 6 strikethrough, 7 wide continuation, 8 default foreground
    /// (eligible for auto syntax coloring), 9 conceal, 10 overline,
    /// 11..=13 underline style (0 single, 1 double, 2 curly, 3 dotted, 4 dashed).
    pub flags: u32,
    /// Index into [`TerminalFrame::clusters`] (0 = single scalar `code`).
    pub grapheme: u32,
    /// 0xAARRGGBB underline color (0 = follow foreground color).
    pub underline_color: u32,
}

/// One non-trivial grapheme cluster referenced by terminal cells.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TerminalClusterData {
    pub id: u32,
    pub text: String,
}

/// One visible terminal graphics image placement. The PNG bytes are fetched
/// once by content id through `terminalImage` and cached by the client.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TerminalImageData {
    /// Stable placement id.
    pub id: u32,
    /// Stable content id referencing the shared image blob.
    pub image_id: u32,
    /// Viewport-relative top row; may be negative for clipped multi-row images.
    pub row: i32,
    pub col: u32,
    pub cols: u32,
    pub rows: u32,
}

/// One visual-order BiDi level run inside a terminal row.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TerminalBidiRunData {
    /// Logical starting column of the run (including wide continuation columns).
    pub start_col: u32,
    /// Width of the run in terminal columns.
    pub cols: u32,
    /// Leftmost visual grid column occupied by the run.
    pub visual_col: u32,
    /// Resolved Unicode BiDi embedding level (odd = RTL).
    pub level: u32,
}

/// BiDi visual/logical mapping for one visible row containing RTL text.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TerminalBidiRowData {
    /// Display row inside the terminal grid (viewport-relative).
    pub row: u32,
    /// Visual grid column -> logical cell column.
    pub visual_to_logical: Vec<u32>,
    /// Logical cell column -> visual grid column.
    pub logical_to_visual: Vec<u32>,
    pub runs: Vec<TerminalBidiRunData>,
}

/// Parsed terminal theme file result.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportedThemeData {
    pub name: String,
    pub theme: ThemeColors,
    pub error: Option<String>,
}

/// One visible OSC 8 hyperlink span in a terminal frame.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TerminalLinkData {
    pub row: u32,
    pub col: u32,
    pub length: u32,
    pub url: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TerminalFrame {
    pub session_id: String,
    pub revision: u64,
    pub rows: u32,
    pub cols: u32,
    pub cursor_row: i32,
    pub cursor_col: i32,
    pub cursor_visible: bool,
    pub scroll_offset: u32,
    pub max_scroll_offset: u32,
    /// Virtual line number of the first painted row (scrollback + screen).
    pub viewport_start: u32,
    pub alternate_screen: bool,
    pub bracketed_paste: bool,
    pub mouse_reporting: bool,
    pub mouse_report_clicks: bool,
    pub mouse_report_drag: bool,
    pub mouse_report_motion: bool,
    /// 0=x10, 1=utf8 (1005), 2=sgr (1006), 3=urxvt (1015), 4=sgr pixels (1016).
    pub mouse_encoding: u32,
    pub focus_reporting: bool,
    pub app_cursor_keys: bool,
    pub app_keypad: bool,
    pub modify_other_keys: u32,
    pub kitty_keyboard: u32,
    /// DECSCUSR cursor shape/style (0 = profile default, 1..=6).
    pub cursor_style: u32,
    /// OSC 22 pointer shape request.
    pub pointer_shape: String,
    pub notification_seq: u64,
    pub notification_title: String,
    pub notification_body: String,
    pub title: String,
    pub cwd: Option<String>,
    /// Monotonic BEL counter; the Flutter shell plays a bell when it changes.
    pub bell_seq: u64,
    /// Monotonic OSC 52 clipboard-write counter.
    pub clipboard_seq: u64,
    /// Latest OSC 52 clipboard text; Flutter copies it when `clipboard_seq` changes.
    pub clipboard_text: String,
    /// OSC 12 cursor color override (`0xAARRGGBB`), when set by the application.
    pub cursor_color: Option<u32>,
    /// Row-major, `rows * cols` cells.
    pub cells: Vec<TerminalCellData>,
    /// Visible OSC 8/plain-URL link spans.
    pub links: Vec<TerminalLinkData>,
    /// Non-trivial grapheme clusters referenced by cells.
    pub clusters: Vec<TerminalClusterData>,
    /// Visible terminal image placements (fetch PNG bytes by `image_id`).
    pub images: Vec<TerminalImageData>,
    /// Rows containing RTL text with Rust-computed visual/logical mapping.
    pub bidi_rows: Vec<TerminalBidiRowData>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SelectionText {
    pub text: String,
}

// ───────────────────────────── Files ─────────────────────────────

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileEntryData {
    pub name: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    /// Unix epoch seconds when available.
    pub modified: Option<i64>,
    /// Symbolic Unix permissions (e.g. `rwxr-xr-x`); `None` on non-Unix.
    pub permissions: Option<String>,
    /// Owner name (or numeric UID); `None` on non-Unix.
    pub owner: Option<String>,
    /// Group name (or numeric GID); `None` on non-Unix.
    pub group: Option<String>,
}

/// Bounded preview of one directory for the file-manager grid.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectoryPreviewData {
    pub path: String,
    /// First `limit` visible/filtered child names.
    pub names: Vec<String>,
    /// Total visible/filtered child count before truncation.
    pub total: u32,
    pub truncated: bool,
    /// Present when this directory could not be read.
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileSearchResultData {
    pub name: String,
    /// Path relative to the pane's current directory.
    pub relative_path: String,
    /// Full path in the pane's path space (remote path for SFTP).
    pub path: String,
    pub parent_path: String,
    pub is_dir: bool,
    pub size: u64,
    /// Unix epoch seconds when available.
    pub modified: Option<i64>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileOpenData {
    /// `text` | `external` | `error`
    pub kind: String,
    pub session_id: String,
    pub pane: String,
    pub name: String,
    /// Local filesystem path (source path for local files, temp copy for remote external opens).
    pub local_path: String,
    /// First page content when `kind == "text"`.
    pub content: String,
    pub size: u64,
    /// Formatted source modification time used for conflict detection.
    pub modified: String,
    pub remote: bool,
    /// Identifier for tracked remote external opens.
    pub open_id: String,
    /// Identifier for the Rust-side text editing session (text files only).
    pub edit_id: String,
    /// Number of 128 KiB pages in the text edit session.
    pub page_count: u32,
    pub page_size: u32,
    /// Revision of the first page in the text edit session (0 for non-text).
    pub page_revision: u64,
    pub message: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileOpenJobData {
    pub job_id: String,
    pub session_id: String,
    pub pane: String,
    pub name: String,
    pub remote: bool,
    /// `preparing` | `reading` | `decoding` | `done` | `error` | `cancelled`
    pub stage: String,
    pub bytes_done: u64,
    pub total_bytes: u64,
    pub cancel_requested: bool,
    pub done: bool,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileOpenStartData {
    /// `started` | `existing` | `busy` | `error`
    pub status: String,
    pub job_id: String,
    pub data: Option<FileOpenData>,
    pub job: Option<FileOpenJobData>,
    pub message: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EditorSnapshotData {
    /// Metadata for every text document currently open in Rust.
    pub documents: Vec<FileOpenData>,
    /// Active asynchronous file-open jobs and their progress.
    pub jobs: Vec<FileOpenJobData>,
}

/// Structured snapshot of bounded caches and retained runtime memory.
///
/// Numbers are estimates for diagnostics/trends; `process_rss_bytes` is only
/// populated where the platform exposes a cheap self-RSS readout.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MemoryDiagnosticsData {
    pub captured_at_ms: u64,
    pub process_rss_bytes: u64,
    pub rss_available: bool,
    /// Total estimated bytes tracked by the engine plus any server cache.
    pub accounted_bytes: u64,
    pub engine_accounted_bytes: u64,
    pub sessions: u32,
    pub terminal_sessions: u32,
    pub file_sessions: u32,
    pub active_connections: u32,
    pub scrollback_lines: u64,
    pub scrollback_bytes: u64,
    pub image_bytes: u64,
    pub image_budget_used: u64,
    pub image_budget_limit: u64,
    pub row_cache_cells: u64,
    pub row_cache_bytes: u64,
    pub frame_cache_cells: u64,
    pub frame_cache_bytes: u64,
    pub cached_frames: u32,
    pub published_frames: u32,
    pub file_listing_entries: u64,
    pub file_listing_bytes: u64,
    pub path_autocomplete_entries: u64,
    pub path_autocomplete_bytes: u64,
    pub open_text_documents: u32,
    pub text_pages: u32,
    pub text_content_bytes: u64,
    pub text_search_cache_matches: u64,
    pub text_search_cache_bytes: u64,
    pub connection_queue_capacity: u64,
    pub connection_queued_events: u64,
    pub connection_queued_bytes: u64,
    pub connection_pending_events: u64,
    pub connection_pending_bytes: u64,
    pub web_cache_available: bool,
    pub web_frame_cache_entries: u32,
    pub web_frame_cache_bytes: u64,
    pub web_frame_cache_limit: u64,
    pub web_session_entries: u32,
    pub web_terminal_files_entries: u32,
    pub web_files_frame_entries: u32,
    pub web_monitor_entries: u32,
    pub web_client_cursors: u32,
    pub web_cached_text_events: u32,
    pub session_details: Vec<MemorySessionData>,
}

/// Per-session share of [`MemoryDiagnosticsData`], sorted by estimated bytes.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MemorySessionData {
    pub id: String,
    pub name: String,
    /// `terminal` | `files`
    pub kind: String,
    pub estimated_bytes: u64,
    pub scrollback_lines: u64,
    pub scrollback_bytes: u64,
    pub image_bytes: u64,
    pub row_cache_cells: u64,
    pub row_cache_bytes: u64,
    pub frame_cache_cells: u64,
    pub frame_cache_bytes: u64,
    pub published_frame: bool,
    pub connection_queue_capacity: u64,
    pub connection_queue_events: u64,
    pub connection_queue_bytes: u64,
    pub connection_pending_events: u64,
    pub connection_pending_bytes: u64,
    pub file_listing_entries: u64,
    pub file_listing_bytes: u64,
    pub path_autocomplete_entries: u64,
    pub path_autocomplete_bytes: u64,
    pub open_text_documents: u32,
    pub text_pages: u32,
    pub text_content_bytes: u64,
    pub text_search_cache_matches: u64,
    pub text_search_cache_bytes: u64,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextEditEventData {
    pub session_id: String,
    pub edit_id: String,
    pub name: String,
    /// `modified` | `deleted`
    pub kind: String,
    pub message: Option<String>,
}

/// One incremental UTF-16 edit operation relative to the evolving page text.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextEditOperationData {
    pub start: u32,
    pub end: u32,
    pub replacement: String,
}

/// Result of applying incremental UTF-16 edits to a page working copy.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextEditApplyResultData {
    pub ok: bool,
    pub revision: u64,
    pub line_count: u32,
    pub newlines: u32,
    pub max_columns: u32,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextPageData {
    pub index: u32,
    pub page_count: u32,
    pub content: String,
    pub revision: u64,
    pub size: u64,
    pub modified: String,
    pub error: Option<String>,
}

/// One cached syntax token span (UTF-16 offsets relative to its page).
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextHighlightSpanData {
    pub start: u32,
    pub end: u32,
    /// Semantic token kind (`keyword`, `string`, `comment`, `number`, ...).
    pub kind: String,
}

/// Incremental syntax-highlight snapshot for a visible page range.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextHighlightData {
    pub page_index: u32,
    /// Page content revision; changes invalidate cached spans.
    pub revision: u64,
    pub spans: Vec<TextHighlightSpanData>,
    /// True once the background worker has tokenized the whole page.
    pub complete: bool,
    /// True when background tokenization stopped at the span cap.
    pub truncated: bool,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextSearchMatchData {
    pub page_index: u32,
    /// UTF-16 offset inside the page (matches Dart string indices).
    pub offset: u32,
    pub length: u32,
    pub preview: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextSearchResultData {
    pub matches: Vec<TextSearchMatchData>,
    pub total: u32,
    pub offset: u32,
    pub limit: u32,
    pub truncated: bool,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileSaveResultData {
    pub ok: bool,
    pub conflict: bool,
    pub message: Option<String>,
    pub size: u64,
    pub modified: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExternalOpenData {
    pub id: String,
    pub pane: String,
    pub name: String,
    pub local_path: String,
    pub remote: bool,
    pub modified: bool,
    /// Changes whenever the local temporary copy changes.
    pub signature: String,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileDragData {
    /// Local filesystem paths that can be handed to the OS drag source.
    pub paths: Vec<String>,
    /// Temporary directory materialized for drag-out; it is kept until the
    /// owning source session closes.
    pub temp_dir: Option<String>,
    /// Windows `Shell IDList Array` (CIDA) payload for outbound drags.
    pub shell_id_list: Option<Vec<u8>>,
    /// Remote files exposed as virtual files for direct Windows drag-out.
    pub virtual_files: Vec<FileDragStreamData>,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileDragStreamData {
    pub stream_id: String,
    pub name: String,
    pub size: u64,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileDragChunkData {
    pub data: Vec<u8>,
    pub done: bool,
    pub error: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FilePaneData {
    /// `remote` | `left` | `right`
    pub pane: String,
    pub cwd: String,
    pub entries: Vec<FileEntryData>,
    pub error: Option<String>,
    pub loading: bool,
    /// `name` | `size` | `modified`
    pub sort_key: String,
    pub sort_asc: bool,
    pub filter: String,
    pub show_hidden: bool,
    pub exists: bool,
    /// Total bytes on the filesystem containing `cwd`; 0 when unknown.
    pub storage_total: u64,
    /// Available bytes on the filesystem containing `cwd`.
    pub storage_avail: u64,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TransferTaskData {
    pub id: u64,
    pub label: String,
    /// `queued` | `running` | `done` | `failed` | `cancelled`
    pub state: String,
    pub progress: f64,
    pub message: Option<String>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TransferFileData {
    pub name: String,
    /// `queued` | `running` | `done` | `failed` | `cancelled`
    pub state: String,
    pub progress: f64,
    pub bytes_done: u64,
    pub total_bytes: u64,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TransferData {
    pub active: bool,
    pub progress: f64,
    pub label: String,
    pub status_message: Option<String>,
    pub failed: bool,
    pub cancelled: bool,
    pub queued: u32,
    pub pending_files: u32,
    pub files: Vec<TransferFileData>,
    pub tasks: Vec<TransferTaskData>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileManagerFrame {
    pub session_id: String,
    pub title: String,
    /// `ssh_sftp` | `local_dual`
    pub mode: String,
    pub panes: Vec<FilePaneData>,
    /// `remote` | `left` | `right`
    pub active_pane: String,
    pub clipboard_count: u32,
    pub clipboard_cut: bool,
    pub clipboard_from_remote: bool,
    pub status: Option<String>,
    pub transfer: TransferData,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionFilesData {
    pub cwd: Option<String>,
    pub entries: Vec<FileEntryData>,
    pub error: Option<String>,
    pub loading: bool,
    pub waiting_cwd: bool,
    /// Total bytes on the filesystem containing `cwd`; 0 when unknown.
    pub storage_total: u64,
    /// Available bytes on the filesystem containing `cwd`.
    pub storage_avail: u64,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EntryInfoData {
    pub path: String,
    pub name: String,
    pub kind: String,
    pub size: u64,
    pub permissions: String,
    pub owner: String,
    pub group: String,
    /// Permission bits (0o7777) on Unix; `None` when unavailable.
    pub mode: Option<u32>,
    /// Whether the current session may change permission bits.
    pub can_chmod: bool,
    /// Whether the current session may change owner/group.
    pub can_chown: bool,
    pub modified: String,
}

// ───────────────────────────── Monitor ─────────────────────────────

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MetricsPoint {
    pub ts_ms: u64,
    pub load1: f64,
    pub mem_used_ratio: f64,
    pub disk_used_ratio: f64,
    pub net_rx_bps: f64,
    pub net_tx_bps: f64,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiskStatusData {
    pub mount: String,
    pub total: u64,
    pub avail: u64,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteStatusData {
    pub hostname: Option<String>,
    pub cwd: Option<String>,
    pub cpu_load1: f64,
    pub cpu_load5: f64,
    pub cpu_load15: f64,
    pub cpu_usage_percent: Option<f64>,
    pub mem_total: u64,
    pub mem_used: u64,
    pub mem_avail: u64,
    pub disk_mount: Option<String>,
    pub disk_total: u64,
    pub disk_avail: u64,
    /// All meaningful mounts, ordered with the primary/root filesystem first.
    pub disks: Vec<DiskStatusData>,
    pub net_rx_bps: u64,
    pub net_tx_bps: u64,
    pub uptime_secs: Option<u64>,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MonitorData {
    pub available: bool,
    pub status: Option<RemoteStatusData>,
    pub history: Vec<MetricsPoint>,
}

// ───────────────────────────── Devices ─────────────────────────────

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SerialPortData {
    pub name: String,
    pub label: String,
}

// ───────────────────────────── Operations ─────────────────────────────

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OpResult {
    pub ok: bool,
    pub message: Option<String>,
    pub id: Option<String>,
}

impl std::fmt::Debug for ConnectionData {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ConnectionData")
            .field("id", &self.id)
            .field("name", &self.name)
            .field("conn_type", &self.conn_type)
            .field("ssh_host", &self.ssh_host)
            .field("ssh_port", &self.ssh_port)
            .field("ssh_user", &self.ssh_user)
            .field(
                "ssh_password",
                &self.ssh_password.as_ref().map(|_| "<redacted>"),
            )
            .field("has_ssh_password", &self.has_ssh_password)
            .finish_non_exhaustive()
    }
}

impl std::fmt::Debug for UserData {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("UserData")
            .field("id", &self.id)
            .field("name", &self.name)
            .field("username", &self.username)
            .field("password", &self.password.as_ref().map(|_| "<redacted>"))
            .field("has_password", &self.has_password)
            .field("ssh_key_id", &self.ssh_key_id)
            .finish()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dto_json_uses_camel_case_fields() {
        let prefs = PrefsData {
            editor_word_wrap: true,
            check_updates: true,
            editor_search_width: 246.0,
            terminal_status_bar: true,
            terminal_confirm_copy: false,
            terminal_confirm_paste: false,
            ..PrefsData::default()
        };
        let value = serde_json::to_value(&prefs).unwrap();
        assert_eq!(value["editorWordWrap"], serde_json::json!(true));
        assert_eq!(value["terminalConfirmCopy"], serde_json::json!(false));
        assert_eq!(value["terminalConfirmPaste"], serde_json::json!(false));
        assert_eq!(value["editorSearchWidth"], serde_json::json!(246.0));
        assert!(value.get("editor_word_wrap").is_none());
        let decoded: PrefsData = serde_json::from_value(value).unwrap();
        assert!(decoded.editor_word_wrap);
        let caps = AppCapabilities {
            local_terminal: true,
            platform: "linux".into(),
            ..AppCapabilities::default()
        };
        let caps_value = serde_json::to_value(&caps).unwrap();
        assert_eq!(caps_value["localTerminal"], serde_json::json!(true));
    }

    #[test]
    fn sensitive_dtos_redact_debug_output() {
        let connection = ConnectionData {
            ssh_password: Some("conn-secret-value".into()),
            has_ssh_password: true,
            ..ConnectionData::default()
        };
        let user = UserData {
            password: Some("user-secret-value".into()),
            has_password: true,
            ..UserData::default()
        };
        let connection_debug = format!("{connection:?}");
        let user_debug = format!("{user:?}");
        assert!(!connection_debug.contains("conn-secret-value"));
        assert!(!user_debug.contains("user-secret-value"));
        assert!(connection_debug.contains("<redacted>"));
        assert!(user_debug.contains("<redacted>"));
    }
}

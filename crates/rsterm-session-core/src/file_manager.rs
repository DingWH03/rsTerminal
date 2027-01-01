//! File-manager workspace session state.

use std::collections::{HashMap, HashSet, VecDeque};
use std::path::PathBuf;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;

use rsterm_fs::sftp::SftpClient;
use rsterm_fs::{FileEntry, home_dir};

use crate::listing::{FileSortKey, ListingFilter, recompute_entry_indices};

/// 粘贴目标面板。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PasteTarget {
    /// 右侧本地面板
    LocalRight,
    /// 左侧本地面板
    LocalLeft,
    /// 远程 SFTP 面板
    Remote,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum PaneSide {
    Left,
    Right,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum FileClipboardMode {
    Copy,
    Cut,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum ConflictPolicy {
    #[default]
    Rename,
    Overwrite,
    Skip,
}

impl ConflictPolicy {
    pub fn parse(value: &str) -> Self {
        match value.trim().to_ascii_lowercase().as_str() {
            "overwrite" => Self::Overwrite,
            "skip" => Self::Skip,
            _ => Self::Rename,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransferTaskState {
    Queued,
    Running,
    Done,
    Failed,
    Cancelled,
}

impl TransferTaskState {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Queued => "queued",
            Self::Running => "running",
            Self::Done => "done",
            Self::Failed => "failed",
            Self::Cancelled => "cancelled",
        }
    }
}

#[derive(Clone, Debug)]
pub struct TransferTaskEntry {
    pub id: u64,
    pub label: String,
    pub state: TransferTaskState,
    pub progress: f32,
    pub message: Option<String>,
}

/// Compact match location cached from a full-document text search.
#[derive(Clone, Debug)]
pub struct TextSearchMatchSpan {
    pub page_index: u32,
    pub byte_start: u32,
    pub byte_end: u32,
    pub offset: u32,
    pub length: u32,
}

/// Cached result of an editor search, reused while paging through matches.
#[derive(Clone, Debug)]
pub struct TextSearchCache {
    pub query: String,
    pub case_sensitive: bool,
    pub whole_word: bool,
    pub regex: bool,
    pub all_pages: bool,
    pub page_index: u32,
    pub matches: Vec<TextSearchMatchSpan>,
    pub total: u32,
    pub complete: bool,
}

/// Mutable working state for an open text-file editor session.
pub struct TextEditInner {
    pub pages: Vec<String>,
    /// Newline count per page, used for global line numbering across pages.
    pub page_newlines: Vec<u32>,
    pub page_revisions: Vec<u64>,
    /// Cached max display columns per page (invalidated to None when replaced).
    pub page_max_columns: Vec<u32>,
    /// Byte offset of the first line achieving `page_max_columns`.
    pub page_max_line_starts: Vec<Option<usize>>,
    pub highlights: Vec<rsterm_highlight::HighlightHandle>,
    pub size: u64,
    pub modified: String,
    pub search_cache: Option<TextSearchCache>,
}

fn count_newlines(text: &str) -> u32 {
    text.bytes().filter(|b| *b == b'\n').count() as u32
}

impl TextEditInner {
    pub fn new(pages: Vec<String>, size: u64, modified: String) -> Self {
        let page_newlines = pages.iter().map(|p| count_newlines(p)).collect();
        let page_revisions = vec![1; pages.len()];
        let page_count = pages.len();
        let highlights = pages
            .iter()
            .map(|_| rsterm_highlight::HighlightHandle::new(1))
            .collect();
        Self {
            pages,
            page_newlines,
            page_revisions,
            page_max_columns: vec![0; page_count],
            page_max_line_starts: vec![None; page_count],
            highlights,
            size,
            modified,
            search_cache: None,
        }
    }

    /// Start background syntax tokenization for one page.
    pub fn start_page_highlight(&mut self, page_index: usize, file_name: &str) {
        let revision = self.page_revisions.get(page_index).copied();
        let (Some(revision), Some(page)) = (revision, self.pages.get(page_index)) else {
            return;
        };
        if let Some(handle) = self.highlights.get_mut(page_index) {
            handle.start(page, file_name, revision);
        }
    }

    /// Keep only the highlight cache for the active page so a large file
    /// does not accumulate token caches for every visited page.
    pub fn release_other_highlights(&mut self, keep_page: usize) {
        for (index, handle) in self.highlights.iter_mut().enumerate() {
            if index == keep_page {
                continue;
            }
            if let Some(revision) = self.page_revisions.get(index).copied() {
                handle.reset(revision);
            }
        }
    }

    /// Update one page and its cached newline metadata.
    pub fn set_page(&mut self, page_index: usize, content: String) -> bool {
        let newlines = count_newlines(&content);
        self.replace_page(page_index, content, newlines)
    }

    /// Update one page when the caller already computed its newline count
    /// (for example from a batched incremental edit).
    pub fn replace_page(&mut self, page_index: usize, content: String, newlines: u32) -> bool {
        let Some(page) = self.pages.get_mut(page_index) else {
            return false;
        };
        if *page == content {
            return false;
        }
        *page = content;
        if let Some(slot) = self.page_newlines.get_mut(page_index) {
            *slot = newlines;
        }
        if let Some(slot) = self.page_max_columns.get_mut(page_index) {
            *slot = 0;
        }
        if let Some(slot) = self.page_max_line_starts.get_mut(page_index) {
            *slot = None;
        }
        self.search_cache = None;
        let revision = self
            .page_revisions
            .get(page_index)
            .copied()
            .unwrap_or(1)
            .wrapping_add(1)
            .max(1);
        if let Some(slot) = self.page_revisions.get_mut(page_index) {
            *slot = revision;
        }
        if let Some(highlight) = self.highlights.get_mut(page_index) {
            highlight.reset(revision);
        }
        true
    }

    /// Finish an in-place page edit: update newline/metric caches, invalidate
    /// search results and bump the page revision/highlight revision.
    pub fn mark_page_edited(
        &mut self,
        page_index: usize,
        newlines: u32,
        max_columns: u32,
        max_line_start: usize,
    ) -> bool {
        if page_index >= self.pages.len() {
            return false;
        }
        if let Some(slot) = self.page_newlines.get_mut(page_index) {
            *slot = newlines;
        }
        if let Some(slot) = self.page_max_columns.get_mut(page_index) {
            *slot = max_columns;
        }
        if let Some(slot) = self.page_max_line_starts.get_mut(page_index) {
            *slot = Some(max_line_start);
        }
        self.search_cache = None;
        let revision = self
            .page_revisions
            .get(page_index)
            .copied()
            .unwrap_or(1)
            .wrapping_add(1)
            .max(1);
        if let Some(slot) = self.page_revisions.get_mut(page_index) {
            *slot = revision;
        }
        if let Some(highlight) = self.highlights.get_mut(page_index) {
            highlight.reset(revision);
        }
        true
    }

    /// Replace all pages after reload, keeping revisions monotonic across
    /// reloads so stale clients cannot pass revision checks with old offsets.
    pub fn replace_pages(&mut self, pages: Vec<String>) {
        let next_revision = self
            .page_revisions
            .iter()
            .copied()
            .max()
            .unwrap_or(0)
            .saturating_add(1)
            .max(1);
        self.page_newlines = pages.iter().map(|p| count_newlines(p)).collect();
        self.page_revisions = vec![next_revision; pages.len()];
        self.page_max_columns = vec![0; pages.len()];
        self.page_max_line_starts = vec![None; pages.len()];
        self.highlights = pages
            .iter()
            .map(|_| rsterm_highlight::HighlightHandle::new(next_revision))
            .collect();
        self.pages = pages;
        self.search_cache = None;
    }
}

/// Rust-owned text editing session. Pages are loaded on demand by Flutter so
/// large files are never rendered in one text widget.
#[derive(Clone)]
pub struct TextEditState {
    pub id: String,
    pub pane: String,
    pub name: String,
    pub remote: bool,
    pub path: String,
    pub client: Option<Arc<SftpClient>>,
    pub inner: Arc<Mutex<TextEditInner>>,
}

/// A remote file downloaded to a local temporary copy and opened with an
/// external application. Used to detect local edits and write them back on
/// user confirmation.
#[derive(Clone)]
pub struct ExternalOpenState {
    pub id: String,
    pub pane: String,
    pub name: String,
    pub remote_path: String,
    pub local_path: PathBuf,
    pub temp_dir: PathBuf,
    pub remote: bool,
    pub remote_size: u64,
    pub remote_modified: String,
    pub local_baseline: Option<(u64, Option<std::time::SystemTime>)>,
}

#[derive(Clone)]
pub struct FileClipboard {
    pub mode: FileClipboardMode,
    pub from_remote: bool,
    pub paths: Vec<String>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum FileManagerMode {
    /// SSH: left remote SFTP, right local disk.
    SshSftp,
    /// Local: both panes use the local filesystem.
    LocalDual,
}

#[derive(Clone, Copy, PartialEq, Eq, Default)]
pub enum FileActivePane {
    #[default]
    Right,
    Remote,
    LeftLocal,
}

pub type LocalPaneListing = (
    Result<Vec<FileEntry>, String>,
    Option<std::time::SystemTime>,
    Option<(u64, u64)>,
);

pub struct FilePaneState {
    pub cwd: PathBuf,
    /// Editable path bar buffer (synced from `cwd` when not focused).
    pub path_edit: String,
    /// In-flight background local listing and the directory it belongs to.
    pub pending_local: Option<(PathBuf, std::sync::mpsc::Receiver<LocalPaneListing>)>,
    /// In-flight background directory mtime probe used for auto refresh.
    pub pending_mtime_probe: Option<(
        PathBuf,
        std::sync::mpsc::Receiver<Option<std::time::SystemTime>>,
    )>,
    /// Last `list_dir` result (unfiltered, canonical copy).
    pub all_entries: Vec<FileEntry>,
    /// Indices into `all_entries` for the filtered/sorted visible view.
    pub visible_indices: Vec<usize>,
    pub selected: HashSet<usize>,
    pub select_mode: bool,
    pub focus_index: Option<usize>,
    pub error: Option<String>,
    pub loading: bool,
    pub sort_key: FileSortKey,
    pub sort_asc: bool,
    pub filter: String,
    pub show_hidden: bool,
    pub filter_case_sensitive: bool,
    pub filter_regex: bool,
    pub filter_recursive: bool,
    /// Directory mtime observed at the last listing, used for auto refresh.
    pub dir_mtime: Option<std::time::SystemTime>,
    pub last_poll: Option<std::time::Instant>,
    /// Total bytes of the filesystem containing `cwd` (0 when unknown).
    pub storage_total: u64,
    /// Available bytes of the filesystem containing `cwd`.
    pub storage_avail: u64,
}

/// Compatibility alias for the pre-phase-6 public file-manager path.
pub use FilePaneState as PaneState;

impl FilePaneState {
    pub fn new_local(start: PathBuf) -> Self {
        let path_edit = start.display().to_string();
        Self {
            cwd: start,
            path_edit,
            pending_local: None,
            pending_mtime_probe: None,
            all_entries: Vec::new(),
            visible_indices: Vec::new(),
            selected: HashSet::new(),
            select_mode: false,
            focus_index: None,
            error: None,
            loading: true,
            sort_key: FileSortKey::Name,
            sort_asc: true,
            filter: String::new(),
            show_hidden: false,
            filter_case_sensitive: false,
            filter_regex: false,
            filter_recursive: false,
            dir_mtime: None,
            last_poll: None,
            storage_total: 0,
            storage_avail: 0,
        }
    }

    pub fn listing_filter(&self) -> ListingFilter {
        ListingFilter {
            query: self.filter.clone(),
            case_sensitive: self.filter_case_sensitive,
            regex: self.filter_regex,
            show_hidden: self.show_hidden,
        }
    }

    pub fn visible_entries(&self) -> impl Iterator<Item = &FileEntry> {
        self.visible_indices
            .iter()
            .filter_map(|&index| self.all_entries.get(index))
    }

    pub fn sync_path_edit_from_cwd(&mut self) {
        self.path_edit = self.cwd.display().to_string();
    }

    pub fn apply_listing(&mut self, entries: Vec<FileEntry>) {
        self.all_entries = entries;
        self.sync_path_edit_from_cwd();
        self.recompute();
    }

    pub fn recompute(&mut self) {
        if self.filter_recursive && !self.filter.trim().is_empty() {
            // Recursive results are applied asynchronously; keep current entries until then.
            return;
        }
        self.visible_indices = recompute_entry_indices(
            &self.all_entries,
            &self.listing_filter(),
            self.sort_key,
            self.sort_asc,
        );
        self.selected.clear();
        self.focus_index = None;
    }
}

pub use rsterm_fs::TransferSnapshot;

/// Queued or in-flight paste/transfer job.
#[derive(Clone)]
pub struct TransferJob {
    pub id: u64,
    pub label: String,
    pub target: PasteTarget,
    pub clip: FileClipboard,
    pub dest_local: Option<PathBuf>,
    pub remote_cwd: Option<String>,
    pub remote_client: Option<Arc<SftpClient>>,
    pub conflict: ConflictPolicy,
    /// Source -> resolved destination mapping kept across a retry so completed
    /// files are not renamed/duplicated and partial files resume in place.
    pub resume_targets: Arc<Mutex<HashMap<String, String>>>,
}

pub struct FileTransferState {
    pub cancel: Arc<AtomicBool>,
    pub snapshot: Arc<Mutex<TransferSnapshot>>,
    pub join: Option<JoinHandle<()>>,
    pub queue: VecDeque<TransferJob>,
    pub current: Option<TransferJob>,
    pub last_failed: Option<TransferJob>,
    pub tasks: Vec<TransferTaskEntry>,
    pub(crate) next_id: u64,
}

impl Default for FileTransferState {
    fn default() -> Self {
        Self {
            cancel: Arc::new(AtomicBool::new(false)),
            snapshot: Arc::new(Mutex::new(TransferSnapshot::default())),
            join: None,
            queue: VecDeque::new(),
            current: None,
            last_failed: None,
            tasks: Vec::new(),
            next_id: 1,
        }
    }
}

impl FileTransferState {
    pub fn task_entries(&self) -> Vec<TransferTaskEntry> {
        let mut out = self.tasks.clone();
        let running = self.snapshot.lock().ok().map(|s| s.clone());
        if let (Some(job), Some(snap)) = (self.current.as_ref(), running)
            && let Some(task) = out.iter_mut().rev().find(|t| t.id == job.id)
        {
            task.state = TransferTaskState::Running;
            task.progress = snap.progress;
            if !snap.label.is_empty() {
                task.label = snap.label;
            }
        }
        out
    }
}

pub type RemoteListPending = (String, rsterm_fs::sftp::ListDirReceiver);
pub type RemoteDiskPending = (
    String,
    std::sync::mpsc::Receiver<Result<(u64, u64), String>>,
);

pub struct RemotePane {
    pub client: Arc<SftpClient>,
    pub cwd: String,
    /// Resolve the remote home directory once after connecting.
    pub needs_home: bool,
    pub home_pending: Option<std::sync::mpsc::Receiver<Result<String, String>>>,
    pub list_pending: Option<RemoteListPending>,
    pub disk_pending: Option<RemoteDiskPending>,
    /// Directory requested by navigation, committed only after listing succeeds.
    pub pending_navigate: Option<String>,
    /// Editable path bar buffer.
    pub path_edit: String,
    pub all_entries: Vec<FileEntry>,
    /// Indices into `all_entries` for the filtered/sorted visible view.
    pub visible_indices: Vec<usize>,
    pub selected: HashSet<usize>,
    pub select_mode: bool,
    pub focus_index: Option<usize>,
    pub error: Option<String>,
    pub loading: bool,
    pub sort_key: FileSortKey,
    pub sort_asc: bool,
    pub filter: String,
    pub show_hidden: bool,
    pub filter_case_sensitive: bool,
    pub filter_regex: bool,
    pub filter_recursive: bool,
    pub storage_total: u64,
    pub storage_avail: u64,
}

impl RemotePane {
    pub fn listing_filter(&self) -> ListingFilter {
        ListingFilter {
            query: self.filter.clone(),
            case_sensitive: self.filter_case_sensitive,
            regex: self.filter_regex,
            show_hidden: self.show_hidden,
        }
    }

    pub fn visible_entries(&self) -> impl Iterator<Item = &FileEntry> {
        self.visible_indices
            .iter()
            .filter_map(|&index| self.all_entries.get(index))
    }

    pub fn sync_path_edit_from_cwd(&mut self) {
        self.path_edit = self.cwd.clone();
    }

    pub fn apply_listing(&mut self, entries: Vec<FileEntry>) {
        self.all_entries = entries;
        self.sync_path_edit_from_cwd();
        self.recompute();
    }

    pub fn recompute(&mut self) {
        if self.filter_recursive && !self.filter.trim().is_empty() {
            return;
        }
        self.visible_indices = recompute_entry_indices(
            &self.all_entries,
            &self.listing_filter(),
            self.sort_key,
            self.sort_asc,
        );
        self.selected.clear();
        self.focus_index = None;
    }
}

#[derive(Clone, Default)]
pub struct RenameDialog {
    pub open: bool,
    pub pane: FileActivePane,
    pub new_name: String,
    old_name: String,
}

impl RenameDialog {
    pub fn open_for(&mut self, pane: FileActivePane, name: &str) {
        self.open = true;
        self.pane = pane;
        self.old_name = name.to_string();
        self.new_name = name.to_string();
    }

    pub fn old_name(&self) -> &str {
        &self.old_name
    }
}

#[derive(Clone)]
pub struct InfoLine(pub String, pub String);

#[derive(Clone, Default)]
pub struct InfoDialog {
    pub open: bool,
    pub lines: Vec<InfoLine>,
}

impl InfoDialog {
    pub fn show(&mut self, info: rsterm_fs::entry_info::EntryInfo) {
        use rsterm_fs::transfer_progress::format_bytes;
        self.open = true;
        self.lines = vec![
            InfoLine("Name".into(), info.name),
            InfoLine("Type".into(), info.kind),
            InfoLine("Size".into(), format_bytes(info.size)),
            InfoLine("Permissions".into(), info.permissions),
            InfoLine("Modified".into(), info.modified),
            InfoLine("Path".into(), info.path),
        ];
    }
}

/// Background recursive name search for the active pane.
pub type RecursiveSearchResult = Result<Vec<FileEntry>, String>;

/// Shared slot for a background path-autocomplete directory listing.
pub type PathAutocompleteResultSlot = Arc<Mutex<Option<Result<Vec<FileEntry>, String>>>>;

/// Background directory listing for path-bar autocomplete.
#[derive(Default)]
pub struct PathAutocompleteState {
    pub active_pane: Option<FileActivePane>,
    pub parent: String,
    pub generation: u64,
    pub loading: bool,
    pub entries: Vec<FileEntry>,
    pub error: Option<String>,
    pub input_generation: u64,
    pub debounce_parent: String,
    pub debounce_generation: u64,
    pub debounce_remote: bool,
    pub debounce_show_hidden: bool,
    pub debounce_at: Option<std::time::Instant>,
    pub cache: std::collections::VecDeque<(String, Vec<FileEntry>)>,
    pub cancel: Option<Arc<AtomicBool>>,
    pub results: Option<PathAutocompleteResultSlot>,
    pub local_join: Option<JoinHandle<()>>,
    pub remote_rx: Option<std::sync::mpsc::Receiver<Result<Vec<FileEntry>, String>>>,
    pub pending_generation: u64,
    /// Last `path_edit` value that triggered a debounced fetch.
    pub last_request_input: String,
}

impl PathAutocompleteState {
    pub fn reset(&mut self) {
        if let Some(c) = self.cancel.as_ref() {
            c.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        if let Some(handle) = self.local_join.take() {
            let _ = handle.join();
        }
        self.remote_rx = None;
        self.cancel = None;
        self.results = None;
        self.loading = false;
        self.entries.clear();
        self.error = None;
        self.parent.clear();
        self.active_pane = None;
        self.debounce_at = None;
        self.debounce_parent.clear();
        self.last_request_input.clear();
    }
}

pub struct RecursiveSearchState {
    pub pane: FileActivePane,
    pub cancel: Arc<AtomicBool>,
    pub results: Arc<Mutex<Option<RecursiveSearchResult>>>,
    pub join: Option<JoinHandle<()>>,
}

impl RecursiveSearchState {
    pub fn take_if_done(&mut self) -> Option<RecursiveSearchResult> {
        let ready = {
            let guard = self.results.lock().ok()?;
            guard.is_some()
        };
        if !ready {
            return None;
        }
        if let Some(handle) = self.join.take() {
            let _ = handle.join();
        }
        self.results.lock().ok().and_then(|mut g| g.take())
    }

    pub fn request_cancel(&self) {
        self.cancel
            .store(true, std::sync::atomic::Ordering::Relaxed);
    }

    pub fn is_running(&self) -> bool {
        self.join.is_some() && self.results.lock().map(|g| g.is_none()).unwrap_or(false)
    }
}

pub struct FileManagerSession {
    pub id: String,
    /// Stable display name for the session header/sidebar/task switcher.
    pub name: String,
    /// Remote SSH host/IP copied from the connection configuration
    /// (`ssh_host`), not the local OS hostname.
    pub host: Option<String>,
    pub title: String,
    /// Bumped whenever UI-visible listing/panel state may have changed.
    /// Transfer progress uses [`Self::transfer_revision`] instead so large
    /// directory frames are not rebuilt on every transfer tick.
    pub revision: u64,
    /// Bumped when transfer progress/queue state may have changed.
    pub transfer_revision: u64,
    /// Saved SSH profile id (for sidebar「新窗口」).
    pub saved_conn_id: Option<String>,
    pub mode: FileManagerMode,
    pub remote: Option<RemotePane>,
    /// Left pane when `mode == LocalDual`.
    pub left_local: Option<FilePaneState>,
    pub right: FilePaneState,
    pub clipboard: Option<FileClipboard>,
    pub status: Option<String>,
    pub rename_dialog: RenameDialog,
    pub info_dialog: InfoDialog,
    pub transfer: FileTransferState,
    /// Anchor index for shift-range selection per pane.
    pub local_anchor: Option<usize>,
    pub right_anchor: Option<usize>,
    pub remote_anchor: Option<usize>,
    pub active_pane: FileActivePane,
    pub recursive_search: Option<RecursiveSearchState>,
    pub path_autocomplete: PathAutocompleteState,
    pub search_cancel: Arc<AtomicBool>,
    pub external_opens: Vec<ExternalOpenState>,
    pub text_edits: Vec<TextEditState>,
}

impl FileManagerSession {
    /// Stable session name shown in headers, sidebar rows and task cards.
    /// The current working path is projected separately as `SessionInfo.cwd`.
    pub fn tab_label(&self) -> String {
        let name = self.name.trim();
        let fallback = self.title.trim();
        let label = if !name.is_empty() {
            name
        } else if !fallback.is_empty() {
            fallback
        } else {
            "File Manager"
        };
        rsterm_platform::get().truncate_label(label, 32)
    }

    pub fn open_ssh(
        host: &str,
        port: u16,
        auth: rsterm_connection::ssh_auth::ResolvedSshAuth,
        jump_hosts: Vec<rsterm_connection::JumpHostSpec>,
        saved_conn_id: String,
    ) -> Result<Self, String> {
        let fallback_name = format!("{}@{host}", auth.username);
        let client = SftpClient::connect(
            host,
            port,
            auth,
            jump_hosts,
            Some(rsterm_connection::RepaintNotifier::default()),
        )?;
        let title = fallback_name.clone();
        Ok(Self {
            id: uuid::Uuid::new_v4().to_string(),
            revision: 0,
            transfer_revision: 0,
            name: title.clone(),
            host: Some(host.to_string()),
            title,
            saved_conn_id: Some(saved_conn_id),
            mode: FileManagerMode::SshSftp,
            remote: Some(RemotePane {
                client: Arc::new(client),
                cwd: "/".to_string(),
                needs_home: true,
                home_pending: None,
                list_pending: None,
                disk_pending: None,
                pending_navigate: None,
                path_edit: "/".to_string(),
                all_entries: Vec::new(),
                visible_indices: Vec::new(),
                selected: HashSet::new(),
                select_mode: false,
                focus_index: None,
                error: None,
                loading: true,
                sort_key: FileSortKey::Name,
                sort_asc: true,
                filter: String::new(),
                show_hidden: false,
                filter_case_sensitive: false,
                filter_regex: false,
                filter_recursive: false,
                storage_total: 0,
                storage_avail: 0,
            }),
            left_local: None,
            right: FilePaneState::new_local(home_dir()),
            clipboard: None,
            status: None,
            rename_dialog: RenameDialog::default(),
            info_dialog: InfoDialog::default(),
            transfer: FileTransferState::default(),
            local_anchor: None,
            right_anchor: None,
            remote_anchor: None,
            active_pane: FileActivePane::Remote,
            recursive_search: None,
            path_autocomplete: PathAutocompleteState::default(),
            search_cancel: Arc::new(AtomicBool::new(false)),
            external_opens: Vec::new(),
            text_edits: Vec::new(),
        })
    }

    pub fn open_local() -> Self {
        let home = home_dir();
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            revision: 0,
            transfer_revision: 0,
            name: "File Manager".to_string(),
            host: None,
            title: "File Manager".to_string(),
            saved_conn_id: None,
            mode: FileManagerMode::LocalDual,
            remote: None,
            left_local: Some(FilePaneState::new_local(home.clone())),
            right: FilePaneState::new_local(home),
            clipboard: None,
            status: None,
            rename_dialog: RenameDialog::default(),
            info_dialog: InfoDialog::default(),
            transfer: FileTransferState::default(),
            local_anchor: None,
            right_anchor: None,
            remote_anchor: None,
            active_pane: FileActivePane::LeftLocal,
            recursive_search: None,
            path_autocomplete: PathAutocompleteState::default(),
            search_cancel: Arc::new(AtomicBool::new(false)),
            external_opens: Vec::new(),
            text_edits: Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{FileManagerSession, TextEditInner};

    #[test]
    fn page_newlines_track_edits_for_global_line_numbers() {
        let mut inner = TextEditInner::new(
            vec!["line 1\nline 2\n".to_string(), "line 3\n".to_string()],
            17,
            "m".to_string(),
        );
        assert_eq!(inner.page_newlines, vec![2, 1]);
        assert!(inner.set_page(1, "line 3\nline 4\nline 5\n".to_string()));
        assert_eq!(inner.page_newlines, vec![2, 3]);
        assert!(!inner.set_page(1, "line 3\nline 4\nline 5\n".to_string()));
        inner.release_other_highlights(1);
        assert_eq!(inner.highlights.len(), 2);
    }

    #[test]
    fn page_revisions_stay_monotonic_across_replace_pages() {
        let mut inner = TextEditInner::new(vec!["one".to_string()], 3, "m".to_string());
        assert_eq!(inner.page_revisions, vec![1]);
        assert!(inner.set_page(0, "two".to_string()));
        assert_eq!(inner.page_revisions, vec![2]);
        inner.replace_pages(vec!["a".to_string(), "b".to_string()]);
        assert_eq!(inner.page_revisions, vec![3, 3]);
        assert_eq!(inner.page_newlines, vec![0, 0]);
        assert!(inner.set_page(1, "b\nc".to_string()));
        assert_eq!(inner.page_revisions, vec![3, 4]);
        assert_eq!(inner.page_newlines, vec![0, 1]);
    }

    #[test]
    fn tab_label_stays_session_name_when_path_changes() {
        rsterm_platform::init_platform();
        let mut fm = FileManagerSession::open_local();
        let before = fm.tab_label();
        if let Some(left) = fm.left_local.as_mut() {
            left.cwd = std::path::PathBuf::from("/tmp/another/working/path");
        }
        assert_eq!(fm.tab_label(), before);
        assert!(!fm.tab_label().contains('/'));
    }
}

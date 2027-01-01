//! Session runtime — terminal and file-manager state without workspace UI adapters.
//!
//! Owns per-session state and non-UI advancement (`drain`, files tick).
//! Workspace hosting and `WorkspaceContent` impls live in page crates.

pub mod connect_params;
pub mod drain;
pub mod file_manager;
pub mod files_cache;
pub mod listing;
pub mod terminal;
pub mod transfer;
pub mod view;

pub use connect_params::{ble_params, local_params, serial_params, ssh_auth, ssh_params};
pub use drain::{ConnectionViewAction, DrainOutcome, drain_connection, drain_connection_budgeted};
pub use file_manager::{
    ConflictPolicy, ExternalOpenState, FileActivePane, FileClipboard, FileClipboardMode,
    FileManagerMode, FileManagerSession, FilePaneState, FileTransferState, InfoDialog, InfoLine,
    PaneSide, PaneState, PasteTarget, PathAutocompleteResultSlot, PathAutocompleteState,
    RecursiveSearchResult, RecursiveSearchState, RemotePane, RenameDialog, TextEditInner,
    TextEditState, TextSearchCache, TextSearchMatchSpan, TransferJob, TransferTaskEntry,
    TransferTaskState,
};
pub use files_cache::{SessionFilesCache, tick_session_files};
pub use listing::{
    FileSortKey, ListingFilter, NameMatcher, name_matches, recompute_entries,
    recompute_entry_indices, sort_entries, sort_entry_indices,
};
pub use terminal::{
    ActiveSession, PortCoreState, PortUiState, TerminalSessionCore, normalize_paste_text,
    paste_payload,
};
pub use transfer::{TransferDone, apply_transfer_done};
pub use view::{
    CellPos, Point2, PortViewState, TerminalSearchMatch, TerminalSelection, TerminalTouchState,
    TerminalViewState, extract_range_text, extract_rectangular_text, search_screen,
    search_screen_regex,
};

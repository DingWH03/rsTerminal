//! Session-owned terminal view state (scroll, selection, touch).
//!
//! No egui types: painting-side caches live in the egui page crate.

mod selection_state;
mod state;

pub use selection_state::{
    CellPos, Point2, TerminalSearchMatch, TerminalSelection, TerminalTouchState,
    extract_range_text, extract_rectangular_text, search_screen, search_screen_regex,
};
pub use state::{PortViewState, TerminalViewState};

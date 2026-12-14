//! Session-owned terminal view state (scroll, selection, touch).
//!
//! No egui types: painting-side caches live in the egui page crate.

mod selection_state;
mod state;

pub use selection_state::{
    CellPos, Point2, TerminalSelection, TerminalTouchState, extract_range_text,
};
pub use state::{PortViewState, TerminalViewState};

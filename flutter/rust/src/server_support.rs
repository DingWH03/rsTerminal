//! Internal helpers for the bundled `rsterm-server` crate.
//!
//! These helpers are outside the `api` module so they are not part of the
//! flutter_rust_bridge surface. They expose shared, immutable engine
//! projections so the Web projection cache can avoid cloning unchanged or
//! already-encoded terminal frames.

use std::sync::Arc;

use crate::api::engine::Engine;
use crate::api::types::TerminalFrame;

/// Return the cached/shared terminal frame when its revision differs from
/// `since_revision` (`None` requests the current frame unconditionally).
pub fn terminal_frame_if_changed(
    engine: &Engine,
    id: &str,
    since_revision: Option<u64>,
) -> Option<Arc<TerminalFrame>> {
    match since_revision {
        Some(revision) => engine.terminal_frame_if_changed(id, revision),
        None => engine.terminal_frame_arc(id),
    }
}

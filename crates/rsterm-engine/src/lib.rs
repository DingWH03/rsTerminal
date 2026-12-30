//! Headless application-service core for rsTerminal.
//!
//! The crate owns transport-agnostic engine primitives extracted from the
//! Flutter/FRB adapter. It intentionally has no dependency on
//! `flutter_rust_bridge`, Flutter DTOs, or the desktop shell.

pub mod edit_monitor;
pub mod file_errors;
pub mod file_jobs;
pub mod file_panes;
pub mod input_route;
pub mod runtime_wake;
pub mod session_helpers;
pub mod state;
pub mod text;
pub mod tick_pool;

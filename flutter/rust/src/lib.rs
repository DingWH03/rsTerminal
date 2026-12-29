//! Rust side of the Flutter bridge.
//!
//! [`api::engine::Engine`] is the single runtime facade exposed through
//! `flutter_rust_bridge`; [`api::types`] contains the plain serializable DTOs
//! mirrored to Dart. Generated FFI glue lives in `frb_generated.rs` and is
//! regenerated only when the public Rust API changes.

#[cfg(target_os = "android")]
mod android_ble;
pub mod api;
mod frb_generated;
mod lock_recover;
mod runtime_wake;
pub mod server_support;

//! Black-box integration tests for `rsterm-server`.
//!
//! Each case launches the real server binary with isolated temp directories,
//! an ephemeral loopback port and synthetic web assets, then exercises the
//! documented HTTP/JSON-RPC surface over TCP. See `docs/testing.md` for the
//! case matrix, isolation rules and commands.

mod auth;
mod diagnostics;
mod long_poll;
mod persistence;
mod rpc;
mod support;
mod terminal_image;

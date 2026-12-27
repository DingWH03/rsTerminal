//! Narrow connect parameters — connection layer must not take persist DTOs.

use std::collections::HashMap;

use crate::ssh_auth::ResolvedSshAuth;

#[derive(Debug, Clone)]
pub struct LocalConnectParams {
    pub shell: Option<String>,
    pub working_dir: Option<String>,
    pub env_vars: HashMap<String, String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PortForwardKind {
    /// `-L`: listen locally and forward through the SSH server.
    Local,
    /// `-R`: ask the SSH server to listen and forward back to a local target.
    Remote,
    /// `-D`: local SOCKS5 proxy forwarding through the SSH server.
    Dynamic,
}

#[derive(Debug, Clone)]
pub struct PortForwardSpec {
    pub kind: PortForwardKind,
    pub bind_host: String,
    pub bind_port: u16,
    pub target_host: String,
    pub target_port: u16,
}

#[derive(Debug, Clone)]
pub struct JumpHostSpec {
    pub host: String,
    pub port: u16,
    pub auth: ResolvedSshAuth,
}

#[derive(Debug, Clone)]
pub struct SshConnectParams {
    /// Opaque tag for logging / agent session identity (usually connection id).
    pub session_tag: String,
    pub host: String,
    pub port: u16,
    pub env_vars: HashMap<String, String>,
    /// Optional ordered ProxyJump chain (closest hop first).
    pub jump_hosts: Vec<JumpHostSpec>,
    /// Port forwards started with this SSH session.
    pub forwards: Vec<PortForwardSpec>,
}

#[derive(Debug, Clone)]
pub struct SerialConnectParams {
    pub port: String,
    pub baud: u32,
}

#[derive(Debug, Clone)]
pub struct BleConnectParams {
    pub device: String,
}

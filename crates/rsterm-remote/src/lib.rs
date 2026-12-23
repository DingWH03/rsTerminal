//! Remote status agent protocol, metrics bus, and embedded reporter script.
//!
//! Wire format is compact tagged lines (`H`/`S`/`E`) with delta tags — see [`protocol`].
//!
//! ## UI consumers
//! Future status bar / Info tab should **only** read [`SessionMetrics::snapshot`] /
//! [`SessionMetrics::status_bar_line`] — do not open a second collector.

pub mod local;
pub mod protocol;
pub mod status;

pub use local::sample_local_status;
pub use protocol::{
    AgentToClient, ClientToAgent, MAX_FRAME_BYTES, PROTOCOL_VERSION, parse_agent_line, push_bytes,
};
pub use status::{
    CpuInfo, DiskInfo, METRICS_HISTORY_LEN, MemInfo, MetricsEvent, MetricsSample, MetricsSource,
    RemoteStatus, SessionMetrics, format_metrics_event,
};

/// POSIX shell agent uploaded to the remote host (no cross-compile).
pub const AGENT_SCRIPT: &str = include_str!("agent.sh");

/// Normalize shell script line endings before sending to the remote host.
///
/// A Windows checkout with `core.autocrlf=true` can embed CRLF bytes through
/// `include_str!`, which makes POSIX `sh` fail with `syntax error near
/// unexpected token 'in\r'`.
pub fn normalize_agent_script(script: &str) -> String {
    script.replace("\r\n", "\n").replace('\r', "\n")
}

/// Embedded agent script normalized to LF for remote `sh -s` execution.
pub fn agent_script_lf() -> String {
    normalize_agent_script(AGENT_SCRIPT)
}

pub fn agent_remote_path(session_tag: &str) -> String {
    let safe: String = session_tag
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '_' })
        .take(32)
        .collect();
    format!("/tmp/rsterm-agent-{safe}.sh")
}

#[cfg(test)]
mod tests {
    use super::{agent_script_lf, normalize_agent_script};

    #[test]
    fn agent_script_normalizes_crlf_from_windows_checkouts() {
        let source = "#!/bin/sh\r\ncase $0 in\r\n  *rsterm-agent*) ;;\r\nesac\r\n";
        let normalized = normalize_agent_script(source);
        assert!(!normalized.contains('\r'));
        assert!(normalized.contains("case $0 in\n"));
        assert!(!agent_script_lf().contains('\r'));
    }
}

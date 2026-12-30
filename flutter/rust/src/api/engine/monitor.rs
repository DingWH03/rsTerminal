//! Host monitor snapshots and serial/BLE device enumeration.

use super::*;

impl Engine {
    // ───────────────────────── monitor ─────────────────────────

    pub fn monitor(&self, id: String) -> MonitorData {
        let Some(slot) = self.sessions.get(&id) else {
            return MonitorData::default();
        };
        let entry = slot.lock();
        let Some(term) = entry.as_terminal() else {
            return MonitorData::default();
        };
        let snapshot = term.core.metrics.snapshot();
        let history: Vec<MetricsPoint> = term
            .core
            .metrics
            .history()
            .into_iter()
            .map(|p| MetricsPoint {
                ts_ms: p.ts_ms,
                load1: p.load1 as f64,
                mem_used_ratio: p.mem_used_ratio as f64,
                disk_used_ratio: p.disk_used_ratio as f64,
                net_rx_bps: p.net_rx_bps as f64,
                net_tx_bps: p.net_tx_bps as f64,
            })
            .collect();
        MonitorData {
            available: snapshot.is_some() || !history.is_empty(),
            status: snapshot.as_ref().map(status_to_data),
            history,
        }
    }

    pub fn monitor_revision(&self, id: String) -> u64 {
        let Some(slot) = self.sessions.get(&id) else {
            return 0;
        };
        let entry = slot.lock();
        entry
            .as_terminal()
            .map(|term| term.core.metrics.revision())
            .unwrap_or(0)
    }

    /// Drain queued remote-agent debug events (currently logged, kept for parity).
    pub fn drain_metrics_events(&self, id: String) -> Vec<String> {
        let Some(slot) = self.sessions.get(&id) else {
            return Vec::new();
        };
        let entry = slot.lock();
        let Some(term) = entry.as_terminal() else {
            return Vec::new();
        };
        term.core
            .metrics
            .drain_events()
            .into_iter()
            .map(|e| match e {
                MetricsEvent::AgentStarted { remote_path } => {
                    format!("agent started {remote_path}")
                }
                MetricsEvent::AgentStartFailed { error } => format!("agent failed: {error}"),
                MetricsEvent::Hello { agent, ver } => format!("agent {agent} {ver}"),
                MetricsEvent::Status(_) => "status".to_string(),
                MetricsEvent::AgentClosed { reason } => format!("agent closed: {reason}"),
                MetricsEvent::ParseError { error } => format!("parse error: {error}"),
            })
            .collect()
    }

    // ───────────────────────── devices ─────────────────────────

    #[flutter_rust_bridge::frb(ignore)]
    pub fn serial_ports(&self) -> Vec<SerialPortData> {
        enumeration::enumerate_serial_ports()
            .into_iter()
            .map(|d| SerialPortData {
                name: d.path,
                label: d.label,
            })
            .collect()
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn scan_ble(&self) -> Vec<String> {
        enumeration::scan_ble_devices_blocking().unwrap_or_default()
    }

    pub async fn serial_ports_offload(&self) -> Vec<SerialPortData> {
        let engine = self.clone();
        super::offload(move || engine.serial_ports()).await
    }

    pub async fn scan_ble_offload(&self) -> Vec<String> {
        let engine = self.clone();
        super::offload(move || engine.scan_ble()).await
    }
}

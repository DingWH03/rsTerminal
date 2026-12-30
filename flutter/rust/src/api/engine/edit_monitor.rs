//! External-change polling projection for files opened in the built-in editor.

use super::*;

#[allow(unused_imports)]
pub(super) use rsterm_engine::edit_monitor::{EditMonitor, apply_monitor_result};

pub(super) fn poll_text_edit_monitors(
    monitors: &Mutex<MonitorStore>,
    monitor_remote: bool,
) -> Vec<TextEditEventData> {
    rsterm_engine::edit_monitor::poll_text_edit_monitors(monitors, monitor_remote)
        .into_iter()
        .map(|event| TextEditEventData {
            session_id: event.session_id,
            edit_id: event.edit_id,
            name: event.name,
            kind: event.kind,
            message: None,
        })
        .collect()
}

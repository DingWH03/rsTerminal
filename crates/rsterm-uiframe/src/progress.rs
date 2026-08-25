//! Transfer / progress chrome for toolbars and queue panels.

use egui::{Response, Ui};

use crate::buttons;
use crate::tokens;

/// Compact progress + label (+ optional stop) for a toolbar strip.
pub struct TransferChrome<'a> {
    pub progress: f32,
    pub label: &'a str,
    pub bar_width: f32,
    pub stop_label: Option<&'a str>,
}

/// Outcome of painting transfer chrome.
#[derive(Default)]
pub struct TransferChromeOutcome {
    pub stop_clicked: bool,
}

/// Paint progress bar, caption label, and optional stop button.
pub fn paint_transfer_chrome(ui: &mut Ui, chrome: TransferChrome<'_>) -> TransferChromeOutcome {
    let mut out = TransferChromeOutcome::default();
    ui.add(
        egui::ProgressBar::new(chrome.progress.clamp(0.0, 1.0))
            .desired_width(chrome.bar_width)
            .show_percentage(),
    );
    ui.label(
        egui::RichText::new(chrome.label)
            .size(tokens::text::CAPTION)
            .color(ui.visuals().weak_text_color()),
    );
    if let Some(stop) = chrome.stop_label {
        let resp: Response = ui.add(buttons::toolbar_text(ui, stop));
        if resp.clicked() {
            out.stop_clicked = true;
        }
    }
    out
}

/// Toolbar strip width used in file-manager top bar.
pub const TOOLBAR_BAR_WIDTH: f32 = 72.0;
/// Queue panel progress width.
pub const QUEUE_BAR_WIDTH: f32 = 200.0;

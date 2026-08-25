//! Bottom action bar for multi-select / clipboard chrome.

use egui::{Button, Response, Ui};

use crate::tokens;

/// One labeled action in a bottom bar.
pub struct ActionBarItem<'a> {
    pub label: &'a str,
    pub enabled: bool,
    pub primary: bool,
}

/// Paint a horizontal action bar. Returns which item index was clicked (`None` if none).
pub fn paint_action_bar(ui: &mut Ui, items: &[ActionBarItem<'_>]) -> Option<usize> {
    let mut clicked = None;
    ui.separator();
    ui.horizontal(|ui| {
        ui.set_min_height(tokens::size::BOTTOM_BAR);
        ui.style_mut().spacing.button_padding = egui::vec2(tokens::space::MD, tokens::space::SM);
        for (i, item) in items.iter().enumerate() {
            let btn = Button::new(item.label).min_size(egui::vec2(0.0, tokens::size::BUTTON));
            let resp: Response = if item.enabled {
                ui.add(btn)
            } else {
                ui.add_enabled(false, btn)
            };
            if resp.clicked() {
                clicked = Some(i);
            }
        }
    });
    clicked
}

//! Modal and pane overlay scrims.

use egui::{Color32, Context, Id, Order, Sense};

use crate::tokens::SemanticPalette;

/// Full-window dimmer below [`Order::Foreground`] dialogs so buttons stay clickable.
pub fn modal_scrim(ctx: &Context, id: Id) {
    let screen = ctx.content_rect();
    let dark = ctx.global_style().visuals.dark_mode;
    let fill = if dark {
        Color32::from_rgba_unmultiplied(0, 0, 0, 120)
    } else {
        Color32::from_rgba_unmultiplied(20, 32, 48, 90)
    };
    egui::Area::new(id)
        .order(Order::Middle)
        .fixed_pos(screen.min)
        .interactable(true)
        .sense(Sense::click_and_drag())
        .show(ctx, |ui| {
            let (rect, _resp) = ui.allocate_exact_size(screen.size(), Sense::click_and_drag());
            ui.painter().rect_filled(rect, 0.0, fill);
        });
}

/// Pane-local overlay fill from semantic `surface_0` with alpha (connecting / disconnected).
pub fn pane_scrim(ui: &egui::Ui, alpha: u8) -> Color32 {
    let base = SemanticPalette::for_dark_mode(ui.visuals().dark_mode).surface_0;
    Color32::from_rgba_unmultiplied(base.r(), base.g(), base.b(), alpha)
}

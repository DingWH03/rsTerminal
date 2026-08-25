//! Small modal notices painted by the UI layer (quit confirm, connection errors).
//!
//! These stay as **embedded** centered windows (not native OS viewports) so the
//! dimmer cannot cover the dialog buttons, and the main UI is properly blocked.

use crate::uiframe::buttons;
use crate::uiframe::overlay;
use crate::uiframe::tokens;

/// Paint quit-with-sessions confirmation. Returns `true` if the user confirmed.
///
/// Embedded centered modal: dims and blocks the host; dialog stays clickable.
pub fn paint_quit_confirm(ctx: &egui::Context, open: &mut bool, session_count: usize) -> bool {
    if !*open {
        return false;
    }

    overlay::modal_scrim(ctx, egui::Id::new("quit_confirm_dimmer"));

    let mut confirmed = false;
    let mut open_flag = true;

    egui::Window::new(crate::i18n_bridge::tr("quit_with_sessions_title").as_str())
        .id(egui::Id::new("quit_confirm_dialog"))
        .open(&mut open_flag)
        .collapsible(false)
        .resizable(false)
        .anchor(egui::Align2::CENTER_CENTER, egui::vec2(0.0, 0.0))
        .order(egui::Order::Foreground)
        .show(ctx, |ui| {
            ui.set_max_width(400.0);
            ui.add_space(tokens::space::LG);
            let count = session_count.to_string();
            ui.label(
                egui::RichText::new(crate::i18n_bridge::tr_args(
                    "quit_with_sessions_body",
                    &[("count", &count)],
                ))
                .size(tokens::text::EMPHASIS)
                .color(ui.visuals().text_color()),
            );
            ui.add_space(tokens::space::XL + tokens::space::LG);
            ui.horizontal(|ui| {
                if ui
                    .add(buttons::cancel(ui, &crate::i18n_bridge::tr("cancel")))
                    .clicked()
                {
                    *open = false;
                }

                let confirm = crate::i18n_bridge::tr("quit_with_sessions_confirm");
                if ui
                    .add(
                        buttons::danger(ui, &confirm)
                            .min_size(egui::vec2(buttons::BTN_W_PRIMARY, tokens::size::BUTTON)),
                    )
                    .clicked()
                {
                    confirmed = true;
                    *open = false;
                }
            });
        });

    if !open_flag {
        *open = false;
    }
    confirmed
}

/// Paint a connection-failure notice; clears `notice` when dismissed.
pub fn paint_connection_notice(ctx: &egui::Context, notice: &mut Option<String>) {
    let Some(msg) = notice.clone() else {
        return;
    };

    overlay::modal_scrim(ctx, egui::Id::new("connection_notice_dimmer"));

    let mut dismiss = false;
    let mut open_flag = true;

    egui::Window::new(crate::i18n_bridge::tr("connection_failed").as_str())
        .id(egui::Id::new("connection_notice_dialog"))
        .open(&mut open_flag)
        .collapsible(false)
        .resizable(false)
        .anchor(egui::Align2::CENTER_CENTER, egui::vec2(0.0, 0.0))
        .order(egui::Order::Foreground)
        .show(ctx, |ui| {
            ui.set_max_width(420.0);
            ui.add_space(tokens::space::SM);
            ui.label(
                egui::RichText::new(&msg)
                    .size(tokens::text::EMPHASIS)
                    .color(ui.visuals().text_color()),
            );
            ui.add_space(tokens::space::XL);
            let ok_label = crate::i18n_bridge::tr("ok");
            if ui.add(buttons::primary(ui, &ok_label)).clicked() {
                dismiss = true;
            }
        });

    if dismiss || !open_flag {
        *notice = None;
    }
}

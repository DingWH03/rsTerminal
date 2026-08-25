use rsterm_connection::ConnectionState;
use rsterm_session_core::{ActiveSession, ConnectionViewAction};
use rsterm_uiframe::animation::Fade;
use rsterm_uiframe::buttons;
use rsterm_uiframe::overlay;
use rsterm_uiframe::style;
use rsterm_uiframe::tokens;

/// Draws a blocking connection-state overlay.
///
/// `Some` means the terminal surface must not be rendered for this frame.
pub(super) fn render(
    ui: &mut egui::Ui,
    session: &ActiveSession,
    area_size: egui::Vec2,
) -> Option<ConnectionViewAction> {
    let labels = crate::labels::labels();
    if let Some(msg) = session.core.disconnect_message.as_ref() {
        return Some(render_disconnected(ui, session, area_size, msg, &labels));
    }
    if matches!(session.core.handle.state, ConnectionState::Connecting) {
        let scrim = overlay::pane_scrim(ui, 180);
        let opacity = tick_overlay_fade(ui, egui::Id::new("terminal_connecting_fade"));
        egui::Frame::new().fill(scrim).show(ui, |ui| {
            ui.set_opacity(opacity);
            ui.set_min_size(area_size);
            ui.vertical_centered(|ui| {
                ui.add_space(area_size.y * 0.35);
                ui.label(
                    egui::RichText::new(&labels.connecting)
                        .size(tokens::text::EMPHASIS)
                        .color(ui.visuals().weak_text_color()),
                );
            });
        });
        return Some(ConnectionViewAction::None);
    }
    None
}

fn tick_overlay_fade(ui: &mut egui::Ui, fade_id: egui::Id) -> f32 {
    let mut fade = ui
        .ctx()
        .data(|d| d.get_temp::<Fade>(fade_id))
        .unwrap_or_else(Fade::hidden);
    fade.show();
    let dt = ui.input(|i| i.stable_dt);
    if fade.tick(dt) {
        ui.ctx().request_repaint();
    }
    let opacity = fade.opacity().max(0.4);
    ui.ctx().data_mut(|d| d.insert_temp(fade_id, fade));
    opacity
}

fn render_disconnected(
    ui: &mut egui::Ui,
    session: &ActiveSession,
    area_size: egui::Vec2,
    message: &str,
    labels: &crate::labels::TerminalLabels,
) -> ConnectionViewAction {
    let lost = matches!(session.core.handle.state, ConnectionState::Lost(_));
    let title: String = if lost {
        labels.disconnected.clone()
    } else {
        labels.connection_failed.clone()
    };
    let can_reconnect = session.core.saved_conn_id.is_some();
    let mut reconnect = false;
    let mut close = false;

    let scrim = overlay::pane_scrim(ui, 220);
    let opacity = tick_overlay_fade(ui, egui::Id::new("terminal_disconnected_fade"));
    egui::Frame::new().fill(scrim).show(ui, |ui| {
        ui.set_opacity(opacity);
        ui.set_min_size(area_size);
        ui.vertical_centered(|ui| {
            ui.add_space(area_size.y * 0.25);
            ui.label(
                egui::RichText::new(title)
                    .size(tokens::text::HEADING)
                    .strong()
                    .color(style::RED),
            );
            ui.add_space(tokens::space::LG);
            ui.label(
                egui::RichText::new(message)
                    .size(tokens::text::EMPHASIS)
                    .color(ui.visuals().text_color()),
            );
            ui.add_space(tokens::space::XL);
            if can_reconnect {
                if ui
                    .add(
                        buttons::primary(ui, &labels.reconnect)
                            .min_size(egui::vec2(120.0, tokens::size::BUTTON)),
                    )
                    .clicked()
                {
                    reconnect = true;
                }
                ui.add_space(tokens::space::LG);
            }
            if ui
                .add(
                    buttons::secondary(ui, &labels.close)
                        .min_size(egui::vec2(buttons::BTN_W_PRIMARY, tokens::size::BUTTON)),
                )
                .clicked()
            {
                close = true;
            }
        });
    });

    if reconnect && let Some(id) = session.core.saved_conn_id.as_ref() {
        return ConnectionViewAction::Reconnect(id.clone());
    }
    if close {
        return ConnectionViewAction::CloseSession;
    }
    ConnectionViewAction::None
}

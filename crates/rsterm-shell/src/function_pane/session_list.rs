//! Session list in the function pane.

use std::collections::{HashMap, HashSet};

use crate::connection_display::workspace_session_icon;
use crate::session_host::WorkspaceSession;
use crate::uiframe::components::compact_list_row::{CompactListRow, ListRowDensity};
use crate::uiframe::components::empty_state::{EmptyStateConfig, paint_empty_state};
use crate::uiframe::interactive::{self, AccentTone};
use crate::uiframe::tokens;
use crate::uiframe::vector_icons::{self, Icon};

pub struct SessionListContext<'a> {
    pub split_enabled: bool,
    pub visible_sessions: &'a HashSet<String>,
    pub session_accents: &'a HashMap<String, egui::Color32>,
}

/// Session row action result.
pub struct SessionRowAction {
    pub select_session: Option<String>,
    pub close_session: Option<String>,
    pub start_session_drag: Option<String>,
    pub duplicate_session: Option<String>,
}

pub fn paint_session_rows(
    ui: &mut egui::Ui,
    sessions: &[WorkspaceSession],
    active_id: Option<&str>,
    ctx: &SessionListContext<'_>,
) -> SessionRowAction {
    let mut action = SessionRowAction {
        select_session: None,
        close_session: None,
        start_session_drag: None,
        duplicate_session: None,
    };

    if sessions.is_empty() {
        paint_empty_state(
            ui,
            EmptyStateConfig::compact(
                Icon::Sessions,
                &crate::i18n_bridge::tr("sidebar_no_sessions"),
                None,
            ),
        );
        return action;
    }

    for session in sessions {
        paint_session_row(ui, session, active_id, ctx, &mut action);
    }

    action
}

fn paint_session_row(
    ui: &mut egui::Ui,
    session: &WorkspaceSession,
    active_id: Option<&str>,
    ctx: &SessionListContext<'_>,
    action: &mut SessionRowAction,
) {
    let in_background = !ctx.visible_sessions.contains(session.id());
    let active = active_id == Some(session.id());
    let show_dup = session.sidebar_has_new_window();
    let title = format!(
        "{} {}",
        workspace_session_icon(session),
        session.tab_label()
    );
    let pane_accent = ctx.session_accents.get(session.id()).copied();
    let title_color = session_title_color(ui, active, in_background, pane_accent);
    let accent_stripe = pane_accent.filter(|_| !in_background);
    let trailing_w = if show_dup {
        tokens::size::TOOLBAR_WIDTH * 2.0 + tokens::space::SM
    } else {
        tokens::size::TOOLBAR_WIDTH
    };

    let sense = if ctx.split_enabled {
        egui::Sense::click_and_drag()
    } else {
        egui::Sense::click()
    };

    let outcome = CompactListRow {
        id: ui.id().with(("sess_row", session.id())),
        density: ListRowDensity::Compact,
        title: &title,
        subtitle: None,
        leading: None,
        selected: active,
        accent_stripe,
        title_color: Some(title_color),
        sense,
        trailing_width: trailing_w,
        menu_open: false,
    }
    .show(ui);

    let Some(row_resp) = outcome.response else {
        return;
    };
    let dragged = ctx.split_enabled && row_resp.dragged() && row_resp.drag_delta().length() > 6.0;
    if row_resp.drag_started() && ctx.split_enabled {
        action.start_session_drag = Some(session.id().to_string());
    }
    if row_resp.clicked() && !dragged {
        action.select_session = Some(session.id().to_string());
    }
    if in_background {
        row_resp.on_hover_text(crate::i18n_bridge::tr("background_session"));
    }

    let Some(trail) = outcome.trailing_rect else {
        return;
    };
    let weak_color = ui.visuals().weak_text_color();
    let icon_sz = egui::vec2(tokens::size::TOOLBAR_WIDTH, tokens::size::TOOLBAR_HEIGHT);

    let close_rect = egui::Rect::from_center_size(
        egui::pos2(trail.right() - icon_sz.x * 0.5, trail.center().y),
        icon_sz,
    );
    let close_resp = ui.interact(
        close_rect,
        ui.id().with(("sess_close", session.id())),
        egui::Sense::click(),
    );
    if close_resp.clicked() {
        action.close_session = Some(session.id().to_string());
    }
    close_resp.on_hover_text(crate::i18n_bridge::tr("close_pane"));
    vector_icons::paint(ui, close_rect, Icon::Close, weak_color, 1.3);

    if show_dup {
        let dup_rect = egui::Rect::from_center_size(
            egui::pos2(
                close_rect.left() - icon_sz.x * 0.5 - tokens::space::XS,
                trail.center().y,
            ),
            icon_sz,
        );
        let dup_resp = ui.interact(
            dup_rect,
            ui.id().with(("sess_dup", session.id())),
            egui::Sense::click(),
        );
        if dup_resp.clicked() {
            action.duplicate_session = Some(session.id().to_string());
        }
        dup_resp.on_hover_text(crate::i18n_bridge::tr("new_window"));
        vector_icons::paint(ui, dup_rect, Icon::NewWindow, weak_color, 1.2);
    }
}

fn session_title_color(
    ui: &egui::Ui,
    active: bool,
    in_background: bool,
    pane_accent: Option<egui::Color32>,
) -> egui::Color32 {
    if let Some(accent) = pane_accent {
        if in_background {
            interactive::accent_tone(accent, AccentTone::Dimmed)
        } else if active {
            accent
        } else {
            interactive::accent_tone(accent, AccentTone::Secondary)
        }
    } else if active {
        ui.visuals().selection.stroke.color
    } else if in_background {
        ui.visuals().weak_text_color()
    } else {
        ui.visuals().text_color()
    }
}

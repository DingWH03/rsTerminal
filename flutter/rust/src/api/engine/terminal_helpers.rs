//! Terminal frame DTO projection and encoding helpers.

use super::*;
pub(super) use rsterm_terminal::frame::encode_mouse_event;
use rsterm_terminal::frame::{
    FrameRowCache, FrameTheme, FrameView, build_frame_cached as build_frame_domain,
};

pub(super) fn build_frame_cached(
    term: &ActiveSession,
    cache: &mut FrameRowCache,
    profile: &TerminalProfile,
    revision: u64,
    auto_highlight: bool,
) -> TerminalFrame {
    let screen = &term.core.terminal.screen;
    let palette = std::array::from_fn(|i| {
        let c = profile.theme.ansi_color(i as u8);
        (c.r, c.g, c.b)
    });
    let theme = FrameTheme {
        fg: (profile.theme.fg.r, profile.theme.fg.g, profile.theme.fg.b),
        bg: (profile.theme.bg.r, profile.theme.bg.g, profile.theme.bg.b),
        palette,
    };
    let frame = build_frame_domain(
        screen,
        FrameView {
            session_id: &term.core.id,
            rows: term.view.grid_rows,
            cols: term.view.grid_cols,
            scroll_offset: term.view.scroll_offset as u32,
        },
        &theme,
        profile.bold_is_bright,
        revision,
        auto_highlight,
        screen.palette_override_epoch(),
        cache,
    );
    TerminalFrame {
        session_id: frame.session_id,
        revision: frame.revision,
        rows: frame.rows,
        cols: frame.cols,
        cursor_row: frame.cursor_row,
        cursor_col: frame.cursor_col,
        cursor_visible: frame.cursor_visible,
        scroll_offset: frame.scroll_offset,
        max_scroll_offset: frame.max_scroll_offset,
        viewport_start: frame.viewport_start,
        alternate_screen: frame.alternate_screen,
        bracketed_paste: frame.bracketed_paste,
        mouse_reporting: frame.mouse_reporting,
        mouse_report_clicks: frame.mouse_report_clicks,
        mouse_report_drag: frame.mouse_report_drag,
        mouse_report_motion: frame.mouse_report_motion,
        mouse_encoding: u32::from(frame.mouse_encoding),
        focus_reporting: frame.focus_reporting,
        app_cursor_keys: frame.app_cursor_keys,
        app_keypad: frame.app_keypad,
        modify_other_keys: u32::from(frame.modify_other_keys),
        kitty_keyboard: u32::from(frame.kitty_keyboard),
        cursor_style: u32::from(frame.cursor_style),
        pointer_shape: frame.pointer_shape,
        notification_seq: frame.notification_seq,
        notification_title: frame.notification_title,
        notification_body: frame.notification_body,
        title: frame.title,
        cwd: frame.cwd,
        bell_seq: frame.bell_seq,
        clipboard_seq: frame.clipboard_seq,
        clipboard_text: frame.clipboard_text,
        cursor_color: frame.cursor_color,
        cells: frame
            .cells
            .into_iter()
            .map(|cell| TerminalCellData {
                code: cell.code,
                fg: cell.fg,
                bg: cell.bg,
                flags: cell.flags,
                grapheme: cell.grapheme,
                underline_color: cell.underline_color,
            })
            .collect(),
        links: frame
            .links
            .into_iter()
            .map(|link| TerminalLinkData {
                row: link.row,
                col: link.col,
                length: link.length,
                url: link.url,
            })
            .collect(),
        clusters: frame
            .clusters
            .into_iter()
            .map(|cluster| TerminalClusterData {
                id: cluster.id,
                text: cluster.text,
            })
            .collect(),
        images: frame
            .images
            .into_iter()
            .map(|image| TerminalImageData {
                id: image.id,
                image_id: image.image_id,
                row: image.row,
                col: image.col,
                cols: image.cols,
                rows: image.rows,
            })
            .collect(),
        bidi_rows: frame
            .bidi_rows
            .into_iter()
            .map(|row| TerminalBidiRowData {
                row: row.row,
                visual_to_logical: row.visual_to_logical.into_iter().map(u32::from).collect(),
                logical_to_visual: row.logical_to_visual.into_iter().map(u32::from).collect(),
                runs: row
                    .runs
                    .into_iter()
                    .map(|run| TerminalBidiRunData {
                        start_col: u32::from(run.start_col),
                        cols: u32::from(run.cols),
                        visual_col: u32::from(run.visual_col),
                        level: u32::from(run.level),
                    })
                    .collect(),
            })
            .collect(),
    }
}

pub(super) fn rgba_to_argb(c: Rgba) -> u32 {
    ((c.a as u32) << 24) | ((c.r as u32) << 16) | ((c.g as u32) << 8) | c.b as u32
}

pub(super) fn argb_to_rgba(v: u32) -> Rgba {
    Rgba {
        a: ((v >> 24) & 0xFF) as u8,
        r: ((v >> 16) & 0xFF) as u8,
        g: ((v >> 8) & 0xFF) as u8,
        b: (v & 0xFF) as u8,
    }
}

/// Refresh the lock-free input cache from the session's active terminal screen.
pub(super) fn sync_input_cache(slot: &SessionSlot, term: &ActiveSession) {
    let screen = &term.core.terminal.screen;
    slot.set_mouse_state(screen.mouse_tracking_active(), screen.mouse_encoding());
}

/// Apply a scroll offset under the session lock, updating view/frame revision.
/// Returns true when the stored scroll offset changed.
pub(super) fn apply_scroll_offset(
    term: &mut ActiveSession,
    slot: &SessionSlot,
    offset: u32,
) -> bool {
    let max = term
        .core
        .terminal
        .screen
        .max_scroll_offset(term.view.grid_rows);
    let next = (offset as usize).min(max);
    if next == term.view.scroll_offset {
        return false;
    }
    term.view.scroll_offset = next;
    term.view.frame_revision = term.view.frame_revision.wrapping_add(1);
    slot.set_frame_revision(term.view.frame_revision);
    true
}

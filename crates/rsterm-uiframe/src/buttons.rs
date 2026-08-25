//! Theme-aware dialog and chrome buttons.
//!
//! Prefer these over raw `egui::Button` + hardcoded fills so light/dark accents stay consistent.

use egui::{Button, Color32, Stroke, Ui, Vec2};

use crate::tokens::{self, SemanticPalette};

/// Standard cancel / secondary dialog button width.
pub const BTN_W_CANCEL: f32 = 88.0;
/// Standard primary dialog button width.
pub const BTN_W_PRIMARY: f32 = 96.0;
/// Compact stop / tertiary toolbar text button width.
pub const BTN_W_COMPACT: f32 = 56.0;

fn palette(ui: &Ui) -> SemanticPalette {
    SemanticPalette::for_dark_mode(ui.visuals().dark_mode)
}

/// Primary accent-filled button (Save / OK / Reconnect).
pub fn primary<'a>(ui: &Ui, label: &'a str) -> Button<'a> {
    let accent = palette(ui).accent;
    Button::new(label)
        .fill(accent)
        .stroke(Stroke::new(0.0, Color32::TRANSPARENT))
        .corner_radius(tokens::radius::SM)
        .min_size(Vec2::new(0.0, tokens::size::BUTTON))
}

/// Primary button with standard dialog width.
pub fn primary_dialog<'a>(ui: &Ui, label: &'a str) -> Button<'a> {
    primary(ui, label).min_size(Vec2::new(BTN_W_PRIMARY, tokens::size::BUTTON))
}

/// Secondary / cancel button.
pub fn secondary<'a>(ui: &Ui, label: &'a str) -> Button<'a> {
    Button::new(label)
        .fill(ui.visuals().widgets.inactive.bg_fill)
        .corner_radius(tokens::radius::SM)
        .min_size(Vec2::new(0.0, tokens::size::BUTTON))
}

/// Cancel button with standard dialog width.
pub fn cancel<'a>(ui: &Ui, label: &'a str) -> Button<'a> {
    secondary(ui, label).min_size(Vec2::new(BTN_W_CANCEL, tokens::size::BUTTON))
}

/// Destructive confirm (quit / delete).
pub fn danger<'a>(_ui: &Ui, label: &'a str) -> Button<'a> {
    Button::new(label)
        .fill(tokens::RED)
        .stroke(Stroke::new(0.0, Color32::TRANSPARENT))
        .corner_radius(tokens::radius::SM)
        .min_size(Vec2::new(0.0, tokens::size::BUTTON))
}

/// Compact toolbar-height text button (e.g. Stop transfer).
pub fn toolbar_text<'a>(_ui: &Ui, label: &'a str) -> Button<'a> {
    Button::new(label)
        .corner_radius(tokens::radius::SM)
        .min_size(Vec2::new(BTN_W_COMPACT, tokens::size::TOOLBAR_HEIGHT))
}

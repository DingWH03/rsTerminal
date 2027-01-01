//! Terminal screen state, scrollback, cursor control, resize reflow and character sets.
//!
//! Layout helpers, parser event handling, OSC semantic state and termcap
//! helpers live in focused submodules while keeping a single `Screen` type.

use std::borrow::Cow;
use std::collections::{BTreeSet, HashMap, VecDeque};

use crate::parser::TermEvent;

/// Scrollback buffer size
const TAB_STOPS_EVERY: usize = 8;

/// Max scrollback lines (configurable per screen)
const MAX_SCROLLBACK: usize = 100_000;

/// Fallback ANSI 16-color palette (matches the default terminal profile).
const DEFAULT_PALETTE_RGB: [(u8, u8, u8); 16] = [
    (0, 0, 0),
    (205, 49, 49),
    (13, 188, 121),
    (229, 229, 16),
    (36, 114, 200),
    (188, 63, 188),
    (17, 168, 205),
    (220, 220, 220),
    (102, 102, 102),
    (241, 76, 76),
    (35, 209, 139),
    (245, 245, 67),
    (59, 142, 234),
    (214, 112, 214),
    (41, 184, 219),
    (255, 255, 255),
];

mod auto_color;
mod bidi;
mod budget;
mod graphics;
mod handler;
mod images;
mod layout;
mod osc;
mod semantic;
mod termcap;

use auto_color::*;
pub use auto_color::{AutoColor, compute_row_auto_colors};
pub use bidi::{BidiRowLayout, BidiRun};
use images::*;
pub use images::{DEFAULT_GLOBAL_IMAGE_BYTES, ImageBudget, ScreenImage};
use layout::*;
pub use layout::{Cell, cell_display_width, char_display_width};
use semantic::*;
pub use semantic::{Osc133Kind, SemanticShell};
use termcap::*;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Color {
    Default,
    Indexed(u8),
    Rgb(u8, u8, u8),
}

#[derive(Debug, Default, Clone)]
struct KittyChunk {
    data: String,
    action: String,
    quiet: u32,
    columns: Option<usize>,
    rows: Option<usize>,
}

pub struct Screen {
    /// Visible screen rows (row-major, index 0 = top line)
    pub cells: Vec<Vec<Cell>>,
    /// Rows whose stored auto-color categories need refreshing.
    dirty_auto_rows: Vec<bool>,
    /// Whether output written to the main screen receives stored auto-colors.
    /// Disabling does not color existing rows; enabling only affects future output.
    auto_highlight_enabled: bool,
    pub rows: usize,
    pub cols: usize,

    pub cursor_x: usize,
    pub cursor_y: usize,

    saved_cursor_x: usize,
    saved_cursor_y: usize,
    saved_attrs: Cell,
    saved_charset: u8,
    saved_g0_charset: Charset,
    saved_g1_charset: Charset,
    saved_origin_mode: bool,
    saved_auto_wrap: bool,
    saved_pending_wrap: bool,

    /// Grapheme cluster table (index 0 unused) and dedupe map.
    graphemes: Vec<Box<str>>,
    grapheme_ids: HashMap<String, u32>,
    grapheme_epoch: u64,
    /// True after a zero-width joiner was appended, so the next scalar joins.
    join_next_grapheme: bool,
    /// Last printed grapheme payload, used by REP (CSI Ps b).
    last_printed: Option<String>,

    scroll_top: usize,
    scroll_bottom: usize,

    current_attrs: Cell,
    default_attrs: Cell,

    /// Tab stops per column
    tab_stops: Vec<bool>,

    /// Scrollback buffer (newer lines at end) as logical lines
    scrollback: VecDeque<LogicalLine>,
    scrollback_limit: usize,
    /// Estimated bytes retained by scrollback logical cells/headers (diagnostics).
    scrollback_bytes: usize,
    next_logical_id: u64,
    /// Logical lines whose auto-color pass must be refreshed by the tick worker.
    dirty_scrollback_ids: BTreeSet<u64>,
    /// Per-line cell offset already snapshotted for long scrollback lines so
    /// tokenization can resume within the per-tick row budget.
    dirty_scrollback_progress: HashMap<u64, usize>,

    /// Absolute prefix sum of visual row counts per scrollback logical line.
    /// Relative starts are `visual_starts[i] - visual_row_base`; keeping the
    /// base offset makes front trimming O(1) instead of shifting every line.
    visual_starts: VecDeque<usize>,
    visual_row_base: usize,
    /// Total visual rows across retained scrollback logical lines at current cols.
    visual_row_count: usize,

    /// Whether cursor is visible
    pub cursor_visible: bool,

    /// Whether each visible row is a soft-wrapped continuation of the row above it.
    /// Used by [`Self::reflow_content`] to re-wrap text when the terminal width changes.
    wrapped: Vec<bool>,

    /// Main screen saved while alternate screen (vim, less, etc.) is active.
    saved_main: Option<MainScreenState>,

    /// Current character set designator
    charset: u8,
    g0_charset: Charset,
    g1_charset: Charset,

    /// Pending outgoing events (e.g. device reports)
    outgoing: Vec<TermEvent>,

    /// Origin mode (DECOM)
    origin_mode: bool,

    /// Auto-wrap mode
    auto_wrap: bool,

    /// zsh line-editor compatibility heuristics (deferred CR, blank-line CRLF
    /// collapsing, prompt padding and POSTDISPLAY quirks). Disabled for shells
    /// such as Windows cmd/PowerShell where plain VT semantics are required.
    pub(crate) zsh_quirks: bool,

    /// Delayed auto-wrap state: after printing in the last column, xterm keeps the
    /// cursor in the last column and wraps only before the next printable cell.
    /// Immediate wrapping here makes full-screen TUIs such as btop scroll/tear.
    pending_wrap: bool,

    /// Insert/replace mode
    insert_mode: bool,

    /// Application cursor keys
    app_cursor_keys: bool,

    /// Application keypad
    app_keypad: bool,

    /// Bracketed paste
    bracketed_paste: bool,

    /// xterm DECSET ?1000 — report mouse click/release.
    mouse_report_clicks: bool,
    /// xterm DECSET ?1002 — report mouse drag with button down.
    mouse_report_drag: bool,
    /// xterm DECSET ?1003 — report all mouse motion.
    mouse_report_motion: bool,
    /// xterm DECSET ?1006 — SGR extended mouse coordinates.
    mouse_sgr_encoding: bool,
    /// xterm DECSET ?1005 — UTF-8 mouse coordinates.
    mouse_utf8_encoding: bool,
    /// urxvt DECSET ?1015 — decimal mouse coordinates.
    mouse_urxvt_encoding: bool,
    /// xterm DECSET ?1016 — SGR pixel mouse coordinates.
    mouse_sgr_pixel_encoding: bool,
    /// xterm DECSET ?1004 — report focus in/out.
    focus_reporting: bool,
    /// xterm modifyOtherKeys mode (0/1/2).
    modify_other_keys: u8,
    /// Kitty keyboard protocol progressive-enhancement flag stack.
    kitty_keyboard_stack: Vec<u8>,
    /// DECSCUSR cursor shape/blink style (0 = profile default, 1..=6).
    cursor_style: u8,
    /// CSI 22/23 t saved window title/icon pairs.
    title_stack: Vec<(String, String)>,
    /// OSC 22 pointer shape request (empty = default).
    pointer_shape: String,
    /// Latest desktop notification from OSC 9/777/99.
    notification_seq: u64,
    notification_title: String,
    notification_body: String,
    /// ANSI mode 20 (LNM): LF also returns to column 0.
    linefeed_newline_mode: bool,
    /// Cell pixel size used for CSI 14/16 t responses (updated by the UI when known).
    cell_pixel_width: u32,
    cell_pixel_height: u32,

    /// Title
    pub title: String,

    /// Working directory reported via OSC 7 (`file://` URI), if any.
    pub cwd: Option<String>,

    /// FinalTerm / iTerm2 / WezTerm semantic prompt markers (OSC 133).
    pub semantic: SemanticShell,

    /// Deferred `\r` (applied on next output unless followed immediately by `\n`).
    pending_cr: bool,

    /// Second `\r` before `\n` without intervening output (`\r\r\n`, zsh multiline redraw).
    pending_double_cr: bool,

    /// Skip the LF in a second consecutive `\r\n` (zsh: `\r\n\r\n` → one line break).
    suppress_extra_crlf_newline: bool,

    /// Absorbing zsh `%` + space padding before the prompt (do not wrap past EOL).
    in_zsh_line_pad: bool,

    /// zsh POSTDISPLAY: first padding space is painted but must not advance the cursor
    /// (zsh CUB count excludes it; advancing breaks the per-char `vim` redraw).
    postdisplay_leading_space: bool,

    /// Monotonic BEL counter. The UI polls this to play a bell without
    /// depending on a UI framework.
    pub bell_seq: u64,

    /// Monotonic counter for OSC 52 clipboard writes; the UI copies
    /// [`Self::clipboard_text`] to the system clipboard when it changes.
    pub clipboard_seq: u64,

    /// Latest text received via OSC 52 from the running application.
    pub clipboard_text: String,

    /// Graphics placements from Sixel / Kitty / iTerm2 protocols. Screen
    /// placements anchor to live rows; scrollback placements anchor to
    /// logical lines and follow reflow.
    image_placements: Vec<images::ImagePlacement>,
    image_store: images::ImageStore,
    /// Content ids pinned while alternate-screen placements are temporarily
    /// detached during saved-main resize/reflow.
    detached_image_refs: Vec<u32>,
    /// Monotonic counter used to mark placement/Kitty image LRU recency.
    image_access_clock: std::sync::atomic::AtomicU64,
    next_image_id: u32,
    /// Kitty protocol image id -> content id in the shared image store.
    kitty_images: HashMap<u32, images::KittyImage>,
    kitty_chunks: HashMap<u32, KittyChunk>,

    /// OSC 8 hyperlink URI table; cell.hyperlink indexes this table (0 = none).
    hyperlinks: Vec<String>,
    hyperlink_ids: HashMap<String, u32>,
    active_hyperlink: u32,

    /// OSC 1 icon name (kept for completeness; the window UI uses `title`).
    pub icon_name: String,

    /// Default ANSI palette supplied by the active UI profile.
    default_palette_rgb: [(u8, u8, u8); 16],
    /// Default foreground/background/cursor supplied by the active UI profile.
    default_fg_rgb: (u8, u8, u8),
    default_bg_rgb: (u8, u8, u8),
    default_cursor_rgb: (u8, u8, u8),
    /// OSC 4 per-index palette overrides (None = profile/default palette).
    palette_overrides: [Option<(u8, u8, u8)>; 256],
    palette_override_epoch: u64,
    /// OSC 10/11/12 color overrides.
    fg_override: Option<(u8, u8, u8)>,
    bg_override: Option<(u8, u8, u8)>,
    cursor_override: Option<(u8, u8, u8)>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Charset {
    UsAscii,
    DecGraphics,
}

enum ReflowImageAnchor {
    Logical {
        line_idx: usize,
        logical_cell: usize,
        fallback_col: usize,
    },
    ScreenKeep {
        row: usize,
        col: usize,
    },
}

struct PendingReflowImage {
    placement: ImagePlacement,
    anchor: ReflowImageAnchor,
}

struct MainScreenState {
    cells: Vec<Vec<Cell>>,
    dirty_auto_rows: Vec<bool>,
    wrapped: Vec<bool>,
    cursor_x: usize,
    cursor_y: usize,
    current_attrs: Cell,
    saved_cursor_x: usize,
    saved_cursor_y: usize,
    saved_attrs: Cell,
    saved_charset: u8,
    saved_g0_charset: Charset,
    saved_g1_charset: Charset,
    saved_origin_mode: bool,
    saved_auto_wrap: bool,
    saved_pending_wrap: bool,
    image_placements: Vec<images::ImagePlacement>,
    scroll_top: usize,
    scroll_bottom: usize,
    origin_mode: bool,
    pending_wrap: bool,
}

fn row_content_hash(row: &[Cell]) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    row.len().hash(&mut hasher);
    for cell in row {
        cell.content_hash_parts().hash(&mut hasher);
    }
    hasher.finish()
}

/// Snapshot of one row queued for lock-free auto-color tokenization.
#[derive(Clone, Debug)]
pub struct AutoRowSnapshot {
    pub start: usize,
    pub end: usize,
    pub hash: u64,
    pub cells: Vec<Cell>,
}

/// One unit of deferred auto-color work: a visible row or a scrollback line.
#[derive(Clone, Debug)]
pub struct DirtyAutoJob {
    pub target: AutoRowTarget,
    pub rows: Vec<AutoRowSnapshot>,
}

/// Target of an auto-color job.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AutoRowTarget {
    Visible(usize),
    Scrollback { line_id: u64, cols: usize },
}

/// Precomputed colors for one row snapshot, applied in phase 3.
#[derive(Clone, Debug)]
pub struct ComputedAutoRow {
    pub start: usize,
    pub end: usize,
    pub hash: u64,
    pub colors: Vec<AutoColor>,
}

fn apply_colors_to_logical_segment(
    line: &mut LogicalLine,
    start: usize,
    end: usize,
    cols: usize,
    colors: &[AutoColor],
) {
    let mut x = 0usize;
    let len = line.cells.len();
    for lc in line
        .cells
        .iter_mut()
        .take(end.min(len))
        .skip(start.min(len))
    {
        let width = lc.width().max(1);
        if x < colors.len() {
            lc.set_auto_color(colors[x]);
        } else {
            lc.set_auto_color(AutoColor::None);
        }
        if width == 2 && x + 1 < cols {
            x += 2;
        } else {
            x += 1;
        }
    }
}

impl Screen {
    pub fn new(rows: usize, cols: usize) -> Self {
        let cells = vec![vec![Cell::default(); cols]; rows];
        let mut tab_stops = vec![false; cols];
        for t in (0..cols).step_by(TAB_STOPS_EVERY) {
            tab_stops[t] = true;
        }

        let wrapped = vec![false; rows];

        Self {
            rows,
            cols,
            cells,
            dirty_auto_rows: vec![false; rows],
            auto_highlight_enabled: true,
            cursor_x: 0,
            cursor_y: 0,
            saved_cursor_x: 0,
            saved_cursor_y: 0,
            saved_attrs: Cell::default(),
            saved_charset: 0,
            saved_g0_charset: Charset::UsAscii,
            saved_g1_charset: Charset::UsAscii,
            saved_origin_mode: false,
            saved_auto_wrap: true,
            saved_pending_wrap: false,
            graphemes: Vec::new(),
            grapheme_ids: HashMap::new(),
            grapheme_epoch: 0,
            join_next_grapheme: false,
            last_printed: None,
            scroll_top: 0,
            scroll_bottom: rows.saturating_sub(1),
            current_attrs: Cell::default(),
            default_attrs: Cell::default(),
            tab_stops,
            scrollback: VecDeque::with_capacity(5000),
            scrollback_limit: 5000,
            scrollback_bytes: 0,
            next_logical_id: 0,
            dirty_scrollback_ids: BTreeSet::new(),
            dirty_scrollback_progress: HashMap::new(),
            visual_starts: VecDeque::new(),
            visual_row_base: 0,
            visual_row_count: 0,
            cursor_visible: true,
            saved_main: None,
            wrapped,
            charset: 0,
            g0_charset: Charset::UsAscii,
            g1_charset: Charset::UsAscii,
            outgoing: Vec::new(),
            origin_mode: false,
            auto_wrap: true,
            zsh_quirks: true,
            pending_wrap: false,
            insert_mode: false,
            app_cursor_keys: false,
            app_keypad: false,
            bracketed_paste: false,
            mouse_report_clicks: false,
            mouse_report_drag: false,
            mouse_report_motion: false,
            mouse_sgr_encoding: false,
            mouse_utf8_encoding: false,
            mouse_urxvt_encoding: false,
            mouse_sgr_pixel_encoding: false,
            focus_reporting: false,
            modify_other_keys: 0,
            kitty_keyboard_stack: vec![0],
            cursor_style: 0,
            title_stack: Vec::new(),
            pointer_shape: String::new(),
            notification_seq: 0,
            notification_title: String::new(),
            notification_body: String::new(),
            linefeed_newline_mode: false,
            cell_pixel_width: 8,
            cell_pixel_height: 16,
            title: String::new(),
            cwd: None,
            semantic: SemanticShell::default(),
            pending_cr: false,
            pending_double_cr: false,
            suppress_extra_crlf_newline: false,
            in_zsh_line_pad: false,
            postdisplay_leading_space: false,
            bell_seq: 0,
            clipboard_seq: 0,
            clipboard_text: String::new(),
            image_placements: Vec::new(),
            image_store: Self::init_image_store(),
            detached_image_refs: Vec::new(),
            image_access_clock: std::sync::atomic::AtomicU64::new(1),
            next_image_id: 1,
            kitty_images: HashMap::new(),
            kitty_chunks: HashMap::new(),
            hyperlinks: Vec::new(),
            hyperlink_ids: HashMap::new(),
            active_hyperlink: 0,
            icon_name: String::new(),
            default_palette_rgb: DEFAULT_PALETTE_RGB,
            default_fg_rgb: (220, 220, 220),
            default_bg_rgb: (30, 30, 30),
            default_cursor_rgb: (255, 255, 255),
            palette_overrides: [None; 256],
            palette_override_epoch: 0,
            fg_override: None,
            bg_override: None,
            cursor_override: None,
        }
    }

    fn mark_postdisplay_suggest_attrs(&mut self) {
        if self.in_alternate_screen() {
            self.postdisplay_leading_space = false;
            return;
        }
        let suggest_fg = match self.current_attrs.fg {
            Color::Indexed(8) => true,
            Color::Indexed(i) if (232..=255).contains(&i) => true,
            _ => false,
        };
        self.postdisplay_leading_space = self.current_attrs.dim() || suggest_fg;
    }

    fn mark_auto_row_dirty(&mut self, y: usize) {
        // Alternate-screen TUIs (vim/top/htop) supply their own styling and
        // never participate in stored auto-coloring.
        if self.in_alternate_screen() {
            return;
        }
        if let Some(dirty) = self.dirty_auto_rows.get_mut(y) {
            *dirty = true;
        }
    }

    fn clear_row_auto_colors(row: &mut [Cell]) {
        for cell in row {
            cell.set_auto_color(AutoColor::None);
            cell.clear_auto_dirty();
        }
    }

    fn new_logical_id(&mut self) -> u64 {
        let id = self.next_logical_id;
        self.next_logical_id = self.next_logical_id.wrapping_add(1);
        id
    }

    fn logical_line_index(&self, id: u64) -> Option<usize> {
        // Logical line ids are monotonic with append order.
        self.scrollback
            .binary_search_by_key(&id, |line| line.id)
            .ok()
    }

    fn queue_dirty_scrollback(&mut self, id: u64) {
        self.dirty_scrollback_ids.insert(id);
    }

    fn clear_pending_auto_rows(&mut self) {
        let len = self.dirty_auto_rows.len().min(self.cells.len());
        for y in 0..len {
            if self.dirty_auto_rows[y] {
                self.dirty_auto_rows[y] = false;
                Self::clear_row_auto_colors(&mut self.cells[y]);
            }
        }
        for dirty in self.dirty_auto_rows.iter_mut().skip(len) {
            *dirty = false;
        }
        let ids = std::mem::take(&mut self.dirty_scrollback_ids);
        self.dirty_scrollback_progress.clear();
        for id in ids {
            let Some(idx) = self.logical_line_index(id) else {
                continue;
            };
            {
                let line = &mut self.scrollback[idx];
                line.dirty_auto = false;
                for cell in &mut line.cells {
                    cell.set_auto_color(AutoColor::None);
                }
            }
        }
    }

    /// Enable or disable auto-coloring for output written from now on.
    ///
    /// Enabling never retroactively colors rows already on screen or in
    /// scrollback. Disabling clears pending (not yet tokenized) markings
    /// without doing regex tokenization while the session lock is held.
    pub fn set_auto_highlight_enabled(&mut self, enabled: bool) {
        if self.auto_highlight_enabled == enabled {
            return;
        }
        self.clear_pending_auto_rows();
        self.auto_highlight_enabled = enabled;
    }

    /// Recompute stored auto-color categories for rows changed since the last
    /// flush. This is a synchronous helper for direct terminal users/tests;
    /// the Engine schedules [`Self::take_dirty_auto_jobs`] outside its lock.
    pub fn flush_auto_colors(&mut self) {
        let enabled = self.auto_highlight_enabled && !self.in_alternate_screen();
        let len = self.dirty_auto_rows.len().min(self.cells.len());
        for y in 0..len {
            if self.dirty_auto_rows[y] {
                self.dirty_auto_rows[y] = false;
                if enabled {
                    apply_row_auto_colors(&mut self.cells[y]);
                } else {
                    Self::clear_row_auto_colors(&mut self.cells[y]);
                }
            }
        }
        for dirty in self.dirty_auto_rows.iter_mut().skip(len) {
            *dirty = false;
        }
        let ids = std::mem::take(&mut self.dirty_scrollback_ids);
        self.dirty_scrollback_progress.clear();
        for id in ids {
            let Some(idx) = self.logical_line_index(id) else {
                continue;
            };
            if enabled {
                self.flush_scrollback_line(idx);
            } else {
                self.clear_scrollback_line_colors(idx);
            }
            self.scrollback[idx].dirty_auto = false;
        }
    }

    fn flush_scrollback_line(&mut self, idx: usize) {
        let rows: Vec<(usize, usize, Vec<Cell>)> = {
            let line = &self.scrollback[idx];
            layout_logical_line_segments(line, self.cols, false)
                .into_iter()
                .map(|segment| (segment.start, segment.end, segment.row))
                .collect()
        };
        for (start, end, row) in rows {
            let colors = compute_row_auto_colors(&row);
            apply_colors_to_logical_segment(
                &mut self.scrollback[idx],
                start,
                end,
                self.cols,
                &colors,
            );
        }
    }

    fn clear_scrollback_line_colors(&mut self, idx: usize) {
        {
            let line = &mut self.scrollback[idx];
            for cell in &mut line.cells {
                cell.set_auto_color(AutoColor::None);
            }
        }
    }

    /// Snapshot dirty visible rows and clear their markers. Kept as a small
    /// compatibility helper for direct screen tests; the Engine uses
    /// [`Self::take_dirty_auto_jobs`] to include scrollback lines and preserve
    /// markers until phase 3 applies the result.
    pub fn take_dirty_auto_rows(&mut self) -> Vec<(usize, u64, Vec<Cell>)> {
        let enabled = self.auto_highlight_enabled && !self.in_alternate_screen();
        let len = self.dirty_auto_rows.len().min(self.cells.len());
        let mut out = Vec::new();
        for y in 0..len {
            if self.dirty_auto_rows[y] {
                self.dirty_auto_rows[y] = false;
                if enabled {
                    let row = &self.cells[y];
                    out.push((y, row_content_hash(row), row.clone()));
                } else {
                    Self::clear_row_auto_colors(&mut self.cells[y]);
                }
            }
        }
        for dirty in self.dirty_auto_rows.iter_mut().skip(len) {
            *dirty = false;
        }
        out
    }

    /// Snapshot all pending auto-color work without a row budget.
    pub fn take_dirty_auto_jobs(&mut self) -> Vec<DirtyAutoJob> {
        self.take_dirty_auto_jobs_budgeted(usize::MAX).0
    }

    /// Snapshot pending auto-color work for one tick with a visual-row budget.
    ///
    /// Dirty markers remain set until phase 3 applies the result; when the
    /// budget is exhausted the remaining rows stay dirty and are returned on a
    /// subsequent tick via the immediate backlog wake.
    pub fn take_dirty_auto_jobs_budgeted(&mut self, max_rows: usize) -> (Vec<DirtyAutoJob>, bool) {
        let enabled = self.auto_highlight_enabled && !self.in_alternate_screen();
        if !enabled {
            self.clear_pending_auto_rows();
            return (Vec::new(), false);
        }
        let budget = max_rows.max(1);
        let mut jobs = Vec::new();
        let mut used_rows = 0usize;
        let mut truncated = false;
        let len = self.dirty_auto_rows.len().min(self.cells.len());
        for y in 0..len {
            if !self.dirty_auto_rows[y] {
                continue;
            }
            if used_rows >= budget {
                truncated = true;
                break;
            }
            let row = &self.cells[y];
            jobs.push(DirtyAutoJob {
                target: AutoRowTarget::Visible(y),
                rows: vec![AutoRowSnapshot {
                    start: 0,
                    end: row.len(),
                    hash: row_content_hash(row),
                    cells: row.clone(),
                }],
            });
            used_rows += 1;
        }
        if !truncated {
            if used_rows >= budget {
                truncated = !self.dirty_scrollback_ids.is_empty();
            } else {
                let cols = self.cols;
                let mut stale = Vec::new();
                let ids: Vec<u64> = self.dirty_scrollback_ids.iter().copied().collect();
                let id_count = ids.len();
                for (pos, id) in ids.into_iter().enumerate() {
                    if used_rows >= budget {
                        truncated = true;
                        break;
                    }
                    let Some(idx) = self.logical_line_index(id) else {
                        stale.push(id);
                        continue;
                    };
                    if !self.scrollback[idx].dirty_auto {
                        stale.push(id);
                        continue;
                    }
                    self.scrollback[idx].ensure_layout_cache(cols);
                    let line = &self.scrollback[idx];
                    if line.cells.is_empty() {
                        let cells = compact_visual_row(vec![Cell::default(); cols]).into_vec();
                        let hash = row_content_hash(&cells);
                        jobs.push(DirtyAutoJob {
                            target: AutoRowTarget::Scrollback { line_id: id, cols },
                            rows: vec![AutoRowSnapshot {
                                start: 0,
                                end: 0,
                                hash,
                                cells,
                            }],
                        });
                        used_rows += 1;
                        if pos + 1 < id_count {
                            truncated = used_rows >= budget;
                        }
                        continue;
                    }
                    let total_rows = line
                        .segment_starts(cols)
                        .map(|starts| starts.len())
                        .unwrap_or(1);
                    let progress = self
                        .dirty_scrollback_progress
                        .get(&id)
                        .copied()
                        .unwrap_or(0);
                    let start_seg = match line.segment_starts(cols) {
                        Some(starts) => {
                            let index =
                                starts.partition_point(|&start| (start as usize) < progress);
                            if index < starts.len() {
                                index
                            } else {
                                usize::MAX
                            }
                        }
                        // Single-segment rows do not keep a layout cache.
                        None => {
                            if progress == 0 {
                                0
                            } else {
                                usize::MAX
                            }
                        }
                    };
                    if start_seg >= total_rows {
                        stale.push(id);
                        continue;
                    }
                    let remaining = total_rows - start_seg;
                    let take_count = remaining.min(budget - used_rows);
                    if take_count == 0 {
                        truncated = true;
                        break;
                    }
                    let mut rows = Vec::with_capacity(take_count);
                    for segment_index in start_seg..start_seg + take_count {
                        let Some(segment) = layout_logical_segment_at(line, cols, segment_index)
                        else {
                            break;
                        };
                        let cells = compact_visual_row(segment.row).into_vec();
                        let hash = row_content_hash(&cells);
                        rows.push(AutoRowSnapshot {
                            start: segment.start,
                            end: segment.end,
                            hash,
                            cells,
                        });
                    }
                    if rows.is_empty() {
                        stale.push(id);
                        continue;
                    }
                    let row_count = rows.len();
                    jobs.push(DirtyAutoJob {
                        target: AutoRowTarget::Scrollback { line_id: id, cols },
                        rows,
                    });
                    used_rows += row_count;
                    let more_segments = start_seg + row_count < total_rows;
                    if more_segments || (used_rows >= budget && pos + 1 < id_count) {
                        truncated = true;
                        break;
                    }
                }
                for id in stale {
                    self.dirty_scrollback_ids.remove(&id);
                    self.dirty_scrollback_progress.remove(&id);
                }
            }
        }
        (jobs, truncated)
    }

    /// Apply precomputed auto-color categories only if the row content still
    /// matches the snapshot hash; otherwise mark it dirty again for a retry.
    /// Returns `true` when the row was applied (or dropped safely) and `false`
    /// when the row changed and needs retry.
    pub fn apply_auto_colors_if_row_unchanged(
        &mut self,
        y: usize,
        hash: u64,
        colors: &[AutoColor],
    ) -> bool {
        self.apply_visible_auto_colors(y, hash, colors)
    }

    fn apply_visible_auto_colors(&mut self, y: usize, hash: u64, colors: &[AutoColor]) -> bool {
        let enabled = self.auto_highlight_enabled && !self.in_alternate_screen();
        let Some(row) = self.cells.get_mut(y) else {
            return false;
        };
        if row.len() != colors.len() || row_content_hash(row) != hash {
            if let Some(dirty) = self.dirty_auto_rows.get_mut(y) {
                *dirty = true;
            }
            return false;
        }
        if !enabled {
            Self::clear_row_auto_colors(row);
        } else {
            for (cell, color) in row.iter_mut().zip(colors.iter().copied()) {
                cell.set_auto_color(color);
                cell.clear_auto_dirty();
            }
        }
        if let Some(dirty) = self.dirty_auto_rows.get_mut(y) {
            *dirty = false;
        }
        true
    }

    fn apply_scrollback_auto_job(
        &mut self,
        line_id: u64,
        cols: usize,
        rows: &[ComputedAutoRow],
    ) -> bool {
        let Some(idx) = self.logical_line_index(line_id) else {
            // Line was evicted from scrollback; dropping is safe.
            self.dirty_scrollback_progress.remove(&line_id);
            return true;
        };
        if self.cols != cols {
            self.scrollback[idx].dirty_auto = true;
            self.queue_dirty_scrollback(line_id);
            self.dirty_scrollback_progress.remove(&line_id);
            return false;
        }
        let enabled = self.auto_highlight_enabled && !self.in_alternate_screen();
        self.scrollback[idx].ensure_layout_cache(cols);
        let line_len = self.scrollback[idx].cells.len();
        let mut matched = Vec::with_capacity(rows.len());
        for row in rows {
            let segment_index = self.scrollback[idx]
                .segment_starts(cols)
                .and_then(|starts| starts.binary_search(&(row.start as u32)).ok())
                .unwrap_or(0);
            let Some(segment) =
                layout_logical_segment_at(&self.scrollback[idx], cols, segment_index)
            else {
                self.scrollback[idx].dirty_auto = true;
                self.queue_dirty_scrollback(line_id);
                return false;
            };
            if segment.start != row.start || segment.end != row.end {
                self.scrollback[idx].dirty_auto = true;
                self.queue_dirty_scrollback(line_id);
                return false;
            }
            let compact = compact_visual_row(segment.row);
            if row_content_hash(&compact) != row.hash {
                self.scrollback[idx].dirty_auto = true;
                self.queue_dirty_scrollback(line_id);
                return false;
            }
            matched.push((row.start, row.end));
        }
        for (row, (start, end)) in rows.iter().zip(matched) {
            if enabled {
                apply_colors_to_logical_segment(
                    &mut self.scrollback[idx],
                    start,
                    end,
                    cols,
                    &row.colors,
                );
            } else {
                let line = &mut self.scrollback[idx];
                let len = line.cells.len();
                for lc in line
                    .cells
                    .iter_mut()
                    .take(end.min(len))
                    .skip(start.min(len))
                {
                    lc.set_auto_color(AutoColor::None);
                }
            }
        }
        let first_start = rows.first().map(|row| row.start).unwrap_or(0);
        let final_end = rows.last().map(|row| row.end).unwrap_or(0);
        if first_start == 0 && final_end >= line_len {
            self.scrollback[idx].dirty_auto = false;
            self.dirty_scrollback_ids.remove(&line_id);
            self.dirty_scrollback_progress.remove(&line_id);
        } else {
            self.scrollback[idx].dirty_auto = true;
            self.dirty_scrollback_progress.insert(line_id, final_end);
        }
        true
    }

    /// Apply one phase-2 auto-color result; returns false when the target
    /// changed concurrently and must be retried.
    pub fn apply_auto_color_job(
        &mut self,
        target: AutoRowTarget,
        rows: &[ComputedAutoRow],
    ) -> bool {
        match target {
            AutoRowTarget::Visible(y) => {
                let Some(row) = rows.first() else {
                    return true;
                };
                self.apply_visible_auto_colors(y, row.hash, &row.colors)
            }
            AutoRowTarget::Scrollback { line_id, cols } => {
                self.apply_scrollback_auto_job(line_id, cols, rows)
            }
        }
    }

    /// Rebuild the visual-row index from all logical lines in scrollback.
    /// Called when `cols` changes (resize); rows themselves are materialized on
    /// demand.
    fn rebuild_visual_index(&mut self) {
        self.visual_starts.clear();
        self.visual_row_base = 0;
        let cols = self.cols;
        let mut total = 0usize;
        for line in &mut self.scrollback {
            line.ensure_layout_cache(cols);
            self.visual_starts.push_back(total);
            let rows = line
                .segment_starts(cols)
                .map(|starts| starts.len())
                .unwrap_or(1);
            total = total.saturating_add(rows);
        }
        self.visual_row_count = total;
    }

    /// Append a new logical line to scrollback and update the visual-row index.
    fn append_logical_with_visuals(&mut self, cells: Vec<LogicalCell>, dirty_auto: bool) {
        let bytes = Self::scrollback_line_bytes(cells.capacity());
        let id = self.new_logical_id();
        let cols = self.cols;
        let mut line = LogicalLine::new(id, cells, dirty_auto);
        line.ensure_layout_cache(cols);
        let rows = line
            .segment_starts(cols)
            .map(|starts| starts.len())
            .unwrap_or(1);
        self.visual_starts
            .push_back(self.visual_row_base.saturating_add(self.visual_row_count));
        self.scrollback_bytes = self.scrollback_bytes.saturating_add(bytes);
        self.scrollback.push_back(line);
        self.visual_row_count = self.visual_row_count.saturating_add(rows);
        self.dirty_scrollback_progress.remove(&id);
        if dirty_auto {
            self.queue_dirty_scrollback(id);
        }
    }

    /// Extend the last logical line's cells and update its visual-row count.
    fn extend_last_logical_with_visuals(&mut self, cells: Vec<LogicalCell>, dirty_auto: bool) {
        if self.scrollback.is_empty() || self.visual_starts.is_empty() {
            // If the first row we ever see is marked as a continuation, there is
            // no previous logical line to attach to.  Preserve it as a new line
            // instead of silently dropping it.
            self.append_logical_with_visuals(cells, dirty_auto);
            return;
        }
        let previous_bytes = self
            .scrollback
            .back()
            .map(|line| Self::scrollback_line_bytes(line.cells.capacity()))
            .unwrap_or(0);
        let mut queue_id = None;
        let cols = self.cols;
        let mut adjusted_progress = None;
        if let Some(last) = self.scrollback.back_mut() {
            let segment_start = self
                .visual_starts
                .pop_back()
                .unwrap_or(self.visual_row_base.saturating_add(self.visual_row_count));
            let last_id = last.id;
            let was_dirty = last.dirty_auto;
            last.append_cells(cells, cols);
            if dirty_auto {
                last.dirty_auto = true;
                if !was_dirty {
                    queue_id = Some(last_id);
                }
                adjusted_progress = Some((last_id, last_logical_segment_start(last, cols)));
            }
            let rows = last
                .segment_starts(cols)
                .map(|starts| starts.len())
                .unwrap_or(1);
            self.visual_starts.push_back(segment_start);
            self.visual_row_count = segment_start
                .saturating_sub(self.visual_row_base)
                .saturating_add(rows);
        }
        if let Some((id, last_start)) = adjusted_progress
            && let Some(progress) = self.dirty_scrollback_progress.get_mut(&id)
            && *progress > last_start
        {
            *progress = last_start;
        }
        if let Some(line) = self.scrollback.back() {
            let current_bytes = Self::scrollback_line_bytes(line.cells.capacity());
            self.scrollback_bytes = self
                .scrollback_bytes
                .saturating_sub(previous_bytes)
                .saturating_add(current_bytes);
        }
        if let Some(id) = queue_id {
            self.queue_dirty_scrollback(id);
        }
    }

    fn scrollback_line_bytes(capacity: usize) -> usize {
        std::mem::size_of::<LogicalLine>()
            .saturating_add(capacity.saturating_mul(std::mem::size_of::<LogicalCell>()))
    }

    fn remove_scrollback_front(&mut self) -> Option<u64> {
        let line = self.scrollback.pop_front()?;
        let bytes = Self::scrollback_line_bytes(line.cells.capacity());
        self.scrollback_bytes = self.scrollback_bytes.saturating_sub(bytes);
        self.dirty_scrollback_ids.remove(&line.id);
        self.dirty_scrollback_progress.remove(&line.id);
        self.visual_starts.pop_front();
        if let Some(next_start) = self.visual_starts.front().copied() {
            let removed_rows = next_start.saturating_sub(self.visual_row_base);
            self.visual_row_base = self.visual_row_base.saturating_add(removed_rows);
            self.visual_row_count = self.visual_row_count.saturating_sub(removed_rows);
        } else {
            self.visual_row_base = 0;
            self.visual_row_count = 0;
        }
        self.prune_scrollback_images_for_removed_lines(&[line.id]);
        Some(line.id)
    }

    /// Pop the newest logical scrollback line and remove it from the row index.
    /// Used during resize when the first active row is a continuation of that
    /// scrollback line; temporarily recombining them gives correct cross-boundary
    /// reflow.
    fn pop_last_logical_with_visuals(&mut self) -> Option<LogicalLine> {
        let line = self.scrollback.pop_back()?;
        let bytes = Self::scrollback_line_bytes(line.cells.capacity());
        self.scrollback_bytes = self.scrollback_bytes.saturating_sub(bytes);
        self.dirty_scrollback_ids.remove(&line.id);
        self.dirty_scrollback_progress.remove(&line.id);
        if let Some(start) = self.visual_starts.pop_back() {
            if self.visual_starts.is_empty() {
                self.visual_row_base = 0;
                self.visual_row_count = 0;
            } else {
                self.visual_row_count = start.saturating_sub(self.visual_row_base);
            }
        } else {
            self.visual_row_base = 0;
            self.visual_row_count = 0;
        }
        Some(line)
    }

    /// Trim scrollback (and visual-row index) front when exceeding the limit.
    fn trim_scrollback_front(&mut self) {
        while self.scrollback.len() > self.scrollback_limit {
            if self.remove_scrollback_front().is_none() {
                break;
            }
        }
    }

    /// Clear the saved scrollback and derived row index.
    ///
    /// This implements xterm's `CSI 3 J` ("erase saved lines").  It is important
    /// after a resize: shrinking the terminal may reflow the live screen and move
    /// overflowing visual rows into scrollback, so `clear` must be able to remove
    /// those rows as well instead of leaving them above the cleared viewport.
    fn clear_scrollback(&mut self) {
        self.scrollback_bytes = 0;
        self.scrollback.clear();
        self.dirty_scrollback_ids.clear();
        self.dirty_scrollback_progress.clear();
        self.visual_starts.clear();
        self.visual_row_base = 0;
        self.visual_row_count = 0;
        self.image_placements
            .retain(|placement| matches!(placement.anchor, ImageAnchor::Screen { .. }));
        self.gc_image_store();
    }

    fn row_is_blank(&self, y: usize) -> bool {
        self.cells.get(y).is_some_and(|row| {
            row.iter()
                .all(|c| (c.ch == ' ' || c.ch == '\0') && !c.wide_continuation())
        })
    }

    /// zsh preprompt: `%` then spaces until `\r`, used to clear the line before drawing the prompt.
    fn row_is_zsh_clear_pad(&self, y: usize) -> bool {
        let Some(row) = self.cells.get(y) else {
            return false;
        };
        if row.first().is_none_or(|c| c.ch != '%') {
            return false;
        }
        row[1..]
            .iter()
            .all(|c| (c.ch == ' ' || c.ch == '\0') && !c.wide_continuation())
    }

    fn clear_row(&mut self, y: usize) {
        if let Some(row) = self.cells.get_mut(y) {
            // This is an explicit terminal clear, not a resize.  Hidden tails kept
            // only for resize preservation must be discarded here; otherwise old
            // invisible text can reappear when the window grows later.
            row.resize(self.cols, Cell::default());
            for cell in row.iter_mut() {
                *cell = Cell::default();
            }
        }
        // A row that has been explicitly cleared is no longer a continuation
        // of the previous soft-wrapped row.  Leaving this flag set causes
        // resize reflow to concatenate unrelated prompts/history lines.
        if let Some(w) = self.wrapped.get_mut(y) {
            *w = false;
        }
        self.mark_auto_row_dirty(y);
    }

    /// Space cell using the active SGR (for EL/ED/clrtoeol in ncurses/htop).
    fn erased_cell_from(&self, attrs: Cell) -> Cell {
        let mut cell = attrs;
        cell.ch = ' ';
        cell.grapheme = 0;
        cell.set_wide_continuation(false);
        cell.hyperlink = 0;
        cell.set_auto_color(AutoColor::None);
        cell
    }

    fn erased_cell(&self) -> Cell {
        self.erased_cell_from(self.current_attrs)
    }

    fn erased_cell_default(&self) -> Cell {
        self.erased_cell_from(self.default_attrs)
    }

    fn erase_cells_in_row(&mut self, y: usize, x_start: usize, x_end: usize, use_default: bool) {
        let blank = if use_default {
            self.erased_cell_default()
        } else {
            self.erased_cell()
        };
        let mut erased_whole_visible_row = false;
        if let Some(row) = self.cells.get_mut(y) {
            // Never leave half of a wide glyph behind when an erase range starts
            // or ends inside its two cells.
            let mut start = x_start.min(row.len());
            let mut end = x_end.min(self.cols).min(row.len());
            if start > 0 && start < row.len() && row[start].wide_continuation() {
                start -= 1;
            }
            if end > 0 && end < row.len() && row[end].wide_continuation() {
                end += 1;
            }
            for cell in row.iter_mut().take(end).skip(start) {
                *cell = blank;
            }
            erased_whole_visible_row = x_start == 0 && x_end >= self.cols;
            if erased_whole_visible_row {
                // Full-row clears are real output operations, so any resize-only
                // hidden tail must be discarded instead of preserved.
                row.resize(self.cols, blank);
                for cell in row.iter_mut() {
                    *cell = blank;
                }
            }
        }
        if erased_whole_visible_row {
            // EL 2 / ED / full-row clears break any previous soft-wrap chain.
            if let Some(w) = self.wrapped.get_mut(y) {
                *w = false;
            }
        }
        self.mark_auto_row_dirty(y);
    }

    /// Handle LF from output or from the `\n` in `\r\n`.
    /// Only `\r\n\r\n` collapses to a single newline; bare `\n` from program output is never swallowed.
    ///
    /// zsh multiline linefeed uses `\r\r\n` (two CRs before LF).  The blank-line skip for a
    /// lone `\r\n` must not apply to `\r\r\n`, otherwise consecutive `\r\r\n` after the first
    /// land on a blank row, the LF is swallowed, and zsh's cursor row diverges from ours
    /// (history completion / heredoc redraw then shows stray prompts and garbled text).
    fn newline_from_lf(&mut self, preceded_by_cr: bool, double_cr: bool) {
        if self.in_alternate_screen() || !self.zsh_quirks {
            self.newline();
            return;
        }
        if preceded_by_cr {
            if self.suppress_extra_crlf_newline && !double_cr {
                self.suppress_extra_crlf_newline = false;
                return;
            }
            // zsh preprompt is `\r\n%<spaces>\r<prompt>`; skip the leading `\r\n` when we are
            // already on a fresh blank line after command output ending with `\n`.
            // However, after `\x1b[H\x1b[2J` (clear), cursor is at (0,0) and row 0 is blank,
            // but the shell `\r\n` before the prompt should advance past the cleared area,
            // so we check cursor_y > 0 to distinguish natural scrolling from explicit clear.
            if !double_cr
                && self.cursor_x == 0
                && self.cursor_y > 0
                && self.row_is_blank(self.cursor_y)
            {
                return;
            }
            self.newline();
            self.suppress_extra_crlf_newline = !double_cr;
        } else {
            self.newline();
            self.suppress_extra_crlf_newline = false;
        }
    }

    /// IND / NEL and similar — not part of zsh's double-`\r\n` quirk.
    fn maybe_newline(&mut self) {
        self.pending_cr = false;
        self.pending_double_cr = false;
        if self.in_alternate_screen() {
            self.newline();
            return;
        }
        self.newline();
        self.suppress_extra_crlf_newline = false;
    }

    pub fn in_alternate_screen(&self) -> bool {
        self.saved_main.is_some()
    }

    fn enter_alternate_screen(&mut self, save_cursor: bool) {
        if self.saved_main.is_some() {
            // Nested smcup or recovery: clear alternate buffer again.
            self.cells = vec![vec![Cell::default(); self.cols]; self.rows];
            self.dirty_auto_rows = vec![false; self.rows];
            self.wrapped = vec![false; self.rows];
            self.cursor_x = 0;
            self.cursor_y = 0;
            self.scroll_top = 0;
            self.scroll_bottom = self.rows.saturating_sub(1);
            self.origin_mode = false;
            self.current_attrs = self.default_attrs;
            self.active_hyperlink = 0;
            self.pending_cr = false;
            self.pending_double_cr = false;
            self.pending_wrap = false;
            self.suppress_extra_crlf_newline = false;
            self.in_zsh_line_pad = false;
            self.postdisplay_leading_space = false;
            self.image_placements.clear();
            self.gc_image_store();
            return;
        }
        let saved_dirty_rows = std::mem::replace(&mut self.dirty_auto_rows, vec![false; self.rows]);
        let snapshot = MainScreenState {
            cells: std::mem::replace(
                &mut self.cells,
                vec![vec![Cell::default(); self.cols]; self.rows],
            ),
            dirty_auto_rows: saved_dirty_rows,
            wrapped: std::mem::take(&mut self.wrapped),
            cursor_x: self.cursor_x,
            cursor_y: self.cursor_y,
            current_attrs: self.current_attrs,
            saved_cursor_x: self.saved_cursor_x,
            saved_cursor_y: self.saved_cursor_y,
            saved_attrs: self.saved_attrs,
            saved_charset: self.saved_charset,
            saved_g0_charset: self.saved_g0_charset,
            saved_g1_charset: self.saved_g1_charset,
            saved_origin_mode: self.saved_origin_mode,
            saved_auto_wrap: self.saved_auto_wrap,
            saved_pending_wrap: self.saved_pending_wrap,
            image_placements: std::mem::take(&mut self.image_placements),
            scroll_top: self.scroll_top,
            scroll_bottom: self.scroll_bottom,
            origin_mode: self.origin_mode,
            pending_wrap: self.pending_wrap,
        };
        if save_cursor {
            self.saved_cursor_x = snapshot.cursor_x;
            self.saved_cursor_y = snapshot.cursor_y;
        }
        self.saved_main = Some(snapshot);
        self.cursor_x = 0;
        self.cursor_y = 0;
        self.wrapped = vec![false; self.rows];
        self.scroll_top = 0;
        self.scroll_bottom = self.rows.saturating_sub(1);
        self.origin_mode = false;
        self.current_attrs = self.default_attrs;
        self.active_hyperlink = 0;
        self.pending_cr = false;
        self.pending_double_cr = false;
        self.pending_wrap = false;
        self.suppress_extra_crlf_newline = false;
        self.in_zsh_line_pad = false;
        self.postdisplay_leading_space = false;
    }

    fn leave_alternate_screen(&mut self, restore_cursor: bool) {
        let Some(main) = self.saved_main.take() else {
            return;
        };
        self.cells = main.cells;
        self.dirty_auto_rows = main.dirty_auto_rows;
        self.dirty_auto_rows.resize(self.rows, false);
        self.wrapped = main.wrapped;
        self.current_attrs = main.current_attrs;
        self.image_placements = main.image_placements;
        self.gc_image_store();
        self.active_hyperlink = 0;
        self.scroll_top = main.scroll_top;
        self.scroll_bottom = main.scroll_bottom;
        self.origin_mode = main.origin_mode;
        self.pending_wrap = main.pending_wrap;
        if restore_cursor {
            self.cursor_x = main.cursor_x;
            self.cursor_y = main.cursor_y;
            self.saved_cursor_x = main.saved_cursor_x;
            self.saved_cursor_y = main.saved_cursor_y;
            self.saved_attrs = main.saved_attrs;
            self.saved_charset = main.saved_charset;
            self.saved_g0_charset = main.saved_g0_charset;
            self.saved_g1_charset = main.saved_g1_charset;
            self.saved_origin_mode = main.saved_origin_mode;
            self.saved_auto_wrap = main.saved_auto_wrap;
            self.saved_pending_wrap = main.saved_pending_wrap;
        }
        self.pending_cr = false;
        self.pending_double_cr = false;
        self.suppress_extra_crlf_newline = false;
        self.in_zsh_line_pad = false;
        self.postdisplay_leading_space = false;
    }

    /// First row of the soft-wrapped logical line containing `y`.
    fn logical_line_start_row(&self, y: usize) -> usize {
        let mut start = y.min(self.rows.saturating_sub(1));
        while start > 0 && self.wrapped.get(start).copied().unwrap_or(false) {
            start -= 1;
        }
        start
    }

    /// Clear the row at `start_y` and any soft-wrapped continuation rows below it.
    fn clear_soft_wrapped_run_from(&mut self, start_y: usize) {
        let mut y = start_y;
        loop {
            self.clear_row(y);
            y += 1;
            if y >= self.rows || !self.wrapped.get(y).copied().unwrap_or(false) {
                break;
            }
        }
    }

    /// Apply a deferred `\r`.  When `clear_row_on_direct_print` is true (plain output
    /// immediately after `\r`), clear the row for apt/wget-style progress overwrites.
    /// When false (CSI/BS between `\r` and the next output), only move to column 0 so
    /// zsh-syntax-highlighting can patch individual tokens without erasing the rest of
    /// the line.
    fn flush_pending_cr(&mut self, clear_row_on_direct_print: bool) {
        if self.pending_cr {
            if !self.zsh_quirks {
                self.cursor_x = 0;
                self.pending_cr = false;
                self.pending_double_cr = false;
                self.pending_wrap = false;
                return;
            }
            let double_cr = self.pending_double_cr;
            if double_cr && !self.in_alternate_screen() {
                // zsh SIGWINCH and multiline redraw use `\r\r` before rewriting a
                // logical line.  When the prompt soft-wraps (e.g. right-aligned exit
                // code), the cursor may sit on a continuation row; move to the first
                // physical row of the logical line and clear the whole wrapped run so
                // stale prefix/ suffix rows are not left behind.
                let start = self.logical_line_start_row(self.cursor_y);
                self.cursor_y = start;
                self.clear_soft_wrapped_run_from(start);
                self.cursor_x = 0;
                self.pending_cr = false;
                self.pending_double_cr = false;
                self.pending_wrap = false;
                return;
            }
            if !self.in_alternate_screen()
                && (self.in_zsh_line_pad || self.row_is_zsh_clear_pad(self.cursor_y))
            {
                self.clear_row(self.cursor_y);
                self.in_zsh_line_pad = false;
            } else if clear_row_on_direct_print && !self.in_alternate_screen() {
                // Shell progress bars (apt, wget): `\r` then rewrite from column 0.
                // Clear cells but preserve the `wrapped` flag so that CUB
                // reverse-wrap can still cross back to the previous line.
                if let Some(row) = self.cells.get_mut(self.cursor_y) {
                    row.resize(self.cols, Cell::default());
                    for cell in row.iter_mut() {
                        *cell = Cell::default();
                    }
                }
                self.mark_auto_row_dirty(self.cursor_y);
            }
            self.cursor_x = 0;
            self.pending_cr = false;
            self.pending_double_cr = false;
            self.pending_wrap = false;
        }
    }

    /// Reflow the main-screen visible grid itself when the terminal width changes.
    ///
    /// Scrollback is already stored as logical lines and rebuilt through
    /// `visual_cache`; this function performs the same logical-line conversion
    /// for rows that are still on the active main screen.  Hard-newline rows stay
    /// as independent logical lines, while rows marked `wrapped=true` are merged
    /// with the preceding logical line.
    fn reflow_visible_main_grid(&mut self, rows: usize, cols: usize) {
        let old_cells = std::mem::take(&mut self.cells);
        let old_wrapped = std::mem::take(&mut self.wrapped);
        let old_dirty = std::mem::take(&mut self.dirty_auto_rows);
        let old_image_placements = std::mem::take(&mut self.image_placements);
        let old_cursor_y = self.cursor_y;
        let old_cursor_x = self.cursor_x;

        // Only rows that contain real content, or rows up to the cursor, should
        // participate in main-screen reflow.  Blank rows below the cursor are just
        // terminal background.  Including them when the width shrinks anchors the
        // bottom blank area and pushes command history into scrollback, which makes
        // history appear to "move upward" and later makes `clear` look ineffective.
        //
        // When the cursor sits on a blank row *below* the last content row (typical
        // after a soft-wrapped prompt with right-aligned exit code), do not treat
        // that padding row as its own logical line.  Otherwise reflow leaves the
        // cursor below the prompt and zsh's SIGWINCH `\r\r` redraw creates a new
        // prompt line on every resize.
        let old_active_rows = if old_cells.is_empty() {
            0
        } else {
            let old_cols = self.cols;
            let mut last_content = 0usize;
            for (y, row) in old_cells.iter().enumerate() {
                if row
                    .iter()
                    .take(old_cols.min(row.len()))
                    .any(|c| c.ch != ' ' || c.wide_continuation())
                {
                    last_content = y;
                }
            }
            let cursor_y_bound = old_cursor_y.min(old_cells.len().saturating_sub(1));
            let cursor_on_trailing_blank = cursor_y_bound > last_content
                && old_cells.get(cursor_y_bound).is_some_and(|row| {
                    row.iter()
                        .take(old_cols.min(row.len()))
                        .all(|c| (c.ch == ' ' || c.ch == '\0') && !c.wide_continuation())
                });
            let last = if cursor_on_trailing_blank {
                last_content
            } else {
                cursor_y_bound.max(last_content)
            };
            (last + 1).min(old_cells.len())
        };

        let mut logical_lines: Vec<LogicalLine> = Vec::new();
        let mut first_wrapped: Vec<bool> = Vec::new();
        let mut row_to_line: Vec<usize> = vec![0; old_cells.len()];
        let mut row_base_offset: Vec<usize> = vec![0; old_cells.len()];

        for (r, row) in old_cells.iter().take(old_active_rows).enumerate() {
            let is_cont = old_wrapped.get(r).copied().unwrap_or(false);
            let next_is_cont =
                r + 1 < old_active_rows && old_wrapped.get(r + 1).copied().unwrap_or(false);
            // If the next row is a soft-wrap continuation, this row is an
            // interior segment of the same logical line.  Preserve trailing
            // spaces at the segment boundary; they may be real column padding.
            let cells = row_to_logical_cells_with_trim(row, !next_is_cont);

            let row_dirty = old_dirty.get(r).copied().unwrap_or(false);
            if is_cont && !logical_lines.is_empty() {
                let li = logical_lines.len() - 1;
                row_to_line[r] = li;
                row_base_offset[r] = logical_lines[li].cells.len();
                logical_lines[li].cells.extend(cells);
                logical_lines[li].dirty_auto |= row_dirty;
            } else {
                let li = logical_lines.len();
                row_to_line[r] = li;
                row_base_offset[r] = 0;
                let id = self.new_logical_id();
                logical_lines.push(LogicalLine::new(id, cells, row_dirty));
                // If the first active row is already a continuation, it belongs
                // to a logical line whose prefix is above the viewport. Preserve
                // that continuation flag so a later scroll_up can reconnect it
                // with the previous scrollback line.
                first_wrapped.push(is_cont);
            }
        }

        // If the first active row is a continuation, its prefix is the newest
        // logical line in scrollback.  Recombine them before reflow so growing the
        // terminal can join the line cleanly across the scrollback/screen boundary.
        let prefix_line_id = if first_wrapped.first().copied().unwrap_or(false) {
            self.scrollback.back().map(|line| line.id)
        } else {
            None
        };
        if first_wrapped.first().copied().unwrap_or(false)
            && let Some(prefix) = self.pop_last_logical_with_visuals()
        {
            if !logical_lines.is_empty() {
                let prefix_len = prefix.cells.len();
                let mut combined = prefix.cells;
                combined.extend(std::mem::take(&mut logical_lines[0].cells));
                logical_lines[0].cells = combined;
                logical_lines[0].dirty_auto |= prefix.dirty_auto;
                logical_lines[0].invalidate_layout();
                first_wrapped[0] = false;
                for (r, li) in row_to_line.iter().copied().enumerate() {
                    if li == 0 {
                        row_base_offset[r] += prefix_len;
                    }
                }
            } else {
                logical_lines.push(prefix);
                first_wrapped.push(false);
            }
        }

        let cursor_line_and_offset =
            if old_cursor_y < old_active_rows && old_cursor_y < old_cells.len() {
                let li = row_to_line[old_cursor_y];
                let offset = row_base_offset[old_cursor_y]
                    + row_logical_offset_for_display_col(&old_cells[old_cursor_y], old_cursor_x);
                Some((li, offset.min(logical_lines[li].cells.len())))
            } else if !logical_lines.is_empty() {
                // Cursor was on trailing blank padding below the reflowed content.
                let li = logical_lines.len() - 1;
                Some((li, logical_lines[li].cells.len()))
            } else {
                None
            };

        let mut visual_rows: Vec<(usize, VisualSegment)> = Vec::new();
        for (li, line) in logical_lines.iter().enumerate() {
            for segment in layout_logical_line_segments(line, cols, first_wrapped[li]) {
                visual_rows.push((li, segment));
            }
        }

        let visible_start = visual_rows.len().saturating_sub(rows);

        // Rows that move above the viewport because of reflow become scrollback.
        // If only a prefix of a logical line moves into scrollback, the first
        // visible segment remains `wrapped=true`; when it later scrolls up,
        // `scroll_up` will extend this same logical line instead of creating a
        // duplicate hard line.
        let mut scrollback_outcomes: Vec<Option<(u64, usize)>> = vec![None; visible_start];
        for (global_row, (li, segment)) in visual_rows.iter().take(visible_start).enumerate() {
            let line = &logical_lines[*li];
            let cells = line.cells
                [segment.start.min(line.cells.len())..segment.end.min(line.cells.len())]
                .to_vec();
            let dirty = line.dirty_auto;
            let base_offset = if segment.wrapped {
                self.scrollback
                    .back()
                    .map(|line| line.cells.len())
                    .unwrap_or(0)
            } else {
                0
            };
            if segment.wrapped {
                self.extend_last_logical_with_visuals(cells, dirty);
            } else {
                self.append_logical_with_visuals(cells, dirty);
            }
            if let Some(line) = self.scrollback.back() {
                scrollback_outcomes[global_row] = Some((line.id, base_offset));
            }
        }
        if visible_start > 0 {
            self.trim_scrollback_front();
        }

        // Re-anchor image placements against the rebuilt logical lines.
        let mut retained_scrollback = Vec::new();
        let mut pending_images = Vec::new();
        for placement in old_image_placements {
            match placement.anchor {
                ImageAnchor::Scrollback {
                    line_id,
                    logical_cell,
                    col,
                } => {
                    if prefix_line_id == Some(line_id) {
                        pending_images.push(PendingReflowImage {
                            placement,
                            anchor: ReflowImageAnchor::Logical {
                                line_idx: 0,
                                logical_cell,
                                fallback_col: col,
                            },
                        });
                    } else {
                        retained_scrollback.push(placement);
                    }
                }
                ImageAnchor::Screen { row, col } => {
                    if row < old_active_rows && row < row_to_line.len() {
                        let line_idx = row_to_line[row];
                        let local = row_logical_offset_for_display_col(&old_cells[row], col);
                        pending_images.push(PendingReflowImage {
                            placement,
                            anchor: ReflowImageAnchor::Logical {
                                line_idx,
                                logical_cell: row_base_offset[row] + local,
                                fallback_col: col,
                            },
                        });
                    } else {
                        pending_images.push(PendingReflowImage {
                            placement,
                            anchor: ReflowImageAnchor::ScreenKeep { row, col },
                        });
                    }
                }
            }
        }
        if visible_start > 0 {
            let valid_ids: std::collections::HashSet<u64> =
                self.scrollback.iter().map(|line| line.id).collect();
            retained_scrollback.retain(|placement| match &placement.anchor {
                ImageAnchor::Scrollback { line_id, .. } => valid_ids.contains(line_id),
                ImageAnchor::Screen { .. } => true,
            });
        }
        let mut resolved_images = retained_scrollback;
        for pending in pending_images {
            let mut placement = pending.placement;
            match pending.anchor {
                ReflowImageAnchor::ScreenKeep { row, col } => {
                    if row < rows && col < cols {
                        placement.anchor = ImageAnchor::Screen { row, col };
                        placement.cols = placement.cols.min(cols - col);
                        placement.rows = placement.rows.min(rows - row);
                        if placement.cols > 0 && placement.rows > 0 {
                            resolved_images.push(placement);
                        }
                    }
                }
                ReflowImageAnchor::Logical {
                    line_idx,
                    logical_cell,
                    fallback_col,
                } => {
                    let Some(line) = logical_lines.get(line_idx) else {
                        continue;
                    };
                    let mut chosen: Option<(usize, &VisualSegment)> = None;
                    let mut fallback: Option<(usize, &VisualSegment)> = None;
                    for (global_row, (li, segment)) in visual_rows.iter().enumerate() {
                        if *li != line_idx {
                            continue;
                        }
                        fallback = Some((global_row, segment));
                        if logical_cell < segment.end
                            || (segment.start == segment.end && logical_cell == 0)
                        {
                            chosen = Some((global_row, segment));
                            break;
                        }
                    }
                    let Some((global_row, segment)) = chosen.or(fallback) else {
                        continue;
                    };
                    let rel = logical_cell
                        .saturating_sub(segment.start)
                        .min(segment.end.saturating_sub(segment.start));
                    let computed_col = logical_display_col(
                        &line.cells,
                        segment.start,
                        (segment.start + rel).min(line.cells.len()),
                    );
                    let col = if logical_cell < line.cells.len() {
                        computed_col
                    } else {
                        fallback_col
                    }
                    .min(cols.saturating_sub(1));
                    if global_row < visible_start {
                        let Some((line_id, base)) =
                            scrollback_outcomes.get(global_row).copied().flatten()
                        else {
                            continue;
                        };
                        placement.anchor = ImageAnchor::Scrollback {
                            line_id,
                            logical_cell: base + rel,
                            col,
                        };
                        placement.cols = placement.cols.min(cols.max(1));
                        resolved_images.push(placement);
                    } else {
                        let row = global_row - visible_start;
                        if row < rows {
                            placement.anchor = ImageAnchor::Screen { row, col };
                            placement.cols = placement.cols.min(cols - col);
                            placement.rows = placement.rows.min(rows - row);
                            if placement.cols > 0 && placement.rows > 0 {
                                resolved_images.push(placement);
                            }
                        }
                    }
                }
            }
        }
        self.image_placements = resolved_images;
        self.gc_image_store();

        self.cells = Vec::with_capacity(rows);
        self.wrapped = Vec::with_capacity(rows);
        self.dirty_auto_rows = Vec::with_capacity(rows);
        for (li, segment) in visual_rows.iter().skip(visible_start) {
            self.cells.push(segment.row.clone());
            self.wrapped.push(segment.wrapped);
            self.dirty_auto_rows.push(logical_lines[*li].dirty_auto);
        }

        while self.cells.len() < rows {
            self.cells.push(vec![Cell::default(); cols]);
            self.wrapped.push(false);
            self.dirty_auto_rows.push(false);
        }

        let mut new_cursor_y = self.cells.len().saturating_sub(1);
        let mut new_cursor_x = 0usize;

        if let Some((cursor_line, cursor_offset)) = cursor_line_and_offset {
            for (global_row, (li, segment)) in visual_rows.iter().enumerate() {
                if *li != cursor_line {
                    continue;
                }

                let contains_cursor = if segment.start == segment.end {
                    cursor_offset == segment.start
                } else {
                    cursor_offset >= segment.start && cursor_offset <= segment.end
                };

                if contains_cursor {
                    if global_row >= visible_start {
                        let line = &logical_lines[*li];
                        new_cursor_y = global_row - visible_start;
                        new_cursor_x = logical_display_col(
                            &line.cells,
                            segment.start,
                            cursor_offset.min(segment.end),
                        )
                        .min(cols.saturating_sub(1));
                    } else {
                        new_cursor_y = 0;
                        new_cursor_x = 0;
                    }
                    break;
                }
            }
        }

        self.cursor_y = new_cursor_y.min(rows.saturating_sub(1));
        self.cursor_x = new_cursor_x.min(cols.saturating_sub(1));
    }

    /// Reflow the saved main-screen snapshot while the alternate screen is active.
    ///
    /// The alternate buffer itself should remain an exact rows×cols grid and will be
    /// repainted by the TUI after SIGWINCH.  The saved main buffer, however, is normal
    /// shell history; if the window is resized while htop/vim is open, it must be
    /// reflowed with the same logical-line model as the live main screen.  Otherwise
    /// leaving the alternate screen restores stale physical rows from the old size.
    fn reflow_saved_main_for_resize(
        &mut self,
        mut main: MainScreenState,
        rows: usize,
        cols: usize,
    ) -> MainScreenState {
        let alt_cells = std::mem::replace(&mut self.cells, main.cells);
        let alt_wrapped = std::mem::replace(&mut self.wrapped, main.wrapped);
        let main_dirty = std::mem::take(&mut main.dirty_auto_rows);
        let alt_dirty_rows = std::mem::replace(&mut self.dirty_auto_rows, main_dirty);
        let alt_cursor_x = self.cursor_x;
        let alt_cursor_y = self.cursor_y;
        let alt_saved_cursor_x = self.saved_cursor_x;
        let alt_saved_cursor_y = self.saved_cursor_y;
        let alt_saved_attrs = self.saved_attrs;
        let alt_saved_charset = self.saved_charset;
        let alt_saved_g0_charset = self.saved_g0_charset;
        let alt_saved_g1_charset = self.saved_g1_charset;
        let alt_saved_origin_mode = self.saved_origin_mode;
        let alt_saved_auto_wrap = self.saved_auto_wrap;
        let alt_saved_pending_wrap = self.saved_pending_wrap;
        let alt_image_placements = std::mem::take(&mut self.image_placements);
        let alt_scroll_top = self.scroll_top;
        let alt_scroll_bottom = self.scroll_bottom;
        let alt_origin_mode = self.origin_mode;
        let alt_pending_wrap = self.pending_wrap;

        self.cursor_x = main.cursor_x;
        self.cursor_y = main.cursor_y;
        self.saved_cursor_x = main.saved_cursor_x;
        self.saved_cursor_y = main.saved_cursor_y;
        self.saved_attrs = main.saved_attrs;
        self.saved_charset = main.saved_charset;
        self.saved_g0_charset = main.saved_g0_charset;
        self.saved_g1_charset = main.saved_g1_charset;
        self.saved_origin_mode = main.saved_origin_mode;
        self.saved_auto_wrap = main.saved_auto_wrap;
        self.saved_pending_wrap = main.saved_pending_wrap;
        self.image_placements = main.image_placements;
        self.scroll_top = main.scroll_top;
        self.scroll_bottom = main.scroll_bottom;
        self.origin_mode = main.origin_mode;
        self.pending_wrap = main.pending_wrap;

        self.detached_image_refs = alt_image_placements
            .iter()
            .map(|placement| placement.image_id)
            .collect();
        self.reflow_visible_main_grid(rows, cols);
        self.detached_image_refs.clear();

        main.cells = std::mem::replace(&mut self.cells, alt_cells);
        main.wrapped = std::mem::replace(&mut self.wrapped, alt_wrapped);
        main.dirty_auto_rows = std::mem::replace(&mut self.dirty_auto_rows, alt_dirty_rows);
        main.cursor_x = self.cursor_x.min(cols.saturating_sub(1));
        main.cursor_y = self.cursor_y.min(rows.saturating_sub(1));
        main.saved_cursor_x = self.saved_cursor_x.min(cols.saturating_sub(1));
        main.saved_cursor_y = self.saved_cursor_y.min(rows.saturating_sub(1));
        main.saved_attrs = self.saved_attrs;
        main.saved_charset = self.saved_charset;
        main.saved_g0_charset = self.saved_g0_charset;
        main.saved_g1_charset = self.saved_g1_charset;
        main.saved_origin_mode = self.saved_origin_mode;
        main.saved_auto_wrap = self.saved_auto_wrap;
        main.saved_pending_wrap = self.saved_pending_wrap;
        main.image_placements = std::mem::take(&mut self.image_placements);
        Self::clamp_placement_list(&mut main.image_placements, rows, cols);
        main.scroll_top = 0;
        main.scroll_bottom = rows.saturating_sub(1);
        main.origin_mode = false;
        main.pending_wrap = false;

        self.cursor_x = alt_cursor_x;
        self.cursor_y = alt_cursor_y;
        self.saved_cursor_x = alt_saved_cursor_x;
        self.saved_cursor_y = alt_saved_cursor_y;
        self.saved_attrs = alt_saved_attrs;
        self.saved_charset = alt_saved_charset;
        self.saved_g0_charset = alt_saved_g0_charset;
        self.saved_g1_charset = alt_saved_g1_charset;
        self.saved_origin_mode = alt_saved_origin_mode;
        self.saved_auto_wrap = alt_saved_auto_wrap;
        self.saved_pending_wrap = alt_saved_pending_wrap;
        self.image_placements = alt_image_placements;
        Self::clamp_placement_list(&mut self.image_placements, rows, cols);
        self.gc_image_store();
        self.scroll_top = alt_scroll_top;
        self.scroll_bottom = alt_scroll_bottom;
        self.origin_mode = alt_origin_mode;
        self.pending_wrap = alt_pending_wrap;

        main
    }

    /// Resize a row to exactly `cols` cells.  Use this for alternate-screen
    /// buffers where the application is expected to repaint after SIGWINCH.
    fn resize_row_exact_preserving_wide(src: &[Cell], cols: usize) -> Vec<Cell> {
        let mut row_cells = vec![Cell::default(); cols];
        if cols == 0 {
            return row_cells;
        }

        let copy_len = cols.min(src.len());
        row_cells[..copy_len].copy_from_slice(&src[..copy_len]);

        // If the resize boundary cuts a wcwidth=2 character between its leading
        // cell and continuation cell, drop the dangling leading cell.  Otherwise
        // the renderer later treats it as a normal-width glyph and columns drift.
        if copy_len < src.len() && copy_len > 0 && src[copy_len].wide_continuation() {
            row_cells[copy_len - 1] = Cell::default();
        }

        if row_cells[0].wide_continuation() {
            row_cells[0] = Cell::default();
        }

        row_cells
    }

    /// Resize a main-screen row without discarding the right-hand tail when the
    /// terminal becomes narrower.  The renderer must only paint columns
    /// `0..self.cols`; cells beyond `self.cols` are hidden preservation data and
    /// will become visible again if the terminal grows.
    #[allow(dead_code)]
    fn resize_row_keep_tail(src: &[Cell], cols: usize) -> Vec<Cell> {
        let target_len = src.len().max(cols);
        let mut row_cells = vec![Cell::default(); target_len];
        if !src.is_empty() {
            row_cells[..src.len()].copy_from_slice(src);
        }

        if !row_cells.is_empty() && row_cells[0].wide_continuation() {
            row_cells[0] = Cell::default();
        }

        row_cells
    }

    fn resize_grid_exact(
        cells: &[Vec<Cell>],
        old_rows: usize,
        rows: usize,
        cols: usize,
    ) -> Vec<Vec<Cell>> {
        (0..rows)
            .map(|r| {
                if r < old_rows {
                    Self::resize_row_exact_preserving_wide(&cells[r], cols)
                } else {
                    vec![Cell::default(); cols]
                }
            })
            .collect()
    }

    #[allow(dead_code)]
    fn resize_grid_keep_tails(
        cells: &[Vec<Cell>],
        old_rows: usize,
        rows: usize,
        cols: usize,
    ) -> Vec<Vec<Cell>> {
        (0..rows)
            .map(|r| {
                if r < old_rows {
                    Self::resize_row_keep_tail(&cells[r], cols)
                } else {
                    vec![Cell::default(); cols]
                }
            })
            .collect()
    }

    pub fn resize(&mut self, rows: usize, cols: usize) {
        if rows == self.rows && cols == self.cols {
            return;
        }

        let old_rows = self.rows;
        let old_cols = self.cols;
        let col_changed = cols != old_cols;
        let in_alt = self.in_alternate_screen();

        // If the alternate screen is active, resize/reflow the saved main-screen
        // snapshot as main-screen history.  This keeps the shell buffer sane after
        // leaving htop/vim when the window was resized inside the alternate screen.
        if in_alt && let Some(main) = self.saved_main.take() {
            self.saved_main = Some(self.reflow_saved_main_for_resize(main, rows, cols));
        }

        if in_alt {
            // Alternate-screen TUIs repaint after SIGWINCH.  Keep the alternate
            // buffer exact-width to avoid stale hidden tails in htop/btop/vim.
            self.cells = Self::resize_grid_exact(&self.cells, old_rows, rows, cols);
            self.wrapped.resize(rows, false);
            self.dirty_auto_rows.resize(rows, false);
        } else {
            // Main-screen rows are active history too. Convert them to logical
            // lines, wrap at the new width, and keep the bottom of the resulting
            // visual stream visible. Overflow above the viewport is appended to
            // logical scrollback, so shrinking does not destroy buffer content.
            self.reflow_visible_main_grid(rows, cols);
        }

        self.rows = rows;
        self.cols = cols;
        self.clamp_images_to_screen(rows, cols);

        self.cursor_y = self.cursor_y.min(rows.saturating_sub(1));
        self.cursor_x = self.cursor_x.min(cols.saturating_sub(1));
        self.scroll_top = 0;
        self.scroll_bottom = rows.saturating_sub(1);

        if in_alt {
            self.origin_mode = false;
        }

        let mut tab_stops = vec![false; cols];
        for t in (0..cols).step_by(TAB_STOPS_EVERY) {
            tab_stops[t] = true;
        }
        self.tab_stops = tab_stops;

        self.pending_wrap = false;

        // Re-layout all logical lines in scrollback when width changes.  Do this
        // even while in the alternate screen because saved-main reflow may have
        // appended logical lines using the old cache width.
        if col_changed {
            self.rebuild_visual_index();
        }
    }

    fn clear_wide_trailer(&mut self, row: usize, col: usize) {
        if col + 1 < self.cols && self.cells[row][col + 1].wide_continuation() {
            self.cells[row][col + 1] = Cell::default();
        }
    }

    fn apply_pending_wrap_before_print(&mut self) {
        if self.pending_wrap {
            self.pending_wrap = false;
            if self.auto_wrap {
                self.newline_with_wrap(true);
                self.cursor_x = 0;
            }
        }
    }

    fn ensure_cursor_fits(&mut self, width: usize) -> bool {
        if width == 0 || width > self.cols {
            return false;
        }
        if self.cursor_x + width <= self.cols {
            return true;
        }
        if self.auto_wrap {
            // Mark trailing cells that were never written (because a wide
            // char didn't fit) with NUL so reflow does not interpret them
            // as real space characters.  Otherwise every shrink/widen cycle
            // accumulates extra spaces between CJK characters.
            let y = self.cursor_y;
            self.mark_auto_row_dirty(y);
            for col in self.cursor_x..self.cols {
                self.cells[self.cursor_y][col] = Cell {
                    ch: '\0',
                    ..Cell::default()
                };
            }
            self.newline_with_wrap(true);
            self.cursor_x = 0;
            self.cursor_x + width <= self.cols
        } else {
            false
        }
    }

    /// Append a combining mark / ZWJ-continuation to the previously printed
    /// cell so grapheme clusters stay attached to one terminal cell.
    fn append_to_previous_grapheme(&mut self, c: char) -> bool {
        if self.rows == 0 || self.cols == 0 {
            return false;
        }
        let y = self.cursor_y.min(self.rows - 1);
        let mut idx = if self.pending_wrap {
            self.cursor_x.min(self.cols - 1)
        } else if self.cursor_x > 0 {
            self.cursor_x - 1
        } else {
            return false;
        };
        if self.cells[y][idx].wide_continuation() {
            if idx == 0 {
                return false;
            }
            idx -= 1;
        }
        let cell = self.cells[y][idx];
        if cell.grapheme == 0 && (cell.ch == ' ' || cell.ch == '\0') {
            return false;
        }
        let mut text = if cell.grapheme != 0 {
            self.graphemes
                .get(cell.grapheme as usize - 1)
                .map(|s| s.as_ref().to_string())
                .unwrap_or_else(|| cell.ch.to_string())
        } else {
            cell.ch.to_string()
        };
        if text.len() > 64 {
            return false;
        }
        text.push(c);
        let id = self.intern_grapheme(text);
        if id == 0 {
            return false;
        }
        self.cells[y][idx].grapheme = id;
        let cluster = self.graphemes[id as usize - 1].to_string();
        // A single-width base followed by VS16 / a second regional indicator
        // becomes a two-column emoji/flag. Widen it when the cursor is still
        // directly after the base cell and there is a free column.
        let desired = grapheme_display_width(&cluster);
        if desired == 2
            && cell_display_width(&self.cells[y], idx) == 1
            && idx + 1 < self.cols
            && self.cursor_x == idx + 1
            && !self.cells[y][idx + 1].wide_continuation()
        {
            let base = self.cells[y][idx];
            let mut continuation = base;
            continuation.ch = ' ';
            continuation.grapheme = 0;
            continuation.set_wide_continuation(true);
            continuation.set_auto_color(AutoColor::None);
            continuation.clear_auto_dirty();
            self.cells[y][idx + 1] = continuation;
            if idx + 2 >= self.cols {
                self.cursor_x = self.cols.saturating_sub(1);
                self.pending_wrap = self.auto_wrap;
            } else {
                self.cursor_x = idx + 2;
            }
        }
        self.last_printed = Some(cluster);
        self.mark_auto_row_dirty(y);
        true
    }

    pub fn put_char(&mut self, c: char) {
        if self.cols == 0 || self.rows == 0 {
            return;
        }
        let width = char_display_width(c);
        let is_zwj = c == '\u{200d}';
        let is_means_join = self.join_next_grapheme;
        let is_ri = ('\u{1f1e6}'..='\u{1f1ff}').contains(&c);
        let prev_is_ri = if is_ri && !is_means_join {
            let y = self.cursor_y.min(self.rows - 1);
            let mut idx = if self.pending_wrap {
                self.cursor_x.min(self.cols - 1)
            } else if self.cursor_x > 0 {
                self.cursor_x - 1
            } else {
                0
            };
            if self.cells[y]
                .get(idx)
                .is_some_and(|cell| cell.wide_continuation())
                && idx > 0
            {
                idx -= 1;
            }
            let cell = self.cells[y][idx];
            if cell.grapheme != 0 {
                self.graphemes
                    .get(cell.grapheme as usize - 1)
                    .is_some_and(|s| {
                        s.chars()
                            .last()
                            .is_some_and(|ch| ('\u{1f1e6}'..='\u{1f1ff}').contains(&ch))
                    })
            } else {
                ('\u{1f1e6}'..='\u{1f1ff}').contains(&cell.ch)
            }
        } else {
            false
        };
        if width == 0 || is_means_join || (is_ri && prev_is_ri) {
            if self.append_to_previous_grapheme(c) {
                self.join_next_grapheme = is_zwj;
                return;
            }
            self.join_next_grapheme = false;
            if width == 0 {
                return;
            }
        }
        self.join_next_grapheme = false;

        let shell_heuristics = self.zsh_quirks && !self.in_alternate_screen();
        if shell_heuristics && c == '%' && self.cursor_x == 0 {
            self.in_zsh_line_pad = true;
        }
        if shell_heuristics
            && self.in_zsh_line_pad
            && c == ' '
            && self.cursor_x >= self.cols.saturating_sub(1)
        {
            // zsh pads the line to the right edge before a CR.  Do not let those
            // padding spaces consume the delayed-wrap state and scroll the screen.
            return;
        }

        self.apply_pending_wrap_before_print();

        let attrs = self.current_attrs;

        if shell_heuristics && self.postdisplay_leading_space {
            if c == ' ' && width == 1 {
                self.postdisplay_leading_space = false;
                if self.cursor_x >= self.cols {
                    return;
                }
                let row = self.cursor_y;
                let col = self.cursor_x;
                self.clear_wide_trailer(row, col);
                let mut cell = attrs;
                cell.ch = ' ';
                cell.grapheme = 0;
                cell.set_wide_continuation(false);
                cell.hyperlink = self.active_hyperlink;
                cell.set_auto_color(AutoColor::None);
                self.cells[row][col] = cell;
                self.mark_auto_row_dirty(row);
                self.pending_wrap = false;
                return;
            }
            // First char after suggestion-like SGR is not a space:
            // this is not POSTDISPLAY — likely syntax highlighting.
            // Clear the flag immediately so later spaces work normally.
            self.postdisplay_leading_space = false;
        }

        if !self.ensure_cursor_fits(width) {
            return;
        }

        if self.insert_mode {
            let row = &mut self.cells[self.cursor_y];
            for i in (self.cursor_x..self.cols.saturating_sub(width)).rev() {
                row[i + width] = row[i];
            }
        }

        let row = self.cursor_y;
        let col = self.cursor_x;
        if col > 0 && self.cells[row][col].wide_continuation() {
            // Overwriting the trailing cell of a wide glyph must also clear its
            // leading cell instead of leaving an orphaned half-glyph behind.
            self.cells[row][col - 1] = Cell::default();
        }
        self.clear_wide_trailer(row, col);

        let mut cell = attrs;
        cell.ch = c;
        cell.grapheme = 0;
        cell.set_wide_continuation(false);
        cell.hyperlink = self.active_hyperlink;
        cell.set_auto_color(AutoColor::None);
        self.cells[row][col] = cell;
        self.last_printed = Some(c.to_string());

        if width == 2 {
            if col + 2 < self.cols && self.cells[row][col + 2].wide_continuation() {
                self.cells[row][col + 2] = Cell::default();
            }
            let mut continuation = attrs;
            continuation.ch = ' ';
            continuation.grapheme = 0;
            continuation.set_wide_continuation(true);
            continuation.hyperlink = self.active_hyperlink;
            continuation.set_auto_color(AutoColor::None);
            self.cells[row][col + 1] = continuation;
        }
        self.mark_auto_row_dirty(row);

        if col + width >= self.cols {
            self.cursor_x = self.cols.saturating_sub(1);
            self.pending_wrap = self.auto_wrap;
        } else {
            self.cursor_x = col + width;
            self.pending_wrap = false;
        }
    }

    pub fn newline(&mut self) {
        self.newline_with_wrap(false);
    }

    /// Move cursor to the next line.  `wrapped` should be `true` when the cursor
    /// moves because a printable character overflowed the right margin (soft wrap);
    /// these rows can be merged back together on width increase (reflow).
    ///
    /// IMPORTANT: when `wrapped` is `false` (hard newline such as LF/CR), the
    /// destination row's wrapped flag is **cleared**.  Previously-set wrapped
    /// flags on stale rows (e.g. from a prior wrap that was overtaken by a hard
    /// newline) would otherwise cause reflow to merge unrelated content.
    fn newline_with_wrap(&mut self, wrapped: bool) {
        self.join_next_grapheme = false;
        self.pending_wrap = false;
        if self.cursor_y == self.scroll_bottom {
            self.scroll_up(1);
        } else {
            self.cursor_y = (self.cursor_y + 1).min(self.rows.saturating_sub(1));
        }
        self.cursor_x = 0;
        if self.cursor_y < self.rows {
            self.wrapped[self.cursor_y] = wrapped;
        }
    }

    /// BS (0x08): move cursor left one **display** column without erasing.
    ///
    /// zsh-autosuggestions restores the cursor after a gray POSTDISPLAY by emitting
    /// one BS per display column (CJK wide chars count as 2).  Skipping an entire
    /// wide character in a single BS desyncs the cursor (e.g. menu-complete +
    /// suggestion `新项目5` left the caret inside `cd 111/`).
    pub fn backspace(&mut self) {
        self.pending_wrap = false;
        let cur = self.cursor_display_col();
        if cur == 0 {
            return;
        }
        self.set_cursor_display_col(cur - 1);
    }

    /// DEL (0x7f): erase the logical character before the cursor.
    pub fn erase_left(&mut self) {
        if self.cursor_x == 0 {
            return;
        }
        let y = self.cursor_y;
        let row = &self.cells[y];
        let mut x = self.cursor_x - 1;
        if x > 0 && row.get(x).is_some_and(|c| c.wide_continuation()) {
            x -= 1;
        }
        let erase_w = cell_display_width(row, x).max(1);
        for i in 0..erase_w {
            if x + i < self.cols {
                self.cells[y][x + i] = Cell::default();
            }
        }
        self.mark_auto_row_dirty(y);
        self.cursor_x = x;
        self.pending_wrap = false;
    }

    /// Display-column index of the cursor (for CUB/CUF/CHA/BS).
    ///
    /// The cursor may sit on a wide-character continuation cell (after BS); count
    /// that as the second display column of the wide glyph.
    fn cursor_display_col(&self) -> usize {
        let row = &self.cells[self.cursor_y];
        let mut display_col = 0usize;
        let mut col = 0usize;
        while col < self.cursor_x && col < self.cols {
            if row[col].wide_continuation() {
                col += 1;
                continue;
            }
            let w = cell_display_width(row, col).max(1);
            if col + w > self.cursor_x {
                return display_col + (self.cursor_x - col);
            }
            display_col += w;
            col += w;
        }
        display_col
    }

    /// Move to a display column; may land on a wide-char continuation cell.
    fn set_cursor_display_col(&mut self, target: usize) {
        self.pending_wrap = false;
        let row = &self.cells[self.cursor_y];
        let mut display_col = 0usize;
        let mut col = 0usize;
        while col < self.cols {
            if row[col].wide_continuation() {
                col += 1;
                continue;
            }
            let w = cell_display_width(row, col).max(1);
            if target < display_col + w {
                self.cursor_x = (col + (target - display_col)).min(self.cols.saturating_sub(1));
                return;
            }
            display_col += w;
            col += w;
        }
        self.cursor_x = self.cols.saturating_sub(1);
    }

    fn cursor_step_left(&mut self, n: usize) {
        let target = self.cursor_display_col().saturating_sub(n);
        self.set_cursor_display_col(target);
    }

    fn cursor_step_right(&mut self, n: usize) {
        let cur = self.cursor_display_col();
        let target = cur.saturating_add(n);
        self.set_cursor_display_col(target);
    }

    fn normalize_cursor_x(&mut self) {
        if self.cursor_x < self.cols && self.cells[self.cursor_y][self.cursor_x].wide_continuation()
        {
            self.cursor_x = (self.cursor_x + 1).min(self.cols.saturating_sub(1));
        }
    }

    pub fn advance_tabs(&mut self) {
        self.pending_wrap = false;
        for i in (self.cursor_x + 1)..self.cols {
            if self.tab_stops[i] {
                self.cursor_x = i;
                return;
            }
        }
        self.cursor_x = self.cols.saturating_sub(1);
    }

    fn scroll_up(&mut self, n: usize) {
        let n = n.min(self.scroll_bottom - self.scroll_top + 1);
        let start = self.scroll_top;
        let use_scrollback = !self.in_alternate_screen();

        for _ in 0..n {
            let next_is_wrapped = self.wrapped.get(start + 1).copied().unwrap_or(false);
            let mut removed = self.cells.remove(start);
            let was_wrapped = self.wrapped.remove(start);
            let removed_dirty = self.dirty_auto_rows.get(start).copied().unwrap_or(false);
            if start < self.dirty_auto_rows.len() {
                self.dirty_auto_rows.remove(start);
            }

            let mut line_anchor = None;
            if use_scrollback {
                // If the following row is a continuation, the removed row is an
                // interior segment of a logical line.  Keep trailing spaces so
                // re-layout can later reconstruct the exact text stream.
                let logical_cells = row_to_logical_cells_with_trim(&removed, !next_is_wrapped);

                if was_wrapped {
                    // Continuation of the previous logical line: extend it.
                    self.extend_last_logical_with_visuals(logical_cells, removed_dirty);
                } else {
                    // New logical line.
                    self.append_logical_with_visuals(logical_cells, removed_dirty);
                }
                let needs_line_anchor = !self.image_placements.is_empty()
                    && self.image_placements.iter().any(|placement| {
                        matches!(placement.anchor, ImageAnchor::Screen { row, .. } if row == start)
                    });
                if needs_line_anchor && let Some(line) = self.scrollback.back() {
                    line_anchor = Some((line.id, last_logical_segment_start(line, self.cols)));
                }

                self.trim_scrollback_front();
            }
            self.scroll_images_up_step(
                start,
                self.scroll_bottom.min(self.rows.saturating_sub(1)),
                use_scrollback,
                &removed,
                line_anchor,
            );

            removed.fill(Cell::default());
            self.cells.insert(self.scroll_bottom, removed);
            self.wrapped.insert(self.scroll_bottom, false);
            self.dirty_auto_rows.insert(self.scroll_bottom, false);
        }
    }

    fn scroll_down(&mut self, n: usize) {
        let n = n.min(self.scroll_bottom - self.scroll_top + 1);
        if n > 0 {
            self.scroll_images_down_in_region(n);
        }
        for _ in 0..n {
            let _removed = self.cells.remove(self.scroll_bottom);
            let _w = self.wrapped.remove(self.scroll_bottom);
            if self.scroll_bottom < self.dirty_auto_rows.len() {
                self.dirty_auto_rows.remove(self.scroll_bottom);
            }
            self.cells
                .insert(self.scroll_top, vec![Cell::default(); self.cols]);
            self.wrapped.insert(self.scroll_top, false);
            self.dirty_auto_rows.insert(self.scroll_top, false);
        }
    }

    fn set_cursor(&mut self, row: usize, col: usize) {
        let row = if self.origin_mode {
            (self.scroll_top + row).min(self.scroll_bottom)
        } else {
            row.min(self.rows.saturating_sub(1))
        };
        self.cursor_y = row;
        self.cursor_x = col.min(self.cols.saturating_sub(1));
        self.pending_wrap = false;
        self.normalize_cursor_x();
    }

    /// Returns the effective scrollback viewable range
    pub fn set_scrollback_limit(&mut self, limit: usize) {
        self.scrollback_limit = limit.min(MAX_SCROLLBACK);
        self.trim_scrollback_front();
    }

    /// Estimated bytes retained by scrollback logical lines.
    pub fn scrollback_memory_bytes(&self) -> usize {
        self.scrollback_bytes
    }

    /// Number of visual rows in the scrollback (derived from logical lines + current cols).
    pub fn scrollback_lines(&self) -> usize {
        self.visual_row_count
    }

    fn scrollback_row_location(&self, index: usize) -> Option<(usize, usize)> {
        if index >= self.visual_row_count || self.visual_starts.is_empty() {
            return None;
        }
        let target = self.visual_row_base.saturating_add(index);
        let mut low = 0usize;
        let mut high = self.visual_starts.len();
        while low < high {
            let mid = low + (high - low) / 2;
            if *self.visual_starts.get(mid)? <= target {
                low = mid + 1;
            } else {
                high = mid;
            }
        }
        let line_index = low.saturating_sub(1);
        let line_start = *self.visual_starts.get(line_index)?;
        if line_start > target {
            return None;
        }
        Some((line_index, target - line_start))
    }

    fn scrollback_materialize_row(&self, index: usize) -> Option<Vec<Cell>> {
        let (line_index, row_offset) = self.scrollback_row_location(index)?;
        let line = self.scrollback.get(line_index)?;
        let segment = layout_logical_segment_at(line, self.cols, row_offset)?;
        Some(compact_visual_row(segment.row).into_vec())
    }

    /// Get the visual row at `index` in scrollback (0 = oldest visible in scrollback).
    /// Rows are materialized on demand from the compact logical-line store.
    pub fn scrollback_row(&self, index: usize) -> Option<Vec<Cell>> {
        self.scrollback_materialize_row(index)
    }

    /// Whether the visual scrollback row at `index` is a soft-wrap continuation.
    pub fn scrollback_row_wrapped(&self, index: usize) -> Option<bool> {
        let (line_index, row_offset) = self.scrollback_row_location(index)?;
        let _line = self.scrollback.get(line_index)?;
        Some(row_offset > 0)
    }

    /// Whether the visible row at `y` was soft-wrapped from the row above it.
    pub fn row_wrapped(&self, y: usize) -> bool {
        self.wrapped.get(y).copied().unwrap_or(false)
    }

    /// Number of active main-screen rows that should participate in the live-tail
    /// viewport.  Rows below the cursor/last nonblank line are just terminal blank
    /// space; treating them as part of the live tail makes resize growth appear to
    /// insert a large gap between scrollback and the prompt.
    pub fn active_main_rows(&self) -> usize {
        if self.in_alternate_screen() {
            return self.rows;
        }
        if self.rows == 0 || self.cells.is_empty() {
            return 0;
        }

        let visible_rows = self.rows.min(self.cells.len());
        let mut last = self.cursor_y.min(visible_rows.saturating_sub(1));
        for y in 0..visible_rows {
            if self.cells[y]
                .iter()
                .take(self.cols.min(self.cells[y].len()))
                .any(|c| c.ch != ' ' || c.wide_continuation())
            {
                last = last.max(y);
            }
        }
        (last + 1).min(visible_rows)
    }

    /// First virtual line to paint for the live tail.  Unlike the old
    /// `scrollback_lines() - offset` scheme, this ignores blank rows below the
    /// cursor, so expanding the window pulls scrollback lines into view above the
    /// prompt instead of leaving a huge blank gap.
    pub fn live_virtual_start(&self, viewport_rows: usize) -> usize {
        if self.in_alternate_screen() {
            0
        } else {
            // Use the full screen height (`self.rows`) rather than the
            // "active" row count so that after `\x1b[2J` (clear) the
            // entire blank viewport stays visible.  Using
            // `active_main_rows()` would produce a small total when the
            // screen was cleared, causing the viewport to shift into the
            // scrollback and resurrect old history at scroll-offset 0.
            let total = self.scrollback_lines() + self.rows;
            total.saturating_sub(viewport_rows)
        }
    }

    /// Maximum scrollback offset for a viewport of `viewport_rows` rows.
    pub fn max_scroll_offset(&self, viewport_rows: usize) -> usize {
        self.live_virtual_start(viewport_rows)
    }

    /// Viewport start after applying a user scroll offset.  Offset 0 means the
    /// live tail; increasing offset moves toward older history.
    pub fn viewport_virtual_start(&self, viewport_rows: usize, scroll_offset: usize) -> usize {
        self.live_virtual_start(viewport_rows)
            .saturating_sub(scroll_offset.min(self.max_scroll_offset(viewport_rows)))
    }

    /// Whether the cursor is visible in the current viewport, and if so which
    /// viewport row it occupies.
    pub fn cursor_viewport_row(&self, viewport_rows: usize, scroll_offset: usize) -> Option<usize> {
        if self.in_alternate_screen() {
            return (self.cursor_y < viewport_rows).then_some(self.cursor_y);
        }
        if scroll_offset != 0 {
            return None;
        }
        let cursor_line = self.scrollback_lines() + self.cursor_y;
        let start = self.viewport_virtual_start(viewport_rows, scroll_offset);
        (cursor_line >= start && cursor_line < start + viewport_rows).then_some(cursor_line - start)
    }

    /// Whether a virtual row (scrollback + visible screen) is a soft-wrap continuation.
    /// Use this for copy/selection so it follows the same visual model as rendering.
    pub fn virtual_line_wrapped(&self, virtual_line: usize) -> bool {
        if self.in_alternate_screen() {
            return self.wrapped.get(virtual_line).copied().unwrap_or(false);
        }
        let sb = self.scrollback_lines();
        if virtual_line < sb {
            self.scrollback_row_wrapped(virtual_line).unwrap_or(false)
        } else {
            self.wrapped
                .get(virtual_line - sb)
                .copied()
                .unwrap_or(false)
        }
    }

    /// Line in scrollback + main buffer coordinates (used for selection and copy).
    ///
    /// Virtual lines 0..scrollback_lines() are visual rows materialized from
    /// scrollback logical lines at the current terminal width; the remaining
    /// lines are borrowed visible screen rows.
    pub fn line_at_virtual(&self, virtual_line: usize) -> Option<Cow<'_, [Cell]>> {
        if self.in_alternate_screen() {
            return self
                .cells
                .get(virtual_line)
                .map(|row| Cow::Borrowed(row.as_slice()));
        }
        let sb = self.scrollback_lines();
        if virtual_line < sb {
            self.scrollback_materialize_row(virtual_line)
                .map(Cow::Owned)
        } else if virtual_line < sb + self.rows {
            self.cells
                .get(virtual_line - sb)
                .map(|row| Cow::Borrowed(row.as_slice()))
        } else {
            None
        }
    }

    /// Save cursor position and full rendition/mode state (DECSC / CSI s).
    pub(super) fn save_cursor_state(&mut self) {
        self.saved_cursor_x = self.cursor_x;
        self.saved_cursor_y = self.cursor_y;
        self.saved_attrs = self.current_attrs;
        self.saved_charset = self.charset;
        self.saved_g0_charset = self.g0_charset;
        self.saved_g1_charset = self.g1_charset;
        self.saved_origin_mode = self.origin_mode;
        self.saved_auto_wrap = self.auto_wrap;
        self.saved_pending_wrap = self.pending_wrap;
    }

    /// Restore cursor position and rendition/mode state (DECRC / CSI u).
    pub(super) fn restore_cursor_state(&mut self) {
        self.cursor_x = self.saved_cursor_x.min(self.cols.saturating_sub(1));
        self.cursor_y = self.saved_cursor_y.min(self.rows.saturating_sub(1));
        self.current_attrs = self.saved_attrs;
        self.charset = self.saved_charset;
        self.g0_charset = self.saved_g0_charset;
        self.g1_charset = self.saved_g1_charset;
        self.origin_mode = self.saved_origin_mode;
        self.auto_wrap = self.saved_auto_wrap;
        self.pending_wrap = self.saved_pending_wrap;
        self.join_next_grapheme = false;
    }

    /// DECSTR soft terminal reset.
    pub(super) fn soft_reset(&mut self) {
        self.cursor_visible = true;
        self.current_attrs = self.default_attrs;
        self.origin_mode = false;
        self.auto_wrap = true;
        self.insert_mode = false;
        self.app_cursor_keys = false;
        self.app_keypad = false;
        self.scroll_top = 0;
        self.scroll_bottom = self.rows.saturating_sub(1);
        self.g0_charset = Charset::UsAscii;
        self.g1_charset = Charset::UsAscii;
        self.charset = 0;
        self.pending_wrap = false;
        self.pending_cr = false;
        self.pending_double_cr = false;
        self.in_zsh_line_pad = false;
        self.postdisplay_leading_space = false;
        self.join_next_grapheme = false;
        self.tab_stops = vec![false; self.cols];
        for t in (0..self.cols).step_by(TAB_STOPS_EVERY) {
            self.tab_stops[t] = true;
        }
    }

    /// DECALN screen alignment pattern.
    pub(super) fn screen_alignment_pattern(&mut self) {
        self.scroll_top = 0;
        self.scroll_bottom = self.rows.saturating_sub(1);
        self.origin_mode = false;
        for y in 0..self.rows {
            for x in 0..self.cols {
                self.cells[y][x] = Cell {
                    ch: 'E',
                    ..Cell::default()
                };
            }
            self.wrapped[y] = false;
            self.mark_auto_row_dirty(y);
        }
        self.cursor_x = 0;
        self.cursor_y = 0;
        self.pending_wrap = false;
        self.clear_screen_images();
    }

    /// Register or activate an OSC 8 hyperlink URI.
    pub(super) fn set_active_hyperlink(&mut self, uri: Option<&str>) {
        let Some(uri) = uri.map(str::trim).filter(|uri| !uri.is_empty()) else {
            self.active_hyperlink = 0;
            return;
        };
        if uri.len() > 2048 || uri.chars().any(|ch| ch.is_control()) {
            self.active_hyperlink = 0;
            return;
        }
        if let Some(id) = self.hyperlink_ids.get(uri) {
            self.active_hyperlink = *id;
            return;
        }
        if self.hyperlinks.len() >= 1024 {
            self.active_hyperlink = 0;
            return;
        }
        self.hyperlinks.push(uri.to_string());
        let id = self.hyperlinks.len() as u32;
        self.hyperlink_ids.insert(uri.to_string(), id);
        self.active_hyperlink = id;
    }

    /// Resolve a cell hyperlink id back to its URI.
    pub fn hyperlink_url(&self, id: u32) -> Option<&str> {
        if id == 0 {
            return None;
        }
        self.hyperlinks.get(id as usize - 1).map(String::as_str)
    }

    /// Intern a grapheme cluster string and return its table id (0 = overflow).
    pub(super) fn intern_grapheme(&mut self, text: String) -> u32 {
        if text.is_empty() {
            return 0;
        }
        if let Some(id) = self.grapheme_ids.get(&text) {
            return *id;
        }
        // Bound the table so arbitrarily long output cannot grow memory without limit.
        if self.graphemes.len() >= 8192 {
            return 0;
        }
        self.graphemes.push(text.as_str().into());
        let id = self.graphemes.len() as u32;
        self.grapheme_ids.insert(text, id);
        id
    }

    /// Resolve a cell's full grapheme cluster text when it has one.
    pub fn cell_grapheme(&self, cell: &Cell) -> Option<&str> {
        if cell.grapheme == 0 {
            None
        } else {
            self.graphemes
                .get(cell.grapheme as usize - 1)
                .map(|s| s.as_ref())
        }
    }

    /// Resolve a raw grapheme table id.
    pub fn grapheme_text(&self, id: u32) -> Option<&str> {
        if id == 0 {
            None
        } else {
            self.graphemes.get(id as usize - 1).map(|s| s.as_ref())
        }
    }

    /// Append the full visual text of a cell (grapheme cluster or base char).
    pub fn push_cell_text(&self, cell: &Cell, out: &mut String) {
        if let Some(text) = self.cell_grapheme(cell) {
            out.push_str(text);
        } else if cell.ch != '\0' {
            out.push(cell.ch);
        }
    }

    pub(crate) fn grapheme_epoch(&self) -> u64 {
        self.grapheme_epoch
    }

    pub fn cursor_style(&self) -> u8 {
        self.cursor_style
    }

    pub fn focus_reporting_enabled(&self) -> bool {
        self.focus_reporting
    }

    pub fn modify_other_keys_mode(&self) -> u8 {
        self.modify_other_keys
    }

    pub fn kitty_keyboard_flags(&self) -> u8 {
        self.kitty_keyboard_stack.last().copied().unwrap_or(0)
    }

    pub fn application_keypad(&self) -> bool {
        self.app_keypad
    }

    pub fn mouse_utf8_encoding(&self) -> bool {
        self.mouse_utf8_encoding
    }

    pub fn mouse_urxvt_encoding(&self) -> bool {
        self.mouse_urxvt_encoding
    }

    pub fn mouse_sgr_pixel_encoding(&self) -> bool {
        self.mouse_sgr_pixel_encoding
    }

    /// Active mouse encoding: 0=x10, 1=utf8, 2=sgr, 3=urxvt, 4=sgr-pixels.
    pub fn mouse_encoding(&self) -> u8 {
        if self.mouse_sgr_pixel_encoding {
            4
        } else if self.mouse_sgr_encoding {
            2
        } else if self.mouse_urxvt_encoding {
            3
        } else if self.mouse_utf8_encoding {
            1
        } else {
            0
        }
    }

    pub fn set_cell_pixel_size(&mut self, width: u32, height: u32) {
        self.cell_pixel_width = width.max(1);
        self.cell_pixel_height = height.max(1);
    }

    pub fn cell_pixel_size(&self) -> (u32, u32) {
        (self.cell_pixel_width, self.cell_pixel_height)
    }

    /// Repeat the last printed grapheme (REP / CSI Ps b).
    pub(super) fn repeat_last_printed(&mut self, count: usize) {
        let Some(text) = self.last_printed.clone() else {
            return;
        };
        let max = self.cols.saturating_mul(self.rows).max(1);
        let count = count.min(max);
        let mut chars = text.chars();
        let Some(base) = chars.next() else {
            return;
        };
        let tail: Vec<char> = chars.collect();
        for _ in 0..count {
            self.put_char(base);
            for &ch in &tail {
                if !self.append_to_previous_grapheme(ch) {
                    break;
                }
            }
            self.join_next_grapheme = false;
            self.last_printed = Some(text.clone());
        }
    }

    pub fn pointer_shape(&self) -> &str {
        &self.pointer_shape
    }

    pub fn notification_seq(&self) -> u64 {
        self.notification_seq
    }

    pub fn notification_title(&self) -> &str {
        &self.notification_title
    }

    pub fn notification_body(&self) -> &str {
        &self.notification_body
    }

    pub fn bracketed_paste_enabled(&self) -> bool {
        self.bracketed_paste
    }

    pub fn mouse_tracking_active(&self) -> bool {
        self.mouse_report_clicks || self.mouse_report_drag || self.mouse_report_motion
    }

    pub fn mouse_report_clicks(&self) -> bool {
        self.mouse_report_clicks
    }

    pub fn mouse_report_drag(&self) -> bool {
        self.mouse_report_drag
    }

    pub fn mouse_report_motion(&self) -> bool {
        self.mouse_report_motion
    }

    pub fn mouse_sgr_encoding(&self) -> bool {
        self.mouse_sgr_encoding
    }

    pub fn application_cursor_keys(&self) -> bool {
        self.app_cursor_keys
    }

    pub fn drain_outgoing(&mut self) -> Vec<TermEvent> {
        std::mem::take(&mut self.outgoing)
    }

    /// Update the default colors used to answer OSC 4/10/11/12 queries and the
    /// fallback palette for OSC 4 resets.
    pub fn set_default_theme_colors(
        &mut self,
        fg: (u8, u8, u8),
        bg: (u8, u8, u8),
        cursor: (u8, u8, u8),
        palette: [(u8, u8, u8); 16],
    ) {
        self.default_fg_rgb = fg;
        self.default_bg_rgb = bg;
        self.default_cursor_rgb = cursor;
        self.default_palette_rgb = palette;
    }

    /// Resolve an indexed color through OSC 4 overrides and the active profile
    /// palette (falling back to the xterm 256-color cube for 16..=255).
    pub fn indexed_rgb(&self, index: u8) -> (u8, u8, u8) {
        if let Some(rgb) = self.palette_overrides[index as usize] {
            return rgb;
        }
        if (index as usize) < 16 {
            return self.default_palette_rgb[index as usize];
        }
        xterm_indexed_rgb(index)
    }

    pub fn palette_override_rgb(&self, index: u8) -> Option<(u8, u8, u8)> {
        self.palette_overrides[index as usize]
    }

    pub fn palette_override_epoch(&self) -> u64 {
        self.palette_override_epoch
    }

    pub fn fg_override_rgb(&self) -> Option<(u8, u8, u8)> {
        self.fg_override
    }

    pub fn bg_override_rgb(&self) -> Option<(u8, u8, u8)> {
        self.bg_override
    }

    pub fn cursor_override_rgb(&self) -> Option<(u8, u8, u8)> {
        self.cursor_override
    }

    pub fn effective_fg_rgb(&self) -> (u8, u8, u8) {
        self.fg_override.unwrap_or(self.default_fg_rgb)
    }

    pub fn effective_bg_rgb(&self) -> (u8, u8, u8) {
        self.bg_override.unwrap_or(self.default_bg_rgb)
    }

    pub fn effective_cursor_rgb(&self) -> (u8, u8, u8) {
        self.cursor_override.unwrap_or(self.default_cursor_rgb)
    }
}

fn grapheme_display_width(text: &str) -> usize {
    let mut chars = text.chars();
    let Some(first) = chars.next() else {
        return 1;
    };
    let mut width = char_display_width(first).max(1);
    let rest: Vec<char> = chars.collect();
    let regional = ('\u{1f1e6}'..='\u{1f1ff}').contains(&first)
        && rest
            .first()
            .is_some_and(|c| ('\u{1f1e6}'..='\u{1f1ff}').contains(c));
    if regional || rest.contains(&'\u{fe0f}') || rest.contains(&'\u{200d}') {
        width = width.max(2);
    }
    width.min(2)
}

fn xterm_indexed_rgb(index: u8) -> (u8, u8, u8) {
    match index {
        16..=231 => {
            let i = index - 16;
            let to_level = |c: u8| if c == 0 { 0 } else { 55 + (c - 1) * 40 };
            (
                to_level((i / 36) % 6),
                to_level((i / 6) % 6),
                to_level(i % 6),
            )
        }
        232..=255 => {
            let level = 8 + (index - 232) * 10;
            (level, level, level)
        }
        _ => DEFAULT_PALETTE_RGB[index as usize],
    }
}

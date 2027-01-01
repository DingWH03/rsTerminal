//! Bounded, content-addressed image storage and placement lifecycle.
//!
//! Protocol decoders (Sixel / Kitty / iTerm2) insert decoded PNG bytes into an
//! [`ImageStore`] keyed by content hash and place lightweight references. A
//! placement anchors either to the live screen or to a scrollback logical line
//! so images survive scrolling and reflow until their history is evicted.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use super::layout::{VisualSegment, layout_logical_line_segments};
use super::*;

pub const MAX_IMAGE_BYTES: usize = 1_500_000;
pub const MAX_TOTAL_IMAGE_BYTES: usize = 2_000_000;
pub const MAX_IMAGES: usize = 16;
pub const MAX_KITTY_IMAGES: usize = 8;
pub const MAX_PIXELS: usize = 1024 * 1024;
pub const MAX_DIMENSION: u32 = 1024;
/// Engine-wide unique image byte budget shared by all terminal screens.
pub const DEFAULT_GLOBAL_IMAGE_BYTES: usize = 8 * 1024 * 1024;

/// Process/engine-wide byte budget for shared image blobs. Each screen holds
/// an internal budget lease that accounts its unique stored bytes and releases
/// them on eviction or drop.
pub struct ImageBudget {
    limit_bytes: usize,
    inner: Mutex<ImageBudgetInner>,
}

struct ImageBudgetInner {
    total_bytes: usize,
    by_owner: HashMap<u64, usize>,
    next_owner: u64,
}

pub(super) struct ImageBudgetLease {
    budget: Arc<ImageBudget>,
    owner: u64,
}

impl ImageBudget {
    pub fn new(limit_bytes: usize) -> Arc<Self> {
        Arc::new(Self {
            limit_bytes,
            inner: Mutex::new(ImageBudgetInner {
                total_bytes: 0,
                by_owner: HashMap::new(),
                next_owner: 1,
            }),
        })
    }

    pub fn limit_bytes(&self) -> usize {
        self.limit_bytes
    }

    pub fn used_bytes(&self) -> usize {
        let inner = self
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        inner.total_bytes
    }

    fn lease(self: &Arc<Self>) -> ImageBudgetLease {
        let owner = {
            let mut inner = self
                .inner
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            let owner = inner.next_owner;
            inner.next_owner = owner.wrapping_add(1).max(1);
            inner.by_owner.insert(owner, 0);
            owner
        };
        ImageBudgetLease {
            budget: Arc::clone(self),
            owner,
        }
    }
}

impl ImageBudgetLease {
    fn try_add(&self, bytes: usize) -> bool {
        if bytes == 0 {
            return true;
        }
        let mut inner = self
            .budget
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if inner.total_bytes.saturating_add(bytes) > self.budget.limit_bytes {
            return false;
        }
        inner.total_bytes += bytes;
        *inner.by_owner.entry(self.owner).or_insert(0) += bytes;
        true
    }

    fn sub(&self, bytes: usize) {
        if bytes == 0 {
            return;
        }
        let mut inner = self
            .budget
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        inner.total_bytes = inner.total_bytes.saturating_sub(bytes);
        if let Some(owner_bytes) = inner.by_owner.get_mut(&self.owner) {
            *owner_bytes = owner_bytes.saturating_sub(bytes);
        }
    }
}

impl Drop for ImageBudgetLease {
    fn drop(&mut self) {
        let mut inner = self
            .budget
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(bytes) = inner.by_owner.remove(&self.owner) {
            inner.total_bytes = inner.total_bytes.saturating_sub(bytes);
        }
    }
}

/// A resolved image projection used by tests and frame projection.
#[derive(Clone, Debug)]
pub struct ScreenImage {
    /// Stable placement id.
    pub id: u32,
    /// Stable content id referenced by the frame and image fetch API.
    pub image_id: u32,
    /// Kitty graphics image id when placed through the Kitty protocol.
    pub kitty_id: Option<u32>,
    /// Row in the coordinate space requested by the caller (screen row or
    /// viewport-relative row depending on the accessor). Viewport-relative
    /// rows can be negative when the visible part of an image starts above the
    /// viewport (multi-row images are clipped, not dropped).
    pub row: isize,
    pub col: usize,
    pub cols: usize,
    pub rows: usize,
    pub png: Arc<[u8]>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum ImageAnchor {
    /// Live screen (main or alternate) cell.
    Screen { row: usize, col: usize },
    /// Main-screen scrollback logical line and logical cell offset.
    Scrollback {
        line_id: u64,
        logical_cell: usize,
        /// Fallback column when the anchor points past the trimmed line text.
        col: usize,
    },
}

#[derive(Debug)]
pub(super) struct ImagePlacement {
    pub id: u32,
    pub image_id: u32,
    pub kitty_id: Option<u32>,
    pub cols: usize,
    pub rows: usize,
    pub anchor: ImageAnchor,
    pub last_used: AtomicU64,
}

#[derive(Debug)]
pub(super) struct KittyImage {
    pub image_id: u32,
    pub last_used: AtomicU64,
}

#[derive(Clone, Debug)]
struct ImageBlob {
    bytes: Arc<[u8]>,
    hash: u64,
}

#[derive(Default)]
pub(super) struct ImageStore {
    blobs: HashMap<u32, ImageBlob>,
    hashes: HashMap<u64, u32>,
    next_id: u32,
    total_bytes: usize,
    lease: Option<ImageBudgetLease>,
}

fn content_hash(bytes: &[u8]) -> u64 {
    // FNV-1a 64-bit: fast, deterministic and sufficient for in-memory dedupe.
    let mut hash = 0xcbf2_9ce4_8422_2325u64;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

fn logical_offset_for_display_col(row: &[Cell], col: usize) -> usize {
    let mut x = 0usize;
    let mut logical = 0usize;
    while x < col && x < row.len() {
        if row[x].wide_continuation() {
            x += 1;
            continue;
        }
        let width = cell_display_width(row, x).max(1);
        x += width;
        logical += 1;
    }
    logical
}

fn display_col_for_logical_offset(cells: &[LogicalCell], start: usize, offset: usize) -> usize {
    cells[start.min(cells.len())..offset.min(cells.len())]
        .iter()
        .map(|cell| cell.width().max(1))
        .sum()
}

impl Screen {
    pub(super) fn init_image_store() -> ImageStore {
        ImageStore {
            next_id: 1,
            ..ImageStore::default()
        }
    }

    #[cfg(test)]
    pub(super) fn image_store_bytes(&self) -> usize {
        self.image_store.total_bytes
    }

    #[cfg(test)]
    pub(super) fn image_store_count(&self) -> usize {
        self.image_store.blobs.len()
    }

    #[cfg(test)]
    pub(super) fn placement_count(&self) -> usize {
        self.image_placements.len()
    }

    /// Attach a shared engine-wide byte budget to this screen. Existing image
    /// bytes are accounted immediately; call before placing images. Returns
    /// false when the existing bytes do not fit the supplied budget.
    pub fn set_image_budget(&mut self, budget: Arc<ImageBudget>) -> bool {
        let lease = budget.lease();
        if !lease.try_add(self.image_store.total_bytes) {
            return false;
        }
        self.image_store.lease = Some(lease);
        true
    }

    pub fn image_budget(&self) -> Option<Arc<ImageBudget>> {
        self.image_store
            .lease
            .as_ref()
            .map(|lease| Arc::clone(&lease.budget))
    }

    fn next_image_access(&self) -> u64 {
        self.image_access_clock
            .fetch_add(1, Ordering::Relaxed)
            .wrapping_add(1)
            .max(1)
    }

    fn touch_image_placement(&self, placement: &ImagePlacement) {
        placement
            .last_used
            .store(self.next_image_access(), Ordering::Relaxed);
    }

    pub(super) fn kitty_image(&mut self, id: u32) -> Option<u32> {
        let access = self.next_image_access();
        let entry = self.kitty_images.get_mut(&id)?;
        entry.last_used.store(access, Ordering::Relaxed);
        Some(entry.image_id)
    }

    /// Look up the PNG bytes for a content id. Used by the frame image fetch API.
    pub fn image_bytes(&self, image_id: u32) -> Option<Arc<[u8]>> {
        self.image_store
            .blobs
            .get(&image_id)
            .map(|blob| Arc::clone(&blob.bytes))
    }

    pub(super) fn gc_image_store(&mut self) {
        let mut referenced: HashSet<u32> = self
            .image_placements
            .iter()
            .map(|placement| placement.image_id)
            .collect();
        if let Some(main) = self.saved_main.as_ref() {
            referenced.extend(
                main.image_placements
                    .iter()
                    .map(|placement| placement.image_id),
            );
        }
        referenced.extend(self.detached_image_refs.iter().copied());
        referenced.extend(self.kitty_images.values().map(|entry| entry.image_id));
        self.image_store
            .blobs
            .retain(|id, _| referenced.contains(id));
        self.image_store.hashes.clear();
        let before = self.image_store.total_bytes;
        let mut total = 0usize;
        for (id, blob) in &self.image_store.blobs {
            self.image_store.hashes.insert(blob.hash, *id);
            total += blob.bytes.len();
        }
        self.image_store.total_bytes = total;
        if let Some(lease) = &self.image_store.lease {
            lease.sub(before.saturating_sub(total));
        }
    }

    fn oldest_placement_index(&self) -> Option<usize> {
        self.image_placements
            .iter()
            .enumerate()
            .min_by_key(|(_, placement)| placement.last_used.load(Ordering::Relaxed))
            .map(|(index, _)| index)
    }

    fn oldest_kitty_key(&self) -> Option<u32> {
        self.kitty_images
            .iter()
            .min_by_key(|(_, entry)| entry.last_used.load(Ordering::Relaxed))
            .map(|(key, _)| *key)
    }

    fn evict_oldest_image_reference(&mut self) -> bool {
        if let Some(index) = self.oldest_placement_index() {
            self.image_placements.remove(index);
            self.gc_image_store();
            return true;
        }
        if let Some(key) = self.oldest_kitty_key() {
            self.kitty_images.remove(&key);
            self.gc_image_store();
            return true;
        }
        let before = self.image_store.blobs.len();
        self.gc_image_store();
        self.image_store.blobs.len() != before
    }

    /// Store PNG bytes once per content hash. Evicts least-recently-used
    /// placements or protocol-held images as needed to stay within both the
    /// per-screen and shared engine byte budgets.
    pub(super) fn store_image_content(&mut self, png: Vec<u8>) -> Option<u32> {
        if png.is_empty() || png.len() > MAX_IMAGE_BYTES {
            return None;
        }
        let hash = content_hash(&png);
        if let Some(id) = self.image_store.hashes.get(&hash).copied()
            && self.image_store.blobs.contains_key(&id)
        {
            return Some(id);
        }
        self.gc_image_store();
        loop {
            if self.image_store.total_bytes.saturating_add(png.len()) > MAX_TOTAL_IMAGE_BYTES {
                if !self.evict_oldest_image_reference() {
                    return None;
                }
                continue;
            }
            let reserved = match &self.image_store.lease {
                Some(lease) => lease.try_add(png.len()),
                None => true,
            };
            if reserved {
                break;
            }
            if !self.evict_oldest_image_reference() {
                return None;
            }
        }
        let id = self.image_store.next_id.max(1);
        self.image_store.next_id = id.wrapping_add(1).max(1);
        let bytes: Arc<[u8]> = Arc::from(png.into_boxed_slice());
        self.image_store.total_bytes += bytes.len();
        self.image_store.hashes.insert(hash, id);
        self.image_store.blobs.insert(id, ImageBlob { bytes, hash });
        Some(id)
    }

    pub(super) fn insert_kitty_image(&mut self, kitty_id: u32, image_id: u32) {
        if !self.kitty_images.contains_key(&kitty_id)
            && self.kitty_images.len() >= MAX_KITTY_IMAGES
            && let Some(oldest) = self.oldest_kitty_key()
        {
            self.kitty_images.remove(&oldest);
        }
        let last_used = AtomicU64::new(self.next_image_access());
        self.kitty_images.insert(
            kitty_id,
            KittyImage {
                image_id,
                last_used,
            },
        );
        self.gc_image_store();
    }

    /// Add one placement at the current cursor. Replaces placements with the
    /// same Kitty id before being called by the protocol layer.
    pub(super) fn place_image_content(
        &mut self,
        image_id: u32,
        width_px: u32,
        height_px: u32,
        cols_hint: Option<usize>,
        rows_hint: Option<usize>,
        kitty_id: Option<u32>,
    ) -> Option<u32> {
        if width_px == 0
            || height_px == 0
            || width_px > 4096
            || height_px > 4096
            || self.cols == 0
            || self.rows == 0
            || !self.image_store.blobs.contains_key(&image_id)
        {
            return None;
        }
        let cell_w = self.cell_pixel_width.max(1);
        let cell_h = self.cell_pixel_height.max(1);
        let mut cols = cols_hint.unwrap_or_else(|| width_px.div_ceil(cell_w).max(1) as usize);
        let mut rows = rows_hint.unwrap_or_else(|| height_px.div_ceil(cell_h).max(1) as usize);
        if let Some(c) = cols_hint
            && rows_hint.is_none()
        {
            let display_w = (c as f64) * f64::from(cell_w);
            let display_h = display_w * f64::from(height_px) / f64::from(width_px);
            rows = (display_h / f64::from(cell_h)).ceil().max(1.0) as usize;
        } else if let Some(r) = rows_hint
            && cols_hint.is_none()
        {
            let display_h = (r as f64) * f64::from(cell_h);
            let display_w = display_h * f64::from(width_px) / f64::from(height_px);
            cols = (display_w / f64::from(cell_w)).ceil().max(1.0) as usize;
        }
        cols = cols.clamp(1, 256);
        rows = rows.clamp(1, 256);
        let col = self.cursor_x.min(self.cols.saturating_sub(1));
        let row = self.cursor_y.min(self.rows.saturating_sub(1));
        while self.image_placements.len() >= MAX_IMAGES {
            if let Some(index) = self.oldest_placement_index() {
                self.image_placements.remove(index);
            } else {
                break;
            }
        }
        let id = self.next_image_id;
        self.next_image_id = self.next_image_id.wrapping_add(1).max(1);
        let last_used = AtomicU64::new(self.next_image_access());
        self.image_placements.push(ImagePlacement {
            id,
            image_id,
            kitty_id,
            cols: cols.min(self.cols),
            rows: rows.min(self.rows),
            anchor: ImageAnchor::Screen { row, col },
            last_used,
        });
        self.gc_image_store();
        Some(id)
    }

    pub(super) fn remove_placements_by_kitty(&mut self, kitty_id: Option<u32>) {
        match kitty_id {
            Some(id) => self
                .image_placements
                .retain(|placement| placement.kitty_id != Some(id)),
            None => self
                .image_placements
                .retain(|placement| placement.kitty_id.is_none()),
        }
        self.gc_image_store();
    }

    /// Remove active-screen placements while keeping scrollback placements
    /// (ED 2 on the main screen).
    pub(super) fn clear_screen_images(&mut self) {
        self.image_placements
            .retain(|placement| matches!(placement.anchor, ImageAnchor::Scrollback { .. }));
        self.gc_image_store();
    }

    /// Remove active-screen placements whose top-left cell lies in an erased
    /// rectangle (inclusive rows/columns). Used by partial ED/EL erases.
    pub(super) fn remove_screen_images_in_rect(
        &mut self,
        row_start: usize,
        row_end: usize,
        col_start: usize,
        col_end: usize,
    ) {
        if self.image_placements.is_empty() || row_end < row_start || col_end < col_start {
            return;
        }
        self.image_placements
            .retain(|placement| match placement.anchor {
                ImageAnchor::Screen { row, col } => {
                    // Remove the whole placement when any part of its rectangle
                    // overlaps the erased cell rectangle.
                    let overlaps_rows =
                        row <= row_end && row.saturating_add(placement.rows) > row_start;
                    let overlaps_cols =
                        col <= col_end && col.saturating_add(placement.cols) > col_start;
                    !(overlaps_rows && overlaps_cols)
                }
                ImageAnchor::Scrollback { .. } => true,
            });
        self.gc_image_store();
    }

    /// Remove every placement (ED 3 / alternate screen switch cleanup).
    pub(super) fn clear_all_images(&mut self) {
        self.image_placements.clear();
        self.gc_image_store();
    }

    /// Remove scrollback placements that reference evicted logical lines or a
    /// specific line.
    pub(super) fn prune_scrollback_images_for_removed_lines(&mut self, removed: &[u64]) {
        if removed.is_empty() || self.image_placements.is_empty() {
            return;
        }
        self.image_placements
            .retain(|placement| match &placement.anchor {
                ImageAnchor::Scrollback { line_id, .. } => !removed.contains(line_id),
                ImageAnchor::Screen { .. } => true,
            });
        self.gc_image_store();
    }

    pub(super) fn clamp_placement_list(
        placements: &mut Vec<ImagePlacement>,
        rows: usize,
        cols: usize,
    ) {
        placements.retain_mut(|placement| match &mut placement.anchor {
            ImageAnchor::Screen { row, col } => {
                if *row >= rows || *col >= cols {
                    return false;
                }
                placement.cols = placement.cols.min(cols - *col);
                placement.rows = placement.rows.min(rows - *row);
                placement.cols > 0 && placement.rows > 0
            }
            ImageAnchor::Scrollback { .. } => {
                // Scrollback anchors resolve after reflow; only clamp the
                // display width here.
                placement.cols = placement.cols.min(cols.max(1));
                placement.cols > 0
            }
        });
    }

    pub(super) fn clamp_images_to_screen(&mut self, rows: usize, cols: usize) {
        Self::clamp_placement_list(&mut self.image_placements, rows, cols);
        self.gc_image_store();
    }

    pub(super) fn scroll_images_down_in_region(&mut self, n: usize) {
        if self.image_placements.is_empty() || n == 0 {
            return;
        }
        let top = self.scroll_top.min(self.rows.saturating_sub(1));
        let bottom = self.scroll_bottom.min(self.rows.saturating_sub(1));
        self.image_placements.retain_mut(|placement| {
            let ImageAnchor::Screen { row, .. } = &mut placement.anchor else {
                return true;
            };
            if *row < top || *row > bottom {
                return true;
            }
            *row = row.saturating_add(n);
            *row <= bottom
        });
        self.gc_image_store();
    }

    pub(super) fn insert_lines_images(&mut self, at_row: usize, n: usize) {
        if self.image_placements.is_empty() || n == 0 {
            return;
        }
        let bottom = self.scroll_bottom.min(self.rows.saturating_sub(1));
        self.image_placements.retain_mut(|placement| {
            let ImageAnchor::Screen { row, .. } = &mut placement.anchor else {
                return true;
            };
            if *row < at_row || *row > bottom {
                return true;
            }
            *row = row.saturating_add(n);
            *row <= bottom
        });
        self.gc_image_store();
    }

    pub(super) fn delete_lines_images(&mut self, at_row: usize, n: usize) {
        if self.image_placements.is_empty() || n == 0 {
            return;
        }
        let bottom = self.scroll_bottom.min(self.rows.saturating_sub(1));
        self.image_placements.retain_mut(|placement| {
            let ImageAnchor::Screen { row, .. } = &mut placement.anchor else {
                return true;
            };
            if *row < at_row || *row > bottom {
                return true;
            }
            if *row < at_row.saturating_add(n) {
                false
            } else {
                *row -= n;
                true
            }
        });
        self.gc_image_store();
    }

    /// Update placements for one row removed at the top of a scroll region.
    /// `line_anchor` is the scrollback logical line and segment offset the row
    /// was just appended to when `use_scrollback` is true.
    pub(super) fn scroll_images_up_step(
        &mut self,
        removed_row: usize,
        scroll_bottom: usize,
        use_scrollback: bool,
        removed_cells: &[Cell],
        line_anchor: Option<(u64, usize)>,
    ) {
        if self.image_placements.is_empty() {
            return;
        }
        let mut new_placements = Vec::new();
        let mut retained = Vec::with_capacity(self.image_placements.len());
        for mut placement in self.image_placements.drain(..) {
            match &mut placement.anchor {
                ImageAnchor::Screen { row, col } => {
                    if *row == removed_row {
                        if use_scrollback && let Some((line_id, segment_start)) = line_anchor {
                            let local = logical_offset_for_display_col(removed_cells, *col);
                            placement.anchor = ImageAnchor::Scrollback {
                                line_id,
                                logical_cell: segment_start.saturating_add(local),
                                col: *col,
                            };
                            new_placements.push(placement);
                        }
                    } else if *row > removed_row && *row <= scroll_bottom {
                        *row -= 1;
                        retained.push(placement);
                    } else {
                        retained.push(placement);
                    }
                }
                ImageAnchor::Scrollback { .. } => {
                    retained.push(placement);
                }
            }
        }
        retained.extend(new_placements);
        self.image_placements = retained;
        self.gc_image_store();
    }

    fn resolve_scrollback_position(
        &self,
        line_id: u64,
        logical_cell: usize,
        fallback_col: usize,
    ) -> Option<(usize, usize)> {
        let idx = self.logical_line_index(line_id)?;
        let visual_start = self.visual_starts.get(idx).copied()?;
        let line = self.scrollback.get(idx)?;
        let segments = layout_logical_line_segments(line, self.cols, false);
        let mut chosen = 0usize;
        for (i, segment) in segments.iter().enumerate() {
            chosen = i;
            if logical_cell < segment.end {
                break;
            }
        }
        let segment: &VisualSegment = segments.get(chosen)?;
        let col = if logical_cell < line.cells.len() {
            display_col_for_logical_offset(&line.cells, segment.start, logical_cell)
        } else {
            fallback_col
        };
        Some((visual_start + chosen, col.min(self.cols.saturating_sub(1))))
    }

    fn resolve_screen_image(
        &self,
        placement: &ImagePlacement,
        row: isize,
        col: usize,
    ) -> Option<ScreenImage> {
        let blob = self.image_store.blobs.get(&placement.image_id)?;
        let available_cols = self.cols.saturating_sub(col);
        if available_cols == 0 {
            return None;
        }
        Some(ScreenImage {
            id: placement.id,
            image_id: placement.image_id,
            kitty_id: placement.kitty_id,
            row,
            col,
            cols: placement.cols.min(available_cols),
            rows: placement.rows,
            png: Arc::clone(&blob.bytes),
        })
    }

    /// Resolve images visible on the live screen (existing compatibility API).
    /// Scrollback-only placements are not included; use [`Self::viewport_images`].
    pub fn screen_images(&self) -> Vec<ScreenImage> {
        let mut out = Vec::new();
        for placement in &self.image_placements {
            if let ImageAnchor::Screen { row, col } = placement.anchor
                && row < self.rows
                && col < self.cols
                && let Some(image) = self.resolve_screen_image(placement, row as isize, col)
            {
                self.touch_image_placement(placement);
                out.push(image);
            }
        }
        out
    }

    /// Resolve all placements visible in the current viewport. `viewport_start`
    /// is the virtual line index of the first painted row and `viewport_rows`
    /// is the viewport height. Returned `ScreenImage::row` is viewport-relative.
    pub fn viewport_images(&self, viewport_start: usize, viewport_rows: usize) -> Vec<ScreenImage> {
        if viewport_rows == 0 {
            return Vec::new();
        }
        let in_alt = self.in_alternate_screen();
        let screen_base = if in_alt { 0 } else { self.scrollback_lines() };
        let viewport_end = viewport_start.saturating_add(viewport_rows);
        let mut out = Vec::new();
        for placement in &self.image_placements {
            let (virtual_row, col) = match &placement.anchor {
                ImageAnchor::Screen { row, col } => {
                    if in_alt {
                        (*row, *col)
                    } else {
                        (screen_base + *row, *col)
                    }
                }
                ImageAnchor::Scrollback {
                    line_id,
                    logical_cell,
                    col: fallback_col,
                } => {
                    if in_alt {
                        continue;
                    }
                    let Some(position) =
                        self.resolve_scrollback_position(*line_id, *logical_cell, *fallback_col)
                    else {
                        continue;
                    };
                    position
                }
            };
            let placement_end_row = virtual_row.saturating_add(placement.rows);
            if virtual_row >= viewport_end || placement_end_row <= viewport_start {
                continue;
            }
            if col >= self.cols {
                continue;
            }
            let display_row = virtual_row as isize - viewport_start as isize;
            if let Some(image) = self.resolve_screen_image(placement, display_row, col) {
                self.touch_image_placement(placement);
                out.push(image);
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn duplicate_content_is_stored_once_and_placements_are_bounded() {
        let mut screen = Screen::new(6, 20);
        let id_a = screen.store_image_content(vec![7u8; 128]).unwrap();
        let id_b = screen.store_image_content(vec![7u8; 128]).unwrap();
        assert_eq!(id_a, id_b);
        assert_eq!(screen.image_store_count(), 1);
        assert_eq!(screen.image_store_bytes(), 128);
        for _ in 0..20 {
            screen
                .place_image_content(id_a, 2, 2, Some(1), Some(1), None)
                .unwrap();
        }
        assert_eq!(screen.placement_count(), MAX_IMAGES);
        assert_eq!(screen.image_store_count(), 1);
        assert_eq!(screen.image_store_bytes(), 128);
    }

    #[test]
    fn unique_image_bytes_are_bounded_by_evicting_old_references() {
        let mut screen = Screen::new(4, 10);
        assert!(
            screen
                .store_image_content(vec![0u8; MAX_IMAGE_BYTES + 1])
                .is_none()
        );
        let first = vec![1u8; 1_300_000];
        let second = vec![2u8; 1_300_000];
        let id_first = screen.store_image_content(first).unwrap();
        screen.insert_kitty_image(1, id_first);
        assert_eq!(screen.image_store_bytes(), 1_300_000);
        let id_second = screen.store_image_content(second).unwrap();
        assert_ne!(id_first, id_second);
        assert!(screen.image_store_bytes() <= MAX_TOTAL_IMAGE_BYTES);
        assert!(screen.image_bytes(id_first).is_none());
        assert!(screen.image_bytes(id_second).is_some());
    }

    #[test]
    fn lru_eviction_keeps_recently_touched_placements() {
        let mut screen = Screen::new(6, 20);
        screen.cursor_x = 0;
        screen.cursor_y = 0;
        let a = vec![1u8; 800_000];
        let b = vec![2u8; 800_000];
        let c = vec![3u8; 800_000];
        let id_a = screen.store_image_content(a).unwrap();
        screen
            .place_image_content(id_a, 2, 2, Some(1), Some(1), None)
            .unwrap();
        let id_b = screen.store_image_content(b).unwrap();
        screen
            .place_image_content(id_b, 2, 2, Some(1), Some(1), None)
            .unwrap();
        // Mark A (index 0) as most recently used while B stays older.
        screen.touch_image_placement(&screen.image_placements[0]);
        let id_c = screen.store_image_content(c).unwrap();
        screen
            .place_image_content(id_c, 2, 2, Some(1), Some(1), None)
            .unwrap();
        assert!(screen.image_bytes(id_a).is_some(), "recent image survives");
        assert!(screen.image_bytes(id_b).is_none(), "older image evicted");
        assert!(screen.image_bytes(id_c).is_some());
        assert!(screen.image_store_bytes() <= MAX_TOTAL_IMAGE_BYTES);
    }

    #[test]
    fn shared_image_budget_caps_total_bytes_across_screens() {
        let budget = ImageBudget::new(1_000);
        let mut first = Screen::new(4, 10);
        let mut second = Screen::new(4, 10);
        assert!(first.set_image_budget(Arc::clone(&budget)));
        assert!(second.set_image_budget(Arc::clone(&budget)));
        let first_id = first.store_image_content(vec![1u8; 600]).unwrap();
        first
            .place_image_content(first_id, 2, 2, Some(1), Some(1), None)
            .unwrap();
        // 600 + 500 exceeds the shared 1000-byte budget and the second screen
        // has nothing it can evict, so insertion is refused cleanly.
        assert!(second.store_image_content(vec![2u8; 500]).is_none());
        assert_eq!(budget.used_bytes(), 600);
        let second_id = second.store_image_content(vec![3u8; 300]).unwrap();
        second
            .place_image_content(second_id, 2, 2, Some(1), Some(1), None)
            .unwrap();
        assert_eq!(budget.used_bytes(), 900);
        // The second screen can still make room by evicting its own older
        // placement; the shared budget stays enforced.
        let third_id = second.store_image_content(vec![4u8; 200]).unwrap();
        second
            .place_image_content(third_id, 2, 2, Some(1), Some(1), None)
            .unwrap();
        assert_eq!(budget.used_bytes(), 800);
        assert!(second.image_bytes(second_id).is_none());
        drop(second);
        assert_eq!(budget.used_bytes(), 600);
        drop(first);
        assert_eq!(budget.used_bytes(), 0);
    }

    #[test]
    fn clipped_multi_row_image_keeps_negative_viewport_row() {
        let mut screen = Screen::new(5, 10);
        let id = screen.store_image_content(vec![9u8; 64]).unwrap();
        screen
            .place_image_content(id, 2, 3, Some(2), Some(3), None)
            .unwrap();
        let visible = screen.viewport_images(1, 4);
        assert_eq!(visible.len(), 1);
        assert_eq!(visible[0].row, -1);
        assert_eq!(visible[0].rows, 3);
        // The image is clipped rather than shown while completely above/below.
        let above = screen.viewport_images(5, 4);
        assert!(above.is_empty());
    }

    #[test]
    fn erase_rect_removes_overlapping_multi_row_image() {
        let mut screen = Screen::new(6, 10);
        let id = screen.store_image_content(vec![5u8; 64]).unwrap();
        screen
            .place_image_content(id, 2, 3, Some(2), Some(3), None)
            .unwrap();
        assert_eq!(screen.placement_count(), 1);
        // Erasing only the middle row of the image removes the placement.
        screen.remove_screen_images_in_rect(1, 1, 0, 0);
        assert_eq!(screen.placement_count(), 0);
        assert!(screen.image_bytes(id).is_none());
    }

    #[test]
    fn unsupported_bare_methods_compile() {
        // Keep the small introspection helpers available for tests/tools.
        let screen = Screen::new(1, 1);
        assert_eq!(screen.image_store_bytes(), 0);
        assert_eq!(screen.image_store_count(), 0);
        assert_eq!(screen.placement_count(), 0);
    }
}

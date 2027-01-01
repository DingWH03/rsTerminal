//! Bounded, content-addressed image storage and placement lifecycle.
//!
//! Protocol decoders (Sixel / Kitty / iTerm2) insert decoded PNG bytes into an
//! [`ImageStore`] keyed by content hash and place lightweight references. A
//! placement anchors either to the live screen or to a scrollback logical line
//! so images survive scrolling and reflow until their history is evicted.

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use super::layout::{VisualSegment, layout_logical_line_segments};
use super::*;

pub const MAX_IMAGE_BYTES: usize = 1_500_000;
pub const MAX_TOTAL_IMAGE_BYTES: usize = 2_000_000;
pub const MAX_IMAGES: usize = 16;
pub const MAX_KITTY_IMAGES: usize = 8;
pub const MAX_PIXELS: usize = 1024 * 1024;
pub const MAX_DIMENSION: u32 = 1024;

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
    /// viewport-relative row depending on the accessor).
    pub row: usize,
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

#[derive(Clone, Debug)]
pub(super) struct ImagePlacement {
    pub id: u32,
    pub image_id: u32,
    pub kitty_id: Option<u32>,
    pub cols: usize,
    pub rows: usize,
    pub anchor: ImageAnchor,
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
        referenced.extend(self.kitty_images.values().copied());
        self.image_store
            .blobs
            .retain(|id, _| referenced.contains(id));
        self.image_store.hashes.clear();
        let mut total = 0usize;
        for (id, blob) in &self.image_store.blobs {
            self.image_store.hashes.insert(blob.hash, *id);
            total += blob.bytes.len();
        }
        self.image_store.total_bytes = total;
    }

    fn evict_oldest_image_reference(&mut self) -> bool {
        if !self.image_placements.is_empty() {
            self.image_placements.remove(0);
            self.gc_image_store();
            return true;
        }
        if let Some(key) = self.kitty_images.keys().next().copied() {
            self.kitty_images.remove(&key);
            self.gc_image_store();
            return true;
        }
        let before = self.image_store.blobs.len();
        self.gc_image_store();
        self.image_store.blobs.len() != before
    }

    /// Store PNG bytes once per content hash. Evicts oldest placements or
    /// protocol-held images as needed to stay within the unique-byte budget.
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
        while self.image_store.total_bytes.saturating_add(png.len()) > MAX_TOTAL_IMAGE_BYTES {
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
            && let Some(oldest) = self.kitty_images.keys().next().copied()
        {
            self.kitty_images.remove(&oldest);
        }
        self.kitty_images.insert(kitty_id, image_id);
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
            self.image_placements.remove(0);
        }
        let id = self.next_image_id;
        self.next_image_id = self.next_image_id.wrapping_add(1).max(1);
        self.image_placements.push(ImagePlacement {
            id,
            image_id,
            kitty_id,
            cols: cols.min(self.cols),
            rows: rows.min(self.rows),
            anchor: ImageAnchor::Screen { row, col },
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
                    !(row >= row_start && row <= row_end && col >= col_start && col <= col_end)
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
        row: usize,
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
                && let Some(image) = self.resolve_screen_image(placement, row, col)
            {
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
            if virtual_row < viewport_start || virtual_row >= viewport_end {
                continue;
            }
            if col >= self.cols {
                continue;
            }
            let display_row = virtual_row - viewport_start;
            if let Some(image) = self.resolve_screen_image(placement, display_row, col) {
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
    fn unsupported_bare_methods_compile() {
        // Keep the small introspection helpers available for tests/tools.
        let screen = Screen::new(1, 1);
        assert_eq!(screen.image_store_bytes(), 0);
        assert_eq!(screen.image_store_count(), 0);
        assert_eq!(screen.placement_count(), 0);
    }
}

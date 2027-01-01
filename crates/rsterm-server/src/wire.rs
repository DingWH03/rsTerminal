//! Compact wire encoding for terminal frames sent to browser clients.
//!
//! The FRB DTO keeps `cells: Vec<TerminalCellData>` for native clients, but
//! Web JSON encodes the same row-major cells as four parallel arrays so the
//! repeated object keys are never serialized or decoded per cell.

use std::sync::Arc;

use rust_lib_rsterm::api::types::{
    TerminalBidiRowData, TerminalClusterData, TerminalFrame, TerminalLinkData,
};
use serde::ser::{SerializeMap, SerializeSeq};
use serde::{Serialize, Serializer};
use serde_json::value::RawValue;

#[derive(Clone)]
pub(crate) struct CachedTerminalFrame {
    pub(crate) revision: u64,
    /// Pre-serialized compact JSON frame, shared across clients without
    /// cloning the cell arrays or re-encoding on each poll.
    pub(crate) value: Arc<RawValue>,
    /// Size of the encoded JSON value for cache accounting.
    pub(crate) bytes: usize,
    /// Monotonic access tick for LRU frame eviction.
    pub(crate) last_used: u64,
}

/// Serialize an `Arc<RawValue>` without requiring serde's `rc` feature.
#[derive(Clone)]
pub(crate) struct SharedRaw(pub(crate) Arc<RawValue>);

impl Serialize for SharedRaw {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        self.0.as_ref().serialize(serializer)
    }
}

type CellField = fn(&rust_lib_rsterm::api::types::TerminalCellData) -> u32;

struct CellColumn<'a> {
    cells: &'a [rust_lib_rsterm::api::types::TerminalCellData],
    field: CellField,
}

impl Serialize for CellColumn<'_> {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut seq = serializer.serialize_seq(Some(self.cells.len()))?;
        for cell in self.cells {
            seq.serialize_element(&(self.field)(cell))?;
        }
        seq.end()
    }
}

struct CompactCells<'a>(&'a [rust_lib_rsterm::api::types::TerminalCellData]);

impl Serialize for CompactCells<'_> {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut map = serializer.serialize_map(Some(4))?;
        map.serialize_entry(
            "codes",
            &CellColumn {
                cells: self.0,
                field: |c| c.code,
            },
        )?;
        map.serialize_entry(
            "fgs",
            &CellColumn {
                cells: self.0,
                field: |c| c.fg,
            },
        )?;
        map.serialize_entry(
            "bgs",
            &CellColumn {
                cells: self.0,
                field: |c| c.bg,
            },
        )?;
        map.serialize_entry(
            "flags",
            &CellColumn {
                cells: self.0,
                field: |c| c.flags,
            },
        )?;
        map.serialize_entry(
            "graphemes",
            &CellColumn {
                cells: self.0,
                field: |c| c.grapheme,
            },
        )?;
        map.serialize_entry(
            "underlineColors",
            &CellColumn {
                cells: self.0,
                field: |c| c.underline_color,
            },
        )?;
        map.end()
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct WireImageOwned {
    id: u32,
    image_id: u32,
    row: i32,
    col: u32,
    cols: u32,
    rows: u32,
}

pub(crate) fn encode_base64(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b0 = u32::from(chunk[0]);
        let b1 = u32::from(*chunk.get(1).unwrap_or(&0));
        let b2 = u32::from(*chunk.get(2).unwrap_or(&0));
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 0x3F) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3F) as usize] as char);
        out.push(if chunk.len() > 1 {
            TABLE[((n >> 6) & 0x3F) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            TABLE[(n & 0x3F) as usize] as char
        } else {
            '='
        });
    }
    out
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct WireFrame<'a> {
    session_id: &'a str,
    revision: u64,
    rows: u32,
    cols: u32,
    cursor_row: i32,
    cursor_col: i32,
    cursor_visible: bool,
    scroll_offset: u32,
    max_scroll_offset: u32,
    viewport_start: u32,
    alternate_screen: bool,
    bracketed_paste: bool,
    mouse_reporting: bool,
    mouse_report_clicks: bool,
    mouse_report_drag: bool,
    mouse_report_motion: bool,
    mouse_encoding: u32,
    focus_reporting: bool,
    app_cursor_keys: bool,
    app_keypad: bool,
    modify_other_keys: u32,
    kitty_keyboard: u32,
    cursor_style: u32,
    pointer_shape: &'a str,
    notification_seq: u64,
    notification_title: &'a str,
    notification_body: &'a str,
    title: &'a str,
    cwd: Option<&'a str>,
    bell_seq: u64,
    clipboard_seq: u64,
    clipboard_text: &'a str,
    cursor_color: Option<u32>,
    cells: CompactCells<'a>,
    links: &'a [TerminalLinkData],
    clusters: &'a [TerminalClusterData],
    images: Vec<WireImageOwned>,
    bidi_rows: &'a [TerminalBidiRowData],
}

pub(crate) fn encode_terminal_frame(frame: &TerminalFrame) -> CachedTerminalFrame {
    let wire = WireFrame {
        session_id: &frame.session_id,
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
        mouse_encoding: frame.mouse_encoding,
        focus_reporting: frame.focus_reporting,
        app_cursor_keys: frame.app_cursor_keys,
        app_keypad: frame.app_keypad,
        modify_other_keys: frame.modify_other_keys,
        kitty_keyboard: frame.kitty_keyboard,
        cursor_style: frame.cursor_style,
        pointer_shape: &frame.pointer_shape,
        notification_seq: frame.notification_seq,
        notification_title: &frame.notification_title,
        notification_body: &frame.notification_body,
        title: &frame.title,
        cwd: frame.cwd.as_deref(),
        bell_seq: frame.bell_seq,
        clipboard_seq: frame.clipboard_seq,
        clipboard_text: &frame.clipboard_text,
        cursor_color: frame.cursor_color,
        cells: CompactCells(&frame.cells),
        links: &frame.links,
        clusters: &frame.clusters,
        images: frame
            .images
            .iter()
            .map(|image| WireImageOwned {
                id: image.id,
                image_id: image.image_id,
                row: image.row,
                col: image.col,
                cols: image.cols,
                rows: image.rows,
            })
            .collect(),
        bidi_rows: &frame.bidi_rows,
    };
    let json = serde_json::to_string(&wire).expect("terminal frame is serializable");
    let raw = RawValue::from_string(json).expect("encoded terminal frame is valid JSON");
    let value: Arc<RawValue> = Arc::from(raw);
    let bytes = value.get().len();
    CachedTerminalFrame {
        revision: frame.revision,
        value,
        bytes,
        last_used: 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rust_lib_rsterm::api::types::TerminalCellData;

    #[test]
    fn encodes_large_frame_without_per_cell_value_tree_and_shares_arc() {
        let cols = 200usize;
        let rows = 80usize;
        let cells = (0..rows * cols)
            .map(|i| TerminalCellData {
                code: 65 + (i % 26) as u32,
                fg: 0xFF11_2233,
                bg: 0xFF00_0000,
                flags: 0x100,
                ..Default::default()
            })
            .collect();
        let frame = TerminalFrame {
            session_id: "large".into(),
            revision: 9,
            rows: rows as u32,
            cols: cols as u32,
            cells,
            ..Default::default()
        };
        let started = std::time::Instant::now();
        let cached = encode_terminal_frame(&frame);
        let elapsed = started.elapsed();
        let clones = 2;
        let shared: Vec<_> = (0..clones)
            .map(|_| SharedRaw(Arc::clone(&cached.value)))
            .collect();
        assert!(shared.iter().all(|s| Arc::ptr_eq(&s.0, &cached.value)));
        let parsed: serde_json::Value = serde_json::from_str(cached.value.get()).unwrap();
        assert_eq!(
            parsed["cells"]["codes"].as_array().unwrap().len(),
            rows * cols
        );
        eprintln!(
            "80x200 compact frame encoded in {:?}, raw bytes {}",
            elapsed,
            cached.value.get().len()
        );
    }

    #[test]
    fn encodes_bidi_rows_and_image_references() {
        use rust_lib_rsterm::api::types::{
            TerminalBidiRowData, TerminalBidiRunData, TerminalImageData,
        };
        let frame = TerminalFrame {
            session_id: "s".into(),
            revision: 1,
            rows: 1,
            cols: 4,
            images: vec![TerminalImageData {
                id: 5,
                image_id: 9,
                row: 0,
                col: 1,
                cols: 2,
                rows: 1,
            }],
            bidi_rows: vec![TerminalBidiRowData {
                row: 0,
                visual_to_logical: vec![3, 2, 1, 0],
                logical_to_visual: vec![3, 2, 1, 0],
                runs: vec![TerminalBidiRunData {
                    start_col: 0,
                    cols: 4,
                    visual_col: 0,
                    level: 1,
                }],
            }],
            ..Default::default()
        };
        let cached = encode_terminal_frame(&frame);
        let parsed: serde_json::Value = serde_json::from_str(cached.value.get()).unwrap();
        assert_eq!(parsed["images"][0]["imageId"], 9);
        assert!(parsed["images"][0].get("png").is_none());
        assert_eq!(
            parsed["bidiRows"][0]["visualToLogical"],
            serde_json::json!([3, 2, 1, 0])
        );
        assert_eq!(parsed["bidiRows"][0]["runs"][0]["level"], 1);
    }

    #[test]
    fn encodes_cells_as_parallel_arrays() {
        let frame = TerminalFrame {
            session_id: "s1".into(),
            revision: 7,
            rows: 1,
            cols: 2,
            cells: vec![
                TerminalCellData {
                    code: 'A' as u32,
                    fg: 0xFF112233,
                    bg: 0xFF445566,
                    flags: 1,
                    ..Default::default()
                },
                TerminalCellData {
                    code: 'B' as u32,
                    fg: 0xFF778899,
                    bg: 0xFFAABBCC,
                    flags: 2,
                    ..Default::default()
                },
            ],
            links: vec![TerminalLinkData {
                row: 0,
                col: 0,
                length: 1,
                url: "https://example.com".into(),
            }],
            ..Default::default()
        };
        let cached = encode_terminal_frame(&frame);
        assert_eq!(cached.revision, 7);
        let parsed: serde_json::Value = serde_json::from_str(cached.value.get()).unwrap();
        assert_eq!(parsed["sessionId"], "s1");
        let cells = parsed["cells"].as_object().unwrap();
        assert_eq!(cells["codes"], serde_json::json!([65, 66]));
        assert_eq!(
            cells["fgs"],
            serde_json::json!([0xFF112233u32, 0xFF778899u32])
        );
        assert_eq!(cells["flags"], serde_json::json!([1, 2]));
        assert_eq!(parsed["links"][0]["url"], "https://example.com");
        let shared = SharedRaw(Arc::clone(&cached.value));
        let encoded = serde_json::to_string(&shared).unwrap();
        assert_eq!(encoded, cached.value.get());
    }
}

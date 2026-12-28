//! Compact wire encoding for terminal frames sent to browser clients.
//!
//! The FRB DTO keeps `cells: Vec<TerminalCellData>` for native clients, but
//! Web JSON encodes the same row-major cells as four parallel arrays so the
//! repeated object keys are never serialized or decoded per cell.

use std::sync::Arc;

use rust_lib_rsterm::api::types::{TerminalFrame, TerminalLinkData};
use serde::ser::{SerializeMap, SerializeSeq};
use serde::{Serialize, Serializer};
use serde_json::value::RawValue;

#[derive(Clone)]
pub(crate) struct CachedTerminalFrame {
    pub(crate) revision: u64,
    /// Pre-serialized compact JSON frame, shared across clients without
    /// cloning the cell arrays or re-encoding on each poll.
    pub(crate) value: Arc<RawValue>,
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
        map.end()
    }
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
    app_cursor_keys: bool,
    title: &'a str,
    cwd: Option<&'a str>,
    bell_seq: u64,
    clipboard_seq: u64,
    clipboard_text: &'a str,
    cursor_color: Option<u32>,
    cells: CompactCells<'a>,
    links: &'a [TerminalLinkData],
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
        app_cursor_keys: frame.app_cursor_keys,
        title: &frame.title,
        cwd: frame.cwd.as_deref(),
        bell_seq: frame.bell_seq,
        clipboard_seq: frame.clipboard_seq,
        clipboard_text: &frame.clipboard_text,
        cursor_color: frame.cursor_color,
        cells: CompactCells(&frame.cells),
        links: &frame.links,
    };
    let json = serde_json::to_string(&wire).expect("terminal frame is serializable");
    let raw = RawValue::from_string(json).expect("encoded terminal frame is valid JSON");
    CachedTerminalFrame {
        revision: frame.revision,
        value: Arc::from(raw),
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
                },
                TerminalCellData {
                    code: 'B' as u32,
                    fg: 0xFF778899,
                    bg: 0xFFAABBCC,
                    flags: 2,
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

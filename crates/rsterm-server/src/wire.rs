//! Compact wire encoding for terminal frames sent to browser clients.
//!
//! The FRB DTO keeps `cells: Vec<TerminalCellData>` for native clients, but
//! Web JSON encodes the same row-major cells as four parallel arrays so the
//! repeated object keys are never serialized or decoded per cell.

use rust_lib_rsterm::api::types::{TerminalFrame, TerminalLinkData};
use serde_json::{Map, Value};

#[derive(Clone)]
pub(crate) struct CachedTerminalFrame {
    pub(crate) revision: u64,
    pub(crate) value: Value,
}

fn encode_links(links: &[TerminalLinkData]) -> Vec<Value> {
    links
        .iter()
        .map(|link| {
            let mut obj = Map::with_capacity(4);
            obj.insert("row".into(), Value::from(link.row));
            obj.insert("col".into(), Value::from(link.col));
            obj.insert("length".into(), Value::from(link.length));
            obj.insert("url".into(), Value::String(link.url.clone()));
            Value::Object(obj)
        })
        .collect()
}

pub(crate) fn encode_terminal_frame(frame: &TerminalFrame) -> CachedTerminalFrame {
    let mut obj = Map::with_capacity(22);
    obj.insert("sessionId".into(), Value::String(frame.session_id.clone()));
    obj.insert("revision".into(), Value::from(frame.revision));
    obj.insert("rows".into(), Value::from(frame.rows));
    obj.insert("cols".into(), Value::from(frame.cols));
    obj.insert("cursorRow".into(), Value::from(frame.cursor_row));
    obj.insert("cursorCol".into(), Value::from(frame.cursor_col));
    obj.insert("cursorVisible".into(), Value::from(frame.cursor_visible));
    obj.insert("scrollOffset".into(), Value::from(frame.scroll_offset));
    obj.insert(
        "maxScrollOffset".into(),
        Value::from(frame.max_scroll_offset),
    );
    obj.insert("viewportStart".into(), Value::from(frame.viewport_start));
    obj.insert(
        "alternateScreen".into(),
        Value::from(frame.alternate_screen),
    );
    obj.insert("bracketedPaste".into(), Value::from(frame.bracketed_paste));
    obj.insert("mouseReporting".into(), Value::from(frame.mouse_reporting));
    obj.insert("appCursorKeys".into(), Value::from(frame.app_cursor_keys));
    obj.insert("title".into(), Value::String(frame.title.clone()));
    obj.insert(
        "cwd".into(),
        frame
            .cwd
            .as_ref()
            .map_or(Value::Null, |v| Value::String(v.clone())),
    );
    obj.insert("bellSeq".into(), Value::from(frame.bell_seq));
    obj.insert("clipboardSeq".into(), Value::from(frame.clipboard_seq));
    obj.insert(
        "clipboardText".into(),
        Value::String(frame.clipboard_text.clone()),
    );
    obj.insert(
        "cursorColor".into(),
        frame.cursor_color.map_or(Value::Null, Value::from),
    );

    let count = frame.cells.len();
    let mut codes = Vec::with_capacity(count);
    let mut fgs = Vec::with_capacity(count);
    let mut bgs = Vec::with_capacity(count);
    let mut flags = Vec::with_capacity(count);
    for cell in &frame.cells {
        codes.push(Value::from(cell.code));
        fgs.push(Value::from(cell.fg));
        bgs.push(Value::from(cell.bg));
        flags.push(Value::from(cell.flags));
    }
    let mut cells = Map::with_capacity(4);
    cells.insert("codes".into(), Value::Array(codes));
    cells.insert("fgs".into(), Value::Array(fgs));
    cells.insert("bgs".into(), Value::Array(bgs));
    cells.insert("flags".into(), Value::Array(flags));
    obj.insert("cells".into(), Value::Object(cells));
    obj.insert("links".into(), Value::Array(encode_links(&frame.links)));

    CachedTerminalFrame {
        revision: frame.revision,
        value: Value::Object(obj),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rust_lib_rsterm::api::types::TerminalCellData;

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
        assert_eq!(cached.value["sessionId"], "s1");
        let cells = cached.value["cells"].as_object().unwrap();
        assert_eq!(cells["codes"], serde_json::json!([65, 66]));
        assert_eq!(
            cells["fgs"],
            serde_json::json!([0xFF112233u32, 0xFF778899u32])
        );
        assert_eq!(cells["flags"], serde_json::json!([1, 2]));
        assert_eq!(cached.value["links"][0]["url"], "https://example.com");
    }
}

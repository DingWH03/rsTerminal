//! JSON-RPC dispatch for the Flutter web bridge.
//!
//! Every browser-facing operation maps onto an existing [`Engine`](rust_lib_rsterm::api::engine::Engine)
//! method so native and web clients share the same business logic. Parameter
//! helpers keep the JSON boundary permissive about numeric/string encodings.

use std::collections::HashSet;
use std::time::{Duration, Instant};

use rust_lib_rsterm::api::types::*;
use serde::Serialize;
use serde::de::DeserializeOwned;
use serde_json::{Value, json};

use crate::state::{
    ServerContext, WaitKey, lock_cache, refresh_cache, refresh_frame_cache,
    update_cached_terminal_frame, wait_for_change,
};

fn p_str(params: &Value, name: &str) -> Result<String, String> {
    params
        .get(name)
        .and_then(Value::as_str)
        .map(ToString::to_string)
        .ok_or_else(|| format!("missing string parameter: {name}"))
}

fn p_opt_str(params: &Value, name: &str) -> Option<String> {
    params
        .get(name)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
}

fn p_bool(params: &Value, name: &str, default: bool) -> bool {
    params.get(name).and_then(Value::as_bool).unwrap_or(default)
}

fn p_u32(params: &Value, name: &str) -> Result<u32, String> {
    let value = p_u64(params, name)?;
    u32::try_from(value).map_err(|_| format!("number parameter out of range: {name}"))
}

pub(crate) fn parse_wait_ms(params: &Value) -> Result<u64, String> {
    p_u64(params, "waitMs")
}

fn p_u64(params: &Value, name: &str) -> Result<u64, String> {
    match params.get(name) {
        Some(Value::Number(n)) => n
            .as_u64()
            .ok_or_else(|| format!("invalid non-negative integer parameter: {name}")),
        Some(Value::String(s)) => s
            .parse::<u64>()
            .map_err(|_| format!("invalid non-negative integer parameter: {name}")),
        Some(Value::Null) | None => Ok(0),
        _ => Err(format!("invalid non-negative integer parameter: {name}")),
    }
}

fn p_required_positive_u64(params: &Value, name: &str) -> Result<u64, String> {
    let Some(raw) = params.get(name) else {
        return Err(format!("missing positive integer parameter: {name}"));
    };
    let parsed = match raw {
        Value::Number(n) => n
            .as_u64()
            .ok_or_else(|| format!("invalid positive integer parameter: {name}"))?,
        Value::String(s) => s
            .parse::<u64>()
            .map_err(|_| format!("invalid positive integer parameter: {name}"))?,
        _ => return Err(format!("invalid positive integer parameter: {name}")),
    };
    if parsed == 0 {
        return Err(format!("positive integer parameter required: {name}"));
    }
    Ok(parsed)
}

fn p_i32(params: &Value, name: &str) -> i32 {
    params
        .get(name)
        .and_then(Value::as_i64)
        .unwrap_or(0)
        .clamp(i32::MIN as i64, i32::MAX as i64) as i32
}

fn p_vec_str(params: &Value, name: &str) -> Vec<String> {
    params
        .get(name)
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(ToString::to_string))
                .collect()
        })
        .unwrap_or_default()
}

fn p_bytes(params: &Value, name: &str) -> Vec<u8> {
    params
        .get(name)
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_u64().map(|n| n.min(255) as u8))
                .collect()
        })
        .unwrap_or_default()
}

fn p_json<T: DeserializeOwned>(params: &Value, name: &str) -> Result<T, String> {
    let value = params
        .get(name)
        .cloned()
        .ok_or_else(|| format!("missing parameter: {name}"))?;
    serde_json::from_value(value).map_err(|e| format!("invalid parameter {name}: {e}"))
}

fn to_value<T: Serialize>(value: T) -> Result<Value, String> {
    serde_json::to_value(value).map_err(|e| format!("serialize error: {e}"))
}

pub(crate) enum RpcReply {
    Value(Value),
    WebPoll(Box<WebPollReply>),
}

/// Incremental `webPoll` payload. Terminal frames stay as shared raw JSON so
/// serving N clients clones only an `Arc` per changed session, never the
/// per-cell arrays, and serialization is not repeated.
#[derive(serde::Serialize)]
pub(crate) struct WebPollReply {
    #[serde(flatten)]
    delta: RuntimeDelta,
    frames: std::collections::BTreeMap<String, crate::wire::SharedRaw>,
    #[serde(rename = "terminalFiles")]
    terminal_files: std::collections::BTreeMap<String, crate::wire::SharedRaw>,
    #[serde(rename = "filesFrames")]
    files_frames: std::collections::BTreeMap<String, crate::wire::SharedRaw>,
    monitors: std::collections::BTreeMap<String, crate::wire::SharedRaw>,
}

pub(crate) fn dispatch_rpc(
    ctx: &ServerContext,
    method: &str,
    params: &Value,
) -> Result<RpcReply, String> {
    if method == "webPoll" {
        return web_poll(ctx, params).map(|reply| RpcReply::WebPoll(Box::new(reply)));
    }
    let engine = &ctx.engine;
    let result: Result<Value, String> = match method {
        "bootstrap" => to_value(engine.bootstrap()),
        "diagnosticsLogPath" => to_value(engine.diagnostics_log_path()),
        "diagnosticsLogTail" => to_value(
            engine.diagnostics_log_tail(
                p_u64(params, "maxLines")
                    .unwrap_or(160)
                    .min(u32::MAX as u64) as u32,
                p_u64(params, "maxBytes")
                    .unwrap_or(16384)
                    .min(u32::MAX as u64) as u32,
            ),
        ),
        "memoryDiagnostics" => {
            let mut data = engine.memory_diagnostics();
            let cache = lock_cache(&ctx.cache)?;
            cache.apply_memory_diagnostics(&mut data);
            drop(cache);
            to_value(data)
        }
        "savePrefs" => to_value(engine.save_prefs(p_json(params, "prefs")?)),
        "saveConnection" => to_value(engine.save_connection(p_json(params, "data")?)),
        "importSshConfig" => to_value(engine.import_ssh_config()),
        "setConnectionPassword" => to_value(
            engine.set_connection_password(p_str(params, "id")?, p_str(params, "password")?),
        ),
        "deleteConnection" => to_value(engine.delete_connection(p_str(params, "id")?)),
        "toggleConnectionFavorite" => {
            to_value(engine.toggle_connection_favorite(p_str(params, "id")?))
        }
        "readTerminalTheme" => to_value(engine.read_terminal_theme(p_str(params, "path")?)),
        "importTerminalFont" => to_value(engine.import_terminal_font(p_str(params, "path")?)),
        "saveProfile" => to_value(engine.save_profile(p_json(params, "data")?)),
        "deleteProfile" => to_value(engine.delete_profile(p_str(params, "id")?)),
        "setDefaultProfile" => to_value(engine.set_default_profile(p_str(params, "id")?)),
        "saveUser" => to_value(engine.save_user(p_json(params, "data")?)),
        "setUserPassword" => {
            to_value(engine.set_user_password(p_str(params, "id")?, p_str(params, "password")?))
        }
        "deleteUser" => to_value(engine.delete_user(p_str(params, "id")?)),
        "enableDatabaseEncryption" => {
            to_value(engine.enable_database_encryption(p_str(params, "password")?))
        }
        "changeDatabasePassword" => to_value(engine.change_database_password(
            p_str(params, "currentPassword")?,
            p_str(params, "newPassword")?,
        )),
        "disableDatabaseEncryption" => {
            to_value(engine.disable_database_encryption(p_str(params, "password")?))
        }
        "generateSshKey" => to_value(engine.generate_ssh_key(
            p_str(params, "name")?,
            p_str(params, "algorithm")?,
            p_opt_str(params, "passphrase"),
            p_bool(params, "savePassphrase", false),
        )),
        "importSshKey" => to_value(engine.import_ssh_key(
            p_str(params, "name")?,
            p_str(params, "path")?,
            p_opt_str(params, "passphrase"),
            p_bool(params, "savePassphrase", false),
        )),
        "unlockSshKey" => to_value(engine.unlock_ssh_key(
            p_str(params, "id")?,
            p_str(params, "passphrase")?,
            p_bool(params, "save", false),
        )),
        "clearSshKeyPassphrase" => to_value(engine.clear_ssh_key_passphrase(p_str(params, "id")?)),
        "listSystemSshKeys" => to_value(engine.list_system_ssh_keys()),
        "renameSshKey" => {
            to_value(engine.rename_ssh_key(p_str(params, "id")?, p_str(params, "name")?))
        }
        "deleteSshKey" => to_value(engine.delete_ssh_key(p_str(params, "id")?)),
        "exportSshKey" => to_value(engine.export_ssh_key(
            p_str(params, "id")?,
            p_str(params, "path")?,
            p_bool(params, "overwrite", false),
        )),
        "exportSshKeyToSystem" => to_value(engine.export_ssh_key_to_system(
            p_str(params, "id")?,
            p_str(params, "filename")?,
            p_bool(params, "overwrite", false),
        )),
        "saveCommand" => to_value(engine.save_command(p_json::<CommandData>(params, "data")?)),
        "deleteCommand" => to_value(engine.delete_command(p_str(params, "id")?)),
        "connect" => to_value(engine.connect(p_str(params, "connectionId")?)),
        "connectTemporary" => {
            to_value(engine.connect_temporary(p_json::<ConnectionData>(params, "data")?))
        }
        "resolveHostKeyPrompt" => to_value(
            engine.resolve_host_key_prompt(p_str(params, "id")?, p_bool(params, "accept", false)),
        ),
        "openLocalTerminal" => to_value(
            engine.open_local_terminal(p_opt_str(params, "shell"), p_opt_str(params, "workingDir")),
        ),
        "sessions" => to_value(engine.sessions()),
        "focusSession" => {
            engine.focus_session(p_str(params, "id")?);
            Ok(json!(null))
        }
        "reorderSession" => {
            to_value(engine.reorder_session(p_str(params, "id")?, p_u32(params, "index")?))
        }
        "focusedSessionId" => to_value(engine.focused_session_id()),
        "closeSession" => to_value(engine.close_session(p_str(params, "id")?)),
        "duplicateSession" => to_value(engine.duplicate_session(p_str(params, "id")?)),
        "tick" => to_value(engine.tick()),
        "terminalFrame" => to_value(engine.terminal_frame(p_str(params, "id")?)),
        "terminalImage" => to_value(
            engine
                .terminal_image(p_str(params, "id")?, p_u32(params, "imageId")?)
                .map(|bytes| crate::wire::encode_base64(&bytes)),
        ),
        "terminalFilesRevision" => to_value(engine.terminal_files_revision(p_str(params, "id")?)),
        "sendBytes" => {
            engine.send_bytes(p_str(params, "id")?, p_bytes(params, "bytes"));
            Ok(json!(null))
        }
        "sendText" => {
            engine.send_text(p_str(params, "id")?, p_str(params, "text")?);
            Ok(json!(null))
        }
        "paste" => {
            engine.paste(p_str(params, "id")?, p_str(params, "text")?);
            Ok(json!(null))
        }
        "resize" => {
            let rows = p_u32(params, "rows")?;
            let cols = p_u32(params, "cols")?;
            if !(1..=1000).contains(&rows) || !(1..=1000).contains(&cols) {
                return Err("terminal size must be between 1 and 1000".into());
            }
            engine.resize(p_str(params, "id")?, rows, cols);
            Ok(json!(null))
        }
        "scroll" => to_value(engine.scroll(p_str(params, "id")?, p_u32(params, "offset")?)),
        "switchPort" => {
            engine.switch_port(p_str(params, "id")?, p_u32(params, "port")?);
            Ok(json!(null))
        }
        "terminalSearch" => to_value(engine.terminal_search(
            p_str(params, "id")?,
            p_str(params, "query")?,
            p_bool(params, "caseSensitive", false),
            p_bool(params, "regex", false),
        )),
        "setTerminalCellPixels" => {
            engine.set_terminal_cell_pixels(
                p_str(params, "id")?,
                p_u32(params, "width")?,
                p_u32(params, "height")?,
            );
            Ok(json!(null))
        }
        "selectionText" => to_value(engine.selection_text(
            p_str(params, "id")?,
            p_u32(params, "startLine")?,
            p_u32(params, "startCol")?,
            p_u32(params, "endLine")?,
            p_u32(params, "endCol")?,
            p_bool(params, "rectangular", false),
        )),
        "sendMouse" => {
            engine.send_mouse(
                p_str(params, "id")?,
                p_u32(params, "button")?,
                p_u32(params, "col")?,
                p_u32(params, "row")?,
                p_bool(params, "release", false),
                p_bool(params, "motion", false),
                p_u32(params, "pixelX").unwrap_or(0),
                p_u32(params, "pixelY").unwrap_or(0),
            );
            Ok(json!(null))
        }
        "sendWheel" => {
            engine.send_wheel(p_str(params, "id")?, p_i32(params, "delta"));
            Ok(json!(null))
        }
        "editorSnapshot" => to_value(engine.editor_snapshot()),
        "beginTerminalFileOpen" => to_value(engine.begin_terminal_file_open(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_str(params, "openMode")?,
        )),
        "beginFilesOpen" => to_value(engine.begin_files_open(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_str(params, "openMode")?,
        )),
        "takeFileOpenResult" => to_value(engine.take_file_open_result(
            p_str(params, "jobId")?,
            p_bool(params, "includeContent", true),
        )),
        "cancelFileOpen" => to_value(engine.cancel_file_open(p_str(params, "jobId")?)),
        "muteTextEditMonitor" => to_value(
            engine.mute_text_edit_monitor(p_str(params, "sessionId")?, p_str(params, "editId")?),
        ),
        "terminalFiles" => to_value(engine.terminal_files(p_str(params, "id")?)),
        "terminalFilesOpen" => to_value(engine.terminal_files_open(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_bool(params, "withChooser", false),
        )),
        "terminalFilesEnter" => {
            to_value(engine.terminal_files_enter(p_str(params, "id")?, p_str(params, "name")?))
        }
        "terminalFilesUp" => to_value(engine.terminal_files_up(p_str(params, "id")?)),
        "terminalFilesNavigate" => {
            to_value(engine.terminal_files_navigate(p_str(params, "id")?, p_str(params, "path")?))
        }
        "terminalFilesRename" => to_value(engine.terminal_files_rename(
            p_str(params, "id")?,
            p_str(params, "oldName")?,
            p_str(params, "newName")?,
        )),
        "terminalFilesDelete" => {
            to_value(engine.terminal_files_delete(p_str(params, "id")?, p_vec_str(params, "names")))
        }
        "terminalFilesInfo" => {
            to_value(engine.terminal_files_info(p_str(params, "id")?, p_str(params, "name")?))
        }
        "terminalFilesSetPermissions" => to_value(engine.terminal_files_set_permissions(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_u32(params, "mode")?,
        )),
        "terminalFilesDirSize" => {
            to_value(engine.terminal_files_dir_size(p_str(params, "id")?, p_str(params, "name")?))
        }
        "terminalFilesPrepareDrag" => to_value(
            engine.terminal_files_prepare_drag(p_str(params, "id")?, p_vec_str(params, "names")),
        ),
        "terminalFilesImportExternal" => to_value(engine.terminal_files_import_external(
            p_str(params, "id")?,
            p_str(params, "destDir")?,
            p_vec_str(params, "paths"),
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "terminalFilesMoveCopy" => to_value(engine.terminal_files_move_copy(
            p_str(params, "id")?,
            p_vec_str(params, "names"),
            p_str(params, "destDir")?,
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "terminalFilesSetOwner" => to_value(engine.terminal_files_set_owner(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_str(params, "owner")?,
            p_str(params, "group")?,
        )),
        "openFileManager" => to_value(engine.open_file_manager(
            p_opt_str(params, "connectionId"),
            p_opt_str(params, "initialPath"),
        )),
        "filesFrame" => to_value(engine.files_frame(p_str(params, "id")?)),
        "filesRevision" => to_value(engine.files_revision(p_str(params, "id")?)),
        "filesTransfer" => to_value(engine.files_transfer(p_str(params, "id")?)),
        "filesNavigate" => to_value(engine.files_navigate(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "path")?,
        )),
        "filesRefresh" => to_value(engine.files_refresh(p_str(params, "id")?)),
        "filesAutocomplete" => to_value(engine.files_autocomplete(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "input")?,
        )),
        "filesSearch" => to_value(engine.files_search(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "query")?,
            p_bool(params, "regex", false),
            p_bool(params, "caseSensitive", false),
            p_bool(params, "showHidden", false),
            p_bool(params, "recursive", true),
        )),
        "filesSearchCancel" => to_value(engine.files_search_cancel(p_str(params, "id")?)),
        "filesListChildren" => to_value(engine.files_list_children(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "path")?,
        )),
        "filesPreviewChildren" => to_value(engine.files_preview_children(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_vec_str(params, "paths"),
            p_u32(params, "limit").unwrap_or(4),
        )),
        "filesCheckConflicts" => to_value(engine.files_check_conflicts(
            p_str(params, "id")?,
            p_str(params, "targetPane")?,
            p_str(params, "destDir")?,
            p_vec_str(params, "names"),
        )),
        "filesCheckClipboardConflicts" => to_value(engine.files_check_clipboard_conflicts(
            p_str(params, "id")?,
            p_str(params, "targetPane")?,
            p_str(params, "destDir")?,
        )),
        "filesImportExternal" => to_value(engine.files_import_external(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "destDir")?,
            p_vec_str(params, "paths"),
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "filesPrepareDrag" => to_value(engine.files_prepare_drag(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_vec_str(params, "names"),
        )),
        "filesDragStreamRead" => to_value(
            engine.files_drag_stream_read(p_str(params, "streamId")?, p_u32(params, "maxBytes")?),
        ),
        "filesDragStreamClose" => {
            engine.files_drag_stream_close(p_str(params, "streamId")?);
            Ok(json!(null))
        }
        "filesSetOptions" => to_value(engine.files_set_options(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "sortKey")?,
            p_bool(params, "sortAsc", true),
            p_bool(params, "showHidden", false),
            p_str(params, "filter")?,
        )),
        "filesCreateDir" => to_value(engine.files_create_dir(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
        )),
        "filesRename" => to_value(engine.files_rename(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "oldName")?,
            p_str(params, "newName")?,
        )),
        "filesDelete" => to_value(engine.files_delete(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_vec_str(params, "names"),
        )),
        "filesSetClipboard" => to_value(engine.files_set_clipboard(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_vec_str(params, "names"),
            p_bool(params, "cut", false),
        )),
        "filesPaste" => to_value(engine.files_paste(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "conflict")?,
        )),
        "filesPasteInto" => to_value(engine.files_paste_into(
            p_str(params, "id")?,
            p_str(params, "sourcePane")?,
            p_vec_str(params, "names"),
            p_str(params, "targetPane")?,
            p_str(params, "destDir")?,
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "filesInfo" => to_value(engine.files_info(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
        )),
        "filesDirSize" => to_value(engine.files_dir_size(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
        )),
        "filesSetPermissions" => to_value(engine.files_set_permissions(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_u32(params, "mode")?,
        )),
        "filesSetOwner" => to_value(engine.files_set_owner(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_str(params, "owner")?,
            p_str(params, "group")?,
        )),
        "filesOpen" => to_value(engine.files_open(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_bool(params, "withChooser", false),
        )),
        "filesSaveText" => to_value(engine.files_save_text(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_str(params, "content")?,
            p_u64(params, "expectedSize")?,
            p_str(params, "expectedModified")?,
            p_bool(params, "force", false),
        )),
        "filesPollExternal" => to_value(engine.files_poll_external(p_str(params, "id")?)),
        "filesCommitExternal" => to_value(engine.files_commit_external(
            p_str(params, "id")?,
            p_str(params, "openId")?,
            p_bool(params, "force", false),
        )),
        "filesTextPage" => to_value(engine.files_text_page(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u32(params, "pageIndex")?,
        )),
        "filesTextApplyEdit" => to_value(engine.files_text_apply_edit(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u32(params, "pageIndex")?,
            p_u32(params, "start")?,
            p_u32(params, "end")?,
            p_str(params, "replacement")?,
            p_required_positive_u64(params, "expectedRevision")?,
        )),
        "filesTextApplyEdits" => {
            let edits: Vec<TextEditOperationData> = p_json(params, "edits")?;
            if edits.is_empty() {
                return Err("edits must not be empty".into());
            }
            to_value(engine.files_text_apply_edits(
                p_str(params, "id")?,
                p_str(params, "editId")?,
                p_u32(params, "pageIndex")?,
                edits,
                p_required_positive_u64(params, "expectedRevision")?,
            ))
        }
        "filesTextSearchHighlights" => to_value(engine.files_text_search_highlights(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u32(params, "pageIndex")?,
            p_str(params, "query")?,
            p_bool(params, "caseSensitive", false),
            p_bool(params, "wholeWord", false),
            p_bool(params, "useRegex", false),
            p_u32(params, "rangeStart")?,
            p_u32(params, "rangeEnd")?,
            p_u32(params, "limit").unwrap_or(4000),
        )),
        "filesTextSave" => to_value(engine.files_text_save(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u64(params, "expectedSize")?,
            p_str(params, "expectedModified")?,
            p_bool(params, "force", false),
        )),
        "filesTextLayout" => {
            to_value(engine.files_text_layout(p_str(params, "id")?, p_str(params, "editId")?))
        }
        "filesTextHighlight" => to_value(engine.files_text_highlight(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u32(params, "pageIndex")?,
            p_u32(params, "rangeStart")?,
            p_u32(params, "rangeEnd")?,
        )),
        "filesTextClose" => {
            to_value(engine.files_text_close(p_str(params, "id")?, p_str(params, "editId")?))
        }
        "filesTextSearch" => to_value(engine.files_text_search(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_str(params, "query")?,
            p_bool(params, "caseSensitive", false),
            p_bool(params, "wholeWord", false),
            p_bool(params, "useRegex", false),
            p_bool(params, "allPages", false),
            p_u32(params, "pageIndex")?,
            p_u32(params, "offset")?,
            p_u32(params, "limit")?,
        )),
        "filesTextReload" => {
            to_value(engine.files_text_reload(p_str(params, "id")?, p_str(params, "editId")?))
        }
        "filesTransferCancel" => to_value(engine.files_transfer_cancel(p_str(params, "id")?)),
        "filesTransferClear" => to_value(engine.files_transfer_clear(p_str(params, "id")?)),
        "filesTransferRetry" => to_value(engine.files_transfer_retry(p_str(params, "id")?)),
        "monitor" => to_value(engine.monitor(p_str(params, "id")?)),
        "monitorRevision" => to_value(engine.monitor_revision(p_str(params, "id")?)),
        "serialPorts" => to_value(engine.serial_ports()),
        "scanBle" => to_value(engine.scan_ble()),
        "logMessage" => {
            let level = p_str(params, "level").unwrap_or_else(|_| "info".into());
            let target = p_opt_str(params, "target").unwrap_or_else(|| "rsterm::ui".into());
            let message = p_str(params, "message")?;
            let level =
                rsterm_logging::LogLevel::parse(&level).unwrap_or(rsterm_logging::LogLevel::Info);
            rsterm_logging::log_with_level(level, &target, &message);
            Ok(json!(null))
        }
        _ => return Err(format!("unknown method: {method}")),
    };
    let result = result?;
    if matches!(
        method,
        "focusSession"
            | "reorderSession"
            | "openLocalTerminal"
            | "connect"
            | "connectTemporary"
            | "closeSession"
            | "duplicateSession"
            | "openFileManager"
            | "filesNavigate"
            | "filesRefresh"
            | "savePrefs"
            | "saveProfile"
            | "deleteProfile"
            | "setDefaultProfile"
    ) {
        refresh_cache(&ctx.engine, &ctx.cache, &ctx.poll_wake, &ctx.update_lock)?;
    } else if matches!(method, "scroll" | "resize" | "switchPort") {
        refresh_frame_cache(&ctx.engine, &ctx.cache, &ctx.poll_wake, &ctx.update_lock)?;
    }
    Ok(RpcReply::Value(result))
}

struct PollOutcome {
    value: WebPollReply,
    changed: bool,
    wait_key: WaitKey,
}

/// Return an incremental runtime delta for one browser client cursor.
///
/// When `waitMs` is provided, keep the HTTP request open (long poll) until
/// something visible for this cursor changes or the timeout expires.
pub(crate) fn web_poll(ctx: &ServerContext, params: &Value) -> Result<WebPollReply, String> {
    let wait_ms = parse_wait_ms(params)?.min(ctx.max_poll_wait_ms);
    if wait_ms == 0 {
        return web_poll_once(ctx, params).map(|outcome| outcome.value);
    }
    let deadline = Instant::now() + Duration::from_millis(wait_ms);
    loop {
        let outcome = web_poll_once(ctx, params)?;
        if outcome.changed {
            return Ok(outcome.value);
        }
        let now = Instant::now();
        if now >= deadline {
            return Ok(outcome.value);
        }
        let remaining = deadline.saturating_duration_since(now);
        if !wait_for_change(&ctx.cache, &ctx.poll_wake, outcome.wait_key, remaining)? {
            return Ok(outcome.value);
        }
    }
}

const MAX_WEB_CLIENT_ID_BYTES: usize = 256;
const MAX_WEB_CLIENTS: usize = 4096;

fn web_poll_once(ctx: &ServerContext, params: &Value) -> Result<PollOutcome, String> {
    let client_id = p_opt_str(params, "clientId").unwrap_or_else(|| "default".into());
    if client_id.len() > MAX_WEB_CLIENT_ID_BYTES {
        return Err("clientId too long".into());
    }
    let editor_only = p_bool(params, "editorOnly", false);
    // Read open jobs from the engine directly. Mirroring them through the
    // background tick cache can resurrect a job just after takeFileOpenResult.
    let file_open_jobs = ctx.engine.open_jobs();
    let open_jobs_signature = if file_open_jobs.is_empty() {
        "[]".to_string()
    } else {
        serde_json::to_string(&file_open_jobs).map_err(|e| e.to_string())?
    };
    let host_key_prompts = ctx.engine.host_key_prompts();
    let mut cache = lock_cache(&ctx.cache)?;
    let existing = cache.clients.contains_key(&client_id);
    let mut cursor = cache.clients.remove(&client_id).unwrap_or_default();
    if !existing
        && cache.clients.len() >= MAX_WEB_CLIENTS
        && let Some(oldest) = cache
            .clients
            .iter()
            .min_by_key(|(_, cursor)| cursor.last_seen)
            .map(|(id, _)| id.clone())
    {
        cache.clients.remove(&oldest);
    }
    let was_initialized = cursor.initialized;
    let current_ids: HashSet<String> = cache.sessions.iter().map(|s| s.id.clone()).collect();
    let session_changed = !cursor.initialized || cursor.session_version != cache.session_version;
    let mut closed_ids: Vec<String> = cursor
        .known_sessions
        .difference(&current_ids)
        .cloned()
        .collect();
    closed_ids.sort();
    let mut changed_ids = Vec::new();
    let mut frame_values = std::collections::BTreeMap::new();
    let mut terminal_files_values: std::collections::BTreeMap<String, crate::wire::SharedRaw> =
        std::collections::BTreeMap::new();
    let mut files_frame_values: std::collections::BTreeMap<String, crate::wire::SharedRaw> =
        std::collections::BTreeMap::new();
    let mut monitor_values: std::collections::BTreeMap<String, crate::wire::SharedRaw> =
        std::collections::BTreeMap::new();
    // The standalone /editor tab only needs text-edit events and docs; skip
    // terminal frames and file-manager monitors to save bandwidth on web.
    if !editor_only {
        let terminal_session_ids: Vec<String> = cache
            .sessions
            .iter()
            .filter(|s| s.kind == "terminal")
            .map(|s| s.id.clone())
            .collect();
        for session_id in &terminal_session_ids {
            // If a previously known frame was evicted by the byte budget, load
            // it on demand only for a client that has not seen that revision.
            let known_revision = cache.frame_revisions.get(session_id).copied();
            let client_missing_frame = known_revision.is_some_and(|revision| {
                cursor.frame_revs.get(session_id).copied() != Some(revision)
            });
            if client_missing_frame
                && !cache.frames.contains_key(session_id)
                && let Some(frame) = rust_lib_rsterm::server_support::terminal_frame_if_changed(
                    &ctx.engine,
                    session_id,
                    None,
                )
            {
                update_cached_terminal_frame(&mut cache, &frame);
            }
            // Touch before reading so the currently polled frames are the most
            // recent candidates when the byte cache needs to evict old ones.
            cache.touch_frame(session_id);
            let Some(frame) = cache.frames.get(session_id) else {
                continue;
            };
            let previous = cursor.frame_revs.get(session_id).copied();
            if previous != Some(frame.revision) {
                cursor.frame_revs.insert(session_id.clone(), frame.revision);
                changed_ids.push(session_id.clone());
                frame_values.insert(
                    session_id.clone(),
                    crate::wire::SharedRaw(std::sync::Arc::clone(&frame.value)),
                );
            }
        }
        let terminal_ids: HashSet<String> = cache
            .sessions
            .iter()
            .filter(|s| s.kind == "terminal")
            .map(|s| s.id.clone())
            .collect();
        cursor.frame_revs.retain(|id, _| terminal_ids.contains(id));
        for (id, (revision, value)) in &cache.terminal_files {
            if cursor.terminal_file_revs.get(id) != Some(revision) {
                cursor.terminal_file_revs.insert(id.clone(), *revision);
                terminal_files_values.insert(
                    id.clone(),
                    crate::wire::SharedRaw(std::sync::Arc::clone(value)),
                );
            }
        }
        cursor
            .terminal_file_revs
            .retain(|id, _| terminal_ids.contains(id));
        for (id, (revision, value)) in &cache.files_frames {
            if cursor.files_revs.get(id) != Some(revision) {
                cursor.files_revs.insert(id.clone(), *revision);
                files_frame_values.insert(
                    id.clone(),
                    crate::wire::SharedRaw(std::sync::Arc::clone(value)),
                );
            }
        }
        let files_ids: HashSet<String> = cache
            .sessions
            .iter()
            .filter(|s| s.kind == "files")
            .map(|s| s.id.clone())
            .collect();
        cursor.files_revs.retain(|id, _| files_ids.contains(id));
        for (id, (revision, value)) in &cache.monitors {
            if cursor.monitor_revs.get(id) != Some(revision) {
                cursor.monitor_revs.insert(id.clone(), *revision);
                monitor_values.insert(
                    id.clone(),
                    crate::wire::SharedRaw(std::sync::Arc::clone(value)),
                );
            }
        }
        cursor.monitor_revs.retain(|id, _| current_ids.contains(id));
    }
    if !cursor.initialized {
        cursor.event_seq = cache.next_event_seq;
    }
    let open_jobs_changed = cursor.open_jobs_signature != open_jobs_signature;
    cursor.open_jobs_signature = open_jobs_signature;
    let focused_changed = cursor.focused != cache.focused;
    let focused_session_id = if !was_initialized || focused_changed {
        cache.focused.clone()
    } else {
        None
    };
    cursor.focused = cache.focused.clone();
    let events: Vec<TextEditEventData> = cache
        .text_events
        .iter()
        .filter(|(seq, _)| *seq > cursor.event_seq)
        .map(|(_, event)| event.clone())
        .collect();
    if let Some((last, _)) = cache.text_events.last() {
        cursor.event_seq = *last;
    }
    let new_host_prompt = host_key_prompts
        .iter()
        .any(|prompt| !cursor.host_key_prompt_ids.contains(&prompt.id));
    cursor.host_key_prompt_ids = host_key_prompts
        .iter()
        .map(|prompt| prompt.id.clone())
        .collect();
    let changed = !was_initialized
        || session_changed
        || !closed_ids.is_empty()
        || !changed_ids.is_empty()
        || !frame_values.is_empty()
        || !terminal_files_values.is_empty()
        || !files_frame_values.is_empty()
        || !monitor_values.is_empty()
        || !events.is_empty()
        || open_jobs_changed
        || focused_changed
        || new_host_prompt;
    let sessions_changed = session_changed;
    let delta = RuntimeDelta {
        sessions: if sessions_changed {
            cache.sessions.clone()
        } else {
            Vec::new()
        },
        sessions_changed,
        closed_ids,
        changed_ids,
        has_transfers: cache.has_transfers,
        command_completions: Vec::new(),
        file_open_jobs,
        text_edit_events: events,
        host_key_prompts,
        focused_session_id,
    };
    let result = WebPollReply {
        delta,
        frames: frame_values,
        terminal_files: terminal_files_values,
        files_frames: files_frame_values,
        monitors: monitor_values,
    };
    cursor.initialized = true;
    cursor.session_version = cache.session_version;
    cursor.known_sessions = current_ids;
    cursor.last_seen = Some(Instant::now());
    cache.clients.insert(client_id, cursor);
    let wait_key = cache.wait_key(editor_only);
    Ok(PollOutcome {
        value: result,
        changed,
        wait_key,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parameter_helpers_validate_integer_shapes() {
        let params = json!({
            "text": "hello",
            "number": "42",
            "float": 7.9,
            "negative": -1,
            "overflow": 4_294_967_296u64,
            "flag": true,
            "list": ["a", "b", 3],
            "bytes": [1, 255, 300],
            "payload": {"ok": true}
        });
        assert_eq!(p_str(&params, "text").unwrap(), "hello");
        assert_eq!(p_opt_str(&params, "missing"), None);
        assert_eq!(p_u64(&params, "number").unwrap(), 42);
        assert_eq!(p_u32(&params, "number").unwrap(), 42);
        assert!(p_u64(&params, "float").is_err());
        assert!(p_u64(&params, "negative").is_err());
        assert!(p_u32(&params, "overflow").is_err());
        assert!(p_bool(&params, "flag", false));
        assert_eq!(p_vec_str(&params, "list"), vec!["a", "b"]);
        assert_eq!(p_bytes(&params, "bytes"), vec![1, 255, 255]);
        let value: Value = p_json(&params, "payload").unwrap();
        assert_eq!(value["ok"], json!(true));
        assert!(p_str(&params, "missing").is_err());
        assert_eq!(parse_wait_ms(&json!({"waitMs": "25000"})).unwrap(), 25_000);
        assert!(parse_wait_ms(&json!({"waitMs": 25.5})).is_err());
        assert_eq!(
            p_required_positive_u64(&json!({"rev": "7"}), "rev").unwrap(),
            7
        );
        assert!(p_required_positive_u64(&json!({}), "rev").is_err());
        assert!(p_required_positive_u64(&json!({"rev": 0}), "rev").is_err());
        assert!(p_required_positive_u64(&json!({"rev": -1}), "rev").is_err());
        assert!(p_required_positive_u64(&json!({"rev": 1.5}), "rev").is_err());
        let ops: Vec<TextEditOperationData> = p_json(
            &json!({"edits": [{"start": 0, "end": 0, "replacement": "x"}]}),
            "edits",
        )
        .unwrap();
        assert_eq!(ops.len(), 1);
        assert!(
            p_json::<Vec<TextEditOperationData>>(&json!({"edits": [{"start": "bad"}]}), "edits")
                .is_err()
        );
    }
}

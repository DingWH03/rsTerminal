//! On-demand drag-out file streams for Windows virtual files.

use super::*;

use std::sync::atomic::{AtomicBool, Ordering};

use rsterm_fs::sftp::SftpClient;

const MAX_DRAG_STREAM_CHUNK: u32 = 1024 * 1024;

pub(super) struct DragStreamEntry {
    pub(super) session_id: String,
    pub(super) client: Arc<SftpClient>,
    pub(super) remote_path: String,
    pub(super) offset: u64,
    pub(super) size: u64,
    opened: bool,
}

pub(super) struct DragStreamHandle {
    entry: Mutex<DragStreamEntry>,
    /// Serializes chunk reads without holding the entry state lock during the
    /// blocking SFTP round trip, so session cleanup stays responsive.
    read_guard: Mutex<()>,
}

pub(super) type DragStreamStore = Arc<Mutex<HashMap<String, Arc<DragStreamHandle>>>>;

static DIRECT_FILE_DRAG_ENABLED: AtomicBool = AtomicBool::new(true);

/// Direct virtual-file drag-out is currently enabled on Windows desktop only.
pub(super) fn direct_drag_streams_supported() -> bool {
    cfg!(windows) && DIRECT_FILE_DRAG_ENABLED.load(Ordering::Relaxed)
}

pub(super) fn set_direct_file_drag_enabled(enabled: bool) {
    DIRECT_FILE_DRAG_ENABLED.store(enabled, Ordering::Relaxed);
}

impl Engine {
    pub(super) fn register_drag_stream(
        &self,
        session_id: &str,
        client: Arc<SftpClient>,
        remote_path: String,
        name: String,
        size: u64,
    ) -> Option<FileDragStreamData> {
        let stream_id = uuid::Uuid::new_v4().to_string();
        let entry = Arc::new(DragStreamHandle {
            entry: Mutex::new(DragStreamEntry {
                session_id: session_id.to_string(),
                client,
                remote_path,
                offset: 0,
                size,
                opened: false,
            }),
            read_guard: Mutex::new(()),
        });
        let mut streams = self.drag_streams.lock_recover();
        if streams.len() >= 1024 {
            return None;
        }
        streams.insert(stream_id.clone(), entry);
        Some(FileDragStreamData {
            stream_id,
            name,
            size,
        })
    }

    #[flutter_rust_bridge::frb(ignore)]
    pub fn files_drag_stream_read(&self, stream_id: String, max_bytes: u32) -> FileDragChunkData {
        let Some(handle) = self.drag_streams.lock_recover().get(&stream_id).cloned() else {
            return FileDragChunkData {
                error: Some("drag stream not found".into()),
                done: true,
                ..Default::default()
            };
        };
        // Serialize reads on one virtual-file stream. A second concurrent read
        // must not fetch from the same offset and duplicate bytes.
        let _read_guard = handle.read_guard.lock_recover();
        let (client, remote_path, offset, size, opened) = {
            let state = handle.entry.lock_recover();
            if state.offset >= state.size {
                return FileDragChunkData {
                    done: true,
                    ..Default::default()
                };
            }
            (
                Arc::clone(&state.client),
                state.remote_path.clone(),
                state.offset,
                state.size,
                state.opened,
            )
        };
        if !opened {
            if let Err(error) = client.open_read_stream(&stream_id, &remote_path) {
                return FileDragChunkData {
                    data: Vec::new(),
                    done: true,
                    error: Some(error),
                };
            }
            if !self.drag_streams.lock_recover().contains_key(&stream_id) {
                client.close_read_stream(&stream_id);
                return FileDragChunkData {
                    data: Vec::new(),
                    done: true,
                    error: Some("drag stream closed".into()),
                };
            }
            handle.entry.lock_recover().opened = true;
        }
        let limit = max_bytes.clamp(1, MAX_DRAG_STREAM_CHUNK);
        let remaining = size.saturating_sub(offset).min(u64::from(limit));
        match client.read_stream(&stream_id, remaining) {
            Ok(data) => {
                let mut state = handle.entry.lock_recover();
                let read = data.len() as u64;
                state.offset = state.offset.saturating_add(read).min(state.size);
                let done = read < remaining || state.offset >= state.size;
                FileDragChunkData {
                    data,
                    done,
                    error: None,
                }
            }
            Err(error) => FileDragChunkData {
                data: Vec::new(),
                done: true,
                error: Some(error),
            },
        }
    }

    pub fn files_drag_stream_close(&self, stream_id: String) {
        let removed = self.drag_streams.lock_recover().remove(&stream_id);
        if let Some(handle) = removed {
            let client = Arc::clone(&handle.entry.lock_recover().client);
            client.close_read_stream(&stream_id);
        }
    }

    pub async fn files_drag_stream_read_offload(
        &self,
        stream_id: String,
        max_bytes: u32,
    ) -> FileDragChunkData {
        let engine = self.clone();
        super::offload(move || engine.files_drag_stream_read(stream_id, max_bytes)).await
    }

    pub(super) fn remove_drag_streams_for_session(&self, session_id: &str) {
        let removed = {
            let mut streams = self.drag_streams.lock_recover();
            let ids: Vec<String> = streams
                .iter()
                .filter(|(_, handle)| handle.entry.lock_recover().session_id == session_id)
                .map(|(id, _)| id.clone())
                .collect();
            ids.into_iter()
                .filter_map(|id| {
                    let handle = streams.remove(&id)?;
                    let client = Arc::clone(&handle.entry.lock_recover().client);
                    Some((id, client))
                })
                .collect::<Vec<_>>()
        };
        for (stream_id, client) in removed {
            client.close_read_stream(&stream_id);
        }
    }
}

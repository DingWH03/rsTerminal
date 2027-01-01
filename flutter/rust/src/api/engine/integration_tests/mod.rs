//! Engine component/integration tests.
//!
//! Unlike the process-wide `SHARED_STATE` used by production entry points, each
//! test creates an isolated config directory and `Persist`/`Engine` instance.
//! Tests therefore run in parallel without touching the real user config or
//! each other's database. See `docs/testing.md` for the case matrix and rules.

use super::*;

mod catalog;
mod concurrency;
mod diagnostics;
mod files;
mod lock;
mod perf;
mod terminal;

/// Unique temp directory removed automatically on drop.
struct TempDir(PathBuf);

impl TempDir {
    fn new(tag: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "rsterm-engine-{tag}-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&path).expect("create temp test directory");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Build an isolated engine backed by a real SQLite database in `config_dir`.
fn test_engine(config_dir: &Path) -> Engine {
    ensure_platform();
    let persist = Arc::new(Persist::open_in_dir(config_dir));
    assert!(
        persist.startup_error().is_none(),
        "unexpected persist startup error: {:?}",
        persist.startup_error()
    );
    let prefs = rsterm_data::prefs::Prefs::default();
    let profiles = persist.list_profiles();
    let connections = persist.list_connections();
    let commands = persist.list_commands();
    let users = persist.list_auth_users();
    let ssh_keys = persist.list_ssh_keys();
    Engine {
        input_routes: Arc::new(Mutex::new(HashMap::new())),
        drag_temp_dirs: Arc::new(Mutex::new(HashMap::new())),
        drag_streams: Arc::new(Mutex::new(HashMap::new())),
        tick_gate: Arc::new(Mutex::new(())),
        image_budget: rsterm_terminal::screen::ImageBudget::new(
            rsterm_terminal::screen::DEFAULT_GLOBAL_IMAGE_BYTES,
        ),
        scrollback_budget: rsterm_terminal::screen::ByteBudget::new(
            rsterm_terminal::screen::DEFAULT_GLOBAL_SCROLLBACK_BYTES,
        ),
        sessions: Arc::new(SessionRegistry::new()),
        catalog: Arc::new(Mutex::new(Arc::new(Catalog {
            persist,
            prefs,
            profiles,
            connections,
            commands,
            users,
            ssh_keys,
            persistence_gate: Arc::new(Mutex::new(())),
        }))),
        jobs: Arc::new(Mutex::new(JobStore::new())),
        monitors: Arc::new(Mutex::new(MonitorStore::new())),
        prompts: Arc::new(Mutex::new(PromptStore::new())),
        runtime: Arc::new(Mutex::new(RuntimeState {
            focused: None,
            sessions_dirty: false,
            command_finish_seen: HashMap::new(),
            session_info_cache: HashMap::new(),
            runtime_wake: Arc::new(crate::runtime_wake::RuntimeWake::default()),
        })),
    }
}

fn local_connection(id: &str, name: &str) -> ConnectionData {
    ConnectionData {
        id: id.to_string(),
        name: name.to_string(),
        conn_type: "local".to_string(),
        shell: Some("/bin/sh".to_string()),
        ..ConnectionData::default()
    }
}

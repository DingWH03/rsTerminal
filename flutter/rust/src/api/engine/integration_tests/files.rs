//! `ENGINE-FILES-*`: local file-manager operations moved outside the state lock.

use super::super::*;
use super::{TempDir, test_engine};

/// `ENGINE-FILES-01`: local create/rename/delete mutate the filesystem, reject
/// traversal names, bump the session revision, and `close_session` removes
/// external-open temp directories after releasing state.
#[test]
fn local_file_operations_update_filesystem_and_close_cleans_temp() {
    let dir = TempDir::new("files");
    let work = dir.path().join("work");
    std::fs::create_dir_all(&work).unwrap();
    std::fs::write(work.join("remove-me.txt"), "x").unwrap();

    let engine = test_engine(&dir.path().join("config"));
    let opened = engine.open_file_manager(None, Some(work.to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);
    let session_id = opened.id.expect("file manager session id");
    let revision_before = engine.files_revision(session_id.clone());

    // Operations target the right local pane and must update the real filesystem.
    let created = engine.files_create_dir(session_id.clone(), "right".into(), "newdir".into());
    assert!(created.ok, "{:?}", created.message);
    assert!(work.join("newdir").is_dir());

    let rejected = engine.files_create_dir(session_id.clone(), "right".into(), "../escape".into());
    assert!(!rejected.ok);
    assert!(!dir.path().join("escape").exists());

    let renamed = engine.files_rename(
        session_id.clone(),
        "right".into(),
        "newdir".into(),
        "renamed".into(),
    );
    assert!(renamed.ok, "{:?}", renamed.message);
    assert!(!work.join("newdir").exists());
    assert!(work.join("renamed").is_dir());

    let deleted = engine.files_delete(
        session_id.clone(),
        "right".into(),
        vec!["renamed".into(), "remove-me.txt".into()],
    );
    assert!(deleted.ok, "{:?}", deleted.message);
    assert!(!work.join("renamed").exists());
    assert!(!work.join("remove-me.txt").exists());
    assert!(engine.files_revision(session_id.clone()) > revision_before);

    // Attach an external-open temp directory and verify close_session removes
    // it after dropping the state lock.
    let external_temp = dir.path().join("external-open-temp");
    std::fs::create_dir_all(&external_temp).unwrap();
    std::fs::write(external_temp.join("copy.txt"), "temp").unwrap();
    {
        let mut st = engine.state.lock_recover();
        let fm = st
            .sessions
            .iter_mut()
            .find_map(|s| match s {
                SessionEntry::Files(f) if f.id == session_id => Some(f),
                _ => None,
            })
            .expect("file manager session");
        fm.external_opens.push(ExternalOpenState {
            id: "external-open".into(),
            pane: "right".into(),
            name: "copy.txt".into(),
            remote_path: String::new(),
            local_path: external_temp.join("copy.txt"),
            temp_dir: external_temp.clone(),
            remote: false,
            remote_size: 0,
            remote_modified: String::new(),
            local_baseline: None,
        });
    }

    let closed = engine.close_session(session_id.clone());
    assert!(closed.ok, "{:?}", closed.message);
    assert!(!external_temp.exists());
    assert!(engine.sessions().is_empty());
    let after_close = engine.files_create_dir(session_id, "right".into(), "late".into());
    assert!(!after_close.ok);
    assert!(
        after_close
            .message
            .unwrap_or_default()
            .contains("not found")
    );
}

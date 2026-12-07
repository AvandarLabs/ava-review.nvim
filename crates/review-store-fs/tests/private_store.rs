//! Viewer-owned state does not duplicate shared thread content or viewed state.

use review_core::fakes::github_thread;
use review_core::ports::{ReviewStore, StoreSnapshot};
use review_model::Origin;
use review_store_fs::FsStore;

#[test]
fn private_files_are_versioned_and_exclude_shared_content() {
    let root = tempfile::tempdir().unwrap();
    let store = FsStore::new_unbound();
    store.bind_review_dir(root.path()).unwrap();
    let mut snapshot = StoreSnapshot::default();
    let mut thread = github_thread("thr-abc", "src/a.rs");
    thread.origin = Origin::Local;
    "private copy must not retain this body".clone_into(&mut thread.messages[0].body);
    snapshot.local.threads.push(thread);
    snapshot.files.push(review_core::fakes::changed_file(
        "src/viewed.rs",
        review_model::ViewedState::Viewed,
    ));
    store.save(&snapshot).unwrap();
    let private = root.path().join(".ava-review");
    for name in [
        "session.json",
        "github.json",
        "files.json",
        "threads-meta.json",
        "ui.json",
    ] {
        let path = private.join(name);
        let bytes =
            std::fs::read(&path).unwrap_or_else(|error| panic!("{}: {error}", path.display()));
        let json: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(json["version"], 1, "{name}");
        assert!(
            !String::from_utf8_lossy(&bytes).contains("private copy must not retain this body")
        );
    }
    let stats: serde_json::Value =
        serde_json::from_slice(&std::fs::read(private.join("files.json")).unwrap()).unwrap();
    assert!(stats["files"]["src/viewed.rs"].get("viewed").is_none());
    assert!(!private.join("local.json").exists());
    assert!(!private.join("viewed.json").exists());
}

#[test]
fn retrying_a_queue_handoff_cannot_replay_operations_the_target_dropped() {
    let root = tempfile::tempdir().unwrap();
    let old_dir = root.path().join("old");
    let new_dir = root.path().join("new");
    let source = FsStore::new_unbound();
    source.bind_review_dir(&old_dir).unwrap();
    let mut snapshot = StoreSnapshot::default();
    snapshot
        .registry
        .queued_viewed
        .insert("src/a.rs".into(), true);
    source.save(&snapshot).unwrap();

    source.carry_forward_into(&new_dir, true).unwrap();
    let old_store = FsStore::new(old_dir.join(".ava-review"));
    assert!(old_store.load().unwrap().registry.queue_transfer.is_some());
    let mut destination = source.load().unwrap();
    assert_eq!(
        destination.registry.queued_viewed.get("src/a.rs"),
        Some(&true)
    );
    destination.registry.queued_viewed.clear();
    source.save(&destination).unwrap();

    // Resume from the source after the destination accepted this handoff.
    source.bind_review_dir(&old_dir).unwrap();
    source.carry_forward_into(&new_dir, true).unwrap();
    assert!(source.load().unwrap().registry.queued_viewed.is_empty());
    old_store.settle_queue_transfer(root.path()).unwrap();
    let retired = old_store.load().unwrap();
    assert!(retired.registry.queued_viewed.is_empty());
    assert!(retired.registry.queue_transfer.is_none());
}

//! FsCanonicalStore against the shared contract and the filesystem cases.

use std::time::{Duration, SystemTime};

use review_core::contract::check_canonical_store;
use review_core::ports::{CanonicalStore, FileRead};
use review_protocol::delta::threads::ThreadsDelta;
use review_store_fs::FsCanonicalStore;

#[test]
fn the_fs_store_passes_the_canonical_contract() {
    let root = tempfile::tempdir().unwrap();
    check_canonical_store(
        &FsCanonicalStore::new_unbound(),
        &root.path().join("review"),
    );
}

#[test]
fn an_external_write_is_detected_and_an_own_write_is_not() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(root.path()).unwrap();
    store
        .apply_threads_delta(&ThreadsDelta::CreateThreads(vec![]), "2026-12-07T10:00:00Z")
        .unwrap();
    assert!(store.poll_external().unwrap().threads.is_none());
    std::fs::write(
        root.path().join("threads.json"),
        "{\"version\":1,\"threads\":[]}\n",
    )
    .unwrap();
    assert!(matches!(
        store.poll_external().unwrap().threads,
        Some(Ok(FileRead::Document(_)))
    ));
}

#[test]
fn a_same_size_same_mtime_replace_is_still_detected_through_the_inode() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(root.path()).unwrap();
    let path = root.path().join("viewed.json");
    let first = "{\n  \"version\": 1,\n  \"files\": {}\n}\n";
    std::fs::write(&path, first).unwrap();
    let pinned_time = SystemTime::now() - Duration::from_secs(5);
    std::fs::File::options()
        .write(true)
        .open(&path)
        .unwrap()
        .set_modified(pinned_time)
        .unwrap();
    let _ = store.load_viewed().unwrap();
    let replacement = root.path().join(".viewed.json.replace.tmp");
    let second = "{\n  \"version\": 1,\n  \"files\":{} \n}\n";
    assert_eq!(first.len(), second.len(), "same size, different bytes");
    std::fs::write(&replacement, second).unwrap();
    std::fs::File::options()
        .write(true)
        .open(&replacement)
        .unwrap()
        .set_modified(pinned_time)
        .unwrap();
    std::fs::rename(&replacement, &path).unwrap();
    assert!(
        store.poll_external().unwrap().viewed.is_some(),
        "a new inode is a change"
    );
}

#[test]
fn corrupt_and_newer_files_are_reported_and_never_overwritten() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(root.path()).unwrap();
    let path = root.path().join("threads.json");
    for (bytes, diagnostic, remedy) in [
        (
            "{\"version\":2,\"threads\":[]}\n",
            "format version 2",
            "upgrade Ava Review",
        ),
        (
            "{unfinished",
            "not a valid review protocol",
            "repair or remove",
        ),
    ] {
        std::fs::write(&path, bytes).unwrap();
        let read = store.load_threads().unwrap();
        assert!(matches!(read, FileRead::Newer(2) | FileRead::Corrupt(_)));
        let error = store
            .apply_threads_delta(&ThreadsDelta::CreateThreads(vec![]), "2026-12-07T10:00:00Z")
            .expect_err("refused")
            .to_string();
        assert!(
            error.contains(diagnostic) && error.contains(remedy),
            "{error}"
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), bytes);
        assert!(!root.path().join("threads.lock").exists());
    }
}

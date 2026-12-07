//! Many writers through the locked store lose nothing: in-process threads and
//! child processes, each with its own FsCanonicalStore on the same review dir.

use std::process::Command;

use review_core::ports::{CanonicalStore, FileRead};
use review_store_fs::FsCanonicalStore;

const CHILD_ENV: &str = "AVA_REVIEW_CANONICAL_CHILD_DIR";
const PER_WRITER: usize = 25;

fn write_batch(review_dir: &std::path::Path, label: &str) {
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(review_dir).unwrap();
    for index in 0..PER_WRITER {
        let draft =
            review_core::contract::create_numbered_contract_draft(&format!("{label}-{index}"));
        store
            .apply_threads_delta(
                &review_protocol::delta::threads::ThreadsDelta::CreateThreads(vec![draft]),
                "2026-12-07T10:00:00Z",
            )
            .unwrap();
        let path = format!("{label}/{index}.rs");
        store
            .apply_viewed_delta(&review_core::contract::create_viewed_set_delta(&path))
            .unwrap();
    }
}

/// Subprocess writer launched by the concurrency test.
#[test]
#[ignore = "subprocess entry point for the concurrency test"]
fn child_writer_mode() {
    let directory = std::env::var(CHILD_ENV).expect("child review directory");
    let label = std::env::var("AVA_REVIEW_CANONICAL_CHILD_LABEL").expect("child writer label");
    write_batch(std::path::Path::new(&directory), &label);
}

#[test]
fn threads_and_child_processes_never_lose_a_write() {
    let root = tempfile::tempdir().unwrap();
    let review_dir = root.path().join("review");
    let mut children: Vec<_> = (0..4)
        .map(|index| {
            Command::new(std::env::current_exe().unwrap())
                .args(["--ignored", "--exact", "child_writer_mode", "--nocapture"])
                .env(CHILD_ENV, &review_dir)
                .env("AVA_REVIEW_CANONICAL_CHILD_LABEL", format!("child{index}"))
                .spawn()
                .unwrap()
        })
        .collect();
    let threads: Vec<_> = (0..4)
        .map(|index| {
            let directory = review_dir.clone();
            std::thread::spawn(move || write_batch(&directory, &format!("thread{index}")))
        })
        .collect();
    for handle in threads {
        handle.join().unwrap();
    }
    for child in &mut children {
        assert!(child.wait().unwrap().success());
    }
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(&review_dir).unwrap();
    let FileRead::Document(threads_document) = store.load_threads().unwrap() else {
        panic!("valid")
    };
    let FileRead::Document(viewed_document) = store.load_viewed().unwrap() else {
        panic!("valid")
    };
    assert_eq!(threads_document.threads.len(), 8 * PER_WRITER);
    assert_eq!(viewed_document.files.len(), 8 * PER_WRITER);
}

//! Preserve legacy review state across the protocol layout transition.

use review_core::ports::{CanonicalStore, FileRead, ReviewStore, StoreSnapshot};
use review_core::ports::{PrIndexEntry, ReviewDirRequest, ReviewDirectory};
use review_protocol::identity::{
    AddressInputs, StateRootInputs, create_review_identity_from_inputs,
};
use review_store_fs::{FsCanonicalStore, FsReviewDirectory, FsStore};

#[test]
fn opening_a_legacy_pr_archives_and_imports_its_unsent_progress() {
    let sandbox = tempfile::tempdir().unwrap();
    let root = StateRootInputs {
        xdg_state_home: Some(sandbox.path().into()),
        home: sandbox.path().into(),
    };
    let identity = create_review_identity_from_inputs(
        &root,
        &AddressInputs {
            repo_root: sandbox.path().into(),
            common_git_dir: sandbox.path().join(".git"),
            origin_url: Some("git@github.com:octo/widgets.git".into()),
            branch: "pr-7".into(),
        },
        "origin/main",
    )
    .unwrap();
    let legacy = identity.repo_bucket().join("pr-7");
    let store = FsStore::new(&legacy);
    let mut snapshot = StoreSnapshot::default();
    snapshot
        .registry
        .queued_viewed
        .insert("src/a.rs".into(), true);
    store.save(&snapshot).unwrap();
    let directory = FsReviewDirectory::new(root);
    let pr = PrIndexEntry {
        owner: "octo".into(),
        repo: "widgets".into(),
        number: 7,
    };
    directory
        .prepare(&ReviewDirRequest {
            identity: &identity,
            pr: Some(&pr),
        })
        .unwrap();
    assert!(!legacy.exists());
    assert!(
        identity
            .repo_bucket()
            .join(".ava-review/legacy/pr-7/imported.json")
            .is_file()
    );
    let canonical = FsCanonicalStore::new_unbound();
    canonical.bind_review_dir(&identity.review_dir).unwrap();
    let FileRead::Document(viewed) = canonical.load_viewed().unwrap() else {
        panic!("invalid viewed state")
    };
    assert!(viewed.files.get("src/a.rs").unwrap().content_hash.is_none());
    assert!(
        FsStore::new(identity.private_dir())
            .load()
            .unwrap()
            .registry
            .queued_viewed["src/a.rs"]
    );
}

#[test]
fn linking_upstream_does_not_import_the_forks_same_numbered_pr() {
    let sandbox = tempfile::tempdir().unwrap();
    let root = StateRootInputs {
        xdg_state_home: Some(sandbox.path().into()),
        home: sandbox.path().into(),
    };
    let identity = create_review_identity_from_inputs(
        &root,
        &AddressInputs {
            repo_root: sandbox.path().into(),
            common_git_dir: sandbox.path().join(".git"),
            origin_url: Some("git@github.com:fork/widgets.git".into()),
            branch: "pr-7".into(),
        },
        "origin/main",
    )
    .unwrap();
    let legacy = FsStore::new(identity.repo_bucket().join("pr-7"));
    let mut snapshot = StoreSnapshot::default();
    snapshot
        .registry
        .queued_viewed
        .insert("fork-only.rs".into(), true);
    legacy.save(&snapshot).unwrap();
    let pr = PrIndexEntry {
        owner: "upstream".into(),
        repo: "widgets".into(),
        number: 7,
    };
    let directory = FsReviewDirectory::new(root);
    directory
        .prepare(&ReviewDirRequest {
            identity: &identity,
            pr: Some(&pr),
        })
        .unwrap();
    assert!(
        FsStore::new(identity.private_dir())
            .load()
            .unwrap()
            .registry
            .queued_viewed
            .is_empty()
    );
    assert!(
        identity
            .repo_bucket()
            .join(".ava-review/legacy/pr-7")
            .is_dir()
    );
}

#[test]
fn a_second_daemon_cannot_claim_the_same_address_or_reuse_another_prs_state() {
    let sandbox = tempfile::tempdir().unwrap();
    let root = StateRootInputs {
        xdg_state_home: Some(sandbox.path().into()),
        home: sandbox.path().into(),
    };
    let identity = create_review_identity_from_inputs(
        &root,
        &AddressInputs {
            repo_root: sandbox.path().into(),
            common_git_dir: sandbox.path().join(".git"),
            origin_url: Some("git@github.com:octo/widgets.git".into()),
            branch: "shared".into(),
        },
        "origin/main",
    )
    .unwrap();
    let pr = PrIndexEntry {
        owner: "octo".into(),
        repo: "widgets".into(),
        number: 7,
    };
    let request = ReviewDirRequest {
        identity: &identity,
        pr: Some(&pr),
    };
    let first = FsReviewDirectory::new(root.clone());
    let second = FsReviewDirectory::new(root);
    first.prepare(&request).unwrap();
    assert!(
        second
            .prepare(&request)
            .unwrap_err()
            .to_string()
            .contains("another ava-review daemon")
    );
    drop(first);
    let mut other = pr;
    other.number = 8;
    let request = ReviewDirRequest {
        identity: &identity,
        pr: Some(&other),
    };
    assert!(
        second
            .prepare(&request)
            .unwrap_err()
            .to_string()
            .contains("octo/widgets#7")
    );
}

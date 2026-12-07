//! Session wiring tests for the shared review address.

use std::path::PathBuf;

use anyhow::Result;
use review_model::LocalReviewContext;
use review_protocol::identity::StateRootInputs;

use crate::{
    ReviewSession,
    fakes::{FakeForge, FakeWorkspace, FixedClock, MemoryCanonicalStore, MemoryStore, sample_pr},
    ports::{
        ForgeSnapshot, Ports, ProtocolPorts, ReviewDirReport, ReviewDirRequest, ReviewDirectory,
        ReviewStore,
    },
};

struct TestDirectory;
impl ReviewDirectory for TestDirectory {
    fn state_root(&self) -> StateRootInputs {
        StateRootInputs {
            xdg_state_home: Some(PathBuf::from("/state")),
            home: PathBuf::from("/home/user"),
        }
    }

    fn prepare(&self, _request: &ReviewDirRequest<'_>) -> Result<ReviewDirReport> {
        Ok(ReviewDirReport::default())
    }
}

fn ports(store: MemoryStore, workspace: FakeWorkspace) -> Ports {
    Ports {
        protocol: Some(ProtocolPorts {
            canonical: Box::new(MemoryCanonicalStore::default()),
            directory: Box::new(TestDirectory),
        }),
        forge: Box::new(FakeForge::new(sample_pr(), ForgeSnapshot::default())),
        store: Box::new(store),
        workspace: Box::new(workspace),
        clock: Box::new(FixedClock::at(100)),
    }
}

#[test]
fn a_local_review_pins_the_checkout_and_explicit_comparison_at_open() {
    let context = LocalReviewContext {
        branch: "old-name".into(),
        comparison: "develop".into(),
        scope_kind: None,
        base_ref: "develop".into(),
        base_sha: "base000".into(),
        repo: None,
    };
    let session = ReviewSession::open_local(
        context,
        ports(MemoryStore::default(), FakeWorkspace::default()),
    )
    .unwrap();
    let identity = session.review_identity().unwrap();
    assert_eq!(identity.repo_key, "octo/widgets");
    assert_eq!(identity.branch, "feature/x");
    assert_eq!(identity.comparison, "develop");
}

#[test]
fn a_pr_pins_from_verified_metadata_and_saves_the_deferred_daemon_record() {
    let store = MemoryStore::default();
    let mut session =
        ReviewSession::open(7, ports(store.clone(), FakeWorkspace::default())).unwrap();
    session
        .record_daemon_with_socket(42, "/work/widgets", Some("/tmp/review.sock"))
        .unwrap();
    assert!(session.review_identity().is_none());
    assert!(store.load().unwrap().session.socket.is_none());
    session.sync().unwrap();
    assert_eq!(session.review_identity().unwrap().comparison, "origin/main");
    assert_eq!(
        store.load().unwrap().session.socket.as_deref(),
        Some("/tmp/review.sock")
    );
}

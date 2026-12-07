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

#[test]
fn changing_checkout_branch_pauses_shared_writes_until_it_returns() {
    let workspace = FakeWorkspace::default();
    let context = LocalReviewContext {
        branch: "feature/x".into(),
        comparison: "develop".into(),
        scope_kind: None,
        base_ref: "develop".into(),
        base_sha: "base000".into(),
        repo: None,
    };
    let mut session =
        ReviewSession::open_local(context, ports(MemoryStore::default(), workspace.clone()))
            .unwrap();
    workspace.set_branch_input("other");
    session.poll_worktree_files().unwrap();
    let protocol = session.view().protocol.unwrap();
    assert!(protocol.is_paused);
    assert_eq!(protocol.drift.unwrap().observed, "other");
    let blocked = session
        .comment_with_origin(
            review_model::Anchor::line("src/a.rs", 1),
            "note",
            review_model::Origin::Local,
        )
        .unwrap_err();
    assert!(blocked.to_string().contains("retarget"));
    workspace.set_branch_input("feature/x");
    session.poll_worktree_files().unwrap();
    assert!(!session.view().protocol.unwrap().is_paused);
}

#[test]
fn returning_to_the_branch_does_not_clear_an_independent_pr_base_change() {
    let workspace = FakeWorkspace::default();
    let forge = FakeForge::new(sample_pr(), ForgeSnapshot::default());
    let mut ports = ports(MemoryStore::default(), workspace.clone());
    ports.forge = Box::new(forge.clone());
    let mut session = ReviewSession::open(7, ports).unwrap();
    session.sync().unwrap();
    let mut pr = sample_pr();
    pr.base_ref = "release".into();
    forge.set_pr(pr);
    session.sync().unwrap();
    workspace.set_branch_input("other");
    session.poll_worktree_files().unwrap();
    workspace.set_branch_input("feature/x");
    session.poll_worktree_files().unwrap();
    let protocol = session.view().protocol.unwrap();
    assert!(protocol.is_paused);
    assert_eq!(
        protocol.drift.unwrap().kind,
        review_model::DriftKind::PrBase
    );
}

#[test]
fn viewed_marks_persist_the_disk_hash_and_survive_a_stale_github_viewed_pull() {
    use crate::ports::{CanonicalStore, DiskHash, FileRead};
    use review_model::{ChangedFile, FileChangeKind, ViewedState};
    use review_protocol::{
        content_hash::ContentHash,
        documents::viewed::{ViewedSource, ViewedStateValue},
    };

    let workspace = FakeWorkspace::default();
    let path = "src/a.rs";
    let first_hash = ContentHash::from_sha256_hex(&"a".repeat(64)).unwrap();
    workspace.set_disk_hash(path, DiskHash::Hash(first_hash.clone()));
    let canonical = MemoryCanonicalStore::default();
    let mut ports = ports(MemoryStore::default(), workspace.clone());
    ports.protocol.as_mut().unwrap().canonical = Box::new(canonical.clone());
    ports.forge = Box::new(FakeForge::new(
        sample_pr(),
        ForgeSnapshot {
            files: vec![ChangedFile {
                path: path.into(),
                additions: 1,
                deletions: 0,
                viewed: ViewedState::Viewed,
                status: FileChangeKind::Modified,
                previous_path: None,
            }],
            ..ForgeSnapshot::default()
        },
    ));
    let mut session = ReviewSession::open(7, ports).unwrap();
    session.sync().unwrap();
    session.set_viewed(path, true).unwrap();
    workspace.set_disk_hash(path, DiskHash::Hash(ContentHash::Deleted));
    session.sync().unwrap();
    let FileRead::Document(viewed) = canonical.load_viewed().unwrap() else {
        panic!("expected a valid viewed document");
    };
    let entry = viewed.files.get(path).expect("the local mark is persisted");
    assert_eq!(entry.state, ViewedStateValue::Dismissed);
    assert_eq!(entry.content_hash, Some(first_hash));
    assert_eq!(entry.source, ViewedSource::Local);
}

#[test]
fn local_threads_use_shared_deltas_and_keep_external_changes() {
    use crate::ports::{CanonicalStore, FileRead};
    use review_model::{Anchor, Origin};

    let canonical = MemoryCanonicalStore::default();
    let mut ports = ports(MemoryStore::default(), FakeWorkspace::default());
    ports.protocol.as_mut().unwrap().canonical = Box::new(canonical.clone());
    let context = LocalReviewContext {
        branch: "feature/x".into(),
        comparison: ".".into(),
        scope_kind: None,
        base_ref: "HEAD".into(),
        base_sha: "base000".into(),
        repo: None,
    };
    let mut session = ReviewSession::open_local(context, ports).unwrap();
    let (thread, _) = session
        .comment_with_origin(Anchor::pr(), "human note", Origin::Local)
        .unwrap();
    assert!(thread.id.starts_with("thr-"));
    let FileRead::Document(mut document) = canonical.load_threads().unwrap() else {
        panic!("expected shared threads");
    };
    document.threads[0].messages[0].body = "external edit".into();
    canonical.write_external_threads(document);
    let (updated, _) = session
        .agent_reply(&thread.id, "agent response", None)
        .unwrap();
    assert_eq!(updated.messages[0].body, "external edit");
    assert_eq!(updated.messages[1].body, "agent response");
    assert_eq!(
        updated.agent,
        Some(review_model::AgentThreadState::Answered)
    );
}

#[test]
fn external_viewed_changes_emit_once_and_queue_local_intent_for_retry() {
    use review_model::{ChangedFile, Event, FileChangeKind, ViewedState};
    use review_protocol::documents::viewed::{
        ViewedDocument, ViewedEntry, ViewedSource, ViewedStateValue,
    };

    let canonical = MemoryCanonicalStore::default();
    let mut ports = ports(MemoryStore::default(), FakeWorkspace::default());
    ports.protocol.as_mut().unwrap().canonical = Box::new(canonical.clone());
    ports.forge = Box::new(FakeForge::new(
        sample_pr(),
        ForgeSnapshot {
            files: vec![ChangedFile {
                path: "src/a.rs".into(),
                additions: 1,
                deletions: 0,
                viewed: ViewedState::Viewed,
                status: FileChangeKind::Modified,
                previous_path: None,
            }],
            ..ForgeSnapshot::default()
        },
    ));
    let mut session = ReviewSession::open(7, ports).unwrap();
    session.sync().unwrap();
    let events = session.subscribe();
    let mut document = ViewedDocument::default();
    document.files.insert(
        "src/a.rs".into(),
        ViewedEntry {
            state: ViewedStateValue::Unviewed,
            content_hash: None,
            source: ViewedSource::Local,
            updated_at: "2026-12-07T12:31:54Z".into(),
        },
    );
    canonical.write_external_viewed(document);
    session.poll_protocol_state().unwrap();
    assert!(matches!(
        events.try_recv().unwrap(),
        Event::ViewedChanged { .. }
    ));
    assert!(session.has_queued());
    session.poll_protocol_state().unwrap();
    assert!(events.try_recv().is_err());
}

#[test]
fn a_fetched_pr_base_mismatch_names_both_oids() {
    let workspace = FakeWorkspace::default();
    let fetched = "f".repeat(40);
    workspace.set_base_ref_fetch("main", Ok(fetched.clone()));
    let mut session =
        ReviewSession::open(7, ports(MemoryStore::default(), workspace.clone())).unwrap();
    session.sync().unwrap();
    assert_eq!(workspace.fetch_base_ref_calls(), ["main"]);
    let warnings = session.view().protocol.unwrap().warnings;
    assert!(
        warnings
            .iter()
            .any(|warning| warning.message.contains(&fetched)
                && warning.message.contains(&sample_pr().base_sha))
    );
}

#[test]
fn retargeting_copies_shared_threads_and_resumes_after_branch_drift() {
    use crate::ports::{CanonicalStore, FileRead};
    use review_model::{Anchor, Origin};
    let workspace = FakeWorkspace::default();
    let canonical = MemoryCanonicalStore::default();
    let mut ports = ports(MemoryStore::default(), workspace.clone());
    ports.protocol.as_mut().unwrap().canonical = Box::new(canonical.clone());
    let mut session = ReviewSession::open_local(
        LocalReviewContext {
            branch: "feature/x".into(),
            comparison: ".".into(),
            scope_kind: None,
            base_ref: "HEAD".into(),
            base_sha: "base000".into(),
            repo: None,
        },
        ports,
    )
    .unwrap();
    let (thread, _) = session
        .comment_with_origin(Anchor::pr(), "carry me", Origin::Local)
        .unwrap();
    let source = session.review_identity().unwrap().review_dir.clone();
    workspace.set_branch_input("other");
    session.poll_worktree_files().unwrap();
    session.retarget_review().unwrap();
    assert_eq!(session.review_identity().unwrap().branch, "other");
    assert!(!session.view().protocol.unwrap().is_paused);
    let FileRead::Document(target) = canonical.load_threads().unwrap() else {
        panic!("expected target threads")
    };
    assert_eq!(target.threads[0].id, thread.id);
    canonical.bind_review_dir(&source).unwrap();
    let FileRead::Document(original) = canonical.load_threads().unwrap() else {
        panic!("expected source threads")
    };
    assert_eq!(original, target);
}

#[test]
fn staged_diffs_use_the_index_even_when_disk_has_other_changes() {
    use review_protocol::addressing::ScopeKind;
    let workspace = FakeWorkspace::default();
    let head = "a".repeat(40);
    workspace.set_head_commit(&head);
    workspace.put_at(&head, "src/a.rs", "one\n");
    workspace.put_index("src/a.rs", b"one\ntwo\n".to_vec());
    workspace.put_disk("src/a.rs", "one\ntwo\nthree\n");
    workspace.set_scope_files(ScopeKind::Staged, vec!["src/a.rs".into()]);
    let mut session = ReviewSession::open_local(
        LocalReviewContext {
            branch: "feature/x".into(),
            comparison: "staged".into(),
            scope_kind: None,
            base_ref: "HEAD".into(),
            base_sha: head,
            repo: None,
        },
        ports(MemoryStore::default(), workspace.clone()),
    )
    .unwrap();
    let diff = session.file_diff("src/a.rs").unwrap();
    assert!(diff.is_index_side);
    assert_eq!(diff.current_text.as_deref(), Some("one\ntwo\n"));
    workspace.put_index("src/a.rs", b"one\nother\n".to_vec());
    assert!(
        session
            .poll_worktree_files()
            .unwrap()
            .unwrap()
            .contains(&"src/a.rs".to_owned())
    );
    assert_eq!(
        session
            .file_diff("src/a.rs")
            .unwrap()
            .current_text
            .as_deref(),
        Some("one\nother\n"),
    );
}

#[test]
fn protocol_dispatch_names_the_native_skill_scope_and_selected_thread() {
    use review_model::{AgentKind, Anchor, Origin};
    let mut session = ReviewSession::open_local(
        LocalReviewContext {
            branch: "feature/x".into(),
            comparison: "staged".into(),
            scope_kind: None,
            base_ref: "HEAD".into(),
            base_sha: "base000".into(),
            repo: None,
        },
        ports(MemoryStore::default(), FakeWorkspace::default()),
    )
    .unwrap();
    let (thread, _) = session
        .comment_with_origin(Anchor::pr(), "address this", Origin::Local)
        .unwrap();
    let send = session
        .prepare_send(Some(&thread.id), AgentKind::Codex)
        .unwrap();
    assert!(send.prompt.starts_with("$review-respond --repo "));
    assert!(send.prompt.contains("--comparison staged"));
    assert!(send.prompt.contains(&thread.id));
    assert!(send.prompt.contains("git add and do not commit"));
}

#[test]
fn a_local_reopen_dismisses_a_mark_after_an_offline_edit() {
    use review_model::ViewedState;
    use review_protocol::addressing::ScopeKind;

    let workspace = FakeWorkspace::default();
    let canonical = MemoryCanonicalStore::default();
    let path = "src/a.rs";
    workspace.set_head_commit(crate::fakes::FAKE_MERGE_BASE);
    workspace.put_disk(path, "viewed lines");
    workspace.set_scope_files(ScopeKind::Dot, vec![path.into()]);
    let open = || {
        let mut ports = ports(MemoryStore::default(), workspace.clone());
        ports.protocol.as_mut().unwrap().canonical = Box::new(canonical.clone());
        ReviewSession::open_local(
            LocalReviewContext {
                branch: "feature/x".into(),
                comparison: ".".into(),
                scope_kind: None,
                base_ref: "HEAD".into(),
                base_sha: "base000".into(),
                repo: None,
            },
            ports,
        )
        .unwrap()
    };
    let mut first = open();
    first.set_viewed(path, true).unwrap();
    drop(first);
    workspace.put_disk(path, "replacement");
    assert_eq!(open().view().files[0].viewed, ViewedState::Dismissed);
}

#[test]
fn a_remote_dismissal_clears_the_local_hold_before_a_later_remote_viewed_mark() {
    use review_model::ViewedState;
    use review_protocol::documents::viewed::ViewedSource;

    let workspace = FakeWorkspace::default();
    workspace.put_disk("src/a.rs", "first");
    let snapshot = |state| ForgeSnapshot {
        files: vec![crate::fakes::changed_file("src/a.rs", state)],
        ..ForgeSnapshot::default()
    };
    let forge = FakeForge::new(sample_pr(), snapshot(ViewedState::Viewed));
    let mut ports = ports(MemoryStore::default(), workspace.clone());
    ports.forge = Box::new(forge.clone());
    let mut session = ReviewSession::open(7, ports).unwrap();
    session.sync().unwrap();
    workspace.put_disk("src/a.rs", "changed");
    session.sync().unwrap();
    assert_eq!(session.view().files[0].viewed, ViewedState::Dismissed);
    forge.set_snapshot(snapshot(ViewedState::Dismissed));
    session.sync().unwrap();
    assert_eq!(
        session
            .protocol
            .viewed
            .files
            .get("src/a.rs")
            .unwrap()
            .source,
        ViewedSource::Github
    );
    forge.set_snapshot(snapshot(ViewedState::Viewed));
    assert_eq!(session.sync().unwrap().files[0].viewed, ViewedState::Viewed);
}

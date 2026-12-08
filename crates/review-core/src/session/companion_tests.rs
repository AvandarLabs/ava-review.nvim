//! Companion observations across the review session lifecycle.

use review_model::{ArtifactStatus, CompanionKind, Event, LocalReviewContext};
use review_protocol::addressing::ScopeKind;

use super::ReviewSession;
use crate::fakes::{FakeWorkspace, MemoryCompanionStore};

fn create_local_review(
    comparison: &str,
    workspace: FakeWorkspace,
    companion: &MemoryCompanionStore,
) -> ReviewSession {
    let context = LocalReviewContext {
        branch: "feature/x".into(),
        comparison: comparison.into(),
        scope_kind: None,
        base_ref: "develop".into(),
        base_sha: "base000".into(),
        repo: None,
    };
    ReviewSession::open_local(
        context,
        super::identity_tests::ports_with_companion(workspace, companion),
    )
    .unwrap()
}

#[test]
fn companion_artifacts_wait_for_a_pinned_review() {
    let companion = MemoryCompanionStore::default();
    let mut session = ReviewSession::open(
        7,
        super::identity_tests::ports_with_companion(FakeWorkspace::default(), &companion),
    )
    .unwrap();
    let events = session.subscribe();
    assert!(session.view().companion.is_none());
    session.poll_companion_state().unwrap();
    assert!(events.try_recv().is_err());
    assert!(
        session
            .companion_document(CompanionKind::Summary)
            .unwrap_err()
            .to_string()
            .contains("pinned")
    );
    session.sync().unwrap();
    assert!(session.view().companion.is_some());
    assert_eq!(session.review_identity().unwrap().comparison, "origin/main");
}

#[test]
fn pinned_scopes_observe_their_exact_artifacts() {
    for comparison in [".", "working", "staged", "develop"] {
        let store = MemoryCompanionStore::default();
        let mut session = create_local_review(comparison, FakeWorkspace::default(), &store);
        let identity = session.review_identity().unwrap();
        let initial = session.view().companion.unwrap();
        assert_eq!(initial.review_dir, identity.review_dir.to_str().unwrap());
        assert_eq!(
            initial.artifacts.walkthrough_pdf.path,
            identity
                .companion_path(CompanionKind::WalkthroughPdf)
                .to_str()
                .unwrap()
        );
        assert!(!initial.has_any);
        let events = session.subscribe();
        store.put(CompanionKind::Summary, b"- Summary");
        store.put(CompanionKind::TestPlan, b"1. Test");
        session.poll_companion_state().unwrap();
        let Event::CompanionChanged { kinds, view } = events.try_recv().unwrap() else {
            panic!("expected the companion event")
        };
        assert_eq!(kinds, [CompanionKind::Summary, CompanionKind::TestPlan]);
        assert!(view.companion.unwrap().has_any);
        session.poll_companion_state().unwrap();
        assert!(events.try_recv().is_err());
    }
}

#[test]
fn malformed_newer_and_mismatched_guides_are_soft_failures() {
    let store = MemoryCompanionStore::default();
    let mut session = create_local_review("develop", FakeWorkspace::default(), &store);
    for (source, status) in [
        ("{", ArtifactStatus::Invalid),
        (r#"{"version":2}"#, ArtifactStatus::Newer),
        (
            r#"{"version":1,"comparison":"main","generatedAt":"2026-12-07T00:00:00Z","groups":[]}"#,
            ArtifactStatus::Mismatch,
        ),
        (
            r#"{"version":1,"comparison":"develop","generatedAt":"2026-12-07T00:00:00Z","groups":[]}"#,
            ArtifactStatus::Ready,
        ),
    ] {
        store.put(CompanionKind::GuideJson, source.as_bytes());
        session.poll_companion_state().unwrap();
        let artifact = session.view().companion.unwrap().artifacts.guide_json;
        assert_eq!(artifact.status, status);
        assert_eq!(artifact.message.is_none(), status == ArtifactStatus::Ready);
    }
}

#[test]
fn linking_reports_all_kinds_only_if_the_address_changes() {
    for (comparison, expected_count) in [("develop", 1), ("origin/main", 0)] {
        let store = MemoryCompanionStore::default();
        let mut session = create_local_review(comparison, FakeWorkspace::default(), &store);
        store.put(CompanionKind::Summary, b"previous scope");
        session.poll_companion_state().unwrap();
        let events = session.subscribe();
        session.sync().unwrap();
        let changes: Vec<_> = events
            .try_iter()
            .filter_map(|event| match event {
                Event::CompanionChanged { kinds, .. } => Some(kinds),
                _ => None,
            })
            .collect();
        assert_eq!(changes.len(), expected_count);
        for kinds in changes {
            assert_eq!(kinds, CompanionKind::ALL);
        }
        let status = if expected_count == 0 {
            ArtifactStatus::Ready
        } else {
            ArtifactStatus::Missing
        };
        assert_eq!(
            session.view().companion.unwrap().artifacts.summary.status,
            status
        );
    }
}

#[test]
fn drift_keeps_reading_the_pin_and_retarget_changes_every_kind() {
    let store = MemoryCompanionStore::default();
    let workspace = FakeWorkspace::default();
    let mut session = create_local_review("develop", workspace.clone(), &store);
    let old_dir = session.view().companion.unwrap().review_dir;
    workspace.set_branch_input("another-branch");
    session.poll_worktree_files().unwrap();
    assert!(session.view().protocol.unwrap().is_paused);
    store.put(CompanionKind::Summary, b"old branch");
    session.poll_companion_state().unwrap();
    assert_eq!(
        session
            .companion_document(CompanionKind::Summary)
            .unwrap()
            .text,
        "old branch"
    );
    let events = session.subscribe();
    session.retarget_review().unwrap();
    let companion_events = events
        .try_iter()
        .filter_map(|event| match event {
            Event::CompanionChanged { kinds, view } => Some((kinds, view)),
            _ => None,
        })
        .collect::<Vec<_>>();
    assert_eq!(companion_events.len(), 1);
    let (kinds, view) = &companion_events[0];
    assert_eq!(kinds, &CompanionKind::ALL);
    let companion = view.companion.as_ref().unwrap();
    assert_ne!(companion.review_dir, old_dir);
    assert_eq!(companion.artifacts.summary.status, ArtifactStatus::Missing);
}

#[test]
fn documents_read_fresh_markdown_without_mutating_observations() {
    let store = MemoryCompanionStore::default();
    let mut session = create_local_review(".", FakeWorkspace::default(), &store);
    let literal = b"[image](walkthrough-assets/image.png)\r\n";
    store.put(CompanionKind::Walkthrough, literal);
    assert_eq!(
        session
            .companion_document(CompanionKind::Walkthrough)
            .unwrap()
            .text
            .as_bytes(),
        literal
    );
    assert_eq!(
        session
            .view()
            .companion
            .unwrap()
            .artifacts
            .walkthrough
            .status,
        ArtifactStatus::Missing
    );
    for kind in [
        CompanionKind::GuideJson,
        CompanionKind::WalkthroughPdf,
        CompanionKind::Summary,
    ] {
        assert!(
            session
                .companion_document(kind)
                .unwrap_err()
                .to_string()
                .contains(
                    &session
                        .review_identity()
                        .unwrap()
                        .companion_path(kind)
                        .display()
                        .to_string()
                )
        );
    }
    store.fail(CompanionKind::TestPlan, "permission denied");
    session.poll_companion_state().unwrap();
    assert_eq!(
        session.view().companion.unwrap().artifacts.test_plan.status,
        ArtifactStatus::Unreadable
    );
}

#[test]
fn existing_viewed_and_comment_actions_refresh_guide_badges() {
    let store = MemoryCompanionStore::default();
    let workspace = FakeWorkspace::default();
    workspace.set_head_commit(crate::fakes::FAKE_MERGE_BASE);
    workspace.put_disk("src/a.rs", "changed\n");
    workspace.set_scope_files(ScopeKind::Dot, vec!["src/a.rs".into()]);
    let mut session = create_local_review(".", workspace, &store);
    let guide = br#"{
        "version": 1, "comparison": ".", "generatedAt": "2026-12-07T00:00:00Z",
        "groups": [{"n": 1, "kind":"feature", "name":"Basic", "orient":"",
                    "files":[{"path":"src/a.rs","tag":"entry point"}]}]
    }"#;
    store.put(CompanionKind::GuideJson, guide);
    session.poll_companion_state().unwrap();
    let events = session.subscribe();
    session.set_viewed("src/a.rs", true).unwrap();
    session
        .comment_with_origin(
            review_model::Anchor::line("src/a.rs", 1),
            "Check this",
            review_model::Origin::Local,
        )
        .unwrap();
    let notices: Vec<_> = events.try_iter().collect();
    assert!(
        !notices
            .iter()
            .any(|event| matches!(event, Event::CompanionChanged { .. }))
    );
    assert!(notices.iter().any(|event| matches!(event, Event::ViewedChanged { view } if view.companion.as_ref().unwrap().guide.as_ref().unwrap().progress.viewed == 1)));
    assert!(notices.iter().any(|event| matches!(event, Event::ThreadsChanged { view } if view.companion.as_ref().unwrap().guide.as_ref().unwrap().groups[0].files[0].open_local_threads == 1)));
}

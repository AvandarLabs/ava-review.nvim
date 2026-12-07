//! Viewed reconciliation through a pinned session.

use super::*;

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
    use crate::ports::{CanonicalStore, FileRead};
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
    let canonical = MemoryCanonicalStore::default();
    ports.protocol.as_mut().unwrap().canonical = Box::new(canonical.clone());
    let mut session = ReviewSession::open(7, ports).unwrap();
    session.sync().unwrap();
    workspace.put_disk("src/a.rs", "changed");
    session.sync().unwrap();
    assert_eq!(session.view().files[0].viewed, ViewedState::Dismissed);
    forge.set_snapshot(snapshot(ViewedState::Dismissed));
    session.sync().unwrap();
    let FileRead::Document(viewed) = canonical.load_viewed().unwrap() else {
        panic!("valid viewed document")
    };
    assert_eq!(
        viewed.files.get("src/a.rs").unwrap().source,
        ViewedSource::Github
    );
    forge.set_snapshot(snapshot(ViewedState::Viewed));
    assert_eq!(session.sync().unwrap().files[0].viewed, ViewedState::Viewed);
}

#[test]
fn a_local_review_never_sends_a_cached_pr_queue() {
    use review_protocol::addressing::ScopeKind;

    let workspace = FakeWorkspace::default();
    workspace.set_head_commit(crate::fakes::FAKE_MERGE_BASE);
    workspace.set_scope_files(ScopeKind::Dot, vec!["src/a.rs".into()]);
    workspace.put_disk("src/a.rs", "text");
    let store = MemoryStore::default();
    let mut saved = crate::ports::StoreSnapshot::default();
    saved.session.pr = Some(sample_pr());
    saved.registry.queued_viewed.insert("other.rs".into(), true);
    store.save(&saved).unwrap();
    let forge = FakeForge::new(sample_pr(), ForgeSnapshot::default());
    let mut ports = ports(store.clone(), workspace);
    ports.forge = Box::new(forge.clone());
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
    session.set_viewed("src/a.rs", true).unwrap();
    assert_eq!(forge.viewed_calls(), [] as [(String, bool); 0]);
    assert_eq!(
        store.load().unwrap().registry.queued_viewed.get("other.rs"),
        Some(&true)
    );
}

#[test]
fn editing_beyond_the_diff_limit_still_dismisses_a_viewed_file() {
    use review_model::ViewedState;
    use review_protocol::addressing::ScopeKind;
    let workspace = FakeWorkspace::default();
    let path = "src/long.rs";
    let mut bytes = vec![b'a'; crate::session::diffs::MAX_DIFF_BYTES + 1];
    workspace.set_head_commit(crate::fakes::FAKE_MERGE_BASE);
    workspace.set_scope_files(ScopeKind::Dot, vec![path.into()]);
    workspace.write_disk(path, bytes.clone());
    let mut session = ReviewSession::open_local(
        LocalReviewContext {
            branch: "feature/x".into(),
            comparison: ".".into(),
            scope_kind: None,
            base_ref: "HEAD".into(),
            base_sha: "base000".into(),
            repo: None,
        },
        ports(MemoryStore::default(), workspace.clone()),
    )
    .unwrap();
    session.set_viewed(path, true).unwrap();
    *bytes.last_mut().unwrap() = b'b';
    workspace.write_disk(path, bytes);
    session.poll_worktree_files().unwrap();
    assert_eq!(session.view().files[0].viewed, ViewedState::Dismissed);
}

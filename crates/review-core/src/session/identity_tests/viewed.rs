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

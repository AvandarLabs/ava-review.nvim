//! The typed canonical deltas and the link copy-merge.

use std::collections::BTreeSet;

use review_protocol::delta::merge::{merge_threads_documents, merge_viewed_documents};
use review_protocol::delta::threads::{
    AnchorCas, MessageDraft, ThreadDraft, ThreadsDelta, apply_threads_delta,
};
use review_protocol::delta::viewed::{ViewedCas, ViewedDelta, apply_viewed_delta};
use review_protocol::documents::threads::{
    AuthorRole, Category, ProtocolAnchor, ProtocolAnchorKind, ProtocolSide, ThreadsDocument,
};
use review_protocol::documents::viewed::{
    ViewedDocument, ViewedEntry, ViewedFiles, ViewedSource, ViewedStateValue,
};
use review_protocol::ids::IdSupplier;

struct CounterIds(u64);
impl IdSupplier for CounterIds {
    fn next_hex12(&mut self) -> anyhow::Result<String> {
        self.0 += 1;
        Ok(format!("{:012x}", self.0))
    }
}

/// Always returns the same suffix first, to force a collision.
struct CollidingIds(Vec<String>);
impl IdSupplier for CollidingIds {
    fn next_hex12(&mut self) -> anyhow::Result<String> {
        Ok(self.0.remove(0))
    }
}

const NOW: &str = "2026-12-07T10:00:00Z";

fn line_anchor(file: &str, side: ProtocolSide, line: u64) -> ProtocolAnchor {
    ProtocolAnchor {
        file: Some(file.into()),
        kind: ProtocolAnchorKind::Line,
        side,
        start: Some(line),
        end: Some(line),
        commit: None,
        snapshot: Some("x".into()),
    }
}

fn human(body: &str) -> MessageDraft {
    MessageDraft {
        id: None,
        author: "octo".into(),
        author_role: AuthorRole::Human,
        body: body.into(),
        created_at: None,
        updated_at: None,
    }
}

fn draft(anchor: ProtocolAnchor) -> ThreadDraft {
    ThreadDraft {
        id: None,
        anchor,
        outdated: false,
        category: Category::Comment,
        severity: None,
        messages: vec![human("why?")],
    }
}

fn create(document: ThreadsDocument, drafts: Vec<ThreadDraft>) -> ThreadsDocument {
    apply_threads_delta(
        document,
        &ThreadsDelta::CreateThreads(drafts),
        &mut CounterIds(0),
        NOW,
    )
    .expect("applies")
    .document
}

#[test]
fn created_threads_get_protocol_ids_and_a_range_of_one_line_becomes_a_line() {
    let mut anchor = line_anchor("a.rs", ProtocolSide::Right, 3);
    anchor.kind = ProtocolAnchorKind::Range;
    let applied = apply_threads_delta(
        ThreadsDocument::default(),
        &ThreadsDelta::CreateThreads(vec![draft(anchor)]),
        &mut CounterIds(0),
        NOW,
    )
    .expect("applies");
    let thread = &applied.document.threads[0];
    assert_eq!(thread.id, "thr-000000000001");
    assert_eq!(thread.messages[0].id, "msg-000000000002");
    assert_eq!(thread.anchor.kind, ProtocolAnchorKind::Line);
    assert_eq!(thread.messages[0].created_at, NOW);
}

#[test]
fn a_colliding_id_is_regenerated() {
    let existing = create(
        ThreadsDocument::default(),
        vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))],
    );
    let mut ids = CollidingIds(vec![
        "000000000001".into(),
        "00000000000a".into(),
        "00000000000b".into(),
    ]);
    let applied = apply_threads_delta(
        existing,
        &ThreadsDelta::CreateThreads(vec![draft(line_anchor("b.rs", ProtocolSide::Right, 2))]),
        &mut ids,
        NOW,
    )
    .expect("applies");
    assert_eq!(applied.created_thread_ids, ["thr-00000000000a"]);
}

#[test]
fn a_reversed_range_is_refused() {
    let mut anchor = line_anchor("a.rs", ProtocolSide::Right, 5);
    anchor.kind = ProtocolAnchorKind::Range;
    anchor.end = Some(2);
    let error = apply_threads_delta(
        ThreadsDocument::default(),
        &ThreadsDelta::CreateThreads(vec![draft(anchor)]),
        &mut CounterIds(0),
        NOW,
    )
    .expect_err("refused");
    assert!(error.to_string().contains("start"), "{error}");
}

#[test]
fn appending_to_a_removed_thread_names_the_other_tool() {
    let delta = ThreadsDelta::AppendMessage {
        thread_id: "thr-gone".into(),
        message: human("hi"),
    };
    let error = apply_threads_delta(ThreadsDocument::default(), &delta, &mut CounterIds(0), NOW)
        .expect_err("missing");
    assert!(
        error.to_string().contains("removed by another tool"),
        "{error}"
    );
}

#[test]
fn deleting_the_last_message_removes_the_thread() {
    let document = create(
        ThreadsDocument::default(),
        vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))],
    );
    let message_id = document.threads[0].messages[0].id.clone();
    let applied = apply_threads_delta(
        document,
        &ThreadsDelta::DeleteMessage { message_id },
        &mut CounterIds(9),
        NOW,
    )
    .expect("applies");
    assert_eq!(applied.document.threads, []);
}

#[test]
fn a_stale_anchor_update_loses_to_the_external_edit() {
    let document = create(
        ThreadsDocument::default(),
        vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))],
    );
    let thread_id = document.threads[0].id.clone();
    let update = AnchorCas {
        thread_id: thread_id.clone(),
        expected_anchor: line_anchor("a.rs", ProtocolSide::Right, 7),
        expected_outdated: false,
        anchor: line_anchor("a.rs", ProtocolSide::Right, 8),
        outdated: false,
    };
    let applied = apply_threads_delta(
        document,
        &ThreadsDelta::UpdateAnchors(vec![update]),
        &mut CounterIds(9),
        NOW,
    )
    .expect("applies");
    assert_eq!(applied.skipped_thread_ids, [thread_id]);
    assert_eq!(applied.document.threads[0].anchor.start, Some(1));
}

#[test]
fn viewed_compare_and_set_preserves_changed_entries_and_key_order() {
    let entry = |state, source| ViewedEntry {
        state,
        content_hash: None,
        updated_at: NOW.into(),
        source,
    };
    let mut document = ViewedDocument {
        version: 1,
        files: ViewedFiles::default(),
    };
    document.files.insert(
        "b.rs".into(),
        entry(ViewedStateValue::Viewed, ViewedSource::Local),
    );
    document.files.insert(
        "a.rs".into(),
        entry(ViewedStateValue::Unviewed, ViewedSource::Local),
    );
    let delta = ViewedDelta::CompareAndSet(vec![
        ViewedCas {
            path: "b.rs".into(),
            expected: Some(entry(ViewedStateValue::Unviewed, ViewedSource::Local)),
            entry: entry(ViewedStateValue::Dismissed, ViewedSource::Local),
        },
        ViewedCas {
            path: "c.rs".into(),
            expected: None,
            entry: entry(ViewedStateValue::Viewed, ViewedSource::Github),
        },
    ]);
    let applied = apply_viewed_delta(document, &delta).expect("applies");
    assert_eq!(applied.skipped_paths, ["b.rs"]);
    assert_eq!(
        applied.document.files.get("b.rs"),
        applied.before.files.get("b.rs")
    );
    assert_eq!(
        applied.document.files.get("c.rs"),
        Some(&entry(ViewedStateValue::Viewed, ViewedSource::Github))
    );

    let order: Vec<&str> = applied
        .document
        .files
        .iter()
        .map(|(path, _)| path)
        .collect();
    assert_eq!(order, ["b.rs", "a.rs", "c.rs"]);
}

#[test]
fn merge_keeps_target_on_divergence_and_marks_unverified_left_threads_outdated() {
    let target = create(
        ThreadsDocument::default(),
        vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))],
    );
    let mut source = target.clone();
    source.threads[0].messages[0].body = "edited elsewhere".into();
    let mut left = line_anchor("b.rs", ProtocolSide::Left, 4);
    left.snapshot = None;
    source = apply_threads_delta(
        source,
        &ThreadsDelta::CreateThreads(vec![draft(left)]),
        &mut CounterIds(50),
        NOW,
    )
    .expect("applies")
    .document;
    let merge = merge_threads_documents(target.clone(), &source, Some(&BTreeSet::new()));
    assert_eq!(merge.divergent_thread_ids, [target.threads[0].id.clone()]);
    assert_eq!(merge.document.threads[0], target.threads[0]);
    assert!(
        merge.document.threads[1].outdated,
        "an absent LEFT snapshot cannot verify"
    );
}

#[test]
fn viewed_merge_takes_the_newer_entry_and_the_target_on_a_tie() {
    let entry = |state, updated: &str| ViewedEntry {
        state,
        content_hash: None,
        updated_at: updated.into(),
        source: ViewedSource::Local,
    };
    let mut target = ViewedDocument {
        version: 1,
        files: ViewedFiles::default(),
    };
    target.files.insert(
        "a.rs".into(),
        entry(ViewedStateValue::Unviewed, "2026-12-07T10:00:00Z"),
    );
    target.files.insert(
        "b.rs".into(),
        entry(ViewedStateValue::Viewed, "2026-12-07T10:00:00Z"),
    );
    let mut source = ViewedDocument {
        version: 1,
        files: ViewedFiles::default(),
    };
    source.files.insert(
        "a.rs".into(),
        entry(ViewedStateValue::Viewed, "2026-12-07T11:00:00+00:30"),
    );
    source.files.insert(
        "b.rs".into(),
        entry(ViewedStateValue::Dismissed, "2026-12-07T10:00:00Z"),
    );
    source.files.insert(
        "c.rs".into(),
        entry(ViewedStateValue::Viewed, "2026-12-07T09:00:00Z"),
    );
    let merged = merge_viewed_documents(target, &source);
    assert_eq!(
        merged.files.get("a.rs").expect("a").state,
        ViewedStateValue::Viewed
    );
    assert_eq!(
        merged.files.get("b.rs").expect("b").state,
        ViewedStateValue::Viewed
    );
    let order: Vec<&str> = merged.files.iter().map(|(path, _)| path).collect();
    assert_eq!(order, ["a.rs", "b.rs", "c.rs"]);
}

#[test]
fn merge_reports_a_message_id_collision_across_different_threads() {
    let target = create(
        ThreadsDocument::default(),
        vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))],
    );
    let mut source = create(
        ThreadsDocument::default(),
        vec![draft(line_anchor("b.rs", ProtocolSide::Right, 2))],
    );
    source.threads[0].id = "loc-legacy".into();
    let merged = merge_threads_documents(target.clone(), &source, None);
    assert_eq!(merged.document, target);
    assert_eq!(merged.divergent_thread_ids, ["loc-legacy"]);
}

#[test]
fn a_rename_keeps_the_source_slot_when_overwriting_another_key() {
    let entry = |state| ViewedEntry {
        state,
        content_hash: None,
        updated_at: NOW.into(),
        source: ViewedSource::Local,
    };
    let mut document = ViewedDocument::default();
    document
        .files
        .insert("first".into(), entry(ViewedStateValue::Viewed));
    document
        .files
        .insert("second".into(), entry(ViewedStateValue::Unviewed));
    document
        .files
        .insert("last".into(), entry(ViewedStateValue::Dismissed));
    let delta = ViewedDelta::RenameKeys(vec![("first".into(), "last".into())]);
    let applied = apply_viewed_delta(document, &delta).expect("rename");
    assert_eq!(
        applied
            .document
            .files
            .iter()
            .map(|(path, _)| path)
            .collect::<Vec<_>>(),
        ["last", "second"]
    );
    assert_eq!(
        applied.document.files.get("last").expect("target").state,
        ViewedStateValue::Viewed
    );
}

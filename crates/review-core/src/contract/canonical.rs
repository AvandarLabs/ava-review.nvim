//! Shared tests for the canonical store port.

use crate::ports::{CanonicalStore, FileRead};
use review_protocol::{
    delta::{
        threads::{MessageDraft, ThreadDraft, ThreadsDelta},
        viewed::ViewedDelta,
    },
    documents::{
        threads::{
            AuthorRole, Category, ProtocolAnchor, ProtocolAnchorKind, ProtocolSide,
            ProtocolThreadState,
        },
        viewed::{ViewedEntry, ViewedSource, ViewedStateValue},
    },
};

const CONTRACT_TIME: &str = "2026-12-07T10:00:00Z";

/// Builds a distinct valid thread for a canonical store contract.
#[must_use]
pub fn create_numbered_contract_draft(label: &str) -> ThreadDraft {
    ThreadDraft {
        id: None,
        anchor: ProtocolAnchor {
            file: Some("review.md".into()),
            kind: ProtocolAnchorKind::File,
            side: ProtocolSide::Right,
            start: None,
            end: None,
            commit: None,
            snapshot: None,
        },
        outdated: false,
        category: Category::Comment,
        severity: None,
        messages: vec![MessageDraft {
            id: None,
            author: "reviewer".into(),
            author_role: AuthorRole::Human,
            body: label.into(),
            updated_at: None,
            created_at: None,
        }],
    }
}

fn create_contract_draft() -> ThreadDraft {
    create_numbered_contract_draft("A comment")
}

/// Builds a viewed delta for a canonical store contract.
#[must_use]
pub fn create_viewed_set_delta(path: &str) -> ViewedDelta {
    let entry = ViewedEntry {
        state: ViewedStateValue::Viewed,
        content_hash: None,
        source: ViewedSource::Local,
        updated_at: CONTRACT_TIME.into(),
    };
    ViewedDelta::Set(vec![(path.into(), entry)])
}

/// The behavior every [`CanonicalStore`] adapter must show, run against a
/// fresh store bound to an empty review dir.
pub fn check_canonical_store(store: &dyn CanonicalStore, review_dir: &std::path::Path) {
    store.bind_review_dir(review_dir).expect("binds");
    assert!(
        matches!(store.load_threads().expect("loads"), FileRead::Document(document) if document.threads.is_empty())
    );
    let created = store
        .apply_threads_delta(
            &ThreadsDelta::CreateThreads(vec![create_contract_draft()]),
            "2026-12-07T10:00:00Z",
        )
        .expect("creates");
    let thread_id = created.created_thread_ids[0].clone();
    assert!(thread_id.starts_with("thr-") && thread_id.len() == 16);
    let FileRead::Document(reloaded) = store.load_threads().expect("reloads") else {
        panic!("document")
    };
    assert_eq!(reloaded, created.document);
    let missing = store.apply_threads_delta(
        &ThreadsDelta::SetState {
            thread_id: "thr-missing00000".into(),
            state: ProtocolThreadState::Resolved,
        },
        "2026-12-07T10:00:01Z",
    );
    assert!(
        missing
            .expect_err("missing thread")
            .to_string()
            .contains("removed by another tool")
    );
    let external = store.poll_external().expect("polls");
    assert!(
        external.threads.is_none() && external.viewed.is_none(),
        "own writes never echo"
    );
}

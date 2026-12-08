//! Shared checks for read-only companion stores.

use crate::ports::{CompanionStore, ProbeStatus};
use review_protocol::companion::{CompanionKind, MAX_TEXT_BYTES};
use std::path::Path;

/// Creates and removes artifacts for a store contract test.
pub trait CompanionFixture {
    /// Writes artifact bytes.
    fn put(&self, kind: CompanionKind, bytes: &[u8]);
    /// Removes an artifact.
    fn remove(&self, kind: CompanionKind);
}

/// Checks the observations and reads required of every companion adapter.
pub fn check_companion_store(
    store: &dyn CompanionStore,
    fixture: &dyn CompanionFixture,
    review_dir: &Path,
    pdf_name: &str,
) {
    let poll = store.poll();
    assert!(poll.artifacts.is_empty() && poll.changed.is_empty());
    assert!(store.read_text(CompanionKind::Summary).is_err());
    store.bind_review_dir(review_dir, pdf_name);
    let poll = store.poll();
    assert_eq!(poll.changed, CompanionKind::ALL);
    for kind in CompanionKind::ALL {
        let probe = &poll.artifacts[&kind];
        assert_eq!(probe.path, review_dir.join(kind.relative_path(pdf_name)));
        assert_eq!(probe.status, ProbeStatus::Missing);
    }
    assert_eq!(store.poll().changed, []);
    check_contents(store, fixture, review_dir);
    check_limits(store, fixture);
    store.bind_review_dir(review_dir, pdf_name);
    assert_eq!(store.poll().changed, []);
    store.bind_review_dir(&review_dir.join("elsewhere"), pdf_name);
    assert_eq!(store.poll().changed, CompanionKind::ALL);
}

fn check_contents(store: &dyn CompanionStore, fixture: &dyn CompanionFixture, review_dir: &Path) {
    fixture.put(CompanionKind::Summary, b"- One line.\n");
    let poll = store.poll();
    assert_eq!(poll.changed, [CompanionKind::Summary]);
    assert_eq!(
        poll.artifacts[&CompanionKind::Summary].status,
        ProbeStatus::Ready
    );
    assert_eq!(poll.artifacts[&CompanionKind::Summary].size_bytes, Some(12));
    assert_eq!(
        store.read_text(CompanionKind::Summary).unwrap().text,
        "- One line.\n"
    );
    fixture.put(CompanionKind::Summary, b"- One line.\n");
    assert_eq!(store.poll().changed, []);
    fixture.put(CompanionKind::GuideJson, b"{}");
    let poll = store.poll();
    assert_eq!(poll.changed, [CompanionKind::GuideJson]);
    assert_eq!(poll.guide_bytes, Some(b"{}".to_vec()));
    fixture.put(CompanionKind::WalkthroughPdf, b"%PDF-1.7");
    let poll = store.poll();
    assert_eq!(poll.changed, [CompanionKind::WalkthroughPdf]);
    assert_eq!(
        poll.artifacts[&CompanionKind::WalkthroughPdf].status,
        ProbeStatus::Ready
    );
    assert!(store.read_text(CompanionKind::WalkthroughPdf).is_err());
    fixture.remove(CompanionKind::Summary);
    let poll = store.poll();
    assert_eq!(poll.changed, [CompanionKind::Summary]);
    assert_eq!(
        poll.artifacts[&CompanionKind::Summary].status,
        ProbeStatus::Missing
    );
    assert!(
        store
            .read_text(CompanionKind::Summary)
            .unwrap_err()
            .to_string()
            .contains(&review_dir.join("summary.md").display().to_string())
    );
}

fn check_limits(store: &dyn CompanionStore, fixture: &dyn CompanionFixture) {
    fixture.put(
        CompanionKind::Walkthrough,
        &vec![b'x'; usize::try_from(MAX_TEXT_BYTES).unwrap()],
    );
    assert_eq!(
        store.poll().artifacts[&CompanionKind::Walkthrough].status,
        ProbeStatus::Ready
    );
    fixture.put(
        CompanionKind::Walkthrough,
        &vec![b'x'; usize::try_from(MAX_TEXT_BYTES).unwrap() + 1],
    );
    assert_eq!(
        store.poll().artifacts[&CompanionKind::Walkthrough].status,
        ProbeStatus::TooLarge
    );
    assert!(
        store
            .read_text(CompanionKind::Walkthrough)
            .unwrap_err()
            .to_string()
            .contains("1 MiB")
    );
    fixture.put(CompanionKind::TestPlan, &[0xff]);
    assert!(
        matches!(&store.poll().artifacts[&CompanionKind::TestPlan].status, ProbeStatus::Unreadable(message) if message.contains("UTF-8"))
    );
}

//! Filesystem companion store observations.

use std::{
    fs::{self, File, FileTimes, Permissions},
    os::unix::fs::{PermissionsExt, symlink},
    path::Path,
    process::Command,
    sync::mpsc,
    time::{Duration, SystemTime},
};

use review_core::{
    contract::{CompanionFixture, check_companion_store},
    ports::{CompanionStore, ProbeStatus},
};
use review_protocol::companion::CompanionKind;
use review_store_fs::FsCompanionStore;

const PDF: &str = "branch--dot-walkthrough.pdf";

struct Fixture<'a>(&'a Path);

impl CompanionFixture for Fixture<'_> {
    fn put(&self, kind: CompanionKind, bytes: &[u8]) {
        let path = self.0.join(kind.relative_path(PDF));
        let parent = path.parent().unwrap();
        fs::create_dir_all(parent).unwrap();
        let temporary = tempfile::NamedTempFile::new_in(parent).unwrap();
        fs::write(temporary.path(), bytes).unwrap();
        temporary.persist(path).unwrap();
    }

    fn remove(&self, kind: CompanionKind) {
        fs::remove_file(self.0.join(kind.relative_path(PDF))).unwrap();
    }
}

#[test]
fn the_fs_store_passes_the_companion_contract() {
    let root = tempfile::tempdir().unwrap();
    check_companion_store(
        &FsCompanionStore::default(),
        &Fixture(root.path()),
        root.path(),
        PDF,
    );
}

#[test]
fn observes_same_size_rewrites_and_ignores_metadata_only_changes() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCompanionStore::default();
    store.bind_review_dir(root.path(), PDF);
    Fixture(root.path()).put(CompanionKind::Summary, b"aaaa");
    store.poll();
    let path = root.path().join("summary.md");
    let original_time = fs::metadata(&path).unwrap().modified().unwrap();
    fs::write(&path, b"bbbb").unwrap();
    let file = File::options().write(true).open(&path).unwrap();
    file.set_times(FileTimes::new().set_modified(original_time))
        .unwrap();
    assert_eq!(store.poll().changed, [CompanionKind::Summary]);
    file.set_times(FileTimes::new().set_modified(SystemTime::now()))
        .unwrap();
    fs::set_permissions(&path, Permissions::from_mode(0o640)).unwrap();
    assert_eq!(store.poll().changed, []);
    fs::write(path, b"new contents").unwrap();
    assert_eq!(
        store.read_text(CompanionKind::Summary).unwrap().text,
        "new contents"
    );
}

#[test]
fn non_regular_entries_are_unreadable_and_pdf_directory_is_checked() {
    let root = tempfile::tempdir().unwrap();
    let outside = tempfile::tempdir().unwrap();
    fs::write(outside.path().join(PDF), b"outside").unwrap();
    symlink(outside.path(), root.path().join("pdfs")).unwrap();
    symlink(outside.path().join(PDF), root.path().join("summary.md")).unwrap();
    fs::create_dir(root.path().join("walkthrough.md")).unwrap();
    assert!(
        Command::new("mkfifo")
            .arg(root.path().join("test-plan.md"))
            .status()
            .unwrap()
            .success()
    );
    let store = FsCompanionStore::default();
    store.bind_review_dir(root.path(), PDF);
    let (sender, receiver) = mpsc::channel();
    let worker = std::thread::spawn(move || sender.send(store.poll()).unwrap());
    let poll = receiver.recv_timeout(Duration::from_secs(2)).unwrap();
    worker.join().unwrap();
    for kind in [
        CompanionKind::WalkthroughPdf,
        CompanionKind::Summary,
        CompanionKind::Walkthrough,
        CompanionKind::TestPlan,
    ] {
        assert!(matches!(
            &poll.artifacts[&kind].status,
            ProbeStatus::Unreadable(_)
        ));
    }
}

#[test]
fn only_the_exact_pdf_is_observed_without_opening_it() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCompanionStore::default();
    store.bind_review_dir(root.path(), PDF);
    let pdfs = root.path().join("pdfs");
    fs::create_dir(&pdfs).unwrap();
    fs::write(pdfs.join("different.pdf"), b"not this review").unwrap();
    let kind = CompanionKind::WalkthroughPdf;
    assert_eq!(store.poll().artifacts[&kind].status, ProbeStatus::Missing);
    Fixture(root.path()).put(kind, b"%PDF");
    fs::set_permissions(pdfs.join(PDF), Permissions::from_mode(0o000)).unwrap();
    assert_eq!(store.poll().artifacts[&kind].status, ProbeStatus::Ready);
    assert!(store.read_text(kind).is_err());
    Fixture(root.path()).remove(kind);
    assert_eq!(store.poll().changed, [kind]);
}

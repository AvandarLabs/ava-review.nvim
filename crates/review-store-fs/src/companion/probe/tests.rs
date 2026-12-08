use super::*;
use std::{os::unix::fs::symlink, process::Command, sync::mpsc, time::Duration};

#[test]
fn a_pdf_parent_swapped_during_observation_cannot_be_ready() {
    let directory = tempfile::tempdir().unwrap();
    let parent = directory.path().join("pdfs");
    let replacement = tempfile::tempdir().unwrap();
    fs::create_dir(&parent).unwrap();
    fs::write(replacement.path().join("walkthrough.pdf"), "%PDF").unwrap();
    let pdf = parent.join("walkthrough.pdf");
    let result = with_stable_pdf_parent(&pdf, |path| {
        fs::rename(&parent, directory.path().join("original")).unwrap();
        symlink(replacement.path(), &parent).unwrap();
        regular_metadata(path)
    });
    assert!(matches!(result, Err(ProbeStatus::Unreadable(_))));
}

#[test]
fn a_transient_text_read_error_is_retried_without_a_file_change() {
    let directory = tempfile::tempdir().unwrap();
    let file = directory.path().join("summary.md");
    fs::write(&file, "summary").unwrap();
    let kind = CompanionKind::Summary;
    let failed = observe_with_reader(&file, kind, None, |_, _| {
        Err(io::Error::new(
            ErrorKind::WouldBlock,
            "temporarily unavailable",
        ))
    })
    .unwrap()
    .unwrap();
    assert!(matches!(
        failed.mark.artifact.status,
        ProbeStatus::Unreadable(_)
    ));
    let stable = observe(&file, kind, Some(&failed.mark)).unwrap().unwrap();
    assert_eq!(stable.text.as_deref(), Some("summary"));
    assert_eq!(stable.mark.artifact.status, ProbeStatus::Ready);
}

#[test]
fn invalid_utf8_is_cached_until_the_file_changes() {
    let directory = tempfile::tempdir().unwrap();
    let file = directory.path().join("summary.md");
    fs::write(&file, [0xff]).unwrap();
    let kind = CompanionKind::Summary;
    let previous = observe(&file, kind, None).unwrap().unwrap();
    let unchanged = observe_with_reader(&file, kind, Some(&previous.mark), |_, _| {
        panic!("read stable invalid bytes again")
    })
    .unwrap();
    assert!(unchanged.is_none());
}

#[test]
fn refuses_a_symlink_swapped_in_after_observing_a_regular_file() {
    let directory = tempfile::tempdir().unwrap();
    let artifact = directory.path().join("summary.md");
    let target = directory.path().join("target");
    fs::write(&artifact, "old").unwrap();
    fs::write(&target, "avoid").unwrap();
    let original = Fingerprint::from(&fs::symlink_metadata(&artifact).unwrap());
    fs::remove_file(&artifact).unwrap();
    symlink(target, &artifact).unwrap();
    assert!(open_for_observation(&artifact).is_err());
    assert_eq!(read_regular_text(&artifact, original).unwrap(), None);
}

#[test]
fn refuses_a_path_replaced_after_opening_the_observed_file() {
    let directory = tempfile::tempdir().unwrap();
    let artifact = directory.path().join("summary.md");
    let replacement = directory.path().join("replacement.md");
    fs::write(&artifact, "old").unwrap();
    fs::write(&replacement, "new").unwrap();
    let file = File::open(&artifact).unwrap();
    let original = Fingerprint::from(&file.metadata().unwrap());
    fs::rename(replacement, &artifact).unwrap();
    assert_eq!(read_open_text(&artifact, file, original).unwrap(), None);
}

#[test]
fn a_fifo_swapped_in_after_observation_does_not_block() {
    let directory = tempfile::tempdir().unwrap();
    let artifact = directory.path().join("summary.md");
    fs::write(&artifact, "old").unwrap();
    let original = Fingerprint::from(&fs::symlink_metadata(&artifact).unwrap());
    fs::remove_file(&artifact).unwrap();
    assert!(
        Command::new("mkfifo")
            .arg(&artifact)
            .status()
            .unwrap()
            .success()
    );
    let (sender, receiver) = mpsc::channel();
    let worker = std::thread::spawn(move || {
        sender.send(read_regular_text(&artifact, original)).unwrap();
    });
    assert_eq!(
        receiver
            .recv_timeout(Duration::from_secs(2))
            .unwrap()
            .unwrap(),
        None
    );
    worker.join().unwrap();
}

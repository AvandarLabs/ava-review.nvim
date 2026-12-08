use super::*;
use std::{os::unix::fs::symlink, process::Command, sync::mpsc, time::Duration};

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

//! Interoperable lock payloads, stale eviction and private writes.

use std::time::Duration;

use review_store_fs::{
    LockStep, LockTiming, acquire_protocol_lock, decide_after_conflict, ensure_private_dir_chain,
    next_delay, write_private_atomic,
};

#[test]
fn the_backoff_starts_at_25ms_grows_by_a_quarter_and_caps_at_50ms() {
    let timing = LockTiming::default();
    let delays: Vec<u128> = std::iter::successors(Some(timing.first_delay), |delay| {
        Some(next_delay(*delay, &timing))
    })
    .take(5)
    .map(|delay| delay.as_micros())
    .collect();
    assert_eq!(delays, [25_000, 31_250, 39_062, 48_828, 50_000]);
    assert_eq!(
        (timing.timeout.as_secs(), timing.stale_after.as_secs()),
        (5, 30)
    );
}

#[test]
fn a_stale_lock_is_evicted_at_most_once_per_acquisition() {
    let timing = LockTiming::default();
    let delay = timing.first_delay;
    assert!(matches!(
        decide_after_conflict(false, true, false, delay, &timing),
        LockStep::Evict
    ));
    assert!(matches!(
        decide_after_conflict(true, true, false, delay, &timing),
        LockStep::Sleep(_)
    ));
    assert!(matches!(
        decide_after_conflict(true, true, true, delay, &timing),
        LockStep::TimeOut
    ));
}

#[test]
fn the_lock_file_is_0600_and_holds_the_pid_and_creation_time() {
    use std::os::unix::fs::PermissionsExt;
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("threads.lock");
    let guard = acquire_protocol_lock(&lock_path, &LockTiming::default()).expect("acquired");
    let metadata = std::fs::metadata(&lock_path).unwrap();
    assert_eq!(metadata.permissions().mode() & 0o777, 0o600);
    let payload: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(&lock_path).unwrap()).unwrap();
    assert_eq!(payload["pid"], std::process::id());
    assert!(review_protocol::timestamp::is_valid_timestamp(
        payload["createdAt"].as_str().unwrap()
    ));
    drop(guard);
    assert!(!lock_path.exists());
}

#[test]
fn contention_times_out_naming_a_foreign_holder_written_as_the_helper_writes_it() {
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("viewed.lock");
    std::fs::write(
        &lock_path,
        "{\"pid\": 4242, \"createdAt\": \"2026-12-07T10:00:00Z\"}\n",
    )
    .unwrap();
    let timing = LockTiming {
        timeout: Duration::from_millis(200),
        ..LockTiming::default()
    };
    let error = acquire_protocol_lock(&lock_path, &timing)
        .expect_err("held")
        .to_string();
    assert!(
        error.contains("viewed.lock")
            && error.contains("pid=4242")
            && error.contains("createdAt=2026-12-07T10:00:00Z"),
        "{error}"
    );
    assert!(
        lock_path.exists(),
        "a fresh foreign lock is honored, never removed"
    );
}

#[test]
fn a_31_second_old_lock_is_evicted_once_and_acquired() {
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("threads.lock");
    let file = std::fs::File::create(&lock_path).unwrap();
    file.set_modified(std::time::SystemTime::now() - Duration::from_secs(31))
        .unwrap();
    let guard =
        acquire_protocol_lock(&lock_path, &LockTiming::default()).expect("stale lock evicted");
    drop(guard);
}

#[test]
fn release_never_unlinks_another_holders_lock() {
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("threads.lock");
    let guard = acquire_protocol_lock(&lock_path, &LockTiming::default()).unwrap();
    std::fs::remove_file(&lock_path).unwrap();
    std::fs::write(
        &lock_path,
        "{\"pid\": 1, \"createdAt\": \"2026-12-07T10:00:00Z\"}\n",
    )
    .unwrap();
    drop(guard);
    assert!(
        lock_path.exists(),
        "the other holder's lock survives our release"
    );
}

#[test]
fn private_writes_are_0600_in_0700_dirs_and_leave_no_temporary_file() {
    use std::os::unix::fs::PermissionsExt;
    let root = tempfile::tempdir().unwrap();
    let review_dir = root.path().join("a/b/review");
    let private_dir = review_dir.join(".ava-review");
    ensure_private_dir_chain(&private_dir, &[&review_dir, &private_dir]).unwrap();
    write_private_atomic(&review_dir.join("threads.json"), b"{}\n").unwrap();
    for directory in [root.path().join("a"), review_dir.clone(), private_dir] {
        assert_eq!(
            std::fs::metadata(&directory).unwrap().permissions().mode() & 0o777,
            0o700,
            "{}",
            directory.display()
        );
    }
    assert_eq!(
        std::fs::metadata(review_dir.join("threads.json"))
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o600
    );
    let leftovers: Vec<_> = std::fs::read_dir(&review_dir)
        .unwrap()
        .filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_string_lossy().ends_with(".tmp"))
        .collect();
    assert!(leftovers.is_empty());
}

#[test]
fn an_existing_0755_review_dir_is_tightened_to_0700() {
    use std::os::unix::fs::PermissionsExt;
    let root = tempfile::tempdir().unwrap();
    let review_dir = root.path().join("review");
    std::fs::create_dir(&review_dir).unwrap();
    std::fs::set_permissions(&review_dir, std::fs::Permissions::from_mode(0o755)).unwrap();
    ensure_private_dir_chain(&review_dir, &[&review_dir]).unwrap();
    assert_eq!(
        std::fs::metadata(&review_dir).unwrap().permissions().mode() & 0o777,
        0o700
    );
}

#[test]
fn a_failed_private_replace_removes_its_temporary_file() {
    let root = tempfile::tempdir().unwrap();
    let target = root.path().join("threads.json");
    std::fs::create_dir(&target).unwrap(); // renaming a file over a directory fails
    assert!(write_private_atomic(&target, b"{}\n").is_err());
    let leftovers: Vec<_> = std::fs::read_dir(root.path())
        .unwrap()
        .filter_map(Result::ok)
        .filter(|entry| {
            entry
                .file_name()
                .to_string_lossy()
                .starts_with(".threads.json.")
        })
        .collect();
    assert!(leftovers.is_empty());
}

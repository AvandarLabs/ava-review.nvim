//! Tests for deleted and renamed file status classification and deduplication.

use review_model::{ChangedFile, FileChangeKind, StreamRow, ViewMode, ViewedState};

use super::super::test_support::{Fakes, create_snapshot, find_file_row};

#[test]
fn deleted_file_reports_deleted_status_diff_flag_and_stream_row() {
    let fakes = Fakes::new(100);
    fakes
        .workspace
        .put_base("src/deleted.rs", "line 1\nline 2\n");
    let mut snapshot = create_snapshot();
    snapshot.files = vec![ChangedFile {
        path: "src/deleted.rs".into(),
        additions: 0,
        deletions: 2,
        viewed: ViewedState::Unviewed,
        status: FileChangeKind::Deleted,
        previous_path: None,
    }];
    fakes.forge.set_snapshot(snapshot);

    let mut session = fakes.open_synced();
    let view = session.view();
    let deleted_row = find_file_row(&view, "src/deleted.rs");
    assert_eq!(deleted_row.status, FileChangeKind::Deleted);
    assert_eq!(deleted_row.previous_path, None);

    let deleted_diff = session.file_diff("src/deleted.rs").unwrap();
    assert!(deleted_diff.is_deleted);
    assert_eq!(deleted_diff.removed.len(), 1);

    let stream = session.stream(ViewMode::Unified).unwrap();
    assert!(stream.rows.iter().any(|row| matches!(
        row,
        StreamRow::File {
            path,
            status: FileChangeKind::Deleted,
            previous_path: None,
            ..
        } if path == "src/deleted.rs"
    )));
}

#[test]
fn renamed_file_deduplicates_old_path_and_reports_previous_path() {
    let fakes = Fakes::new(100);
    fakes.workspace.put_base("src/old.rs", "same\n");
    fakes.workspace.put_disk("src/moved.rs", "same\n");
    fakes.workspace.rename("src/old.rs", "src/moved.rs");
    let mut snapshot = create_snapshot();
    snapshot.files = vec![ChangedFile {
        path: "src/moved.rs".into(),
        additions: 0,
        deletions: 0,
        viewed: ViewedState::Unviewed,
        status: FileChangeKind::Renamed,
        previous_path: None,
    }];
    fakes.forge.set_snapshot(snapshot);

    let mut session = fakes.open_synced();
    let view = session.view();
    assert!(
        !view.files.iter().any(|row| row.path == "src/old.rs"),
        "paired rename source must not duplicate as a separate deleted row"
    );
    let moved_row = find_file_row(&view, "src/moved.rs");
    assert_eq!(moved_row.status, FileChangeKind::Renamed);
    assert_eq!(moved_row.previous_path.as_deref(), Some("src/old.rs"));
    assert!(!session.file_diff("src/moved.rs").unwrap().is_deleted);

    let stream = session.stream(ViewMode::Unified).unwrap();
    assert!(stream.rows.iter().any(|row| matches!(
        row,
        StreamRow::File {
            path,
            status: FileChangeKind::Renamed,
            previous_path: Some(old_path),
            ..
        } if path == "src/moved.rs" && old_path == "src/old.rs"
    )));
}

#[test]
fn local_only_deleted_and_renamed_files_classify_and_deduplicate_old_path() {
    let fakes = Fakes::new(100);
    fakes.workspace.put_base("src/a.rs", "a\n");
    fakes.workspace.put_disk("src/a.rs", "a\n");
    fakes.workspace.put_base("src/local_gone.rs", "bye\n");
    fakes.workspace.put_base("src/local_old.rs", "moved\n");
    fakes.workspace.put_disk("src/local_new.rs", "moved\n");
    fakes
        .workspace
        .rename("src/local_old.rs", "src/local_new.rs");

    let mut session = fakes.open_synced();
    let view = session.refresh_worktree(&[]).unwrap();
    assert!(
        !view.files.iter().any(|row| row.path == "src/local_old.rs"),
        "local rename source should be deduplicated when paired with local_new.rs"
    );

    let gone_row = find_file_row(&view, "src/local_gone.rs");
    assert_eq!(gone_row.status, FileChangeKind::Deleted);
    assert_eq!(gone_row.previous_path, None);

    let renamed_row = find_file_row(&view, "src/local_new.rs");
    assert_eq!(renamed_row.status, FileChangeKind::Renamed);
    assert_eq!(
        renamed_row.previous_path.as_deref(),
        Some("src/local_old.rs")
    );
}

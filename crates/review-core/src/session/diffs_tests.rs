use review_model::{StreamRow, ViewMode};

use super::MAX_DIFF_BYTES;
use super::test_support::Fakes;

/// Fakes where `src/a.rs` changed its second line and `src/b.rs` did not.
fn create_fakes() -> Fakes {
    let fakes = Fakes::new(100);
    fakes.workspace.put_base("src/a.rs", "one\ntwo\n");
    fakes.workspace.put_disk("src/a.rs", "one\n2\n");
    fakes.workspace.put_base("src/b.rs", "b\n");
    fakes.workspace.put_disk("src/b.rs", "b\n");
    fakes
}

#[test]
fn a_file_diff_compares_the_merge_base_with_the_disk() {
    let mut session = create_fakes().open_synced();
    let diff = session.file_diff("src/a.rs").unwrap();
    let added: Vec<u64> = diff.added.iter().map(|line| line.line).collect();
    assert_eq!(added, [2]);
    assert_eq!(diff.removed[0].lines[0].text, "two");
    assert_eq!(diff.base_text.as_deref(), Some("one\ntwo\n"));
}

#[test]
fn only_changed_files_have_diffs() {
    let mut session = create_fakes().open_synced();
    let error = session.file_diff("../../etc/passwd").unwrap_err();
    assert!(
        error
            .to_string()
            .contains("not a file this pull request changes"),
        "{error}"
    );
}

#[test]
fn a_renamed_file_is_compared_with_its_old_name() {
    let fakes = Fakes::new(100);
    fakes.workspace.rename("src/old.rs", "src/a.rs");
    fakes.workspace.put_base("src/old.rs", "same\n");
    fakes.workspace.put_disk("src/a.rs", "same\n");
    let diff = fakes.open_synced().file_diff("src/a.rs").unwrap();
    assert!(diff.added.is_empty() && diff.removed.is_empty(), "{diff:?}");
}

#[test]
fn the_merge_base_is_looked_up_once_per_base_commit() {
    let fakes = create_fakes();
    let mut session = fakes.open_synced();
    session.file_diff("src/a.rs").unwrap();
    session.stream(ViewMode::Unified).unwrap();
    assert_eq!(fakes.workspace.merge_base_calls(), 1);
}

#[test]
fn stream_checks_head_commit_once_across_all_files() {
    let fakes = create_fakes();
    let mut session = fakes.open_synced();
    let calls_before_stream = fakes.workspace.head_commit_calls();
    session.stream(ViewMode::Unified).unwrap();
    assert_eq!(fakes.workspace.head_commit_calls() - calls_before_stream, 1);
}

#[test]
fn moving_head_commit_invalidates_base_cache_and_recomputes_merge_base() {
    let fakes = create_fakes();
    let mut session = fakes.open_synced();
    session.file_diff("src/a.rs").unwrap();
    assert_eq!(fakes.workspace.merge_base_calls(), 1);

    fakes.workspace.set_head_commit("def456");
    session.file_diff("src/a.rs").unwrap();
    assert_eq!(fakes.workspace.merge_base_calls(), 2);

    session.file_diff("src/a.rs").unwrap();
    assert_eq!(fakes.workspace.merge_base_calls(), 2);
}

#[test]
fn the_stream_has_every_file_in_order_with_viewed_files_folded() {
    let stream = create_fakes()
        .open_synced()
        .stream(ViewMode::Split)
        .unwrap();
    let headers: Vec<(&str, bool)> = stream
        .rows
        .iter()
        .filter_map(|row| match row {
            StreamRow::File { path, folded, .. } => Some((path.as_str(), *folded)),
            _ => None,
        })
        .collect();
    assert_eq!(headers, [("src/a.rs", true), ("src/b.rs", false)]);
    assert_eq!(stream.mode, ViewMode::Split);
}

#[test]
fn diffs_wait_for_the_first_sync() {
    let error = create_fakes().open().stream(ViewMode::Unified).unwrap_err();
    assert!(error.to_string().contains("not synced"), "{error}");
}

#[test]
fn a_merge_base_failure_fails_the_stream() {
    let fakes = create_fakes();
    let mut session = fakes.open_synced();
    fakes
        .workspace
        .fail_with(Some("fetching the base commit failed"));
    let error = session.stream(ViewMode::Unified).unwrap_err();
    assert!(error.to_string().contains("fetching"), "{error}");
}

#[test]
fn a_file_too_large_on_disk_is_refused() {
    let fakes = create_fakes();
    fakes
        .workspace
        .put_disk("src/a.rs", &"x".repeat(MAX_DIFF_BYTES + 1));
    let error = fakes.open_synced().file_diff("src/a.rs").unwrap_err();
    assert!(error.to_string().contains("too large to show"), "{error}");
}

#[test]
fn a_file_at_the_size_limit_is_still_shown() {
    let fakes = Fakes::new(100);
    fakes
        .workspace
        .put_disk("src/a.rs", &"x".repeat(MAX_DIFF_BYTES));
    let diff = fakes.open_synced().file_diff("src/a.rs").unwrap();
    assert_eq!(diff.added.len(), 1);
}

#[test]
fn a_base_too_large_to_show_is_refused_without_rereading() {
    let fakes = create_fakes();
    fakes
        .workspace
        .put_base("src/a.rs", &"x".repeat(MAX_DIFF_BYTES + 1));
    let mut session = fakes.open_synced();
    let first_error = session.file_diff("src/a.rs").unwrap_err();
    assert!(
        first_error.to_string().contains("too large to show"),
        "{first_error}"
    );
    let calls_after_first = fakes.workspace.file_at_calls();
    assert_eq!(calls_after_first, 1);

    let second_error = session.file_diff("src/a.rs").unwrap_err();
    assert!(
        second_error.to_string().contains("too large to show"),
        "{second_error}"
    );
    assert_eq!(fakes.workspace.file_at_calls(), calls_after_first);
}

#[test]
fn the_stream_notes_a_file_too_large_to_show_and_goes_on() {
    let fakes = create_fakes();
    fakes
        .workspace
        .put_disk("src/a.rs", &"x".repeat(MAX_DIFF_BYTES + 1));
    let stream = fakes.open_synced().stream(ViewMode::Unified).unwrap();
    let notes: Vec<(&str, &str)> = stream
        .rows
        .iter()
        .filter_map(|row| match row {
            StreamRow::Note { path, text } => Some((path.as_str(), text.as_str())),
            _ => None,
        })
        .collect();
    assert_eq!(notes.len(), 2, "{notes:?}");
    assert_eq!(notes[0].0, "src/a.rs");
    assert!(notes[0].1.contains("too large to show"), "{notes:?}");
    assert_eq!(notes[1], ("src/b.rs", "no changes against the base"));
}

#[test]
fn stream_with_progress_reports_zero_and_each_file_in_order() {
    let fakes = create_fakes();
    let mut session = fakes.open_synced();
    let mut reported = Vec::new();
    let stream = session
        .stream_with_progress(ViewMode::Unified, |completed, total, path| {
            reported.push((completed, total, path.to_owned()));
        })
        .unwrap();
    assert_eq!(stream.mode, ViewMode::Unified);
    assert_eq!(
        reported,
        vec![
            (0, 2, String::new()),
            (1, 2, "src/a.rs".to_owned()),
            (2, 2, "src/b.rs".to_owned()),
        ]
    );
}

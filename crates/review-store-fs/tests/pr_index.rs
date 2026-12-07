//! The offline PR-number lookup uses a private versioned index.

use review_store_fs::{PrIndexRecord, build_pr_index_path, read_pr_index, write_pr_index};

#[test]
fn the_pr_index_lowercases_owner_and_repo_and_round_trips() {
    let root = tempfile::tempdir().unwrap();
    let record = PrIndexRecord {
        version: 1,
        review_dir: "/s/r".into(),
        worktree: "/w".into(),
        repo_key: "octo/widgets".into(),
        branch: "pr-7".into(),
        comparison: "origin/main".into(),
        updated_at: "2026-12-07T10:00:00Z".into(),
    };
    write_pr_index(root.path(), "Octo", "Widgets", 7, &record).unwrap();
    assert!(
        root.path()
            .join(".ava-review/prs/octo/widgets/pr-7.json")
            .is_file()
    );
    assert!(
        !root
            .path()
            .join(".ava-review/prs/octo/widgets/pr-7.lock")
            .exists()
    );
    assert_eq!(
        read_pr_index(root.path(), "OCTO", "widgets", 7).unwrap(),
        Some(record)
    );
}

#[test]
fn a_newer_pr_index_is_refused_and_unsafe_components_are_rejected() {
    let root = tempfile::tempdir().unwrap();
    let path = build_pr_index_path(root.path(), "octo", "widgets", 7).unwrap();
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(&path, "{\"version\": 2}\n").unwrap();
    assert!(
        read_pr_index(root.path(), "octo", "widgets", 7)
            .unwrap_err()
            .to_string()
            .contains("version 2")
    );
    assert!(build_pr_index_path(root.path(), "..", "widgets", 7).is_err());
}

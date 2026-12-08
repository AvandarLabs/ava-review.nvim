use review_model::{FileChangeKind, FileRow, GuideProgress, Origin, ThreadState, ViewedState};
use review_protocol::documents::guide::{GuideFile, GuideGroup};

use super::*;
use crate::{fakes::github_thread, tree::create_file_tree_from_paths};

fn row(path: &str, viewed: ViewedState) -> FileRow {
    FileRow {
        path: path.into(),
        additions: 1,
        deletions: 0,
        viewed,
        threads: 0,
        is_modified: false,
        local_threads: 0,
        is_local_only: true,
        status: FileChangeKind::Modified,
        previous_path: None,
    }
}

fn group(n: u64, kind: &str, paths: &[&str]) -> GuideGroup {
    GuideGroup {
        n,
        kind: kind.into(),
        ticket: None,
        name: kind.into(),
        orient: String::new(),
        files: paths
            .iter()
            .map(|path| GuideFile {
                path: (*path).into(),
                tag: "file note".into(),
            })
            .collect(),
    }
}

#[test]
fn guide_order_progress_and_open_thread_counts_follow_live_rows() {
    let guide = GuideDocument {
        version: 1,
        comparison: "develop".into(),
        generated_at: "2026-12-07T00:00:00Z".into(),
        groups: vec![
            group(3, "feature", &["b.rs", "a.rs", "gone.rs"]),
            group(1, "generated", &["Cargo.lock"]),
        ],
    };
    let files = [
        row("z.rs", ViewedState::Unviewed),
        row("b.rs", ViewedState::Dismissed),
        row("Cargo.lock", ViewedState::Viewed),
        row("d.rs", ViewedState::Unviewed),
        row("a.rs", ViewedState::Viewed),
    ];
    let tree = create_file_tree_from_paths(files.iter().map(|file| file.path.as_str()));
    let pr = github_thread("pr", "b.rs");
    let mut local = github_thread("local", "b.rs");
    local.origin = Origin::Local;
    let mut resolved = github_thread("resolved", "b.rs");
    resolved.state = ThreadState::Resolved;
    let view = build_guide_view(&guide, &files, &tree, &[pr, local, resolved]);
    assert_eq!(
        view.progress,
        GuideProgress {
            viewed: 1,
            total: 2
        }
    );
    assert_eq!(view.not_in_guide, ["d.rs", "z.rs"]);
    assert_eq!(view.no_longer_changed, 1);
    assert_eq!(view.groups[0].n, 3);
    let group = &view.groups[0];
    assert_eq!(
        group
            .files
            .iter()
            .map(|file| file.path.as_str())
            .collect::<Vec<_>>(),
        ["b.rs", "a.rs", "gone.rs"]
    );
    assert_eq!(
        (
            group.files[0].open_local_threads,
            group.files[0].open_pr_threads
        ),
        (1, 1)
    );
    assert!(!group.files[2].is_changed);
    assert!(view.groups[1].is_generated);
    assert_eq!(view.groups[1].reviewable_count, 0);
    assert_eq!(view.groups[1].viewed_count, 1);
}

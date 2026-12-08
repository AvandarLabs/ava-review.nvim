//! Join guide ordering with the live review's files, viewed states and open threads.

use std::collections::{BTreeMap, BTreeSet};

use review_model::{
    FileRow, GuideFileView, GuideGroupView, GuideProgress, GuideView, Origin, Thread, ThreadState,
    TreeRow, ViewedState,
};
use review_protocol::documents::guide::{GuideDocument, GuideGroup};

#[derive(Clone, Copy, Default)]
struct OpenThreads {
    local: usize,
    pr: usize,
}

/// Builds ordered review groups from the current roster and open threads.
pub fn build_guide_view(
    guide: &GuideDocument,
    files: &[FileRow],
    tree: &[TreeRow],
    threads: &[Thread],
) -> GuideView {
    let changed = files
        .iter()
        .map(|file| (file.path.as_str(), file.viewed))
        .collect();
    let counts = count_open_threads(threads);
    let groups: Vec<_> = guide
        .groups
        .iter()
        .map(|group| build_group_view(group, &changed, &counts))
        .collect();
    let guided_paths: BTreeSet<_> = groups
        .iter()
        .flat_map(|group| group.files.iter().map(|file| file.path.as_str()))
        .collect();
    let not_in_guide = tree
        .iter()
        .filter_map(|row| files.get(row.file?))
        .filter(|file| !guided_paths.contains(file.path.as_str()))
        .map(|file| file.path.clone())
        .collect();
    let no_longer_changed = groups
        .iter()
        .flat_map(|group| &group.files)
        .filter(|file| !file.is_changed)
        .count();
    let progress = count_progress(&groups);
    GuideView {
        comparison: guide.comparison.clone(),
        generated_at: guide.generated_at.clone(),
        groups,
        not_in_guide,
        no_longer_changed,
        progress,
    }
}

fn count_progress(groups: &[GuideGroupView]) -> GuideProgress {
    groups.iter().filter(|group| !group.is_generated).fold(
        GuideProgress {
            viewed: 0,
            total: 0,
        },
        |progress, group| GuideProgress {
            viewed: progress.viewed + group.viewed_count,
            total: progress.total + group.reviewable_count,
        },
    )
}

fn build_group_view(
    group: &GuideGroup,
    changed: &BTreeMap<&str, ViewedState>,
    counts: &BTreeMap<&str, OpenThreads>,
) -> GuideGroupView {
    let files: Vec<_> = group
        .files
        .iter()
        .map(|file| {
            let open = counts.get(file.path.as_str()).copied().unwrap_or_default();
            GuideFileView {
                path: file.path.clone(),
                tag: file.tag.clone(),
                is_changed: changed.contains_key(file.path.as_str()),
                open_local_threads: open.local,
                open_pr_threads: open.pr,
            }
        })
        .collect();
    let is_generated = group.is_generated();
    let viewed_count = files
        .iter()
        .filter(|file| changed.get(file.path.as_str()) == Some(&ViewedState::Viewed))
        .count();
    let reviewable_count = if is_generated {
        0
    } else {
        files.iter().filter(|file| file.is_changed).count()
    };
    GuideGroupView {
        n: group.n,
        name: group.name.clone(),
        kind: group.kind.clone(),
        ticket: group.ticket.clone(),
        orient: group.orient.clone(),
        is_generated,
        viewed_count,
        reviewable_count,
        files,
    }
}

fn count_open_threads(threads: &[Thread]) -> BTreeMap<&str, OpenThreads> {
    let mut counts = BTreeMap::<_, OpenThreads>::new();
    for thread in threads
        .iter()
        .filter(|thread| thread.state == ThreadState::Open)
    {
        if let Some(path) = thread.anchor.file.as_deref() {
            let count = counts.entry(path).or_default();
            match thread.origin {
                Origin::Local => count.local += 1,
                Origin::Github => count.pr += 1,
            }
        }
    }
    counts
}

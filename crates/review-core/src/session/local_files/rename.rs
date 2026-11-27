//! Pure path-rename and refresh-digest helpers for local worktree files.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::reanchor::collect_changed_digest_paths;

/// One repository-relative file or directory rename reported by a frontend.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PathRename {
    /// Previous repository-relative path.
    pub old_path: String,
    /// New repository-relative path.
    pub new_path: String,
}

/// Rewrites `path` when it equals `rename.old_path` or sits inside the
/// `rename.old_path/` directory prefix.
#[must_use]
pub fn rewrite_renamed_path(path: &str, rename: &PathRename) -> Option<String> {
    if path == rename.old_path {
        return Some(rename.new_path.clone());
    }
    let suffix = path
        .strip_prefix(rename.old_path.as_str())
        .and_then(|rest| rest.strip_prefix('/'))?;
    Some(format!("{}/{suffix}", rename.new_path))
}

pub(super) fn apply_renames_to_path(path: &str, renames: &[PathRename]) -> Option<String> {
    let mut current: Option<String> = None;
    for rename in renames {
        let candidate = current.as_deref().unwrap_or(path);
        if let Some(updated) = rewrite_renamed_path(candidate, rename) {
            current = Some(updated);
        }
    }
    current
}

pub(super) fn collect_refresh_changed_paths(
    previous_digests: Option<&BTreeMap<String, u64>>,
    current_digests: &BTreeMap<String, u64>,
    renames: &[PathRename],
) -> (Vec<String>, Vec<String>) {
    let Some(previous) = previous_digests else {
        return (collect_rename_paths(renames), Vec::new());
    };
    let changed = collect_changed_digest_paths(previous, current_digests);
    let edited = changed
        .iter()
        .filter(|path| previous.contains_key(*path))
        .cloned()
        .collect();
    (changed, edited)
}

fn collect_rename_paths(renames: &[PathRename]) -> Vec<String> {
    let mut paths = BTreeSet::new();
    for rename in renames {
        paths.insert(rename.old_path.clone());
        paths.insert(rename.new_path.clone());
    }
    paths.into_iter().collect()
}

//! Pure path-rename and refresh-digest helpers for local worktree files.

use std::collections::{BTreeMap, BTreeSet};

use anyhow::Result;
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

/// Applies `renames` in order to `path`, returning `Some(updated_path)` if any
/// rename matched or `None` when `path` is unaffected.
///
/// Called by `ReviewSession::migrate_renames` and
/// `ReviewSession::rewrite_collapsed_directories`.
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

/// Computes `(changed_paths, edited_paths)` for a worktree refresh from
/// `previous_digests`, `current_digests`, and `renames`.
///
/// `changed_paths` lists every path whose digest changed (or the renamed paths
/// when no baseline digests exist yet); `edited_paths` narrows that to paths
/// already present in `previous_digests`. Called by
/// `ReviewSession::refresh_worktree`.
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
    renames
        .iter()
        .flat_map(|rename| [rename.old_path.as_str(), rename.new_path.as_str()])
        .collect::<BTreeSet<_>>()
        .into_iter()
        .map(str::to_owned)
        .collect()
}

impl super::ReviewSession {
    pub(super) fn migrate_shared_renames(
        &mut self,
        renames: &[PathRename],
    ) -> Result<(bool, bool, bool)> {
        use review_protocol::delta::{threads::ThreadsDelta, viewed::ViewedDelta};
        if renames.is_empty() {
            return Ok((false, false, false));
        }
        let original_threads = self.protocol.threads.clone();
        let original_viewed = self.protocol.viewed.clone();
        for rename in renames {
            self.apply_protocol_threads(&ThreadsDelta::RenameFile {
                from: rename.old_path.clone(),
                to: rename.new_path.clone(),
            })?;
        }
        self.apply_protocol_viewed(&ViewedDelta::RenameUncontestedKeys(
            renames
                .iter()
                .map(|rename| (rename.old_path.clone(), rename.new_path.clone()))
                .collect(),
        ))?;
        let collapsed = self.rewrite_collapsed_directories(renames);
        Ok((
            self.protocol.threads != original_threads,
            self.protocol.viewed != original_viewed,
            collapsed,
        ))
    }
}

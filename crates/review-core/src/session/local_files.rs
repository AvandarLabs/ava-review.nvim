//! Local worktree file merging, rename migration, and immediate worktree refresh.

mod rename;

use std::collections::{BTreeMap, BTreeSet};

use anyhow::Result;
use review_diff::{FileText, create_file_diff_view_from_texts};
use review_model::{ChangedFile, Event, FileChangeKind, Origin, SessionView, ViewedState};

use super::ReviewSession;
use super::diffs::MAX_DIFF_BYTES;
use crate::reanchor::{hash_bounded_file_bytes, validate_safe_relative_path};
use rename::{apply_renames_to_path, collect_refresh_changed_paths};

pub use rename::PathRename;

impl ReviewSession {
    /// Returns every pull-request file (`is_local_only = false`) followed by
    /// local-only worktree files (`is_local_only = true`).
    pub(super) fn effective_files(&self) -> Vec<(ChangedFile, bool)> {
        let pr_files = self.active_pr_files().iter().map(|file| {
            let mut pr_file = file.clone();
            if let Some(old_path) = self.base_cache.renamed_from.get(&pr_file.path) {
                pr_file.status = FileChangeKind::Renamed;
                pr_file.previous_path = Some(old_path.clone());
            }
            pr_file.viewed = self.viewed_state(&pr_file);
            (pr_file, false)
        });
        let local_files = self.local_files.iter().map(|file| {
            let mut local_file = file.clone();
            local_file.viewed = self
                .saved
                .local
                .local_viewed
                .get(&file.path)
                .copied()
                .unwrap_or(ViewedState::Unviewed);
            local_file.viewed = self.viewed_state(&local_file);
            (local_file, true)
        });
        pr_files.chain(local_files).collect()
    }

    /// Returns whether `path` is present in either `saved.files` or `local_files`.
    pub(super) fn has_effective_file(&self, path: &str) -> bool {
        self.active_pr_files().iter().any(|file| file.path == path)
            || self.local_files.iter().any(|file| file.path == path)
    }

    /// Returns whether `path` exists only in `local_files` and not `saved.files`.
    pub(super) fn is_local_only_file(&self, path: &str) -> bool {
        !self.active_pr_files().iter().any(|file| file.path == path)
            && self.local_files.iter().any(|file| file.path == path)
    }

    fn active_pr_files(&self) -> &[ChangedFile] {
        if self.ports.protocol.is_some() && !self.is_linked() {
            &[]
        } else {
            &self.saved.files
        }
    }

    /// Recomputes `local_files` from the worktree delta since `merge_base` so
    /// session views and diffs include current local-only changes.
    ///
    /// Returns `true` when the local changed-file list differs from the previous
    /// snapshot, or `false` when unchanged or no base commit is available.
    pub(super) fn refresh_local_files(&mut self) -> bool {
        if !self.has_active_base() || self.prepare_base().is_err() {
            return false;
        }
        let Ok(changed_paths) = self.comparison_file_paths() else {
            return false;
        };
        let saved_paths: BTreeSet<String> = self
            .active_pr_files()
            .iter()
            .map(|file| file.path.clone())
            .collect();
        let paired_rename_sources =
            self.collect_paired_rename_sources(&saved_paths, &changed_paths);
        let mut next_local_files = Vec::new();
        let mut active_local_paths = BTreeSet::new();
        for path in changed_paths {
            if saved_paths.contains(&path) || paired_rename_sources.contains(&path) {
                continue;
            }
            active_local_paths.insert(path.clone());
            next_local_files.push(self.build_local_changed_file(&path));
        }
        self.local_file_counts
            .retain(|path, _| active_local_paths.contains(path));
        let did_change = self.local_files != next_local_files;
        self.local_files = next_local_files;
        did_change
    }

    fn collect_paired_rename_sources(
        &self,
        saved_paths: &BTreeSet<String>,
        changed_paths: &[String],
    ) -> BTreeSet<String> {
        let changed_set: BTreeSet<&str> = changed_paths.iter().map(String::as_str).collect();
        self.base_cache
            .renamed_from
            .iter()
            .filter(|(new_path, old_path)| {
                (saved_paths.contains(*new_path) || changed_set.contains(new_path.as_str()))
                    && !saved_paths.contains(*old_path)
                    && self
                        .ports
                        .workspace
                        .file_on_disk(old_path)
                        .ok()
                        .flatten()
                        .is_none()
            })
            .map(|(_, old_path)| old_path.clone())
            .collect()
    }

    /// Applies frontend-reported `renames` to local review state, refreshes the
    /// worktree file list, git status, and local thread anchors, publishes any
    /// resulting session events, and returns the updated [`SessionView`].
    pub fn refresh_worktree(&mut self, renames: &[PathRename]) -> Result<SessionView> {
        self.ensure_protocol_writable()?;
        for rename in renames {
            validate_safe_relative_path(&rename.old_path)?;
            validate_safe_relative_path(&rename.new_path)?;
        }
        let (did_migrate_threads, did_migrate_local, did_migrate_collapsed) =
            if self.ports.protocol.is_some() {
                self.migrate_shared_renames(renames)?
            } else {
                self.migrate_renames(renames)
            };
        if did_migrate_threads || did_migrate_local || did_migrate_collapsed {
            self.split_and_save_threads()?;
        }
        self.invalidate_base_renames();
        self.local_file_counts.clear();
        let did_local_files_change = self.refresh_local_files();
        let current_digests = self.collect_worktree_digests();
        let (changed_paths, edited_paths) =
            collect_refresh_changed_paths(self.disk_digests.as_ref(), &current_digests, renames);
        if !edited_paths.is_empty() && self.dismiss_edited_local_viewed(&edited_paths)? {
            self.refresh_local_files();
        }
        self.disk_digests = Some(current_digests);
        let did_reanchor = if changed_paths.is_empty() {
            false
        } else {
            self.reanchor_and_save_local_threads(&changed_paths)?
        };
        let status = self.current_worktree_status();
        let view = self.view_with_status(&status);
        self.emit_refresh_events(
            &view,
            &status,
            &changed_paths,
            did_local_files_change,
            did_migrate_threads || did_reanchor,
        );
        Ok(view)
    }

    fn migrate_shared_renames(&mut self, renames: &[PathRename]) -> Result<(bool, bool, bool)> {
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

    /// Transitions any local-only `Viewed` file in `changed_paths` to `Dismissed`
    /// and expands only the collapsed ancestor directories needed to reveal it.
    pub(super) fn dismiss_edited_local_viewed(&mut self, changed_paths: &[String]) -> Result<bool> {
        if self.ports.protocol.is_some() {
            return self.dismiss_protocol_viewed(changed_paths);
        }
        let mut dismissed_paths = Vec::new();
        for path in changed_paths {
            if self.is_local_only_file(path)
                && self.saved.local.local_viewed.get(path) == Some(&ViewedState::Viewed)
            {
                self.saved
                    .local
                    .local_viewed
                    .insert(path.clone(), ViewedState::Dismissed);
                dismissed_paths.push(path.clone());
            }
        }
        if dismissed_paths.is_empty() {
            return Ok(false);
        }
        self.saved.local.collapsed_dirs = crate::collapsed::create_collapsed_dirs_after_dismiss(
            &self.saved.local.collapsed_dirs,
            &dismissed_paths,
        );
        self.ports.store.save(&self.saved)?;
        Ok(true)
    }

    /// Promotes `local_viewed` entries for files newly present in `incoming_files`
    /// into `queued_viewed`, removing adopted entries from `local_viewed`.
    pub(super) fn promote_adopted_local_viewed(&mut self, incoming_files: &[ChangedFile]) -> bool {
        let mut did_promote = false;
        for file in incoming_files {
            if let Some(state) = self.saved.local.local_viewed.remove(&file.path)
                && state == ViewedState::Viewed
            {
                self.saved
                    .registry
                    .queued_viewed
                    .insert(file.path.clone(), true);
                did_promote = true;
            }
        }
        did_promote
    }

    /// Drops `local_viewed` entries for paths that are no longer in `local_files`.
    pub(super) fn prune_stale_local_viewed(&mut self) {
        let active_local: BTreeSet<&str> = self
            .local_files
            .iter()
            .map(|file| file.path.as_str())
            .collect();
        self.saved
            .local
            .local_viewed
            .retain(|path, _| active_local.contains(path.as_str()));
    }

    fn build_local_changed_file(&mut self, path: &str) -> ChangedFile {
        let disk_bytes = self.comparison_current_bytes(path).ok().flatten();
        let is_deleted = disk_bytes.is_none();
        let digest = disk_bytes
            .as_deref()
            .map_or(0, |bytes| hash_bounded_file_bytes(bytes, MAX_DIFF_BYTES));
        let (additions, deletions) = if let Some(&(cached_digest, counts)) =
            self.local_file_counts.get(path)
            && cached_digest == digest
            && self.scope_kind() != review_protocol::addressing::ScopeKind::Working
        {
            counts
        } else {
            let counts = self.compute_local_file_counts(path, disk_bytes);
            self.local_file_counts
                .insert(path.to_owned(), (digest, counts));
            counts
        };
        let (status, previous_path) = self.classify_local_file_change(path, is_deleted);
        let viewed = self
            .saved
            .local
            .local_viewed
            .get(path)
            .copied()
            .unwrap_or(ViewedState::Unviewed);
        ChangedFile {
            path: path.to_owned(),
            additions,
            deletions,
            viewed,
            status,
            previous_path,
        }
    }

    fn classify_local_file_change(
        &mut self,
        path: &str,
        is_deleted: bool,
    ) -> (FileChangeKind, Option<String>) {
        if is_deleted {
            return (FileChangeKind::Deleted, None);
        }
        if let Some(old_path) = self.base_cache.renamed_from.get(path).cloned() {
            return (FileChangeKind::Renamed, Some(old_path));
        }
        if self
            .base_text_after_prepare(path)
            .is_ok_and(|base| base.is_missing())
        {
            return (FileChangeKind::Added, None);
        }
        (FileChangeKind::Modified, None)
    }

    fn compute_local_file_counts(&mut self, path: &str, disk_bytes: Option<Vec<u8>>) -> (u64, u64) {
        if disk_bytes
            .as_deref()
            .is_some_and(|bytes| bytes.len() > MAX_DIFF_BYTES)
        {
            return (0, 0);
        }
        let Ok(base_text) = self.base_text_after_prepare(path) else {
            return (0, 0);
        };
        let current_text = FileText::from_bytes(disk_bytes);
        if base_text.is_binary() || current_text.is_binary() {
            return (0, 0);
        }
        let diff = create_file_diff_view_from_texts(path, &base_text, &current_text);
        let additions = u64::try_from(diff.added.len()).unwrap_or(u64::MAX);
        let deletions = diff
            .removed
            .iter()
            .map(|block| u64::try_from(block.lines.len()).unwrap_or(u64::MAX))
            .sum();
        (additions, deletions)
    }

    fn migrate_renames(&mut self, renames: &[PathRename]) -> (bool, bool, bool) {
        if renames.is_empty() {
            return (false, false, false);
        }
        let mut did_migrate_threads = false;
        for thread in &mut self.threads {
            if thread.origin == Origin::Local
                && let Some(path) = thread.anchor.file.as_deref()
                && let Some(updated) = apply_renames_to_path(path, renames)
            {
                thread.anchor.file = Some(updated);
                did_migrate_threads = true;
            }
        }
        let mut did_migrate_viewed = false;
        let mut updated_viewed = BTreeMap::new();
        for (path, state) in std::mem::take(&mut self.saved.local.local_viewed) {
            if let Some(updated) = apply_renames_to_path(&path, renames) {
                updated_viewed.insert(updated, state);
                did_migrate_viewed = true;
            } else {
                updated_viewed.insert(path, state);
            }
        }
        self.saved.local.local_viewed = updated_viewed;
        let did_migrate_collapsed = self.rewrite_collapsed_directories(renames);
        (
            did_migrate_threads,
            did_migrate_viewed,
            did_migrate_collapsed,
        )
    }

    fn rewrite_collapsed_directories(&mut self, renames: &[PathRename]) -> bool {
        let mut did_change = false;
        let mut updated = BTreeSet::new();
        for path in std::mem::take(&mut self.saved.local.collapsed_dirs) {
            if let Some(rewritten) = apply_renames_to_path(&path, renames) {
                updated.insert(rewritten);
                did_change = true;
            } else {
                updated.insert(path);
            }
        }
        self.saved.local.collapsed_dirs = updated;
        did_change
    }

    fn emit_refresh_events(
        &mut self,
        view: &SessionView,
        status: &review_model::WorktreeStatus,
        changed_paths: &[String],
        did_local_files_change: bool,
        did_threads_change: bool,
    ) {
        if did_threads_change {
            self.publish(&Event::ThreadsChanged {
                view: Box::new(view.clone()),
            });
        }
        if !changed_paths.is_empty() || did_local_files_change {
            self.publish(&Event::FilesChanged {
                paths: changed_paths.to_vec(),
                view: Box::new(view.clone()),
            });
        } else if self
            .last_worktree_status
            .as_ref()
            .is_some_and(|previous| previous != status)
        {
            self.publish(&Event::WorktreeStatusChanged {
                view: Box::new(view.clone()),
            });
        } else {
            self.last_worktree_status = Some(status.clone());
        }
    }
}

#[cfg(test)]
mod status_tests;
#[cfg(test)]
mod tests;

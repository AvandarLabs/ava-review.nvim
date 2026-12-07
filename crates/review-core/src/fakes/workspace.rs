//! The in-memory [`Workspace`] fake: a checkout with files at the merge base,
//! files on disk, and renames.

use std::collections::{BTreeSet, HashMap};
use std::sync::{Arc, Mutex, MutexGuard};

use anyhow::Result;
use review_model::{PullRequest, WorktreeStatus};
use review_protocol::{addressing::ScopeKind, identity::AddressInputs};

use crate::ports::{DiskHash, FastForwardOutcome};

mod port;

/// The merge base a [`FakeWorkspace`] reports for any base commit.
pub const FAKE_MERGE_BASE: &str = "merge000";

const DEFAULT_HEAD_COMMIT: &str = "abc123";

#[derive(Debug, Default)]
struct WorkspaceState {
    commits: HashMap<String, HashMap<String, Vec<u8>>>,
    disk: HashMap<String, Vec<u8>>,
    index: HashMap<String, Vec<u8>>,
    protocol_address: Option<AddressInputs>,
    protocol_branch: Option<String>,
    scope_files: HashMap<ScopeKind, Vec<String>>,
    disk_hashes: HashMap<String, DiskHash>,
    base_ref_fetches: HashMap<String, Result<String, String>>,
    base_ref_calls: Vec<String>,
    renames: Vec<(String, String)>,
    merge_base_calls: usize,
    file_at_calls: usize,
    failure: Option<String>,
    list_changed_failure: Option<String>,
    disk_read_failures: HashMap<String, String>,
    head_commit: Option<String>,
    head_commit_calls: usize,
    ref_shas: HashMap<String, String>,
    status_remote_shas: Vec<Option<String>>,
    status_override: Option<WorktreeStatus>,
    push_failure: Option<String>,
    pushed_refs: Vec<(String, String)>,
    pushed_prs: Vec<PullRequest>,
    fast_forward_override: Option<std::result::Result<FastForwardOutcome, String>>,
}

impl WorkspaceState {
    fn current_head_commit(&self) -> String {
        self.head_commit
            .clone()
            .unwrap_or_else(|| DEFAULT_HEAD_COMMIT.to_owned())
    }
}

/// A checkout held in memory, for session and server tests.
///
/// It holds files at the merge base, files on disk, and renames. Clones share
/// state, so a test keeps one to fill and inspect while the session holds
/// another.
#[derive(Debug, Clone, Default)]
pub struct FakeWorkspace {
    state: Arc<Mutex<WorkspaceState>>,
}

impl FakeWorkspace {
    /// Override the Git-derived protocol address inputs.
    pub fn set_address_inputs(&self, inputs: AddressInputs) {
        self.lock().protocol_address = Some(inputs);
    }

    /// Change the branch label returned by the next protocol probe.
    pub fn set_branch_input(&self, branch: &str) {
        self.lock().protocol_branch = Some(branch.into());
    }

    /// Add a file to the stage-zero index.
    pub fn put_index(&self, path: &str, bytes: impl Into<Vec<u8>>) {
        self.lock().index.insert(path.into(), bytes.into());
    }

    /// Set the files for a particular comparison scope.
    pub fn set_scope_files(&self, scope: ScopeKind, files: Vec<String>) {
        self.lock().scope_files.insert(scope, files);
    }

    /// Override a path's synthetic hash or supply a hash warning.
    pub fn set_disk_hash(&self, path: &str, hash: DiskHash) {
        self.lock().disk_hashes.insert(path.into(), hash);
    }

    /// Set the result of attempting to fetch this named base ref.
    pub fn set_base_ref_fetch(&self, name: &str, outcome: Result<String, String>) {
        self.lock().base_ref_fetches.insert(name.into(), outcome);
    }

    /// The base tracking refs requested by the engine.
    #[must_use]
    pub fn fetch_base_ref_calls(&self) -> Vec<String> {
        self.lock().base_ref_calls.clone()
    }

    /// Puts `text` at `path` in the merge base.
    pub fn put_base(&self, path: &str, text: &str) {
        self.put_at(FAKE_MERGE_BASE, path, text);
    }

    /// Puts `text` at `path` for `commit`.
    pub fn put_at(&self, commit: &str, path: &str, text: &str) {
        self.lock()
            .commits
            .entry(commit.to_owned())
            .or_default()
            .insert(path.to_owned(), text.as_bytes().to_vec());
    }

    /// Puts `text` at `path` on disk.
    pub fn put_disk(&self, path: &str, text: &str) {
        self.write_disk(path, text.as_bytes());
    }

    /// Writes raw `bytes` at `path` on disk.
    pub fn write_disk(&self, path: &str, bytes: impl Into<Vec<u8>>) {
        self.lock().disk.insert(path.to_owned(), bytes.into());
    }

    /// Removes `path` from disk if present.
    pub fn remove_disk(&self, path: &str) {
        self.lock().disk.remove(path);
    }

    /// Records that `old_path` was renamed to `new_path` since the merge base.
    pub fn rename(&self, old_path: &str, new_path: &str) {
        self.lock()
            .renames
            .push((old_path.to_owned(), new_path.to_owned()));
    }

    /// Sets the `HEAD` commit SHA reported by [`Workspace::head_commit`].
    pub fn set_head_commit(&self, sha: &str) {
        self.lock().head_commit = Some(sha.to_owned());
    }

    /// Sets the commit SHA reported by [`Workspace::resolve_ref`] for `reference`.
    pub fn set_ref_sha(&self, reference: &str, sha: &str) {
        self.lock()
            .ref_shas
            .insert(reference.to_owned(), sha.to_owned());
    }

    /// Overrides what [`Workspace::worktree_status`] returns, or clears the
    /// override when `None`.
    pub fn set_worktree_status(&self, status: Option<WorktreeStatus>) {
        self.lock().status_override = status;
    }

    /// Overrides what [`Workspace::fast_forward_to`] returns, or restores
    /// default fast-forward behavior when `None`.
    pub fn set_fast_forward_outcome(
        &self,
        outcome: Option<std::result::Result<FastForwardOutcome, String>>,
    ) {
        self.lock().fast_forward_override = outcome;
    }

    /// Makes [`Workspace::push_head`] fail with `message`, or succeed again
    /// when `None`.
    pub fn fail_push_with(&self, message: Option<&str>) {
        self.lock().push_failure = message.map(str::to_owned);
    }

    /// Every `(head_ref, head_commit)` pushed through [`Workspace::push_head`].
    #[must_use]
    pub fn pushed_refs(&self) -> Vec<(String, String)> {
        self.lock().pushed_refs.clone()
    }

    /// Every [`PullRequest`] passed to [`Workspace::push_head`].
    #[must_use]
    pub fn pushed_prs(&self) -> Vec<PullRequest> {
        self.lock().pushed_prs.clone()
    }

    /// Makes finding the merge base fail with `message`, or succeed again
    /// with `None`.
    pub fn fail_with(&self, message: Option<&str>) {
        self.lock().failure = message.map(str::to_owned);
    }

    /// Makes `list_changed_files_since` fail with `message`, or succeed again
    /// with `None`.
    pub fn fail_list_changed_with(&self, message: Option<&str>) {
        self.lock().list_changed_failure = message.map(str::to_owned);
    }

    /// Makes `file_on_disk(path)` fail with `message`, or succeed again with
    /// `None`.
    pub fn fail_disk_read_with(&self, path: &str, message: Option<&str>) {
        let mut state = self.lock();
        if let Some(reason) = message {
            state
                .disk_read_failures
                .insert(path.to_owned(), reason.to_owned());
        } else {
            state.disk_read_failures.remove(path);
        }
    }

    /// How many times the merge base was looked up.
    #[must_use]
    pub fn merge_base_calls(&self) -> usize {
        self.lock().merge_base_calls
    }

    /// How many times a commit file was read via [`Workspace::file_at`].
    #[must_use]
    pub fn file_at_calls(&self) -> usize {
        self.lock().file_at_calls
    }

    /// How many times `HEAD` was looked up via [`Workspace::head_commit`].
    #[must_use]
    pub fn head_commit_calls(&self) -> usize {
        self.lock().head_commit_calls
    }

    /// Every `remote_head_sha` argument passed to [`Workspace::worktree_status`].
    #[must_use]
    pub fn status_remote_shas(&self) -> Vec<Option<String>> {
        self.lock().status_remote_shas.clone()
    }

    fn lock(&self) -> MutexGuard<'_, WorkspaceState> {
        self.state
            .lock()
            .expect("the fake workspace lock is poisoned")
    }
}

fn collect_changed_paths(
    disk: &HashMap<String, Vec<u8>>,
    commit_files: Option<&HashMap<String, Vec<u8>>>,
) -> Vec<String> {
    let changed: BTreeSet<String> = disk
        .iter()
        .filter(|(path, disk_bytes)| {
            commit_files.and_then(|files| files.get(*path)) != Some(*disk_bytes)
        })
        .map(|(path, _)| path)
        .chain(
            commit_files
                .into_iter()
                .flat_map(HashMap::keys)
                .filter(|path| !disk.contains_key(*path)),
        )
        .cloned()
        .collect();
    changed.into_iter().collect()
}

#[cfg(test)]
mod tests;

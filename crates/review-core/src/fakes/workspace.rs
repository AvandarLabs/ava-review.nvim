//! The in-memory [`Workspace`] fake: a checkout with files at the merge base,
//! files on disk, and renames.

use std::collections::{BTreeSet, HashMap};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};

use anyhow::{Context, Result, anyhow, bail};
use review_model::{PullRequest, WorktreeStatus};
use review_protocol::{addressing::ScopeKind, content_hash::ContentHash, identity::AddressInputs};

use crate::ports::{DiskHash, FastForwardOutcome, Workspace};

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

impl Workspace for FakeWorkspace {
    fn probe_address_inputs(&self) -> Result<AddressInputs> {
        let state = self.lock();
        let mut inputs = state
            .protocol_address
            .clone()
            .unwrap_or_else(|| AddressInputs {
                repo_root: PathBuf::from("/work/widgets"),
                common_git_dir: PathBuf::from("/work/widgets/.git"),
                origin_url: Some("git@github.com:octo/widgets.git".into()),
                branch: "feature/x".into(),
            });
        if let Some(branch) = &state.protocol_branch {
            inputs.branch.clone_from(branch);
        }
        drop(state);
        Ok(inputs)
    }

    fn probe_branch_input(&self) -> Result<String> {
        Ok(self.probe_address_inputs()?.branch)
    }

    fn file_in_index(&self, path: &str) -> Result<Option<Vec<u8>>> {
        Ok(self.lock().index.get(path).cloned())
    }

    fn list_changed_files_in_scope(&self, scope: ScopeKind) -> Result<Vec<String>> {
        Ok(self
            .lock()
            .scope_files
            .get(&scope)
            .cloned()
            .unwrap_or_default())
    }

    fn disk_content_hash(&self, path: &str) -> Result<DiskHash> {
        let state = self.lock();
        let hash = state.disk_hashes.get(path).cloned().unwrap_or_else(|| {
            DiskHash::Hash(state.disk.get(path).map_or(ContentHash::Deleted, |bytes| {
                let digest = bytes.iter().fold(0xcbf2_9ce4_8422_2325u64, |digest, byte| {
                    (digest ^ u64::from(*byte)).wrapping_mul(0x0100_0000_01b3)
                });
                ContentHash::Sha256(format!("{digest:016x}").repeat(4))
            }))
        });
        drop(state);
        Ok(hash)
    }

    fn fetch_base_ref(&self, name: &str) -> Result<String> {
        let mut state = self.lock();
        state.base_ref_calls.push(name.into());
        let outcome = state.base_ref_fetches.get(name).cloned();
        drop(state);
        outcome
            .with_context(|| format!("no fake fetch result for {name}"))?
            .map_err(anyhow::Error::msg)
    }
    fn merge_base(&self, _base_sha: &str) -> Result<String> {
        {
            let mut state = self.lock();
            if let Some(message) = &state.failure {
                return Err(anyhow!("{message}"));
            }
            state.merge_base_calls += 1;
        }
        Ok(FAKE_MERGE_BASE.to_owned())
    }

    fn file_at(&self, commit: &str, path: &str) -> Result<Option<Vec<u8>>> {
        let mut state = self.lock();
        state.file_at_calls += 1;
        let found = state
            .commits
            .get(commit)
            .map(|files| files.get(path).cloned());
        drop(state);
        if let Some(bytes) = found {
            return Ok(bytes);
        }
        if commit == FAKE_MERGE_BASE {
            return Ok(None);
        }
        bail!("the fake workspace has no commit {commit}");
    }

    fn file_on_disk(&self, path: &str) -> Result<Option<Vec<u8>>> {
        let state = self.lock();
        if let Some(message) = state.disk_read_failures.get(path) {
            return Err(anyhow!("{message}"));
        }
        Ok(state.disk.get(path).cloned())
    }

    fn renames(&self, commit: &str) -> Result<Vec<(String, String)>> {
        if commit != FAKE_MERGE_BASE {
            bail!("the fake workspace has no commit {commit}");
        }
        Ok(self.lock().renames.clone())
    }

    fn list_changed_files_since(&self, commit: &str) -> Result<Vec<String>> {
        let state = self.lock();
        if let Some(message) = &state.list_changed_failure {
            return Err(anyhow!("{message}"));
        }
        let changed = collect_changed_paths(&state.disk, state.commits.get(commit));
        drop(state);
        Ok(changed)
    }

    fn head_commit(&self) -> Result<String> {
        let mut state = self.lock();
        state.head_commit_calls += 1;
        Ok(state.current_head_commit())
    }

    fn resolve_ref(&self, reference: &str) -> Result<String> {
        let state = self.lock();
        if let Some(message) = &state.failure {
            return Err(anyhow!("{message}"));
        }
        Ok(state
            .ref_shas
            .get(reference)
            .cloned()
            .unwrap_or_else(|| "base000".to_owned()))
    }

    fn worktree_status(&self, remote_head_sha: Option<&str>) -> Result<WorktreeStatus> {
        let mut state = self.lock();
        state
            .status_remote_shas
            .push(remote_head_sha.map(str::to_owned));
        if let Some(status) = &state.status_override {
            return Ok(status.clone());
        }
        let head = state.current_head_commit();
        let Some(head_files) = state.commits.get(&head) else {
            return Ok(WorktreeStatus::default());
        };
        let modified_paths = collect_changed_paths(&state.disk, Some(head_files));
        drop(state);
        Ok(WorktreeStatus {
            is_dirty: !modified_paths.is_empty(),
            ahead: 0,
            behind: 0,
            modified_paths,
        })
    }

    fn push_head(&self, pr: &PullRequest) -> Result<String> {
        let mut state = self.lock();
        if let Some(message) = &state.push_failure {
            return Err(anyhow!("{message}"));
        }
        let current_head = state.current_head_commit();
        state
            .pushed_refs
            .push((pr.head_ref.clone(), current_head.clone()));
        state.pushed_prs.push(pr.clone());
        if let Some(status) = &mut state.status_override {
            status.ahead = 0;
        }
        drop(state);
        Ok(current_head)
    }

    fn fast_forward_to(&self, target_sha: &str) -> Result<FastForwardOutcome> {
        let mut state = self.lock();
        if let Some(override_result) = state.fast_forward_override.clone() {
            return match override_result {
                Ok(outcome) => {
                    if let FastForwardOutcome::FastForwarded { head_sha, .. }
                    | FastForwardOutcome::RestoreConflict { head_sha, .. } = &outcome
                    {
                        state.head_commit = Some(head_sha.clone());
                    }
                    drop(state);
                    Ok(outcome)
                }
                Err(message) => Err(anyhow!("{message}")),
            };
        }
        let previous_sha = state.current_head_commit();
        if previous_sha == target_sha {
            return Ok(FastForwardOutcome::AlreadyAtTarget {
                head_sha: previous_sha,
            });
        }
        state.head_commit = Some(target_sha.to_owned());
        drop(state);
        Ok(FastForwardOutcome::FastForwarded {
            previous_sha,
            head_sha: target_sha.to_owned(),
        })
    }
}

#[cfg(test)]
mod tests;

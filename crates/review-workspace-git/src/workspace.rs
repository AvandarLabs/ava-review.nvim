//! The git [`Workspace`]: a pull request's worktree and its history.

use std::path::{Path, PathBuf};
use std::time::Duration;

use anyhow::{Context, Result, bail};
use review_core::ports::{DiskHash, FastForwardOutcome, Workspace, WorktreeStatus};
use review_protocol::{addressing::ScopeKind, identity::AddressInputs};

use crate::git_output::{
    is_batch_request_safe, is_commit_id, parse_batch_blob, parse_nul_paths,
    parse_porcelain_z_paths, parse_renames,
};
use crate::process::{run, run_bytes, run_bytes_unlocked, run_with_input};
use crate::unattended::run_unattended;
use crate::worktree_path::{collect_safe_sorted_paths, path_to_safe_relative, read_in_worktree};

/// [`Workspace`] over git in one worktree, for any frontend reviewing a
/// checked-out pull request.
#[derive(Debug, Clone)]
pub struct GitWorkspace {
    worktree_directory: PathBuf,
    fetch_timeout: Duration,
    hash_cache: crate::content_hash::HashCache,
}

/// How long fetching a missing base commit may take before it is stopped.
///
/// Long enough for a slow network, short enough that a fetch stuck at an ssh
/// prompt or a stalled connection does not hold the session for long.
pub const FETCH_TIMEOUT: Duration = Duration::from_secs(90);

impl GitWorkspace {
    /// A workspace over the worktree at `worktree_directory`.
    #[must_use]
    pub fn new(worktree_directory: PathBuf) -> Self {
        Self {
            worktree_directory,
            fetch_timeout: FETCH_TIMEOUT,
            hash_cache: crate::content_hash::HashCache::default(),
        }
    }

    /// A workspace over the worktree that holds `directory`, which may be one of
    /// its subdirectories: paths are always read from the worktree's root.
    pub fn open(directory: &Path) -> Result<Self> {
        let stdout = run("git", &["rev-parse", "--show-toplevel"], directory)
            .context("finding the worktree's root (is this a git checkout?)")?;
        Ok(Self::new(PathBuf::from(
            stdout.trim_end_matches(['\n', '\r']),
        )))
    }

    /// This workspace with fetches stopped after `timeout` instead of
    /// [`FETCH_TIMEOUT`].
    #[must_use]
    pub const fn with_fetch_timeout(mut self, timeout: Duration) -> Self {
        self.fetch_timeout = timeout;
        self
    }

    /// Fetches `commit` from `origin` unless this repository already has it.
    pub(crate) fn ensure_commit(&self, commit: &str) -> Result<()> {
        let commit_object = format!("{commit}^{{commit}}");
        if run(
            "git",
            &["cat-file", "-e", &commit_object],
            &self.worktree_directory,
        )
        .is_ok()
        {
            return Ok(());
        }
        run_unattended(
            "git",
            &["fetch", "--quiet", "--no-tags", "origin", commit],
            &self.worktree_directory,
            self.fetch_timeout,
        )
        .with_context(|| format!("fetching commit {commit} from origin"))?;
        Ok(())
    }

    fn read_blob(&self, rev: &str, path: &str) -> Result<Option<Vec<u8>>> {
        path_to_safe_relative(path)?;
        if !is_batch_request_safe(path) {
            bail!("{path:?} cannot be read from git: it holds a line break or a NUL byte");
        }
        let request = format!("{rev}:{path}\n");
        let output = run_with_input(
            "git",
            &["cat-file", "--batch"],
            &self.worktree_directory,
            request.as_bytes(),
        )
        .with_context(|| format!("reading {path} from git"))?;
        parse_batch_blob(output).with_context(|| format!("decoding {path} from git"))
    }
}

/// Fails unless `value` is a commit id, so it can never reach git as an option.
pub fn require_commit_id(value: &str) -> Result<()> {
    if is_commit_id(value) {
        Ok(())
    } else {
        bail!("{value:?} is not a commit id")
    }
}

impl Workspace for GitWorkspace {
    fn probe_address_inputs(&self) -> Result<AddressInputs> {
        crate::probe_review_address(&self.worktree_directory)
    }

    fn probe_branch_input(&self) -> Result<String> {
        crate::probe_branch_input(&self.worktree_directory)
    }

    fn file_in_index(&self, path: &str) -> Result<Option<Vec<u8>>> {
        self.read_blob("", path)
    }

    fn list_changed_files_in_scope(&self, scope: ScopeKind) -> Result<Vec<String>> {
        crate::scope_files::list_changed_files(&self.worktree_directory, scope)
    }

    fn disk_content_hash(&self, path: &str) -> Result<DiskHash> {
        self.hash_cache.hash(&self.worktree_directory, path)
    }

    fn fetch_base_ref(&self, name: &str) -> Result<String> {
        crate::base_fetch::fetch_base(&self.worktree_directory, name, self.fetch_timeout)
    }

    fn merge_base(&self, base_sha: &str) -> Result<String> {
        require_commit_id(base_sha)?;
        self.ensure_commit(base_sha)?;
        let stdout = run(
            "git",
            &["merge-base", base_sha, "HEAD"],
            &self.worktree_directory,
        )
        .context("finding where the pull request branches off its base")?;
        Ok(stdout.trim().to_owned())
    }

    /// `path` as it is in `commit`, or `None` when it is not a file there.
    ///
    /// A missing commit and a missing file both read as `None`, so callers
    /// pass the merge base, a commit [`Workspace::merge_base`] has made sure
    /// this repository holds.
    fn file_at(&self, commit: &str, path: &str) -> Result<Option<Vec<u8>>> {
        require_commit_id(commit)?;
        self.read_blob(commit, path)
            .with_context(|| format!("reading {path} at {commit}"))
    }

    fn file_on_disk(&self, path: &str) -> Result<Option<Vec<u8>>> {
        read_in_worktree(&self.worktree_directory, path)
    }

    fn renames(&self, commit: &str) -> Result<Vec<(String, String)>> {
        require_commit_id(commit)?;
        // The plumbing `diff-index`, not `diff`: `diff` refreshes the index
        // and writes it back, which takes `index.lock` in the reviewer's
        // worktree and can make their own `git commit` fail.
        let output = run_bytes(
            "git",
            &["diff-index", "--name-status", "-z", "-M", commit, "--"],
            &self.worktree_directory,
        )
        .with_context(|| format!("finding the files renamed since {commit}"))?;
        Ok(parse_renames(&output))
    }

    fn list_changed_files_since(&self, commit: &str) -> Result<Vec<String>> {
        require_commit_id(commit)?;
        let diff_output = run_bytes_unlocked(
            "git",
            &["diff-index", "--name-only", "-z", commit, "--"],
            &self.worktree_directory,
        )
        .with_context(|| format!("listing files changed since {commit}"))?;
        let status_output = run_bytes_unlocked(
            "git",
            &["status", "--porcelain=v1", "-z", "--untracked-files=all"],
            &self.worktree_directory,
        )
        .context("listing worktree status changes")?;
        Ok(collect_safe_sorted_paths(
            parse_nul_paths(&diff_output)
                .into_iter()
                .chain(parse_porcelain_z_paths(&status_output)),
        ))
    }

    fn head_commit(&self) -> Result<String> {
        crate::status::read_head_commit(&self.worktree_directory)
    }

    fn resolve_ref(&self, reference: &str) -> Result<String> {
        crate::local_ref::resolve_ref_commit(&self.worktree_directory, reference)
    }

    fn worktree_status(&self, remote_head_sha: Option<&str>) -> Result<WorktreeStatus> {
        crate::status::read_worktree_status(&self.worktree_directory, remote_head_sha)
    }

    fn push_head(&self, pr: &review_core::ports::PullRequest) -> Result<String> {
        crate::push::push_head_to_pr_branch(&self.worktree_directory, pr, self.fetch_timeout)
    }

    fn fast_forward_to(&self, target_sha: &str) -> Result<FastForwardOutcome> {
        crate::fast_forward::fast_forward_worktree(self, &self.worktree_directory, target_sha)
    }
}

#[cfg(test)]
mod tests;

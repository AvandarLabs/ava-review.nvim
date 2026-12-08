//! The pinned address of one review: state root, keys, label, and directory.

use std::path::PathBuf;

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};

use crate::addressing::{
    ScopeKind, build_branch_key, build_repo_key, build_scope_parts, resolve_state_root,
};
use crate::companion::CompanionKind;

/// The reserved viewer-private directory name inside protocol directories.
pub const PRIVATE_DIR_NAME: &str = ".ava-review";

/// Environment inputs for the state root.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StateRootInputs {
    /// `$XDG_STATE_HOME`, used only when absolute.
    pub xdg_state_home: Option<PathBuf>,
    /// `$HOME`.
    pub home: PathBuf,
}

/// The four Git inputs `review_workspace_git::probe_review_address` returns.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AddressInputs {
    /// Canonical `git rev-parse --show-toplevel`.
    pub repo_root: PathBuf,
    /// Canonical `git rev-parse --path-format=absolute --git-common-dir`.
    pub common_git_dir: PathBuf,
    /// `git remote get-url origin`, when present and non-empty.
    pub origin_url: Option<String>,
    /// `symbolic-ref --short`, or `detached-<12 hex>`, or `detached-unborn`.
    pub branch: String,
}

/// Everything `review_store.py resolve-dir` prints, plus the scope kind and
/// repository root (spec 2.3).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewIdentity {
    /// `<xdg>/ava-review` or `~/.local/state/ava-review`.
    pub state_root: PathBuf,
    /// `<owner>/<repo>` or `_local/<slug>-<hash>`.
    pub repo_key: String,
    /// `<branch-slug>-<hash>`.
    pub branch_key: String,
    /// `dot`, `working`, `staged`, or `at-<slug>-<hash>`.
    pub scope_key: String,
    /// `dot`, `working`, `staged`, or `at-<slug>`.
    pub scope_slug: String,
    /// `<branch-slug>--<scope-slug>-walkthrough.pdf`.
    pub pdf_name: String,
    /// The branch input.
    pub branch: String,
    /// The canonical comparison label.
    pub comparison: String,
    /// The comparison's scope kind.
    pub scope_kind: ScopeKind,
    /// The repository root the identity was probed in.
    pub repo_root: PathBuf,
    /// `<state-root>/<repo-key>/<branch-key>/<scope-key>`.
    pub review_dir: PathBuf,
}

impl ReviewIdentity {
    /// Exact path of a companion artifact.
    #[must_use]
    pub fn companion_path(&self, kind: CompanionKind) -> PathBuf {
        self.review_dir.join(kind.relative_path(&self.pdf_name))
    }

    /// `<review-dir>/.ava-review`, the viewer-private directory.
    #[must_use]
    pub fn private_dir(&self) -> PathBuf {
        self.review_dir.join(PRIVATE_DIR_NAME)
    }

    /// `<state-root>/<repo-key>`, the bucket M1 `cleanup` scans.
    #[must_use]
    pub fn repo_bucket(&self) -> PathBuf {
        self.state_root.join(&self.repo_key)
    }
}

/// Computes the identity of `comparison` from probed inputs, without Git.
pub fn create_review_identity_from_inputs(
    state: &StateRootInputs,
    inputs: &AddressInputs,
    comparison: &str,
) -> Result<ReviewIdentity> {
    let state_root = resolve_state_root(state.xdg_state_home.as_deref(), &state.home);
    let repo_key = build_repo_key(inputs.origin_url.as_deref(), &inputs.common_git_dir)?;
    let (branch_slug, branch_key) = build_branch_key(&inputs.branch);
    let scope = build_scope_parts(comparison).context("resolving the comparison scope")?;
    let review_dir = state_root
        .join(&repo_key)
        .join(&branch_key)
        .join(&scope.scope_key);
    Ok(ReviewIdentity {
        pdf_name: format!("{branch_slug}--{}-walkthrough.pdf", scope.scope_slug),
        state_root,
        repo_key,
        branch_key,
        scope_key: scope.scope_key,
        scope_slug: scope.scope_slug,
        branch: inputs.branch.clone(),
        comparison: scope.comparison,
        scope_kind: scope.kind,
        repo_root: inputs.repo_root.clone(),
        review_dir,
    })
}

//! Resolve CLI review targets without relying on review-tab state.

use anyhow::{Context, Result, bail};
use review_protocol::{
    addressing::{ScopeKind, build_scope_parts},
    identity::{ReviewIdentity, create_review_identity_from_inputs},
};
use review_store_fs::read_pr_index;
use review_workspace_git::{
    LocalWorktreeInfo, inspect_local_worktree, probe_review_address, validate_git_ref,
};
use std::{
    env,
    path::{Path, PathBuf},
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CliTarget {
    Comparison(String),
    PrIndex { number: u64, repo: Option<String> },
    DefaultComparison,
}

/// Resolves explicit comparison flags and the legacy HEAD alias.
pub fn comparison_from_flags(
    comparison: Option<&str>,
    base: Option<&str>,
) -> Result<Option<String>> {
    if let Some(comparison) = comparison {
        return parse_comparison(comparison).map(Some);
    }
    base.map(|base| {
        let base = review_protocol::addressing::strip_python_whitespace(base);
        validate_git_ref(base)?;
        Ok(if base == "HEAD" {
            ".".into()
        } else {
            base.into()
        })
    })
    .transpose()
}

fn parse_comparison(label: &str) -> Result<String> {
    let scope = build_scope_parts(label)?;
    if scope.kind == ScopeKind::BaseRef {
        validate_git_ref(&scope.comparison)?;
    }
    Ok(scope.comparison)
}

/// Resolves the flags before environment defaults for an offline command.
pub fn select_target(
    comparison: Option<&str>,
    pr: Option<u64>,
    repo: Option<&str>,
) -> Result<CliTarget> {
    if let Some(comparison) = comparison {
        return Ok(CliTarget::Comparison(parse_comparison(comparison)?));
    }
    if let Some(number) = pr {
        return Ok(CliTarget::PrIndex {
            number,
            repo: repo.map(str::to_owned),
        });
    }
    if repo.is_some() {
        bail!("pass --pr <NUMBER> to select a review in the explicit repository");
    }
    if let Some(comparison) = nonempty_env("AVA_REVIEW_COMPARISON") {
        return Ok(CliTarget::Comparison(parse_comparison(&comparison)?));
    }
    if let Some(number) = nonempty_env("AVA_REVIEW_PR") {
        let number = super::parse_pr_number(&number)
            .context("parsing AVA_REVIEW_PR environment variable")?;
        return Ok(CliTarget::PrIndex {
            number,
            repo: repo.map(str::to_owned),
        });
    }
    Ok(CliTarget::DefaultComparison)
}

fn nonempty_env(name: &str) -> Option<String> {
    env::var(name).ok().filter(|value| !value.trim().is_empty())
}

/// Finds the review directory from the checkout or private PR index.
pub fn resolve_directory(target: &CliTarget, current: &Path) -> Result<PathBuf> {
    match target {
        CliTarget::Comparison(label) => Ok(resolve_identity(current, label)?.review_dir),
        CliTarget::DefaultComparison => {
            let label = review_workspace_git::default_comparison(current)?;
            Ok(resolve_identity(current, &label)?.review_dir)
        }
        CliTarget::PrIndex { number, repo } => {
            let repo = repo
                .clone()
                .or_else(|| review_workspace_git::infer_origin_repo(current))
                .context("cannot infer the pull request repository; pass --repo <OWNER/NAME>")?;
            let (owner, name) = super::parse_repo(&repo)?;
            let state = super::state_root_inputs()?;
            let root = review_protocol::addressing::resolve_state_root(
                state.xdg_state_home.as_deref(),
                &state.home,
            );
            if let Some(record) = read_pr_index(&root, &owner, &name, *number)? {
                let review_dir = PathBuf::from(record.review_dir);
                anyhow::ensure!(
                    review_dir.is_absolute() && review_dir.starts_with(&root),
                    "the recorded review directory is outside the state root"
                );
                return Ok(review_dir);
            }
            bail!(
                "no review is recorded for {owner}/{name}#{number}. Run inside the pull request's worktree with --comparison origin/<base-branch>, or open it once with :AvaReview open {number}."
            );
        }
    }
}

/// Builds the canonical address for an explicit checkout comparison.
pub fn resolve_identity(worktree: &Path, label: &str) -> Result<ReviewIdentity> {
    create_review_identity_from_inputs(
        &super::state_root_inputs()?,
        &probe_review_address(worktree)?,
        label,
    )
}

/// Probes the local checkout and returns its effective comparison.
pub fn inspect_comparison(
    worktree: &Path,
    comparison: Option<&str>,
) -> Result<(LocalWorktreeInfo, String)> {
    let base = match comparison {
        Some("." | "working" | "staged") => Some("HEAD"),
        other => other,
    };
    let info = inspect_local_worktree(worktree, base).context("inspecting local git worktree")?;
    let label = comparison.unwrap_or(&info.base_ref).to_owned();
    Ok((info, label))
}

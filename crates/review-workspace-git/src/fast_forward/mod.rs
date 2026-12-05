//! Dirty-worktree auto-stash, `--ff-only` fast-forward, and stash-restore conflict detection.

mod stash;

use std::fs;
use std::path::Path;

use anyhow::{Context, Result, bail};
use review_core::ports::FastForwardOutcome;

use crate::GitWorkspace;
use crate::process::{create_command, run, run_bytes_unlocked};
use crate::status::read_head_commit;
use crate::workspace::require_commit_id;

const ACTIVE_GIT_STATE_NAMES: [&str; 7] = [
    "rebase-merge",
    "rebase-apply",
    "MERGE_HEAD",
    "CHERRY_PICK_HEAD",
    "REVERT_HEAD",
    "BISECT_LOG",
    "sequencer",
];

/// Attempts to fast-forward the worktree at `worktree_directory` to
/// `target_sha`, stashing and restoring dirty tracked and untracked changes
/// when needed.
pub fn fast_forward_worktree(
    workspace: &GitWorkspace,
    worktree_directory: &Path,
    target_sha: &str,
) -> Result<FastForwardOutcome> {
    require_commit_id(target_sha)?;
    let previous_sha = read_head_commit(worktree_directory)?;
    if previous_sha == target_sha {
        return Ok(FastForwardOutcome::AlreadyAtTarget {
            head_sha: previous_sha,
        });
    }
    workspace.ensure_commit(target_sha)?;
    if is_ancestor(worktree_directory, target_sha, &previous_sha)? {
        return Ok(FastForwardOutcome::AheadOfTarget {
            head_sha: previous_sha,
            target_sha: target_sha.to_owned(),
        });
    }
    if !is_ancestor(worktree_directory, &previous_sha, target_sha)? {
        return Ok(FastForwardOutcome::Diverged {
            head_sha: previous_sha,
            target_sha: target_sha.to_owned(),
        });
    }
    ensure_no_active_git_operation(worktree_directory)?;
    if !is_worktree_dirty(worktree_directory)? {
        merge_fast_forward_only(worktree_directory, target_sha)?;
        return Ok(FastForwardOutcome::FastForwarded {
            previous_sha,
            head_sha: read_head_commit(worktree_directory)?,
        });
    }
    stash::stash_fast_forward_and_restore(worktree_directory, &previous_sha, target_sha)
}

fn ensure_no_active_git_operation(worktree_directory: &Path) -> Result<()> {
    let args: Vec<&str> = std::iter::once("rev-parse")
        .chain(
            ACTIVE_GIT_STATE_NAMES
                .into_iter()
                .flat_map(|state_name| ["--git-path", state_name]),
        )
        .collect();
    let output = run_bytes_unlocked("git", &args, worktree_directory)
        .context("checking for in-progress git operations before fast-forward")?;
    let resolved_text =
        std::str::from_utf8(&output).context("decoding git-path output as UTF-8")?;
    let resolved_lines: Vec<&str> = resolved_text.lines().collect();
    if resolved_lines.len() != ACTIVE_GIT_STATE_NAMES.len() {
        bail!(
            "git rev-parse --git-path returned {} lines, expected {}",
            resolved_lines.len(),
            ACTIVE_GIT_STATE_NAMES.len()
        );
    }
    for (state_name, resolved_line) in ACTIVE_GIT_STATE_NAMES.into_iter().zip(resolved_lines) {
        if fs::symlink_metadata(worktree_directory.join(resolved_line)).is_ok() {
            bail!("cannot fast-forward worktree while git operation ({state_name}) is in progress");
        }
    }
    Ok(())
}

fn is_ancestor(worktree_directory: &Path, ancestor: &str, descendant: &str) -> Result<bool> {
    let args = ["merge-base", "--is-ancestor", ancestor, descendant];
    let output = create_command("git", &args, worktree_directory)
        .output()
        .context("checking commit ancestry with git merge-base")?;
    match output.status.code() {
        Some(0) => Ok(true),
        Some(1) => Ok(false),
        _ => {
            let stderr = String::from_utf8_lossy(&output.stderr);
            let detail = stderr.trim();
            if detail.is_empty() {
                bail!("git {} failed with {}", args.join(" "), output.status);
            }
            bail!("git merge-base --is-ancestor failed: {detail}");
        }
    }
}

fn is_worktree_dirty(worktree_directory: &Path) -> Result<bool> {
    let status_output = run_bytes_unlocked(
        "git",
        &["status", "--porcelain=v1", "-z", "--untracked-files=all"],
        worktree_directory,
    )
    .context("checking worktree dirty state before fast-forward")?;
    Ok(!status_output.is_empty())
}

fn merge_fast_forward_only(worktree_directory: &Path, target_sha: &str) -> Result<()> {
    run(
        "git",
        &["merge", "--ff-only", "--no-overwrite-ignore", target_sha],
        worktree_directory,
    )
    .with_context(|| format!("fast-forwarding HEAD to {target_sha}"))?;
    Ok(())
}

#[cfg(test)]
mod tests;

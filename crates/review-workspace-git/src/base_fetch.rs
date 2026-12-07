//! Fetch a pull request base tracking ref after the caller checks origin.

use std::{path::Path, time::Duration};

use crate::{
    local_ref::validate_git_ref, process::run, unattended::run_unattended,
    workspace::require_commit_id,
};
use anyhow::{Context, Result};

pub fn fetch_base(root: &Path, branch: &str, timeout: Duration) -> Result<String> {
    validate_git_ref(branch)?;
    let source = format!("refs/heads/{branch}");
    let target = format!("refs/remotes/origin/{branch}");
    run("git", &["check-ref-format", &source], root)
        .context("checking the pull request base ref")?;
    let refspec = format!("{source}:{target}");
    run_unattended(
        "git",
        &[
            "fetch",
            "--no-tags",
            "--no-recurse-submodules",
            "origin",
            &refspec,
        ],
        root,
        timeout,
    )
    .with_context(|| format!("fetching {source} from origin"))?;
    let commit = format!("{target}^{{commit}}");
    let sha = run("git", &["rev-parse", "--verify", "--quiet", &commit], root)
        .with_context(|| format!("resolving {target}"))?;
    let sha = sha.trim();
    require_commit_id(sha)?;
    Ok(sha.into())
}

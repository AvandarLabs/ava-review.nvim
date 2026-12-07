//! Git probes shared with the standalone review protocol helper.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use review_protocol::{addressing::strip_python_whitespace, identity::AddressInputs};

use crate::process::run_bytes_unlocked;

/// Probe the exact Git inputs used to address a shared review.
pub fn probe_review_address(worktree: &Path) -> Result<AddressInputs> {
    Ok(AddressInputs {
        repo_root: probe_path(
            worktree,
            &["rev-parse", "--show-toplevel"],
            "the worktree root",
        )?,
        common_git_dir: probe_path(
            worktree,
            &["rev-parse", "--path-format=absolute", "--git-common-dir"],
            "the common Git directory",
        )?,
        origin_url: optional_text(worktree, &["remote", "get-url", "origin"], "the origin URL")?,
        branch: probe_branch_input(worktree)?,
    })
}

/// Probe the symbolic branch, or use M1's detached HEAD name.
pub fn probe_branch_input(worktree: &Path) -> Result<String> {
    if let Some(branch) = optional_text(
        worktree,
        &["symbolic-ref", "--quiet", "--short", "HEAD"],
        "the branch",
    )? {
        return Ok(branch);
    }
    Ok(optional_text(
        worktree,
        &["rev-parse", "--short=12", "HEAD"],
        "the detached commit",
    )?
    .map_or_else(|| "detached-unborn".into(), |sha| format!("detached-{sha}")))
}

fn probe_path(worktree: &Path, command: &[&str], label: &str) -> Result<PathBuf> {
    let raw =
        run_bytes_unlocked("git", command, worktree).with_context(|| format!("finding {label}"))?;
    let text = utf8(&raw, label)?;
    let path = Path::new(text)
        .canonicalize()
        .with_context(|| format!("resolving {label} {text:?}"))?;
    utf8(path.as_os_str().as_encoded_bytes(), label)?;
    Ok(path)
}

fn optional_text(worktree: &Path, command: &[&str], label: &str) -> Result<Option<String>> {
    let Ok(raw) = run_bytes_unlocked("git", command, worktree) else {
        return Ok(None);
    };
    let text = utf8(&raw, label)?;
    Ok((!text.is_empty()).then(|| text.into()))
}

fn utf8<'a>(bytes: &'a [u8], label: &str) -> Result<&'a str> {
    std::str::from_utf8(bytes).map(strip_python_whitespace).with_context(|| {
        format!("{label} {:?} is not valid UTF-8; the review protocol requires UTF-8 paths and names", String::from_utf8_lossy(bytes))
    })
}

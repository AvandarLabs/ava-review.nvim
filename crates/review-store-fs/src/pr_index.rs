//! Viewer-private lookup for CLI callers selecting a review by PR number.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail, ensure};
use review_protocol::{
    documents::VERSION,
    identity::PRIVATE_DIR_NAME,
    paths::is_safe_repo_path,
    validate::{EnvelopeStatus, check_envelope_version, newer_version_message},
};
use serde::{Deserialize, Serialize};

use crate::{
    LockTiming, acquire_protocol_lock,
    atomic::{ensure_private_dir_chain, read_bytes, write_private_atomic},
};

/// The most recent canonical address discovered for a linked PR.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PrIndexRecord {
    /// Private record format version.
    pub version: u64,
    /// Absolute path to the canonical directory.
    pub review_dir: String,
    /// Absolute worktree path.
    pub worktree: String,
    /// Repository key used for addressing.
    pub repo_key: String,
    /// Checked-out branch label.
    pub branch: String,
    /// Canonical comparison label.
    pub comparison: String,
    /// UTC timestamp of the last locator update.
    pub updated_at: String,
}

/// Build a private PR lookup path with case-normalized forge components.
pub fn build_pr_index_path(root: &Path, owner: &str, repo: &str, number: u64) -> Result<PathBuf> {
    for component in [owner, repo] {
        ensure!(
            !component.contains('/') && is_safe_repo_path(component),
            "{component:?} is not a safe GitHub repository component"
        );
    }
    ensure!(number > 0, "pull request number must be positive");
    Ok(root
        .join(PRIVATE_DIR_NAME)
        .join("prs")
        .join(owner.to_ascii_lowercase())
        .join(repo.to_ascii_lowercase())
        .join(format!("pr-{number}.json")))
}

/// Read the viewer's PR lookup without contacting GitHub.
pub fn read_pr_index(
    root: &Path,
    owner: &str,
    repo: &str,
    number: u64,
) -> Result<Option<PrIndexRecord>> {
    let path = build_pr_index_path(root, owner, repo, number)?;
    read_record(&path)
}

/// Update the viewer's private PR lookup under its lock.
pub fn write_pr_index(
    root: &Path,
    owner: &str,
    repo: &str,
    number: u64,
    record: &PrIndexRecord,
) -> Result<()> {
    let path = build_pr_index_path(root, owner, repo, number)?;
    let parent = path
        .parent()
        .context("PR lookup must have a parent directory")?;
    ensure_private_dir_chain(parent, &[&root.join(PRIVATE_DIR_NAME), parent])?;
    let _guard = acquire_protocol_lock(&path.with_extension("lock"), &LockTiming::default())?;
    read_record(&path)?;
    ensure!(
        record.version == VERSION,
        "cannot write PR lookup version {}",
        record.version
    );
    let mut bytes = serde_json::to_vec_pretty(record).context("encoding the PR lookup")?;
    bytes.push(b'\n');
    write_private_atomic(&path, &bytes)
}

fn read_record(path: &Path) -> Result<Option<PrIndexRecord>> {
    let Some(bytes) = read_bytes(path)? else {
        return Ok(None);
    };
    let value = serde_json::from_slice(&bytes)
        .with_context(|| format!("decoding PR lookup {}", path.display()))?;
    match check_envelope_version(&value) {
        EnvelopeStatus::Supported => (),
        EnvelopeStatus::Invalid(error) => bail!("{}: {error}", path.display()),
        EnvelopeStatus::Newer(version) => {
            bail!("{}: {}", path.display(), newer_version_message(version))
        }
    }
    serde_json::from_value(value)
        .map(Some)
        .with_context(|| format!("reading PR lookup {}", path.display()))
}

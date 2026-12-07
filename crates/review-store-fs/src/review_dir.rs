//! Prepare viewer-private state after the session resolves its address.

use std::{
    os::unix::net::UnixStream,
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};

use anyhow::{Result, bail};
use review_core::ports::{ReviewDirReport, ReviewDirRequest, ReviewDirectory, ReviewStore};
use review_protocol::{
    documents::VERSION,
    identity::{ReviewIdentity, StateRootInputs},
    timestamp::format_unix_seconds_to_rfc3339,
};

use crate::{FsStore, LegacyLocator, PrIndexRecord, ensure_private_dir_chain, write_pr_index};

/// Filesystem implementation of private preparation around the shared files.
#[derive(Debug, Clone)]
pub struct FsReviewDirectory {
    state_root: StateRootInputs,
    legacy: LegacyLocator,
}

impl FsReviewDirectory {
    /// A directory adapter using the process's XDG state configuration.
    #[must_use]
    pub fn new(state_root: StateRootInputs) -> Self {
        Self {
            state_root,
            legacy: LegacyLocator::default(),
        }
    }

    /// Add the pre-protocol bucket addresses for the current checkout.
    #[must_use]
    pub fn with_legacy(mut self, legacy: LegacyLocator) -> Self {
        self.legacy = legacy;
        self
    }
}

impl ReviewDirectory for FsReviewDirectory {
    fn state_root(&self) -> StateRootInputs {
        self.state_root.clone()
    }

    fn prepare(&self, request: &ReviewDirRequest<'_>) -> Result<ReviewDirReport> {
        let identity = request.identity;
        let private = identity.private_dir();
        ensure_private_dir_chain(&private, &[&identity.review_dir, &private])?;
        refuse_other_daemon(identity, &private)?;
        let warnings = self.legacy.prepare(request, &current_timestamp());
        Ok(ReviewDirReport { warnings })
    }

    fn record_index(&self, request: &ReviewDirRequest<'_>) -> Result<()> {
        record_index(request)
    }
}

fn refuse_other_daemon(identity: &ReviewIdentity, private: &Path) -> Result<()> {
    let store = FsStore::new(private);
    let recorded = store
        .load()
        .ok()
        .and_then(|snapshot| snapshot.session.socket);
    let candidate = private.join("s.sock");
    if recorded
        .as_ref()
        .is_some_and(|socket| UnixStream::connect(socket).is_ok())
        || UnixStream::connect(candidate).is_ok()
    {
        bail!(
            "another ava-review daemon is already serving {}",
            identity.review_dir.display()
        );
    }
    Ok(())
}

fn record_index(request: &ReviewDirRequest<'_>) -> Result<()> {
    let Some(pr) = request.pr else { return Ok(()) };
    let identity = request.identity;
    let record = PrIndexRecord {
        version: VERSION,
        review_dir: identity.review_dir.to_string_lossy().into_owned(),
        worktree: identity.repo_root.to_string_lossy().into_owned(),
        repo_key: identity.repo_key.clone(),
        branch: identity.branch.clone(),
        comparison: identity.comparison.clone(),
        updated_at: current_timestamp(),
    };
    write_pr_index(
        &identity.state_root,
        &pr.owner,
        &pr.repo,
        pr.number,
        &record,
    )
}

fn current_timestamp() -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    format_unix_seconds_to_rfc3339(now)
}

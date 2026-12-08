//! Composition-root ports for canonical review addressing.

use anyhow::Result;
use review_protocol::identity::{ReviewIdentity, StateRootInputs};

use super::{CanonicalStore, CompanionStore};

/// Viewer-private preparation indexed by one GitHub pull request.
#[derive(Debug, Clone)]
pub struct PrIndexEntry {
    /// GitHub repository owner.
    pub owner: String,
    /// GitHub repository name.
    pub repo: String,
    /// Number in the repository.
    pub number: u64,
}

/// Ask the viewer adapter to prepare state for this address.
pub struct ReviewDirRequest<'a> {
    /// Address derived from Git and the effective comparison.
    pub identity: &'a ReviewIdentity,
    /// Linked PR if known.
    pub pr: Option<&'a PrIndexEntry>,
}

/// Diagnostics collected while preparing the directory.
#[derive(Debug, Default)]
pub struct ReviewDirReport {
    /// Non-fatal indexing and import diagnostics.
    pub warnings: Vec<String>,
}

/// Viewer operations around the canonical path.
pub trait ReviewDirectory: Send {
    /// Environment values used for XDG addressing.
    fn state_root(&self) -> StateRootInputs;
    /// Prepare viewer-private state for an address.
    fn prepare(&self, request: &ReviewDirRequest<'_>) -> Result<ReviewDirReport>;
    /// Bind verified PR ownership when linking in place.
    fn bind_pr_owner(&self, _request: &ReviewDirRequest<'_>) -> Result<()> {
        Ok(())
    }
    /// Release this daemon's claim on a previously pinned address.
    fn release(&self, _identity: &ReviewIdentity) {}
    /// Update the private PR lookup only after the session commits to the address.
    fn record_index(&self, _request: &ReviewDirRequest<'_>) -> Result<()> {
        Ok(())
    }
}

/// Shared-state adapters for the CLI and RPC compositions.
pub struct ProtocolPorts {
    /// Canonical threads and viewed state.
    pub canonical: Box<dyn CanonicalStore>,
    /// XDG inputs and viewer-private preparation.
    pub directory: Box<dyn ReviewDirectory>,
    /// Read-only observations of this review's companion files.
    pub companion: Box<dyn CompanionStore>,
}

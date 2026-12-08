//! View models for the shared filesystem protocol and its current identity.

use review_protocol::{addressing::ScopeKind, identity::ReviewIdentity};
use serde::{Deserialize, Serialize};

/// The shared-state portion of a session view.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProtocolView {
    /// The address pinned by the session, absent while PR metadata loads.
    pub identity: Option<IdentityView>,
    /// Whether the session is refusing shared writes and skill dispatch.
    pub is_paused: bool,
    /// Details of a change from the pinned checkout or comparison.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub drift: Option<DriftView>,
    /// Persistent diagnostics about protocol state.
    pub warnings: Vec<ProtocolWarning>,
}

/// The canonical path and scope a viewer exposes to clients.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IdentityView {
    /// Absolute canonical review directory.
    pub review_dir: String,
    /// Walkthrough PDF filename.
    pub pdf_name: String,
    /// Repository key.
    pub repo_key: String,
    /// Checked-out branch key.
    pub branch_key: String,
    /// Comparison scope key.
    pub scope_key: String,
    /// Git label used for the branch key.
    pub branch: String,
    /// Effective comparison supplied to external skills.
    pub comparison: String,
    /// Which comparison mode is active.
    pub scope_kind: ScopeKind,
}

impl From<&ReviewIdentity> for IdentityView {
    fn from(identity: &ReviewIdentity) -> Self {
        Self {
            review_dir: identity.review_dir.to_string_lossy().into_owned(),
            pdf_name: identity.pdf_name.clone(),
            repo_key: identity.repo_key.clone(),
            branch_key: identity.branch_key.clone(),
            scope_key: identity.scope_key.clone(),
            branch: identity.branch.clone(),
            comparison: identity.comparison.clone(),
            scope_kind: identity.scope_kind,
        }
    }
}

/// Change from the pinned canonical identity.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DriftView {
    /// Which Git or PR input changed.
    pub kind: DriftKind,
    /// Value when the review was pinned.
    pub pinned: String,
    /// Current value.
    pub observed: String,
}

/// Git or PR input that differs from the pinned review.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DriftKind {
    /// A different symbolic branch.
    Branch,
    /// A different detached commit.
    DetachedHead,
    /// The PR changed its target branch.
    PrBase,
}

/// An addressing, file-health, or reconciliation diagnostic.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProtocolWarning {
    /// Affected file when the diagnostic has one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub file: Option<String>,
    /// What happened and how the reviewer can recover.
    pub message: String,
}

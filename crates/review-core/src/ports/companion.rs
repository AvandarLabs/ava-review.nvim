//! Read-only access to review companion artifacts.

use anyhow::Result;
use review_protocol::companion::CompanionKind;
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
};

/// The outcome of observing an artifact.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProbeStatus {
    /// The artifact does not exist.
    Missing,
    /// The artifact can be used.
    Ready,
    /// The artifact cannot be read.
    Unreadable(String),
    /// A text artifact exceeds the limit.
    TooLarge,
}
/// An artifact's current observation.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArtifactProbe {
    /// Exact artifact path.
    pub path: PathBuf,
    /// Observed availability.
    pub status: ProbeStatus,
    /// File size when known.
    pub size_bytes: Option<u64>,
    /// Modification time when known.
    pub modified_at: Option<String>,
}
/// Results of polling all artifacts.
#[derive(Debug, Default)]
pub struct CompanionPoll {
    /// Changed kinds in declaration order.
    pub changed: Vec<CompanionKind>,
    /// Current observations, empty while unbound.
    pub artifacts: BTreeMap<CompanionKind, ArtifactProbe>,
    /// Guide bytes when the ready guide changed.
    pub guide_bytes: Option<Vec<u8>>,
}
/// The current contents of a text artifact.
#[derive(Debug)]
pub struct CompanionText {
    /// Exact artifact path.
    pub path: PathBuf,
    /// Unmodified UTF-8 contents.
    pub text: String,
    /// Modification time when known.
    pub modified_at: Option<String>,
}
/// Read-only access to artifacts in a review directory.
pub trait CompanionStore: Send {
    /// Binds a directory and PDF name, clearing marks when either changes.
    fn bind_review_dir(&self, review_dir: &Path, pdf_name: &str);
    /// Returns the currently bound directory.
    fn review_dir(&self) -> Option<PathBuf>;
    /// Observes all artifacts, reporting all kinds on the first bound poll.
    fn poll(&self) -> CompanionPoll;
    /// Reads a text artifact afresh, with its path and reason on failure.
    fn read_text(&self, kind: CompanionKind) -> Result<CompanionText>;
}

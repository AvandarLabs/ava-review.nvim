//! The shared per-path viewed document.

use serde::{Deserialize, Serialize};

use crate::content_hash::ContentHash;

pub use super::viewed_order::ViewedFiles;

/// Versioned file viewed state.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ViewedDocument {
    /// Version declared by the document.
    pub version: u64,
    /// Viewed marks in stored key order.
    pub files: ViewedFiles,
}

impl Default for ViewedDocument {
    fn default() -> Self {
        Self {
            version: super::VERSION,
            files: ViewedFiles::default(),
        }
    }
}

/// A viewed record for one repo-relative path.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ViewedEntry {
    /// Current viewed state.
    pub state: ViewedStateValue,
    /// Disk fingerprint at the time of the mark, if known.
    pub content_hash: Option<ContentHash>,
    /// RFC 3339 time of the last change.
    pub updated_at: String,
    /// Writer that supplied the current state.
    pub source: ViewedSource,
}

/// Viewed state shared by viewers and the forge.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum ViewedStateValue {
    /// Marked viewed.
    Viewed,
    /// Explicitly marked unviewed.
    Unviewed,
    /// A viewed mark invalidated by a content change.
    Dismissed,
}

/// Where the recorded state came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ViewedSource {
    /// A local writer or disk check.
    Local,
    /// A GitHub pull.
    Github,
}

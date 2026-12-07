//! The shared local threads document.

use serde::{Deserialize, Serialize};

/// Review finding severity.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Severity {
    /// Immediate, severe impact.
    Critical,
    /// Significant impact.
    High,
    /// Moderate impact.
    Medium,
    /// Limited impact.
    Low,
    /// Small polish item.
    Nit,
}

/// Versioned shared local threads.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ThreadsDocument {
    /// Version declared by the document.
    pub version: u64,
    /// Threads in review order.
    pub threads: Vec<ProtocolThread>,
}

impl Default for ThreadsDocument {
    fn default() -> Self {
        Self {
            version: super::VERSION,
            threads: Vec::new(),
        }
    }
}

/// One shared local thread.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ProtocolThread {
    /// Stable thread identifier.
    pub id: String,
    /// Location in the comparison.
    pub anchor: ProtocolAnchor,
    /// Whether the discussion is resolved.
    pub state: ProtocolThreadState,
    /// Whether the anchor needs review.
    pub outdated: bool,
    /// Purpose of the thread.
    pub category: Category,
    /// Finding severity if known.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub severity: Option<Severity>,
    /// Chronological discussion.
    pub messages: Vec<ProtocolMessage>,
}

/// The comparison location of a thread.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ProtocolAnchor {
    /// Repo-relative path, absent for a diff anchor.
    pub file: Option<String>,
    /// Extent of the anchor.
    pub kind: ProtocolAnchorKind,
    /// Side of the diff.
    pub side: ProtocolSide,
    /// First one-based line, if anchored to lines.
    pub start: Option<u64>,
    /// Last one-based line, inclusive.
    pub end: Option<u64>,
    /// Commit OID if the comparison records one.
    pub commit: Option<String>,
    /// Text at the anchor if captured.
    pub snapshot: Option<String>,
}

/// Extent of the anchor.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ProtocolAnchorKind {
    /// One line.
    Line,
    /// Two or more lines.
    Range,
    /// An entire file.
    File,
    /// The entire comparison.
    Diff,
}

/// Side of the comparison.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum ProtocolSide {
    /// The base.
    Left,
    /// The current side.
    Right,
}

/// Resolution state.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ProtocolThreadState {
    /// Still open.
    Open,
    /// Marked resolved.
    Resolved,
}

/// Purpose of a thread.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Category {
    /// A review discussion.
    Comment,
    /// A concrete review concern.
    Finding,
    /// Context for the change.
    Explainer,
}

/// Who wrote a message.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum AuthorRole {
    /// Written by a person.
    Human,
    /// Written by a coding agent.
    Agent,
}

/// A message on a shared local thread.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ProtocolMessage {
    /// Globally unique message identifier.
    pub id: String,
    /// Author shown to readers.
    pub author: String,
    /// Human or agent authorship.
    pub author_role: AuthorRole,
    /// Review message text.
    pub body: String,
    /// RFC 3339 creation time.
    pub created_at: String,
    /// RFC 3339 time of the last edit.
    pub updated_at: String,
}

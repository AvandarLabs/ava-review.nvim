//! Typed structured guide document.

use serde::{Deserialize, Serialize};

/// Group kind identifying generated files.
pub const GENERATED_GROUP_KIND: &str = "generated";

/// A validated guide document.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GuideDocument {
    /// Document format version.
    pub version: u64,
    /// Comparison label.
    pub comparison: String,
    /// Generation timestamp.
    pub generated_at: String,
    /// Ordered groups.
    pub groups: Vec<GuideGroup>,
}

/// A group of related files in the guide.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GuideGroup {
    /// Group number.
    pub n: u64,
    /// Group kind.
    pub kind: String,
    /// Optional ticket identifier.
    #[serde(default)]
    pub ticket: Option<String>,
    /// Group name.
    pub name: String,
    /// Orientation text.
    pub orient: String,
    /// Ordered files.
    pub files: Vec<GuideFile>,
}
impl GuideGroup {
    /// Whether the group represents generated files.
    #[must_use]
    pub fn is_generated(&self) -> bool {
        self.kind == GENERATED_GROUP_KIND
    }
}

/// A file listed in a guide group.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GuideFile {
    /// Repository-relative path.
    pub path: String,
    /// File annotation.
    pub tag: String,
}

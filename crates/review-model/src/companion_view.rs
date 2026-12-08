//! Read-only companion artifact and guide view models.

pub use review_protocol::companion::CompanionKind;
use serde::{Deserialize, Serialize};

/// Availability of a prepared companion artifact for frontend display.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ArtifactStatus {
    /// No filesystem entry exists at the expected path.
    Missing,
    /// The artifact passed every check required for its kind.
    Ready,
    /// The entry cannot be read safely or is not a regular file.
    Unreadable,
    /// The text artifact exceeds the protocol size limit.
    TooLarge,
    /// The structured guide does not satisfy the guide contract.
    Invalid,
    /// The structured guide uses a newer unsupported format version.
    Newer,
    /// The structured guide names a different comparison.
    Mismatch,
}

/// Metadata a frontend uses to offer or diagnose one companion artifact.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtifactView {
    /// Artifact kind represented by this entry.
    pub kind: CompanionKind,
    /// Exact absolute path derived from the pinned review identity.
    pub path: String,
    /// Current availability after kind-specific validation.
    pub status: ArtifactStatus,
    /// Human-readable reason when the artifact is not ready.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
    /// Observed file size when metadata was available.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size_bytes: Option<u64>,
    /// RFC 3339 modification time when metadata was available.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub modified_at: Option<String>,
}

/// Complete artifact roster for a pinned review directory.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompanionArtifacts {
    /// Strict structured diff guide.
    pub guide_json: ArtifactView,
    /// Rendered Markdown diff guide.
    pub guide_markdown: ArtifactView,
    /// Prepared review summary.
    pub summary: ArtifactView,
    /// Prepared manual test plan.
    pub test_plan: ArtifactView,
    /// Prepared walkthrough Markdown.
    pub walkthrough: ArtifactView,
    /// Exact walkthrough PDF selected by the review identity.
    pub walkthrough_pdf: ArtifactView,
}

/// Read-only companion metadata and an optional live structured guide.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompanionView {
    /// Absolute directory containing artifacts for the pinned comparison.
    pub review_dir: String,
    /// Whether at least one artifact has a status other than missing.
    pub has_any: bool,
    /// Status and path metadata for every supported artifact kind.
    pub artifacts: CompanionArtifacts,
    /// Structured guide joined with current files and threads when ready.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub guide: Option<GuideView>,
}

/// Viewed progress across changed files in non-generated guide groups.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideProgress {
    /// Number of reviewable files marked viewed.
    pub viewed: usize,
    /// Total number of reviewable files.
    pub total: usize,
}

/// A prepared guide file enriched with live review state.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideFileView {
    /// Repository-relative file path from the prepared guide.
    pub path: String,
    /// Prepared annotation describing the file's role in the group.
    pub tag: String,
    /// Whether the path remains in the current changed-file roster.
    pub is_changed: bool,
    /// Number of open local review threads anchored to the path.
    pub open_local_threads: usize,
    /// Number of open GitHub review threads anchored to the path.
    pub open_pr_threads: usize,
}

/// A prepared guide group enriched with live progress and thread counts.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideGroupView {
    /// Stable display number supplied by the guide.
    pub n: u64,
    /// Prepared group classification such as `feature` or `generated`.
    pub kind: String,
    /// Optional work-item identifier supplied by the guide.
    pub ticket: Option<String>,
    /// Human-readable group heading.
    pub name: String,
    /// Prepared orientation text for reviewers.
    pub orient: String,
    /// Whether the group is excluded from reviewable progress.
    pub is_generated: bool,
    /// Number of changed group files marked viewed.
    pub viewed_count: usize,
    /// Number of changed reviewable files, or zero for a generated group.
    pub reviewable_count: usize,
    /// Prepared files in guide order.
    pub files: Vec<GuideFileView>,
}

/// Structured review order joined with the current changed-file roster.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideView {
    /// Comparison label recorded by the prepared guide.
    pub comparison: String,
    /// Guide generation timestamp copied from the document.
    pub generated_at: String,
    /// Prepared groups in review order.
    pub groups: Vec<GuideGroupView>,
    /// Current changed files absent from all groups, in tree order.
    pub not_in_guide: Vec<String>,
    /// Number of guide files absent from the current changed-file roster.
    pub no_longer_changed: usize,
    /// Overall progress across non-generated groups.
    pub progress: GuideProgress,
}

/// Fresh literal Markdown returned by `companionDocument`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompanionDocument {
    /// Markdown artifact kind returned by the request.
    pub kind: CompanionKind,
    /// Exact absolute path that was read.
    pub path: String,
    /// Unmodified UTF-8 document contents.
    pub text: String,
    /// RFC 3339 modification time when available.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub modified_at: Option<String>,
}

impl CompanionArtifacts {
    /// Return the artifact for a kind.
    #[must_use]
    pub const fn get(&self, kind: CompanionKind) -> &ArtifactView {
        match kind {
            CompanionKind::GuideJson => &self.guide_json,
            CompanionKind::GuideMarkdown => &self.guide_markdown,
            CompanionKind::Summary => &self.summary,
            CompanionKind::TestPlan => &self.test_plan,
            CompanionKind::Walkthrough => &self.walkthrough,
            CompanionKind::WalkthroughPdf => &self.walkthrough_pdf,
        }
    }
}

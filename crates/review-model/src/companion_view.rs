//! Read-only companion artifact and guide view models.

pub use review_protocol::companion::CompanionKind;
use serde::{Deserialize, Serialize};

/// Health of a companion artifact.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ArtifactStatus {
    /// Missing artifact.
    Missing,
    /// Ready artifact.
    Ready,
    /// Unreadable artifact.
    Unreadable,
    /// TooLarge artifact.
    TooLarge,
    /// Invalid artifact.
    Invalid,
    /// Newer artifact.
    Newer,
    /// Mismatch artifact.
    Mismatch,
}

/// ArtifactView data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtifactView {
    /// Kind.
    pub kind: CompanionKind,
    /// Path.
    pub path: String,
    /// Status.
    pub status: ArtifactStatus,
    /// Message.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
    /// Size bytes.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size_bytes: Option<u64>,
    /// Modified at.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub modified_at: Option<String>,
}

/// CompanionArtifacts data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompanionArtifacts {
    /// Guide json.
    pub guide_json: ArtifactView,
    /// Guide markdown.
    pub guide_markdown: ArtifactView,
    /// Summary.
    pub summary: ArtifactView,
    /// Test plan.
    pub test_plan: ArtifactView,
    /// Walkthrough.
    pub walkthrough: ArtifactView,
    /// Walkthrough pdf.
    pub walkthrough_pdf: ArtifactView,
}

/// CompanionView data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompanionView {
    /// Review dir.
    pub review_dir: String,
    /// Has any.
    pub has_any: bool,
    /// Artifacts.
    pub artifacts: CompanionArtifacts,
    /// Guide.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub guide: Option<GuideView>,
}

/// GuideProgress data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideProgress {
    /// Viewed.
    pub viewed: usize,
    /// Total.
    pub total: usize,
}

/// GuideFileView data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideFileView {
    /// Path.
    pub path: String,
    /// Tag.
    pub tag: String,
    /// Is changed.
    pub is_changed: bool,
    /// Open local threads.
    pub open_local_threads: usize,
    /// Open pr threads.
    pub open_pr_threads: usize,
}

/// GuideGroupView data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideGroupView {
    /// N.
    pub n: u64,
    /// Kind.
    pub kind: String,
    /// Ticket.
    pub ticket: Option<String>,
    /// Name.
    pub name: String,
    /// Orient.
    pub orient: String,
    /// Is generated.
    pub is_generated: bool,
    /// Viewed count.
    pub viewed_count: usize,
    /// Reviewable count.
    pub reviewable_count: usize,
    /// Files.
    pub files: Vec<GuideFileView>,
}

/// GuideView data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideView {
    /// Comparison.
    pub comparison: String,
    /// Generated at.
    pub generated_at: String,
    /// Groups.
    pub groups: Vec<GuideGroupView>,
    /// Not in guide.
    pub not_in_guide: Vec<String>,
    /// No longer changed.
    pub no_longer_changed: usize,
    /// Progress.
    pub progress: GuideProgress,
}

/// CompanionDocument data.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompanionDocument {
    /// Kind.
    pub kind: CompanionKind,
    /// Path.
    pub path: String,
    /// Text.
    pub text: String,
    /// Modified at.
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

//! Names and paths of read-only companion artifacts.

use serde::{Deserialize, Serialize};
use std::path::PathBuf;

/// Maximum permitted size of a text artifact in bytes.
pub const MAX_TEXT_BYTES: u64 = 1_048_576;
/// Directory containing walkthrough PDFs.
pub const PDFS_DIR: &str = "pdfs";

/// A companion artifact associated with a review.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CompanionKind {
    /// Structured guide.
    GuideJson,
    /// Markdown guide.
    GuideMarkdown,
    /// Summary document.
    Summary,
    /// Test plan document.
    TestPlan,
    /// Walkthrough document.
    Walkthrough,
    /// Walkthrough PDF.
    WalkthroughPdf,
}

impl CompanionKind {
    /// All kinds in declaration order.
    pub const ALL: [Self; 6] = [
        Self::GuideJson,
        Self::GuideMarkdown,
        Self::Summary,
        Self::TestPlan,
        Self::Walkthrough,
        Self::WalkthroughPdf,
    ];
    /// Kinds containing Markdown.
    pub const MARKDOWN: [Self; 4] = [
        Self::GuideMarkdown,
        Self::Summary,
        Self::TestPlan,
        Self::Walkthrough,
    ];
    /// Whether the artifact is text.
    #[must_use]
    pub const fn is_text(self) -> bool {
        !matches!(self, Self::WalkthroughPdf)
    }
    /// Whether the artifact is Markdown.
    #[must_use]
    pub const fn is_markdown(self) -> bool {
        matches!(
            self,
            Self::GuideMarkdown | Self::Summary | Self::TestPlan | Self::Walkthrough
        )
    }
    /// Serialized name used on the wire.
    #[must_use]
    pub const fn wire_name(self) -> &'static str {
        match self {
            Self::GuideJson => "guideJson",
            Self::GuideMarkdown => "guideMarkdown",
            Self::Summary => "summary",
            Self::TestPlan => "testPlan",
            Self::Walkthrough => "walkthrough",
            Self::WalkthroughPdf => "walkthroughPdf",
        }
    }
    /// Path relative to the review directory.
    #[must_use]
    pub fn relative_path(self, pdf_name: &str) -> PathBuf {
        match self {
            Self::GuideJson => PathBuf::from("guide.json"),
            Self::GuideMarkdown => PathBuf::from("guide.md"),
            Self::Summary => PathBuf::from("summary.md"),
            Self::TestPlan => PathBuf::from("test-plan.md"),
            Self::Walkthrough => PathBuf::from("walkthrough.md"),
            Self::WalkthroughPdf => PathBuf::from(PDFS_DIR).join(pdf_name),
        }
    }
}

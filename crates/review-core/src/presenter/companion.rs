//! Convert companion observations into a review view.

use std::collections::BTreeMap;

use review_model::{
    ArtifactStatus, ArtifactView, CompanionArtifacts, CompanionKind, CompanionView,
};
use review_protocol::{
    codec::{DecodeOutcome, decode_guide_bytes},
    documents::guide::GuideDocument,
    identity::ReviewIdentity,
    validate::newer_version_message,
};

use crate::ports::{ArtifactProbe, ProbeStatus};

mod guide;
pub use guide::build_guide_view;

#[cfg(test)]
mod tests;

/// A structured guide that cannot be shown for the current review.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GuideProblem {
    /// Why the guide is unavailable.
    pub status: ArtifactStatus,
    /// Diagnostic to display next to the fallback.
    pub message: String,
}

/// Validates the structured guide and verifies that it belongs to this scope.
pub fn classify_guide_bytes(bytes: &[u8], comparison: &str) -> Result<GuideDocument, GuideProblem> {
    let (status, message) = match decode_guide_bytes(bytes) {
        DecodeOutcome::Document(guide) if guide.comparison == comparison => return Ok(guide),
        DecodeOutcome::Document(guide) => (
            ArtifactStatus::Mismatch,
            format!(
                "prepared for comparison {} but this review compares {comparison}",
                guide.comparison
            ),
        ),
        DecodeOutcome::Corrupt(message) => (ArtifactStatus::Invalid, message),
        DecodeOutcome::Newer(version) => (ArtifactStatus::Newer, newer_version_message(version)),
    };
    Err(GuideProblem { status, message })
}

/// Presents the observed paths and their diagnostics for a pinned review.
pub fn create_companion_view(
    identity: &ReviewIdentity,
    probes: &BTreeMap<CompanionKind, ArtifactProbe>,
    guide_problem: Option<&GuideProblem>,
) -> CompanionView {
    use CompanionKind::{GuideJson, GuideMarkdown, Summary, TestPlan, Walkthrough, WalkthroughPdf};

    let view = |kind| create_artifact_view(identity, kind, probes.get(&kind), guide_problem);
    CompanionView {
        review_dir: identity.review_dir.display().to_string(),
        has_any: probes
            .values()
            .any(|probe| probe.status != ProbeStatus::Missing),
        artifacts: CompanionArtifacts {
            guide_json: view(GuideJson),
            guide_markdown: view(GuideMarkdown),
            summary: view(Summary),
            test_plan: view(TestPlan),
            walkthrough: view(Walkthrough),
            walkthrough_pdf: view(WalkthroughPdf),
        },
        guide: None,
    }
}

fn create_artifact_view(
    identity: &ReviewIdentity,
    kind: CompanionKind,
    probe: Option<&ArtifactProbe>,
    guide_problem: Option<&GuideProblem>,
) -> ArtifactView {
    let size_bytes = probe.and_then(|probe| probe.size_bytes);
    let probe_status = probe.map_or(&ProbeStatus::Missing, |probe| &probe.status);
    let (status, message) = match probe_status {
        ProbeStatus::Ready if kind == CompanionKind::GuideJson => guide_problem
            .map_or((ArtifactStatus::Ready, None), |problem| {
                (problem.status, Some(problem.message.clone()))
            }),
        ProbeStatus::Ready => (ArtifactStatus::Ready, None),
        ProbeStatus::Missing => (ArtifactStatus::Missing, Some("not found".to_owned())),
        ProbeStatus::Unreadable(message) => (ArtifactStatus::Unreadable, Some(message.clone())),
        ProbeStatus::TooLarge => (
            ArtifactStatus::TooLarge,
            Some(size_bytes.map_or_else(
                || "larger than 1 MiB".to_owned(),
                |bytes| format!("larger than 1 MiB ({bytes} bytes)"),
            )),
        ),
    };
    let path = probe.map_or_else(
        || identity.companion_path(kind).display().to_string(),
        |probe| probe.path.display().to_string(),
    );
    ArtifactView {
        kind,
        path,
        status,
        message,
        size_bytes,
        modified_at: probe.and_then(|probe| probe.modified_at.clone()),
    }
}

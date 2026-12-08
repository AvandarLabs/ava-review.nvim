//! Observe companion artifacts for the pinned review.

use std::collections::BTreeMap;

use anyhow::{Context, Result, ensure};
use review_model::{CompanionDocument, CompanionKind, CompanionView, Event, FileRow, TreeRow};
use review_protocol::documents::guide::GuideDocument;

use crate::{
    ports::{ArtifactProbe, CompanionPoll},
    presenter::companion::{
        GuideProblem, build_guide_view, classify_guide_bytes, create_companion_view,
    },
};

use super::ReviewSession;

#[derive(Default)]
pub(super) struct CompanionState {
    probes: BTreeMap<CompanionKind, ArtifactProbe>,
    pub(super) guide: Option<GuideDocument>,
    guide_problem: Option<GuideProblem>,
}

impl ReviewSession {
    /// Polls the pinned review without changing any companion artifact.
    pub fn poll_companion_state(&mut self) -> Result<()> {
        self.refresh_companion();
        Ok(())
    }

    /// Reads the current text directly from a pinned review's Markdown artifact.
    pub fn companion_document(&self, kind: CompanionKind) -> Result<CompanionDocument> {
        let identity = self
            .review_identity()
            .context("no pinned review directory")?;
        ensure!(
            kind.is_markdown(),
            "{} is not a Markdown companion document",
            identity.companion_path(kind).display()
        );
        let protocol = self.ports.protocol.as_ref().context("no companion store")?;
        let document = protocol.companion.read_text(kind)?;
        Ok(CompanionDocument {
            kind,
            path: document.path.display().to_string(),
            text: document.text,
            modified_at: document.modified_at,
        })
    }

    pub(super) fn bind_companion(&mut self) {
        if let (Some(identity), Some(protocol)) = (self.review_identity(), &self.ports.protocol) {
            protocol
                .companion
                .bind_review_dir(&identity.review_dir, &identity.pdf_name);
            self.refresh_companion();
        }
    }

    pub(super) fn companion_view(
        &self,
        files: &[FileRow],
        tree: &[TreeRow],
    ) -> Option<CompanionView> {
        let identity = self.review_identity()?;
        let mut companion = create_companion_view(
            identity,
            &self.companion.probes,
            self.companion.guide_problem.as_ref(),
        );
        companion.guide = self
            .companion
            .guide
            .as_ref()
            .map(|guide| build_guide_view(guide, files, tree, &self.threads));
        Some(companion)
    }

    fn refresh_companion(&mut self) {
        let (Some(identity), Some(protocol)) =
            (self.protocol.identity.as_ref(), &self.ports.protocol)
        else {
            return;
        };
        let CompanionPoll {
            artifacts,
            changed,
            guide_bytes,
        } = protocol.companion.poll();
        self.companion.probes = artifacts;
        if changed.contains(&CompanionKind::GuideJson) {
            self.companion
                .update_guide(guide_bytes.as_deref(), &identity.comparison);
        }
        if !changed.is_empty() {
            self.publish(&Event::CompanionChanged {
                kinds: changed,
                view: Box::new(self.view()),
            });
        }
    }
}

impl CompanionState {
    fn update_guide(&mut self, bytes: Option<&[u8]>, comparison: &str) {
        let classified = bytes.map(|bytes| classify_guide_bytes(bytes, comparison));
        self.guide = None;
        self.guide_problem = None;
        match classified {
            Some(Ok(guide)) => self.guide = Some(guide),
            Some(Err(problem)) => self.guide_problem = Some(problem),
            None => (),
        }
    }
}

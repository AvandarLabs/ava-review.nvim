//! Resolve and pin shared state from the checkout and verified PR metadata.

use anyhow::{Result, ensure};
use review_model::{
    DriftView, Event, IdentityView, ProtocolView, ProtocolWarning, PullRequest, SyncState,
};
use review_protocol::identity::{ReviewIdentity, create_review_identity_from_inputs};

use crate::ports::{PrIndexEntry, ReviewDirRequest};

use super::{ReviewSession, SessionTarget};

#[derive(Default)]
pub(super) struct ProtocolState {
    pub(super) identity: Option<ReviewIdentity>,
    pub(super) drift: Option<DriftView>,
    pub(super) warnings: Vec<ProtocolWarning>,
}

impl ReviewSession {
    /// The pinned canonical review identity, when available.
    #[must_use]
    pub const fn review_identity(&self) -> Option<&ReviewIdentity> {
        self.protocol.identity.as_ref()
    }

    pub(super) fn pin_local_identity(&mut self) -> Result<()> {
        if self.ports.protocol.is_none() {
            return Ok(());
        }
        let Some(context) = self.local_context() else {
            return Ok(());
        };
        let comparison = if context.comparison.is_empty() {
            &context.base_ref
        } else {
            &context.comparison
        };
        let comparison = comparison.to_owned();
        self.pin_identity(&comparison, None)?;
        if let SessionTarget::Local(context) = &mut self.target
            && let Some(identity) = &self.protocol.identity
        {
            context.comparison.clone_from(&identity.comparison);
            context.branch.clone_from(&identity.branch);
            context.scope_kind = Some(identity.scope_kind);
        }
        Ok(())
    }

    pub(super) fn pin_pr_from_metadata(
        &mut self,
        requested_number: u64,
        pr: &PullRequest,
    ) -> Result<()> {
        if self.ports.protocol.is_none() || self.protocol.identity.is_some() {
            return Ok(());
        }
        ensure!(
            pr.number == requested_number
                && !pr.owner.is_empty()
                && !pr.repo.is_empty()
                && !pr.base_ref.is_empty(),
            "GitHub did not report valid base metadata for pull request #{requested_number}"
        );
        let pr_entry = PrIndexEntry {
            owner: pr.owner.clone(),
            repo: pr.repo.clone(),
            number: pr.number,
        };
        self.pin_identity(&format!("origin/{}", pr.base_ref), Some(&pr_entry))?;
        self.publish(&Event::ProtocolStateChanged {
            view: Box::new(self.view()),
        });
        Ok(())
    }

    pub(super) fn pin_identity(
        &mut self,
        comparison: &str,
        pr: Option<&PrIndexEntry>,
    ) -> Result<()> {
        let Some(protocol) = &self.ports.protocol else {
            return Ok(());
        };
        let inputs = self.ports.workspace.probe_address_inputs()?;
        let identity = create_review_identity_from_inputs(
            &protocol.directory.state_root(),
            &inputs,
            comparison,
        )?;
        let report = protocol.directory.prepare(&ReviewDirRequest {
            identity: &identity,
            pr,
        })?;
        self.ports.store.bind_review_dir(&identity.review_dir)?;
        protocol.canonical.bind_review_dir(&identity.review_dir)?;
        self.load_pinned_session(&identity)?;
        self.protocol.identity = Some(identity);
        self.protocol.warnings = report
            .warnings
            .into_iter()
            .map(|message| ProtocolWarning {
                file: None,
                message,
            })
            .collect();
        Ok(())
    }

    fn load_pinned_session(&mut self, identity: &ReviewIdentity) -> Result<()> {
        let daemon = self.saved.session.clone();
        let mut saved = self.ports.store.load()?;
        if daemon.pid.is_some() {
            saved.session.pid = daemon.pid;
            saved.session.worktree = daemon.worktree;
            saved.session.socket = daemon.socket;
        }
        saved.session.identity = Some(identity.clone());
        self.sync = saved
            .session
            .last_synced_at
            .map_or(SyncState::Never, |at| SyncState::Synced { at });
        self.threads = saved.registry.threads.clone();
        self.threads.extend(saved.local.threads.clone());
        self.saved = saved;
        if self.saved.session.pid.is_some() {
            self.ports.store.save(&self.saved)?;
        }
        Ok(())
    }

    pub(super) fn protocol_view(&self) -> Option<ProtocolView> {
        self.ports.protocol.as_ref()?;
        let mut warnings = self.protocol.warnings.clone();
        if self.protocol.identity.is_none() {
            warnings.push(ProtocolWarning {
                file: None,
                message: "Waiting for GitHub to report this pull request's base branch before writing review state.".into(),
            });
        }
        Some(ProtocolView {
            identity: self.protocol.identity.as_ref().map(IdentityView::from),
            is_paused: self.protocol.drift.is_some(),
            drift: self.protocol.drift.clone(),
            warnings,
        })
    }
}

//! Resolve and pin shared state from the checkout and verified PR metadata.

use anyhow::{Result, bail, ensure};
use review_model::{
    DriftKind, DriftView, Event, IdentityView, ProtocolView, ProtocolWarning, PullRequest,
    SyncState,
};
use review_protocol::identity::{ReviewIdentity, create_review_identity_from_inputs};

use crate::ports::{PrIndexEntry, ReviewDirRequest};

use super::{ReviewSession, SessionTarget};

#[derive(Default)]
pub(super) struct ProtocolState {
    pub(super) identity: Option<ReviewIdentity>,
    pub(super) threads: review_protocol::documents::threads::ThreadsDocument,
    pub(super) threads_warning: Option<String>,
    pub(super) viewed: review_protocol::documents::viewed::ViewedDocument,
    pub(super) viewed_warning: Option<String>,
    pub(super) drift: Option<DriftView>,
    pub(super) pr_drift: Option<DriftView>,
    pub(super) warnings: Vec<ProtocolWarning>,
    base_warning: Option<String>,
}

impl ReviewSession {
    pub(super) fn ensure_protocol_writable(&self) -> Result<()> {
        if self.ports.protocol.is_none() {
            return Ok(());
        }
        if let Some(drift) = self.active_drift() {
            bail!(
                "review paused: it is pinned to {} but now observes {}. Run :AvaReview retarget to move the review there, or reopen the review.",
                drift.pinned,
                drift.observed
            );
        }
        let Some(identity) = &self.protocol.identity else {
            bail!(
                "review state is not writable yet: waiting for GitHub to report this pull request's base branch"
            );
        };
        let branch = self.ports.workspace.probe_branch_input()?;
        ensure!(
            branch == identity.branch,
            "review paused: it is pinned to {} but now observes {branch}. Run :AvaReview retarget or reopen the review.",
            identity.branch
        );
        Ok(())
    }

    pub(super) fn active_drift(&self) -> Option<&DriftView> {
        self.protocol
            .drift
            .as_ref()
            .or(self.protocol.pr_drift.as_ref())
    }

    pub(super) fn check_branch_drift(&mut self) -> Result<()> {
        let Some(identity) = &self.protocol.identity else {
            return Ok(());
        };
        let observed = self.ports.workspace.probe_branch_input()?;
        let next_branch_drift = (identity.branch != observed).then(|| DriftView {
            kind: if observed.starts_with("detached-") {
                DriftKind::DetachedHead
            } else {
                DriftKind::Branch
            },
            pinned: identity.branch.clone(),
            observed,
        });
        if self.protocol.drift != next_branch_drift {
            self.protocol.drift = next_branch_drift;
            self.publish(&Event::ProtocolStateChanged {
                view: Box::new(self.view()),
            });
        }
        Ok(())
    }

    pub(super) fn check_pr_base_drift(&mut self, base_ref_name: &str) {
        let Some(identity) = &self.protocol.identity else {
            return;
        };
        let observed = format!("origin/{base_ref_name}");
        let next_pr_base_drift = (identity.comparison != observed).then(|| DriftView {
            kind: DriftKind::PrBase,
            pinned: identity.comparison.clone(),
            observed,
        });
        if self.protocol.pr_drift != next_pr_base_drift {
            self.protocol.pr_drift = next_pr_base_drift;
            self.publish(&Event::ProtocolStateChanged {
                view: Box::new(self.view()),
            });
        }
    }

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
        let prepared = self
            .ports
            .store
            .bind_review_dir(&identity.review_dir)
            .and_then(|()| protocol.canonical.bind_review_dir(&identity.review_dir));
        let prepared = prepared.and_then(|()| self.load_pinned_session(&identity));
        if let Err(error) = prepared {
            if let Some(protocol) = self.ports.protocol.as_ref() {
                protocol.directory.release(&identity);
            }
            return Err(error);
        }
        let index = self.record_protocol_index(&identity, pr);
        self.protocol.identity = Some(identity);
        self.protocol.warnings = report
            .warnings
            .into_iter()
            .chain(index.err().map(|error| format!("{error:#}")))
            .map(|message| ProtocolWarning {
                file: None,
                message,
            })
            .collect();
        self.load_protocol_viewed();
        self.load_protocol_threads();
        self.bind_companion();
        Ok(())
    }

    pub(super) fn record_protocol_index(
        &self,
        identity: &ReviewIdentity,
        pr: Option<&PrIndexEntry>,
    ) -> Result<()> {
        self.ports.protocol.as_ref().map_or(Ok(()), |protocol| {
            protocol
                .directory
                .record_index(&ReviewDirRequest { identity, pr })
        })
    }

    pub(super) fn load_pinned_session(&mut self, identity: &ReviewIdentity) -> Result<()> {
        let daemon = self.saved.session.clone();
        self.ports
            .store
            .settle_queue_transfer(&identity.state_root)?;
        let mut saved = self.ports.store.load()?;
        if daemon.pid.is_some() {
            saved.session.pid = daemon.pid;
            saved.session.worktree = daemon.worktree;
            saved.session.socket = daemon.socket;
        }
        saved.session.identity = Some(identity.clone());
        if saved.session.pid.is_some() {
            self.ports.store.save(&saved)?;
        }
        self.sync = saved
            .session
            .last_synced_at
            .map_or(SyncState::Never, |at| SyncState::Synced { at });
        self.threads = if self.is_linked() {
            saved.registry.threads.clone()
        } else {
            Vec::new()
        };
        self.threads.extend(saved.local.threads.clone());
        self.saved = saved;
        Ok(())
    }

    pub(super) fn ensure_cached_pr_matches(&self, requested: &PullRequest) -> Result<()> {
        if self.ports.protocol.is_some()
            && let Some(saved) = &self.saved.session.pr
        {
            ensure!(
                saved.owner.eq_ignore_ascii_case(&requested.owner)
                    && saved.repo.eq_ignore_ascii_case(&requested.repo)
                    && saved.number == requested.number,
                "the private GitHub state belongs to {}/{}#{}. Open the requested PR on its own checkout branch",
                saved.owner,
                saved.repo,
                saved.number
            );
        }
        Ok(())
    }

    pub(super) fn refresh_pr_base_ref(&mut self) {
        let Some(identity) = &self.protocol.identity else {
            return;
        };
        let Some(pr) = self.saved.session.pr.as_ref() else {
            return;
        };
        let expected = format!("{}/{}", pr.owner, pr.repo);
        let label = format!("origin/{}", pr.base_ref);
        let warning = if identity.repo_key.eq_ignore_ascii_case(&expected) {
            match self.ports.workspace.fetch_base_ref(&pr.base_ref) {
                Ok(oid) if oid == pr.base_sha => None,
                Ok(oid) => Some(format!(
                    "{label} is at {oid} but GitHub reports base {}. Skill diffs may differ from the viewer's.",
                    pr.base_sha,
                )),
                Err(error) => Some(format!(
                    "Could not fetch {label} ({error:#}). Skill diffs may differ from the viewer's."
                )),
            }
        } else {
            Some(format!(
                "Origin is not {expected}. {label} refers to origin's copy of the base branch. Skill diffs may differ from the viewer's."
            ))
        };
        if self.protocol.base_warning != warning {
            self.protocol.base_warning = warning;
            self.publish(&Event::ProtocolStateChanged {
                view: Box::new(self.view()),
            });
        }
    }

    pub(super) fn protocol_view(&self) -> Option<ProtocolView> {
        self.ports.protocol.as_ref()?;
        Some(ProtocolView {
            identity: self.protocol.identity.as_ref().map(IdentityView::from),
            is_paused: self.active_drift().is_some(),
            drift: self.active_drift().cloned(),
            warnings: self.protocol_warnings(),
        })
    }

    fn protocol_warnings(&self) -> Vec<ProtocolWarning> {
        let mut warnings = self.protocol.warnings.clone();
        if let Some(transfer) = &self.saved.registry.queue_transfer {
            warnings.push(ProtocolWarning {
                file: Some("github.json".into()),
                message: format!(
                    "GitHub queue transfer to {} is pending. Check out the destination and retarget to finish it.",
                    transfer.target.display()
                ),
            });
        }
        warnings.extend(self.ports.store.refused_files().into_iter().map(|message| {
            ProtocolWarning {
                file: None,
                message,
            }
        }));
        if let Some(message) = &self.protocol.base_warning {
            warnings.push(ProtocolWarning {
                file: None,
                message: message.clone(),
            });
        }
        if self.is_linked()
            && self
                .protocol
                .identity
                .as_ref()
                .is_some_and(|id| id.branch.starts_with("detached-"))
        {
            warnings.push(ProtocolWarning {file: None, message: "This pull request worktree is on a detached HEAD. Moving HEAD pauses the review until :AvaReview retarget or reopen.".into() });
        }
        if let Some(message) = &self.protocol.threads_warning {
            warnings.push(ProtocolWarning {
                file: Some("threads.json".into()),
                message: message.clone(),
            });
        }
        if let Some(message) = &self.protocol.viewed_warning {
            warnings.push(ProtocolWarning {
                file: Some("viewed.json".into()),
                message: message.clone(),
            });
        }
        if self.protocol.identity.is_none() {
            warnings.push(ProtocolWarning {
                file: None,
                message: "Waiting for GitHub to report this pull request's base branch before writing review state.".into(),
            });
        }
        warnings
    }
}

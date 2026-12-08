//! Explicit drift recovery and local-to-PR address changes.

use std::collections::BTreeSet;

use anyhow::{Context, Result, ensure};
use review_model::{AnchorKind, Event, ProtocolWarning, PullRequest, SessionView, Side};
use review_protocol::identity::{ReviewIdentity, create_review_identity_from_inputs};

use super::{ReviewSession, SessionTarget};
use crate::{
    ports::{CopyMergeReport, CopyMergeRequest, PrIndexEntry, ReviewDirRequest},
    reanchor::extract_snapshot_from_text,
};

impl ReviewSession {
    /// Copies the paused review into the address now reported by the checkout.
    pub fn retarget_review(&mut self) -> Result<SessionView> {
        self.check_branch_drift()?;
        ensure!(
            self.active_drift().is_some(),
            "nothing to retarget: the review is not paused"
        );
        let pr = if self.is_linked() {
            self.saved.session.pr.clone()
        } else {
            None
        };
        if let Some(pr) = &pr {
            self.retarget_to_protocol_pr(pr)?;
        } else {
            let label = self
                .review_identity()
                .context("no pinned review")?
                .comparison
                .clone();
            let base = self.local_context().and_then(|context| {
                self.ports
                    .workspace
                    .resolve_ref(&context.base_ref)
                    .ok()
                    .or_else(|| Some(context.base_sha.clone()))
            });
            self.retarget_protocol(&label, None, base.as_deref())?;
        }
        if pr.is_some() {
            return self.sync();
        }
        self.refresh_local_files();
        Ok(self.view())
    }

    pub(super) fn retarget_to_protocol_pr(&mut self, pr: &PullRequest) -> Result<()> {
        let entry = PrIndexEntry {
            owner: pr.owner.clone(),
            repo: pr.repo.clone(),
            number: pr.number,
        };
        self.retarget_protocol(
            &format!("origin/{}", pr.base_ref),
            Some(&entry),
            Some(&pr.base_sha),
        )
    }

    fn retarget_protocol(
        &mut self,
        comparison: &str,
        pr: Option<&PrIndexEntry>,
        new_base: Option<&str>,
    ) -> Result<()> {
        let source = self.review_identity().context("no pinned review")?.clone();
        let protocol = self
            .ports
            .protocol
            .as_ref()
            .context("missing protocol store")?;
        let inputs = self.ports.workspace.probe_address_inputs()?;
        let target = create_review_identity_from_inputs(
            &protocol.directory.state_root(),
            &inputs,
            comparison,
        )?;
        let request = ReviewDirRequest {
            identity: &target,
            pr,
        };
        if source.review_dir == target.review_dir {
            return self.link_in_place(&request);
        }
        let report = protocol.directory.prepare(&request)?;
        let carry_forge = pr.is_some();
        let merged = self.copy_retarget_state(&source, &target, new_base, carry_forge)?;
        let retired = self
            .ports
            .store
            .clear_review_daemon(&source.review_dir, carry_forge);
        if let Some(protocol) = self.ports.protocol.as_ref() {
            protocol.directory.release(&source);
        }
        let index = self.record_protocol_index(&target, pr);
        self.protocol.identity = Some(target);
        self.protocol.drift = None;
        self.protocol.pr_drift = None;
        self.protocol.warnings.extend(
            report
                .warnings
                .into_iter()
                .chain(index.err().map(|error| format!("{error:#}")))
                .chain(retired.err().map(|error| format!("{error:#}")))
                .chain(merged.divergent_thread_ids.into_iter().map(|id| {
                    format!(
                        "The destination already has a different thread {id}. Its version was kept."
                    )
                }))
                .map(|message| ProtocolWarning {
                    file: None,
                    message,
                }),
        );
        self.refresh_retargeted_session();
        Ok(())
    }

    fn link_in_place(&mut self, request: &ReviewDirRequest<'_>) -> Result<()> {
        let protocol = self
            .ports
            .protocol
            .as_ref()
            .context("missing protocol store")?;
        protocol.directory.bind_pr_owner(request)?;
        if let Err(error) = protocol.directory.record_index(request) {
            self.protocol.warnings.push(ProtocolWarning {
                file: None,
                message: format!("{error:#}"),
            });
        }
        Ok(())
    }

    fn copy_retarget_state(
        &mut self,
        source: &ReviewIdentity,
        target: &ReviewIdentity,
        new_base: Option<&str>,
        carry_forge: bool,
    ) -> Result<CopyMergeReport> {
        let protocol = self
            .ports
            .protocol
            .as_ref()
            .context("missing protocol store")?;
        let verified_left_thread_ids = self.verified_left_threads(new_base);
        let merged = match protocol.canonical.copy_merge_into(&CopyMergeRequest {
            target_review_dir: target.review_dir.clone(),
            verified_left_thread_ids,
        }) {
            Ok(report) => report,
            Err(error) => {
                protocol.directory.release(target);
                return Err(error);
            }
        };
        let prepared = self
            .ports
            .store
            .carry_forward_into(&target.review_dir, carry_forge)
            .and_then(|()| self.load_pinned_session(target));
        if let Err(error) = prepared {
            let protocol = self
                .ports
                .protocol
                .as_ref()
                .context("missing protocol store")?;
            protocol.directory.release(target);
            protocol.canonical.bind_review_dir(&source.review_dir)?;
            self.ports.store.bind_review_dir(&source.review_dir)?;
            if let Ok(saved) = self.ports.store.load() {
                self.saved.registry.queue_transfer = saved.registry.queue_transfer;
            }
            return Err(error);
        }
        Ok(merged)
    }

    fn refresh_retargeted_session(&mut self) {
        if let Some(identity) = self.protocol.identity.as_ref()
            && let SessionTarget::Local(context) = &mut self.target
        {
            context.branch.clone_from(&identity.branch);
            context.comparison.clone_from(&identity.comparison);
            context.scope_kind = Some(identity.scope_kind);
        }
        self.base_cache = super::diffs::BaseCache::default();
        self.disk_digests = None;
        self.load_protocol_viewed();
        self.load_protocol_threads();
        self.bind_companion();
        self.publish(&Event::ProtocolStateChanged {
            view: Box::new(self.view()),
        });
    }

    fn verified_left_threads(&self, new_base: Option<&str>) -> Option<BTreeSet<String>> {
        let base = self.ports.workspace.merge_base(new_base?).ok();
        if base.as_ref() == Some(&self.base_cache.merge_base) {
            return None;
        }
        Some(
            self.threads
                .iter()
                .filter_map(|thread| {
                    let anchor = &thread.anchor;
                    if anchor.side != Side::Left
                        || !matches!(anchor.kind, AnchorKind::Line | AnchorKind::Range)
                    {
                        return None;
                    }
                    let bytes = self
                        .ports
                        .workspace
                        .file_at(base.as_deref()?, anchor.file.as_deref()?)
                        .ok()
                        .flatten()?;
                    if bytes.len() > super::diffs::MAX_DIFF_BYTES {
                        return None;
                    }
                    let text = std::str::from_utf8(&bytes).ok()?;
                    (extract_snapshot_from_text(text, anchor)? == *anchor.snapshot.as_ref()?)
                        .then(|| thread.id.clone())
                })
                .collect(),
        )
    }
}

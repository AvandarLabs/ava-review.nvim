//! Local findings produced by legacy pre-pass tools.

use anyhow::Result;
use review_model::{
    AgentThreadState, Anchor, AnchorKind, Event, Origin, PrepassFinding, SessionView, Side, Thread,
    ThreadState,
};
use review_protocol::{
    delta::threads::ThreadsDelta, documents::threads::Category,
    severity_tag::split_leading_severity_tag,
};

use super::ReviewSession;
use crate::reanchor::normalize_prepass_anchor;

impl ReviewSession {
    /// Creates answered local threads from non-blank pre-pass `findings`,
    /// capturing disk snapshots on `Side::Right` line/range anchors.
    pub fn prepass_write(
        &mut self,
        findings: Vec<PrepassFinding>,
    ) -> Result<(Vec<Thread>, SessionView)> {
        self.ensure_protocol_writable()?;
        if self.ports.protocol.is_some() {
            return self.prepass_write_protocol(findings);
        }
        let mut prepared = Vec::new();
        for finding in findings {
            if let Some(normalized) = self.normalize_prepass_finding(finding)? {
                prepared.push(normalized);
            }
        }
        if prepared.is_empty() {
            return Ok((Vec::new(), self.view()));
        }
        let previous_threads = self.threads.clone();
        let previous_local = self.saved.local.clone();
        let mut created = Vec::with_capacity(prepared.len());
        for (anchor, author, body) in prepared {
            created.push(self.append_prepass_thread(anchor, &author, &body));
        }
        if let Err(error) = self.split_and_save_threads() {
            self.threads = previous_threads;
            self.saved.local = previous_local;
            return Err(error);
        }
        let view = self.view();
        self.publish(&Event::ThreadsChanged {
            view: Box::new(view.clone()),
        });
        self.publish(&Event::AgentPrepassWritten {
            count: created.len(),
            view: Box::new(view.clone()),
        });
        Ok((created, view))
    }

    fn prepass_write_protocol(
        &mut self,
        findings: Vec<PrepassFinding>,
    ) -> Result<(Vec<Thread>, SessionView)> {
        let mut drafts = Vec::new();
        for finding in findings {
            let explicit_severity = finding.severity;
            let category = finding.category.unwrap_or(Category::Finding);
            if let Some((anchor, author, body)) = self.normalize_prepass_finding(finding)? {
                let (tag, body) = split_leading_severity_tag(&body);
                if !body.trim().is_empty() {
                    let message = self.protocol_message_draft(&body, Some(&author));
                    let mut draft = self.protocol_thread_draft(anchor, message);
                    draft.category = category;
                    draft.severity = explicit_severity.or(tag);
                    drafts.push(draft);
                }
            }
        }
        if drafts.is_empty() {
            return Ok((Vec::new(), self.view()));
        }
        let result = self.apply_protocol_threads(&ThreadsDelta::CreateThreads(drafts))?;
        let created = result
            .created_thread_ids
            .iter()
            .filter_map(|id| self.find_thread(id).cloned())
            .collect::<Vec<_>>();
        let view = self.save_and_announce_threads()?;
        self.publish(&Event::AgentPrepassWritten {
            count: created.len(),
            view: Box::new(view.clone()),
        });
        Ok((created, view))
    }

    fn normalize_prepass_finding(
        &self,
        finding: PrepassFinding,
    ) -> Result<Option<(Anchor, String, String)>> {
        if finding.body.trim().is_empty() {
            return Ok(None);
        }
        let mut anchor = normalize_prepass_anchor(finding.anchor)?;
        self.validate_local_anchor_file(&anchor)?;
        if anchor.side == Side::Right
            && matches!(anchor.kind, AnchorKind::Line | AnchorKind::Range)
            && let Some(path) = anchor.file.as_deref()
        {
            anchor.snapshot = self.capture_disk_snapshot(path, &anchor);
        }
        let author = finding
            .author
            .as_deref()
            .map(str::trim)
            .filter(|name| !name.is_empty())
            .unwrap_or("agent")
            .to_owned();
        Ok(Some((anchor, author, finding.body)))
    }

    fn append_prepass_thread(&mut self, anchor: Anchor, author: &str, body: &str) -> Thread {
        let sequence = self.allocate_local_id();
        let thread_id = format!("loc-{sequence}");
        let message_id = format!("loc-m-{sequence}");
        let message = self.create_local_message(&message_id, Some(author), body, false);
        let thread = Thread {
            category: None,
            severity: None,
            id: thread_id,
            origin: Origin::Local,
            anchor,
            state: ThreadState::Open,
            outdated: false,
            messages: vec![message],
            agent: Some(AgentThreadState::Answered),
            promoted_to: None,
        };
        self.threads.push(thread.clone());
        thread
    }
}

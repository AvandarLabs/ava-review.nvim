//! Agent launch plans, two-phase comment dispatch, and pre-pass writes for
//! `ReviewSession`.

use anyhow::{Result, bail};
use review_model::{
    AgentDispatch, AgentKind, AgentLaunchPlan, AgentProfile, AgentRound, AgentRoundKind,
    AgentThreadState, Event, Origin, SessionView,
};
mod prepass;

use super::{ReviewSession, SessionTarget};
use crate::agent::{
    build_conflict_prompt_from_paths, build_local_prepass_prompt_from_context,
    build_local_send_prompt_from_threads, build_prepass_prompt_from_pr,
    build_send_prompt_from_threads, build_uuid_v4_from_seed, seed_from_local_context,
    select_dispatchable_threads,
};
use crate::prompts;
use crate::reanchor::validate_safe_relative_path;

impl ReviewSession {
    /// Returns the launch/resume plan for `kind`, allocating and persisting a
    /// stable RFC 4122 v4 UUID on first launch or when switching agent kinds.
    pub fn prepare_agent_launch(&mut self, kind: AgentKind) -> Result<AgentLaunchPlan> {
        if self.saved.session.agent_kind == Some(kind)
            && let Some(existing_id) = self
                .saved
                .session
                .agent_session_id
                .as_deref()
                .filter(|id| !id.trim().is_empty())
        {
            return Ok(AgentLaunchPlan {
                kind,
                session_id: existing_id.to_owned(),
                is_resume: true,
                socket: self.saved.session.socket.clone(),
                profile: AgentProfile::from_kind(kind),
            });
        }
        let mut updated_saved = self.saved.clone();
        updated_saved.local.next_local_id += 1;
        let session_id = self.allocate_agent_session_id(updated_saved.local.next_local_id);
        updated_saved.session.agent_session_id = Some(session_id.clone());
        updated_saved.session.agent_kind = Some(kind);
        self.ports.store.save(&updated_saved)?;
        self.saved = updated_saved;
        Ok(AgentLaunchPlan {
            kind,
            session_id,
            is_resume: false,
            socket: self.saved.session.socket.clone(),
            profile: AgentProfile::from_kind(kind),
        })
    }

    /// Returns a fresh, non-resuming [`AgentLaunchPlan`] with a new RFC 4122 v4
    /// session UUID for `kind`, leaving the persisted primary agent session
    /// untouched.
    ///
    /// Use it when launching an isolated one-off agent run, such as a standalone
    /// pre-pass or explicit fresh terminal, without replacing the resumable
    /// primary session from [`Self::prepare_agent_launch`].
    pub fn prepare_agent_launch_fresh(&mut self, kind: AgentKind) -> Result<AgentLaunchPlan> {
        let mut updated_saved = self.saved.clone();
        updated_saved.local.next_local_id += 1;
        let session_id = self.allocate_agent_session_id(updated_saved.local.next_local_id);
        self.ports.store.save(&updated_saved)?;
        self.saved = updated_saved;
        Ok(AgentLaunchPlan {
            kind,
            session_id,
            is_resume: false,
            socket: self.saved.session.socket.clone(),
            profile: AgentProfile::from_kind(kind),
        })
    }

    fn allocate_agent_session_id(&self, next_local_id: u64) -> String {
        let seed = match &self.target {
            SessionTarget::Pr { number } => *number,
            SessionTarget::Local(context) => seed_from_local_context(context),
        };
        build_uuid_v4_from_seed(seed, self.ports.clock.now(), next_local_id)
    }

    /// Prepares a prompt and dispatch metadata for unsent local threads (or
    /// `only_thread_id` when specified) without mutating delivery state.
    pub fn prepare_send(
        &self,
        only_thread_id: Option<&str>,
        kind: AgentKind,
    ) -> Result<AgentDispatch> {
        self.ensure_protocol_writable()?;
        let selected = select_dispatchable_threads(&self.threads, only_thread_id);
        if selected.is_empty() {
            bail!("no unsent local comments to send");
        }
        let prompt = if let Some(identity) = self.review_identity() {
            if only_thread_id.is_some()
                && selected[0]
                    .messages
                    .last()
                    .is_some_and(|last| !last.viewer_did_author)
            {
                bail!(
                    "thread {} ends with the agent's reply. Reply to it before sending it again.",
                    selected[0].id
                );
            }
            prompts::respond(identity, kind, &selected)
        } else {
            match &self.target {
                SessionTarget::Pr { .. } => {
                    build_send_prompt_from_threads(self.synced_pr()?, &selected)
                }
                SessionTarget::Local(context) => {
                    build_local_send_prompt_from_threads(context, &selected)
                }
            }
        };
        Ok(AgentDispatch {
            round: self.saved.local.next_round.max(1),
            kind: AgentRoundKind::Send,
            thread_ids: selected.iter().map(|thread| thread.id.clone()).collect(),
            prompt,
            profile: AgentProfile::from_kind(kind),
        })
    }

    /// Records a confirmed agent dispatch round, marks matching local threads as
    /// [`AgentThreadState::Sent`], and emits update events.
    pub fn confirm_send(
        &mut self,
        round: u64,
        kind: AgentRoundKind,
        thread_ids: &[String],
        prompt: &str,
    ) -> Result<(AgentRound, SessionView)> {
        self.ensure_protocol_writable()?;
        self.validate_confirm_send(round, kind, thread_ids)?;
        let entry = AgentRound {
            round,
            kind,
            thread_ids: thread_ids.to_vec(),
            prompt: prompt.to_owned(),
            sent_at: self.ports.clock.now(),
        };
        self.ports.store.append_round(&entry)?;
        let previous_threads = self.threads.clone();
        let previous_local = self.saved.local.clone();
        let did_threads_change = self.mark_threads_sent(round, thread_ids);
        self.saved.local.next_round = round.saturating_add(1);
        if let Err(error) = self.split_and_save_threads() {
            self.threads = previous_threads;
            self.saved.local = previous_local;
            return Err(error);
        }
        let view = self.view();
        if !thread_ids.is_empty() && did_threads_change {
            self.publish(&Event::ThreadsChanged {
                view: Box::new(view.clone()),
            });
        }
        self.publish(&Event::AgentRound {
            round: entry.clone(),
            view: Box::new(view.clone()),
        });
        Ok((entry, view))
    }

    /// Prepares a pre-pass review prompt for the currently synced pull request
    /// or unlinked local worktree review.
    pub fn prepare_prepass(&self, kind: AgentKind) -> Result<AgentDispatch> {
        self.ensure_protocol_writable()?;
        let prompt = if let Some(identity) = self.review_identity() {
            prompts::critique(identity, kind)
        } else {
            match &self.target {
                SessionTarget::Pr { .. } => build_prepass_prompt_from_pr(self.synced_pr()?),
                SessionTarget::Local(context) => build_local_prepass_prompt_from_context(context),
            }
        };
        Ok(AgentDispatch {
            round: self.saved.local.next_round.max(1),
            kind: AgentRoundKind::Prepass,
            thread_ids: Vec::new(),
            prompt,
            profile: AgentProfile::from_kind(kind),
        })
    }

    /// Prepares a skill invocation to write review artifacts in this comparison.
    pub fn prepare_prep(&self, kind: AgentKind) -> Result<AgentDispatch> {
        self.ensure_protocol_writable()?;
        let Some(identity) = self.review_identity() else {
            bail!("open a comparison before preparing review artifacts")
        };
        Ok(AgentDispatch {
            round: self.saved.local.next_round.max(1),
            kind: AgentRoundKind::Prep,
            thread_ids: Vec::new(),
            prompt: prompts::prep(identity, kind),
            profile: AgentProfile::from_kind(kind),
        })
    }

    /// Prepares a conflict-resolution prompt for `conflicted_paths` after a
    /// dirty-worktree fast-forward hit stash-restore conflicts.
    pub fn prepare_conflict_resolution(
        &self,
        conflicted_paths: &[String],
        kind: AgentKind,
    ) -> Result<AgentDispatch> {
        let pr = self.require_linked_pr()?;
        let mut normalized_paths = Vec::with_capacity(conflicted_paths.len());
        for path in conflicted_paths {
            validate_safe_relative_path(path)?;
            if path.contains('`') {
                bail!("invalid conflicted path {path:?}");
            }
            if !normalized_paths
                .iter()
                .any(|existing_path| existing_path == path)
            {
                normalized_paths.push(path.clone());
            }
        }
        if normalized_paths.is_empty() {
            bail!("at least one conflicted path is required");
        }
        Ok(AgentDispatch {
            round: self.saved.local.next_round.max(1),
            kind: AgentRoundKind::Conflict,
            thread_ids: Vec::new(),
            prompt: build_conflict_prompt_from_paths(pr, &normalized_paths),
            profile: AgentProfile::from_kind(kind),
        })
    }

    fn validate_confirm_send(
        &self,
        round: u64,
        kind: AgentRoundKind,
        thread_ids: &[String],
    ) -> Result<()> {
        if round == 0 {
            bail!("agent round must be at least 1");
        }
        if round < self.saved.local.next_round {
            bail!(
                "stale or duplicate agent round {round} (expected >= {})",
                self.saved.local.next_round
            );
        }
        match kind {
            AgentRoundKind::Prep | AgentRoundKind::Prepass | AgentRoundKind::Conflict
                if !thread_ids.is_empty() =>
            {
                bail!(
                    "{} round cannot include thread IDs",
                    round_kind_to_label(kind)
                );
            }
            AgentRoundKind::Send if thread_ids.is_empty() => {
                bail!("send round requires at least one thread ID");
            }
            AgentRoundKind::Prep
            | AgentRoundKind::Prepass
            | AgentRoundKind::Conflict
            | AgentRoundKind::Send => Ok(()),
        }
    }

    fn mark_threads_sent(&mut self, round: u64, thread_ids: &[String]) -> bool {
        let mut did_threads_change = false;
        for thread in &mut self.threads {
            if thread.origin == Origin::Local
                && thread_ids.iter().any(|target_id| target_id == &thread.id)
            {
                let updated_state = Some(AgentThreadState::Sent { round });
                if thread.agent != updated_state {
                    thread.agent = updated_state;
                    did_threads_change = true;
                }
            }
        }
        did_threads_change
    }
}

const fn round_kind_to_label(kind: AgentRoundKind) -> &'static str {
    match kind {
        AgentRoundKind::Send => "send",
        AgentRoundKind::Prepass => "prepass",
        AgentRoundKind::Conflict => "conflict",
        AgentRoundKind::Prep => "prep",
    }
}

#[cfg(test)]
mod prepass_tests;
#[cfg(test)]
mod tests;

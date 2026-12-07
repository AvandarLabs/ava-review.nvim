//! Edits to existing threads shared with other review tools.

use anyhow::{Context, Result, bail};
use review_model::{
    AgentThreadState, AnchorKind, Message, Origin, ReactionContent, SessionView, Thread,
    ThreadState,
};
use review_protocol::{delta::threads::ThreadsDelta, documents::threads::ProtocolThreadState};

use super::ReviewSession;
use crate::comments::toggle_reaction_in_list;

impl ReviewSession {
    /// Appends a reviewer reply to local `thread_id` and marks it `Unsent`.
    pub(in crate::session) fn reply_local_thread(
        &mut self,
        thread_id: &str,
        body: &str,
    ) -> Result<(Thread, SessionView)> {
        self.ensure_protocol_writable()?;
        if body.trim().is_empty() {
            bail!("reply body cannot be empty");
        }
        if !self.is_local_thread(thread_id) {
            bail!("unknown local thread {thread_id}");
        }
        if self.ports.protocol.is_some() {
            return self.append_protocol_reply(thread_id, body, None);
        }
        let sequence = self.allocate_local_id();
        let message_id = format!("loc-m-{sequence}");
        let message = self.create_local_message(&message_id, None, body, true);
        let thread = self
            .find_thread_mut(thread_id)
            .with_context(|| format!("unknown local thread {thread_id}"))?;
        thread.messages.push(message);
        thread.agent = Some(AgentThreadState::Unsent);
        let updated = thread.clone();
        let view = self.save_and_announce_threads()?;
        Ok((updated, view))
    }

    pub(super) fn append_protocol_reply(
        &mut self,
        thread_id: &str,
        body: &str,
        author: Option<&str>,
    ) -> Result<(Thread, SessionView)> {
        let message = self.protocol_message_draft(body, author);
        self.apply_protocol_thread_update(
            &ThreadsDelta::AppendMessage {
                thread_id: thread_id.into(),
                message,
            },
            thread_id,
        )
    }

    /// Replaces the body of local `message_id` and persists the thread.
    pub(in crate::session) fn edit_local_message(
        &mut self,
        message_id: &str,
        body: &str,
    ) -> Result<(Thread, SessionView)> {
        self.ensure_protocol_writable()?;
        if body.trim().is_empty() {
            bail!("message body cannot be empty");
        }
        if self.ports.protocol.is_some() {
            let thread_id = self
                .threads
                .iter()
                .find(|thread| {
                    thread.origin == Origin::Local
                        && thread
                            .messages
                            .iter()
                            .any(|message| message.id == message_id)
                })
                .context("unknown local message")?
                .id
                .clone();
            return self.apply_protocol_thread_update(
                &ThreadsDelta::EditMessage {
                    message_id: message_id.into(),
                    body: body.into(),
                },
                &thread_id,
            );
        }
        let timestamp = self.ports.clock.now().to_string();
        self.mutate_local_message(message_id, |message| {
            body.clone_into(&mut message.body);
            message.updated = timestamp;
        })
    }

    /// Deletes local `message_id` and reconciles the thread's agent state.
    pub(in crate::session) fn delete_local_message(
        &mut self,
        message_id: &str,
    ) -> Result<SessionView> {
        self.ensure_protocol_writable()?;
        let thread_id = self
            .threads
            .iter()
            .find_map(|item| {
                (item.origin == Origin::Local
                    && item.messages.iter().any(|message| message.id == message_id))
                .then(|| item.id.clone())
            })
            .with_context(|| format!("unknown local message {message_id}"))?;
        if self.ports.protocol.is_some() {
            self.apply_protocol_threads(&ThreadsDelta::DeleteMessage {
                message_id: message_id.into(),
            })?;
            return self.save_and_announce_threads();
        }
        self.remove_message_from_threads(&thread_id, message_id);
        if let Some(thread) = self.find_thread_mut(&thread_id)
            && let Some(last) = thread.messages.last()
        {
            if !last.viewer_did_author {
                thread.agent = Some(AgentThreadState::Answered);
            } else if thread.agent == Some(AgentThreadState::Answered) {
                thread.agent = Some(AgentThreadState::Unsent);
            }
        }
        self.save_and_announce_threads()
    }

    /// Sets the resolved state of local code `thread_id`.
    pub(in crate::session) fn set_local_resolved(
        &mut self,
        thread_id: &str,
        is_resolved: bool,
    ) -> Result<(Thread, SessionView)> {
        self.ensure_protocol_writable()?;
        let canonical = self.ports.protocol.is_some();
        let thread = self
            .find_thread_mut(thread_id)
            .with_context(|| format!("unknown local thread {thread_id}"))?;
        if thread.origin != Origin::Local {
            bail!("thread {thread_id} is not a local thread");
        }
        if thread.anchor.kind == AnchorKind::Pr {
            bail!("pull-request conversation comments cannot be resolved");
        }
        if canonical {
            let state = if is_resolved {
                ProtocolThreadState::Resolved
            } else {
                ProtocolThreadState::Open
            };
            return self.apply_protocol_thread_update(
                &ThreadsDelta::SetState {
                    thread_id: thread_id.into(),
                    state,
                },
                thread_id,
            );
        }
        thread.state = if is_resolved {
            ThreadState::Resolved
        } else {
            ThreadState::Open
        };
        let updated = thread.clone();
        let view = self.save_and_announce_threads()?;
        Ok((updated, view))
    }

    /// Toggles `content` on local `message_id`.
    pub(in crate::session) fn toggle_local_reaction(
        &mut self,
        message_id: &str,
        content: ReactionContent,
    ) -> Result<(Thread, SessionView)> {
        self.ensure_protocol_writable()?;
        self.mutate_local_message(message_id, |message| {
            toggle_reaction_in_list(&mut message.reactions, content);
        })
    }

    fn mutate_local_message(
        &mut self,
        message_id: &str,
        update: impl FnOnce(&mut Message),
    ) -> Result<(Thread, SessionView)> {
        let thread = self
            .threads
            .iter_mut()
            .find(|item| {
                item.origin == Origin::Local
                    && item.messages.iter().any(|message| message.id == message_id)
            })
            .with_context(|| format!("unknown local message {message_id}"))?;
        let message = thread
            .messages
            .iter_mut()
            .find(|item| item.id == message_id)
            .context("message disappeared")?;
        update(message);
        let updated = thread.clone();
        let view = self.save_and_announce_threads()?;
        Ok((updated, view))
    }
}

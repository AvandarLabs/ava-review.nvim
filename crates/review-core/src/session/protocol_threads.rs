//! Shared local threads and the viewer's private thread metadata.

use anyhow::{Context, Result};
use review_model::{
    AgentThreadState, Anchor, AnchorKind, Message, Origin, SessionView, Side, Thread, ThreadState,
};
use review_protocol::{
    addressing::ScopeKind,
    delta::threads::{AnchorCas, AppliedThreads, MessageDraft, ThreadDraft, ThreadsDelta},
    documents::threads::{
        AuthorRole, Category, ProtocolAnchor, ProtocolAnchorKind, ProtocolSide, ProtocolThread,
        ProtocolThreadState, ThreadsDocument,
    },
};

use super::ReviewSession;
use crate::ports::FileRead;

impl ReviewSession {
    pub(super) fn load_protocol_threads(&mut self) {
        let Some(protocol) = self.ports.protocol.as_ref() else {
            return;
        };
        self.protocol.threads = ThreadsDocument::default();
        let read = protocol.canonical.load_threads();
        if !matches!(read, Ok(FileRead::Document(_))) {
            self.threads
                .retain(|thread| thread.origin == Origin::Github);
        }
        self.accept_protocol_threads(read);
    }

    pub(super) fn accept_protocol_threads(
        &mut self,
        read: Result<FileRead<ThreadsDocument>>,
    ) -> bool {
        let message = match read {
            Ok(FileRead::Document(document)) => {
                let changed = document != self.protocol.threads;
                self.protocol.threads = document;
                self.protocol.threads_warning = None;
                self.refresh_protocol_threads();
                return changed;
            }
            Ok(FileRead::Corrupt(message)) => {
                format!("Repair threads.json to resume writing: {message}")
            }
            Ok(FileRead::Newer(version)) => {
                format!("Upgrade ava-review to use threads.json version {version}")
            }
            Err(error) => format!("Cannot read threads.json: {error:#}"),
        };
        self.protocol.threads_warning = Some(message);
        false
    }

    fn refresh_protocol_threads(&mut self) {
        let previous = self
            .threads
            .iter()
            .filter(|thread| thread.origin == Origin::Local)
            .map(|thread| (thread.id.clone(), thread.clone()))
            .collect::<std::collections::BTreeMap<_, _>>();
        self.threads
            .retain(|thread| thread.origin == Origin::Github);
        self.threads.extend(
            self.protocol
                .threads
                .threads
                .iter()
                .map(|thread| protocol_thread_to_wire(thread, previous.get(&thread.id))),
        );
    }

    pub(super) fn apply_protocol_threads(
        &mut self,
        delta: &ThreadsDelta,
    ) -> Result<AppliedThreads> {
        self.ensure_protocol_writable()?;
        let result = self
            .ports
            .protocol
            .as_ref()
            .context("missing protocol store")?
            .canonical
            .apply_threads_delta(
                delta,
                &review_protocol::timestamp::format_unix_seconds_to_rfc3339(self.ports.clock.now()),
            );
        let applied = result?;
        if applied.before != self.protocol.threads {
            let previous = self.threads.clone();
            self.accept_protocol_threads(Ok(FileRead::Document(applied.before.clone())));
            self.announce_external_threads(&previous);
        }
        self.accept_protocol_threads(Ok(FileRead::Document(applied.document.clone())));
        Ok(applied)
    }

    pub(super) fn apply_protocol_thread_update(
        &mut self,
        delta: &ThreadsDelta,
        thread_id: &str,
    ) -> Result<(Thread, SessionView)> {
        let applied = self.apply_protocol_threads(delta)?;
        let id = applied
            .created_thread_ids
            .first()
            .map_or(thread_id, String::as_str);
        let thread = self
            .find_thread(id)
            .context("the updated local thread is missing")?
            .clone();
        let view = self.save_and_announce_threads()?;
        Ok((thread, view))
    }

    pub(super) fn protocol_thread_draft(
        &self,
        anchor: Anchor,
        message: MessageDraft,
    ) -> ThreadDraft {
        let mut anchor = anchor_to_protocol(anchor);
        anchor.commit = self
            .review_identity()
            .filter(|identity| identity.scope_kind == ScopeKind::BaseRef)
            .and_then(|_| self.ports.workspace.head_commit().ok())
            .filter(|oid| {
                matches!(oid.len(), 40 | 64) && oid.bytes().all(|byte| byte.is_ascii_hexdigit())
            });
        ThreadDraft {
            id: None,
            anchor,
            outdated: false,
            category: Category::Comment,
            severity: None,
            messages: vec![message],
        }
    }

    pub(super) fn protocol_message_draft(&self, body: &str, author: Option<&str>) -> MessageDraft {
        let author_role = if author.is_some() {
            AuthorRole::Agent
        } else {
            AuthorRole::Human
        };
        let author = author
            .map(str::to_owned)
            .or_else(|| self.saved.registry.viewer_login.clone())
            .or_else(|| std::env::var("USER").ok().filter(|name| !name.is_empty()))
            .unwrap_or_else(|| "you".to_owned());
        MessageDraft {
            id: None,
            author,
            author_role,
            body: body.to_owned(),
            created_at: None,
            updated_at: None,
        }
    }

    pub(super) fn persist_protocol_reanchors(&mut self) -> Result<()> {
        let updates = self
            .protocol
            .threads
            .threads
            .iter()
            .filter_map(|current| {
                let wire = self.find_thread(&current.id)?;
                let anchor = anchor_to_protocol(wire.anchor.clone());
                (anchor != current.anchor || wire.outdated != current.outdated).then(|| AnchorCas {
                    thread_id: current.id.clone(),
                    anchor,
                    outdated: wire.outdated,
                    expected_anchor: current.anchor.clone(),
                    expected_outdated: current.outdated,
                })
            })
            .collect::<Vec<_>>();
        if !updates.is_empty() {
            self.apply_protocol_threads(&ThreadsDelta::UpdateAnchors(updates))?;
        }
        Ok(())
    }
}

/// Converts a canonical thread into its viewer representation.
#[must_use]
pub fn protocol_thread_to_wire(thread: &ProtocolThread, private: Option<&Thread>) -> Thread {
    let messages = protocol_messages_to_wire(thread, private);
    let agent = if messages
        .last()
        .is_some_and(|last| last.author_role == Some(AuthorRole::Agent))
    {
        AgentThreadState::Answered
    } else if let Some(previous) = private
        && let Some(AgentThreadState::Sent { round }) = previous.agent
        && previous.messages.last().map(|last| &last.id) == messages.last().map(|last| &last.id)
    {
        AgentThreadState::Sent { round }
    } else {
        AgentThreadState::Unsent
    };
    Thread {
        id: thread.id.clone(),
        category: Some(thread.category),
        severity: thread.severity,
        origin: Origin::Local,
        anchor: protocol_anchor_to_wire(&thread.anchor),
        state: if thread.state == ProtocolThreadState::Open {
            ThreadState::Open
        } else {
            ThreadState::Resolved
        },
        outdated: thread.outdated,
        messages,
        agent: Some(agent),
        promoted_to: private.and_then(|thread| thread.promoted_to.clone()),
    }
}

fn protocol_messages_to_wire(thread: &ProtocolThread, private: Option<&Thread>) -> Vec<Message> {
    thread
        .messages
        .iter()
        .map(|message| {
            let mut wire = Message::create_with_sync(
                &message.id,
                &message.author,
                &message.body,
                &message.created_at,
                None,
            );
            wire.updated.clone_from(&message.updated_at);
            wire.author_role = Some(message.author_role);
            wire.viewer_did_author = message.author_role == AuthorRole::Human;
            if let Some(previous) =
                private.and_then(|thread| thread.messages.iter().find(|item| item.id == message.id))
            {
                wire.reactions.clone_from(&previous.reactions);
            }
            wire
        })
        .collect()
}

/// Converts an RPC anchor to the shared protocol shape.
#[must_use]
pub fn anchor_to_protocol(anchor: Anchor) -> ProtocolAnchor {
    ProtocolAnchor {
        file: anchor.file,
        kind: match anchor.kind {
            AnchorKind::Line => ProtocolAnchorKind::Line,
            AnchorKind::Range => ProtocolAnchorKind::Range,
            AnchorKind::File => ProtocolAnchorKind::File,
            AnchorKind::Pr => ProtocolAnchorKind::Diff,
        },
        side: if anchor.side == Side::Left {
            ProtocolSide::Left
        } else {
            ProtocolSide::Right
        },
        start: anchor.start,
        end: anchor.end,
        commit: anchor.commit,
        snapshot: anchor.snapshot,
    }
}

fn protocol_anchor_to_wire(anchor: &ProtocolAnchor) -> Anchor {
    Anchor {
        file: anchor.file.clone(),
        kind: match anchor.kind {
            ProtocolAnchorKind::Line => AnchorKind::Line,
            ProtocolAnchorKind::Range => AnchorKind::Range,
            ProtocolAnchorKind::File => AnchorKind::File,
            ProtocolAnchorKind::Diff => AnchorKind::Pr,
        },
        side: if anchor.side == ProtocolSide::Left {
            Side::Left
        } else {
            Side::Right
        },
        start: anchor.start,
        end: anchor.end,
        commit: anchor.commit.clone(),
        snapshot: anchor.snapshot.clone(),
    }
}

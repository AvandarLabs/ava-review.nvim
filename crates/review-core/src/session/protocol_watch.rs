//! Detect shared file changes made by other protocol writers.

use anyhow::Result;
use review_model::{AgentThreadState, Event, Thread};
use review_protocol::documents::{
    threads::{AuthorRole, Category},
    viewed::{ViewedSource, ViewedStateValue},
};

use super::ReviewSession;

impl ReviewSession {
    /// Reloads changed shared documents and emits events for external progress.
    pub fn poll_protocol_state(&mut self) -> Result<()> {
        let Some(protocol) = self.ports.protocol.as_ref() else {
            return Ok(());
        };
        if self.protocol.identity.is_none() {
            return Ok(());
        }
        let reads = protocol.canonical.poll_external()?;
        let before = self.protocol_view();
        let threads_result = if let Some(read) = reads.threads {
            let previous = self.threads.clone();
            if self.accept_protocol_threads(read.map_err(anyhow::Error::msg)) {
                let save = self.split_and_save_threads();
                self.announce_external_threads(&previous);
                save
            } else {
                Ok(())
            }
        } else {
            Ok(())
        };
        let viewed_result = if let Some(read) = reads.viewed {
            let previous = self.protocol.viewed.clone();
            if self.accept_protocol_viewed(read.map_err(anyhow::Error::msg)) {
                self.reconcile_external_viewed(&previous);
                let save = self.ports.store.save(&self.saved);
                self.publish(&Event::ViewedChanged {
                    view: Box::new(self.view()),
                });
                save
            } else {
                Ok(())
            }
        } else {
            Ok(())
        };
        if before != self.protocol_view() {
            self.publish(&Event::ProtocolStateChanged {
                view: Box::new(self.view()),
            });
        }
        threads_result.and(viewed_result)
    }

    pub(super) fn announce_external_threads(&mut self, previous: &[Thread]) {
        let view = self.view();
        self.publish(&Event::ThreadsChanged {
            view: Box::new(view.clone()),
        });
        let mut findings = 0;
        let mut replies = Vec::new();
        for thread in &self.threads {
            let prior = previous.iter().find(|item| item.id == thread.id);
            if prior.is_none()
                && thread.category == Some(Category::Finding)
                && thread
                    .messages
                    .first()
                    .is_some_and(|message| message.author_role == Some(AuthorRole::Agent))
            {
                findings += 1;
            }
            if let Some(prior) = prior
                && matches!(prior.agent, Some(AgentThreadState::Sent { .. }))
            {
                for message in &thread.messages {
                    if message.author_role == Some(AuthorRole::Agent)
                        && !prior.messages.iter().any(|old| old.id == message.id)
                    {
                        replies.push((thread.clone(), message.author.clone()));
                    }
                }
            }
        }
        for (thread, author) in replies {
            self.publish_agent_replied_event(&thread, &author, &view);
        }
        if findings > 0 {
            self.publish(&Event::AgentPrepassWritten {
                count: findings,
                view: Box::new(view),
            });
        }
    }

    pub(super) fn reconcile_external_viewed(
        &mut self,
        previous: &review_protocol::documents::viewed::ViewedDocument,
    ) {
        if self.ensure_protocol_writable().is_err()
            || !self.is_linked()
            || self.saved.registry.queue_transfer.is_some()
        {
            return;
        }
        let registry = &mut self.saved.registry;
        for (path, entry) in self.protocol.viewed.files.iter() {
            if entry.source != ViewedSource::Local
                || previous.files.get(path) == Some(entry)
                || !self.saved.files.iter().any(|file| file.path == path)
            {
                continue;
            }
            match entry.state {
                ViewedStateValue::Dismissed => {
                    registry.viewed_holds.insert(path.to_owned());
                    registry.queued_viewed.remove(path);
                }
                ViewedStateValue::Viewed | ViewedStateValue::Unviewed => {
                    registry.viewed_holds.remove(path);
                    registry
                        .queued_viewed
                        .insert(path.to_owned(), entry.state == ViewedStateValue::Viewed);
                }
            }
        }
    }
}

//! Viewer-private file bodies.

use std::collections::{BTreeMap, BTreeSet};

use review_core::ports::LocalStoreState;
use review_model::{
    AgentThreadState, Anchor, ChangedFile, FileChangeKind, Message, Origin, Reaction, Thread,
    ThreadState, ViewedState,
};
use serde::{Deserialize, Serialize};

#[derive(Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub(super) struct Files {
    pub files: BTreeMap<String, FileStats>,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub(super) struct FileStats {
    additions: u64,
    deletions: u64,
    status: FileChangeKind,
    previous_path: Option<String>,
    is_local_only: bool,
}

impl Files {
    pub fn from_files(files: &[ChangedFile]) -> Self {
        Self {
            files: files
                .iter()
                .map(|file| {
                    (
                        file.path.clone(),
                        FileStats {
                            additions: file.additions,
                            deletions: file.deletions,
                            status: file.status,
                            previous_path: file.previous_path.clone(),
                            is_local_only: false,
                        },
                    )
                })
                .collect(),
        }
    }

    pub fn into_files(self) -> Vec<ChangedFile> {
        self.files
            .into_iter()
            .filter(|(_, stats)| !stats.is_local_only)
            .map(|(path, stats)| ChangedFile {
                path,
                additions: stats.additions,
                deletions: stats.deletions,
                status: stats.status,
                previous_path: stats.previous_path,
                viewed: ViewedState::Unviewed,
            })
            .collect()
    }
}

#[derive(Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub(super) struct Ui {
    pub collapsed_dirs: BTreeSet<String>,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub(super) struct ThreadMeta {
    pub next_round: u64,
    pub threads: BTreeMap<String, ThreadFlags>,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub(super) struct ThreadFlags {
    #[serde(skip_serializing_if = "Option::is_none")]
    dispatch: Option<Dispatch>,
    #[serde(skip_serializing_if = "Option::is_none")]
    promoted_to: Option<String>,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    reactions: BTreeMap<String, Vec<Reaction>>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Dispatch {
    round: u64,
    last_message_id: String,
}

impl ThreadMeta {
    pub fn from_local(local: &LocalStoreState) -> Self {
        Self {
            next_round: local.next_round,
            threads: local
                .threads
                .iter()
                .filter_map(|thread| {
                    let flags = ThreadFlags::from_thread(thread);
                    (flags.dispatch.is_some()
                        || flags.promoted_to.is_some()
                        || !flags.reactions.is_empty())
                    .then(|| (thread.id.clone(), flags))
                })
                .collect(),
        }
    }

    pub fn into_local(self, ui: Ui) -> LocalStoreState {
        LocalStoreState {
            next_round: self.next_round,
            threads: self
                .threads
                .into_iter()
                .map(|(id, flags)| flags.into_metadata_carrier(id))
                .collect(),
            collapsed_dirs: ui.collapsed_dirs,
            ..LocalStoreState::default()
        }
    }
}

impl ThreadFlags {
    fn from_thread(thread: &Thread) -> Self {
        let dispatch = if let Some(AgentThreadState::Sent { round }) = thread.agent {
            thread.messages.last().map(|message| Dispatch {
                round,
                last_message_id: message.id.clone(),
            })
        } else {
            None
        };
        Self {
            dispatch,
            promoted_to: thread.promoted_to.clone(),
            reactions: thread
                .messages
                .iter()
                .filter(|message| !message.reactions.is_empty())
                .map(|message| (message.id.clone(), message.reactions.clone()))
                .collect(),
        }
    }

    // The core projects this metadata onto fresh shared threads by stable ID.
    fn into_metadata_carrier(mut self, id: String) -> Thread {
        let mut messages = Vec::new();
        let agent = self.dispatch.map(|sent| {
            let reactions = self
                .reactions
                .remove(&sent.last_message_id)
                .unwrap_or_default();
            messages.push(metadata_message(&sent.last_message_id, reactions));
            AgentThreadState::Sent { round: sent.round }
        });
        let mut other = self
            .reactions
            .into_iter()
            .map(|(id, reactions)| metadata_message(&id, reactions))
            .collect::<Vec<_>>();
        other.append(&mut messages);
        Thread {
            id,
            origin: Origin::Local,
            anchor: Anchor::pr(),
            state: ThreadState::Open,
            outdated: false,
            messages: other,
            agent,
            promoted_to: self.promoted_to,
            category: None,
            severity: None,
        }
    }
}

fn metadata_message(id: &str, reactions: Vec<Reaction>) -> Message {
    let mut message = Message::create_with_sync(id, "", "", "", None);
    message.reactions = reactions;
    message
}

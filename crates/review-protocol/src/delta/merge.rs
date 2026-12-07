//! Copy shared review state between comparison directories.

use std::collections::{BTreeMap, BTreeSet};

use crate::{
    documents::{
        threads::{ProtocolAnchorKind, ProtocolSide, ProtocolThread, ThreadsDocument},
        viewed::ViewedDocument,
    },
    timestamp::parse_timestamp,
};

/// Non-destructive thread copy result.
#[derive(Debug)]
pub struct ThreadsMerge {
    /// Merged target document.
    pub document: ThreadsDocument,
    /// Source threads skipped because a stored ID would conflict.
    pub divergent_thread_ids: Vec<String>,
}

/// Copy threads with stable IDs, preserving the target on a conflict.
#[must_use]
pub fn merge_threads_documents(
    mut target: ThreadsDocument,
    source: &ThreadsDocument,
    verified_left_thread_ids: Option<&BTreeSet<String>>,
) -> ThreadsMerge {
    let by_id: BTreeMap<_, _> = target
        .threads
        .iter()
        .map(|thread| (thread.id.as_str(), thread))
        .collect();
    let mut message_ids: BTreeSet<_> = target
        .threads
        .iter()
        .flat_map(|thread| thread.messages.iter().map(|message| message.id.as_str()))
        .collect();
    let mut additional = Vec::new();
    let mut divergent_thread_ids = Vec::new();
    for candidate in &source.threads {
        if let Some(existing) = by_id.get(candidate.id.as_str()) {
            if *existing != candidate {
                divergent_thread_ids.push(candidate.id.clone());
            }
        } else if candidate
            .messages
            .iter()
            .any(|message| message_ids.contains(message.id.as_str()))
        {
            divergent_thread_ids.push(candidate.id.clone());
        } else {
            message_ids.extend(candidate.messages.iter().map(|message| message.id.as_str()));
            additional.push(copy_thread(candidate, verified_left_thread_ids));
        }
    }
    target.threads.extend(additional);
    ThreadsMerge {
        document: target,
        divergent_thread_ids,
    }
}

fn copy_thread(
    thread: &ProtocolThread,
    verified_left_thread_ids: Option<&BTreeSet<String>>,
) -> ProtocolThread {
    let mut copy = thread.clone();
    let is_base_line = copy.anchor.side == ProtocolSide::Left
        && matches!(
            copy.anchor.kind,
            ProtocolAnchorKind::Line | ProtocolAnchorKind::Range
        );
    if is_base_line && verified_left_thread_ids.is_some_and(|verified| !verified.contains(&copy.id))
    {
        copy.outdated = true;
    }
    copy
}

/// Copy each newer source mark, preserving target entries on ties.
#[must_use]
pub fn merge_viewed_documents(
    mut target: ViewedDocument,
    source: &ViewedDocument,
) -> ViewedDocument {
    for (path, candidate) in source.files.iter() {
        if target.files.get(path).is_none_or(|existing| {
            parse_timestamp(&candidate.updated_at) > parse_timestamp(&existing.updated_at)
        }) {
            target.files.insert(path.to_owned(), candidate.clone());
        }
    }
    target
}

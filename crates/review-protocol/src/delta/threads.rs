//! Mutations on the freshest locked local thread document.

use std::collections::BTreeSet;

use anyhow::{Context, Result, bail};

use crate::{
    codec::encode_threads_document,
    content_hash::is_lower_hex,
    documents::threads::{
        AuthorRole, Category, ProtocolAnchor, ProtocolAnchorKind, ProtocolMessage, ProtocolThread,
        ProtocolThreadState, Severity, ThreadsDocument,
    },
    ids::{IdSupplier, MESSAGE_ID_PREFIX, THREAD_ID_PREFIX, build_protocol_id},
};

use super::merge::merge_threads_documents;

/// One atomic edit to the local thread document.
#[derive(Debug, Clone)]
pub enum ThreadsDelta {
    /// Append a batch of new local threads.
    CreateThreads(Vec<ThreadDraft>),
    /// Add a message to an existing thread.
    AppendMessage {
        /// Stable thread ID.
        thread_id: String,
        /// New message.
        message: MessageDraft,
    },
    /// Edit an existing message.
    EditMessage {
        /// Stable message ID.
        message_id: String,
        /// New body.
        body: String,
    },
    /// Delete a message, removing the thread if it becomes empty.
    DeleteMessage {
        /// Stable message ID.
        message_id: String,
    },
    /// Change the state of one thread.
    SetState {
        /// Stable thread ID.
        thread_id: String,
        /// Requested state.
        state: ProtocolThreadState,
    },
    /// Re-anchor only when the original context still matches.
    UpdateAnchors(Vec<AnchorCas>),
    /// Update thread paths after a worktree rename.
    RenameFile {
        /// Old repo-relative path.
        from: String,
        /// New repo-relative path.
        to: String,
    },
    /// Import existing IDs without replacing divergent target records.
    ImportThreads(Vec<ProtocolThread>),
}

/// A new thread with optional caller-supplied ID.
#[derive(Debug, Clone)]
pub struct ThreadDraft {
    /// Stable ID to retain, or absent for a generated ID.
    pub id: Option<String>,
    /// Location of the new thread.
    pub anchor: ProtocolAnchor,
    /// Whether the anchor is outdated.
    pub outdated: bool,
    /// Purpose of the thread.
    pub category: Category,
    /// Finding severity if known.
    pub severity: Option<Severity>,
    /// Initial messages.
    pub messages: Vec<MessageDraft>,
}

/// A new message with defaults for ID and timestamps.
#[derive(Debug, Clone)]
pub struct MessageDraft {
    /// Stable ID to retain, or absent for a generated ID.
    pub id: Option<String>,
    /// Display author.
    pub author: String,
    /// Human or agent role.
    pub author_role: AuthorRole,
    /// Message body.
    pub body: String,
    /// Original creation time, if assigned.
    pub created_at: Option<String>,
    /// Original update time, if assigned.
    pub updated_at: Option<String>,
}

/// Update an anchor only if the original values still match disk.
#[derive(Debug, Clone)]
pub struct AnchorCas {
    /// Thread whose location is changing.
    pub thread_id: String,
    /// Original anchor used to calculate the change.
    pub expected_anchor: ProtocolAnchor,
    /// Original outdated flag.
    pub expected_outdated: bool,
    /// Recalculated anchor.
    pub anchor: ProtocolAnchor,
    /// Recalculated outdated flag.
    pub outdated: bool,
}

/// Validated result of applying one thread delta.
#[derive(Debug, Default)]
pub struct AppliedThreads {
    /// Latest document immediately before this locked edit.
    pub before: ThreadsDocument,
    /// Latest document after the edit.
    pub document: ThreadsDocument,
    /// IDs created by this operation.
    pub created_thread_ids: Vec<String>,
    /// Message IDs created by this operation.
    pub created_message_ids: Vec<String>,
    /// Thread IDs skipped because their anchors changed externally.
    pub skipped_thread_ids: Vec<String>,
    /// Source threads skipped to protect existing target IDs.
    pub divergent_thread_ids: Vec<String>,
}

/// Normalize a freshly created anchor to its canonical kind and bounds.
pub fn normalize_protocol_anchor(mut anchor: ProtocolAnchor) -> Result<ProtocolAnchor> {
    match anchor.kind {
        ProtocolAnchorKind::File | ProtocolAnchorKind::Diff => {
            anchor.start = None;
            anchor.end = None;
            if anchor.kind == ProtocolAnchorKind::Diff {
                anchor.file = None;
            }
        }
        ProtocolAnchorKind::Range => {
            if let (Some(start), Some(end)) = (anchor.start, anchor.end) {
                if start > end {
                    bail!("start must be strictly less than end for a range anchor");
                }
                if start == end {
                    anchor.kind = ProtocolAnchorKind::Line;
                }
            }
        }
        ProtocolAnchorKind::Line => (),
    }
    Ok(anchor)
}

/// Apply only the requested change, and refuse an invalid result.
pub fn apply_threads_delta(
    document: ThreadsDocument,
    delta: &ThreadsDelta,
    ids: &mut dyn IdSupplier,
    now: &str,
) -> Result<AppliedThreads> {
    let mut applied = AppliedThreads {
        before: document.clone(),
        document,
        ..AppliedThreads::default()
    };
    match delta {
        ThreadsDelta::CreateThreads(drafts) => create_threads(&mut applied, drafts, ids, now)?,
        ThreadsDelta::AppendMessage { thread_id, message } => {
            append_message(&mut applied, thread_id, message, ids, now)?;
        }
        ThreadsDelta::EditMessage { message_id, body } => {
            edit_message(&mut applied.document, message_id, body, now)?;
        }
        ThreadsDelta::DeleteMessage { message_id } => {
            delete_message(&mut applied.document, message_id)?;
        }
        ThreadsDelta::SetState { thread_id, state } => {
            find_thread(&mut applied.document, thread_id)?.state = *state;
        }
        ThreadsDelta::UpdateAnchors(updates) => update_anchors(&mut applied, updates),
        ThreadsDelta::RenameFile { from, to } => rename_anchors(&mut applied.document, from, to),
        ThreadsDelta::ImportThreads(threads) => {
            let source = ThreadsDocument {
                threads: threads.clone(),
                ..ThreadsDocument::default()
            };
            let merged =
                merge_threads_documents(std::mem::take(&mut applied.document), &source, None);
            applied.document = merged.document;
            applied.divergent_thread_ids = merged.divergent_thread_ids;
        }
    }
    encode_threads_document(&applied.document)?;
    Ok(applied)
}

fn create_threads(
    applied: &mut AppliedThreads,
    drafts: &[ThreadDraft],
    ids: &mut dyn IdSupplier,
    now: &str,
) -> Result<()> {
    let mut taken = used_ids(&applied.document);
    for draft in drafts {
        let id = assign_id(draft.id.as_deref(), THREAD_ID_PREFIX, &mut taken, ids)?;
        let messages = draft
            .messages
            .iter()
            .map(|message| build_message(message, &mut taken, ids, now))
            .collect::<Result<Vec<_>>>()?;
        let anchor = normalize_protocol_anchor(draft.anchor.clone())?;
        applied.created_thread_ids.push(id.clone());
        applied
            .created_message_ids
            .extend(messages.iter().map(|message| message.id.clone()));
        applied.document.threads.push(ProtocolThread {
            id,
            anchor,
            state: ProtocolThreadState::Open,
            outdated: draft.outdated,
            category: draft.category,
            severity: draft.severity,
            messages,
        });
    }
    Ok(())
}

fn find_thread<'a>(document: &'a mut ThreadsDocument, id: &str) -> Result<&'a mut ProtocolThread> {
    document
        .threads
        .iter_mut()
        .find(|thread| thread.id == id)
        .with_context(|| format!("the thread {id} was removed by another tool"))
}

fn append_message(
    applied: &mut AppliedThreads,
    thread_id: &str,
    draft: &MessageDraft,
    ids: &mut dyn IdSupplier,
    now: &str,
) -> Result<()> {
    let mut taken = used_ids(&applied.document);
    let thread = find_thread(&mut applied.document, thread_id)?;
    let message = build_message(draft, &mut taken, ids, now)?;
    applied.created_message_ids.push(message.id.clone());
    thread.messages.push(message);
    Ok(())
}

fn build_message(
    draft: &MessageDraft,
    taken: &mut BTreeSet<String>,
    ids: &mut dyn IdSupplier,
    now: &str,
) -> Result<ProtocolMessage> {
    let id = assign_id(draft.id.as_deref(), MESSAGE_ID_PREFIX, taken, ids)?;
    let created_at = draft.created_at.as_deref().unwrap_or(now);
    Ok(ProtocolMessage {
        id,
        author: draft.author.clone(),
        author_role: draft.author_role,
        body: draft.body.clone(),
        created_at: created_at.into(),
        updated_at: draft.updated_at.as_deref().unwrap_or(created_at).into(),
    })
}

fn used_ids(document: &ThreadsDocument) -> BTreeSet<String> {
    document
        .threads
        .iter()
        .flat_map(|thread| {
            std::iter::once(thread.id.clone())
                .chain(thread.messages.iter().map(|message| message.id.clone()))
        })
        .collect()
}

fn assign_id(
    requested: Option<&str>,
    prefix: &str,
    taken: &mut BTreeSet<String>,
    ids: &mut dyn IdSupplier,
) -> Result<String> {
    if let Some(id) = requested {
        taken.insert(id.to_owned());
        return Ok(id.to_owned());
    }
    for _ in 0..128 {
        let random = ids.next_hex12()?;
        if !is_lower_hex(&random, 12) {
            bail!("the ID supplier must return twelve lowercase hexadecimal digits");
        }
        let candidate = build_protocol_id(prefix, &random);
        if taken.insert(candidate.clone()) {
            return Ok(candidate);
        }
    }
    bail!("could not allocate a unique {prefix} ID")
}

fn edit_message(document: &mut ThreadsDocument, id: &str, body: &str, now: &str) -> Result<()> {
    let message = document
        .threads
        .iter_mut()
        .flat_map(|thread| &mut thread.messages)
        .find(|message| message.id == id)
        .with_context(|| format!("the message {id} was removed by another tool"))?;
    body.clone_into(&mut message.body);
    now.clone_into(&mut message.updated_at);
    Ok(())
}

fn delete_message(document: &mut ThreadsDocument, id: &str) -> Result<()> {
    let thread_index = document
        .threads
        .iter()
        .position(|thread| thread.messages.iter().any(|message| message.id == id))
        .with_context(|| format!("the message {id} was removed by another tool"))?;
    let thread = &mut document.threads[thread_index];
    thread.messages.retain(|message| message.id != id);
    if thread.messages.is_empty() {
        document.threads.remove(thread_index);
    }
    Ok(())
}

fn update_anchors(applied: &mut AppliedThreads, updates: &[AnchorCas]) {
    for update in updates {
        let thread = applied
            .document
            .threads
            .iter_mut()
            .find(|thread| thread.id == update.thread_id);
        match thread {
            Some(thread)
                if thread.anchor == update.expected_anchor
                    && thread.outdated == update.expected_outdated =>
            {
                thread.anchor.clone_from(&update.anchor);
                thread.outdated = update.outdated;
            }
            _ => applied.skipped_thread_ids.push(update.thread_id.clone()),
        }
    }
}

fn rename_anchors(document: &mut ThreadsDocument, from: &str, to: &str) {
    for thread in &mut document.threads {
        if thread.anchor.file.as_deref() == Some(from) {
            thread.anchor.file = Some(to.into());
        }
    }
}

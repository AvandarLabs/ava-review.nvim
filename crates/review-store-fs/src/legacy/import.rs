//! Idempotently import an archived review's shared and private progress.

use std::path::Path;

use anyhow::{Context, Result, ensure};
use review_core::{
    anchor_to_protocol,
    ports::{CanonicalStore, PrIndexEntry, ReviewStore, StoreSnapshot},
};
use review_model::{Origin, Thread, ThreadState, ViewedState};
use review_protocol::{
    delta::{
        threads::{ThreadsDelta, normalize_protocol_anchor},
        viewed::ViewedDelta,
    },
    documents::{
        threads::{AuthorRole, Category, ProtocolMessage, ProtocolThread, ProtocolThreadState},
        viewed::{ViewedEntry, ViewedSource},
    },
    identity::ReviewIdentity,
    severity_tag::split_leading_severity_tag,
    timestamp::{format_unix_seconds_to_rfc3339, is_valid_timestamp},
};
use serde_json::json;

use crate::{FsCanonicalStore, FsStore, LockTiming, acquire_protocol_lock, write_private_atomic};

/// Imports the archive once and reports any divergent thread IDs.
pub fn import(
    archive: &Path,
    identity: &ReviewIdentity,
    pr: Option<&PrIndexEntry>,
    now: &str,
) -> Result<Vec<String>> {
    if !archive.is_dir() {
        return Ok(Vec::new());
    }
    let _lock = acquire_protocol_lock(&archive.join("imported.lock"), &LockTiming::default())?;
    let marker = archive.join("imported.json");
    if marker.exists() {
        return Ok(Vec::new());
    }
    let legacy = FsStore::new(archive);
    let mut legacy_snapshot = legacy
        .load()
        .with_context(|| format!("reading legacy review {}", archive.display()))?;
    verify_archived_pr(&legacy_snapshot, pr, archive)?;
    let divergent = import_shared(&legacy_snapshot, identity, now)?;
    import_private(&mut legacy_snapshot, identity, &legacy, archive)?;
    let bytes = serde_json::to_vec_pretty(&json!({
        "version": 1, "reviewDir": identity.review_dir, "importedAt": now,
    }))?;
    write_private_atomic(&marker, &bytes)?;
    Ok(divergent
        .iter()
        .map(|id| {
            format!(
                "Kept existing thread {id} while importing {}",
                archive.display()
            )
        })
        .collect())
}

fn verify_archived_pr(
    legacy_snapshot: &StoreSnapshot,
    pr: Option<&PrIndexEntry>,
    archive: &Path,
) -> Result<()> {
    if let Some(saved_pr) = &legacy_snapshot.session.pr {
        ensure!(
            pr.is_some_and(|pr| saved_pr.number == pr.number
                && saved_pr.owner.eq_ignore_ascii_case(&pr.owner)
                && saved_pr.repo.eq_ignore_ascii_case(&pr.repo)),
            "archived review {} belongs to {}/{}#{}",
            archive.display(),
            saved_pr.owner,
            saved_pr.repo,
            saved_pr.number
        );
    }
    Ok(())
}

fn import_shared(
    legacy_snapshot: &StoreSnapshot,
    identity: &ReviewIdentity,
    now: &str,
) -> Result<Vec<String>> {
    let canonical = FsCanonicalStore::new_unbound();
    canonical.bind_review_dir(&identity.review_dir)?;
    let converted = legacy_snapshot
        .local
        .threads
        .iter()
        .filter(|thread| thread.origin == Origin::Local)
        .map(|thread| convert_thread(thread, now))
        .collect::<Result<Vec<_>>>()?;
    let applied = canonical.apply_threads_delta(&ThreadsDelta::ImportThreads(converted), now)?;
    canonical.apply_viewed_delta(&ViewedDelta::InsertMissing(viewed_entries(
        legacy_snapshot,
        now,
    )))?;
    Ok(applied.divergent_thread_ids)
}

fn import_private(
    legacy_snapshot: &mut StoreSnapshot,
    identity: &ReviewIdentity,
    legacy: &FsStore,
    archive: &Path,
) -> Result<()> {
    legacy_snapshot.files.clear();
    legacy_snapshot.session.pid = None;
    legacy_snapshot.session.socket = None;
    legacy_snapshot.session.pr = None;
    let target = FsStore::new(identity.private_dir());
    let mut target_snapshot = target.load()?;
    ensure!(
        target.refused_files().is_empty(),
        "repair the viewer state before importing {}",
        archive.display()
    );
    crate::private::merge_private(legacy_snapshot, &mut target_snapshot);
    target.save(&target_snapshot)?;
    crate::private::carry_rounds(legacy, &target)?;
    Ok(())
}

fn convert_thread(thread: &Thread, now: &str) -> Result<ProtocolThread> {
    let is_finding = thread
        .messages
        .iter()
        .all(|message| !message.viewer_did_author);
    let (messages, severity) = import_messages(thread, is_finding, now);
    let mut anchor = anchor_to_protocol(thread.anchor.clone());
    anchor.commit = anchor.commit.filter(|hash| {
        matches!(hash.len(), 40 | 64) && hash.bytes().all(|byte| byte.is_ascii_hexdigit())
    });
    let anchor = normalize_protocol_anchor(anchor)?;
    Ok(ProtocolThread {
        id: thread.id.clone(),
        anchor,
        outdated: thread.outdated,
        messages,
        severity,
        state: if thread.state == ThreadState::Resolved {
            ProtocolThreadState::Resolved
        } else {
            ProtocolThreadState::Open
        },
        category: if is_finding {
            Category::Finding
        } else {
            Category::Comment
        },
    })
}

fn import_messages(
    thread: &Thread,
    is_finding: bool,
    now: &str,
) -> (
    Vec<ProtocolMessage>,
    Option<review_protocol::documents::threads::Severity>,
) {
    let mut severity = None;
    let messages = thread
        .messages
        .iter()
        .enumerate()
        .map(|(index, message)| {
            let body = if is_finding && index == 0 {
                let (tag, body) = split_leading_severity_tag(&message.body);
                severity = tag;
                if body.is_empty() {
                    message.body.clone()
                } else {
                    body
                }
            } else {
                message.body.clone()
            };
            ProtocolMessage {
                id: message.id.clone(),
                author: message.author.clone(),
                body,
                author_role: if message.viewer_did_author {
                    AuthorRole::Human
                } else {
                    AuthorRole::Agent
                },
                created_at: import_time(&message.created, now),
                updated_at: import_time(&message.updated, now),
            }
        })
        .collect();
    (messages, severity)
}

fn import_time(value: &str, now: &str) -> String {
    if is_valid_timestamp(value) {
        value.to_owned()
    } else {
        value
            .parse()
            .map_or_else(|_| now.to_owned(), format_unix_seconds_to_rfc3339)
    }
}

fn viewed_entries(snapshot: &StoreSnapshot, now: &str) -> Vec<(String, ViewedEntry)> {
    let mut states = snapshot.local.local_viewed.clone();
    states.extend(
        snapshot
            .registry
            .queued_viewed
            .iter()
            .map(|(path, viewed)| {
                (
                    path.clone(),
                    if *viewed {
                        ViewedState::Viewed
                    } else {
                        ViewedState::Unviewed
                    },
                )
            }),
    );
    states
        .into_iter()
        .map(|(path, state)| {
            (
                path,
                ViewedEntry {
                    state: state.to_protocol(),
                    content_hash: None,
                    updated_at: now.to_owned(),
                    source: ViewedSource::Local,
                },
            )
        })
        .collect()
}

//! Carry viewer state to a comparison without changing the source's shared files.

use std::path::Path;

use anyhow::{Result, ensure};
use review_core::ports::{QueueTransfer, ReviewStore, StoreSnapshot};

use crate::{FsStore, ensure_private_dir_chain};

/// Copies private progress to the target and rebinds the viewer store.
pub fn carry(source: &FsStore, target_dir: &Path, carry_forge: bool) -> Result<()> {
    let target_private = target_dir.join(review_protocol::identity::PRIVATE_DIR_NAME);
    if source.current_dir() == target_private {
        return Ok(());
    }
    ensure_private_dir_chain(&target_private, &[target_dir, &target_private])?;
    let target = FsStore::new(target_private);
    let mut source_snapshot = source.load()?;
    let mut target_snapshot = target.load()?;
    ensure!(
        source.refused_files().is_empty(),
        "repair the source viewer state before retargeting"
    );
    ensure!(
        target.refused_files().is_empty(),
        "repair the target viewer state before retargeting"
    );
    carry_rounds(source, &target)?;
    if carry_forge {
        transfer_registry(
            source,
            &mut source_snapshot,
            &mut target_snapshot,
            target_dir,
        )?;
    } else {
        merge_local_viewer_state(&source_snapshot, &mut target_snapshot);
    }
    target_snapshot.session.pid = None;
    target_snapshot.session.socket = None;
    target.save(&target_snapshot)?;
    source.bind_review_dir(target_dir)
}

fn transfer_registry(
    source: &FsStore,
    source_snapshot: &mut StoreSnapshot,
    target_snapshot: &mut StoreSnapshot,
    target_dir: &Path,
) -> Result<()> {
    ensure!(
        target_snapshot.registry.queue_transfer.is_none(),
        "the destination is transferring its GitHub queue"
    );
    let transfer = start_queue_transfer(source, source_snapshot, target_dir)?;
    if transfer.as_ref().is_some_and(|id| {
        target_snapshot
            .registry
            .received_queue_transfers
            .contains(id)
    }) {
        let mut copied = source_snapshot.clone();
        copied.registry = review_core::ports::SyncRegistry::default();
        merge_private(&copied, target_snapshot);
    } else {
        merge_private(source_snapshot, target_snapshot);
    }
    target_snapshot
        .registry
        .received_queue_transfers
        .extend(transfer);
    Ok(())
}

fn start_queue_transfer(
    source: &FsStore,
    snapshot: &mut StoreSnapshot,
    target_dir: &Path,
) -> Result<Option<String>> {
    if let Some(transfer) = &snapshot.registry.queue_transfer {
        ensure!(
            transfer.target == target_dir,
            "the source GitHub queue is already transferring to {}",
            transfer.target.display()
        );
        return Ok(Some(transfer.id.clone()));
    }
    if snapshot.registry.queued_viewed.is_empty() && snapshot.registry.queued_ops.is_empty() {
        return Ok(None);
    }
    let id = crate::random::read_random_hex12()?;
    snapshot.registry.queue_transfer = Some(QueueTransfer {
        id: id.clone(),
        target: target_dir.to_owned(),
    });
    source.save(snapshot)?;
    Ok(Some(id))
}

fn merge_local_viewer_state(source: &StoreSnapshot, target: &mut StoreSnapshot) {
    if target.session.agent_session_id.is_none() {
        target
            .session
            .agent_session_id
            .clone_from(&source.session.agent_session_id);
        target.session.agent_kind = source.session.agent_kind;
    }
    merge_local(source, target);
}

/// Clears pending operations only when the active destination persisted their receipt.
pub fn finish_queue_transfer(
    source: &mut StoreSnapshot,
    target_dir: &Path,
    target: &StoreSnapshot,
) {
    if source
        .registry
        .queue_transfer
        .as_ref()
        .is_some_and(|transfer| {
            transfer.target == target_dir
                && target
                    .registry
                    .received_queue_transfers
                    .contains(&transfer.id)
        })
    {
        source.registry.queued_ops.clear();
        source.registry.queued_viewed.clear();
        source.registry.queue_transfer = None;
    }
}

/// Copies viewer progress with destination records winning conflicts.
pub fn merge_private(source: &StoreSnapshot, target: &mut StoreSnapshot) {
    if target.session.agent_session_id.is_none() {
        target
            .session
            .agent_session_id
            .clone_from(&source.session.agent_session_id);
        target.session.agent_kind = source.session.agent_kind;
    }
    target.session.pid = source.session.pid;
    target.session.socket.clone_from(&source.session.socket);
    target.session.worktree.clone_from(&source.session.worktree);
    target.session.pr = target
        .session
        .pr
        .take()
        .or_else(|| source.session.pr.clone());
    target.session.last_synced_at = target
        .session
        .last_synced_at
        .max(source.session.last_synced_at);
    if target.files.is_empty() {
        target.files.clone_from(&source.files);
    }
    merge_registry(&source.registry, &mut target.registry);
    merge_local(source, target);
}

fn merge_registry(
    source_registry: &review_core::ports::SyncRegistry,
    registry: &mut review_core::ports::SyncRegistry,
) {
    for (path, value) in &source_registry.queued_viewed {
        registry.queued_viewed.entry(path.clone()).or_insert(*value);
    }
    registry
        .viewed_holds
        .extend(source_registry.viewed_holds.iter().cloned());
    for op in &source_registry.queued_ops {
        if !registry.queued_ops.contains(op) {
            registry.queued_ops.push(op.clone());
        }
    }
    for (local_thread_id, remote_thread_id) in &source_registry.id_map {
        registry
            .id_map
            .entry(local_thread_id.clone())
            .or_insert_with(|| remote_thread_id.clone());
    }
    for (id, body) in &source_registry.agreed_bodies {
        registry
            .agreed_bodies
            .entry(id.clone())
            .or_insert_with(|| body.clone());
    }
    registry.next_temp_id = registry.next_temp_id.max(source_registry.next_temp_id);
    registry.pending_review_id = registry
        .pending_review_id
        .take()
        .or_else(|| source_registry.pending_review_id.clone());
    registry.viewer_login = registry
        .viewer_login
        .take()
        .or_else(|| source_registry.viewer_login.clone());
    for thread in &source_registry.threads {
        if !registry.threads.iter().any(|item| item.id == thread.id) {
            registry.threads.push(thread.clone());
        }
    }
}

fn merge_local(source: &StoreSnapshot, target: &mut StoreSnapshot) {
    target.local.next_round = target.local.next_round.max(source.local.next_round);
    for thread in &source.local.threads {
        if !target.local.threads.iter().any(|item| item.id == thread.id) {
            target.local.threads.push(thread.clone());
        }
    }
    target
        .local
        .collapsed_dirs
        .extend(source.local.collapsed_dirs.iter().cloned());
}

/// Copies prior dispatch rounds that the destination has not recorded.
pub fn carry_rounds(source: &FsStore, target: &FsStore) -> Result<()> {
    let mut existing = target.rounds()?;
    for round in source.rounds()? {
        if !existing.contains(&round) {
            target.append_round(&round)?;
            existing.push(round);
        }
    }
    Ok(())
}

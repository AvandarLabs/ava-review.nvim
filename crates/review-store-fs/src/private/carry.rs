//! Carry viewer state to a comparison without changing the source's shared files.

use std::path::Path;

use anyhow::{Result, ensure};
use review_core::ports::{ReviewStore, StoreSnapshot};

use crate::{FsStore, ensure_private_dir_chain};

pub fn carry(source: &FsStore, target_dir: &Path) -> Result<()> {
    let target_private = target_dir.join(review_protocol::identity::PRIVATE_DIR_NAME);
    if source.current_dir() == target_private {
        return Ok(());
    }
    ensure_private_dir_chain(&target_private, &[target_dir, &target_private])?;
    let target = FsStore::new(target_private);
    let mut old = source.load()?;
    let mut new = target.load()?;
    ensure!(
        source.refused_files().is_empty(),
        "repair the source viewer state before retargeting"
    );
    ensure!(
        target.refused_files().is_empty(),
        "repair the target viewer state before retargeting"
    );
    carry_rounds(source, &target)?;
    merge_private(&old, &mut new);
    target.save(&new)?;
    old.session.pid = None;
    old.session.socket = None;
    source.save(&old)?;
    source.bind_review_dir(target_dir)
}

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
    let registry = &mut target.registry;
    let old = &source.registry;
    for (path, value) in &old.queued_viewed {
        registry.queued_viewed.entry(path.clone()).or_insert(*value);
    }
    registry
        .viewed_holds
        .extend(old.viewed_holds.iter().cloned());
    for op in &old.queued_ops {
        if !registry.queued_ops.contains(op) {
            registry.queued_ops.push(op.clone());
        }
    }
    for (from, to) in &old.id_map {
        registry
            .id_map
            .entry(from.clone())
            .or_insert_with(|| to.clone());
    }
    for (id, body) in &old.agreed_bodies {
        registry
            .agreed_bodies
            .entry(id.clone())
            .or_insert_with(|| body.clone());
    }
    registry.next_temp_id = registry.next_temp_id.max(old.next_temp_id);
    registry.pending_review_id = registry
        .pending_review_id
        .take()
        .or_else(|| old.pending_review_id.clone());
    registry.viewer_login = registry
        .viewer_login
        .take()
        .or_else(|| old.viewer_login.clone());
    for thread in &old.threads {
        if !registry.threads.iter().any(|item| item.id == thread.id) {
            registry.threads.push(thread.clone());
        }
    }
    merge_local(source, target);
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

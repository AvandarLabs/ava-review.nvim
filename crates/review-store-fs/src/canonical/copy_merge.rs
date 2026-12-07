//! Non-destructive copy under both directories' protocol locks.

use std::path::Path;

use anyhow::Result;
use review_core::ports::{CopyMergeReport, CopyMergeRequest};
use review_protocol::{
    codec::{
        decode_threads_bytes, decode_viewed_bytes, encode_threads_document, encode_viewed_document,
    },
    delta::merge::{merge_threads_documents, merge_viewed_documents},
};

use super::read_for_write;
use crate::{LockTiming, acquire_protocol_lock, ensure_private_dir_chain, write_private_atomic};

pub(super) fn copy(source: &Path, request: &CopyMergeRequest) -> Result<CopyMergeReport> {
    let target = &request.target_review_dir;
    if source == target {
        return Ok(CopyMergeReport::default());
    }
    ensure_private_dir_chain(target, &[target])?;
    let mut directories = [source, target.as_path()];
    directories.sort_unstable();
    let timing = LockTiming::default();
    let mut guards = Vec::new();
    for name in ["threads.lock", "viewed.lock"] {
        for directory in directories {
            guards.push(acquire_protocol_lock(&directory.join(name), &timing)?);
        }
    }
    let report = merge_locked(source, request);
    drop(guards);
    report
}

fn merge_locked(source: &Path, request: &CopyMergeRequest) -> Result<CopyMergeReport> {
    let target = &request.target_review_dir;
    let threads = target.join("threads.json");
    let viewed = target.join("viewed.json");
    let merged_threads = merge_threads_documents(
        read_for_write(&threads, decode_threads_bytes)?,
        &read_for_write(&source.join("threads.json"), decode_threads_bytes)?,
        request.verified_left_thread_ids.as_ref(),
    );
    let merged_viewed = merge_viewed_documents(
        read_for_write(&viewed, decode_viewed_bytes)?,
        &read_for_write(&source.join("viewed.json"), decode_viewed_bytes)?,
    );
    let thread_bytes = encode_threads_document(&merged_threads.document)?;
    let viewed_bytes = encode_viewed_document(&merged_viewed)?;
    write_private_atomic(&threads, &thread_bytes)?;
    write_private_atomic(&viewed, &viewed_bytes)?;
    Ok(CopyMergeReport {
        divergent_thread_ids: merged_threads.divergent_thread_ids,
    })
}

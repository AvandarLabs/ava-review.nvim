//! Filesystem adapter for the shared, locked M1 documents.

mod copy_merge;
mod fingerprint;

use anyhow::{Context, Result, bail};
use review_core::ports::{
    CanonicalStore, CopyMergeReport, CopyMergeRequest, ExternalReads, FileRead,
};
use review_protocol::{
    codec::{
        decode_threads_bytes, decode_viewed_bytes, encode_threads_document, encode_viewed_document,
    },
    delta::{
        threads::{AppliedThreads, ThreadsDelta, apply_threads_delta},
        viewed::{AppliedViewed, ViewedDelta, apply_viewed_delta},
    },
    documents::{threads::ThreadsDocument, viewed::ViewedDocument},
    validate::newer_version_message,
};
use std::{
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
};

use crate::{
    LockTiming, UrandomIds, acquire_protocol_lock,
    atomic::{ensure_private_dir_chain, write_private_file},
};
use fingerprint::{FileMark, mark_for_file, read_fingerprint, read_snapshot};

/// Available before a session knows the comparison address.
#[derive(Debug, Clone, Default)]
pub struct FsCanonicalStore(Arc<Mutex<State>>);

#[derive(Debug, Default)]
struct State {
    directory: Option<PathBuf>,
    threads: FileMark,
    viewed: FileMark,
}

impl FsCanonicalStore {
    /// Create a store without a review directory.
    #[must_use]
    pub fn new_unbound() -> Self {
        Self::default()
    }

    fn state(&self) -> Result<MutexGuard<'_, State>> {
        self.0
            .lock()
            .map_err(|_| anyhow::anyhow!("canonical store lock is poisoned"))
    }
}

impl CanonicalStore for FsCanonicalStore {
    fn bind_review_dir(&self, review_dir: &Path) -> Result<()> {
        let mut state = self.state()?;
        if state.directory.as_deref() != Some(review_dir) {
            *state = State {
                directory: Some(review_dir.into()),
                ..State::default()
            };
        }
        drop(state);
        Ok(())
    }

    fn review_dir(&self) -> Option<PathBuf> {
        self.state().ok()?.directory.clone()
    }

    fn load_threads(&self) -> Result<FileRead<ThreadsDocument>> {
        let mut state = self.state()?;
        let Some(path) = state.directory.as_ref().map(|dir| dir.join("threads.json")) else {
            return Ok(FileRead::Document(ThreadsDocument::default()));
        };
        load(&path, &mut state.threads, decode_threads_bytes)
    }

    fn load_viewed(&self) -> Result<FileRead<ViewedDocument>> {
        let mut state = self.state()?;
        let Some(path) = state.directory.as_ref().map(|dir| dir.join("viewed.json")) else {
            return Ok(FileRead::Document(ViewedDocument::default()));
        };
        load(&path, &mut state.viewed, decode_viewed_bytes)
    }

    fn apply_threads_delta(&self, delta: &ThreadsDelta, now: &str) -> Result<AppliedThreads> {
        let mut state = self.state()?;
        let dir = bound(&state)?;
        let path = dir.join("threads.json");
        let _guard = acquire_protocol_lock(&dir.join("threads.lock"), &LockTiming::default())?;
        let document = read_for_write(&path, decode_threads_bytes)?;
        let applied = apply_threads_delta(document, delta, &mut UrandomIds, now)?;
        persist(
            &path,
            &encode_threads_document(&applied.document)?,
            &mut state.threads,
        )?;
        drop(state);
        Ok(applied)
    }

    fn apply_viewed_delta(&self, delta: &ViewedDelta) -> Result<AppliedViewed> {
        let mut state = self.state()?;
        let dir = bound(&state)?;
        let path = dir.join("viewed.json");
        let _guard = acquire_protocol_lock(&dir.join("viewed.lock"), &LockTiming::default())?;
        let document = read_for_write(&path, decode_viewed_bytes)?;
        let applied = apply_viewed_delta(document, delta)?;
        persist(
            &path,
            &encode_viewed_document(&applied.document)?,
            &mut state.viewed,
        )?;
        drop(state);
        Ok(applied)
    }

    fn copy_merge_into(&self, request: &CopyMergeRequest) -> Result<CopyMergeReport> {
        let mut state = self.state()?;
        let report = copy_merge::copy(bound(&state)?, request)?;
        *state = State {
            directory: Some(request.target_review_dir.clone()),
            ..State::default()
        };
        drop(state);
        Ok(report)
    }

    fn poll_external(&self) -> Result<ExternalReads> {
        let mut state = self.state()?;
        let Some(dir) = state.directory.clone() else {
            return Ok(ExternalReads::default());
        };
        Ok(ExternalReads {
            threads: independent_poll(poll(
                &dir.join("threads.json"),
                &mut state.threads,
                decode_threads_bytes,
            )),
            viewed: independent_poll(poll(
                &dir.join("viewed.json"),
                &mut state.viewed,
                decode_viewed_bytes,
            )),
        })
    }
}

fn independent_poll<T>(result: Result<Option<FileRead<T>>>) -> Option<Result<FileRead<T>, String>> {
    result
        .transpose()
        .map(|read| read.map_err(|error| format!("{error:#}")))
}

fn bound(state: &State) -> Result<&Path> {
    let dir = state
        .directory
        .as_deref()
        .context("the review directory is not pinned yet")?;
    ensure_private_dir_chain(dir, &[dir])?;
    Ok(dir)
}

fn persist(path: &Path, bytes: &[u8], mark: &mut FileMark) -> Result<()> {
    let file = write_private_file(path, bytes)?;
    *mark = mark_for_file(&file, bytes);
    Ok(())
}

fn load<T: Default>(
    path: &Path,
    mark: &mut FileMark,
    decode: fn(&[u8]) -> FileRead<T>,
) -> Result<FileRead<T>> {
    let (snapshot, bytes) = read_snapshot(path)?;
    *mark = snapshot;
    Ok(decode_or_empty(bytes.as_deref(), decode))
}

fn poll<T: Default>(
    path: &Path,
    mark: &mut FileMark,
    decode: fn(&[u8]) -> FileRead<T>,
) -> Result<Option<FileRead<T>>> {
    let result = poll_file(path, mark, decode);
    if result.is_err() {
        mark.read_failed = true;
    }
    result
}

fn poll_file<T: Default>(
    path: &Path,
    mark: &mut FileMark,
    decode: fn(&[u8]) -> FileRead<T>,
) -> Result<Option<FileRead<T>>> {
    if !mark.read_failed && read_fingerprint(path)? == mark.fingerprint {
        return Ok(None);
    }
    let (snapshot, bytes) = read_snapshot(path)?;
    let changed = mark.read_failed || snapshot.hash != mark.hash;
    *mark = snapshot;
    Ok(changed.then(|| decode_or_empty(bytes.as_deref(), decode)))
}

fn read_for_write<T: Default>(path: &Path, decode: fn(&[u8]) -> FileRead<T>) -> Result<T> {
    let (_, bytes) = read_snapshot(path)?;
    match decode_or_empty(bytes.as_deref(), decode) {
        FileRead::Document(document) => Ok(document),
        FileRead::Corrupt(message) => bail!(
            "refusing to write {}: it is not a valid review protocol v1 document ({message}); repair or remove the file",
            path.display()
        ),
        FileRead::Newer(version) => bail!(
            "refusing to write {}: {}; upgrade Ava Review",
            path.display(),
            newer_version_message(version)
        ),
    }
}

fn decode_or_empty<T: Default>(
    bytes: Option<&[u8]>,
    decode: fn(&[u8]) -> FileRead<T>,
) -> FileRead<T> {
    bytes.map_or_else(|| FileRead::Document(T::default()), decode)
}

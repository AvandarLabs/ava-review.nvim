//! In-memory canonical documents for session and contract tests.

use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
};

use anyhow::{Context, Result};
use review_protocol::{
    delta::{
        threads::{AppliedThreads, ThreadsDelta, apply_threads_delta},
        viewed::{AppliedViewed, ViewedDelta, apply_viewed_delta},
    },
    documents::{threads::ThreadsDocument, viewed::ViewedDocument},
    ids::IdSupplier,
};

use crate::ports::{CanonicalStore, CopyMergeReport, CopyMergeRequest, ExternalReads, FileRead};

/// A cloneable store that models the locked canonical port in memory.
#[derive(Debug, Clone, Default)]
pub struct MemoryCanonicalStore(Arc<Mutex<State>>);

#[derive(Debug, Default)]
struct State {
    bound: Option<PathBuf>,
    reviews: BTreeMap<PathBuf, Review>,
    ids: CounterIds,
}

#[derive(Debug)]
struct Review {
    threads: FileRead<ThreadsDocument>,
    viewed: FileRead<ViewedDocument>,
    changes: ExternalReads,
}

impl Default for Review {
    fn default() -> Self {
        Self {
            threads: FileRead::Document(ThreadsDocument::default()),
            viewed: FileRead::Document(ViewedDocument::default()),
            changes: ExternalReads::default(),
        }
    }
}

#[derive(Debug, Default)]
struct CounterIds(u64);

impl IdSupplier for CounterIds {
    fn next_hex12(&mut self) -> Result<String> {
        self.0 += 1;
        Ok(format!("{:012x}", self.0))
    }
}

impl State {
    fn current(&self) -> Option<&Review> {
        self.reviews.get(self.bound.as_ref()?)
    }

    fn current_mut(&mut self) -> Result<&mut Review> {
        let bound = self
            .bound
            .as_ref()
            .context("the review directory is not pinned yet")?;
        self.reviews
            .get_mut(bound)
            .context("no bound canonical state")
    }
}

impl MemoryCanonicalStore {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.0.lock().expect("canonical fake lock")
    }

    /// Simulate another tool writing a shared threads snapshot.
    pub fn write_external_threads(&self, document: ThreadsDocument) {
        let mut guard = self.lock();
        let review = guard.current_mut().expect("bound store");
        review.threads = FileRead::Document(document.clone());
        review.changes.threads = Some(Ok(FileRead::Document(document)));
        drop(guard);
    }

    /// Simulate another tool writing shared viewed progress.
    pub fn write_external_viewed(&self, document: ViewedDocument) {
        let mut guard = self.lock();
        let review = guard.current_mut().expect("bound store");
        review.viewed = FileRead::Document(document.clone());
        review.changes.viewed = Some(Ok(FileRead::Document(document)));
        drop(guard);
    }
}

impl CanonicalStore for MemoryCanonicalStore {
    fn bind_review_dir(&self, review_dir: &Path) -> Result<()> {
        let mut state = self.lock();
        state.reviews.entry(review_dir.into()).or_default();
        state.bound = Some(review_dir.into());
        drop(state);
        Ok(())
    }

    fn review_dir(&self) -> Option<PathBuf> {
        self.lock().bound.clone()
    }

    fn load_threads(&self) -> Result<FileRead<ThreadsDocument>> {
        Ok(self.lock().current().map_or_else(
            || FileRead::Document(ThreadsDocument::default()),
            |review| review.threads.clone(),
        ))
    }

    fn load_viewed(&self) -> Result<FileRead<ViewedDocument>> {
        Ok(self.lock().current().map_or_else(
            || FileRead::Document(ViewedDocument::default()),
            |review| review.viewed.clone(),
        ))
    }

    fn apply_threads_delta(&self, delta: &ThreadsDelta, now: &str) -> Result<AppliedThreads> {
        let mut state = self.lock();
        let FileRead::Document(document) = state.current_mut()?.threads.clone() else {
            anyhow::bail!("cannot write unreadable threads");
        };
        let applied = apply_threads_delta(document, delta, &mut state.ids, now)?;
        let review = state.current_mut()?;
        review.threads = FileRead::Document(applied.document.clone());
        review.changes.threads = None;
        drop(state);
        Ok(applied)
    }

    fn apply_viewed_delta(&self, delta: &ViewedDelta) -> Result<AppliedViewed> {
        let mut state = self.lock();
        let review = state.current_mut()?;
        let FileRead::Document(document) = review.viewed.clone() else {
            anyhow::bail!("cannot write unreadable viewed state");
        };
        let applied = apply_viewed_delta(document, delta)?;
        review.viewed = FileRead::Document(applied.document.clone());
        review.changes.viewed = None;
        drop(state);
        Ok(applied)
    }

    fn copy_merge_into(&self, request: &CopyMergeRequest) -> Result<CopyMergeReport> {
        use review_protocol::delta::merge::{merge_threads_documents, merge_viewed_documents};
        let mut state = self.lock();
        let source = state.current().context("no pinned source")?;
        let (FileRead::Document(source_threads), FileRead::Document(source_viewed)) =
            (source.threads.clone(), source.viewed.clone())
        else {
            anyhow::bail!("unreadable source")
        };
        let target = state
            .reviews
            .entry(request.target_review_dir.clone())
            .or_default();
        let (FileRead::Document(target_threads), FileRead::Document(target_viewed)) =
            (target.threads.clone(), target.viewed.clone())
        else {
            anyhow::bail!("unreadable target")
        };
        let merged = merge_threads_documents(
            target_threads,
            &source_threads,
            request.verified_left_thread_ids.as_ref(),
        );
        target.threads = FileRead::Document(merged.document);
        target.viewed = FileRead::Document(merge_viewed_documents(target_viewed, &source_viewed));
        state.bound = Some(request.target_review_dir.clone());
        drop(state);
        Ok(CopyMergeReport {
            divergent_thread_ids: merged.divergent_thread_ids,
        })
    }

    fn poll_external(&self) -> Result<ExternalReads> {
        Ok(self.lock().current_mut().map_or_else(
            |_| ExternalReads::default(),
            |review| std::mem::take(&mut review.changes),
        ))
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_memory_store_passes_the_canonical_contract() {
        crate::contract::check_canonical_store(
            &super::MemoryCanonicalStore::default(),
            std::path::Path::new("review"),
        );
    }
}

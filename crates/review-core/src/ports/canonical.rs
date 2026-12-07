//! Interoperable store port for shared M1 files.

use std::{
    collections::BTreeSet,
    path::{Path, PathBuf},
};

use anyhow::Result;
use review_protocol::{
    delta::{
        threads::{AppliedThreads, ThreadsDelta},
        viewed::{AppliedViewed, ViewedDelta},
    },
    documents::{threads::ThreadsDocument, viewed::ViewedDocument},
};

pub use review_protocol::codec::DecodeOutcome as FileRead;

/// Shared files that changed since the store last observed them.
#[derive(Debug, Default)]
pub struct ExternalReads {
    /// Latest threads on disk, when changed.
    pub threads: Option<Result<FileRead<ThreadsDocument>, String>>,
    /// Latest viewed state on disk, when changed.
    pub viewed: Option<Result<FileRead<ViewedDocument>, String>>,
}

/// Where to copy a pinned review and which base-side anchors still match.
pub struct CopyMergeRequest {
    /// New canonical directory.
    pub target_review_dir: PathBuf,
    /// Verified LEFT thread IDs after a comparison base change.
    pub verified_left_thread_ids: Option<BTreeSet<String>>,
}

/// Conflicts left intact while copying shared state.
#[derive(Default, Debug)]
pub struct CopyMergeReport {
    /// IDs whose target revision was preserved.
    pub divergent_thread_ids: Vec<String>,
}

/// The shared, locked M1 `threads.json` and `viewed.json` of one review dir.
pub trait CanonicalStore: Send {
    /// Points the store at `review_dir`, forgetting previous fingerprints.
    fn bind_review_dir(&self, review_dir: &Path) -> Result<()>;
    /// The bound review dir, `None` until bound.
    fn review_dir(&self) -> Option<PathBuf>;
    /// Reads `threads.json` (missing is an empty document) and records its fingerprint.
    fn load_threads(&self) -> Result<FileRead<ThreadsDocument>>;
    /// Reads `viewed.json` (missing is an empty document) and records its fingerprint.
    fn load_viewed(&self) -> Result<FileRead<ViewedDocument>>;
    /// Locks `threads.lock`, reads, refuses corrupt or newer bytes, applies `delta`, validates, writes atomically, records the SHA-256, unlocks.
    fn apply_threads_delta(&self, delta: &ThreadsDelta, now: &str) -> Result<AppliedThreads>;
    /// The same for `viewed.json` under `viewed.lock`.
    fn apply_viewed_delta(&self, delta: &ViewedDelta) -> Result<AppliedViewed>;
    /// Copies shared data into the target and binds to it on success.
    fn copy_merge_into(&self, request: &CopyMergeRequest) -> Result<CopyMergeReport>;
    /// Stats both files; when `(dev, inode, size, mtime ns)` changed, reads them and returns
    /// those whose SHA-256 differs from the last bytes this store wrote or read.
    fn poll_external(&self) -> Result<ExternalReads>;
}

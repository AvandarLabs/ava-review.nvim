//! M1 disk hashing with containment checks and stat-filtered hashing.

use anyhow::{Context, Result, ensure};
use review_core::ports::DiskHash;
use review_protocol::{content_hash::ContentHash, paths::is_safe_repo_path};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    fs,
    io::{self, ErrorKind},
    os::unix::fs::MetadataExt,
    path::Path,
    sync::{Arc, Mutex},
};

#[derive(Debug, Clone, Default)]
pub struct HashCache(Arc<Mutex<BTreeMap<String, (Fingerprint, ContentHash)>>>);

#[derive(Debug, PartialEq, Eq)]
struct Fingerprint {
    device: u64,
    inode: u64,
    size: u64,
    modified: (i64, i64),
    changed: (i64, i64),
}

impl From<&fs::Metadata> for Fingerprint {
    fn from(metadata: &fs::Metadata) -> Self {
        Self {
            device: metadata.dev(),
            inode: metadata.ino(),
            size: metadata.len(),
            modified: (metadata.mtime(), metadata.mtime_nsec()),
            changed: (metadata.ctime(), metadata.ctime_nsec()),
        }
    }
}

impl HashCache {
    pub fn hash(&self, worktree: &Path, path: &str) -> Result<DiskHash> {
        ensure!(
            is_safe_repo_path(path),
            "{path:?} must be a safe repo-relative path"
        );
        let root = worktree
            .canonicalize()
            .with_context(|| format!("resolving {}", worktree.display()))?;
        let requested = root.join(path);
        let Some(parent) = requested.parent() else {
            return Ok(DiskHash::Unhashable(format!("{path:?} has no parent")));
        };
        let parent = match parent.canonicalize() {
            Ok(parent) => parent,
            Err(error) => return Ok(classify_error(&error, path)),
        };
        if !parent.starts_with(&root) {
            return Ok(DiskHash::Unhashable(format!(
                "{path:?} resolves outside the worktree through a directory symlink"
            )));
        }
        let resolved = parent.join(
            requested
                .file_name()
                .context("review path needs a file name")?,
        );
        Ok(self.hash_resolved(&resolved, path))
    }

    fn hash_resolved(&self, resolved: &Path, path: &str) -> DiskHash {
        let metadata = match fs::symlink_metadata(resolved) {
            Ok(metadata) => metadata,
            Err(error) => return classify_error(&error, path),
        };
        if metadata.file_type().is_symlink() {
            // Link liveness may change without the link's own stat changing.
            return hash_link(resolved, path);
        }
        if !metadata.is_file() {
            return DiskHash::Unhashable(format!("{path:?} is not a regular file"));
        }
        let fingerprint = Fingerprint::from(&metadata);
        if let Some(hash) = self.cached(path, &fingerprint) {
            return DiskHash::Hash(hash);
        }
        let bytes = match fs::read(resolved) {
            Ok(bytes) => bytes,
            Err(error) => return classify_error(&error, path),
        };
        let hash = hash_bytes(&bytes);
        if let Ok(mut hashes) = self.0.lock() {
            hashes.insert(path.into(), (fingerprint, hash.clone()));
        }
        DiskHash::Hash(hash)
    }

    fn cached(&self, path: &str, fingerprint: &Fingerprint) -> Option<ContentHash> {
        self.0
            .lock()
            .ok()?
            .get(path)
            .filter(|(stored, _)| stored == fingerprint)
            .map(|(_, hash)| hash.clone())
    }
}

fn classify_error(error: &io::Error, path: &str) -> DiskHash {
    if matches!(error.kind(), ErrorKind::NotFound | ErrorKind::NotADirectory)
        || is_symlink_loop(error)
    {
        DiskHash::Hash(ContentHash::Deleted)
    } else {
        DiskHash::Unhashable(format!("could not hash {path:?}: {error}"))
    }
}

// ErrorKind::FilesystemLoop is unstable on the workspace MSRV.
fn is_symlink_loop(error: &io::Error) -> bool {
    #[cfg(target_os = "macos")]
    let loop_errno = 62;
    #[cfg(target_os = "linux")]
    let loop_errno = 40;
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    let loop_errno = -1;
    error.raw_os_error() == Some(loop_errno)
}

fn hash_link(resolved: &Path, path: &str) -> DiskHash {
    if let Err(error) = fs::metadata(resolved) {
        return classify_error(&error, path);
    }
    match fs::read_link(resolved) {
        Ok(target) => target.to_str().map_or_else(
            || DiskHash::Unhashable(format!("{path:?} points to a non-UTF-8 path")),
            |target| DiskHash::Hash(hash_bytes(render_python_path_text(target).as_bytes())),
        ),
        Err(error) => classify_error(&error, path),
    }
}

fn render_python_path_text(target: &str) -> String {
    let prefix = if target.starts_with("//") && !target.starts_with("///") {
        "//"
    } else if target.starts_with('/') {
        "/"
    } else {
        ""
    };
    let segments = target
        .split('/')
        .filter(|segment| !matches!(*segment, "" | "."))
        .collect::<Vec<_>>()
        .join("/");
    if prefix.is_empty() && segments.is_empty() {
        ".".into()
    } else {
        format!("{prefix}{segments}")
    }
}

fn hash_bytes(bytes: &[u8]) -> ContentHash {
    ContentHash::Sha256(format!("{:x}", Sha256::digest(bytes)))
}

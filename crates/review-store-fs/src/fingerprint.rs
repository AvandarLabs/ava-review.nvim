//! Bind a cheap metadata fingerprint and byte hash to the file read.

use std::{
    fs::{self, File, Metadata},
    io::{ErrorKind, Read},
    os::unix::fs::MetadataExt,
    path::Path,
};

use anyhow::{Context, Result, ensure};
use sha2::{Digest, Sha256};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
/// The identity and timestamps of an observed file.
pub struct Fingerprint {
    file_type: fs::FileType,
    device: u64,
    inode: u64,
    size: u64,
    modified: (i64, i64),
    changed: (i64, i64),
}

impl From<&Metadata> for Fingerprint {
    fn from(metadata: &Metadata) -> Self {
        Self {
            file_type: metadata.file_type(),
            device: metadata.dev(),
            inode: metadata.ino(),
            size: metadata.len(),
            modified: (metadata.mtime(), metadata.mtime_nsec()),
            changed: (metadata.ctime(), metadata.ctime_nsec()),
        }
    }
}

#[derive(Debug, Default)]
/// The latest fingerprint and content hash from a canonical file read.
pub struct FileMark {
    /// /// Metadata associated with this read.
    pub fingerprint: Option<Fingerprint>,
    /// /// Content digest from the last successful read.
    pub hash: Option<[u8; 32]>,
    /// /// Whether to try again even if metadata is unchanged.
    pub read_failed: bool,
}

/// Obtain current metadata for a canonical path, following its links.
pub fn read_fingerprint(path: &Path) -> Result<Option<Fingerprint>> {
    match fs::metadata(path) {
        Ok(metadata) => Ok(Some(Fingerprint::from(&metadata))),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error).with_context(|| format!("statting {}", path.display())),
    }
}

/// Read canonical contents and confirm the descriptor stayed unchanged.
pub fn read_snapshot(path: &Path) -> Result<(FileMark, Option<Vec<u8>>)> {
    let mut file = match File::open(path) {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => {
            return Ok((FileMark::default(), None));
        }
        Err(error) => return Err(error).with_context(|| format!("opening {}", path.display())),
    };
    let before = Fingerprint::from(
        &file
            .metadata()
            .with_context(|| format!("reading metadata for {}", path.display()))?,
    );
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)
        .with_context(|| format!("reading {}", path.display()))?;
    let mark = mark_for_file(&file, &bytes);
    ensure!(
        mark.fingerprint == Some(before),
        "{} changed while it was being read",
        path.display()
    );
    Ok((mark, Some(bytes)))
}

/// Capture the metadata and hash associated with an open file.
pub fn mark_for_file(file: &File, bytes: &[u8]) -> FileMark {
    FileMark {
        fingerprint: file.metadata().ok().as_ref().map(Fingerprint::from),
        hash: Some(Sha256::digest(bytes).into()),
        read_failed: false,
    }
}

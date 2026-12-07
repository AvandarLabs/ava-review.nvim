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
pub(super) struct Fingerprint {
    device: u64,
    inode: u64,
    size: u64,
    modified: (i64, i64),
    changed: (i64, i64),
}

impl From<&Metadata> for Fingerprint {
    fn from(metadata: &Metadata) -> Self {
        Self {
            device: metadata.dev(),
            inode: metadata.ino(),
            size: metadata.len(),
            modified: (metadata.mtime(), metadata.mtime_nsec()),
            changed: (metadata.ctime(), metadata.ctime_nsec()),
        }
    }
}

#[derive(Debug, Default)]
pub(super) struct FileMark {
    pub(super) fingerprint: Option<Fingerprint>,
    pub(super) hash: Option<[u8; 32]>,
    pub(super) read_failed: bool,
}

pub(super) fn read_fingerprint(path: &Path) -> Result<Option<Fingerprint>> {
    match fs::metadata(path) {
        Ok(metadata) => Ok(Some(Fingerprint::from(&metadata))),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error).with_context(|| format!("statting {}", path.display())),
    }
}

pub(super) fn read_snapshot(path: &Path) -> Result<(FileMark, Option<Vec<u8>>)> {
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

pub(super) fn mark_for_file(file: &File, bytes: &[u8]) -> FileMark {
    FileMark {
        fingerprint: file.metadata().ok().as_ref().map(Fingerprint::from),
        hash: Some(Sha256::digest(bytes).into()),
        read_failed: false,
    }
}

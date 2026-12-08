//! Observe a fixed artifact path and read bounded regular files.

use anyhow::{Context, Result, ensure};
use review_core::ports::{ArtifactProbe, CompanionText, ProbeStatus};
use review_protocol::{
    companion::{CompanionKind, MAX_TEXT_BYTES},
    timestamp::format_unix_seconds_to_rfc3339,
};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File, Metadata},
    io::{self, ErrorKind, Read},
    path::Path,
    time::UNIX_EPOCH,
};

use crate::fingerprint::Fingerprint;

#[derive(Debug, PartialEq, Eq)]
pub(super) struct Mark {
    pub(super) artifact: ArtifactProbe,
    fingerprint: Option<Fingerprint>,
    hash: Option<[u8; 32]>,
}

impl Mark {
    pub(super) fn changed_from(&self, previous: &Self, kind: CompanionKind) -> bool {
        self.artifact.status != previous.artifact.status
            || self.hash != previous.hash
            || (!kind.is_text() && self.fingerprint != previous.fingerprint)
    }
}

pub(super) struct Observation {
    pub(super) mark: Mark,
    pub(super) text: Option<String>,
}

#[derive(Debug)]
pub(super) struct ChangedDuringRead;

pub(super) fn observe(
    path: &Path,
    kind: CompanionKind,
    previous: Option<&Mark>,
) -> Result<Option<Observation>, ChangedDuringRead> {
    observe_with_reader(path, kind, previous, read_regular_text)
}

fn observe_with_reader(
    path: &Path,
    kind: CompanionKind,
    previous: Option<&Mark>,
    read: impl FnOnce(&Path, Fingerprint) -> io::Result<Option<String>>,
) -> Result<Option<Observation>, ChangedDuringRead> {
    let observed = if kind.is_text() {
        regular_metadata(path)
    } else {
        with_stable_pdf_parent(path, regular_metadata)
    };
    let metadata = match observed {
        Ok(metadata) => metadata,
        Err(status) => return Ok(Some(make_observation(path, status, None, None))),
    };
    let fingerprint = Fingerprint::from(&metadata);
    if previous.is_some_and(|mark| mark.fingerprint == Some(fingerprint)) {
        return Ok(None);
    }
    if !kind.is_text() || metadata.len() > MAX_TEXT_BYTES {
        let status = if kind.is_text() {
            ProbeStatus::TooLarge
        } else {
            ProbeStatus::Ready
        };
        return Ok(Some(make_observation(path, status, Some(&metadata), None)));
    }
    let observation = match read(path, fingerprint) {
        Ok(Some(text)) => make_observation(path, ProbeStatus::Ready, Some(&metadata), Some(text)),
        Ok(None) => return Err(ChangedDuringRead),
        Err(error) => {
            let mut observation = make_observation(path, unreadable(&error), Some(&metadata), None);
            // Cache stable UTF-8 failures. An IO failure can clear without a writer touching the file.
            if error.kind() != ErrorKind::InvalidData {
                observation.mark.fingerprint = None;
            }
            observation
        }
    };
    Ok(Some(observation))
}

pub(super) fn read_text(path: &Path, kind: CompanionKind) -> Result<CompanionText> {
    let result = (|| {
        ensure!(kind.is_text(), "expected a text artifact");
        let metadata = regular_metadata(path).map_err(status_error)?;
        ensure!(metadata.len() <= MAX_TEXT_BYTES, "larger than 1 MiB");
        let text = read_regular_text(path, Fingerprint::from(&metadata))?
            .context("changed while it was being read; try again")?;
        Ok(CompanionText {
            path: path.to_path_buf(),
            text,
            modified_at: modified_at(&metadata),
        })
    })();
    result.map_err(|error: anyhow::Error| anyhow::anyhow!("reading {}: {error:#}", path.display()))
}

pub(super) fn retry_mark(path: &Path) -> Mark {
    Mark {
        artifact: ArtifactProbe {
            path: path.to_path_buf(),
            status: ProbeStatus::Unreadable(
                "changed while it was being read; try again".to_owned(),
            ),
            size_bytes: None,
            modified_at: None,
        },
        fingerprint: None,
        hash: None,
    }
}

fn make_observation(
    path: &Path,
    status: ProbeStatus,
    metadata: Option<&Metadata>,
    text: Option<String>,
) -> Observation {
    let hash = text
        .as_ref()
        .map(|text| Sha256::digest(text.as_bytes()).into());
    Observation {
        mark: Mark {
            artifact: ArtifactProbe {
                path: path.to_path_buf(),
                status,
                size_bytes: metadata.map(Metadata::len),
                modified_at: metadata.and_then(modified_at),
            },
            fingerprint: metadata.map(Fingerprint::from),
            hash,
        },
        text,
    }
}

fn with_stable_pdf_parent(
    path: &Path,
    inspect: impl FnOnce(&Path) -> Result<Metadata, ProbeStatus>,
) -> Result<Metadata, ProbeStatus> {
    let parent = path.parent().ok_or(ProbeStatus::Missing)?;
    let before = fs::symlink_metadata(parent).map_err(|error| stat_error(&error))?;
    if !before.is_dir() {
        return Err(ProbeStatus::Unreadable(
            "pdfs is not a real directory".to_owned(),
        ));
    }
    let observed = inspect(path);
    // A replacement invalidates the leaf observation, including a result reached through a symlink.
    if !path_has_fingerprint(parent, Fingerprint::from(&before)) {
        return Err(ProbeStatus::Unreadable(
            "pdfs changed while it was being checked; try again".to_owned(),
        ));
    }
    observed
}

fn regular_metadata(path: &Path) -> Result<Metadata, ProbeStatus> {
    let metadata = fs::symlink_metadata(path).map_err(|error| stat_error(&error))?;
    if metadata.is_file() {
        return Ok(metadata);
    }
    let description = if metadata.is_symlink() {
        "symlink"
    } else if metadata.is_dir() {
        "directory"
    } else {
        "other"
    };
    Err(ProbeStatus::Unreadable(format!(
        "not a regular file ({description})"
    )))
}

fn read_regular_text(path: &Path, expected: Fingerprint) -> io::Result<Option<String>> {
    let file = match open_for_observation(path) {
        Ok(file) => file,
        Err(_) if !path_has_fingerprint(path, expected) => {
            return Ok(None);
        }
        Err(error) => return Err(error),
    };
    read_open_text(path, file, expected)
}

fn read_open_text(
    path: &Path,
    mut file: File,
    expected: Fingerprint,
) -> io::Result<Option<String>> {
    let before = file.metadata()?;
    if !before.is_file()
        || Fingerprint::from(&before) != expected
        || !path_has_fingerprint(path, expected)
    {
        return Ok(None);
    }
    let mut bytes = Vec::new();
    (&mut file)
        .take(MAX_TEXT_BYTES + 1)
        .read_to_end(&mut bytes)?;
    if Fingerprint::from(&file.metadata()?) != expected
        || !path_has_fingerprint(path, expected)
        || bytes.len() as u64 > MAX_TEXT_BYTES
    {
        return Ok(None);
    }
    String::from_utf8(bytes)
        .map(Some)
        .map_err(|_| io::Error::new(ErrorKind::InvalidData, "not valid UTF-8"))
}

fn path_has_fingerprint(path: &Path, expected: Fingerprint) -> bool {
    fs::symlink_metadata(path)
        .ok()
        .as_ref()
        .map(Fingerprint::from)
        == Some(expected)
}

#[cfg(unix)]
fn open_for_observation(path: &Path) -> io::Result<File> {
    use std::os::unix::fs::OpenOptionsExt;

    // A concurrent rename must neither redirect the read nor block on a FIFO.
    File::options()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)
}

fn modified_at(metadata: &Metadata) -> Option<String> {
    let time = metadata.modified().ok()?.duration_since(UNIX_EPOCH).ok()?;
    Some(format_unix_seconds_to_rfc3339(time.as_secs()))
}

fn stat_error(error: &io::Error) -> ProbeStatus {
    match error.kind() {
        ErrorKind::NotFound | ErrorKind::NotADirectory => ProbeStatus::Missing,
        _ => unreadable(error),
    }
}

fn unreadable(error: &io::Error) -> ProbeStatus {
    ProbeStatus::Unreadable(error.to_string())
}

fn status_error(status: ProbeStatus) -> anyhow::Error {
    match status {
        ProbeStatus::Missing => anyhow::anyhow!("not found"),
        ProbeStatus::Unreadable(message) => anyhow::anyhow!(message),
        ProbeStatus::Ready | ProbeStatus::TooLarge => unreachable!("metadata check failed"),
    }
}

#[cfg(test)]
mod tests;

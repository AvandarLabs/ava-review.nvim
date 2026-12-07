//! Crash-safe file reads and replaces.

use std::fs;
use std::io::{ErrorKind, Write};
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::Path;

use anyhow::{Context, Result};

use crate::random::read_random_hex12;

/// The bytes of `path`, or `None` when it does not exist.
pub fn read_bytes(path: &Path) -> Result<Option<Vec<u8>>> {
    match fs::read(path) {
        Ok(bytes) => Ok(Some(bytes)),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error).with_context(|| format!("reading {}", path.display())),
    }
}

/// Atomically and durably replaces `directory/name` with `bytes`, returning an
/// error if writing or persisting fails. Concurrent writers never interleave,
/// so the last completed write wins and readers never observe a partial file.
///
/// Use it when saving persisted store files that must survive crashes intact,
/// for example versioned state files written by [`crate::FsStore`].
pub fn write_atomic(directory: &Path, name: &str, bytes: &[u8]) -> Result<()> {
    let target = directory.join(name);
    let temporary = tempfile::Builder::new()
        .prefix(&format!(".{name}."))
        .suffix(".tmp")
        .tempfile_in(directory)
        .with_context(|| format!("creating a temporary file for {}", target.display()))?;
    persist_bytes(temporary, &target, bytes)?;
    sync_directory(directory)
}

/// Create missing state directories as 0700 and protect named state leaves.
pub fn ensure_private_dir_chain(directory: &Path, chmod_targets: &[&Path]) -> Result<()> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(directory)
        .with_context(|| format!("creating private state directory {}", directory.display()))?;
    for target in chmod_targets {
        let metadata = fs::symlink_metadata(target)
            .with_context(|| format!("checking {}", target.display()))?;
        anyhow::ensure!(
            metadata.is_dir(),
            "{} is not a state directory",
            target.display()
        );
        if metadata.permissions().mode() & 0o777 != 0o700 {
            fs::set_permissions(target, fs::Permissions::from_mode(0o700))
                .with_context(|| format!("protecting {}", target.display()))?;
        }
    }
    Ok(())
}

/// Replace a protocol file via an owner-only temporary file and durable rename.
pub fn write_private_atomic(target: &Path, bytes: &[u8]) -> Result<()> {
    write_private_file(target, bytes).map(drop)
}

/// Return the committed file descriptor so watchers can mark its exact inode.
pub fn write_private_file(target: &Path, bytes: &[u8]) -> Result<fs::File> {
    let directory = target
        .parent()
        .context("state file needs a parent directory")?;
    let name = target
        .file_name()
        .context("state file needs a name")?
        .to_string_lossy();
    let suffix = read_random_hex12()?;
    let prefix = format!(".{name}.{}.{suffix}", std::process::id());
    let temporary = tempfile::Builder::new()
        .prefix(&prefix)
        .suffix(".tmp")
        .rand_bytes(0)
        .permissions(fs::Permissions::from_mode(0o600))
        .tempfile_in(directory)
        .with_context(|| format!("creating a temporary file for {}", target.display()))?;
    temporary
        .as_file()
        .set_permissions(fs::Permissions::from_mode(0o600))
        .with_context(|| format!("protecting {}", temporary.path().display()))?;
    let file = persist_bytes(temporary, target, bytes)?;
    let _ = sync_directory(directory);
    Ok(file)
}

fn persist_bytes(
    mut temporary: tempfile::NamedTempFile,
    target: &Path,
    bytes: &[u8],
) -> Result<fs::File> {
    temporary
        .write_all(bytes)
        .and_then(|()| temporary.as_file().sync_all())
        .with_context(|| format!("writing {}", temporary.path().display()))?;
    // On failure the error owns the temporary file, and dropping it deletes it.
    temporary
        .persist(target)
        .map_err(|error| error.error)
        .with_context(|| format!("replacing {}", target.display()))
}

/// Flushes `directory`'s entries (the names in it) to disk.
pub fn sync_directory(directory: &Path) -> Result<()> {
    fs::File::open(directory)
        .and_then(|handle| handle.sync_all())
        .with_context(|| format!("flushing {}", directory.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn file_names(directory: &Path) -> Vec<String> {
        let mut names: Vec<String> = fs::read_dir(directory)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    }

    #[test]
    fn a_missing_file_reads_as_none() {
        let temp_directory = tempfile::tempdir().unwrap();
        assert_eq!(
            read_bytes(&temp_directory.path().join("absent.json")).unwrap(),
            None
        );
    }

    #[test]
    fn write_replaces_the_file_and_leaves_only_it() {
        let temp_directory = tempfile::tempdir().unwrap();
        write_atomic(temp_directory.path(), "state.json", b"old").unwrap();
        write_atomic(temp_directory.path(), "state.json", b"new").unwrap();
        assert_eq!(
            read_bytes(&temp_directory.path().join("state.json"))
                .unwrap()
                .unwrap(),
            b"new"
        );
        assert_eq!(file_names(temp_directory.path()), ["state.json"]);
    }

    #[test]
    fn a_failed_replace_removes_its_temporary_file() {
        let temp_directory = tempfile::tempdir().unwrap();
        // A non-empty directory where the file belongs makes the rename fail.
        fs::create_dir_all(temp_directory.path().join("state.json").join("child")).unwrap();
        let error = write_atomic(temp_directory.path(), "state.json", b"new").unwrap_err();
        assert!(format!("{error:#}").contains("state.json"), "{error:#}");
        assert_eq!(file_names(temp_directory.path()), ["state.json"]);
    }

    #[test]
    fn a_stale_temporary_file_does_not_block_a_write() {
        let temp_directory = tempfile::tempdir().unwrap();
        fs::write(
            temp_directory.path().join(".state.json.crashed.tmp"),
            b"half",
        )
        .unwrap();
        write_atomic(temp_directory.path(), "state.json", b"new").unwrap();
        assert_eq!(
            read_bytes(&temp_directory.path().join("state.json"))
                .unwrap()
                .unwrap(),
            b"new"
        );
    }

    #[test]
    fn a_directory_can_be_synced() {
        let temp_directory = tempfile::tempdir().unwrap();
        sync_directory(temp_directory.path()).unwrap();
    }
}

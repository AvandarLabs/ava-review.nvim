//! The file-backed review store: one directory per pull request and one JSON
//! file per concern (`session.json`, `viewed.json`, `github.json`,
//! `local.json`) plus an append-only `rounds.jsonl` log. Each JSON file is a
//! versioned envelope (see the `format` module), written atomically: a
//! temporary file unique to the write, then a rename and a directory flush. A
//! crash leaves each file either old or new, never half of either, and
//! concurrent writers never interleave inside one file.

mod atomic;
mod canonical;
mod companion;
mod fingerprint;
mod format;
mod legacy;
mod lock;
mod paths;
mod pr_index;
mod private;
mod private_claim;
mod protocol_lock;
mod random;
mod retarget;
mod review_dir;

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, RwLock};

use anyhow::{Context, Result};
use review_core::ports::{LocalStoreState, ReviewStore, StoreSnapshot};
use review_model::AgentRound;

pub use atomic::{ensure_private_dir_chain, write_private_atomic};
pub use canonical::FsCanonicalStore;
pub use companion::FsCompanionStore;
pub use format::{
    GITHUB_VERSION, LOCAL_VERSION, OLDEST_GITHUB_VERSION, OLDEST_SESSION_VERSION, SESSION_VERSION,
    VIEWED_VERSION,
};
pub use legacy::{LegacyLocator, sweep as sweep_legacy_bucket};
pub use lock::LOCAL_LOCK_FILE;
pub use paths::{fnv1a_hash32, local_state_dir, state_dir};
pub use pr_index::{PrIndexRecord, build_pr_index_path, read_pr_index, write_pr_index};
pub use protocol_lock::{
    LockStep, LockTiming, ProtocolLockGuard, acquire_protocol_lock, decide_after_conflict,
    next_delay,
};
pub use random::UrandomIds;
pub use retarget::StateRootConfig;
pub use review_dir::FsReviewDirectory;

/// The file, in a pull request's state directory, that holds the daemon and
/// what it last saw.
pub const SESSION_FILE: &str = "session.json";
/// The file, in a pull request's state directory, that holds the changed files
/// and their viewed state.
pub const VIEWED_FILE: &str = "viewed.json";
/// The file, in a pull request's state directory, that holds what the engine
/// still owes GitHub, such as viewed marks it could not send.
pub const GITHUB_FILE: &str = "github.json";
/// The file, in a pull request's state directory, that holds local-only
/// threads and agent dispatch counters.
pub const LOCAL_FILE: &str = "local.json";
/// The append-only JSON Lines log of delivered agent rounds in a pull
/// request's state directory.
pub const ROUNDS_FILE: &str = "rounds.jsonl";

/// A [`ReviewStore`] in one directory, optionally retargetable from a local
/// review directory to a pull request's canonical state directory.
#[derive(Debug, Clone)]
pub struct FsStore {
    directory: Arc<RwLock<PathBuf>>,
    private: Arc<Mutex<private::PrivateState>>,
    state_root: Option<StateRootConfig>,
    pending_retired_directory: Arc<Mutex<Option<PathBuf>>>,
}

impl FsStore {
    /// A viewer store waiting until the session can pin its shared address.
    #[must_use]
    pub fn new_unbound() -> Self {
        Self::new(PathBuf::new())
    }

    /// A store in `directory`, created on the first save.
    #[must_use]
    pub fn new(directory: impl Into<PathBuf>) -> Self {
        Self {
            directory: Arc::new(RwLock::new(directory.into())),
            private: Arc::default(),
            state_root: None,
            pending_retired_directory: Arc::new(Mutex::new(None)),
        }
    }

    /// A store in `directory` that can retarget itself to `pr-<number>` under `state_root`.
    #[must_use]
    pub fn new_with_root(directory: impl Into<PathBuf>, state_root: StateRootConfig) -> Self {
        Self {
            directory: Arc::new(RwLock::new(directory.into())),
            private: Arc::default(),
            state_root: Some(state_root),
            pending_retired_directory: Arc::new(Mutex::new(None)),
        }
    }

    /// The directory this store currently writes.
    #[must_use]
    pub fn current_dir(&self) -> PathBuf {
        self.directory
            .read()
            .expect("FsStore directory lock is poisoned")
            .clone()
    }

    /// Applies `mutator` to this store's persisted local review state under an
    /// exclusive file lock, durably saving the updated state and returning
    /// `mutator`'s result.
    ///
    /// Use it for atomic read-modify-write updates from out-of-daemon writers,
    /// for example fallback CLI commands such as `reply` or `prepass-write`.
    pub fn mutate_local_locked<T>(
        &self,
        mutator: impl FnOnce(&mut LocalStoreState) -> Result<T>,
    ) -> Result<T> {
        let directory = self.current_dir();
        lock::with_local_lock(&directory, || {
            let local_path = directory.join(LOCAL_FILE);
            refuse_newer_file(&local_path, LOCAL_VERSION)?;
            let mut local = load_file(&local_path, format::decode_local)?.unwrap_or_default();
            let output = mutator(&mut local)?;
            atomic::write_atomic(&directory, LOCAL_FILE, &format::encode_local(&local)?)?;
            Ok(output)
        })
    }
}

impl ReviewStore for FsStore {
    fn bind_review_dir(&self, directory: &Path) -> Result<()> {
        let private = directory.join(review_protocol::identity::PRIVATE_DIR_NAME);
        ensure_private_dir_chain(&private, &[directory, &private])?;
        *self
            .directory
            .write()
            .map_err(|_| anyhow::anyhow!("store address lock is poisoned"))? = private;
        *self.private.lock().expect("private state lock") = private::PrivateState::default();
        Ok(())
    }

    fn refused_files(&self) -> Vec<String> {
        self.private.lock().expect("private state lock").warnings()
    }

    fn load(&self) -> Result<StoreSnapshot> {
        let directory = self.current_dir();
        if directory.as_os_str().is_empty() {
            return Ok(StoreSnapshot::default());
        }
        if is_viewer_private(&directory) {
            return self
                .private
                .lock()
                .expect("private state lock")
                .load(&directory);
        }
        load_snapshot_from_directory(&directory)
    }

    fn save(&self, snapshot: &StoreSnapshot) -> Result<()> {
        let directory = self.current_dir();
        anyhow::ensure!(
            !directory.as_os_str().is_empty(),
            "the review directory is not pinned yet"
        );
        if is_viewer_private(&directory) {
            ensure_private_dir_chain(&directory, &[&directory])?;
            return self
                .private
                .lock()
                .expect("private state lock")
                .save(&directory, snapshot);
        }
        save_snapshot_with_writer(&directory, snapshot, atomic::write_atomic)
    }

    fn append_round(&self, round: &AgentRound) -> Result<()> {
        let directory = self.current_dir();
        anyhow::ensure!(
            !directory.as_os_str().is_empty(),
            "the review directory is not pinned yet"
        );
        let path = directory.join(ROUNDS_FILE);
        let line = serde_json::to_string(round)
            .with_context(|| format!("encoding round for {}", path.display()))?;
        append_rounds_bytes(&directory, line.as_bytes(), "appending")
    }

    fn rounds(&self) -> Result<Vec<AgentRound>> {
        let directory = self.current_dir();
        if directory.as_os_str().is_empty() {
            return Ok(Vec::new());
        }
        let path = directory.join(ROUNDS_FILE);
        let Some(bytes) = atomic::read_bytes(&path)? else {
            return Ok(Vec::new());
        };
        let text = String::from_utf8(bytes)
            .with_context(|| format!("reading {} as UTF-8", path.display()))?;
        text.lines()
            .enumerate()
            .filter_map(|(index, line)| {
                let trimmed = line.trim();
                if trimmed.is_empty() {
                    return None;
                }
                let line_number = index + 1;
                Some(
                    serde_json::from_str(trimmed)
                        .with_context(|| format!("parsing {} line {line_number}", path.display())),
                )
            })
            .collect()
    }

    fn settle_queue_transfer(&self, state_root: &Path) -> Result<()> {
        let mut snapshot = self.load()?;
        let Some(transfer) = &snapshot.registry.queue_transfer else {
            return Ok(());
        };
        let target = transfer.target.clone();
        anyhow::ensure!(
            target.is_absolute() && target.starts_with(state_root),
            "the pending GitHub queue target is outside the review state root"
        );
        let destination =
            Self::new(target.join(review_protocol::identity::PRIVATE_DIR_NAME)).load()?;
        private::finish_queue_transfer(&mut snapshot, &target, &destination);
        if snapshot.registry.queue_transfer.is_none() {
            self.save(&snapshot)?;
        }
        Ok(())
    }

    fn clear_review_daemon(&self, directory: &Path, finish_forge_transfer: bool) -> Result<()> {
        let source = Self::new(directory.join(review_protocol::identity::PRIVATE_DIR_NAME));
        let mut saved = source.load()?;
        saved.session.pid = None;
        saved.session.socket = None;
        if finish_forge_transfer {
            let target_dir = self.current_dir();
            let shared_target = target_dir
                .parent()
                .context("destination review directory is not pinned")?;
            private::finish_queue_transfer(&mut saved, shared_target, &self.load()?);
        }
        source.save(&saved)
    }

    fn carry_forward_into(&self, target: &Path, carry_forge: bool) -> Result<()> {
        private::carry(self, target, carry_forge)
    }

    fn retarget_to_pr(
        &self,
        owner: &str,
        repo: &str,
        number: u64,
    ) -> Result<Option<StoreSnapshot>> {
        let Some(state_root) = self.state_root.as_ref() else {
            return Ok(None);
        };
        let old_directory = self.current_dir();
        let Some((target_directory, existing)) =
            retarget::prepare_retarget_to_pr(state_root, &old_directory, owner, repo, number)?
        else {
            return Ok(None);
        };
        *self
            .directory
            .write()
            .expect("FsStore directory lock is poisoned") = target_directory;
        *self
            .pending_retired_directory
            .lock()
            .expect("FsStore retired-dir lock is poisoned") = Some(old_directory);
        Ok(existing)
    }

    fn finalize_retarget(&self) -> Result<()> {
        let retired = self
            .pending_retired_directory
            .lock()
            .expect("FsStore retired-dir lock is poisoned")
            .take();
        if let Some(old_directory) = retired {
            retarget::retire_old_local_directory(&old_directory);
        }
        Ok(())
    }
}

pub(crate) fn refuse_newer_state_files(directory: &Path) -> Result<()> {
    refuse_newer_file(&directory.join(SESSION_FILE), SESSION_VERSION)?;
    refuse_newer_file(&directory.join(VIEWED_FILE), VIEWED_VERSION)?;
    refuse_newer_file(&directory.join(GITHUB_FILE), GITHUB_VERSION)?;
    refuse_newer_file(&directory.join(LOCAL_FILE), LOCAL_VERSION)?;
    Ok(())
}

pub(crate) fn save_snapshot_with_writer(
    directory: &Path,
    snapshot: &StoreSnapshot,
    mut write_file: impl FnMut(&Path, &str, &[u8]) -> Result<()>,
) -> Result<()> {
    // Check every file before writing any, so a refusal changes nothing.
    refuse_newer_state_files(directory)?;
    let [github, session, viewed, local] = snapshot_to_encoded_files(snapshot)?;
    fs::create_dir_all(directory).with_context(|| format!("creating {}", directory.display()))?;
    for (name, bytes) in [github, session, viewed] {
        write_file(directory, name, &bytes)?;
    }
    lock::with_local_lock(directory, || {
        refuse_newer_file(&directory.join(LOCAL_FILE), LOCAL_VERSION)?;
        write_file(directory, local.0, &local.1)
    })
}

pub(crate) fn append_rounds_bytes(
    directory: &Path,
    bytes: &[u8],
    error_action: &str,
) -> Result<()> {
    if is_viewer_private(directory) {
        ensure_private_dir_chain(directory, &[directory])?;
        let _guard = acquire_protocol_lock(&directory.join("rounds.lock"), &LockTiming::default())?;
        return append_round_line(directory, bytes, error_action);
    }
    lock::with_local_lock(directory, || {
        append_round_line(directory, bytes, error_action)
    })
}

fn is_viewer_private(directory: &Path) -> bool {
    directory
        .file_name()
        .is_some_and(|name| name == review_protocol::identity::PRIVATE_DIR_NAME)
}

fn append_round_line(directory: &Path, bytes: &[u8], error_action: &str) -> Result<()> {
    let path = directory.join(ROUNDS_FILE);
    let mut file = open_rounds_append(&path)?;
    let previous_len = file
        .metadata()
        .with_context(|| format!("reading {} metadata", path.display()))?
        .len();
    let write_result = file.write_all(bytes).and_then(|()| {
        if bytes.last() != Some(&b'\n') {
            file.write_all(b"\n")?;
        }
        file.sync_all()
    });
    if let Err(error) = write_result {
        let _ = file.set_len(previous_len);
        return Err(error).with_context(|| format!("{error_action} {}", path.display()));
    }
    atomic::sync_directory(directory)
}

pub(crate) fn load_snapshot_from_directory(directory: &Path) -> Result<StoreSnapshot> {
    let session = load_file(&directory.join(SESSION_FILE), format::decode_session)?;
    let files = load_file(&directory.join(VIEWED_FILE), format::decode_files)?;
    let registry = load_file(&directory.join(GITHUB_FILE), format::decode_registry)?;
    let local = load_file(&directory.join(LOCAL_FILE), format::decode_local)?;
    Ok(StoreSnapshot {
        session: session.unwrap_or_default(),
        files: files.unwrap_or_default(),
        registry: registry.unwrap_or_default(),
        local: local.unwrap_or_default(),
    })
}

/// Every file of `snapshot`, encoded before any is written, in the order
/// `save` writes them.
///
/// `github.json` goes first. The queue only shrinks after GitHub accepts a
/// mark and only grows for a mark held locally, so a crash between files can
/// resend a mark but never lose a refused one or revive one the reviewer undid.
fn snapshot_to_encoded_files(snapshot: &StoreSnapshot) -> Result<[(&'static str, Vec<u8>); 4]> {
    Ok([
        (GITHUB_FILE, format::encode_registry(&snapshot.registry)?),
        (SESSION_FILE, format::encode_session(&snapshot.session)?),
        (VIEWED_FILE, format::encode_files(&snapshot.files)?),
        (LOCAL_FILE, format::encode_local(&snapshot.local)?),
    ])
}

/// Opens `path` for append, creating it with owner-only (`0600`) permissions on Unix.
pub(crate) fn open_rounds_append(path: &Path) -> Result<fs::File> {
    let mut options = OpenOptions::new();
    options.create(true).append(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    options
        .open(path)
        .with_context(|| format!("opening {}", path.display()))
}

/// Decodes `path` with `decode`; a missing file is `None`, a corrupt or
/// newer one an error naming it.
fn load_file<T>(path: &Path, decode: fn(&[u8]) -> Result<T>) -> Result<Option<T>> {
    let Some(bytes) = atomic::read_bytes(path)? else {
        return Ok(None);
    };
    decode(&bytes)
        .map(Some)
        .with_context(|| format!("reading {}", path.display()))
}

/// Fails when a newer build wrote `path`, so saving never drops what it added.
/// A missing file, or one without a readable version, is left for the save to replace.
pub(crate) fn refuse_newer_file(path: &Path, known: u32) -> Result<()> {
    let Some(bytes) = atomic::read_bytes(path)? else {
        return Ok(());
    };
    let Ok(found) = format::stored_version(&bytes) else {
        return Ok(());
    };
    format::refuse_newer(found, known).with_context(|| format!("saving {}", path.display()))
}

#[cfg(test)]
mod concurrency_tests;
#[cfg(test)]
mod tests;

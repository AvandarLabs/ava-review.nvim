//! The shared exclusive lockfile protocol used by M1 writers.

use std::{
    fs::{self, File, Metadata, OpenOptions},
    io::{ErrorKind, Read, Write},
    os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use anyhow::{Context, Result, bail};
use review_protocol::timestamp::format_unix_seconds_to_rfc3339;
use serde_json::Value;

/// Contention bounds of a protocol lock.
#[derive(Debug, Clone, Copy)]
pub struct LockTiming {
    /// Maximum total time waiting for an existing lock.
    pub timeout: Duration,
    /// Age after which a stale lock can be removed.
    pub stale_after: Duration,
    /// Delay after the first busy acquisition.
    pub first_delay: Duration,
    /// Longest backoff between retries.
    pub max_delay: Duration,
}

impl Default for LockTiming {
    fn default() -> Self {
        Self {
            timeout: Duration::from_secs(5),
            stale_after: Duration::from_secs(30),
            first_delay: Duration::from_millis(25),
            max_delay: Duration::from_millis(50),
        }
    }
}

/// Next step after an exclusive create meets an existing lock.
#[derive(Debug, Clone, Copy)]
pub enum LockStep {
    /// Try removing an old lock once.
    Evict,
    /// Wait before retrying.
    Sleep(Duration),
    /// Report that the lock is still held.
    TimeOut,
}

/// Select the next acquisition step without touching the filesystem.
#[must_use]
pub fn decide_after_conflict(
    has_evicted: bool,
    is_stale: bool,
    is_past_deadline: bool,
    delay: Duration,
    timing: &LockTiming,
) -> LockStep {
    if is_past_deadline {
        LockStep::TimeOut
    } else if is_stale && !has_evicted {
        LockStep::Evict
    } else {
        LockStep::Sleep(delay.min(timing.max_delay))
    }
}

/// Increase the delay by a quarter without exceeding the maximum.
#[must_use]
pub fn next_delay(delay: Duration, timing: &LockTiming) -> Duration {
    delay.saturating_add(delay / 4).min(timing.max_delay)
}

type FileId = (u64, u64);

/// An exclusive file lock, released when the guard is dropped.
#[derive(Debug)]
pub struct ProtocolLockGuard {
    path: PathBuf,
    identity: FileId,
    // An open descriptor pins the inode even if the path is unlinked.
    file: File,
}

impl Drop for ProtocolLockGuard {
    fn drop(&mut self) {
        unlink_if_unchanged(&self.path, self.identity);
    }
}

/// Acquires `lock_path` with the M1 protocol: `O_CREAT|O_EXCL|O_WRONLY`
/// `0600`, a `{"pid","createdAt"}` payload, 25 to 50 ms backoff, one stale
/// eviction after 30 s, and a timeout naming the holder.
pub fn acquire_protocol_lock(lock_path: &Path, timing: &LockTiming) -> Result<ProtocolLockGuard> {
    let deadline = Instant::now() + timing.timeout;
    let mut delay = timing.first_delay;
    let mut has_evicted = false;
    loop {
        match try_create_lock(lock_path) {
            Ok(guard) => return Ok(guard),
            Err(error) if error.kind() == ErrorKind::AlreadyExists => {}
            Err(error) => {
                return Err(error)
                    .with_context(|| format!("creating lock {}", lock_path.display()));
            }
        }
        let stale_identity = stale_identity(lock_path, timing.stale_after);
        match decide_after_conflict(
            has_evicted,
            stale_identity.is_some(),
            Instant::now() >= deadline,
            delay,
            timing,
        ) {
            LockStep::Evict => {
                has_evicted = true;
                if let Some(identity) = stale_identity {
                    unlink_if_unchanged(lock_path, identity);
                }
            }
            LockStep::Sleep(pause) => {
                thread::sleep(pause.min(deadline.saturating_duration_since(Instant::now())));
                delay = next_delay(delay, timing);
            }
            LockStep::TimeOut => bail!(
                "timed out after {:.1}s waiting for {} ({})",
                timing.timeout.as_secs_f64(),
                lock_path.display(),
                read_lock_holder(lock_path)
            ),
        }
    }
}

fn try_create_lock(path: &Path) -> std::io::Result<ProtocolLockGuard> {
    let file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)?;
    let identity = file_id(&file.metadata()?);
    let mut guard = ProtocolLockGuard {
        path: path.to_path_buf(),
        identity,
        file,
    };
    guard
        .file
        .set_permissions(fs::Permissions::from_mode(0o600))?;
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    let created_at = format_unix_seconds_to_rfc3339(now);
    writeln!(
        guard.file,
        "{{\"pid\": {}, \"createdAt\": \"{created_at}\"}}",
        std::process::id()
    )?;
    guard.file.sync_all()?;
    Ok(guard)
}

fn file_id(metadata: &Metadata) -> FileId {
    (metadata.dev(), metadata.ino())
}

fn stale_identity(path: &Path, max_age: Duration) -> Option<FileId> {
    let metadata = fs::symlink_metadata(path).ok()?;
    let age = metadata.modified().ok()?.elapsed().ok()?;
    (age > max_age).then(|| file_id(&metadata))
}

fn unlink_if_unchanged(path: &Path, identity: FileId) {
    if fs::symlink_metadata(path).is_ok_and(|metadata| file_id(&metadata) == identity) {
        let _ = fs::remove_file(path);
    }
}

fn read_lock_holder(path: &Path) -> String {
    lock_holder(path).unwrap_or_else(|| "unknown holder".into())
}

fn lock_holder(path: &Path) -> Option<String> {
    if !fs::symlink_metadata(path).ok()?.file_type().is_file() {
        return None;
    }
    let mut contents = String::new();
    File::open(path)
        .ok()?
        .take(4096)
        .read_to_string(&mut contents)
        .ok()?;
    let payload: Value = serde_json::from_str(&contents).ok()?;
    let pid = payload.get("pid")?.as_u64()?;
    let created_at = payload.get("createdAt")?.as_str()?;
    Some(format!("pid={pid}, createdAt={created_at}"))
}

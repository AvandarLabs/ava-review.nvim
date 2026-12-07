//! Archive inactive pre-protocol directories before shared cleanup can see them.

use std::{
    fs,
    os::unix::net::UnixStream,
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

use anyhow::{Context, Result};
use review_protocol::identity::PRIVATE_DIR_NAME;
use serde_json::Value;

use crate::{LockTiming, acquire_protocol_lock, ensure_private_dir_chain};

/// Archive every verified-inactive legacy review in the given bucket.
pub fn sweep(bucket: &Path) -> Result<Vec<String>> {
    if !bucket.is_dir() {
        return Ok(Vec::new());
    }
    let private = bucket.join(PRIVATE_DIR_NAME);
    ensure_private_dir_chain(&private, &[&private])?;
    let _lock = acquire_protocol_lock(&private.join("legacy.lock"), &LockTiming::default())?;
    let mut warnings = Vec::new();
    for entry in fs::read_dir(bucket)? {
        let entry = entry?;
        let path = entry.path();
        if !entry.file_type()?.is_dir() || !is_legacy(&path) {
            continue;
        }
        let target = private.join("legacy").join(entry.file_name());
        if let Err(error) = archive(&path, &target) {
            warnings.push(format!("{error:#}"));
        }
    }
    Ok(warnings)
}

fn is_legacy(path: &Path) -> bool {
    let Some(name) = path.file_name().and_then(|name| name.to_str()) else {
        return false;
    };
    let legacy_name = name
        .strip_prefix("pr-")
        .is_some_and(|number| number.parse::<u64>().is_ok())
        || name.starts_with("local-");
    legacy_name
        && ["session.json", "github.json", "local.json", "viewed.json"]
            .iter()
            .any(|file| path.join(file).is_file())
        && !fs::read_dir(path)
            .ok()
            .into_iter()
            .flatten()
            .filter_map(Result::ok)
            .any(|entry| {
                entry.file_type().is_ok_and(|kind| kind.is_dir())
                    && entry.file_name().to_str().is_some_and(|name| {
                        matches!(name, "dot" | "working" | "staged") || name.starts_with("at-")
                    })
            })
}

fn archive(source: &Path, target: &Path) -> Result<()> {
    anyhow::ensure!(
        !target.exists(),
        "legacy archive {} already exists",
        target.display()
    );
    anyhow::ensure!(
        is_inactive(source)?,
        "legacy review {} still has a running daemon",
        source.display()
    );
    let parent = target.parent().context("legacy archive needs a parent")?;
    ensure_private_dir_chain(parent, &[parent])?;
    fs::rename(source, target)
        .with_context(|| format!("archiving legacy review {}", source.display()))?;
    ensure_private_dir_chain(target, &[target])?;
    crate::atomic::sync_directory(parent)?;
    Ok(())
}

fn is_inactive(directory: &Path) -> Result<bool> {
    if UnixStream::connect(directory.join("s.sock")).is_ok() {
        return Ok(false);
    }
    let Some(bytes) = crate::atomic::read_bytes(&directory.join("session.json"))? else {
        return Ok(true);
    };
    let value: Value = serde_json::from_slice(&bytes)
        .with_context(|| format!("cannot verify the legacy daemon in {}", directory.display()))?;
    let socket_live = value
        .get("socket")
        .and_then(Value::as_str)
        .is_some_and(|socket| UnixStream::connect(socket).is_ok());
    let pid_alive = value
        .get("pid")
        .and_then(Value::as_u64)
        .filter(|pid| *pid > 0)
        .is_some_and(pid_is_alive);
    Ok(!socket_live && !pid_alive)
}

/// Returns the preserved archive path for an old session name.
pub fn archive_path(bucket: &Path, name: &str) -> PathBuf {
    bucket.join(PRIVATE_DIR_NAME).join("legacy").join(name)
}

/// Reports whether a recorded process still exists using the operating system.
pub fn pid_is_alive(pid: u64) -> bool {
    Command::new("/bin/kill")
        .args(["-0", &pid.to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map_or(true, |status| status.success())
}

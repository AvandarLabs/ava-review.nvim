//! Serialized claims for viewer-private state.

use std::{
    collections::BTreeSet,
    fs,
    path::{Path, PathBuf},
    sync::Mutex,
};

use anyhow::{Context, Result, ensure};
use review_core::ports::PrIndexEntry;
use serde::{Deserialize, Serialize};

use crate::{
    LockTiming, acquire_protocol_lock, atomic::read_bytes, legacy::pid_is_alive,
    write_private_atomic,
};

const DAEMON_FILE: &str = "daemon.json";
const PR_FILE: &str = "pr-owner.json";

#[derive(Debug, Default)]
pub struct Claims(Mutex<BTreeSet<PathBuf>>);

#[derive(Serialize, Deserialize)]
struct DaemonOwner {
    version: u8,
    pid: u32,
}

#[derive(Serialize, Deserialize)]
struct PrOwner {
    version: u8,
    owner: String,
    repo: String,
    number: u64,
}

impl Claims {
    /// Claims the directory and validates its linked PR under the same lock.
    pub fn claim(&self, private: &Path, pr: Option<&PrIndexEntry>) -> Result<()> {
        let _lock = acquire_protocol_lock(&private.join("daemon.lock"), &LockTiming::default())?;
        let mut claims = self.0.lock().expect("private claim lock");
        let daemon = private.join(DAEMON_FILE);
        let pid = std::process::id();
        if let Some(bytes) = read_bytes(&daemon)? {
            let owner: DaemonOwner =
                serde_json::from_slice(&bytes).context("reading review daemon ownership")?;
            ensure!(
                owner.version == 1,
                "unsupported review daemon ownership version {}",
                owner.version
            );
            ensure!(
                (owner.pid == pid && claims.contains(private))
                    || !pid_is_alive(u64::from(owner.pid)),
                "another ava-review daemon (PID {}) owns {}",
                owner.pid,
                private.display()
            );
        }
        if let Some(pr) = pr {
            bind_pr_owner(private, pr)?;
        }
        write_private_atomic(
            &daemon,
            &serde_json::to_vec(&DaemonOwner { version: 1, pid })?,
        )?;
        claims.insert(private.to_path_buf());
        drop(claims);
        Ok(())
    }

    /// Drops a claim if it still belongs to this daemon.
    pub fn release(&self, private: &Path) {
        let Ok(_lock) = acquire_protocol_lock(&private.join("daemon.lock"), &LockTiming::default())
        else {
            return;
        };
        let owned = self.0.lock().expect("private claim lock").remove(private);
        let daemon = private.join(DAEMON_FILE);
        if owned
            && read_bytes(&daemon)
                .ok()
                .flatten()
                .and_then(|bytes| serde_json::from_slice::<DaemonOwner>(&bytes).ok())
                .is_some_and(|owner| owner.pid == std::process::id())
        {
            let _ = fs::remove_file(&daemon);
        }
    }
}

impl Drop for Claims {
    fn drop(&mut self) {
        let paths = self
            .0
            .lock()
            .expect("private claim lock")
            .iter()
            .cloned()
            .collect::<Vec<_>>();
        for path in paths {
            self.release(&path);
        }
    }
}

fn bind_pr_owner(private: &Path, pr: &PrIndexEntry) -> Result<()> {
    let path = private.join(PR_FILE);
    if let Some(bytes) = read_bytes(&path)? {
        let previous: PrOwner =
            serde_json::from_slice(&bytes).context("reading private PR ownership")?;
        ensure!(
            previous.version == 1,
            "unsupported PR owner version {}",
            previous.version
        );
        ensure!(
            previous.owner.eq_ignore_ascii_case(&pr.owner)
                && previous.repo.eq_ignore_ascii_case(&pr.repo)
                && previous.number == pr.number,
            "the private state belongs to {}/{}#{}. Open {}/{}#{} on its own checkout branch",
            previous.owner,
            previous.repo,
            previous.number,
            pr.owner,
            pr.repo,
            pr.number
        );
        return Ok(());
    }
    let owner = PrOwner {
        version: 1,
        owner: pr.owner.to_ascii_lowercase(),
        repo: pr.repo.to_ascii_lowercase(),
        number: pr.number,
    };
    write_private_atomic(&path, &serde_json::to_vec(&owner)?)
}

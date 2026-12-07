//! Locked persistence of viewer-private state.

mod carry;
mod envelopes;
pub use carry::{carry, carry_rounds, finish_queue_transfer, merge_private};

use std::{collections::BTreeMap, path::Path};

use anyhow::{Context, Result, bail};
use review_core::ports::{SessionRecord, StoreSnapshot, SyncRegistry};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::Value;

use crate::{LockTiming, acquire_protocol_lock, atomic::read_bytes, write_private_atomic};
use envelopes::{Files, ThreadMeta, Ui};

const SESSION: &str = "session";
const GITHUB: &str = "github";
const FILES: &str = "files";
const THREADS: &str = "threads-meta";
const UI: &str = "ui";

#[derive(Debug, Default)]
pub struct PrivateState {
    bytes: BTreeMap<&'static str, Vec<u8>>,
    warnings: BTreeMap<&'static str, String>,
}

impl PrivateState {
    /// Returns current refusals for the viewer warning display.
    pub fn warnings(&self) -> Vec<String> {
        self.warnings.values().cloned().collect()
    }

    /// Loads each private envelope and defaults unreadable versioned bodies.
    pub fn load(&mut self, directory: &Path) -> Result<StoreSnapshot> {
        let session = self.read(directory, SESSION)?;
        let registry = self.read(directory, GITHUB)?;
        let files = self.read::<Files>(directory, FILES)?.into_files();
        let ui = self.read::<Ui>(directory, UI)?;
        let local = self.read::<ThreadMeta>(directory, THREADS)?.into_local(ui);
        Ok(StoreSnapshot {
            session,
            registry,
            files,
            local,
        })
    }

    /// Saves changed healthy envelopes and reports rejected files.
    pub fn save(&mut self, directory: &Path, snapshot: &StoreSnapshot) -> Result<()> {
        let ui = Ui {
            collapsed_dirs: snapshot.local.collapsed_dirs.clone(),
        };
        let envelopes = [
            (FILES, encode(&Files::from_files(&snapshot.files))?),
            (GITHUB, encode(&snapshot.registry)?),
            (SESSION, encode(&snapshot.session)?),
            (THREADS, encode(&ThreadMeta::from_local(&snapshot.local))?),
            (UI, encode(&ui)?),
        ];
        let mut errors = Vec::new();
        for (stem, bytes) in envelopes {
            if self.bytes.get(stem) == Some(&bytes) {
                continue;
            }
            match write_envelope(directory, stem, &bytes) {
                Ok(()) => {
                    self.bytes.insert(stem, bytes);
                    self.warnings.remove(stem);
                }
                Err(error) => {
                    let message = format!("{error:#}");
                    self.warnings.insert(stem, message.clone());
                    errors.push(message);
                }
            }
        }
        if !errors.is_empty() {
            bail!("{}", errors.join("\n"));
        }
        Ok(())
    }

    fn read<T: Default + Serialize + DeserializeOwned>(
        &mut self,
        directory: &Path,
        stem: &'static str,
    ) -> Result<T> {
        let path = directory.join(format!("{stem}.json"));
        let Some(bytes) = read_bytes(&path)? else {
            self.bytes.remove(stem);
            self.warnings.remove(stem);
            return Ok(T::default());
        };
        let decoded = decode::<T>(&bytes);
        match decoded {
            Ok(body) => {
                self.bytes.insert(stem, encode(&body)?);
                self.warnings.remove(stem);
                Ok(body)
            }
            Err(error) => {
                let body = T::default();
                self.bytes.insert(stem, encode(&body)?);
                self.warnings.insert(
                    stem,
                    format!("refusing to write {}: {error:#}", path.display()),
                );
                Ok(body)
            }
        }
    }
}

fn encode<T: Serialize>(body: &T) -> Result<Vec<u8>> {
    let mut value = serde_json::to_value(body)?;
    value
        .as_object_mut()
        .context("private state must be an object")?
        .insert("version".into(), Value::from(1));
    let mut bytes = serde_json::to_vec_pretty(&value)?;
    bytes.push(b'\n');
    Ok(bytes)
}

fn decode<T: DeserializeOwned>(bytes: &[u8]) -> Result<T> {
    let value: Value =
        serde_json::from_slice(bytes).context("invalid JSON; repair or remove the file")?;
    let version = value.get("version").and_then(Value::as_u64);
    match version {
        Some(1) => Ok(serde_json::from_value(value)
            .context("invalid version 1 data; repair or remove the file")?),
        Some(version) if version > 1 => bail!("version {version} is newer; upgrade Ava Review"),
        _ => bail!("invalid version; repair or remove the file"),
    }
}

fn write_envelope(directory: &Path, stem: &str, bytes: &[u8]) -> Result<()> {
    let path = directory.join(format!("{stem}.json"));
    let _guard = acquire_protocol_lock(
        &directory.join(format!("{stem}.lock")),
        &LockTiming::default(),
    )?;
    if let Some(disk) = read_bytes(&path)? {
        if disk == bytes {
            return Ok(());
        }
        validate_existing(stem, &disk)
            .with_context(|| format!("refusing to write {}", path.display()))?;
    }
    write_private_atomic(&path, bytes)
}

fn validate_existing(stem: &str, bytes: &[u8]) -> Result<()> {
    match stem {
        FILES => decode::<Files>(bytes).map(drop),
        GITHUB => decode::<SyncRegistry>(bytes).map(drop),
        SESSION => decode::<SessionRecord>(bytes).map(drop),
        THREADS => decode::<ThreadMeta>(bytes).map(drop),
        UI => decode::<Ui>(bytes).map(drop),
        _ => bail!("unknown private envelope {stem}"),
    }
}

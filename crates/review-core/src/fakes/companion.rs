//! In-memory companion store for tests.

use crate::{
    contract::CompanionFixture,
    ports::{ArtifactProbe, CompanionPoll, CompanionStore, CompanionText, ProbeStatus},
};
use anyhow::{Result, anyhow, bail};
use review_protocol::companion::{CompanionKind, MAX_TEXT_BYTES};
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
};

#[derive(Debug, Clone, PartialEq, Eq)]
enum Entry {
    Bytes(Vec<u8>),
    Failure(String),
}
#[derive(Debug, Default)]
struct State {
    binding: Option<(PathBuf, String)>,
    entries: BTreeMap<(PathBuf, CompanionKind), Entry>,
    marks: BTreeMap<CompanionKind, Option<Entry>>,
}
/// A cloneable companion store whose clones share in-memory artifacts.
#[derive(Debug, Clone, Default)]
pub struct MemoryCompanionStore {
    state: Arc<Mutex<State>>,
}
impl MemoryCompanionStore {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().expect("companion store lock poisoned")
    }
    /// Writes bytes to the bound directory.
    pub fn put(&self, kind: CompanionKind, bytes: &[u8]) {
        let mut state = self.lock();
        let dir = state
            .binding
            .as_ref()
            .expect("companion store is unbound")
            .0
            .clone();
        state
            .entries
            .insert((dir, kind), Entry::Bytes(bytes.to_vec()));
    }
    /// Writes bytes to a specific directory, even when it is not bound.
    pub fn put_in(&self, review_dir: &Path, kind: CompanionKind, bytes: &[u8]) {
        self.lock().entries.insert(
            (review_dir.to_path_buf(), kind),
            Entry::Bytes(bytes.to_vec()),
        );
    }
    /// Removes an artifact from the bound directory.
    pub fn remove(&self, kind: CompanionKind) {
        let mut state = self.lock();
        let dir = state
            .binding
            .as_ref()
            .expect("companion store is unbound")
            .0
            .clone();
        state.entries.remove(&(dir, kind));
    }
    /// Makes an artifact unreadable in the bound directory.
    pub fn fail(&self, kind: CompanionKind, message: &str) {
        let mut state = self.lock();
        let dir = state
            .binding
            .as_ref()
            .expect("companion store is unbound")
            .0
            .clone();
        state
            .entries
            .insert((dir, kind), Entry::Failure(message.to_owned()));
    }
}
fn status(kind: CompanionKind, entry: Option<&Entry>) -> ProbeStatus {
    match entry {
        None => ProbeStatus::Missing,
        Some(Entry::Failure(message)) => ProbeStatus::Unreadable(message.clone()),
        Some(Entry::Bytes(bytes)) if kind.is_text() && bytes.len() as u64 > MAX_TEXT_BYTES => {
            ProbeStatus::TooLarge
        }
        Some(Entry::Bytes(bytes)) if kind.is_text() && std::str::from_utf8(bytes).is_err() => {
            ProbeStatus::Unreadable("not valid UTF-8".into())
        }
        Some(Entry::Bytes(_)) => ProbeStatus::Ready,
    }
}
impl CompanionStore for MemoryCompanionStore {
    fn bind_review_dir(&self, review_dir: &Path, pdf_name: &str) {
        let mut state = self.lock();
        let binding = (review_dir.to_path_buf(), pdf_name.to_owned());
        if state.binding.as_ref() != Some(&binding) {
            state.binding = Some(binding);
            state.marks.clear();
        }
    }
    fn review_dir(&self) -> Option<PathBuf> {
        self.lock()
            .binding
            .as_ref()
            .map(|binding| binding.0.clone())
    }
    fn poll(&self) -> CompanionPoll {
        let mut state = self.lock();
        let Some((dir, pdf_name)) = state.binding.clone() else {
            return CompanionPoll::default();
        };
        let mut poll = CompanionPoll::default();
        for kind in CompanionKind::ALL {
            let entry = state.entries.get(&(dir.clone(), kind)).cloned();
            let probe_status = status(kind, entry.as_ref());
            if state.marks.get(&kind) != Some(&entry) {
                poll.changed.push(kind);
                if kind == CompanionKind::GuideJson && probe_status == ProbeStatus::Ready {
                    if let Some(Entry::Bytes(bytes)) = &entry {
                        poll.guide_bytes = Some(bytes.clone());
                    }
                }
            }
            let size_bytes = match &entry {
                Some(Entry::Bytes(bytes)) => Some(bytes.len() as u64),
                _ => None,
            };
            poll.artifacts.insert(
                kind,
                ArtifactProbe {
                    path: dir.join(kind.relative_path(&pdf_name)),
                    status: probe_status,
                    size_bytes,
                    modified_at: None,
                },
            );
            state.marks.insert(kind, entry);
        }
        poll
    }
    fn read_text(&self, kind: CompanionKind) -> Result<CompanionText> {
        let state = self.lock();
        let (dir, pdf_name) = state
            .binding
            .as_ref()
            .ok_or_else(|| anyhow!("companion store is unbound"))?;
        let path = dir.join(kind.relative_path(pdf_name));
        if !kind.is_text() {
            bail!("{}: PDF is not text", path.display());
        }
        let entry = state.entries.get(&(dir.clone(), kind)).cloned();
        drop(state);
        match status(kind, entry.as_ref()) {
            ProbeStatus::Missing => bail!("{}: missing", path.display()),
            ProbeStatus::TooLarge => bail!("{}: exceeds 1 MiB", path.display()),
            ProbeStatus::Unreadable(message) => bail!("{}: {message}", path.display()),
            ProbeStatus::Ready => {
                let Some(Entry::Bytes(bytes)) = entry else {
                    unreachable!()
                };
                Ok(CompanionText {
                    path,
                    text: String::from_utf8(bytes)?,
                    modified_at: None,
                })
            }
        }
    }
}
impl CompanionFixture for MemoryCompanionStore {
    fn put(&self, kind: CompanionKind, bytes: &[u8]) {
        Self::put(self, kind, bytes);
    }
    fn remove(&self, kind: CompanionKind) {
        Self::remove(self, kind);
    }
}
#[test]
fn the_memory_store_passes_the_companion_contract() {
    let store = MemoryCompanionStore::default();
    crate::contract::check_companion_store(
        &store,
        &store,
        Path::new("/state/review"),
        "feature-x--dot-walkthrough.pdf",
    );
}

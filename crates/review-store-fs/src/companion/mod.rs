//! Read-only companion artifact store for a pinned review identity.

mod probe;

use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::{Mutex, MutexGuard},
};

use anyhow::{Context, Result};
use review_core::ports::{CompanionPoll, CompanionStore, CompanionText};
use review_protocol::companion::CompanionKind;

use probe::{Mark, Observation, observe, retry_mark};

/// Filesystem observations of the current review's exact companion paths.
#[derive(Debug, Default)]
pub struct FsCompanionStore {
    state: Mutex<Option<Binding>>,
}

#[derive(Debug)]
struct Binding {
    directory: PathBuf,
    pdf_name: String,
    marks: BTreeMap<CompanionKind, Mark>,
}

impl FsCompanionStore {
    /// Creates a store with no review directory until the first bind.
    #[must_use]
    pub fn new_unbound() -> Self {
        Self::default()
    }

    fn state(&self) -> MutexGuard<'_, Option<Binding>> {
        self.state
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }
}

impl CompanionStore for FsCompanionStore {
    fn bind_review_dir(&self, review_dir: &Path, pdf_name: &str) {
        let mut state = self.state();
        if state
            .as_ref()
            .is_some_and(|binding| binding.directory == review_dir && binding.pdf_name == pdf_name)
        {
            return;
        }
        *state = Some(Binding {
            directory: review_dir.to_path_buf(),
            pdf_name: pdf_name.to_owned(),
            marks: BTreeMap::new(),
        });
    }

    fn review_dir(&self) -> Option<PathBuf> {
        self.state()
            .as_ref()
            .map(|binding| binding.directory.clone())
    }

    fn poll(&self) -> CompanionPoll {
        self.state()
            .as_mut()
            .map_or_else(CompanionPoll::default, Binding::poll)
    }

    fn read_text(&self, kind: CompanionKind) -> Result<CompanionText> {
        let path = self
            .state()
            .as_ref()
            .context("no pinned review directory")?
            .path_for(kind);
        probe::read_text(&path, kind)
    }
}

impl Binding {
    fn path_for(&self, kind: CompanionKind) -> PathBuf {
        self.directory.join(kind.relative_path(&self.pdf_name))
    }

    fn poll(&mut self) -> CompanionPoll {
        let mut result = CompanionPoll::default();
        for kind in CompanionKind::ALL {
            self.poll_kind(kind, &mut result);
        }
        result.artifacts = self
            .marks
            .iter()
            .map(|(&kind, mark)| (kind, mark.artifact.clone()))
            .collect();
        result
    }

    fn poll_kind(&mut self, kind: CompanionKind, result: &mut CompanionPoll) {
        let path = self.path_for(kind);
        let previous = self.marks.get(&kind);
        let (mark, text) = match observe(&path, kind, previous) {
            Ok(Some(Observation { mark, text })) => (mark, text),
            Err(_) if previous.is_none() => (retry_mark(&path), None),
            Err(_) | Ok(None) => return,
        };
        if previous.is_none_or(|previous| mark.changed_from(previous, kind)) {
            result.changed.push(kind);
            if kind == CompanionKind::GuideJson {
                result.guide_bytes = text.map(String::into_bytes);
            }
        }
        self.marks.insert(kind, mark);
    }
}

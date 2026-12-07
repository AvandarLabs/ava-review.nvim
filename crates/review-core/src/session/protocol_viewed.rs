//! Shared viewed marks and reconciliation with the forge.

use anyhow::{Context, Result};
use review_model::{ChangedFile, Event, ProtocolWarning, SessionView, ViewedState};
use review_protocol::{
    content_hash::ContentHash,
    delta::viewed::{AppliedViewed, ViewedCas, ViewedDelta},
    documents::viewed::{ViewedDocument, ViewedEntry, ViewedSource, ViewedStateValue},
    timestamp::format_unix_seconds_to_rfc3339,
};

use super::ReviewSession;
use crate::{
    ports::{DiskHash, FileRead},
    viewed::drop_stale_marks,
};

impl ReviewSession {
    pub(super) fn load_protocol_viewed(&mut self) {
        let Some(protocol) = self.ports.protocol.as_ref() else {
            return;
        };
        self.protocol.viewed = ViewedDocument::default();
        let result = protocol.canonical.load_viewed();
        self.accept_protocol_viewed(result);
    }

    pub(super) fn accept_protocol_viewed(
        &mut self,
        result: Result<FileRead<ViewedDocument>>,
    ) -> bool {
        let message = match result {
            Ok(FileRead::Document(document)) => {
                let changed = document != self.protocol.viewed;
                self.protocol.viewed = document;
                self.protocol.viewed_warning = None;
                return changed;
            }
            Ok(FileRead::Corrupt(message)) => {
                format!("Repair viewed.json to resume writing: {message}")
            }
            Ok(FileRead::Newer(version)) => {
                format!("Upgrade ava-review to use viewed.json version {version}")
            }
            Err(error) => format!("Cannot read viewed.json: {error:#}"),
        };
        self.protocol.viewed_warning = Some(message);
        false
    }

    pub(super) fn viewed_state(&self, file: &ChangedFile) -> ViewedState {
        self.protocol.viewed.files.get(&file.path).map_or_else(
            || {
                if self.ports.protocol.is_some() {
                    ViewedState::Unviewed
                } else {
                    file.viewed
                }
            },
            |entry| ViewedState::from_protocol(entry.state),
        )
    }

    pub(super) fn set_protocol_viewed(
        &mut self,
        linked: &[String],
        local: &[String],
        is_viewed: bool,
    ) -> Result<SessionView> {
        let entries = self.local_viewed_entries(linked.iter().chain(local), is_viewed);
        self.apply_protocol_viewed(&ViewedDelta::Set(entries))?;
        for path in linked {
            self.saved.registry.viewed_holds.remove(path);
            self.saved
                .registry
                .queued_viewed
                .insert(path.clone(), is_viewed);
        }
        self.ports.store.save(&self.saved)?;
        let (_, auth_message) = self.send_queued();
        let view = self.save_and_announce_viewed()?;
        if let Some(message) = auth_message {
            self.publish(&Event::SyncFailed {
                message,
                auth_required: true,
                is_background: false,
            });
        }
        Ok(view)
    }

    fn local_viewed_entries<'a>(
        &mut self,
        paths: impl Iterator<Item = &'a String>,
        is_viewed: bool,
    ) -> Vec<(String, ViewedEntry)> {
        let updated_at = self.viewed_timestamp();
        let state = if is_viewed {
            ViewedStateValue::Viewed
        } else {
            ViewedStateValue::Unviewed
        };
        paths
            .map(|path| {
                let content_hash = is_viewed.then(|| self.hash_viewed_path(path)).flatten();
                (
                    path.clone(),
                    ViewedEntry {
                        state,
                        content_hash,
                        updated_at: updated_at.clone(),
                        source: ViewedSource::Local,
                    },
                )
            })
            .collect()
    }

    pub(super) fn reconcile_protocol_viewed(&mut self, incoming: &[ChangedFile]) {
        if self.ensure_protocol_writable().is_err()
            || self.protocol.viewed_warning.is_some()
            || self.saved.registry.queue_transfer.is_some()
        {
            return;
        }
        let result = self
            .refresh_viewed_hashes()
            .and_then(|_| self.apply_github_viewed(incoming));
        if let Err(error) = result {
            self.accept_protocol_viewed(Err(error));
        }
    }

    pub(super) fn refresh_viewed_hashes(&mut self) -> Result<bool> {
        let paths = self
            .protocol
            .viewed
            .files
            .iter()
            .filter(|(_, entry)| {
                entry.state == ViewedStateValue::Viewed && entry.content_hash.is_some()
            })
            .map(|(path, _)| path.to_owned())
            .collect::<Vec<_>>();
        self.dismiss_protocol_viewed(&paths)
    }

    fn apply_github_viewed(&mut self, incoming: &[ChangedFile]) -> Result<()> {
        drop_stale_marks(&mut self.saved.registry.queued_viewed, incoming);
        let changes = incoming
            .iter()
            .filter_map(|file| self.github_viewed_change(file))
            .collect::<Vec<_>>();
        if !changes.is_empty() {
            self.apply_protocol_viewed(&ViewedDelta::CompareAndSet(changes))?;
        }
        Ok(())
    }

    fn github_viewed_change(&mut self, file: &ChangedFile) -> Option<ViewedCas> {
        let path = &file.path;
        let expected = self.protocol.viewed.files.get(path).cloned();
        let is_local_dismissal = expected.as_ref().is_some_and(|entry| {
            entry.state == ViewedStateValue::Dismissed && entry.source == ViewedSource::Local
        });
        if self.keep_local_viewed(file, expected.as_ref(), is_local_dismissal) {
            return None;
        }
        let state = file.viewed.to_protocol();
        if expected
            .as_ref()
            .map_or(ViewedStateValue::Unviewed, |entry| entry.state)
            == state
            && !is_local_dismissal
        {
            return None;
        }
        let content_hash = match state {
            ViewedStateValue::Viewed => self.hash_viewed_path(path),
            ViewedStateValue::Unviewed => None,
            ViewedStateValue::Dismissed => expected
                .as_ref()
                .and_then(|entry| entry.content_hash.clone()),
        };
        let entry = ViewedEntry {
            state,
            content_hash,
            updated_at: self.viewed_timestamp(),
            source: ViewedSource::Github,
        };
        Some(ViewedCas {
            path: path.clone(),
            expected,
            entry,
        })
    }

    fn keep_local_viewed(
        &mut self,
        file: &ChangedFile,
        expected: Option<&ViewedEntry>,
        is_local_dismissal: bool,
    ) -> bool {
        let path = &file.path;
        if self.saved.registry.queued_viewed.contains_key(path) {
            return true;
        }
        if file.viewed == ViewedState::Viewed
            && (self.saved.registry.viewed_holds.contains(path) || is_local_dismissal)
        {
            self.saved.registry.viewed_holds.insert(path.clone());
            return true;
        }
        self.saved.registry.viewed_holds.remove(path);
        if let Some(entry) = expected
            && entry.state == ViewedStateValue::Viewed
            && entry.source == ViewedSource::Local
            && entry.content_hash.is_some()
            && file.viewed != ViewedState::Viewed
            && self.hash_viewed_path(path) == entry.content_hash
        {
            self.saved.registry.queued_viewed.insert(path.clone(), true);
            return true;
        }
        false
    }

    pub(super) fn dismiss_protocol_viewed(&mut self, paths: &[String]) -> Result<bool> {
        if self.protocol.viewed_warning.is_some() {
            return Ok(false);
        }
        let changes = paths
            .iter()
            .filter_map(|path| self.dismiss_viewed_change(path))
            .collect::<Vec<_>>();
        if changes.is_empty() {
            return Ok(false);
        }
        let result = self.apply_protocol_viewed(&ViewedDelta::CompareAndSet(changes.clone()))?;
        let dismissed_paths = changes
            .into_iter()
            .map(|change| change.path)
            .filter(|path| !result.skipped_paths.contains(path))
            .collect::<Vec<_>>();
        for path in &dismissed_paths {
            if self.is_linked()
                && self.saved.registry.queue_transfer.is_none()
                && self.saved.files.iter().any(|file| file.path == *path)
            {
                self.saved.registry.viewed_holds.insert(path.clone());
                self.saved.registry.queued_viewed.remove(path);
            }
        }
        self.saved.local.collapsed_dirs = crate::collapsed::create_collapsed_dirs_after_dismiss(
            &self.saved.local.collapsed_dirs,
            &dismissed_paths,
        );
        if !dismissed_paths.is_empty() {
            self.ports.store.save(&self.saved)?;
        }
        Ok(!dismissed_paths.is_empty())
    }

    fn dismiss_viewed_change(&mut self, path: &str) -> Option<ViewedCas> {
        let current_entry = self.protocol.viewed.files.get(path)?.clone();
        if current_entry.state != ViewedStateValue::Viewed
            || current_entry.content_hash.is_none()
            || self.hash_viewed_path(path)? == *current_entry.content_hash.as_ref()?
        {
            return None;
        }
        let entry = ViewedEntry {
            state: ViewedStateValue::Dismissed,
            source: ViewedSource::Local,
            updated_at: self.viewed_timestamp(),
            ..current_entry.clone()
        };
        Some(ViewedCas {
            path: path.into(),
            expected: Some(current_entry),
            entry,
        })
    }

    pub(super) fn apply_protocol_viewed(&mut self, delta: &ViewedDelta) -> Result<AppliedViewed> {
        let result = self
            .ports
            .protocol
            .as_ref()
            .context("missing protocol store")?
            .canonical
            .apply_viewed_delta(delta);
        let result = match result {
            Ok(result) => result,
            Err(error) => {
                self.accept_protocol_viewed(Err(anyhow::anyhow!("{error:#}")));
                return Err(error);
            }
        };
        if result.before != self.protocol.viewed {
            let previous = std::mem::replace(&mut self.protocol.viewed, result.before.clone());
            self.reconcile_external_viewed(&previous);
        }
        self.accept_protocol_viewed(Ok(FileRead::Document(result.document.clone())));
        Ok(result)
    }

    fn hash_viewed_path(&mut self, path: &str) -> Option<ContentHash> {
        let message = match self.ports.workspace.disk_content_hash(path) {
            Ok(DiskHash::Hash(hash)) => return Some(hash),
            Ok(DiskHash::Unhashable(message)) => message,
            Err(error) => format!("{error:#}"),
        };
        let warning = ProtocolWarning {
            file: Some(path.to_owned()),
            message: format!("Cannot hash {path} for viewed.json: {message}"),
        };
        if !self.protocol.warnings.contains(&warning) {
            self.protocol.warnings.push(warning);
        }
        None
    }

    fn viewed_timestamp(&self) -> String {
        format_unix_seconds_to_rfc3339(self.ports.clock.now())
    }
}

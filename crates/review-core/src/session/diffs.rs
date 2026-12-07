//! The two sides of every diff: the base from git, the current file from disk.

use std::collections::{HashMap, HashSet};

use anyhow::{Error, Result, anyhow, bail};
use review_diff::{
    FileText, StreamInput, create_file_diff_view_with_threads, create_stream_view_from_inputs,
};
use review_model::{FileDiffView, StreamView, ViewMode};
use review_protocol::addressing::ScopeKind;

use super::ReviewSession;

/// The most bytes one side of a diff may hold. A bigger file, such as a
/// generated bundle or a file stored with Git LFS, is reported as too large
/// to show instead of diffed, so it is never kept in memory or line diffed.
pub const MAX_DIFF_BYTES: usize = 4 * 1024 * 1024;

/// The base side of the diffs, kept while the pull request's base commit and
/// checked-out `HEAD` stay the same: its merge base, the renames since it, and
/// the base texts read so far.
#[derive(Debug, Default)]
pub(super) struct BaseCache {
    base_sha: String,
    head_sha: String,
    pub(super) merge_base: String,
    /// New path to old path, for files renamed since the merge base.
    pub(super) renamed_from: HashMap<String, String>,
    texts: HashMap<String, FileText>,
    /// Paths whose base is over [`MAX_DIFF_BYTES`], remembered so the blob
    /// is not read again.
    too_large: HashSet<String>,
}

impl ReviewSession {
    /// One changed file's diff, for a frontend that draws it on the file
    /// itself or beside its base.
    pub fn file_diff(&mut self, path: &str) -> Result<FileDiffView> {
        let (base, current) = self.file_texts(path)?;
        let mut diff = create_file_diff_view_with_threads(path, &base, &current, &self.threads);
        if self.is_staged_scope() {
            diff.is_index_side = true;
            diff.current_text = current.as_text().map(str::to_owned);
        }
        Ok(diff)
    }

    /// Every changed file's hunks, in the forge's order, laid out for
    /// `mode`. A file that cannot be read gets a note rather than failing
    /// the whole stream.
    pub fn stream(&mut self, mode: ViewMode) -> Result<StreamView> {
        self.stream_with_progress(mode, |_, _, _| {})
    }

    /// Every changed file's hunks, in the forge's order, laid out for
    /// `mode`, invoking `on_progress(completed, total, path)` before reading
    /// files (when non-empty) and after each file completes. A file that
    /// cannot be read gets a note rather than failing the whole stream.
    pub fn stream_with_progress<F>(
        &mut self,
        mode: ViewMode,
        mut on_progress: F,
    ) -> Result<StreamView>
    where
        F: FnMut(usize, usize, &str),
    {
        self.prepare_base()?;
        let files: Vec<review_model::ChangedFile> = self
            .effective_files()
            .into_iter()
            .map(|(file, _)| file)
            .collect();
        let total = files.len();
        if total > 0 {
            on_progress(0, total, "");
        }
        let mut inputs = Vec::with_capacity(total);
        for (index, file) in files.into_iter().enumerate() {
            let path = file.path.clone();
            let content = self
                .file_texts_after_prepare(&path)
                .map_err(|error| format!("{error:#}"));
            let threads = self
                .threads
                .iter()
                .filter(|thread| thread.anchor.file.as_deref() == Some(path.as_str()))
                .cloned()
                .collect();
            inputs.push(StreamInput {
                file,
                content,
                threads,
            });
            on_progress(index + 1, total, &path);
        }
        Ok(create_stream_view_from_inputs(&inputs, mode))
    }

    /// The base and current text of `path`, which must be a file the pull
    /// request or local worktree changes.
    pub(super) fn file_texts(&mut self, path: &str) -> Result<(FileText, FileText)> {
        if !self.has_effective_file(path) {
            bail!("{path} is not a file this pull request changes");
        }
        self.prepare_base()?;
        self.file_texts_after_prepare(path)
    }

    /// Refreshes cached rename mappings and clears cached base texts when
    /// worktree files move on disk.
    pub(super) fn invalidate_base_renames(&mut self) {
        if self.base_cache.merge_base.is_empty()
            || matches!(self.scope_kind(), ScopeKind::Staged | ScopeKind::Working)
        {
            return;
        }
        if let Ok(renames) = self.ports.workspace.renames(&self.base_cache.merge_base) {
            self.base_cache.renamed_from =
                renames.into_iter().map(|(old, new)| (new, old)).collect();
            self.base_cache.texts.clear();
            self.base_cache.too_large.clear();
        }
    }

    fn file_texts_after_prepare(&mut self, path: &str) -> Result<(FileText, FileText)> {
        let base = self.base_text_after_prepare(path)?;
        let bytes = self.comparison_current_bytes(path)?;
        if is_too_large(bytes.as_deref()) {
            return Err(create_too_large_error(path));
        }
        Ok((base, FileText::from_bytes(bytes)))
    }

    pub(super) fn scope_kind(&self) -> ScopeKind {
        self.review_identity()
            .map_or(ScopeKind::BaseRef, |identity| identity.scope_kind)
    }

    pub(super) fn is_staged_scope(&self) -> bool {
        self.scope_kind() == ScopeKind::Staged
    }

    pub(super) fn comparison_current_bytes(&self, path: &str) -> Result<Option<Vec<u8>>> {
        if self.is_staged_scope() {
            self.ports.workspace.file_in_index(path)
        } else {
            self.ports.workspace.file_on_disk(path)
        }
    }

    pub(super) fn comparison_file_paths(&self) -> Result<Vec<String>> {
        match self.scope_kind() {
            ScopeKind::BaseRef => self
                .ports
                .workspace
                .list_changed_files_since(&self.base_cache.merge_base),
            scope => self.ports.workspace.list_changed_files_in_scope(scope),
        }
    }

    /// `path` at the merge base, under its old name when it was renamed.
    pub(super) fn base_text_after_prepare(&mut self, path: &str) -> Result<FileText> {
        if self.scope_kind() == ScopeKind::Working {
            let bytes = self.ports.workspace.file_in_index(path)?;
            if is_too_large(bytes.as_deref()) {
                return Err(create_too_large_error(path));
            }
            return Ok(FileText::from_bytes(bytes));
        }
        if let Some(text) = self.base_cache.texts.get(path) {
            return Ok(text.clone());
        }
        if self.base_cache.too_large.contains(path) {
            return Err(create_too_large_error(path));
        }
        let old_path = self
            .base_cache
            .renamed_from
            .get(path)
            .map_or(path, String::as_str);
        let bytes = self
            .ports
            .workspace
            .file_at(&self.base_cache.merge_base, old_path)?;
        if is_too_large(bytes.as_deref()) {
            self.base_cache.too_large.insert(path.to_owned());
            return Err(create_too_large_error(path));
        }
        let text = FileText::from_bytes(bytes);
        self.base_cache.texts.insert(path.to_owned(), text.clone());
        Ok(text)
    }

    /// Finds the merge base for the pull request's base commit and current
    /// `HEAD`, unless both still match the cache, and starts a fresh cache
    /// when either commit moves.
    pub(super) fn prepare_base(&mut self) -> Result<()> {
        let head_sha = self.ports.workspace.head_commit()?;
        let scoped_to_head = self.scope_kind() != ScopeKind::BaseRef;
        let base_sha = if scoped_to_head {
            head_sha.clone()
        } else {
            self.active_base_sha()?
        };
        if !self.base_cache.merge_base.is_empty()
            && self.base_cache.base_sha == base_sha
            && self.base_cache.head_sha == head_sha
        {
            return Ok(());
        }
        let merge_base = if scoped_to_head {
            head_sha.clone()
        } else {
            self.ports.workspace.merge_base(&base_sha)?
        };
        let renamed_from = if matches!(self.scope_kind(), ScopeKind::Staged | ScopeKind::Working) {
            HashMap::new()
        } else {
            self.ports
                .workspace
                .renames(&merge_base)?
                .into_iter()
                .map(|(old, new)| (new, old))
                .collect()
        };
        self.base_cache = BaseCache {
            base_sha,
            head_sha,
            merge_base,
            renamed_from,
            texts: HashMap::new(),
            too_large: HashSet::new(),
        };
        self.local_file_counts.clear();
        Ok(())
    }
}

/// Whether one side's bytes are over [`MAX_DIFF_BYTES`].
fn is_too_large(bytes: Option<&[u8]>) -> bool {
    bytes.is_some_and(|bytes| bytes.len() > MAX_DIFF_BYTES)
}

/// The error for a file with a side over [`MAX_DIFF_BYTES`], which the
/// stream shows as the file's note.
fn create_too_large_error(path: &str) -> Error {
    anyhow!(
        "{path} is too large to show (over {} MiB)",
        MAX_DIFF_BYTES / (1024 * 1024)
    )
}

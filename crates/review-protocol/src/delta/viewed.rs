//! Mutations on the freshest locked viewed document.

use anyhow::Result;

use crate::{
    codec::encode_viewed_document,
    documents::viewed::{ViewedDocument, ViewedEntry},
};

/// One atomic edit to viewed state.
#[derive(Debug, Clone)]
pub enum ViewedDelta {
    /// Set the provided entries in the given order.
    Set(Vec<(String, ViewedEntry)>),
    /// Apply changes conditional on the original record.
    CompareAndSet(Vec<ViewedCas>),
    /// Move path entries after a rename.
    RenameKeys(Vec<(String, String)>),
    /// Move path entries while preserving existing destination marks.
    RenameUncontestedKeys(Vec<(String, String)>),
    /// Import previously absent mark records.
    InsertMissing(Vec<(String, ViewedEntry)>),
}

/// Apply a mark only when storage still contains the expected value.
#[derive(Debug, Clone)]
pub struct ViewedCas {
    /// Repo-relative path.
    pub path: String,
    /// Entry observed before the new mark was computed.
    pub expected: Option<ViewedEntry>,
    /// Proposed new entry.
    pub entry: ViewedEntry,
}

/// Validated result of one viewed operation.
#[derive(Debug)]
pub struct AppliedViewed {
    /// Latest document immediately before this locked edit.
    pub before: ViewedDocument,
    /// Latest document after the edit.
    pub document: ViewedDocument,
    /// Paths whose original value no longer matched.
    pub skipped_paths: Vec<String>,
}

/// Apply a viewed delta and validate the resulting document.
pub fn apply_viewed_delta(document: ViewedDocument, delta: &ViewedDelta) -> Result<AppliedViewed> {
    let mut result = AppliedViewed {
        before: document.clone(),
        document,
        skipped_paths: Vec::new(),
    };
    match delta {
        ViewedDelta::Set(entries) | ViewedDelta::InsertMissing(entries) => {
            let only_missing = matches!(delta, ViewedDelta::InsertMissing(_));
            for (path, entry) in entries {
                if !only_missing || result.document.files.get(path).is_none() {
                    result.document.files.insert(path.clone(), entry.clone());
                }
            }
        }
        ViewedDelta::CompareAndSet(entries) => {
            for change in entries {
                if result.document.files.get(&change.path) == change.expected.as_ref() {
                    result
                        .document
                        .files
                        .insert(change.path.clone(), change.entry.clone());
                } else {
                    result.skipped_paths.push(change.path.clone());
                }
            }
        }
        ViewedDelta::RenameKeys(renames) | ViewedDelta::RenameUncontestedKeys(renames) => {
            let preserve_existing = matches!(delta, ViewedDelta::RenameUncontestedKeys(_));
            for (from, to) in renames {
                if !preserve_existing || result.document.files.get(to).is_none() {
                    result.document.files.rename(from, to);
                }
            }
        }
    }
    encode_viewed_document(&result.document)?;
    Ok(result)
}

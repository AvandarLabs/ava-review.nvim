//! Preserve viewed key order across a read-modify-write.

use std::fmt;

use serde::{
    Deserialize, Deserializer, Serialize, Serializer,
    de::{MapAccess, Visitor},
    ser::SerializeMap,
};

use super::viewed::ViewedEntry;

/// Path-keyed entries in the order read from the document.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ViewedFiles(Vec<(String, ViewedEntry)>);

impl ViewedFiles {
    /// Look up a path.
    #[must_use]
    pub fn get(&self, path: &str) -> Option<&ViewedEntry> {
        self.0
            .iter()
            .find(|(key, _)| key == path)
            .map(|(_, entry)| entry)
    }

    /// Replace a path's entry in place, or append a new path.
    pub fn insert(&mut self, path: String, entry: ViewedEntry) {
        if let Some((_, current)) = self.0.iter_mut().find(|(key, _)| *key == path) {
            *current = entry;
        } else {
            self.0.push((path, entry));
        }
    }

    /// Remove one path and keep the order of the others.
    pub fn remove(&mut self, path: &str) -> Option<ViewedEntry> {
        let index = self.0.iter().position(|(key, _)| key == path)?;
        Some(self.0.remove(index).1)
    }

    pub(crate) fn rename(&mut self, from: &str, to: &str) {
        if from == to || self.get(from).is_none() {
            return;
        }
        self.0.retain(|(key, _)| key != to);
        if let Some((key, _)) = self.0.iter_mut().find(|(key, _)| key == from) {
            to.clone_into(key);
        }
    }

    /// Iterate over paths and entries in disk key order.
    pub fn iter(&self) -> impl Iterator<Item = (&str, &ViewedEntry)> {
        self.0.iter().map(|(path, entry)| (path.as_str(), entry))
    }

    /// Number of file records.
    #[must_use]
    pub fn len(&self) -> usize {
        self.0.len()
    }

    /// Whether there are no file records.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

impl Serialize for ViewedFiles {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut map = serializer.serialize_map(Some(self.len()))?;
        for (path, entry) in self.iter() {
            map.serialize_entry(path, entry)?;
        }
        map.end()
    }
}

impl<'de> Deserialize<'de> for ViewedFiles {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        deserializer.deserialize_map(ViewedFilesVisitor)
    }
}

struct ViewedFilesVisitor;

impl<'de> Visitor<'de> for ViewedFilesVisitor {
    type Value = ViewedFiles;

    fn expecting(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("a map of viewed entries")
    }

    fn visit_map<M: MapAccess<'de>>(self, mut map: M) -> Result<Self::Value, M::Error> {
        let mut files = ViewedFiles::default();
        while let Some((path, entry)) = map.next_entry()? {
            files.insert(path, entry);
        }
        Ok(files)
    }
}

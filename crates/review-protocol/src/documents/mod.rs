//! Canonical M1 JSON documents.

pub mod guide;
pub mod threads;
pub mod viewed;
mod viewed_order;

/// On-disk format version supported by this implementation.
pub const VERSION: u64 = 1;

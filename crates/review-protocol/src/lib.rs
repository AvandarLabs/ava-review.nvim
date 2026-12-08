//! The review protocol (Milestone 1) as pure Rust: deterministic review
//! directory addressing, the v1 `threads.json` / `viewed.json` / `guide.json`
//! documents and their validators, and the typed deltas every writer applies
//! under the protocol locks. No filesystem, Git, process, or clock access.
//! See docs/architecture.md and docs/decisions.md.

pub mod addressing;
pub mod codec;
pub mod companion;
pub mod content_hash;
pub mod delta;
pub mod documents;
pub mod identity;
pub mod ids;
pub mod paths;
pub mod severity_tag;
pub mod timestamp;
pub mod validate;

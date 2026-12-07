//! IDs for newly created local threads and messages.

/// Prefix for a newly created canonical thread.
pub const THREAD_ID_PREFIX: &str = "thr";
/// Prefix for a newly created canonical message.
pub const MESSAGE_ID_PREFIX: &str = "msg";

/// Supplies the fresh twelve-digit hex suffixes used by the canonical store.
pub trait IdSupplier {
    /// Returns a new suffix or reports a failure to obtain randomness.
    fn next_hex12(&mut self) -> anyhow::Result<String>;
}

/// Combine a protocol ID prefix and a twelve-digit hexadecimal suffix.
#[must_use]
pub fn build_protocol_id(prefix: &str, hex12: &str) -> String {
    format!("{prefix}-{hex12}")
}

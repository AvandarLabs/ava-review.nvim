//! Random suffixes shared by atomic writes and canonical IDs.

use std::{fs::File, io::Read};

use anyhow::{Context, Result};
use review_protocol::ids::IdSupplier;

/// Read six random bytes and render them as twelve lowercase hex digits.
pub fn read_random_hex12() -> Result<String> {
    let mut bytes = [0; 6];
    File::open("/dev/urandom")
        .and_then(|mut file| file.read_exact(&mut bytes))
        .context("reading /dev/urandom")?;
    let alphabet = b"0123456789abcdef";
    Ok(bytes
        .iter()
        .flat_map(|byte| {
            [
                char::from(alphabet[usize::from(*byte >> 4)]),
                char::from(alphabet[usize::from(*byte & 15)]),
            ]
        })
        .collect())
}

/// OS-backed source of random canonical ID suffixes.
pub struct UrandomIds;

impl IdSupplier for UrandomIds {
    fn next_hex12(&mut self) -> Result<String> {
        read_random_hex12()
    }
}

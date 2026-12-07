//! Wire format for viewed content fingerprints.

use serde::{Deserialize, Deserializer, Serialize, Serializer, de};

/// `viewed.json` `contentHash`: `"deleted"` or `"sha256:<64 lowercase hex>"`
/// (`null` is `Option::None` at the use site).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ContentHash {
    /// The path does not exist following symlinks.
    Deleted,
    /// SHA-256 of the raw bytes or of the symlink target text, 64 lowercase hex.
    Sha256(String),
}

impl ContentHash {
    /// Build a SHA-256 digest from exactly 64 lowercase hexadecimal digits.
    #[must_use]
    pub fn from_sha256_hex(hex: &str) -> Option<Self> {
        is_lower_hex(hex, 64).then(|| Self::Sha256(hex.to_owned()))
    }
}

pub(crate) fn is_lower_hex(text: &str, length: usize) -> bool {
    text.len() == length
        && text
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

impl Serialize for ContentHash {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self {
            Self::Deleted => serializer.serialize_str("deleted"),
            Self::Sha256(hex) => serializer.collect_str(&format_args!("sha256:{hex}")),
        }
    }
}

impl<'de> Deserialize<'de> for ContentHash {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let text = String::deserialize(deserializer)?;
        if text == "deleted" {
            return Ok(Self::Deleted);
        }
        text.strip_prefix("sha256:")
            .and_then(Self::from_sha256_hex)
            .ok_or_else(|| de::Error::custom("contentHash must be 'deleted' or 'sha256:<64-hex>'"))
    }
}

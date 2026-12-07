//! The shared local threads document.

use serde::{Deserialize, Serialize};

/// Review finding severity.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Severity {
    /// Immediate, severe impact.
    Critical,
    /// Significant impact.
    High,
    /// Moderate impact.
    Medium,
    /// Limited impact.
    Low,
    /// Small polish item.
    Nit,
}

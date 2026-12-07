//! Pre-protocol state discovery and migration.

mod import;
mod sweep;

use std::{collections::BTreeSet, path::PathBuf};

use review_core::ports::ReviewDirRequest;

pub use sweep::{pid_is_alive, sweep};

/// Pre-protocol bucket addresses to search for a review.
#[derive(Debug, Clone, Default)]
pub struct LegacyLocator {
    /// Buckets computed using the old checkout and remote naming rules.
    pub buckets: BTreeSet<PathBuf>,
    /// Old local session directory name for the checkout.
    pub local_name: Option<String>,
}

impl LegacyLocator {
    /// Sweep old buckets and import the first matching archive per bucket.
    #[must_use]
    pub fn prepare(&self, request: &ReviewDirRequest<'_>, now: &str) -> Vec<String> {
        let mut buckets = self.buckets.clone();
        buckets.insert(request.identity.repo_bucket());
        if let Some(pr) = request.pr {
            buckets.insert(request.identity.state_root.join(&pr.owner).join(&pr.repo));
            buckets.insert(
                request
                    .identity
                    .state_root
                    .join(pr.owner.to_ascii_lowercase())
                    .join(pr.repo.to_ascii_lowercase()),
            );
        }
        let archive_name = request
            .pr
            .map(|pr| format!("pr-{}", pr.number))
            .or_else(|| self.local_name.clone());
        let mut warnings = Vec::new();
        for bucket in buckets {
            match sweep::sweep(&bucket) {
                Ok(items) => warnings.extend(items),
                Err(error) => warnings.push(format!("{error:#}")),
            }
            if let Some(name) = &archive_name
                && request
                    .pr
                    .is_none_or(|pr| is_pr_bucket(request, &bucket, pr))
            {
                match import::import(
                    &sweep::archive_path(&bucket, name),
                    request.identity,
                    request.pr,
                    now,
                ) {
                    Ok(items) => warnings.extend(items),
                    Err(error) => warnings.push(format!("{error:#}")),
                }
            }
        }
        warnings
    }
}

fn is_pr_bucket(
    request: &ReviewDirRequest<'_>,
    bucket: &std::path::Path,
    pr: &review_core::ports::PrIndexEntry,
) -> bool {
    bucket
        .strip_prefix(&request.identity.state_root)
        .ok()
        .and_then(std::path::Path::to_str)
        .is_some_and(|value| value.eq_ignore_ascii_case(&format!("{}/{}", pr.owner, pr.repo)))
}

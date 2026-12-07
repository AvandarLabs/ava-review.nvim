use anyhow::{Context, Result};

use super::target::{CliTarget, resolve_directory};

/// Print the canonical review directory for this comparison or indexed PR.
pub fn run(pr: Option<u64>, repo: Option<&str>, comparison: Option<&str>) -> Result<()> {
    let target = match (pr, comparison) {
        (Some(number), _) => CliTarget::PrIndex {
            number,
            repo: repo.map(str::to_owned),
        },
        (None, Some(comparison)) => CliTarget::Comparison(comparison.into()),
        (None, None) => CliTarget::DefaultComparison,
    };
    let cwd = std::env::current_dir().context("reading the current directory")?;
    println!("{}", resolve_directory(&target, &cwd)?.display());
    Ok(())
}

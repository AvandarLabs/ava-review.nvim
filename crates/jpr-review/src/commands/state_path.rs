use anyhow::Result;

/// Runs `jpr-review state-path` for pull request `number` of `repo` (owner/name).
pub fn run(number: u64, repo: &str) -> Result<()> {
    let (owner, name) = super::parse_repo(repo)?;
    println!(
        "{}",
        super::state_directory(&owner, &name, number)?.display()
    );
    Ok(())
}

/// Runs `jpr-review state-path --local` for the current worktree and branch.
pub fn run_local(repo: Option<&str>) -> Result<()> {
    let state_directory = super::current_worktree_local_state_directory(repo)?;
    println!("{}", state_directory.display());
    Ok(())
}

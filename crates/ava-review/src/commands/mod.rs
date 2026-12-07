//! Subcommand dispatch and the helpers commands share.

/// `checkout`: put a pull request in its own worktree and say where.
pub mod checkout;
/// `guide`: print the agent review and reply contract.
pub mod guide;
/// `local`: inspect the current worktree for local or PR review.
pub mod local;
/// `owners`: list the authenticated GitHub user and organizations as JSON.
pub mod owners;
/// `prepass-write`: write pre-pass findings as answered local threads.
pub mod prepass_write;
/// `prs`: list open pull requests as JSON.
pub mod prs;
/// `reply`: append an agent reply to a local thread.
pub mod reply;
/// `repos`: list GitHub repositories for an account or organization as JSON.
pub mod repos;
/// `serve`: one pull request's review session, as JSON-RPC on stdin/stdout.
pub mod serve;
/// Shared Unix socket client, target resolution, and UTC timestamp formatting.
pub mod socket_client;
/// `state-path`: where a pull request's review state lives on this machine.
pub mod state_path;
pub(crate) mod target;
/// `threads`: list review threads as JSON.
pub mod threads;

use std::env;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};

use crate::cli::{Cli, Command};
use crate::prompt::{self, Question};
use crate::theme::Theme;

/// Dispatches a single already-resolved [`Command`], called by [`run`] and by
/// the binary after interactive palette or wizard completion.
pub fn run_command(command: &Command, theme: Theme) -> Result<()> {
    match command {
        Command::Checkout {
            pr,
            repo,
            worktree_cmd,
        } => checkout::run(
            pr_number(*pr, theme)?,
            repo.as_deref(),
            worktree_cmd.as_deref(),
            theme,
        ),
        Command::Guide => guide::run(),
        Command::Owners => owners::run(theme),
        Command::Prs { repo, limit } => prs::run(repo.as_deref(), *limit, theme),
        Command::Repos { owner, limit } => repos::run(owner.as_deref(), *limit, theme),
        Command::Local { .. } | Command::Serve { .. } | Command::StatePath { .. } => {
            run_comparison_command(command, theme)
        }
        other => run_agent_command(other, theme),
    }
}

fn run_comparison_command(command: &Command, theme: Theme) -> Result<()> {
    match command {
        Command::Local {
            comparison,
            base,
            repo,
            should_skip_pr,
        } => {
            let comparison = target::comparison_from_flags(comparison.as_deref(), base.as_deref())?;
            local::run(
                comparison.as_deref(),
                repo.as_deref(),
                *should_skip_pr,
                theme,
            )
        }
        Command::Serve {
            comparison,
            pr,
            is_local,
            base,
            repo,
            poll,
        } => {
            let comparison = target::comparison_from_flags(comparison.as_deref(), base.as_deref())?;
            run_serve_command(
                *pr,
                *is_local,
                comparison.as_deref(),
                repo.as_deref(),
                *poll,
            )
        }
        Command::StatePath {
            pr,
            comparison,
            base,
            repo,
            ..
        } => {
            let comparison = target::comparison_from_flags(comparison.as_deref(), base.as_deref())?;
            state_path::run(*pr, repo.as_deref(), comparison.as_deref())
        }
        _ => unreachable!("handled by commands::run_command"),
    }
}

fn run_serve_command(
    pr: Option<u64>,
    is_local: bool,
    base: Option<&str>,
    repo: Option<&str>,
    poll: u64,
) -> Result<()> {
    if is_local {
        return serve::run_local(base, repo, poll);
    }
    let number = pr.context("--pr is required unless --local is set")?;
    let repo_name = repo.context("--repo is required unless --local is set")?;
    serve::run(number, repo_name, poll)
}

/// Runs the subcommand parsed into `cli`, or fails when no subcommand is present.
pub fn run(cli: &Cli, theme: Theme) -> Result<()> {
    let command = cli
        .command
        .as_ref()
        .context("no subcommand specified; run `ava-review --help` for usage")?;
    run_command(command, theme)
}

fn run_agent_command(command: &Command, theme: Theme) -> Result<()> {
    match command {
        Command::Threads {
            comparison,
            pr,
            repo,
            socket,
            is_local_only,
        } => run_with_target_context(
            socket.as_deref(),
            comparison.as_deref(),
            *pr,
            repo.as_deref(),
            theme,
            |target| threads::run(target, *is_local_only),
        ),
        Command::Reply {
            comparison,
            thread_id,
            body,
            pr,
            repo,
            socket,
        } => run_with_target_context(
            socket.as_deref(),
            comparison.as_deref(),
            *pr,
            repo.as_deref(),
            theme,
            |target| reply::run(thread_id.as_deref(), body.as_deref(), target),
        ),
        Command::PrepassWrite {
            comparison,
            input,
            pr,
            repo,
            socket,
        } => run_with_target_context(
            socket.as_deref(),
            comparison.as_deref(),
            *pr,
            repo.as_deref(),
            theme,
            |target| prepass_write::run(input.as_deref(), target),
        ),
        _ => unreachable!("handled by commands::run_command"),
    }
}

fn run_with_target_context(
    socket: Option<&Path>,
    comparison: Option<&str>,
    pr: Option<u64>,
    repo: Option<&str>,
    theme: Theme,
    action: impl FnOnce(socket_client::TargetContext<'_>) -> Result<()>,
) -> Result<()> {
    let socket_override = get_socket_override_from_cli(
        socket,
        comparison.is_some() || pr.is_some() || repo.is_some(),
    )?;
    let target = socket_client::TargetContext {
        socket: socket_override.as_ref().map(CliSocketOverride::as_override),
        comparison,
        pr,
        repo,
        theme,
    };
    action(target)
}

enum CliSocketOverride {
    Explicit(PathBuf),
    Env(PathBuf),
}

impl CliSocketOverride {
    fn as_override(&self) -> socket_client::SocketOverride<'_> {
        match self {
            Self::Explicit(path) => socket_client::SocketOverride::Explicit(path),
            Self::Env(path) => socket_client::SocketOverride::Env(path),
        }
    }
}

fn get_socket_override_from_cli(
    flag: Option<&Path>,
    has_explicit_target: bool,
) -> Result<Option<CliSocketOverride>> {
    if let Some(path) = flag {
        if path.as_os_str().is_empty() || path.to_string_lossy().trim().is_empty() {
            bail!("--socket path cannot be empty");
        }
        return Ok(Some(CliSocketOverride::Explicit(path.to_path_buf())));
    }
    if has_explicit_target {
        return Ok(None);
    }
    Ok(env::var_os("AVA_REVIEW_SOCKET")
        .filter(|value| !value.to_string_lossy().trim().is_empty())
        .map(PathBuf::from)
        .map(CliSocketOverride::Env))
}

/// The pull request number: the flag, else asked for on a terminal.
pub fn pr_number(flag: Option<u64>, theme: Theme) -> Result<u64> {
    if let Some(number) = flag {
        return Ok(number);
    }
    let question = Question::new(
        "pull request number",
        "Which pull request?",
        "--pr <NUMBER>",
    );
    parse_pr_number(&prompt::ask(&question, theme)?)
}

/// Reads `12` or `#12`.
pub fn parse_pr_number(answer: &str) -> Result<u64> {
    let trimmed = answer.trim();
    trimmed
        .strip_prefix('#')
        .unwrap_or(trimmed)
        .parse()
        .with_context(|| format!("{trimmed:?} is not a pull request number"))
}

/// The repository: the flag, else asked for on a terminal.
pub fn repo_name(flag: Option<&str>, theme: Theme) -> Result<String> {
    if let Some(repo) = flag {
        return Ok(repo.to_owned());
    }
    let question = Question::new(
        "repository",
        "Which repository (owner/name)?",
        "--repo <OWNER/NAME>",
    );
    prompt::ask(&question, theme)
}

/// Splits `owner/name`.
pub fn parse_repo(value: &str) -> Result<(String, String)> {
    match value.split_once('/') {
        Some((owner, name)) if !owner.is_empty() && !name.is_empty() && !name.contains('/') => {
            Ok((owner.to_owned(), name.to_owned()))
        }
        _ => bail!("expected the repository as owner/name, got {value:?}"),
    }
}

/// State-root configuration derived from `HOME` and optional `XDG_STATE_HOME`.
pub fn state_root_config() -> Result<review_store_fs::StateRootConfig> {
    let home = env::var_os("HOME")
        .map(PathBuf::from)
        .context("HOME is not set")?;
    let xdg_state_home = env::var_os("XDG_STATE_HOME").map(PathBuf::from);
    Ok(review_store_fs::StateRootConfig {
        xdg_state_home,
        home,
        app: crate::STATE_APP.to_owned(),
    })
}

/// Environment inputs for deterministic shared state addressing.
pub fn state_root_inputs() -> Result<review_protocol::identity::StateRootInputs> {
    let config = state_root_config()?;
    Ok(review_protocol::identity::StateRootInputs {
        home: config.home,
        xdg_state_home: config.xdg_state_home,
    })
}

/// This machine's state directory for a pull request.
pub fn state_directory(owner: &str, name: &str, number: u64) -> Result<PathBuf> {
    let config = state_root_config()?;
    review_store_fs::state_dir(
        config.xdg_state_home.as_deref(),
        &config.home,
        &config.app,
        owner,
        name,
        number,
    )
}

/// This machine's state directory for an unlinked local worktree review.
pub fn local_state_directory(
    worktree_root: &Path,
    branch: &str,
    repo: Option<&str>,
) -> Result<PathBuf> {
    let config = state_root_config()?;
    let owner_repo = match repo {
        Some(value) => Some(parse_repo(value)?),
        None => None,
    };
    let owner_repo_refs = owner_repo
        .as_ref()
        .map(|(owner, name)| (owner.as_str(), name.as_str()));
    review_store_fs::local_state_dir(
        config.xdg_state_home.as_deref(),
        &config.home,
        &config.app,
        owner_repo_refs,
        worktree_root,
        branch,
    )
}

/// Resolves the local review state directory for the current working directory's
/// git worktree and branch, inferring `owner/name` from `origin` when `repo` is omitted.
pub fn current_worktree_local_state_directory(repo: Option<&str>) -> Result<PathBuf> {
    let current_directory = env::current_dir().context("reading the current directory")?;
    let worktree_info =
        review_workspace_git::inspect_local_worktree(&current_directory, Some("HEAD"))
            .context("inspecting local git worktree")?;
    let effective_repo = repo
        .map(str::to_owned)
        .or_else(|| socket_client::infer_repo_from_git_remote(&worktree_info.worktree));
    local_state_directory(
        &worktree_info.worktree,
        &worktree_info.branch,
        effective_repo.as_deref(),
    )
}

/// Says what the tool is about to do, on stderr.
pub fn narrate(theme: Theme, message: &str) {
    eprintln!("{}", theme.info(message));
}

/// Process exit code for a command failure: `3` for GitHub authentication
/// errors and `1` for all other errors.
#[must_use]
pub fn exit_code_for_error(error: &anyhow::Error) -> u8 {
    if review_core::is_auth_error(error) {
        review_core::AUTH_EXIT_CODE
    } else {
        1
    }
}

#[cfg(test)]
mod tests;

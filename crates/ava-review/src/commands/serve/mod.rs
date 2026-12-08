use std::env;
use std::fs;
use std::io;
#[cfg(unix)]
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use anyhow::{Context, Result, bail};
use review_core::ReviewSession;
use review_core::ports::{Ports, ProtocolPorts, ReviewStore, SystemClock, Workspace};
use review_forge_github::GhForge;
use review_model::LocalReviewContext;
use review_rpc::ServeOptions;
use review_store_fs::{
    FsCanonicalStore, FsReviewDirectory, FsStore, LegacyLocator, fnv1a_hash32, local_state_dir,
    sweep_legacy_bucket,
};
use review_workspace_git::GitWorkspace;

/// Seconds between resends of what GitHub refused, while the server polls.
pub const RETRY_SECONDS: u64 = 20;

/// Seconds between worktree file checks for live buffer refresh and re-anchoring.
pub const WATCH_SECONDS: u64 = 2;

const MAX_UNIX_SOCKET_BYTES: usize = 96;

struct TempSocketDirectoryGuard(Option<PathBuf>);

impl Drop for TempSocketDirectoryGuard {
    fn drop(&mut self) {
        if let Some(directory) = self.0.take() {
            let _ = fs::remove_dir_all(directory);
        }
    }
}

/// Chooses the Unix domain socket path for a serving `ava-review` daemon.
///
/// Uses `<state_directory>/s.sock` when within macOS's 104-byte `SUN_LEN`
/// ceiling, otherwise falls back to a private per-process directory under
/// `temp_dir()`, or `/tmp` if `temp_dir()` itself would exceed the length limit.
#[must_use]
pub fn build_socket_path_from_state_directory(state_directory: &Path, pid: u32) -> PathBuf {
    let candidate = state_directory.join("s.sock");
    if candidate.as_os_str().len() <= MAX_UNIX_SOCKET_BYTES {
        return candidate;
    }
    temp_socket_path(state_directory, pid)
}

fn temp_socket_path(key: &Path, pid: u32) -> PathBuf {
    let hash = fnv1a_hash32(key.as_os_str().as_encoded_bytes());
    let subdirectory = format!("ava-review-{pid}-{hash:08x}");
    let temp_candidate = env::temp_dir().join(&subdirectory).join("s.sock");
    if temp_candidate.as_os_str().len() <= MAX_UNIX_SOCKET_BYTES {
        temp_candidate
    } else {
        Path::new("/tmp").join(subdirectory).join("s.sock")
    }
}

/// Runs `ava-review serve` for pull request `number` of `repo` (owner/name).
///
/// It speaks JSON-RPC on stdin and stdout until the client shuts it down or
/// closes stdin. The Neovim plugin starts one per review tab; `poll` is the
/// seconds between background syncs, 0 for none.
pub fn run(number: u64, repo: &str, poll: u64) -> Result<()> {
    super::parse_repo(repo)?;
    let current_directory = env::current_dir().context("reading the current directory")?;
    let store = FsStore::new_unbound();
    let store_handle = store.clone();
    let pid = std::process::id();
    let (socket_path, _temp_directory_guard) =
        prepare_daemon_socket(None, &current_directory, &store, pid)?;
    let ports = create_session_ports(&current_directory, Some(repo), store)?;
    let session = ReviewSession::open(number, ports)
        .with_context(|| format!("opening review session for {repo}#{number}"))?;
    serve_session(
        session,
        &store_handle,
        &current_directory,
        pid,
        poll,
        socket_path,
    )
}

/// Runs `ava-review serve --local` for the current worktree without a linked PR.
pub fn run_local(comparison: Option<&str>, repo: Option<&str>, poll: u64) -> Result<()> {
    if let Some(explicit_repo) = repo {
        let _ = super::parse_repo(explicit_repo)?;
    }
    let current_directory = env::current_dir().context("reading the current directory")?;
    let (worktree_info, comparison) =
        super::target::inspect_comparison(&current_directory, comparison)?;
    let effective_repo = repo
        .map(str::to_owned)
        .or_else(|| super::socket_client::infer_repo_from_git_remote(&worktree_info.worktree));
    let store = FsStore::new_unbound();
    let store_handle = store.clone();
    let pid = std::process::id();
    // Pass ONLY explicit `--repo` to `GhForge` (never `origin`-inferred repo)
    // so mid-session `:AvaReview sync` resolves upstream PRs on forks cleanly.
    let ports = create_session_ports(&worktree_info.worktree, repo, store)?;
    let context = LocalReviewContext {
        comparison,
        scope_kind: None,
        branch: worktree_info.branch,
        base_ref: worktree_info.base_ref,
        base_sha: worktree_info.base_sha,
        repo: effective_repo,
    };
    let session =
        ReviewSession::open_local(context, ports).context("opening local review session")?;
    let state_directory = store_handle.current_dir();
    let (socket_path, _temp_directory_guard) = prepare_daemon_socket(
        Some(&state_directory),
        &worktree_info.worktree,
        &store_handle,
        pid,
    )?;
    serve_session(
        session,
        &store_handle,
        &worktree_info.worktree,
        pid,
        poll,
        socket_path,
    )
}

fn create_session_ports(
    worktree_root: &Path,
    explicit_repo: Option<&str>,
    store: FsStore,
) -> Result<Ports> {
    let workspace = GitWorkspace::open(worktree_root)
        .with_context(|| format!("opening git workspace at {}", worktree_root.display()))?;
    let state_root = super::state_root_inputs()?;
    let mut legacy = open_legacy_locator(&workspace, &state_root, explicit_repo)?;
    let address = workspace.probe_address_inputs()?;
    let canonical_root = review_protocol::addressing::resolve_state_root(
        state_root.xdg_state_home.as_deref(),
        &state_root.home,
    );
    let canonical_key = review_protocol::addressing::build_repo_key(
        address.origin_url.as_deref(),
        &address.common_git_dir,
    )?;
    legacy.buckets.insert(canonical_root.join(canonical_key));
    for bucket in &legacy.buckets {
        match sweep_legacy_bucket(bucket) {
            Ok(warnings) => warnings.iter().for_each(|warning| eprintln!("{warning}")),
            Err(error) => eprintln!("{error:#}"),
        }
    }
    Ok(Ports {
        protocol: Some(ProtocolPorts {
            canonical: Box::new(FsCanonicalStore::new_unbound()),
            directory: Box::new(FsReviewDirectory::new(state_root).with_legacy(legacy)),
            companion: Box::new(review_store_fs::FsCompanionStore::new_unbound()),
        }),
        forge: Box::new(GhForge::new(
            worktree_root.to_path_buf(),
            explicit_repo.map(str::to_owned),
        )),
        store: Box::new(store),
        workspace: Box::new(workspace),
        clock: Box::new(SystemClock),
    })
}

fn open_legacy_locator(
    workspace: &GitWorkspace,
    state: &review_protocol::identity::StateRootInputs,
    explicit_repo: Option<&str>,
) -> Result<LegacyLocator> {
    let address = workspace.probe_address_inputs()?;
    let root = review_protocol::addressing::resolve_state_root(
        state.xdg_state_home.as_deref(),
        &state.home,
    );
    let origin_repo = address
        .origin_url
        .as_deref()
        .and_then(review_protocol::addressing::origin::parse_origin_owner_repo);
    let legacy_branch =
        review_workspace_git::read_current_branch(&address.repo_root).unwrap_or(address.branch);
    let legacy_local = local_state_dir(
        state.xdg_state_home.as_deref(),
        &state.home,
        "ava-review",
        None,
        &address.repo_root,
        &legacy_branch,
    )?;
    let mut locator = LegacyLocator {
        local_name: legacy_local
            .file_name()
            .and_then(|name| name.to_str())
            .map(str::to_owned),
        ..LegacyLocator::default()
    };
    if let Some(parent) = legacy_local.parent() {
        locator.buckets.insert(parent.to_path_buf());
    }
    if let Some((owner, repo)) = origin_repo {
        locator.buckets.insert(root.join(owner).join(repo));
    }
    if let Some(repo) = explicit_repo {
        let (owner, repo) = super::parse_repo(repo)?;
        locator.buckets.insert(root.join(owner).join(repo));
    }
    Ok(locator)
}

fn serve_session(
    mut session: ReviewSession,
    store_handle: &FsStore,
    worktree_root: &Path,
    pid: u32,
    poll: u64,
    socket_path: Option<PathBuf>,
) -> Result<()> {
    let socket_text = socket_path
        .as_ref()
        .map(|path| path.to_string_lossy().into_owned());
    session
        .record_daemon_with_socket(
            pid,
            &worktree_root.to_string_lossy(),
            socket_text.as_deref(),
        )
        .context("recording daemon socket metadata")?;
    let shared_session = Arc::new(Mutex::new(session));
    let options = create_serve_options(poll, socket_path);
    let result = review_rpc::serve(
        io::stdin().lock(),
        &Arc::new(Mutex::new(io::stdout())),
        &shared_session,
        &options,
    );
    let active_directory = store_handle.current_dir();
    if result.is_ok() && !active_directory.as_os_str().is_empty() {
        clear_owned_socket_record(
            &active_directory,
            &shared_session,
            pid,
            worktree_root,
            socket_text.as_deref(),
        );
    }
    result
}

fn clear_owned_socket_record(
    state_directory: &Path,
    shared_session: &Arc<Mutex<ReviewSession>>,
    pid: u32,
    worktree_root: &Path,
    socket_text: Option<&str>,
) {
    let Some(recorded_socket) = socket_text else {
        return;
    };
    let Ok(fresh_snapshot) = FsStore::new(state_directory.to_path_buf()).load() else {
        return;
    };
    if fresh_snapshot.session.pid == Some(pid)
        && fresh_snapshot.session.socket.as_deref() == Some(recorded_socket)
        && let Ok(mut guard) = shared_session.lock()
    {
        let _ = guard.record_daemon_with_socket(pid, &worktree_root.to_string_lossy(), None);
    }
}

fn create_serve_options(poll: u64, socket_path: Option<PathBuf>) -> ServeOptions {
    ServeOptions {
        server_version: env!("CARGO_PKG_VERSION").to_owned(),
        poll_every: poll_interval(poll),
        retry_every: poll_interval(poll).map(|_| Duration::from_secs(RETRY_SECONDS)),
        socket_path,
        watch_every: Some(Duration::from_secs(WATCH_SECONDS)),
        protocol_every: Some(Duration::from_millis(500)),
    }
}

#[cfg(unix)]
fn prepare_daemon_socket(
    state_directory: Option<&Path>,
    worktree: &Path,
    store: &FsStore,
    pid: u32,
) -> Result<(Option<PathBuf>, TempSocketDirectoryGuard)> {
    let socket_path = state_directory.map_or_else(
        || temp_socket_path(worktree, pid),
        |directory| build_socket_path_from_state_directory(directory, pid),
    );
    ensure_no_live_daemon(store, &socket_path)?;
    let guard = create_temp_socket_directory(state_directory.unwrap_or(worktree), &socket_path)?;
    Ok((Some(socket_path), guard))
}

#[cfg(not(unix))]
fn prepare_daemon_socket(
    _state_directory: Option<&Path>,
    _worktree: &Path,
    _store: &FsStore,
    _pid: u32,
) -> Result<(Option<PathBuf>, TempSocketDirectoryGuard)> {
    Ok((None, TempSocketDirectoryGuard(None)))
}

#[cfg(unix)]
fn ensure_no_live_daemon(store: &FsStore, candidate: &Path) -> Result<()> {
    if let Ok(snapshot) = store.load()
        && let Some(recorded) = snapshot
            .session
            .socket
            .as_deref()
            .filter(|text| !text.trim().is_empty())
    {
        let recorded_path = Path::new(recorded);
        if UnixStream::connect(recorded_path).is_ok() {
            bail!(
                "another ava-review daemon is already serving at {}",
                recorded_path.display()
            );
        }
    }
    if UnixStream::connect(candidate).is_ok() {
        bail!(
            "another ava-review daemon is already serving at {}",
            candidate.display()
        );
    }
    Ok(())
}

#[cfg(unix)]
fn create_temp_socket_directory(
    state_directory: &Path,
    socket_path: &Path,
) -> Result<TempSocketDirectoryGuard> {
    use std::os::unix::fs::DirBuilderExt;

    let Some(parent) = socket_path.parent().map(Path::to_path_buf) else {
        return Ok(TempSocketDirectoryGuard(None));
    };
    if parent.as_path() == state_directory {
        return Ok(TempSocketDirectoryGuard(None));
    }
    fs::DirBuilder::new()
        .mode(0o700)
        .create(&parent)
        .with_context(|| format!("creating private socket directory {}", parent.display()))?;
    Ok(TempSocketDirectoryGuard(Some(parent)))
}

/// `--poll` seconds as an interval; 0 turns background syncing off.
#[must_use]
pub const fn poll_interval(seconds: u64) -> Option<Duration> {
    if seconds == 0 {
        None
    } else {
        Some(Duration::from_secs(seconds))
    }
}

#[cfg(test)]
mod tests;

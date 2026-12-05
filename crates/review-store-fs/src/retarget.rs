//! Crash-safe retargeting of an active `FsStore` from a local review directory
//! to a pull request's canonical state directory (`pr-<number>/`).

use std::fs;
#[cfg(unix)]
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};

use anyhow::{Result, bail};
use review_core::ports::StoreSnapshot;

use crate::{
    GITHUB_FILE, LOCAL_FILE, LOCAL_LOCK_FILE, ROUNDS_FILE, SESSION_FILE, VIEWED_FILE, atomic, paths,
};

/// Base XDG/HOME configuration needed by [`crate::FsStore`] to compute the
/// canonical `pr-<number>` directory on mid-session retargeting.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StateRootConfig {
    /// Optional `$XDG_STATE_HOME` path.
    pub xdg_state_home: Option<PathBuf>,
    /// User home directory (`$HOME`).
    pub home: PathBuf,
    /// Application directory name under state home (for example `"ava-review"`).
    pub app: String,
}

/// Prepares to retarget a local review store at `old_directory` to the
/// canonical `pr-<number>` directory under `state_root`, failing if another
/// daemon or newer format owns the destination. Returns `Ok(None)` when
/// `old_directory` is already that directory, or
/// `Ok(Some((target_directory, existing_snapshot)))` with any existing PR state
/// and migrated round history.
///
/// Called by [`crate::FsStore::retarget_to_pr`] before switching the store
/// directory.
pub fn prepare_retarget_to_pr(
    state_root: &StateRootConfig,
    old_directory: &Path,
    owner: &str,
    repo: &str,
    number: u64,
) -> Result<Option<(PathBuf, Option<StoreSnapshot>)>> {
    let target_directory = paths::state_dir(
        state_root.xdg_state_home.as_deref(),
        &state_root.home,
        &state_root.app,
        owner,
        repo,
        number,
    )?;
    if old_directory == target_directory {
        return Ok(None);
    }
    crate::refuse_newer_state_files(&target_directory)?;
    ensure_no_live_daemon_in_directory(&target_directory, number)?;
    let existing = load_existing_snapshot(&target_directory)?;
    append_rounds_file(old_directory, &target_directory)?;
    Ok(Some((target_directory, existing)))
}

/// Deletes migrated state files from `old_directory` after the upgraded PR
/// state has been durably persisted in `pr-<number>/`, preserving any live
/// `s.sock`.
pub fn retire_old_local_directory(old_directory: &Path) {
    for file_name in [
        LOCAL_FILE,
        ROUNDS_FILE,
        VIEWED_FILE,
        GITHUB_FILE,
        SESSION_FILE,
        LOCAL_LOCK_FILE,
    ] {
        let path = old_directory.join(file_name);
        if path.exists() {
            let _ = fs::remove_file(&path);
        }
    }
    let _ = fs::remove_dir(old_directory);
}

fn load_existing_snapshot(target_directory: &Path) -> Result<Option<StoreSnapshot>> {
    let has_any = [SESSION_FILE, VIEWED_FILE, GITHUB_FILE, LOCAL_FILE]
        .iter()
        .any(|name| target_directory.join(name).exists());
    if !has_any {
        return Ok(None);
    }
    crate::load_snapshot_from_directory(target_directory).map(Some)
}

fn append_rounds_file(old_directory: &Path, target_directory: &Path) -> Result<()> {
    let old_rounds = old_directory.join(ROUNDS_FILE);
    let Some(bytes) = atomic::read_bytes(&old_rounds)? else {
        return Ok(());
    };
    if bytes.iter().all(u8::is_ascii_whitespace) {
        return Ok(());
    }
    crate::append_rounds_bytes(target_directory, &bytes, "migrating rounds into")
}

#[cfg(unix)]
fn ensure_no_live_daemon_in_directory(target_directory: &Path, number: u64) -> Result<()> {
    if let Ok(Some(snapshot)) = load_existing_snapshot(target_directory)
        && let Some(recorded) = snapshot
            .session
            .socket
            .as_deref()
            .filter(|text| !text.trim().is_empty())
        && UnixStream::connect(Path::new(recorded)).is_ok()
    {
        bail!("another ava-review daemon is already serving PR #{number}");
    }
    if UnixStream::connect(target_directory.join("s.sock")).is_ok() {
        bail!("another ava-review daemon is already serving PR #{number}");
    }
    Ok(())
}

#[cfg(not(unix))]
fn ensure_no_live_daemon_in_directory(_target_directory: &Path, _number: u64) -> Result<()> {
    Ok(())
}

#[cfg(test)]
mod tests {
    use review_core::ports::{ReviewStore, StoreSnapshot};
    use review_model::{AgentRound, AgentRoundKind, ViewedState};

    use super::*;
    use crate::FsStore;

    fn create_root(temp_directory: &tempfile::TempDir) -> StateRootConfig {
        StateRootConfig {
            xdg_state_home: Some(temp_directory.path().to_path_buf()),
            home: temp_directory.path().to_path_buf(),
            app: "ava-review".to_owned(),
        }
    }

    fn build_test_pr_directory(root: &StateRootConfig, number: u64) -> PathBuf {
        paths::state_dir(
            root.xdg_state_home.as_deref(),
            &root.home,
            &root.app,
            "octo",
            "widgets",
            number,
        )
        .unwrap()
    }

    fn seed_local_store_with_round_and_socket(
        root: &StateRootConfig,
    ) -> (PathBuf, FsStore, StoreSnapshot, PathBuf) {
        let old_directory = paths::local_state_dir(
            root.xdg_state_home.as_deref(),
            &root.home,
            &root.app,
            Some(("octo", "widgets")),
            Path::new("/work/widgets"),
            "feat/local",
        )
        .unwrap();
        let store = FsStore::new_with_root(old_directory.clone(), root.clone());
        let mut local_snapshot = StoreSnapshot::default();
        local_snapshot
            .local
            .local_viewed
            .insert("src/a.rs".into(), ViewedState::Viewed);
        store.save(&local_snapshot).unwrap();
        store
            .append_round(&AgentRound {
                round: 1,
                kind: AgentRoundKind::Send,
                thread_ids: vec!["loc-1".into()],
                prompt: "fix".into(),
                sent_at: 100,
            })
            .unwrap();
        let socket_marker = old_directory.join("s.sock");
        fs::write(&socket_marker, b"live-socket").unwrap();
        (old_directory, store, local_snapshot, socket_marker)
    }

    #[test]
    fn retarget_migrates_rounds_switches_dir_and_finalize_retires_old_files_preserving_socket() {
        let temp_directory = tempfile::tempdir().unwrap();
        let root = create_root(&temp_directory);
        let (old_directory, store, local_snapshot, socket_marker) =
            seed_local_store_with_round_and_socket(&root);

        let existing = store.retarget_to_pr("octo", "widgets", 42).unwrap();
        assert!(existing.is_none());
        let pr_directory = build_test_pr_directory(&root, 42);
        assert_eq!(store.current_dir(), pr_directory);
        assert_eq!(store.rounds().unwrap().len(), 1);
        assert!(
            old_directory.join(LOCAL_FILE).exists(),
            "old files stay intact until finalize_retarget after durable save"
        );

        store.save(&local_snapshot).unwrap();
        store.finalize_retarget().unwrap();
        for migrated in [
            LOCAL_FILE,
            ROUNDS_FILE,
            SESSION_FILE,
            VIEWED_FILE,
            GITHUB_FILE,
        ] {
            assert!(
                !old_directory.join(migrated).exists(),
                "expected {migrated} to be removed from old_directory"
            );
        }
        assert!(
            socket_marker.exists(),
            "live socket path in old_directory must remain untouched"
        );
    }

    #[cfg(unix)]
    #[test]
    fn retarget_refuses_live_daemon_and_returns_existing_pr_snapshot_once_stopped() {
        use std::os::unix::net::UnixListener;

        let temp_directory = tempfile::tempdir().unwrap();
        let root = create_root(&temp_directory);
        let old_directory = temp_directory.path().join("local-work");
        let pr_directory = build_test_pr_directory(&root, 42);
        let pr_store = FsStore::new(pr_directory.clone());
        let mut prior = StoreSnapshot::default();
        prior.local.next_local_id = 5;
        let live_socket_path = temp_directory.path().join("live.sock");
        let listener = UnixListener::bind(&live_socket_path).unwrap();
        prior.session.socket = Some(live_socket_path.to_string_lossy().into_owned());
        pr_store.save(&prior).unwrap();

        let local_store = FsStore::new_with_root(old_directory.clone(), root);
        local_store.save(&StoreSnapshot::default()).unwrap();
        let blocked = local_store
            .retarget_to_pr("octo", "widgets", 42)
            .unwrap_err();
        assert!(
            blocked.to_string().contains("already serving PR #42"),
            "{blocked:#}"
        );
        assert_eq!(local_store.current_dir(), old_directory);

        drop(listener);
        let returned = local_store
            .retarget_to_pr("octo", "widgets", 42)
            .unwrap()
            .expect("existing PR snapshot returned");
        assert_eq!(returned.local.next_local_id, 5);
        assert_eq!(local_store.current_dir(), pr_directory);
    }

    #[test]
    fn retarget_refuses_target_directory_with_newer_format_version() {
        let temp_directory = tempfile::tempdir().unwrap();
        let root = create_root(&temp_directory);
        let old_directory = temp_directory.path().join("local-work");
        let pr_directory = build_test_pr_directory(&root, 42);
        fs::create_dir_all(&pr_directory).unwrap();
        fs::write(pr_directory.join(SESSION_FILE), r#"{"version": 99}"#).unwrap();

        let local_store = FsStore::new_with_root(old_directory.clone(), root);
        local_store.save(&StoreSnapshot::default()).unwrap();
        let error = local_store
            .retarget_to_pr("octo", "widgets", 42)
            .unwrap_err();
        assert!(format!("{error:#}").contains("version 99"), "{error:#}");
        assert_eq!(local_store.current_dir(), old_directory);
    }
}

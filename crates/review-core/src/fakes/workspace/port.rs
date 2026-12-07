//! Workspace behavior supplied by the in-memory checkout.

use std::path::PathBuf;

use anyhow::{Context, Result, anyhow, bail};
use review_model::{PullRequest, WorktreeStatus};
use review_protocol::{addressing::ScopeKind, content_hash::ContentHash, identity::AddressInputs};

use super::{FAKE_MERGE_BASE, FakeWorkspace, collect_changed_paths};
use crate::ports::{DiskHash, FastForwardOutcome, Workspace};

impl Workspace for FakeWorkspace {
    fn probe_address_inputs(&self) -> Result<AddressInputs> {
        let state = self.lock();
        let mut inputs = state
            .protocol_address
            .clone()
            .unwrap_or_else(|| AddressInputs {
                repo_root: PathBuf::from("/work/widgets"),
                common_git_dir: PathBuf::from("/work/widgets/.git"),
                origin_url: Some("git@github.com:octo/widgets.git".into()),
                branch: "feature/x".into(),
            });
        if let Some(branch) = &state.protocol_branch {
            inputs.branch.clone_from(branch);
        }
        drop(state);
        Ok(inputs)
    }

    fn probe_branch_input(&self) -> Result<String> {
        Ok(self.probe_address_inputs()?.branch)
    }

    fn file_in_index(&self, path: &str) -> Result<Option<Vec<u8>>> {
        Ok(self.lock().index.get(path).cloned())
    }

    fn list_changed_files_in_scope(&self, scope: ScopeKind) -> Result<Vec<String>> {
        Ok(self
            .lock()
            .scope_files
            .get(&scope)
            .cloned()
            .unwrap_or_default())
    }

    fn disk_content_hash(&self, path: &str) -> Result<DiskHash> {
        let state = self.lock();
        let hash = state.disk_hashes.get(path).cloned().unwrap_or_else(|| {
            DiskHash::Hash(state.disk.get(path).map_or(ContentHash::Deleted, |bytes| {
                let digest = bytes.iter().fold(0xcbf2_9ce4_8422_2325u64, |digest, byte| {
                    (digest ^ u64::from(*byte)).wrapping_mul(0x0100_0000_01b3)
                });
                ContentHash::Sha256(format!("{digest:016x}").repeat(4))
            }))
        });
        drop(state);
        Ok(hash)
    }

    fn fetch_base_ref(&self, name: &str) -> Result<String> {
        let mut state = self.lock();
        state.base_ref_calls.push(name.into());
        let outcome = state.base_ref_fetches.get(name).cloned();
        drop(state);
        outcome
            .with_context(|| format!("no fake fetch result for {name}"))?
            .map_err(anyhow::Error::msg)
    }
    fn merge_base(&self, _base_sha: &str) -> Result<String> {
        {
            let mut state = self.lock();
            if let Some(message) = &state.failure {
                return Err(anyhow!("{message}"));
            }
            state.merge_base_calls += 1;
        }
        Ok(FAKE_MERGE_BASE.to_owned())
    }

    fn file_at(&self, commit: &str, path: &str) -> Result<Option<Vec<u8>>> {
        let mut state = self.lock();
        state.file_at_calls += 1;
        let found = state
            .commits
            .get(commit)
            .map(|files| files.get(path).cloned());
        drop(state);
        if let Some(bytes) = found {
            return Ok(bytes);
        }
        if commit == FAKE_MERGE_BASE {
            return Ok(None);
        }
        bail!("the fake workspace has no commit {commit}");
    }

    fn file_on_disk(&self, path: &str) -> Result<Option<Vec<u8>>> {
        let state = self.lock();
        if let Some(message) = state.disk_read_failures.get(path) {
            return Err(anyhow!("{message}"));
        }
        Ok(state.disk.get(path).cloned())
    }

    fn renames(&self, commit: &str) -> Result<Vec<(String, String)>> {
        if commit != FAKE_MERGE_BASE {
            bail!("the fake workspace has no commit {commit}");
        }
        Ok(self.lock().renames.clone())
    }

    fn list_changed_files_since(&self, commit: &str) -> Result<Vec<String>> {
        let state = self.lock();
        if let Some(message) = &state.list_changed_failure {
            return Err(anyhow!("{message}"));
        }
        let changed = collect_changed_paths(&state.disk, state.commits.get(commit));
        drop(state);
        Ok(changed)
    }

    fn head_commit(&self) -> Result<String> {
        let mut state = self.lock();
        state.head_commit_calls += 1;
        Ok(state.current_head_commit())
    }

    fn resolve_ref(&self, reference: &str) -> Result<String> {
        let state = self.lock();
        if let Some(message) = &state.failure {
            return Err(anyhow!("{message}"));
        }
        Ok(state
            .ref_shas
            .get(reference)
            .cloned()
            .unwrap_or_else(|| "base000".to_owned()))
    }

    fn worktree_status(&self, remote_head_sha: Option<&str>) -> Result<WorktreeStatus> {
        let mut state = self.lock();
        state
            .status_remote_shas
            .push(remote_head_sha.map(str::to_owned));
        if let Some(status) = &state.status_override {
            return Ok(status.clone());
        }
        let head = state.current_head_commit();
        let Some(head_files) = state.commits.get(&head) else {
            return Ok(WorktreeStatus::default());
        };
        let modified_paths = collect_changed_paths(&state.disk, Some(head_files));
        drop(state);
        Ok(WorktreeStatus {
            is_dirty: !modified_paths.is_empty(),
            ahead: 0,
            behind: 0,
            modified_paths,
        })
    }

    fn push_head(&self, pr: &PullRequest) -> Result<String> {
        let mut state = self.lock();
        if let Some(message) = &state.push_failure {
            return Err(anyhow!("{message}"));
        }
        let current_head = state.current_head_commit();
        state
            .pushed_refs
            .push((pr.head_ref.clone(), current_head.clone()));
        state.pushed_prs.push(pr.clone());
        if let Some(status) = &mut state.status_override {
            status.ahead = 0;
        }
        drop(state);
        Ok(current_head)
    }

    fn fast_forward_to(&self, target_sha: &str) -> Result<FastForwardOutcome> {
        let mut state = self.lock();
        if let Some(override_result) = state.fast_forward_override.clone() {
            return match override_result {
                Ok(outcome) => {
                    if let FastForwardOutcome::FastForwarded { head_sha, .. }
                    | FastForwardOutcome::RestoreConflict { head_sha, .. } = &outcome
                    {
                        state.head_commit = Some(head_sha.clone());
                    }
                    drop(state);
                    Ok(outcome)
                }
                Err(message) => Err(anyhow!("{message}")),
            };
        }
        let previous_sha = state.current_head_commit();
        if previous_sha == target_sha {
            return Ok(FastForwardOutcome::AlreadyAtTarget {
                head_sha: previous_sha,
            });
        }
        state.head_commit = Some(target_sha.to_owned());
        drop(state);
        Ok(FastForwardOutcome::FastForwarded {
            previous_sha,
            head_sha: target_sha.to_owned(),
        })
    }
}

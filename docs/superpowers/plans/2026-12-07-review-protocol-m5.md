# Ava Review on the Standardized Review Protocol (Milestone 5) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. The execution controller loads `super-wrapper` and chooses the execution strategy after plan signoff; this plan does not choose it.

**Goal:** Make Ava Review's local review state the Milestone 1 review protocol (`threads.json` and `viewed.json` under `$XDG_STATE_HOME/ava-review/<repo-key>/<branch-key>/<scope-key>/`), keep every private byte under reserved `.ava-review/` directories, and dispatch the Milestone 3 skills (`review-respond`, `review-critique`, `review-prep`) with an explicit comparison and explicit thread IDs.

**Architecture:** A new pure crate, `crates/review-protocol`, ports the reference helper's addressing, documents, validators, and operations byte for byte. `review-store-fs` gains the M1 lock and atomic-write protocol, a locked `FsCanonicalStore`, versioned private envelopes, the PR index, and legacy archive/import. `review-workspace-git` gains the exact M1 Git probes, index reads, scope-aware file lists, content hashing, and base-ref fetches. `review-core` pins a `ReviewIdentity`, applies every canonical change as a typed locked delta, derives agent state, reconciles viewed state with GitHub through holds, watches the shared files every 500 ms, and builds M3 skill prompts. `review-rpc` moves to protocol 15; the CLI and both palettes gain `--comparison`; the Neovim plugin gains the comparison step, staged index buffers, category badges, drift display, and the `retarget` and `prep` commands.

**Tech Stack:** Rust edition 2024 workspace (`serde`, `serde_json`, `anyhow`, `clap`, new runtime `sha2 = "0.10.9"`, new dev-only `jsonschema = "=0.64.1"` without default features), Neovim 0.11 Lua, headless Neovim specs (`./scripts/test-lua.sh`), `just check`, `just build`.

**Spec:** [`docs/superpowers/specs/2026-12-07-review-protocol-m5-design.md`](../specs/2026-12-07-review-protocol-m5-design.md) (approved for Stage 3). Section numbers such as "spec 5.4" and decision IDs such as "A6" or "D2" below refer to it.

**Original base:** `81cc5c48eb928453a69bac95ea694efe28c6f729` on `main`. **Final branch:** `feat/review-protocol-m5`.

**Normative upstream (read-only):** an Avandar checkout selected via `AVANDAR_CHECKOUT` at `ae44e2cb5c9d0da340800f7d84cd78fba37789e9`, package `agent-skills/public-skills/review-protocol/` (helper modules under `tools/review_store_lib/`) and skills under `agent-skills/public-skills/skills/review-{respond,critique,prep}/`. Where SPEC prose and the helper differ, the helper wins (A1). Never edit that checkout.

---

## Global Constraints

- **Scope:** Implement exactly the approved spec. No companion artifact UI (`guide.json`, `guide.md`, `summary.md`, `test-plan.md`, `walkthrough.md`, PDFs are not rendered; `guide.json` is only validated in tests). No `cleanup` command. No Windows protocol storage. No edits outside this worktree.
- **Dependency rule:** `crates/review-protocol` depends only on `serde`, `serde_json`, and `anyhow` at runtime. No `review-*` crate reaches Neovim, Lua, `cli-tui`, a UI crate, or `ava-review` (`cargo test -p ava-review --test dependency_rule`). No `chrono`, `time`, `notify`, `rand`, or `indexmap`.
- **Locks and writes:** Every `threads.json` and `viewed.json` write goes through one locked `CanonicalStore` delta. Lock order inside one process: canonical before private; `threads.lock` before `viewed.lock`; private locks by file name; two review dirs by path bytes. Never hold a lock across a network call, a child process, or user input.
- **Never overwrite:** A corrupt or newer canonical or private file is never written; the session stays open, keeps its last good copy, and shows a persistent warning (C5).
- **IDs:** New IDs are `thr-<12 hex>` and `msg-<12 hex>` from `/dev/urandom`; legacy `loc-N`/`loc-m-N` IDs are kept verbatim; nothing is renumbered.
- **Timestamps:** Emit whole-second UTC `Z` timestamps; accept schema-valid fractional seconds with calendar checks (D8).
- **Rust rules:** `docs/rules/rust.md`: no `unsafe`, clippy pedantic and nursery clean with `-D warnings`, pure decisions separated from IO, one module per file, files under about 400 production lines, `///` on every exported item, `anyhow` context at each layer.
- **CLI rules:** `docs/rules/cli-ux.md` and `docs/rules/cli-rust.md`: stdout is data, stderr is conversation, every value is scriptable by flag, usage errors exit `2`, every new flag is registered in the Rust palette schema with a label, helper text, a smart default, and discriminant-first steps.
- **Neovim rules:** No new default keybinding, no new `<leader>` mapping, `tests/lua/shortcut_conventions_spec.lua` stays green. Every new `:AvaReview` command is in the Lua schema with label, `[id]`, helper text, defaults, and executability predicates.
- **Naming and size:** Functions at most 45 lines; `create*`, `build*`, `*From*`, `*To*` builders; descriptive names with auxiliary verbs; no abbreviations such as `val`.
- **Copy style:** No em dashes in code, comments, strings, docs, or commit messages.
- **TDD:** Red, then green, then refactor. Each task lists the failing test, the command that shows it failing, and the command that shows it passing.
- **Git:** Commit inside this worktree on `feat/review-protocol-m5` with explicit paths (never `git add -A` or `git add .`). Never stage `skills-lock.json`, `.difit/`, `.agents/`, `.claude/skills/`, walkthrough PDFs, or anything under `target/`. Never push, open a PR, merge, publish, or release, and run no remote smoke test.
- **Builds:** Never run two cargo builds or test runs at once in this worktree.

## Review Focus

- **Exact addressing:** `ava-review state-path --comparison <c>` must print exactly what `review_store.py --comparison <c> resolve-dir --raw` prints, including detached heads (`--short=12`), unborn heads, ambiguous branch names, linked worktrees, and a separate Git dir (Tasks 3, 9, 12, 29).
- **Lost writes:** No interleaving of Ava Review, the helper, and other viewers may drop a thread, a message, or a viewed entry (Tasks 7, 8, 14, 15, 19, 23).
- **Echo and churn:** Ava Review's own writes never re-emit as external changes, and pulls write `viewed.json` only when a state differs (Tasks 8, 14, 16).
- **Pause discipline:** While drifted or pending, no canonical write and no agent dispatch happens (Tasks 11, 13, 19, 21).
- **Viewed authority:** Holds keep a locally dismissed file dismissed while GitHub still says `VIEWED`; null hashes never auto-dismiss or auto-promote, but queued intents survive (Tasks 14, 23).
- **Prompt targeting:** Every `send`, `prepass`, and `prep` prompt starts with the agent's native token and names `--repo` and `--comparison`; respond prompts name only the selected IDs (Tasks 21, 27).

## File Structure

- **New pure crate** `crates/review-protocol/`:
  - `Cargo.toml`, `src/lib.rs`
  - `src/addressing/mod.rs` (slugify, FNV-1a, Python whitespace, state root, repo/branch/scope keys), `src/addressing/origin.rs` (origin URL parsing with Python `re` semantics), `src/addressing/digits.rs` (Unicode `Nd` table)
  - `src/identity.rs` (`AddressInputs`, `StateRootInputs`, `ReviewIdentity`)
  - `src/paths.rs`, `src/timestamp.rs`, `src/content_hash.rs`, `src/ids.rs`, `src/severity_tag.rs`
  - `src/documents/{mod,threads,viewed,viewed_order}.rs`, `src/codec.rs`
  - `src/validate/{mod,envelope,threads,viewed,guide}.rs`
  - `src/delta/{mod,threads,viewed,merge}.rs`
  - `tests/fixtures/review-protocol-v1/` (vendored, byte-identical), `tests/{fixture_manifest,addressing_vectors,document_conformance,schema_parity,deltas}.rs`
- **New script:** `scripts/review-protocol/sync-fixtures.sh`
- **`crates/review-model`:** `src/thread.rs`, `src/agent.rs`, `src/view/mod.rs`, `src/diff.rs`, new `src/protocol_view.rs`
- **`crates/review-core`:** `src/ports.rs`, `src/ports/store.rs`, new `src/ports/canonical.rs`, new `src/ports/review_dir.rs`, new `src/canonical_threads.rs`, new `src/viewed_sync/{mod,dismissal,pull,promotion,toggle,external}.rs`, new `src/protocol_events.rs`, new `src/prompts.rs`, `src/agent.rs`, `src/guide.rs`, `src/presenter.rs`, `src/contract.rs`, `src/fakes.rs`, `src/fakes/{store,workspace}.rs`, new `src/fakes/{canonical,review_dir}.rs`, and `src/session/` (`mod.rs`, new `identity.rs`, new `canonical.rs`, new `protocol_reload.rs`, new `retarget.rs`, `local.rs`, `viewed.rs`, `local_files.rs`, `link.rs`, `sync.rs`, `diffs.rs`, `agent_loop.rs`, `worktree_watch.rs`, `collapsed.rs`, `test_support.rs`)
- **`crates/review-store-fs`:** new `src/protocol_lock.rs`, `src/atomic.rs`, new `src/random.rs`, new `src/fingerprint.rs`, new `src/canonical/{mod,copy_merge}.rs`, new `src/private/{mod,envelopes}.rs`, new `src/pr_index.rs`, new `src/review_dir.rs`, new `src/legacy/{mod,paths,format,sweep,import}.rs`; removed `src/lock.rs`, `src/retarget.rs`, `src/format.rs`, `src/paths.rs` (their legacy readers move under `src/legacy/`); new tests `tests/{canonical_store,canonical_concurrency,private_store,legacy_migration}.rs`
- **`crates/review-workspace-git`:** new `src/address.rs`, new `src/index.rs`, new `src/scope_files.rs`, new `src/content_hash.rs`, new `src/base_fetch.rs`, `src/workspace.rs`, `src/local_ref.rs`, `src/lib.rs`
- **`crates/review-rpc`:** `src/protocol.rs`, `src/server.rs`, `src/server/agent.rs`, `src/params.rs`, `src/server/ticker/mod.rs`, tests under `tests/serve/` and `tests/rpc/`
- **`crates/ava-review`:** `src/cli/mod.rs`, new `src/commands/target.rs`, `src/commands/{mod,local,state_path,threads,reply,prepass_write,socket_client}.rs`, `src/commands/serve/mod.rs`, `src/tui_schema/` (`specs.rs`, `specs/discovery.rs`, `steps.rs`, `convert.rs`, `prefill.rs`, `tests/`), tests `tests/agent_cli.rs`, `tests/agent_cli/`, new `tests/helper_interop.rs`, new `tests/serve_identity.rs`
- **Lua:** `lua/ava-review/rpc.lua`, `lua/ava-review/init.lua`, `lua/ava-review/binary.lua`, `lua/ava-review/commands/schema/{init,predicates}.lua`, `lua/ava-review/session/{open_local,commands,events,init}.lua`, `lua/ava-review/agent/{init,command}.lua`, `lua/ava-review/views/diff/init.lua`, new `lua/ava-review/views/diff/index_buffer.lua`, `lua/ava-review/views/main_window.lua`, `lua/ava-review/tui/context.lua`, `lua/ava-review/render/threads/{init,card_header,popup_layout}.lua`, `lua/ava-review/render/panel/{init,header}.lua`, `lua/ava-review/render/statusline.lua`, `lua/ava-review/views/cheatsheet.lua`, `tests/lua/fixtures/fake_engine.sh`, specs listed per task
- **Docs:** `docs/architecture.md`, `docs/protocol.md`, `docs/decisions.md`, `README.md`, `AGENTS.md`, `crates/review-core/src/guide.rs` (the `ava-review guide` text), `docs/code-walkthroughs/2026-12-07_m5-review-protocol.md`

## Shared Test Commands

| Purpose | Command | Notes |
| --- | --- | --- |
| Focused Rust test | `cargo test -p <crate> --all-features <filter>` | Exits 0 on the untouched baseline even when the filter matches nothing |
| Full Rust tests | `cargo test --workspace --all-features` | `just test` |
| Strict lint | `cargo clippy --workspace --all-targets --all-features -- -D warnings` | `just lint` |
| Format check | `cargo fmt --all --check` | `just fmt-check`; fix with `just fmt` |
| Lua specs | `./scripts/test-lua.sh` | One spec: `nvim --headless -u NONE -i NONE -l tests/lua/<name>_spec.lua` |
| Rust palette parity | `cargo test -p ava-review --all-features tui_schema` | |
| Lua palette parity | `nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua` | |
| Everything | `just check` then `just build` | |

At the end of every task, run the focused tests, then `cargo test --workspace --all-features`, then the strict lint, then `cargo fmt --all --check`, and for any task that touches Lua, `./scripts/test-lua.sh`.

---

### Task 1: Branch, baseline, and design commit

High-risk: no

help-me-pick: implement L1 (hours=0.25 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Commit: `docs/superpowers/specs/2026-12-07-review-protocol-m5-design.md`, `docs/superpowers/plans/2026-12-07-review-protocol-m5.md`, `docs/decisions.md` (the uncommitted "Milestone 5 prompts use the shared review skills" entry only)

The coordinating chat sets the final branch name before starting a relay run.
A relay checkpoint records that name and refuses a branch rename by a worker.
If the design commit already exists, verify its scope with `git log --stat`
from the original base, confirm the branch and clean status, and run the
baseline in Step 4. Skip the initial-setup assertions and duplicate commit.

- [ ] **Step 1: Confirm the starting point**

Run:

```bash
git rev-parse HEAD
git merge-base HEAD main
git status --short
```

Expected: `HEAD` and the merge base are both `81cc5c48eb928453a69bac95ea694efe28c6f729`; status shows only ` M docs/decisions.md`, `?? docs/superpowers/specs/2026-12-07-review-protocol-m5-design.md`, and `?? docs/superpowers/plans/2026-12-07-review-protocol-m5.md`. Anything else: stop and report.

- [ ] **Step 2: Confirm the branch is `feat/review-protocol-m5`**

Run:

```bash
git branch --show-current
```

Expected: `feat/review-protocol-m5`. If it differs, report the mismatch to the coordinating chat before continuing.

- [ ] **Step 3: Verify the installer-only lockfile rewrite was restored**

Run: `git --no-pager diff --exit-code -- skills-lock.json`

Expected: exit 0. The ignored installed skills remain available.

- [ ] **Step 4: Record the green baseline**

Run: `just check && just build`
Expected: both exit 0. If not, stop and report the failing output before any change.

- [ ] **Step 5: Commit the approved design**

```bash
git add docs/superpowers/specs/2026-12-07-review-protocol-m5-design.md docs/superpowers/plans/2026-12-07-review-protocol-m5.md docs/decisions.md
git diff --cached --stat
git commit -m "docs: add milestone 5 review protocol design and plan"
```

Expected: exactly those three files are committed.

---

## Phase 1: The pure protocol crate

### Task 2: `review-protocol` crate, vendored fixtures, manifest, and sync script

High-risk: no

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** C1 (crate), C6 (dev-only validator pin), C7, spec 11.1.

**Files:**
- Create: `crates/review-protocol/Cargo.toml`, `crates/review-protocol/src/lib.rs`
- Create: `crates/review-protocol/tests/fixtures/review-protocol-v1/` (34 vendored files), `PROVENANCE.md`, `manifest.sha256`
- Create: `crates/review-protocol/tests/fixture_manifest.rs`
- Create: `scripts/review-protocol/sync-fixtures.sh`
- Modify: `Cargo.toml` (workspace dependency entries)

- [ ] **Step 1: Add the crate and workspace entries**

In the root `Cargo.toml` `[workspace.dependencies]`, add:

```toml
review-protocol = { path = "crates/review-protocol" }
# SHA-256 for M1 content hashes and canonical-file byte fingerprints.
sha2 = "0.10.9"
# Dev-only: validates the vendored Draft 2020-12 schemas against the fixtures.
# No default features: no HTTP or file resolution, so no TLS toolchain.
jsonschema = { version = "=0.64.1", default-features = false }
```

Create `crates/review-protocol/Cargo.toml`:

```toml
[package]
name = "review-protocol"
description = "The tool-agnostic review protocol (M1): addressing, documents, validators, and deltas. Pure."
version.workspace = true
edition.workspace = true
rust-version.workspace = true
license.workspace = true

[dependencies]
anyhow.workspace = true
serde.workspace = true
serde_json.workspace = true

[dev-dependencies]
jsonschema.workspace = true

[lints]
workspace = true
```

Create `crates/review-protocol/src/lib.rs`:

```rust
//! The review protocol (Milestone 1) as pure Rust: deterministic review
//! directory addressing, the v1 `threads.json` / `viewed.json` / `guide.json`
//! documents and their validators, and the typed deltas every writer applies
//! under the protocol locks. No filesystem, Git, process, or clock access.
//! See docs/architecture.md and docs/decisions.md.
```

- [ ] **Step 2: Write the sync script**

Create `scripts/review-protocol/sync-fixtures.sh` (mode `0755`):

```bash
#!/usr/bin/env bash
# Recopies the M1 review-protocol schemas and fixtures from an avandar checkout
# into crates/review-protocol/tests/fixtures/review-protocol-v1/ and regenerates
# manifest.sha256. Manual and local only: never run by `just check`.
# Usage: scripts/review-protocol/sync-fixtures.sh <avandar-checkout>
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <avandar-checkout>" >&2
  exit 2
fi
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
source_dir="$1/agent-skills/public-skills/review-protocol"
target_dir="$root/crates/review-protocol/tests/fixtures/review-protocol-v1"
if [[ ! -f "$source_dir/SPEC.md" ]]; then
  echo "error: $source_dir is not the review-protocol package" >&2
  exit 1
fi
mkdir -p "$target_dir/schemas"
cp "$source_dir"/schemas/*.schema.json "$target_dir/schemas/"
cp "$source_dir/fixtures/paths.json" "$source_dir/fixtures/invalid_expectations.json" "$target_dir/"
for kind in threads viewed guide; do
  for validity in valid invalid; do
    mkdir -p "$target_dir/$kind/$validity"
    rm -f "$target_dir/$kind/$validity"/*.json
    cp "$source_dir/fixtures/$kind/$validity"/*.json "$target_dir/$kind/$validity/"
  done
done
(
  cd "$target_dir"
  find . -type f -name '*.json' | LC_ALL=C sort | sed 's|^\./||' | while read -r path; do
    shasum -a 256 "$path"
  done > manifest.sha256
)
commit="$(git -C "$1" rev-parse HEAD)"
echo "synced from $1 at $commit; update PROVENANCE.md with that commit" >&2
```

- [ ] **Step 3: Vendor the files and write the provenance**

Run:

```bash
scripts/review-protocol/sync-fixtures.sh "$AVANDAR_CHECKOUT"
find crates/review-protocol/tests/fixtures/review-protocol-v1 -name '*.json' | wc -l
wc -l crates/review-protocol/tests/fixtures/review-protocol-v1/manifest.sha256
```

Expected: `34` JSON files (3 schemas, `paths.json`, `invalid_expectations.json`, threads 3 valid and 12 invalid, viewed 2 and 5, guide 2 and 5) and 34 manifest lines.

Create `crates/review-protocol/tests/fixtures/review-protocol-v1/PROVENANCE.md`:

```markdown
# Provenance

These files are byte-identical copies of the Milestone 1 review-protocol
package, `agent-skills/public-skills/review-protocol/` (`schemas/*.schema.json`,
`fixtures/paths.json`, `fixtures/invalid_expectations.json`, and
`fixtures/{threads,viewed,guide}/{valid,invalid}/*.json`) in the `avandar`
repository at commit `ae44e2cb5c9d0da340800f7d84cd78fba37789e9` (the package
last changed in `25ae28a8ece5cd414b375d9d3e4081084978322d`).

Never edit these files by hand. Refresh them only with
`scripts/review-protocol/sync-fixtures.sh <avandar-checkout>`, then update the
commit above. `manifest.sha256` lists one SHA-256 per file and is checked by
`crates/review-protocol/tests/fixture_manifest.rs`.
```

- [ ] **Step 4: Write the failing manifest test**

Create `crates/review-protocol/tests/fixture_manifest.rs`. The crate has no SHA-256 dependency, so the test shells out to `shasum -a 256`, the same tool the sync script uses:

```rust
//! The vendored M1 fixtures are byte-identical to the manifest: no file
//! changed, none is missing, and none is extra.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::process::Command;

fn fixture_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1")
}

fn collect_json_paths(directory: &Path, root: &Path, output: &mut BTreeSet<String>) {
    for entry in std::fs::read_dir(directory).expect("fixture dir is readable") {
        let path = entry.expect("entry is readable").path();
        if path.is_dir() {
            collect_json_paths(&path, root, output);
        } else if path.extension().is_some_and(|extension| extension == "json") {
            let relative = path.strip_prefix(root).expect("under root");
            output.insert(relative.to_string_lossy().into_owned());
        }
    }
}

#[test]
fn every_vendored_file_matches_the_manifest_and_none_is_missing_or_extra() {
    let root = fixture_root();
    let manifest = std::fs::read_to_string(root.join("manifest.sha256")).expect("manifest");
    let mut listed = BTreeSet::new();
    for line in manifest.lines() {
        let (expected_hash, path) = line.split_once("  ").expect("`<hash>  <path>` lines");
        let output = Command::new("shasum")
            .args(["-a", "256", path])
            .current_dir(&root)
            .output()
            .expect("shasum runs");
        let actual = String::from_utf8(output.stdout).expect("utf-8");
        assert_eq!(actual.split_whitespace().next(), Some(expected_hash), "{path} changed");
        listed.insert(path.to_owned());
    }
    let mut on_disk = BTreeSet::new();
    collect_json_paths(&root, &root, &mut on_disk);
    assert_eq!(listed, on_disk, "manifest and vendored files differ");
    assert_eq!(listed.len(), 34);
}
```

- [ ] **Step 5: Run it red, then green**

Run first with a deliberately broken manifest line to see the failure reason, then restore it:

```bash
backup="$(mktemp "${TMPDIR:-/tmp}/m5-manifest.XXXXXX")"
cp crates/review-protocol/tests/fixtures/review-protocol-v1/manifest.sha256 "$backup"
sed -i '' '1s/^./0/' crates/review-protocol/tests/fixtures/review-protocol-v1/manifest.sha256
cargo test -p review-protocol --test fixture_manifest
cp "$backup" crates/review-protocol/tests/fixtures/review-protocol-v1/manifest.sha256
rm "$backup"
cargo test -p review-protocol --test fixture_manifest
```

Expected: first run FAILS with `changed`; second run PASSES. Also run `cargo test -p ava-review --test dependency_rule` (PASS: the new crate is `review-*` and depends only on `serde`, `serde_json`, `anyhow`).

- [ ] **Step 6: Commit**

```bash
git add Cargo.toml Cargo.lock crates/review-protocol scripts/review-protocol/sync-fixtures.sh
git commit -m "feat(protocol): add review-protocol crate with vendored M1 fixtures"
```

---

### Task 3: Addressing keys, origin parsing, and `ReviewIdentity`

High-risk: no

help-me-pick: implement L2 (hours=3 cause=known material=unfamiliar stakes=none verified=yes)

**Spec coverage:** A1, spec 2.1, 2.3, the `ReviewIdentity` constructor of 2.3, `scopeSlug` and `pdfName`, the `paths.json` row of 11.2.

**Files:**
- Create: `crates/review-protocol/src/addressing/mod.rs`, `src/addressing/origin.rs`, `src/addressing/digits.rs`, `src/identity.rs`
- Modify: `crates/review-protocol/src/lib.rs`
- Test: `crates/review-protocol/tests/addressing_vectors.rs`, unit tests in each module

**Public seams (exact):**

```rust
// review_protocol::addressing
pub const APP_NAMESPACE: &str = "ava-review";
pub fn fnv1a_32_hex(payload: &[u8]) -> String;
pub fn slugify(value: &str, max_len: usize, fallback: &str) -> String;
pub fn is_python_whitespace(character: char) -> bool;
pub fn strip_python_whitespace(value: &str) -> &str;
pub fn resolve_state_root(xdg_state_home: Option<&Path>, home: &Path) -> PathBuf;
pub fn build_repo_key(origin_url: Option<&str>, common_git_dir: &Path) -> anyhow::Result<String>;
pub fn build_branch_key(branch: &str) -> (String, String); // (branch_slug, branch_key)
pub fn build_scope_parts(comparison: &str) -> anyhow::Result<ScopeParts>;
pub struct ScopeParts { pub comparison: String, pub scope_slug: String, pub scope_key: String, pub kind: ScopeKind }
#[serde(rename_all = "camelCase")] pub enum ScopeKind { BaseRef, Dot, Working, Staged }
// review_protocol::addressing::origin
pub fn parse_origin_owner_repo(origin_url: &str) -> Option<(String, String)>;
// review_protocol::identity
pub const PRIVATE_DIR_NAME: &str = ".ava-review";
pub struct StateRootInputs { pub xdg_state_home: Option<PathBuf>, pub home: PathBuf }
pub struct AddressInputs { pub repo_root: PathBuf, pub common_git_dir: PathBuf, pub origin_url: Option<String>, pub branch: String }
pub struct ReviewIdentity { pub state_root: PathBuf, pub repo_key: String, pub branch_key: String, pub scope_key: String,
    pub scope_slug: String, pub pdf_name: String, pub branch: String, pub comparison: String, pub scope_kind: ScopeKind,
    pub repo_root: PathBuf, pub review_dir: PathBuf }
pub fn create_review_identity_from_inputs(state: &StateRootInputs, inputs: &AddressInputs, comparison: &str) -> anyhow::Result<ReviewIdentity>;
impl ReviewIdentity { pub fn private_dir(&self) -> PathBuf; pub fn repo_bucket(&self) -> PathBuf; }
```

`ReviewIdentity`, `ScopeKind`, `StateRootInputs`, and `AddressInputs` derive `Debug, Clone, PartialEq, Eq, Serialize, Deserialize` with `#[serde(rename_all = "camelCase")]` (paths serialize as strings), because `ReviewIdentity` is pinned in the private `session.json`.

- [ ] **Step 1: Write the failing vector test**

Create `crates/review-protocol/tests/addressing_vectors.rs`:

```rust
//! Every `paths.json` vector from the vendored M1 fixtures.

use std::path::{Path, PathBuf};

use review_protocol::addressing::{origin::parse_origin_owner_repo, slugify};
use review_protocol::identity::{AddressInputs, StateRootInputs, create_review_identity_from_inputs};
use serde_json::Value;

fn load_vectors() -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/review-protocol-v1/paths.json");
    serde_json::from_str(&std::fs::read_to_string(path).expect("paths.json")).expect("json")
}

#[test]
fn slugify_cases_match() {
    for case in load_vectors()["slugifyCases"].as_array().expect("array") {
        let max_len = usize::try_from(case["maxLen"].as_u64().expect("maxLen")).expect("fits");
        let actual = slugify(case["input"].as_str().expect("input"), max_len, case["fallback"].as_str().expect("fallback"));
        assert_eq!(actual, case["expected"].as_str().expect("expected"), "{case}");
    }
}

#[test]
fn origin_url_cases_match() {
    for case in load_vectors()["originUrlCases"].as_array().expect("array") {
        let actual = parse_origin_owner_repo(case["url"].as_str().expect("url"));
        let expected = case["expected"].as_array().map(|pair| {
            (pair[0].as_str().expect("owner").to_owned(), pair[1].as_str().expect("repo").to_owned())
        });
        assert_eq!(actual, expected, "{case}");
    }
}

#[test]
fn review_path_cases_match() {
    for case in load_vectors()["reviewPathCases"].as_array().expect("array") {
        let state = StateRootInputs {
            xdg_state_home: case["xdgStateHome"].as_str().map(PathBuf::from),
            home: PathBuf::from(case["home"].as_str().expect("home")),
        };
        let inputs = AddressInputs {
            repo_root: PathBuf::from("/unused/by/the/constructor"),
            common_git_dir: PathBuf::from(case["commonGitDir"].as_str().expect("commonGitDir")),
            origin_url: case["originUrl"].as_str().map(str::to_owned),
            branch: case["branch"].as_str().expect("branch").to_owned(),
        };
        let identity = create_review_identity_from_inputs(&state, &inputs, case["comparison"].as_str().expect("comparison"))
            .expect("identity");
        let name = case["name"].as_str().expect("name");
        assert_eq!(identity.repo_key, case["expectedRepoKey"].as_str().expect("repo key"), "{name}");
        assert_eq!(identity.branch_key, case["expectedBranchKey"].as_str().expect("branch key"), "{name}");
        assert_eq!(identity.scope_key, case["expectedScopeKey"].as_str().expect("scope key"), "{name}");
        assert_eq!(identity.scope_slug, case["expectedScopeSlug"].as_str().expect("scope slug"), "{name}");
        assert_eq!(identity.pdf_name, case["expectedPdfName"].as_str().expect("pdf name"), "{name}");
        assert_eq!(identity.review_dir, PathBuf::from(case["expectedReviewDir"].as_str().expect("dir")), "{name}");
    }
}
```

Add unit tests in `src/addressing/mod.rs` and `src/addressing/origin.rs` for cases the vectors do not cover:

```rust
#[test]
fn python_strip_trims_the_python_whitespace_set_only() {
    assert_eq!(strip_python_whitespace("\u{1c}\u{1f} main\u{a0}\n"), "main");
    assert_eq!(strip_python_whitespace("\u{200b}main"), "\u{200b}main");
}

#[test]
fn the_dot_git_rule_follows_the_helper_not_the_spec_prose() {
    // A separate Git dir whose basename is not `.git` names the repo by its own basename.
    let key = build_repo_key(None, Path::new("/srv/git/widgets.git")).expect("utf-8");
    assert!(key.starts_with("_local/widgets-git-"), "{key}");
    let key = build_repo_key(None, Path::new("/work/widgets/.git")).expect("utf-8");
    assert!(key.starts_with("_local/widgets-"), "{key}");
}

#[test]
fn scope_parts_cover_the_four_scopes_and_trim_with_python_rules() {
    assert_eq!(build_scope_parts(" . ").expect("dot").scope_key, "dot");
    assert_eq!(build_scope_parts("working").expect("working").kind, ScopeKind::Working);
    assert_eq!(build_scope_parts("staged").expect("staged").scope_slug, "staged");
    let parts = build_scope_parts("\u{1c}origin/main").expect("ref");
    assert_eq!(parts.comparison, "origin/main");
    assert_eq!(parts.kind, ScopeKind::BaseRef);
    assert!(build_scope_parts(" \u{a0} ").is_err());
}

#[test]
fn a_non_utf8_common_dir_is_refused_by_name() {
    use std::os::unix::ffi::OsStrExt;
    let path = Path::new(std::ffi::OsStr::from_bytes(b"/work/\xff/.git"));
    let error = build_repo_key(None, path).expect_err("refused").to_string();
    assert!(error.contains("requires UTF-8") && error.contains("/work/"), "{error}");
}
```

In `origin.rs`:

```rust
#[test]
fn origin_parsing_uses_python_unicode_digit_and_whitespace_classes() {
    // U+0663 ARABIC-INDIC DIGIT THREE is `\d` in Python `re`.
    assert_eq!(parse_origin_owner_repo("https://host:\u{663}/octo/widgets"), Some(("octo".into(), "widgets".into())));
    // U+2028 is `\s` in Python, so it may not appear in the authority.
    assert_eq!(parse_origin_owner_repo("https://ho\u{2028}st/octo/widgets"), None);
    // userinfo may hold a colon only through the userinfo branch.
    assert_eq!(parse_origin_owner_repo("https://user:pass@host/Octo/Widgets.git"), Some(("octo".into(), "widgets".into())));
    // A URL form that matched but has three segments never falls back to SCP.
    assert_eq!(parse_origin_owner_repo("https://gitlab.com/group/sub/repo.git"), None);
    // SCP: the path after the first colon may not start with a slash.
    assert_eq!(parse_origin_owner_repo("host:/octo/widgets"), None);
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-protocol`
Expected: FAIL to compile with `unresolved import review_protocol::addressing` (and `identity`).

- [ ] **Step 3: Implement `addressing/mod.rs`**

```rust
//! Deterministic review directory addressing, ported function for function
//! from the reference helper's `addressing.py`.

pub mod digits;
pub mod origin;

use std::path::{Path, PathBuf};

use anyhow::{Result, bail};
use serde::{Deserialize, Serialize};

/// The application directory under the XDG state home.
pub const APP_NAMESPACE: &str = "ava-review";
const FNV1A_OFFSET_BASIS: u32 = 0x811c_9dc5;
const FNV1A_PRIME: u32 = 0x0100_0193;

/// What a comparison label compares, as M1 names it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ScopeKind {
    /// `<base-ref>...HEAD`.
    BaseRef,
    /// `.`: `git diff HEAD` plus untracked files.
    Dot,
    /// `working`: `git diff` plus untracked files.
    Working,
    /// `staged`: `git diff --staged`.
    Staged,
}

/// The canonical label and directory keys of one comparison.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScopeParts {
    /// The trimmed, canonical comparison label.
    pub comparison: String,
    /// `dot`, `working`, `staged`, or `at-<slug>`.
    pub scope_slug: String,
    /// The scope directory name.
    pub scope_key: String,
    /// Which of the four M1 scopes the label is.
    pub kind: ScopeKind,
}

/// 32-bit FNV-1a of `payload` as 8 lowercase hex digits (SPEC 1.2).
#[must_use]
pub fn fnv1a_32_hex(payload: &[u8]) -> String {
    let digest = payload.iter().fold(FNV1A_OFFSET_BASIS, |digest, byte| {
        (digest ^ u32::from(*byte)).wrapping_mul(FNV1A_PRIME)
    });
    format!("{digest:08x}")
}

/// Folds `value` to lowercase ASCII alphanumerics joined by single dashes,
/// truncated to `max_len`, or `fallback` when nothing remains (SPEC 1.2).
#[must_use]
pub fn slugify(value: &str, max_len: usize, fallback: &str) -> String {
    let mut slug = String::new();
    let mut was_dash = false;
    for character in value.chars() {
        let folded = character.to_ascii_lowercase();
        if folded.is_ascii_lowercase() || folded.is_ascii_digit() {
            slug.push(folded);
            was_dash = false;
        } else if !was_dash && !slug.is_empty() {
            slug.push('-');
            was_dash = true;
        }
    }
    let trimmed = slug.trim_end_matches('-');
    let truncated = if trimmed.len() > max_len { trimmed[..max_len].trim_end_matches('-') } else { trimmed };
    if truncated.is_empty() { fallback.to_owned() } else { truncated.to_owned() }
}

/// Whether Python's `str.isspace()` is true for `character`: Unicode
/// `White_Space` plus the four information separators U+001C to U+001F.
#[must_use]
pub fn is_python_whitespace(character: char) -> bool {
    character.is_whitespace() || ('\u{1c}'..='\u{1f}').contains(&character)
}

/// `value` with Python `str.strip()` applied.
#[must_use]
pub fn strip_python_whitespace(value: &str) -> &str {
    value.trim_matches(is_python_whitespace)
}

/// `<xdg>/ava-review` when `xdg_state_home` is absolute, else
/// `<home>/.local/state/ava-review` (SPEC 1.1).
#[must_use]
pub fn resolve_state_root(xdg_state_home: Option<&Path>, home: &Path) -> PathBuf {
    match xdg_state_home {
        Some(xdg) if xdg.is_absolute() => xdg.join(APP_NAMESPACE),
        _ => home.join(".local").join("state").join(APP_NAMESPACE),
    }
}
```

Continue in the same file with `build_repo_key`, `build_branch_key`, `build_scope_parts`, and the private UTF-8 guard:

```rust
/// `<owner>/<repo>` from `origin`, else `_local/<slug>-<fnv1a(common_dir)>`
/// where the slug names the common dir's parent only when the common dir's
/// own basename is exactly `.git` (the helper's rule).
pub fn build_repo_key(origin_url: Option<&str>, common_git_dir: &Path) -> Result<String> {
    if let Some((owner, repo)) = origin_url.filter(|url| !url.is_empty()).and_then(origin::parse_origin_owner_repo) {
        return Ok(format!("{owner}/{repo}"));
    }
    let common_text = require_utf8_path("the common Git directory", common_git_dir)?;
    let own_name = common_git_dir.file_name().and_then(|name| name.to_str()).unwrap_or("");
    let parent_name = common_git_dir.parent().and_then(Path::file_name).and_then(|name| name.to_str()).unwrap_or("");
    let directory_name = if own_name == ".git" && !parent_name.is_empty() { parent_name } else { own_name };
    Ok(format!("_local/{}-{}", slugify(directory_name, 32, "repo"), fnv1a_32_hex(common_text.as_bytes())))
}

/// `(branch_slug, branch_key)` with `branch_key = <slug>-<fnv1a(branch)>`.
#[must_use]
pub fn build_branch_key(branch: &str) -> (String, String) {
    let branch_slug = slugify(branch, 40, "branch");
    let branch_key = format!("{branch_slug}-{}", fnv1a_32_hex(branch.as_bytes()));
    (branch_slug, branch_key)
}

/// The canonical label, slug, and key of `comparison` (SPEC 1.4).
pub fn build_scope_parts(comparison: &str) -> Result<ScopeParts> {
    let canonical = strip_python_whitespace(comparison);
    let (scope_slug, scope_key, kind) = match canonical {
        "" => bail!("the comparison scope must not be empty"),
        "." => ("dot".to_owned(), "dot".to_owned(), ScopeKind::Dot),
        "working" => ("working".to_owned(), "working".to_owned(), ScopeKind::Working),
        "staged" => ("staged".to_owned(), "staged".to_owned(), ScopeKind::Staged),
        label => {
            let slug = format!("at-{}", slugify(label, 37, "diff"));
            let key = format!("{slug}-{}", fnv1a_32_hex(label.as_bytes()));
            (slug, key, ScopeKind::BaseRef)
        }
    };
    Ok(ScopeParts { comparison: canonical.to_owned(), scope_slug, scope_key, kind })
}

pub(crate) fn require_utf8_path<'a>(label: &str, path: &'a Path) -> Result<&'a str> {
    path.to_str().ok_or_else(|| {
        anyhow::anyhow!(
            "{label} {} is not valid UTF-8; the review protocol requires UTF-8 paths and names",
            path.to_string_lossy()
        )
    })
}
```

Note on `slugify` truncation: `trimmed[..max_len]` is safe because the slug is ASCII.

- [ ] **Step 4: Implement `addressing/digits.rs` and `addressing/origin.rs`**

Generate the Unicode `Nd` table from the local Python once (record the Unicode version in the doc comment):

```bash
python3 -c "import sys,unicodedata; starts=[c for c in range(0x110000) if unicodedata.category(chr(c))=='Nd' and unicodedata.digit(chr(c))==0]; print(unicodedata.unidata_version); print(', '.join(f'0x{c:04x}' for c in starts))"
```

`digits.rs` holds:

```rust
//! Python `re` `\d` for `str` patterns: Unicode category `Nd`. Every `Nd`
//! run is ten code points starting at a digit zero. Generated from Python's
//! `unicodedata` (Unicode <version printed above>); see Task 3 of the M5 plan.

/// Code points of every Unicode `Nd` digit zero.
const DECIMAL_DIGIT_ZERO_STARTS: &[u32] = &[ /* paste the printed list */ ];

/// Whether `character` is `\d` in a Python `str` regular expression.
#[must_use]
pub fn is_python_decimal_digit(character: char) -> bool {
    let code = u32::from(character);
    DECIMAL_DIGIT_ZERO_STARTS.iter().any(|start| (*start..*start + 10).contains(&code))
}
```

`origin.rs` reproduces `_URL_REMOTE_RE` and `_SCP_REMOTE_RE` with the backtracking outcomes spelled out:

```rust
//! `git remote get-url origin` to `(owner, repo)`, reproducing the helper's
//! two Python regular expressions (URL form first, then SCP form).

use super::digits::is_python_decimal_digit;
use super::{is_python_whitespace, strip_python_whitespace};

const URL_SCHEMES: [&str; 4] = ["ssh://", "https://", "http://", "git://"];

/// The lowercased `(owner, repo)` an origin URL names, or `None` when it does
/// not name exactly two valid segments.
#[must_use]
pub fn parse_origin_owner_repo(origin_url: &str) -> Option<(String, String)> {
    let trimmed = strip_python_whitespace(origin_url);
    if trimmed.is_empty() {
        return None;
    }
    let raw_path = match_url_remote(trimmed).or_else(|| match_scp_remote(trimmed))?;
    let without_slash = raw_path.strip_suffix('/').unwrap_or(raw_path);
    let without_git = strip_git_suffix(without_slash);
    let mut parts = without_git.split('/');
    let (owner, repo) = (parts.next()?, parts.next()?);
    if parts.next().is_some() || !is_valid_segment(owner) || !is_valid_segment(repo) {
        return None;
    }
    Some((owner.to_ascii_lowercase(), repo.to_ascii_lowercase()))
}

/// `^(?:ssh|https|http|git)://(?:[^/@\s]+@)?[^/:\s]+(?::\d+)?/(.+)$`
fn match_url_remote(text: &str) -> Option<&str> {
    let rest = URL_SCHEMES.iter().find_map(|scheme| text.strip_prefix(scheme))?;
    let slash = rest.find('/')?;
    let (authority, path) = (&rest[..slash], &rest[slash + 1..]);
    let is_authority_valid = is_host_port(authority)
        || authority.split_once('@').is_some_and(|(user, host)| !user.is_empty() && !user.chars().any(is_python_whitespace) && is_host_port(host));
    (is_authority_valid && !path.is_empty() && !path.contains('\n')).then_some(path)
}

/// `[^/:\s]+(?::\d+)?` matched against the whole text.
fn is_host_port(text: &str) -> bool {
    let (host, port) = text.split_once(':').map_or((text, None), |(host, port)| (host, Some(port)));
    let is_host_valid = !host.is_empty() && !host.chars().any(|character| character == '/' || is_python_whitespace(character));
    is_host_valid && port.is_none_or(|digits| !digits.is_empty() && digits.chars().all(is_python_decimal_digit))
}

/// `^(?:[^/@:\s]+@)?[^/:\s]+:([^/\s].*)$`
fn match_scp_remote(text: &str) -> Option<&str> {
    let colon = text.find(':')?;
    let (prefix, path) = (&text[..colon], &text[colon + 1..]);
    let is_prefix_valid = !prefix.is_empty() && !prefix.chars().any(|character| character == '/' || is_python_whitespace(character));
    let first = path.chars().next()?;
    (is_prefix_valid && first != '/' && !is_python_whitespace(first) && !path.contains('\n')).then_some(path)
}

fn strip_git_suffix(path: &str) -> &str {
    let split = path.len().saturating_sub(4);
    match (path.get(..split), path.get(split..)) {
        (Some(head), Some(tail)) if tail.eq_ignore_ascii_case(".git") => head,
        _ => path,
    }
}

fn is_valid_segment(segment: &str) -> bool {
    !matches!(segment, "" | "." | "..") && segment.bytes().all(|byte| (33..=126).contains(&byte)) && !segment.contains(['/', '\\'])
}
```

Why these shapes match Python: in the URL form, neither the optional userinfo nor the host can contain `/`, so the capture always starts after the first `/` following `scheme://`; the userinfo branch is the only way for a `:` that is not a port to appear. In the SCP form neither part before the first `:` can contain `:`, so the capture always starts after the first `:`. `.` in Python excludes only `\n`, and the input is already stripped. Python's `.lower().endswith(".git")` is equivalent to the ASCII case-insensitive check because only ASCII characters lowercase to `.`, `g`, `i`, `t`.

- [ ] **Step 5: Implement `identity.rs`**

```rust
//! The pinned address of one review: state root, keys, label, and directory.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};

use crate::addressing::{ScopeKind, build_branch_key, build_repo_key, build_scope_parts, resolve_state_root};

/// The reserved viewer-private directory name inside protocol directories.
pub const PRIVATE_DIR_NAME: &str = ".ava-review";

/// Environment inputs for the state root.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StateRootInputs {
    /// `$XDG_STATE_HOME`, used only when absolute.
    pub xdg_state_home: Option<PathBuf>,
    /// `$HOME`.
    pub home: PathBuf,
}

/// The four Git inputs `review_workspace_git::probe_review_address` returns.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AddressInputs {
    /// Canonical `git rev-parse --show-toplevel`.
    pub repo_root: PathBuf,
    /// Canonical `git rev-parse --path-format=absolute --git-common-dir`.
    pub common_git_dir: PathBuf,
    /// `git remote get-url origin`, when present and non-empty.
    pub origin_url: Option<String>,
    /// `symbolic-ref --short`, or `detached-<12 hex>`, or `detached-unborn`.
    pub branch: String,
}

/// Everything `review_store.py resolve-dir` prints, plus the scope kind and
/// repository root (spec 2.3).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewIdentity {
    /// `<xdg>/ava-review` or `~/.local/state/ava-review`.
    pub state_root: PathBuf,
    /// `<owner>/<repo>` or `_local/<slug>-<hash>`.
    pub repo_key: String,
    /// `<branch-slug>-<hash>`.
    pub branch_key: String,
    /// `dot`, `working`, `staged`, or `at-<slug>-<hash>`.
    pub scope_key: String,
    /// `dot`, `working`, `staged`, or `at-<slug>`.
    pub scope_slug: String,
    /// `<branch-slug>--<scope-slug>-walkthrough.pdf`.
    pub pdf_name: String,
    /// The branch input.
    pub branch: String,
    /// The canonical comparison label.
    pub comparison: String,
    /// The comparison's scope kind.
    pub scope_kind: ScopeKind,
    /// The repository root the identity was probed in.
    pub repo_root: PathBuf,
    /// `<state-root>/<repo-key>/<branch-key>/<scope-key>`.
    pub review_dir: PathBuf,
}

impl ReviewIdentity {
    /// `<review-dir>/.ava-review`, the viewer-private directory.
    #[must_use]
    pub fn private_dir(&self) -> PathBuf {
        self.review_dir.join(PRIVATE_DIR_NAME)
    }

    /// `<state-root>/<repo-key>`, the bucket M1 `cleanup` scans.
    #[must_use]
    pub fn repo_bucket(&self) -> PathBuf {
        self.state_root.join(&self.repo_key)
    }
}

/// Computes the identity of `comparison` from probed inputs, without Git.
pub fn create_review_identity_from_inputs(
    state: &StateRootInputs,
    inputs: &AddressInputs,
    comparison: &str,
) -> Result<ReviewIdentity> {
    let state_root = resolve_state_root(state.xdg_state_home.as_deref(), &state.home);
    let repo_key = build_repo_key(inputs.origin_url.as_deref(), &inputs.common_git_dir)?;
    let (branch_slug, branch_key) = build_branch_key(&inputs.branch);
    let scope = build_scope_parts(comparison).context("resolving the comparison scope")?;
    let review_dir = join_repo_key(&state_root, &repo_key).join(&branch_key).join(&scope.scope_key);
    Ok(ReviewIdentity {
        pdf_name: format!("{branch_slug}--{}-walkthrough.pdf", scope.scope_slug),
        state_root,
        repo_key,
        branch_key,
        scope_key: scope.scope_key,
        scope_slug: scope.scope_slug,
        branch: inputs.branch.clone(),
        comparison: scope.comparison,
        scope_kind: scope.kind,
        repo_root: inputs.repo_root.clone(),
        review_dir,
    })
}

fn join_repo_key(state_root: &Path, repo_key: &str) -> PathBuf {
    repo_key.split('/').fold(state_root.to_path_buf(), |path, segment| path.join(segment))
}
```

Add `pub mod addressing; pub mod identity;` to `lib.rs`.

- [ ] **Step 6: Run green and lint**

Run: `cargo test -p review-protocol && cargo clippy -p review-protocol --all-targets -- -D warnings`
Expected: PASS, including all 5 slugify, 9 origin, and 6 review path vectors.

- [ ] **Step 7: Commit**

```bash
git add crates/review-protocol
git commit -m "feat(protocol): port M1 addressing keys and ReviewIdentity"
```

---

### Task 4: Safe paths, timestamps, content hashes, IDs, and severity tags

High-risk: no

help-me-pick: implement L2 (hours=2 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** SPEC 2 safe paths, spec 6.4 timestamp rules and D8, 5.1 hash shape, B4 ID shapes, B6 severity tag normalization, the "Timestamps and paths" row of 11.2, C6 (moving `format_unix_seconds_to_iso8601`).

**Files:**
- Create: `crates/review-protocol/src/{paths,timestamp,content_hash,ids,severity_tag}.rs`
- Modify: `crates/review-protocol/src/lib.rs`
- Modify: `crates/ava-review/src/commands/socket_client.rs` (delete `format_unix_seconds_to_iso8601` and its test; callers use `review_protocol::timestamp::format_unix_seconds_to_rfc3339`), `crates/ava-review/Cargo.toml` (add `review-protocol.workspace = true`)

**Public seams (exact):**

```rust
pub fn review_protocol::paths::is_safe_repo_path(path: &str) -> bool;
pub struct review_protocol::timestamp::Instant { pub unix_seconds: i64, pub nanos: u32 } // Ord
pub fn review_protocol::timestamp::parse_timestamp(value: &str) -> Option<Instant>;
pub fn review_protocol::timestamp::is_valid_timestamp(value: &str) -> bool;
pub fn review_protocol::timestamp::format_unix_seconds_to_rfc3339(seconds: u64) -> String;
pub enum review_protocol::content_hash::ContentHash { Deleted, Sha256(String) } // serde as "deleted" / "sha256:<64 hex>"
pub fn ContentHash::from_sha256_hex(hex: &str) -> Option<ContentHash>;
pub const review_protocol::ids::THREAD_ID_PREFIX: &str = "thr"; pub const MESSAGE_ID_PREFIX: &str = "msg";
pub trait review_protocol::ids::IdSupplier { fn next_hex12(&mut self) -> String; }
pub fn review_protocol::ids::build_protocol_id(prefix: &str, hex12: &str) -> String;
pub fn review_protocol::severity_tag::split_leading_severity_tag(body: &str) -> (Option<Severity>, String);
```

(`Severity` belongs to the threads document. Create `src/documents/mod.rs` and `src/documents/threads.rs` in this task holding only the `Severity` enum (`critical`, `high`, `medium`, `low`, `nit`, serialized lowercase); Task 5 adds the rest of that module.)

- [ ] **Step 1: Write the failing unit tests**

`paths.rs`:

```rust
#[test]
fn safe_paths_refuse_every_m1_case_including_any_case_of_dot_git() {
    for bad in ["", "/a", "a/", "a//b", "a\\b", "a\u{0}b", "a\rb", "a\nb", ".", "..", "a/./b", "a/../b", ".git", "a/.GIT/b", ".Git"] {
        assert!(!is_safe_repo_path(bad), "{bad:?}");
    }
    for good in ["a", "src/a.rs", ".github/x.yml", "a.git", "dir/.gitignore"] {
        assert!(is_safe_repo_path(good), "{good:?}");
    }
}
```

`timestamp.rs`:

```rust
#[test]
fn timestamps_follow_the_schema_pattern_and_real_calendar_values() {
    for good in ["2026-12-07T10:00:00Z", "2024-02-29T23:59:59+23:59", "2026-12-07T10:00:00.123456789123Z", "2026-12-07T10:00:00-05:00"] {
        assert!(is_valid_timestamp(good), "{good}");
    }
    for bad in ["2026-12-06 12:00:00", "2025-02-29T00:00:00Z", "2026-12-07T24:00:00Z", "2026-12-07T10:60:00Z",
                "2026-12-07T10:00:60Z", "2026-12-07T10:00:00+24:00", "2026-12-07T10:00:00", "2026-12-07T10:00:00Z\n",
                "\u{663}026-12-07T10:00:00Z", "2026-12-07T10:00:00.Z"] {
        assert!(!is_valid_timestamp(bad), "{bad:?}");
    }
}

#[test]
fn instants_order_across_offsets_and_fractions() {
    let earlier = parse_timestamp("2026-12-07T10:00:00.5+01:00").expect("valid");
    let later = parse_timestamp("2026-12-07T09:00:00.6Z").expect("valid");
    assert!(earlier < later);
}

#[test]
fn formatting_emits_whole_second_utc() {
    assert_eq!(format_unix_seconds_to_rfc3339(0), "1970-01-01T00:00:00Z");
    assert_eq!(format_unix_seconds_to_rfc3339(1_765_100_000), "2025-12-07T09:33:20Z");
}
```

`content_hash.rs`:

```rust
#[test]
fn content_hashes_round_trip_and_refuse_bad_shapes() {
    let hash = ContentHash::from_sha256_hex(&"a".repeat(64)).expect("valid");
    assert_eq!(serde_json::to_string(&hash).unwrap(), format!("\"sha256:{}\"", "a".repeat(64)));
    assert_eq!(serde_json::from_str::<ContentHash>("\"deleted\"").unwrap(), ContentHash::Deleted);
    let uppercase = format!("\"sha256:{}\"", "A".repeat(64));
    for bad in ["\"md5:1234\"", "\"sha256:ABC\"", uppercase.as_str()] {
        assert!(serde_json::from_str::<ContentHash>(bad).is_err(), "{bad}");
    }
}
```

`ids.rs` and `severity_tag.rs`:

```rust
#[test]
fn protocol_ids_are_prefix_and_twelve_lowercase_hex() {
    assert_eq!(build_protocol_id(THREAD_ID_PREFIX, "0a1b2c3d4e5f"), "thr-0a1b2c3d4e5f");
}

#[test]
fn a_leading_severity_tag_becomes_the_field_and_leaves_the_body() {
    assert_eq!(split_leading_severity_tag("[high] Off by one."), (Some(Severity::High), "Off by one.".to_owned()));
    assert_eq!(split_leading_severity_tag("  [NIT]   rename"), (Some(Severity::Nit), "rename".to_owned()));
    assert_eq!(split_leading_severity_tag("[blocker] x"), (None, "[blocker] x".to_owned()));
    assert_eq!(split_leading_severity_tag("no tag [low]"), (None, "no tag [low]".to_owned()));
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-protocol`
Expected: FAIL to compile (`cannot find function is_safe_repo_path`, etc.).

- [ ] **Step 3: Implement**

`paths.rs` mirrors `addressing.is_safe_repo_path` exactly:

```rust
/// Whether `path` is a safe POSIX repo-relative file path (SPEC 2).
#[must_use]
pub fn is_safe_repo_path(path: &str) -> bool {
    if path.is_empty() || path.starts_with('/') || path.ends_with('/') || path.contains(['\\', '\0', '\r', '\n']) {
        return false;
    }
    path.split('/').all(|segment| !matches!(segment, "" | "." | "..") && !segment.eq_ignore_ascii_case(".git"))
}
```

`timestamp.rs`: hand-parse `YYYY-MM-DDTHH:MM:SS[.d+](Z|±HH:MM)` with ASCII digits only (the schema's ECMA `\d`), check month 1 to 12, day against `days_in_month(year, month)` (Gregorian leap rule), hour 0 to 23, minute and second 0 to 59, offset hour 0 to 23 and minute 0 to 59; convert to `Instant` with `days_from_civil` (Howard Hinnant's algorithm, as the existing `format_unix_seconds_to_iso8601` does in reverse) minus the offset, keeping at most 9 fraction digits as `nanos`. `format_unix_seconds_to_rfc3339` moves the body of `crates/ava-review/src/commands/socket_client.rs::format_unix_seconds_to_iso8601` unchanged and is re-used by the old call sites. Keep each function under 45 lines by splitting `parse_date`, `parse_time`, `parse_offset`, `days_from_civil`.

`content_hash.rs`:

```rust
/// `viewed.json` `contentHash`: `"deleted"` or `"sha256:<64 lowercase hex>"`
/// (`null` is `Option::None` at the use site).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ContentHash {
    /// The path does not exist following symlinks.
    Deleted,
    /// SHA-256 of the raw bytes or of the symlink target text, 64 lowercase hex.
    Sha256(String),
}
```

with `Serialize` writing `deleted` or `sha256:<hex>` and `Deserialize` accepting exactly those shapes (`from_sha256_hex` requires 64 chars of `[0-9a-f]`).

`ids.rs`:

```rust
/// Supplies fresh 12-lowercase-hex suffixes; the store backs it with
/// `/dev/urandom`, tests with a counter.
pub trait IdSupplier {
    /// The next 12 lowercase hex characters.
    fn next_hex12(&mut self) -> String;
}
```

`severity_tag.rs` trims leading Python whitespace, matches `[critical]`, `[high]`, `[medium]`, `[low]`, or `[nit]` ASCII case-insensitively at the start, and returns the remaining body with leading Python whitespace trimmed.

- [ ] **Step 4: Move the timestamp formatter**

Replace every use of `socket_client::format_unix_seconds_to_iso8601` with `review_protocol::timestamp::format_unix_seconds_to_rfc3339` (find them with `rg -n format_unix_seconds_to_iso8601 crates`) and delete the old function and its test.

- [ ] **Step 5: Run green**

Run: `cargo test -p review-protocol && cargo test -p ava-review --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add crates/review-protocol crates/ava-review/src/commands/socket_client.rs crates/ava-review/Cargo.toml Cargo.lock
git commit -m "feat(protocol): add safe paths, RFC 3339 timestamps, content hashes, IDs, and severity tags"
```

---

### Task 5: v1 documents, validators, fixture conformance, and schema parity

High-risk: no

help-me-pick: implement L2 (hours=3 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** spec 6.2 (order-preserving `files`), 6.4 (validators and diagnostic substrings), C5 detection, C7, the "Schemas" and "Schema parity" rows of 11.2, and the acceptance criterion on fixtures.

**Files:**
- Create: `crates/review-protocol/src/documents/{mod,threads,viewed,viewed_order}.rs`, `src/codec.rs`, `src/validate/{mod,envelope,threads,viewed,guide}.rs`
- Test: `crates/review-protocol/tests/document_conformance.rs`, `crates/review-protocol/tests/schema_parity.rs`

**Public seams (exact):**

```rust
// documents::threads
pub struct ThreadsDocument { pub version: u64, pub threads: Vec<ProtocolThread> }
pub struct ProtocolThread { pub id: String, pub anchor: ProtocolAnchor, pub state: ProtocolThreadState, pub outdated: bool,
    pub category: Category, #[serde(default, skip_serializing_if = "Option::is_none")] pub severity: Option<Severity>,
    pub messages: Vec<ProtocolMessage> }
pub struct ProtocolAnchor { pub file: Option<String>, pub kind: ProtocolAnchorKind, pub side: ProtocolSide,
    pub start: Option<u64>, pub end: Option<u64>, pub commit: Option<String>, pub snapshot: Option<String> }
pub enum ProtocolAnchorKind { Line, Range, File, Diff }      // lowercase
pub enum ProtocolSide { Left, Right }                        // "LEFT" / "RIGHT"
pub enum ProtocolThreadState { Open, Resolved }              // lowercase
pub enum Category { Comment, Finding, Explainer }            // lowercase
pub enum Severity { Critical, High, Medium, Low, Nit }       // lowercase
pub enum AuthorRole { Human, Agent }                         // lowercase
pub struct ProtocolMessage { pub id: String, pub author: String, pub author_role: AuthorRole, pub body: String,
    pub created_at: String, pub updated_at: String }         // camelCase
// documents::viewed
pub struct ViewedDocument { pub version: u64, pub files: ViewedFiles }
pub struct ViewedFiles(Vec<(String, ViewedEntry)>);          // order-preserving map
impl ViewedFiles { pub fn get(&self, path: &str) -> Option<&ViewedEntry>; pub fn insert(&mut self, path: String, entry: ViewedEntry);
    pub fn remove(&mut self, path: &str) -> Option<ViewedEntry>; pub fn iter(&self) -> impl Iterator<Item = (&str, &ViewedEntry)>; pub fn len(&self) -> usize; }
pub struct ViewedEntry { pub state: ViewedStateValue, pub content_hash: Option<ContentHash>, pub updated_at: String, pub source: ViewedSource }
pub enum ViewedStateValue { Viewed, Unviewed, Dismissed }    // SCREAMING_SNAKE_CASE
pub enum ViewedSource { Local, Github }                      // lowercase
// codec
pub enum DecodeOutcome<T> { Document(T), Corrupt(String), Newer(u64) }
pub fn decode_threads_bytes(bytes: &[u8]) -> DecodeOutcome<ThreadsDocument>;
pub fn decode_viewed_bytes(bytes: &[u8]) -> DecodeOutcome<ViewedDocument>;
pub fn encode_threads_document(document: &ThreadsDocument) -> anyhow::Result<Vec<u8>>;   // validates first
pub fn encode_viewed_document(document: &ViewedDocument) -> anyhow::Result<Vec<u8>>;
// validate
pub enum DocumentKind { Threads, Viewed, Guide }
pub enum EnvelopeStatus { Supported, Invalid(String), Newer(u64) }
pub fn check_envelope_version(value: &serde_json::Value) -> EnvelopeStatus;
pub fn validate_document(kind: DocumentKind, value: &serde_json::Value) -> Vec<String>;
```

`ViewedFiles` deserializes through a `serde::de::Visitor::visit_map` that keeps first-occurrence position and last-occurrence value for duplicate keys (Python `dict` semantics), and serializes in its stored order. `encode_*` produce `serde_json::to_vec_pretty` output (2-space indent) plus one `\n`. Ava Review's bytes are not byte-identical to Python's `json.dumps` (Python escapes non-ASCII); both are valid v1 documents.

- [ ] **Step 1: Write the failing conformance test**

Create `crates/review-protocol/tests/document_conformance.rs`:

```rust
//! Every vendored valid fixture passes and every invalid fixture fails with
//! its expected diagnostic substring (spec 11.2 "Schemas").

use std::path::{Path, PathBuf};

use review_protocol::validate::{DocumentKind, EnvelopeStatus, check_envelope_version, validate_document};
use serde_json::Value;

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1")
}

fn read_json(path: &Path) -> Value {
    serde_json::from_str(&std::fs::read_to_string(path).expect("readable")).expect("json")
}

fn kind_from_name(name: &str) -> DocumentKind {
    match name {
        "threads" => DocumentKind::Threads,
        "viewed" => DocumentKind::Viewed,
        _ => DocumentKind::Guide,
    }
}

/// Envelope errors first (a newer version is reported as `version <n>`),
/// then the cross-field validator, as the helper's read path does.
fn collect_diagnostics(kind: DocumentKind, value: &Value) -> Vec<String> {
    match check_envelope_version(value) {
        EnvelopeStatus::Newer(version) => vec![format!("file uses format version {version}")],
        EnvelopeStatus::Invalid(message) => vec![message],
        EnvelopeStatus::Supported => validate_document(kind, value),
    }
}

#[test]
fn every_valid_fixture_validates() {
    for kind in ["threads", "viewed", "guide"] {
        for entry in std::fs::read_dir(root().join(kind).join("valid")).expect("dir") {
            let path = entry.expect("entry").path();
            let diagnostics = collect_diagnostics(kind_from_name(kind), &read_json(&path));
            assert!(diagnostics.is_empty(), "{}: {diagnostics:?}", path.display());
        }
    }
}

#[test]
fn every_invalid_fixture_fails_with_its_expected_substring() {
    let expectations = read_json(&root().join("invalid_expectations.json"));
    for (kind, cases) in expectations.as_object().expect("object") {
        for (file_name, expected) in cases.as_object().expect("object") {
            let path = root().join(kind).join("invalid").join(file_name);
            let diagnostics = collect_diagnostics(kind_from_name(kind), &read_json(&path)).join("; ");
            let substring = expected.as_str().expect("string");
            assert!(diagnostics.contains(substring), "{kind}/{file_name}: expected {substring:?} in {diagnostics:?}");
        }
    }
}

#[test]
fn guide_validation_covers_duplicates_and_unsafe_paths() {
    let base = root().join("guide/invalid");
    for (file_name, substring) in [("duplicate-file-path.json", "duplicate file path"), ("duplicate-group-number.json", "duplicate group number"), ("unsafe-path.json", "safe repo-relative path")] {
        let diagnostics = validate_document(DocumentKind::Guide, &read_json(&base.join(file_name))).join("; ");
        assert!(diagnostics.contains(substring), "{file_name}: {diagnostics}");
    }
}
```

Add codec unit tests in `src/codec.rs`:

```rust
#[test]
fn viewed_files_keep_disk_order_and_resolve_duplicates_like_python() {
    let bytes = br#"{"version":1,"files":{
        "b.rs":{"state":"VIEWED","contentHash":null,"updatedAt":"2026-12-07T10:00:00Z","source":"local"},
        "a.rs":{"state":"UNVIEWED","contentHash":null,"updatedAt":"2026-12-07T10:00:00Z","source":"local"},
        "b.rs":{"state":"DISMISSED","contentHash":"deleted","updatedAt":"2026-12-07T11:00:00Z","source":"github"}}}"#;
    let DecodeOutcome::Document(document) = decode_viewed_bytes(bytes) else { panic!("decodes") };
    let order: Vec<&str> = document.files.iter().map(|(path, _)| path).collect();
    assert_eq!(order, ["b.rs", "a.rs"]);
    assert_eq!(document.files.get("b.rs").expect("b").state, ViewedStateValue::Dismissed);
}

#[test]
fn newer_and_corrupt_bytes_are_classified_not_rewritten() {
    assert!(matches!(decode_threads_bytes(br#"{"version":2,"threads":[]}"#), DecodeOutcome::Newer(2)));
    assert!(matches!(decode_threads_bytes(br#"{"threads":[]}"#), DecodeOutcome::Corrupt(message) if message.contains("version")));
    assert!(matches!(decode_threads_bytes(b"{not json"), DecodeOutcome::Corrupt(_)));
    assert!(matches!(decode_threads_bytes(br#"{"version":0,"threads":[]}"#), DecodeOutcome::Corrupt(message) if message.contains("version 0")));
}

#[test]
fn encoding_is_pretty_two_space_json_with_one_trailing_newline() {
    let bytes = encode_threads_document(&ThreadsDocument { version: 1, threads: Vec::new() }).expect("valid");
    assert_eq!(String::from_utf8(bytes).unwrap(), "{\n  \"version\": 1,\n  \"threads\": []\n}\n");
}
```

- [ ] **Step 2: Write the failing schema parity test (dev-only validator)**

Create `crates/review-protocol/tests/schema_parity.rs`. The layer table below was measured against `jsonschema 0.64.1` with format checking on during planning; the test pins it:

```rust
//! The vendored Draft 2020-12 schemas accept every valid fixture, and each
//! invalid fixture fails at the layer that defines its rule: the schema for
//! structural constraints, the Rust validator for cross-field invariants.

use std::path::{Path, PathBuf};

use review_protocol::validate::{DocumentKind, validate_document};
use serde_json::Value;

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1")
}

fn read_json(path: &Path) -> Value {
    serde_json::from_str(&std::fs::read_to_string(path).expect("readable")).expect("json")
}

fn build_validator(kind: &str) -> jsonschema::Validator {
    let schema = read_json(&root().join("schemas").join(format!("{kind}.schema.json")));
    jsonschema::draft202012::options().should_validate_formats(true).build(&schema).expect("schema compiles")
}

/// Invalid fixtures the schema itself rejects.
const SCHEMA_LAYER: &[(&str, &str)] = &[
    ("threads", "diff-anchor-with-file.json"), ("threads", "empty-body.json"), ("threads", "file-anchor-with-lines.json"),
    ("threads", "future-version.json"), ("threads", "invalid-timestamp.json"), ("threads", "missing-version.json"),
    ("threads", "unknown-property.json"), ("threads", "unsafe-path.json"),
    ("viewed", "bad-content-hash.json"), ("viewed", "bad-state.json"), ("viewed", "future-version.json"),
    ("viewed", "unknown-property.json"), ("viewed", "unsafe-path.json"),
    ("guide", "future-version.json"), ("guide", "unknown-property.json"), ("guide", "unsafe-path.json"),
];

/// Invalid fixtures the schema accepts and only the cross-field validator rejects.
const CROSS_FIELD_LAYER: &[(&str, &str, DocumentKind)] = &[
    ("threads", "duplicate-message-id.json", DocumentKind::Threads), ("threads", "duplicate-thread-id.json", DocumentKind::Threads),
    ("threads", "line-mismatched-bounds.json", DocumentKind::Threads), ("threads", "reversed-range.json", DocumentKind::Threads),
    ("guide", "duplicate-file-path.json", DocumentKind::Guide), ("guide", "duplicate-group-number.json", DocumentKind::Guide),
];

#[test]
fn the_schemas_accept_every_valid_fixture_with_format_checking() {
    for kind in ["threads", "viewed", "guide"] {
        let validator = build_validator(kind);
        for entry in std::fs::read_dir(root().join(kind).join("valid")).expect("dir") {
            let path = entry.expect("entry").path();
            let errors: Vec<String> = validator.iter_errors(&read_json(&path)).map(|error| error.to_string()).collect();
            assert!(errors.is_empty(), "{}: {errors:?}", path.display());
        }
    }
}

#[test]
fn schema_layer_fixtures_fail_the_schema() {
    for (kind, file_name) in SCHEMA_LAYER {
        let instance = read_json(&root().join(kind).join("invalid").join(file_name));
        assert!(!build_validator(kind).is_valid(&instance), "{kind}/{file_name} should fail the schema");
    }
}

#[test]
fn cross_field_fixtures_pass_the_schema_and_fail_the_rust_validator() {
    for (kind, file_name, document_kind) in CROSS_FIELD_LAYER {
        let instance = read_json(&root().join(kind).join("invalid").join(file_name));
        assert!(build_validator(kind).is_valid(&instance), "{kind}/{file_name} is structurally valid");
        assert!(!validate_document(*document_kind, &instance).is_empty(), "{kind}/{file_name} needs a cross-field error");
    }
}

#[test]
fn every_invalid_fixture_is_classified_in_exactly_one_layer() {
    let expectations = read_json(&root().join("invalid_expectations.json"));
    let total: usize = expectations.as_object().expect("object").values().map(|cases| cases.as_object().expect("object").len()).sum();
    assert_eq!(SCHEMA_LAYER.len() + CROSS_FIELD_LAYER.len(), total);
}
```

- [ ] **Step 3: Run red**

Run: `cargo test -p review-protocol --test document_conformance --test schema_parity`
Expected: FAIL to compile (`unresolved import review_protocol::validate`).

- [ ] **Step 4: Implement the validators from `schema_validation.py`**

Port the helper's validators value by value, keeping its diagnostic text so every substring in `invalid_expectations.json` appears:

| Helper function | Rust function | Diagnostics kept verbatim |
| --- | --- | --- |
| `check_envelope_version` | `validate::envelope::check_envelope_version` | `missing or non-integer 'version' field (expected 1)`, `unsupported format version {n} (expected 1)`; a newer version returns `Newer(n)`, rendered by callers as `file uses format version {n}, but this tool supports up to version 1 (upgrade before writing)` |
| `_check_allowed_keys` | `validate::check_allowed_keys` | `{where}: unknown field '{key}'` |
| `_validate_anchor`, `_validate_anchor_bounds` | `validate::threads::validate_anchor` | `must be null for 'diff' anchor`, `must be a safe repo-relative path`, `start and end must be null for '{kind}' anchor`, `must be positive integers`, `must equal start ({start}) for 'line' anchor`, `start: must be strictly less than end for 'range' anchor`, commit `must be null or 40/64 lowercase hex chars` |
| `_validate_message` | `validate::threads::validate_message` | `duplicate message id '{id}'`, `body: must be a non-empty string`, `must be a valid ISO-8601 timestamp with timezone`, `authorRole: must be 'human' or 'agent'` |
| `_validate_thread`, `validate_threads_document` | `validate::threads::validate_threads` | `duplicate thread id '{id}'`, `category: must be one of`, `severity: must be null or one of` |
| `validate_viewed_document` | `validate::viewed::validate_viewed` | `key must be a safe repo-relative path`, `state: must be one of`, `contentHash: must be null, 'deleted', or 'sha256:<64-hex>'`, `updatedAt: must be a valid ISO-8601 timestamp with timezone`, `source: must be 'local' or 'github'` |
| `validate_guide_document` | `validate::guide::validate_guide` | `duplicate group number {n}`, `duplicate file path '{path}'`, `must be a safe repo-relative path` |

Rules: `is_nonempty_str` uses `strip_python_whitespace(value).is_empty()` to reject whitespace-only bodies; timestamps use Task 4's `is_valid_timestamp`; commits accept `[0-9a-f]{40}` or `{64}`; `is_positive_int` rejects booleans and non-integers. Keep each validator under 45 lines by splitting per field group.

`codec::decode_*_bytes`: UTF-8 check, `serde_json::from_slice::<Value>` (a parse error is `Corrupt("invalid JSON at line L col C: msg")`), `check_envelope_version`, `validate_document`, then `serde_json::from_slice::<ThreadsDocument>` (or `ViewedDocument`) for typed access. Joined diagnostics become `Corrupt`. `encode_*` validates its own output through `validate_document` and fails on any diagnostic.

- [ ] **Step 5: Run green**

Run: `cargo test -p review-protocol && cargo clippy -p review-protocol --all-targets -- -D warnings`
Expected: PASS, including 16 schema-layer and 6 cross-field fixtures.

- [ ] **Step 6: Commit**

```bash
git add crates/review-protocol
git commit -m "feat(protocol): add v1 documents, M1 validators, and fixture conformance tests"
```

---

### Task 6: Pure canonical deltas and copy-merge

High-risk: yes

help-me-pick: implement L4 (hours=3 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** C2 (typed per-operation deltas), spec 4.3 (anchor normalization, CAS re-anchoring), 4.6 (operation table), 5.3 to 5.5 (viewed writes and CAS), 6.2 ("without dropping or reordering unrelated entries"), A6 steps 4 and 5, D2, B4 collision regeneration.

**Files:**
- Create: `crates/review-protocol/src/delta/{mod,threads,viewed,merge}.rs`
- Test: `crates/review-protocol/tests/deltas.rs`

**Public seams (exact):**

```rust
// delta::threads
pub enum ThreadsDelta {
    CreateThreads(Vec<ThreadDraft>),
    AppendMessage { thread_id: String, message: MessageDraft },
    EditMessage { message_id: String, body: String },
    DeleteMessage { message_id: String },
    SetState { thread_id: String, state: ProtocolThreadState },
    UpdateAnchors(Vec<AnchorCas>),
    RenameFile { from: String, to: String },
    ImportThreads(Vec<ProtocolThread>),
}
pub struct ThreadDraft { pub id: Option<String>, pub anchor: ProtocolAnchor, pub outdated: bool, pub category: Category,
    pub severity: Option<Severity>, pub messages: Vec<MessageDraft> }
pub struct MessageDraft { pub id: Option<String>, pub author: String, pub author_role: AuthorRole, pub body: String,
    pub created_at: Option<String>, pub updated_at: Option<String> }
pub struct AnchorCas { pub thread_id: String, pub expected_anchor: ProtocolAnchor, pub expected_outdated: bool,
    pub anchor: ProtocolAnchor, pub outdated: bool }
pub struct AppliedThreads { pub document: ThreadsDocument, pub created_thread_ids: Vec<String>,
    pub created_message_ids: Vec<String>, pub skipped_thread_ids: Vec<String>, pub divergent_thread_ids: Vec<String> }
pub fn normalize_protocol_anchor(anchor: ProtocolAnchor) -> anyhow::Result<ProtocolAnchor>;
pub fn apply_threads_delta(document: ThreadsDocument, delta: &ThreadsDelta, ids: &mut dyn IdSupplier, now: &str) -> anyhow::Result<AppliedThreads>;
// delta::viewed
pub enum ViewedDelta { Set(Vec<(String, ViewedEntry)>), CompareAndSet(Vec<ViewedCas>), RenameKeys(Vec<(String, String)>), InsertMissing(Vec<(String, ViewedEntry)>) }
pub struct ViewedCas { pub path: String, pub expected: Option<ViewedEntry>, pub entry: ViewedEntry }
pub struct AppliedViewed { pub document: ViewedDocument, pub skipped_paths: Vec<String> }
pub fn apply_viewed_delta(document: ViewedDocument, delta: &ViewedDelta) -> anyhow::Result<AppliedViewed>;
// delta::merge
pub struct ThreadsMerge { pub document: ThreadsDocument, pub divergent_thread_ids: Vec<String> }
pub fn merge_threads_documents(target: ThreadsDocument, source: &ThreadsDocument, verified_left_thread_ids: Option<&BTreeSet<String>>) -> ThreadsMerge;
pub fn merge_viewed_documents(target: ViewedDocument, source: &ViewedDocument) -> ViewedDocument;
```

Rules the code must implement (each gets a test):

| Delta | Rule |
| --- | --- |
| `CreateThreads` | Normalize each anchor (`range` with `start == end` becomes `line`; `start > end` is refused; `file` and `diff` default `side` to `RIGHT` and null bounds; `diff` forces `file: null`). Missing IDs get `thr-`/`msg-` from `ids`, regenerated while they collide with any existing thread or message ID. `createdAt`/`updatedAt` default to `now` (message `updatedAt` defaults to its `createdAt`). New threads append. |
| `AppendMessage` | Missing thread fails with `the thread {id} was removed by another tool`. Appends one message with a fresh `msg-` ID. |
| `EditMessage` | Replace `body`, set `updatedAt = now`. Missing message fails with `the message {id} was removed by another tool`. |
| `DeleteMessage` | Remove the message; removing the last one removes the thread. Missing message fails as above. |
| `SetState` | Set `state`. Missing thread fails as above. |
| `UpdateAnchors` | Apply each update only when the stored anchor and `outdated` equal the expected values; otherwise record the ID in `skipped_thread_ids` (the external edit wins). A missing thread is also skipped. |
| `RenameFile` | Rewrite `anchor.file` from `from` to `to` for every thread anchored there. |
| `ImportThreads` | Append threads whose ID is absent, drop identical duplicates, keep the existing copy of a divergent duplicate and report it in `divergent_thread_ids`. IDs are never renumbered. |
| `Set` | Insert or replace entries; existing keys keep their position, new keys append. |
| `CompareAndSet` | Apply only when the current entry equals `expected` (`None` means absent); otherwise record the path in `skipped_paths`. |
| `RenameKeys` | Move an entry from `from` to `to` in place (position kept); a missing `from` is a no-op; an existing `to` is replaced. |
| `InsertMissing` | Insert only absent keys (legacy import). |
| `merge_threads_documents` | Target threads stay in order; source threads with an absent ID append; identical duplicates drop; divergent duplicates keep the target and are reported. When `verified_left_thread_ids` is `Some`, every copied `LEFT` `line` or `range` thread whose ID is not in the set is marked `outdated` (D2). `None` means the base did not change. |
| `merge_viewed_documents` | Per path, the entry with the newer `updatedAt` (compared with `parse_timestamp`, an unparseable value counting as oldest) wins, the target on a tie; target key order kept, new keys appended. |

Every apply validates the resulting document with `validate_document` and fails on any diagnostic, so an invalid result never reaches a writer.

- [ ] **Step 1: Write the failing delta tests**

Create `crates/review-protocol/tests/deltas.rs` with a counter supplier and builders:

```rust
//! The typed canonical deltas and the link copy-merge.

use std::collections::BTreeSet;

use review_protocol::delta::merge::{merge_threads_documents, merge_viewed_documents};
use review_protocol::delta::threads::{AnchorCas, MessageDraft, ThreadDraft, ThreadsDelta, apply_threads_delta};
use review_protocol::delta::viewed::{ViewedCas, ViewedDelta, apply_viewed_delta};
use review_protocol::documents::threads::*;
use review_protocol::documents::viewed::*;
use review_protocol::ids::IdSupplier;

struct CounterIds(u64);
impl IdSupplier for CounterIds {
    fn next_hex12(&mut self) -> String {
        self.0 += 1;
        format!("{:012x}", self.0)
    }
}

/// Always returns the same suffix first, to force a collision.
struct CollidingIds(Vec<String>);
impl IdSupplier for CollidingIds {
    fn next_hex12(&mut self) -> String {
        self.0.remove(0)
    }
}

const NOW: &str = "2026-12-07T10:00:00Z";

fn line_anchor(file: &str, side: ProtocolSide, line: u64) -> ProtocolAnchor {
    ProtocolAnchor { file: Some(file.into()), kind: ProtocolAnchorKind::Line, side, start: Some(line), end: Some(line), commit: None, snapshot: Some("x".into()) }
}

fn human(body: &str) -> MessageDraft {
    MessageDraft { id: None, author: "octo".into(), author_role: AuthorRole::Human, body: body.into(), created_at: None, updated_at: None }
}

fn draft(anchor: ProtocolAnchor) -> ThreadDraft {
    ThreadDraft { id: None, anchor, outdated: false, category: Category::Comment, severity: None, messages: vec![human("why?")] }
}

fn empty() -> ThreadsDocument {
    ThreadsDocument { version: 1, threads: Vec::new() }
}

fn create(document: ThreadsDocument, drafts: Vec<ThreadDraft>) -> ThreadsDocument {
    apply_threads_delta(document, &ThreadsDelta::CreateThreads(drafts), &mut CounterIds(0), NOW).expect("applies").document
}

#[test]
fn created_threads_get_protocol_ids_and_a_range_of_one_line_becomes_a_line() {
    let mut anchor = line_anchor("a.rs", ProtocolSide::Right, 3);
    anchor.kind = ProtocolAnchorKind::Range;
    let applied = apply_threads_delta(empty(), &ThreadsDelta::CreateThreads(vec![draft(anchor)]), &mut CounterIds(0), NOW).expect("applies");
    let thread = &applied.document.threads[0];
    assert_eq!(thread.id, "thr-000000000001");
    assert_eq!(thread.messages[0].id, "msg-000000000002");
    assert_eq!(thread.anchor.kind, ProtocolAnchorKind::Line);
    assert_eq!(thread.messages[0].created_at, NOW);
}

#[test]
fn a_colliding_id_is_regenerated() {
    let existing = create(empty(), vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))]);
    let mut ids = CollidingIds(vec!["000000000001".into(), "00000000000a".into(), "00000000000b".into()]);
    let applied = apply_threads_delta(existing, &ThreadsDelta::CreateThreads(vec![draft(line_anchor("b.rs", ProtocolSide::Right, 2))]), &mut ids, NOW).expect("applies");
    assert_eq!(applied.created_thread_ids, ["thr-00000000000a"]);
}

#[test]
fn a_reversed_range_is_refused() {
    let mut anchor = line_anchor("a.rs", ProtocolSide::Right, 5);
    anchor.kind = ProtocolAnchorKind::Range;
    anchor.end = Some(2);
    let error = apply_threads_delta(empty(), &ThreadsDelta::CreateThreads(vec![draft(anchor)]), &mut CounterIds(0), NOW).expect_err("refused");
    assert!(error.to_string().contains("start"), "{error}");
}

#[test]
fn appending_to_a_removed_thread_names_the_other_tool() {
    let delta = ThreadsDelta::AppendMessage { thread_id: "thr-gone".into(), message: human("hi") };
    let error = apply_threads_delta(empty(), &delta, &mut CounterIds(0), NOW).expect_err("missing");
    assert!(error.to_string().contains("removed by another tool"), "{error}");
}

#[test]
fn deleting_the_last_message_removes_the_thread() {
    let document = create(empty(), vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))]);
    let message_id = document.threads[0].messages[0].id.clone();
    let applied = apply_threads_delta(document, &ThreadsDelta::DeleteMessage { message_id }, &mut CounterIds(9), NOW).expect("applies");
    assert!(applied.document.threads.is_empty());
}

#[test]
fn a_stale_anchor_update_loses_to_the_external_edit() {
    let document = create(empty(), vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))]);
    let thread_id = document.threads[0].id.clone();
    let update = AnchorCas {
        thread_id: thread_id.clone(),
        expected_anchor: line_anchor("a.rs", ProtocolSide::Right, 7),
        expected_outdated: false,
        anchor: line_anchor("a.rs", ProtocolSide::Right, 8),
        outdated: false,
    };
    let applied = apply_threads_delta(document, &ThreadsDelta::UpdateAnchors(vec![update]), &mut CounterIds(9), NOW).expect("applies");
    assert_eq!(applied.skipped_thread_ids, [thread_id]);
    assert_eq!(applied.document.threads[0].anchor.start, Some(1));
}

#[test]
fn viewed_set_keeps_key_order_and_cas_skips_changed_entries() {
    let entry = |state, source| ViewedEntry { state, content_hash: None, updated_at: NOW.into(), source };
    let mut document = ViewedDocument { version: 1, files: ViewedFiles::default() };
    document.files.insert("b.rs".into(), entry(ViewedStateValue::Viewed, ViewedSource::Local));
    document.files.insert("a.rs".into(), entry(ViewedStateValue::Unviewed, ViewedSource::Local));
    let delta = ViewedDelta::CompareAndSet(vec![
        ViewedCas { path: "b.rs".into(), expected: Some(entry(ViewedStateValue::Unviewed, ViewedSource::Local)), entry: entry(ViewedStateValue::Dismissed, ViewedSource::Local) },
        ViewedCas { path: "c.rs".into(), expected: None, entry: entry(ViewedStateValue::Viewed, ViewedSource::Github) },
    ]);
    let applied = apply_viewed_delta(document, &delta).expect("applies");
    assert_eq!(applied.skipped_paths, ["b.rs"]);
    let order: Vec<&str> = applied.document.files.iter().map(|(path, _)| path).collect();
    assert_eq!(order, ["b.rs", "a.rs", "c.rs"]);
}

#[test]
fn merge_keeps_target_on_divergence_and_marks_unverified_left_threads_outdated() {
    let target = create(empty(), vec![draft(line_anchor("a.rs", ProtocolSide::Right, 1))]);
    let mut source = target.clone();
    source.threads[0].messages[0].body = "edited elsewhere".into();
    let mut left = line_anchor("b.rs", ProtocolSide::Left, 4);
    left.snapshot = None;
    source = apply_threads_delta(source, &ThreadsDelta::CreateThreads(vec![draft(left)]), &mut CounterIds(50), NOW).expect("applies").document;
    let merge = merge_threads_documents(target.clone(), &source, Some(&BTreeSet::new()));
    assert_eq!(merge.divergent_thread_ids, [target.threads[0].id.clone()]);
    assert_eq!(merge.document.threads[0], target.threads[0]);
    assert!(merge.document.threads[1].outdated, "an absent LEFT snapshot cannot verify");
}

#[test]
fn viewed_merge_takes_the_newer_entry_and_the_target_on_a_tie() {
    let entry = |state, updated: &str| ViewedEntry { state, content_hash: None, updated_at: updated.into(), source: ViewedSource::Local };
    let mut target = ViewedDocument { version: 1, files: ViewedFiles::default() };
    target.files.insert("a.rs".into(), entry(ViewedStateValue::Unviewed, "2026-12-07T10:00:00Z"));
    target.files.insert("b.rs".into(), entry(ViewedStateValue::Viewed, "2026-12-07T10:00:00Z"));
    let mut source = ViewedDocument { version: 1, files: ViewedFiles::default() };
    source.files.insert("a.rs".into(), entry(ViewedStateValue::Viewed, "2026-12-07T11:00:00+00:30"));
    source.files.insert("b.rs".into(), entry(ViewedStateValue::Dismissed, "2026-12-07T10:00:00Z"));
    source.files.insert("c.rs".into(), entry(ViewedStateValue::Viewed, "2026-12-07T09:00:00Z"));
    let merged = merge_viewed_documents(target, &source);
    assert_eq!(merged.files.get("a.rs").expect("a").state, ViewedStateValue::Viewed);
    assert_eq!(merged.files.get("b.rs").expect("b").state, ViewedStateValue::Viewed);
    let order: Vec<&str> = merged.files.iter().map(|(path, _)| path).collect();
    assert_eq!(order, ["a.rs", "b.rs", "c.rs"]);
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-protocol --test deltas`
Expected: FAIL to compile (`unresolved import review_protocol::delta`).

- [ ] **Step 3: Implement the three modules**

Implement exactly the table above. Shape `apply_threads_delta` as a `match` dispatching to one private function per variant, each under 45 lines, followed by `validate_document(DocumentKind::Threads, &serde_json::to_value(&document)?)`. The ID allocator is a private helper:

```rust
fn allocate_unique_id(prefix: &str, taken: &mut BTreeSet<String>, ids: &mut dyn IdSupplier) -> String {
    loop {
        let candidate = build_protocol_id(prefix, &ids.next_hex12());
        if taken.insert(candidate.clone()) {
            return candidate;
        }
    }
}
```

`taken` is seeded with every thread and message ID in the document (thread and message IDs share one namespace check, which is stricter than M1 needs and never wrong).

- [ ] **Step 4: Run green**

Run: `cargo test -p review-protocol && cargo clippy -p review-protocol --all-targets -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-protocol
git commit -m "feat(protocol): add typed canonical deltas and link copy-merge"
```

---
## Phase 2: Storage and Git adapters

### Task 7: M1 lock and atomic-write protocol in `review-store-fs`

High-risk: yes

help-me-pick: implement L4 (hours=2 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** spec 6.1 (all five steps), 6.3, SPEC 1.1 modes, the "Locks" and "Atomic writes" rows of 11.2.

**Files:**
- Create: `crates/review-store-fs/src/protocol_lock.rs`, `crates/review-store-fs/src/random.rs`
- Modify: `crates/review-store-fs/src/atomic.rs` (add `write_private_atomic`, `ensure_private_dir_chain`; keep the existing `write_atomic` until Task 17 deletes its last caller), `crates/review-store-fs/src/lib.rs`, `crates/review-store-fs/Cargo.toml` (add `review-protocol.workspace = true`)

**Public seams (crate-visible, re-exported for later tasks):**

```rust
pub struct LockTiming { pub timeout: Duration, pub stale_after: Duration, pub first_delay: Duration, pub max_delay: Duration }
impl Default for LockTiming { /* 5 s, 30 s, 25 ms, 50 ms */ }
pub enum LockStep { Evict, Sleep(Duration), TimeOut }
pub fn decide_after_conflict(has_evicted: bool, is_stale: bool, is_past_deadline: bool, delay: Duration, timing: &LockTiming) -> LockStep;
pub fn next_delay(delay: Duration, timing: &LockTiming) -> Duration; // * 1.25, capped at max_delay
pub struct ProtocolLockGuard { /* path, (dev, ino) */ }      // Drop unlinks only while (dev, ino) still match
pub fn acquire_protocol_lock(lock_path: &Path, timing: &LockTiming) -> anyhow::Result<ProtocolLockGuard>;
pub fn build_lock_payload(pid: u32, created_at: &str) -> String; // `{"pid": <pid>, "createdAt": "<ts>"}\n`
pub fn read_random_hex12() -> anyhow::Result<String>;           // 6 bytes of /dev/urandom
pub fn ensure_private_dir_chain(directory: &Path, chmod_targets: &[&Path]) -> anyhow::Result<()>;
pub fn write_private_atomic(target: &Path, bytes: &[u8]) -> anyhow::Result<()>;
```

- [ ] **Step 1: Write the failing tests**

In `protocol_lock.rs` `#[cfg(test)] mod tests` (use `tempfile::tempdir`):

```rust
#[test]
fn the_backoff_starts_at_25ms_grows_by_a_quarter_and_caps_at_50ms() {
    let timing = LockTiming::default();
    let delays: Vec<u128> = std::iter::successors(Some(timing.first_delay), |delay| Some(next_delay(*delay, &timing)))
        .take(5).map(|delay| delay.as_micros()).collect();
    assert_eq!(delays, [25_000, 31_250, 39_062, 48_828, 50_000]);
    assert_eq!((timing.timeout.as_secs(), timing.stale_after.as_secs()), (5, 30));
}

#[test]
fn a_stale_lock_is_evicted_at_most_once_per_acquisition() {
    let timing = LockTiming::default();
    let delay = timing.first_delay;
    assert!(matches!(decide_after_conflict(false, true, false, delay, &timing), LockStep::Evict));
    assert!(matches!(decide_after_conflict(true, true, false, delay, &timing), LockStep::Sleep(_)));
    assert!(matches!(decide_after_conflict(true, true, true, delay, &timing), LockStep::TimeOut));
}

#[test]
fn the_lock_file_is_0600_and_holds_the_pid_and_creation_time() {
    use std::os::unix::fs::PermissionsExt;
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("threads.lock");
    let guard = acquire_protocol_lock(&lock_path, &LockTiming::default()).expect("acquired");
    let metadata = std::fs::metadata(&lock_path).unwrap();
    assert_eq!(metadata.permissions().mode() & 0o777, 0o600);
    let payload: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(&lock_path).unwrap()).unwrap();
    assert_eq!(payload["pid"], std::process::id());
    assert!(review_protocol::timestamp::is_valid_timestamp(payload["createdAt"].as_str().unwrap()));
    drop(guard);
    assert!(!lock_path.exists());
}

#[test]
fn contention_times_out_naming_a_foreign_holder_written_as_the_helper_writes_it() {
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("viewed.lock");
    std::fs::write(&lock_path, "{\"pid\": 4242, \"createdAt\": \"2026-12-07T10:00:00Z\"}\n").unwrap();
    let timing = LockTiming { timeout: Duration::from_millis(200), ..LockTiming::default() };
    let error = acquire_protocol_lock(&lock_path, &timing).expect_err("held").to_string();
    assert!(error.contains("viewed.lock") && error.contains("pid=4242") && error.contains("createdAt=2026-12-07T10:00:00Z"), "{error}");
    assert!(lock_path.exists(), "a fresh foreign lock is honored, never removed");
}

#[test]
fn a_31_second_old_lock_is_evicted_once_and_acquired() {
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("threads.lock");
    let file = std::fs::File::create(&lock_path).unwrap();
    file.set_modified(std::time::SystemTime::now() - Duration::from_secs(31)).unwrap();
    let guard = acquire_protocol_lock(&lock_path, &LockTiming::default()).expect("stale lock evicted");
    drop(guard);
}

#[test]
fn release_never_unlinks_another_holders_lock() {
    let directory = tempfile::tempdir().unwrap();
    let lock_path = directory.path().join("threads.lock");
    let guard = acquire_protocol_lock(&lock_path, &LockTiming::default()).unwrap();
    std::fs::remove_file(&lock_path).unwrap();
    std::fs::write(&lock_path, "{\"pid\": 1, \"createdAt\": \"2026-12-07T10:00:00Z\"}\n").unwrap();
    drop(guard);
    assert!(lock_path.exists(), "the other holder's lock survives our release");
}
```

In `atomic.rs` tests:

```rust
#[test]
fn private_writes_are_0600_in_0700_dirs_and_leave_no_temporary_file() {
    use std::os::unix::fs::PermissionsExt;
    let root = tempfile::tempdir().unwrap();
    let review_dir = root.path().join("a/b/review");
    let private_dir = review_dir.join(".ava-review");
    ensure_private_dir_chain(&private_dir, &[&review_dir, &private_dir]).unwrap();
    write_private_atomic(&review_dir.join("threads.json"), b"{}\n").unwrap();
    for directory in [root.path().join("a"), review_dir.clone(), private_dir.clone()] {
        assert_eq!(std::fs::metadata(&directory).unwrap().permissions().mode() & 0o777, 0o700, "{}", directory.display());
    }
    assert_eq!(std::fs::metadata(review_dir.join("threads.json")).unwrap().permissions().mode() & 0o777, 0o600);
    let leftovers: Vec<_> = std::fs::read_dir(&review_dir).unwrap().filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_string_lossy().ends_with(".tmp")).collect();
    assert!(leftovers.is_empty());
}

#[test]
fn an_existing_0755_review_dir_is_tightened_to_0700() {
    use std::os::unix::fs::PermissionsExt;
    let root = tempfile::tempdir().unwrap();
    let review_dir = root.path().join("review");
    std::fs::create_dir(&review_dir).unwrap();
    std::fs::set_permissions(&review_dir, std::fs::Permissions::from_mode(0o755)).unwrap();
    ensure_private_dir_chain(&review_dir, &[&review_dir]).unwrap();
    assert_eq!(std::fs::metadata(&review_dir).unwrap().permissions().mode() & 0o777, 0o700);
}

#[test]
fn a_failed_private_replace_removes_its_temporary_file() {
    let root = tempfile::tempdir().unwrap();
    let target = root.path().join("threads.json");
    std::fs::create_dir(&target).unwrap(); // renaming a file over a directory fails
    assert!(write_private_atomic(&target, b"{}\n").is_err());
    let leftovers: Vec<_> = std::fs::read_dir(root.path()).unwrap().filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_string_lossy().starts_with(".threads.json.")).collect();
    assert!(leftovers.is_empty());
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-store-fs protocol_lock atomic`
Expected: FAIL to compile (`cannot find function acquire_protocol_lock`).

- [ ] **Step 3: Implement**

`protocol_lock.rs` core loop (keep the pure decision in `decide_after_conflict`):

```rust
/// Acquires `lock_path` with the M1 protocol: `O_CREAT|O_EXCL|O_WRONLY`
/// `0600`, a `{"pid","createdAt"}` payload, 25 to 50 ms backoff, one stale
/// eviction after 30 s, and a timeout naming the holder.
pub fn acquire_protocol_lock(lock_path: &Path, timing: &LockTiming) -> Result<ProtocolLockGuard> {
    let deadline = Instant::now() + timing.timeout;
    let mut delay = timing.first_delay;
    let mut has_evicted = false;
    loop {
        match try_create_lock(lock_path) {
            Ok(guard) => return Ok(guard),
            Err(error) if error.kind() == ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error).with_context(|| format!("creating lock {}", lock_path.display())),
        }
        let is_stale = is_lock_stale(lock_path, timing.stale_after);
        match decide_after_conflict(has_evicted, is_stale, Instant::now() >= deadline, delay, timing) {
            LockStep::Evict => {
                has_evicted = true;
                evict_if_unchanged(lock_path);
            }
            LockStep::Sleep(pause) => {
                thread::sleep(pause);
                delay = next_delay(delay, timing);
            }
            LockStep::TimeOut => bail!(
                "timed out after {:.1}s waiting for {} ({})",
                timing.timeout.as_secs_f64(), lock_path.display(), read_lock_holder(lock_path)
            ),
        }
    }
}
```

`try_create_lock` opens with `OpenOptions::new().write(true).create_new(true).mode(0o600)`, writes `build_lock_payload(std::process::id(), &format_unix_seconds_to_rfc3339(now))`, `sync_all`s, and records `(dev, ino)` from the opened file's metadata. `is_lock_stale` compares `symlink_metadata().modified()` with `stale_after` (a missing file is stale). `evict_if_unchanged` captures `(dev, ino)` before deciding and unlinks only if `symlink_metadata` still reports the same pair immediately before `remove_file` (the residual race is the same class as the helper's unconditional unlink; record it in `docs/decisions.md` in Task 28). `read_lock_holder` returns `pid=<pid>, createdAt=<ts>` or `unknown holder`. `ProtocolLockGuard::drop` unlinks only while `(dev, ino)` still match, exactly as the existing `lock.rs` guard does.

`random.rs`:

```rust
/// 12 lowercase hex characters from 6 bytes of `/dev/urandom`.
pub fn read_random_hex12() -> Result<String> {
    let mut bytes = [0_u8; 6];
    std::fs::File::open("/dev/urandom").and_then(|mut file| file.read_exact(&mut bytes)).context("reading /dev/urandom")?;
    Ok(bytes.iter().map(|byte| format!("{byte:02x}")).collect())
}
```

`atomic.rs`: `ensure_private_dir_chain` walks from the deepest existing ancestor, creating each missing component with `DirBuilder::new().mode(0o700)`, then `set_permissions(0o700)` on every path in `chmod_targets`. `write_private_atomic` writes `.<name>.<pid>.<hex12>.tmp` with `create_new(true).mode(0o600)`, `write_all`, `sync_all`, `fs::rename` over the target, then best-effort `File::open(parent)?.sync_all()`; any failure after creation removes the temporary file.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-store-fs && cargo clippy -p review-store-fs --all-targets -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-store-fs Cargo.lock
git commit -m "feat(store-fs): add the M1 lock and private atomic-write protocol"
```

---

### Task 8: `CanonicalStore` port, fake, contract, and `FsCanonicalStore`

High-risk: yes

help-me-pick: implement L4 (hours=4 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** C2, C3 (shared-file fingerprints and SHA-256), C5 (detect corrupt and newer, never overwrite), spec 6.2 (locked read-modify-write and byte SHA-256 recording), 6.5 (shared-file detection), the "Concurrency", "Deltas", and "Live watcher" (store half) rows of 11.2, and the acceptance criterion on concurrent writes.

**Files:**
- Create: `crates/review-core/src/ports/canonical.rs`, `crates/review-core/src/fakes/canonical.rs`
- Modify: `crates/review-core/src/ports.rs` (`mod canonical; pub use canonical::*;`), `crates/review-core/src/fakes.rs`, `crates/review-core/src/contract.rs` (add `check_canonical_store`), `crates/review-core/Cargo.toml` (add `review-protocol.workspace = true`)
- Create: `crates/review-store-fs/src/fingerprint.rs`, `crates/review-store-fs/src/canonical/mod.rs`
- Modify: `crates/review-store-fs/src/lib.rs`, `crates/review-store-fs/Cargo.toml` (add `sha2.workspace = true`)
- Test: `crates/review-store-fs/tests/canonical_store.rs`, `crates/review-store-fs/tests/canonical_concurrency.rs`

**Port (exact):**

```rust
/// What reading one canonical file found.
pub enum FileRead<T> { Document(T), Corrupt(String), Newer(u64) }
/// Shared files that changed on disk since this store last wrote or read them; `None` when unchanged.
pub struct ExternalReads { pub threads: Option<FileRead<ThreadsDocument>>, pub viewed: Option<FileRead<ViewedDocument>> }

/// The shared, locked M1 `threads.json` and `viewed.json` of one review dir.
pub trait CanonicalStore: Send {
    /// Points the store at `review_dir`, forgetting previous fingerprints.
    fn bind_review_dir(&self, review_dir: &Path) -> Result<()>;
    /// The bound review dir, `None` until bound.
    fn review_dir(&self) -> Option<PathBuf>;
    /// Reads `threads.json` (missing is an empty document) and records its fingerprint.
    fn load_threads(&self) -> Result<FileRead<ThreadsDocument>>;
    /// Reads `viewed.json` (missing is an empty document) and records its fingerprint.
    fn load_viewed(&self) -> Result<FileRead<ViewedDocument>>;
    /// Locks `threads.lock`, reads, refuses corrupt or newer bytes, applies `delta`, validates, writes atomically, records the SHA-256, unlocks.
    fn apply_threads_delta(&self, delta: &ThreadsDelta, now: &str) -> Result<AppliedThreads>;
    /// The same for `viewed.json` under `viewed.lock`.
    fn apply_viewed_delta(&self, delta: &ViewedDelta) -> Result<AppliedViewed>;
    /// Stats both files; when `(dev, inode, size, mtime ns)` changed, reads them and returns
    /// those whose SHA-256 differs from the last bytes this store wrote or read.
    fn poll_external(&self) -> Result<ExternalReads>;
}
```

An unbound store loads empty documents, reports no external changes, and fails every apply with `the review directory is not pinned yet`. A refused write fails with, for corrupt bytes, `refusing to write <path>: it is not a valid review protocol v1 document (<diagnostics>); repair or remove the file` and, for a newer version, `refusing to write <path>: it uses format version <n>; upgrade Ava Review`.

- [ ] **Step 1: Write the contract and the failing tests**

`contract.rs` gains:

```rust
/// The behavior every [`CanonicalStore`] adapter must show, run against a
/// fresh store bound to an empty review dir.
pub fn check_canonical_store(store: &dyn CanonicalStore, review_dir: &Path) {
    store.bind_review_dir(review_dir).expect("binds");
    assert!(matches!(store.load_threads().expect("loads"), FileRead::Document(document) if document.threads.is_empty()));
    let created = store
        .apply_threads_delta(&ThreadsDelta::CreateThreads(vec![create_contract_draft()]), "2026-12-07T10:00:00Z")
        .expect("creates");
    let thread_id = created.created_thread_ids[0].clone();
    assert!(thread_id.starts_with("thr-") && thread_id.len() == 16);
    let FileRead::Document(reloaded) = store.load_threads().expect("reloads") else { panic!("document") };
    assert_eq!(reloaded, created.document);
    let missing = store.apply_threads_delta(
        &ThreadsDelta::SetState { thread_id: "thr-missing00000".into(), state: ProtocolThreadState::Resolved },
        "2026-12-07T10:00:01Z",
    );
    assert!(missing.expect_err("missing thread").to_string().contains("removed by another tool"));
    let external = store.poll_external().expect("polls");
    assert!(external.threads.is_none() && external.viewed.is_none(), "own writes never echo");
}
```

`fakes/canonical.rs` `MemoryCanonicalStore` (cloneable, shared `Arc<Mutex<...>>` keyed by review dir so Task 19 can copy-merge between dirs) applies the same pure deltas with a counter `IdSupplier`, and adds test steering: `write_external_threads(ThreadsDocument)`, `write_external_viewed(ViewedDocument)`, `corrupt_threads(message)`, `newer_viewed(version)`, `threads_document()`, `viewed_document()`, `apply_count()`. Its unit test runs `check_canonical_store`.

`crates/review-store-fs/tests/canonical_store.rs`:

```rust
//! FsCanonicalStore against the shared contract and the filesystem cases.

use std::time::{Duration, SystemTime};

use review_core::contract::check_canonical_store;
use review_core::ports::{CanonicalStore, FileRead};
use review_protocol::delta::threads::ThreadsDelta;
use review_store_fs::FsCanonicalStore;

#[test]
fn the_fs_store_passes_the_canonical_contract() {
    let root = tempfile::tempdir().unwrap();
    check_canonical_store(&FsCanonicalStore::new_unbound(), &root.path().join("review"));
}

#[test]
fn an_external_write_is_detected_and_an_own_write_is_not() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(root.path()).unwrap();
    store.apply_threads_delta(&ThreadsDelta::CreateThreads(vec![]), "2026-12-07T10:00:00Z").unwrap();
    assert!(store.poll_external().unwrap().threads.is_none());
    std::fs::write(root.path().join("threads.json"), "{\n  \"version\": 1,\n  \"threads\": []\n}\n").unwrap();
    assert!(matches!(store.poll_external().unwrap().threads, Some(FileRead::Document(_))));
}

#[test]
fn a_same_size_same_mtime_replace_is_still_detected_through_the_inode() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(root.path()).unwrap();
    let path = root.path().join("viewed.json");
    let first = "{\n  \"version\": 1,\n  \"files\": {}\n}\n";
    std::fs::write(&path, first).unwrap();
    let pinned_time = SystemTime::now() - Duration::from_secs(5);
    std::fs::File::options().write(true).open(&path).unwrap().set_modified(pinned_time).unwrap();
    let _ = store.load_viewed().unwrap();
    let replacement = root.path().join(".viewed.json.replace.tmp");
    let second = "{\n  \"version\": 1,\n  \"files\":{} \n}\n";
    assert_eq!(first.len(), second.len(), "same size, different bytes");
    std::fs::write(&replacement, second).unwrap();
    std::fs::File::options().write(true).open(&replacement).unwrap().set_modified(pinned_time).unwrap();
    std::fs::rename(&replacement, &path).unwrap();
    assert!(store.poll_external().unwrap().viewed.is_some(), "a new inode is a change");
}

#[test]
fn corrupt_and_newer_files_are_reported_and_never_overwritten() {
    let root = tempfile::tempdir().unwrap();
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(root.path()).unwrap();
    let path = root.path().join("threads.json");
    std::fs::write(&path, "{\"version\": 2, \"threads\": []}\n").unwrap();
    assert!(matches!(store.load_threads().unwrap(), FileRead::Newer(2)));
    let error = store.apply_threads_delta(&ThreadsDelta::CreateThreads(vec![]), "2026-12-07T10:00:00Z").expect_err("refused").to_string();
    assert!(error.contains("format version 2") && error.contains("upgrade Ava Review"), "{error}");
    assert_eq!(std::fs::read_to_string(&path).unwrap(), "{\"version\": 2, \"threads\": []}\n");
    assert!(!root.path().join("threads.lock").exists(), "the lock is released after a refusal");
}
```

`crates/review-store-fs/tests/canonical_concurrency.rs` (threads plus child processes):

```rust
//! Many writers through the locked store lose nothing: in-process threads and
//! child processes, each with its own FsCanonicalStore on the same review dir.

use std::process::Command;

use review_core::ports::{CanonicalStore, FileRead};
use review_store_fs::FsCanonicalStore;

const CHILD_ENV: &str = "AVA_REVIEW_CANONICAL_CHILD_DIR";
const PER_WRITER: usize = 25;

fn write_batch(review_dir: &std::path::Path, label: &str) {
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(review_dir).unwrap();
    for index in 0..PER_WRITER {
        let draft = review_core::contract::create_numbered_contract_draft(&format!("{label}-{index}"));
        store.apply_threads_delta(&review_protocol::delta::threads::ThreadsDelta::CreateThreads(vec![draft]), "2026-12-07T10:00:00Z").unwrap();
        let path = format!("{label}/{index}.rs");
        store.apply_viewed_delta(&review_core::contract::create_viewed_set_delta(&path)).unwrap();
    }
}

/// Child-process mode: a no-op unless the parent test set the env var.
#[test]
fn child_writer_mode() {
    if let Ok(directory) = std::env::var(CHILD_ENV) {
        let label = std::env::var("AVA_REVIEW_CANONICAL_CHILD_LABEL").unwrap();
        write_batch(std::path::Path::new(&directory), &label);
    }
}

#[test]
fn threads_and_child_processes_never_lose_a_write() {
    let root = tempfile::tempdir().unwrap();
    let review_dir = root.path().join("review");
    let children: Vec<_> = (0..4).map(|index| {
        Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "child_writer_mode", "--nocapture"])
            .env(CHILD_ENV, &review_dir)
            .env("AVA_REVIEW_CANONICAL_CHILD_LABEL", format!("child{index}"))
            .spawn().unwrap()
    }).collect();
    let threads: Vec<_> = (0..4).map(|index| {
        let directory = review_dir.clone();
        std::thread::spawn(move || write_batch(&directory, &format!("thread{index}")))
    }).collect();
    for handle in threads { handle.join().unwrap(); }
    for mut child in children { assert!(child.wait().unwrap().success()); }
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(&review_dir).unwrap();
    let FileRead::Document(threads_document) = store.load_threads().unwrap() else { panic!("valid") };
    let FileRead::Document(viewed_document) = store.load_viewed().unwrap() else { panic!("valid") };
    assert_eq!(threads_document.threads.len(), 8 * PER_WRITER);
    assert_eq!(viewed_document.files.len(), 8 * PER_WRITER);
}
```

Expose the two helper builders (`create_numbered_contract_draft`, `create_viewed_set_delta`) from `contract.rs` next to `check_canonical_store`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features canonical && cargo test -p review-store-fs --test canonical_store --test canonical_concurrency`
Expected: FAIL to compile (`cannot find trait CanonicalStore`, `unresolved import review_store_fs::FsCanonicalStore`).

- [ ] **Step 3: Implement the port, fake, and adapter**

`fingerprint.rs`:

```rust
/// `(dev, inode, size, mtime ns)` of a file, the cheap change detector.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Fingerprint { pub dev: u64, pub inode: u64, pub size: u64, pub mtime_nanos: i128 }

/// The fingerprint of `path`, or `None` when it does not exist.
pub fn read_fingerprint(path: &Path) -> Result<Option<Fingerprint>> { /* MetadataExt: dev, ino, size, mtime*1e9 + mtime_nsec */ }

/// SHA-256 of `bytes`.
pub fn hash_bytes(bytes: &[u8]) -> [u8; 32] { sha2::Sha256::digest(bytes).into() }
```

`canonical/mod.rs` `FsCanonicalStore { state: Arc<Mutex<CanonicalFsState>> }` with `CanonicalFsState { review_dir: Option<PathBuf>, threads: FileMark, viewed: FileMark }` and `FileMark { fingerprint: Option<Fingerprint>, sha256: Option<[u8; 32]> }`. `apply_*_delta` performs, in order: `ensure_private_dir_chain(review_dir, &[review_dir])`, `acquire_protocol_lock(<dir>/threads.lock, &LockTiming::default())`, read bytes (missing means empty document), `decode_threads_bytes`, refuse `Corrupt`/`Newer` with the messages above, `apply_threads_delta(document, delta, &mut UrandomIds, now)`, `encode_threads_document`, `write_private_atomic`, record `hash_bytes(&bytes)` and the new fingerprint, drop the guard, return. `UrandomIds` implements `IdSupplier` with `read_random_hex12` (a read error panics with context, because an ID cannot be invented). `poll_external` compares fingerprints, reads changed files, compares SHA-256 with the mark, updates the mark, and decodes only when the hash differs.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-core --all-features && cargo test -p review-store-fs && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS, with 200 threads and 200 viewed entries in the concurrency test.

- [ ] **Step 5: Commit**

```bash
git add crates/review-core crates/review-store-fs Cargo.lock
git commit -m "feat(store): add the locked CanonicalStore port and file adapter"
```

---

### Task 9: Git address probes, index reads, scope file lists, content hashing, and base-ref fetch

High-risk: no

help-me-pick: implement L2 (hours=3 cause=known material=unfamiliar stakes=none verified=yes)

**Spec coverage:** A1, spec 2.2 (exact commands, cleared variables, UTF-8 refusal), 2.4 (`file_in_index`, scope-aware lists), 5.1 (content hash, symlinks, caching, unhashable paths, never read outside the worktree), A4 (the base-ref fetch primitive), the "Address probing" row of 11.2.

**Files:**
- Create: `crates/review-workspace-git/src/{address,index,scope_files,content_hash,base_fetch}.rs`
- Modify: `crates/review-workspace-git/src/{workspace,lib,local_ref,process}.rs`, `crates/review-workspace-git/Cargo.toml` (add `review-protocol.workspace = true`, `sha2.workspace = true`)
- Modify: `crates/review-core/src/ports.rs` (`Workspace` methods, `DiskHash`), `crates/review-core/src/fakes/workspace.rs`
- Test: unit tests in each new module plus `crates/review-workspace-git/src/workspace/tests.rs`

**Port additions (exact, no default bodies):**

```rust
/// A content hash, or why a path cannot be hashed (null hash plus warning, D3).
pub enum DiskHash { Hash(ContentHash), Unhashable(String) }

pub trait Workspace: Send {
    // ... existing methods ...
    /// The four M1 address inputs, probed with the helper's exact commands.
    fn probe_address_inputs(&self) -> Result<AddressInputs>;
    /// Only the branch input (the 2 s drift check).
    fn probe_branch_input(&self) -> Result<String>;
    /// The stage-0 index blob of `path`, `None` when not in the index.
    fn file_in_index(&self, path: &str) -> Result<Option<Vec<u8>>>;
    /// Changed paths for `.`, `working`, or `staged` (sorted, safe paths only).
    fn list_changed_files_in_scope(&self, scope: ScopeKind) -> Result<Vec<String>>;
    /// The M1 `contentHash` of `path` on disk, cached by fingerprint.
    fn disk_content_hash(&self, path: &str) -> Result<DiskHash>;
    /// `git fetch origin refs/heads/<name>:refs/remotes/origin/<name>` (90 s deadline), returning the fetched OID.
    fn fetch_base_ref(&self, base_ref_name: &str) -> Result<String>;
}
```

- [ ] **Step 1: Write the failing tests (temp repositories through the existing `crate::test_support::{git, repo}`)**

```rust
#[test]
fn the_cleared_git_variables_match_the_helper() {
    let mut cleared: Vec<&str> = crate::process::CLEARED_GIT_VARIABLES.to_vec();
    cleared.sort_unstable();
    assert_eq!(cleared, ["GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_DIR", "GIT_INDEX_FILE",
        "GIT_OBJECT_DIRECTORY", "GIT_PREFIX", "GIT_SHALLOW_FILE", "GIT_WORK_TREE"]);
}

#[test]
fn a_detached_head_is_named_by_a_twelve_character_short_sha() {
    let repository = repo();
    git(repository.path(), &["checkout", "--detach"]);
    let full = git_output(repository.path(), &["rev-parse", "--short=12", "HEAD"]);
    assert_eq!(probe_branch_input(repository.path()).unwrap(), format!("detached-{}", full.trim()));
}

#[test]
fn an_ambiguous_branch_reproduces_symbolic_ref_short() {
    let repository = repo();
    git(repository.path(), &["checkout", "-b", "feature"]);
    git(repository.path(), &["tag", "feature"]);
    assert_eq!(probe_branch_input(repository.path()).unwrap(), "heads/feature");
}

#[test]
fn an_unborn_branch_keeps_its_name() {
    let directory = tempfile::tempdir().unwrap();
    git(directory.path(), &["init", "-b", "main"]);
    assert_eq!(probe_branch_input(directory.path()).unwrap(), "main");
}

#[test]
fn linked_worktrees_share_the_common_dir_and_its_repo_key() {
    let repository = repo();
    let linked = repository.path().parent().unwrap().join(format!("{}-linked", repository.path().file_name().unwrap().to_string_lossy()));
    git(repository.path(), &["worktree", "add", "-b", "other", linked.to_str().unwrap()]);
    let main_inputs = probe_review_address(repository.path()).unwrap();
    let linked_inputs = probe_review_address(&linked).unwrap();
    assert_eq!(main_inputs.common_git_dir, linked_inputs.common_git_dir);
    assert_ne!(main_inputs.repo_root, linked_inputs.repo_root);
    git(repository.path(), &["worktree", "remove", "--force", linked.to_str().unwrap()]);
}

#[test]
fn a_bare_repositorys_worktree_is_named_by_the_bare_directory() {
    let source = repo();
    let parent = tempfile::tempdir().unwrap();
    let bare = parent.path().join("widgets.git");
    git(parent.path(), &["clone", "--bare", source.path().to_str().unwrap(), bare.to_str().unwrap()]);
    let worktree = parent.path().join("wt");
    git(&bare, &["worktree", "add", worktree.to_str().unwrap()]);
    let inputs = probe_review_address(&worktree).unwrap();
    let key = review_protocol::addressing::build_repo_key(None, &inputs.common_git_dir).unwrap();
    assert!(key.starts_with("_local/widgets-git-"), "{key}");
}

#[cfg(target_os = "linux")]
#[test]
fn a_non_utf8_branch_is_refused_by_name() {
    let repository = repo();
    let name = std::ffi::OsStr::from_bytes(b"feat-\xff");
    std::process::Command::new("git").arg("checkout").arg("-b").arg(name).current_dir(repository.path()).status().unwrap();
    let error = probe_branch_input(repository.path()).expect_err("refused").to_string();
    assert!(error.contains("feat-") && error.contains("requires UTF-8"), "{error}");
}

#[test]
fn content_hashes_follow_the_helper() {
    let repository = repo();
    std::fs::write(repository.path().join("a.txt"), b"hello\n").unwrap();
    std::os::unix::fs::symlink(".//x/./y/", repository.path().join("link")).unwrap();
    std::fs::create_dir_all(repository.path().join("x/y")).unwrap(); // the link resolves to a directory, so it exists
    std::os::unix::fs::symlink("missing", repository.path().join("dangling")).unwrap();
    let workspace = GitWorkspace::new(repository.path().to_path_buf());
    let hello = "sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03";
    assert!(matches!(workspace.disk_content_hash("a.txt").unwrap(), DiskHash::Hash(ContentHash::Sha256(hex)) if format!("sha256:{hex}") == hello));
    assert!(matches!(workspace.disk_content_hash("dangling").unwrap(), DiskHash::Hash(ContentHash::Deleted)));
    assert!(matches!(workspace.disk_content_hash("nope.txt").unwrap(), DiskHash::Hash(ContentHash::Deleted)));
    // Python renders `.//x/./y/` as `x/y` before hashing.
    let expected_link = format!("{:x}", sha2::Sha256::digest(b"x/y"));
    assert!(matches!(workspace.disk_content_hash("link").unwrap(), DiskHash::Hash(ContentHash::Sha256(hex)) if hex == expected_link));
    assert!(matches!(workspace.disk_content_hash("x").unwrap(), DiskHash::Unhashable(_)));
}

#[test]
fn python_path_rendering_matches_purepath() {
    for (raw, rendered) in [("a//b", "a/b"), ("./a/./b/", "a/b"), ("//x/y", "//x/y"), ("///x", "/x"), ("a/../b", "a/../b"), (".", ".")] {
        assert_eq!(render_python_path_text(raw), rendered, "{raw}");
    }
}

#[test]
fn a_path_through_a_directory_symlink_out_of_the_worktree_is_unhashable() {
    let repository = repo();
    let outside = tempfile::tempdir().unwrap();
    std::fs::write(outside.path().join("secret"), b"x").unwrap();
    std::os::unix::fs::symlink(outside.path(), repository.path().join("out")).unwrap();
    let workspace = GitWorkspace::new(repository.path().to_path_buf());
    assert!(matches!(workspace.disk_content_hash("out/secret").unwrap(), DiskHash::Unhashable(reason) if reason.contains("outside")));
}

#[test]
fn scope_file_lists_match_the_helper_sets() {
    let repository = repo(); // has a commit with `tracked.txt`
    std::fs::write(repository.path().join("tracked.txt"), b"changed\n").unwrap();
    std::fs::write(repository.path().join("new.txt"), b"new\n").unwrap();
    std::fs::write(repository.path().join("staged.txt"), b"s\n").unwrap();
    git(repository.path(), &["add", "staged.txt"]);
    let workspace = GitWorkspace::new(repository.path().to_path_buf());
    assert_eq!(workspace.list_changed_files_in_scope(ScopeKind::Dot).unwrap(), ["new.txt", "staged.txt", "tracked.txt"]);
    assert_eq!(workspace.list_changed_files_in_scope(ScopeKind::Working).unwrap(), ["new.txt", "tracked.txt"]);
    assert_eq!(workspace.list_changed_files_in_scope(ScopeKind::Staged).unwrap(), ["staged.txt"]);
    assert_eq!(workspace.file_in_index("staged.txt").unwrap().as_deref(), Some(b"s\n".as_slice()));
}
```

(`test_support::repo()` builds a temp repo with one commit containing `tracked.txt`; extend it if it does not. `git_output` is a small helper added beside `git` that returns stdout.)

- [ ] **Step 2: Run red**

Run: `cargo test -p review-workspace-git`
Expected: FAIL to compile (`cannot find function probe_review_address`).

- [ ] **Step 3: Implement**

`address.rs` uses `run_bytes_unlocked` (which already clears Git's repository variables; expose the list as `pub(crate) const CLEARED_GIT_VARIABLES` in `process.rs`) for exactly: `git rev-parse --show-toplevel` (trim with `strip_python_whitespace` on the UTF-8-lossless `OsString`, then `fs::canonicalize`), `git rev-parse --path-format=absolute --git-common-dir` (same), `git remote get-url origin` (absent on non-zero exit or empty output after trimming), and the branch rule (`git symbolic-ref --quiet --short HEAD`; on failure or empty, `git rev-parse --short=12 HEAD` prefixed `detached-`; when that fails or is empty, `detached-unborn`). Decode the origin URL, the common dir, and the branch with `String::from_utf8`, failing with `<label> <lossy value> is not valid UTF-8; the review protocol requires UTF-8 paths and names`.

`content_hash.rs`: `compute_disk_content_hash(worktree, path, cache)` refuses unsafe paths, returns `Deleted` when `fs::metadata` (following symlinks) fails the way Python's `Path.exists()` treats as absent (`NotFound`, `NotADirectory`, or too many symlink levels), returns `Unhashable("resolves outside the worktree through a directory symlink")` when the canonical parent is not under the canonical worktree, hashes `render_python_path_text(readlink)` when the final component is a symlink (`Unhashable` when the target is not UTF-8), returns `Unhashable("is a directory or gitlink")` for directories, and otherwise hashes the raw bytes. The cache is `Mutex<BTreeMap<String, (Fingerprint, ContentHash)>>` keyed by path; a hit requires an equal `(dev, inode, size, mtime ns)` from `symlink_metadata` of the final component. `render_python_path_text` keeps a `//` prefix only when the text starts with exactly two slashes, else a single `/` for absolute text, drops empty and `.` segments, and renders an empty result as `.`.

`scope_files.rs` runs `git diff --name-only -z HEAD` (Dot), `git diff --name-only -z` (Working), or `git diff --name-only -z --staged` (Staged), adds `git ls-files --others --exclude-standard -z` for Dot and Working, parses with the existing `parse_nul_paths`, drops unsafe paths, sorts, and dedups. `index.rs` reads `:<path>` through the existing unlocked `git cat-file --batch` reader. `base_fetch.rs` validates the name with `validate_git_ref`, runs the refspec fetch through `run_unattended` with `self.fetch_timeout`, then `git rev-parse --verify --quiet refs/remotes/origin/<name>^{commit}` and checks a full commit ID.

`FakeWorkspace` gains `set_address_inputs`, `set_branch_input`, `put_index`, `set_scope_files`, `set_disk_hash`, `set_base_ref_fetch(name, Result<String, String>)`, and `fetch_base_ref_calls()`. Its defaults: repo root `/work/widgets`, common dir `/work/widgets/.git`, origin `git@github.com:octo/widgets.git`, branch `feature/x`; `disk_content_hash` returns `Deleted` for missing disk files and otherwise `Sha256` of 64 hex built from the FNV-1a 64-bit hash of the bytes repeated four times, unless a test set a value.

- [ ] **Step 4: Change the default-base error to name `--comparison`**

In `local_ref.rs::find_default_base_branch`, change the failure to `could not auto-detect a comparison (tried develop, origin/develop, main, origin/main, origin/HEAD, master, origin/master); pass --comparison <ref>` and update its test.

- [ ] **Step 5: Run green**

Run: `cargo test -p review-workspace-git && cargo test -p review-core --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS (the Linux-only test is skipped on macOS).

- [ ] **Step 6: Commit**

```bash
git add crates/review-workspace-git crates/review-core Cargo.lock
git commit -m "feat(workspace-git): probe M1 address inputs and hash, index, and scope files"
```

---

### Task 10: Wire model additions

High-risk: no

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** C4 (`protocolStateChanged`, `SessionView.protocol`), spec 8.3 type rows, B5 and B6 wire fields, the `prep` round kind.

**Files:**
- Create: `crates/review-model/src/protocol_view.rs`
- Modify: `crates/review-model/src/{lib,thread,agent,diff}.rs`, `crates/review-model/src/view/mod.rs`, `crates/review-model/Cargo.toml` (add `review-protocol.workspace = true`; add `serde_json` only where already present)
- Modify: every struct literal of `Thread`, `ThreadPreview`, `Message`, `PrepassFinding`, `LocalReviewContext`, `FileDiffView`, and `SessionView` in the workspace (find them with `rg -n "(Thread|ThreadPreview|Message|PrepassFinding|LocalReviewContext|FileDiffView|SessionView) \{" crates`)
- Test: `crates/review-model/src/view/tests.rs`, `crates/review-model/src/thread/tests.rs`

**Wire additions (exact):**

```rust
// thread.rs (Thread and ThreadPreview; create_thread_preview_from_thread copies both)
#[serde(default, skip_serializing_if = "Option::is_none")] pub category: Option<review_protocol::documents::threads::Category>,
#[serde(default, skip_serializing_if = "Option::is_none")] pub severity: Option<review_protocol::documents::threads::Severity>,
// Message
#[serde(default, skip_serializing_if = "Option::is_none")] pub author_role: Option<review_protocol::documents::threads::AuthorRole>,
// agent.rs
pub enum AgentRoundKind { Send, Prepass, Conflict, Prep }            // "prep"
// PrepassFinding
#[serde(default, skip_serializing_if = "Option::is_none")] pub category: Option<Category>,
#[serde(default, skip_serializing_if = "Option::is_none")] pub severity: Option<Severity>,
// view/mod.rs LocalReviewContext
#[serde(default)] pub comparison: String,
#[serde(default, skip_serializing_if = "Option::is_none")] pub scope_kind: Option<ScopeKind>,
// diff.rs FileDiffView
#[serde(default, skip_serializing_if = "Option::is_none")] pub current_text: Option<String>,
#[serde(default)] pub is_index_side: bool,
// SessionView
#[serde(default, skip_serializing_if = "Option::is_none")] pub protocol: Option<ProtocolView>,
// Event
ProtocolStateChanged { view: Box<SessionView> },                      // "protocolStateChanged"
// protocol_view.rs
pub struct ProtocolView { pub identity: Option<IdentityView>, pub is_paused: bool, #[serde(default, skip_serializing_if = "Option::is_none")] pub drift: Option<DriftView>, pub warnings: Vec<ProtocolWarning> }
pub struct IdentityView { pub review_dir: String, pub repo_key: String, pub branch_key: String, pub scope_key: String, pub branch: String, pub comparison: String, pub scope_kind: ScopeKind }
pub struct DriftView { pub kind: DriftKind, pub pinned: String, pub observed: String }
pub enum DriftKind { Branch, DetachedHead, PrBase }                    // camelCase
pub struct ProtocolWarning { #[serde(default, skip_serializing_if = "Option::is_none")] pub file: Option<String>, pub message: String }
```

`identity` is `null` while a PR review waits for verified base metadata (spec 2.7); the warning list says why.

- [ ] **Step 1: Write the failing serialization tests**

```rust
#[test]
fn the_protocol_view_serializes_with_the_v15_shape() {
    let view = ProtocolView {
        identity: Some(IdentityView { review_dir: "/s/ava-review/octo/widgets/feat-x-1/dot".into(), repo_key: "octo/widgets".into(),
            branch_key: "feat-x-1".into(), scope_key: "dot".into(), branch: "feat/x".into(), comparison: ".".into(), scope_kind: ScopeKind::Dot }),
        is_paused: true,
        drift: Some(DriftView { kind: DriftKind::DetachedHead, pinned: "feat/x".into(), observed: "detached-0123456789ab".into() }),
        warnings: vec![ProtocolWarning { file: Some("viewed.json".into()), message: "corrupt".into() }],
    };
    let json = serde_json::to_value(&view).unwrap();
    assert_eq!(json["identity"]["scopeKind"], "dot");
    assert_eq!(json["isPaused"], true);
    assert_eq!(json["drift"]["kind"], "detachedHead");
    assert_eq!(json["warnings"][0]["file"], "viewed.json");
}

#[test]
fn pre_v15_payloads_still_decode() {
    let message: Message = serde_json::from_str(r#"{"id":"loc-m-1","author":"a","body":"b","created":"1","updated":"1"}"#).unwrap();
    assert_eq!(message.author_role, None);
    let event = serde_json::to_value(Event::ProtocolStateChanged { view: Box::default() }).unwrap();
    assert_eq!(event["type"], "protocolStateChanged");
    assert_eq!(serde_json::to_value(AgentRoundKind::Prep).unwrap(), "prep");
}
```

(`SessionView` already derives `Default`; if it does not, add it.)

- [ ] **Step 2: Run red**

Run: `cargo test -p review-model`
Expected: FAIL to compile (`cannot find type ProtocolView`).

- [ ] **Step 3: Implement, then fix every struct literal**

Add the fields and types above, re-export the protocol view types from `review-model`'s `lib.rs`, and add the new fields with `None`/`false`/`String::new()` to every struct literal the `rg` command lists.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS with no behavior change.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(model): add protocol view, category, severity, author role, and staged diff fields"
```

---

## Phase 3: The engine on the protocol

### Task 11: Identity pinning, the `ReviewDirectory` port, the PR index, and serve wiring

High-risk: yes

help-me-pick: implement L4 (hours=4 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** spec 2.7 (pin once; a local review pins at open; a PR review pins from verified metadata and stays loading without canonical writes; `serve` never reads the PR index), 2.9 (PR index envelope, lowercase path, own lock, written on open), 2.10 (`serve` rows), 3.2 (socket placement and daemon exclusivity), 6.1 lock usage for the index.

**Files:**
- Create: `crates/review-core/src/ports/review_dir.rs`, `crates/review-core/src/fakes/review_dir.rs`, `crates/review-core/src/session/identity.rs`, `crates/review-core/src/session/identity_tests.rs`
- Modify: `crates/review-core/src/ports.rs` (`Ports.canonical`, `Ports.review_dir`), `crates/review-core/src/ports/store.rs` (`ReviewStore::bind_review_dir`, `ReviewStore::review_dir`, `SessionRecord.identity`), `crates/review-core/src/fakes.rs` (`create_fake_ports` builds fresh canonical and review-dir fakes; new `create_fake_ports_with_protocol(forge, store, canonical, review_dir, workspace, clock)`), `crates/review-core/src/fakes/store.rs`, `crates/review-core/src/session/{mod,sync,test_support}.rs`, `crates/review-core/src/presenter.rs`
- Create: `crates/review-store-fs/src/pr_index.rs`, `crates/review-store-fs/src/review_dir.rs`
- Modify: `crates/review-store-fs/src/lib.rs` (`FsStore::new_unbound`, `bind_review_dir`), `crates/ava-review/src/commands/serve/mod.rs`, `crates/ava-review/src/commands/serve/tests.rs`, `crates/ava-review/src/commands/mod.rs` (`state_root_inputs()` replacing `state_root_config()` for new code)

**Seams (exact):**

```rust
// ports/review_dir.rs
pub struct PrIndexEntry { pub owner: String, pub repo: String, pub number: u64, pub worktree: String }
pub struct ReviewDirRequest<'a> { pub identity: &'a ReviewIdentity, pub pr: Option<&'a PrIndexEntry> }
pub struct ReviewDirReport { pub warnings: Vec<String> }
pub trait ReviewDirectory: Send {
    /// The XDG inputs every identity is computed from.
    fn state_root(&self) -> StateRootInputs;
    /// Refuses when a live daemon already serves the review dir, then (Task 23) imports legacy
    /// state once, then records the PR index entry when `pr` is given.
    fn prepare(&self, request: &ReviewDirRequest<'_>) -> Result<ReviewDirReport>;
}
// ReviewSession
pub fn open(number: u64, ports: Ports) -> Result<Self>;                    // pending until verified metadata
pub fn open_local(context: LocalReviewContext, ports: Ports) -> Result<Self>; // pins from context.comparison
pub fn try_pin_pr_identity(&mut self) -> Result<bool>;                    // one forge.pull_request call
pub fn review_identity(&self) -> Option<&ReviewIdentity>;
// review-store-fs
pub struct PrIndexRecord { pub version: u64, pub review_dir: String, pub worktree: String, pub repo_key: String,
    pub branch: String, pub comparison: String, pub updated_at: String }
pub fn build_pr_index_path(state_root: &Path, owner: &str, repo: &str, number: u64) -> Result<PathBuf>;
pub fn write_pr_index(state_root: &Path, owner: &str, repo: &str, number: u64, record: &PrIndexRecord) -> Result<()>;
pub fn read_pr_index(state_root: &Path, owner: &str, repo: &str, number: u64) -> Result<Option<PrIndexRecord>>;
pub struct FsReviewDirectory { /* state_root: StateRootInputs */ }
impl FsReviewDirectory { pub fn new(state_root: StateRootInputs) -> Self; }
```

Behavior: `open_local` probes `workspace.probe_address_inputs()`, builds the identity from `review_dir.state_root()` and `context.comparison`, calls `review_dir.prepare` (no PR), binds `store` and `canonical`, then loads. `open` leaves the identity `None`; its view carries the warning `Waiting for GitHub to report this pull request's base branch before writing review state.` `try_pin_pr_identity` reads `forge.pull_request(number)`, builds the identity with label `origin/<baseRefName>`, prepares with `PrIndexEntry { owner, repo, number, worktree: identity.repo_root }` (lowercasing happens in `build_pr_index_path`), binds, reloads the private snapshot, writes any daemon record deferred while pending, clears the waiting warning, and emits `protocolStateChanged`. `sync` calls it first while pending; a failure leaves the session pending and is reported as a normal sync failure. `record_daemon_with_socket` defers while pending. `FsStore::new_unbound()` loads an empty snapshot and fails `save` with `the review directory is not pinned yet`; `bind_review_dir(review_dir)` points it at `<review_dir>/.ava-review/`. The index envelope is written by `write_private_atomic` under `pr-<n>.lock` with `ensure_private_dir_chain`. `FsReviewDirectory::prepare` refuses with `another ava-review daemon is already serving <review-dir>` when the socket recorded in the private `session.json` accepts a connection.

`serve` wiring: `run_local` builds `LocalReviewContext` with `comparison` (the `--base` value or `find_default_base_branch`; Task 12 adds `--comparison` and the `HEAD` rule) and opens the session before choosing the socket; `run` opens the PR session, calls `try_pin_pr_identity()` once (an error is narrated on stderr and the session stays pending), and then chooses the socket. Socket path: `<private-dir>/s.sock` when `build_socket_path_from_state_directory` keeps it within the existing 96-byte budget, else the existing temp fallback; a pending PR session always uses the temp fallback. Both paths stop computing the legacy `state_directory`.

- [ ] **Step 1: Write the failing tests**

`crates/review-core/src/session/identity_tests.rs`:

```rust
use review_protocol::identity::create_review_identity_from_inputs;

use super::test_support::Fakes;
use crate::fakes::{sample_address_inputs, sample_local_context, sample_state_root};

#[test]
fn a_local_review_pins_its_identity_at_open_and_prepares_its_dir() {
    let fakes = Fakes::new(100);
    let session = fakes.open_local(sample_local_context("develop"));
    let identity = session.review_identity().expect("pinned");
    let expected = create_review_identity_from_inputs(&sample_state_root(), &sample_address_inputs(), "develop").expect("valid");
    assert_eq!(identity, &expected);
    assert_eq!(identity.repo_key, "octo/widgets");
    assert_eq!(fakes.review_dir.prepared_dirs(), [identity.review_dir.clone()]);
    assert_eq!(fakes.store.bound_dir(), Some(identity.review_dir.clone()));
    let view = session.view();
    assert_eq!(view.protocol.expect("protocol").identity.expect("identity").comparison, "develop");
}

#[test]
fn a_pr_review_waits_for_verified_base_metadata_then_pins_and_indexes_it() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open();
    let pending = session.view().protocol.expect("protocol");
    assert!(pending.identity.is_none());
    assert!(pending.warnings[0].message.contains("base branch"));
    assert!(fakes.review_dir.prepared_dirs().is_empty(), "nothing is prepared before metadata");
    session.sync().expect("syncs");
    let identity = session.review_identity().expect("pinned");
    assert_eq!(identity.comparison, "origin/main");
    let (request_dir, pr_entry) = fakes.review_dir.last_request().expect("prepared");
    assert_eq!(request_dir, identity.review_dir);
    assert_eq!(pr_entry.expect("pr").number, 7);
}

#[test]
fn a_daemon_record_made_while_pending_is_written_once_pinned() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open();
    session.record_daemon_with_socket(42, "/work/widgets", Some("/tmp/s.sock")).expect("deferred");
    assert_eq!(fakes.store.save_count(), 0);
    session.sync().expect("syncs");
    assert_eq!(fakes.store.saved().session.socket.as_deref(), Some("/tmp/s.sock"));
}

#[test]
fn a_failed_metadata_read_keeps_the_review_pending() {
    let fakes = Fakes::new(100);
    fakes.forge.fail_reads_with(Some("offline"));
    let mut session = fakes.open();
    assert!(session.sync().is_err());
    assert!(session.review_identity().is_none());
}
```

(Add to `fakes.rs`: `sample_local_context(comparison) -> LocalReviewContext`, `sample_address_inputs() -> AddressInputs` (the `FakeWorkspace` defaults from Task 9), and `sample_state_root() -> StateRootInputs` (`xdg_state_home: Some("/state")`, `home: "/home/u"`), which `MemoryReviewDirectory::state_root` returns. Add `MemoryStore::bound_dir()` and `MemoryReviewDirectory::{prepared_dirs, last_request}`; `Fakes` in `session/test_support.rs` gains `canonical: MemoryCanonicalStore` and `review_dir: MemoryReviewDirectory` and builds ports with `create_fake_ports_with_protocol`.)

`crates/review-store-fs/src/pr_index.rs` tests:

```rust
#[test]
fn the_pr_index_lowercases_owner_and_repo_and_round_trips() {
    let root = tempfile::tempdir().unwrap();
    let record = PrIndexRecord { version: 1, review_dir: "/s/r".into(), worktree: "/w".into(), repo_key: "octo/widgets".into(),
        branch: "pr-7".into(), comparison: "origin/main".into(), updated_at: "2026-12-07T10:00:00Z".into() };
    write_pr_index(root.path(), "Octo", "Widgets", 7, &record).unwrap();
    assert!(root.path().join(".ava-review/prs/octo/widgets/pr-7.json").is_file());
    assert!(!root.path().join(".ava-review/prs/octo/widgets/pr-7.lock").exists());
    assert_eq!(read_pr_index(root.path(), "OCTO", "widgets", 7).unwrap(), Some(record));
}

#[test]
fn a_newer_pr_index_is_refused_and_unsafe_components_are_rejected() {
    let root = tempfile::tempdir().unwrap();
    let path = build_pr_index_path(root.path(), "octo", "widgets", 7).unwrap();
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(&path, "{\"version\": 2}\n").unwrap();
    assert!(read_pr_index(root.path(), "octo", "widgets", 7).unwrap_err().to_string().contains("version 2"));
    assert!(build_pr_index_path(root.path(), "..", "widgets", 7).is_err());
}
```

`crates/review-store-fs/src/review_dir.rs` test: start a `UnixListener` on a temp socket, write a private `session.json` recording it, and assert `prepare` fails naming the review dir; drop the listener and assert `prepare` succeeds and writes the PR index.

`crates/ava-review/src/commands/serve/tests.rs`: update the existing socket-path tests for the private-dir location and add `a_pending_pr_session_uses_the_temp_socket_fallback` against the pure chooser `choose_socket_path(private_dir: Option<&Path>, pid: u32) -> SocketChoice`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features identity && cargo test -p review-store-fs pr_index review_dir && cargo test -p ava-review serve`
Expected: FAIL to compile (`no method named review_identity`, `cannot find function write_pr_index`).

- [ ] **Step 3: Implement**

Follow the behavior paragraph above. Keep `session/identity.rs` holding `ProtocolState { identity: Option<ReviewIdentity>, warnings: BTreeMap<WarningKey, ProtocolWarning>, pending_daemon: Option<DaemonRecord> }` (`WarningKey` is a private ordered enum such as `PendingBase`, `CanonicalFile(&'static str)`, `PrivateFile(String)`, `BaseFetch`, `ForkOrigin`, `DetachedPr`, `Unhashable(String)`, so warnings replace rather than accumulate), and have the presenter build `SessionView.protocol` from it. `LocalReviewContext.comparison` and `scope_kind` are filled from the pinned identity.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(session): pin the review identity, prepare review dirs, and write the PR index"
```

---

### Task 12: CLI comparison flags, target resolution, and the Rust palette

High-risk: yes

help-me-pick: implement L4 (hours=3 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** A2 (`--base HEAD` is `.`), A3 (default comparison and its failure naming `--comparison`), A7 and 2.9 (`state-path --pr` and the CLI `--pr`/`--repo` fallback read the index; a miss names the worktree and `--comparison`), 2.10 (`local`, `state-path`, `threads`/`reply`/`prepass-write` rows), 8.2 (flag table, exit `2` on conflicts, palette registration), D9 (explicit target first, then `AVA_REVIEW_COMPARISON`, then `AVA_REVIEW_PR`, then the default; `AVA_REVIEW_DIR` informational).

**Files:**
- Create: `crates/ava-review/src/commands/target.rs`
- Modify: `crates/ava-review/src/cli/mod.rs`, `crates/ava-review/src/cli/tests.rs`, `crates/ava-review/src/commands/{mod,local,state_path,socket_client,threads,reply,prepass_write}.rs`, `crates/ava-review/src/commands/serve/mod.rs`
- Modify: `crates/ava-review/src/tui_schema/{specs,steps,convert,prefill}.rs`, `crates/ava-review/src/tui_schema/specs/discovery.rs`, `crates/ava-review/src/tui_schema/tests/{specs,convert,prefill}.rs`
- Test: `crates/ava-review/tests/agent_cli.rs` and `crates/ava-review/tests/agent_cli/{prepass,support}.rs`

**CLI surface (exact):**

| Command | New or changed flags |
| --- | --- |
| `local` | `--comparison <C>` (`.`, `working`, `staged`, or a ref), `conflicts_with = "base"`; `--base <REF>` stays (`HEAD` means `.`) |
| `serve` | `--comparison <C>` with `requires = "is_local"`, `conflicts_with_all = ["pr", "base"]` |
| `state-path` | `--comparison <C>` and `--base <REF>`, both `conflicts_with = "pr"` and with each other; `--local` stays the worktree default |
| `threads`, `reply`, `prepass-write` | `--comparison <C>` with `conflicts_with = "pr"` |

All conflicts are clap errors, so they exit `2`.

**Seams (exact):**

```rust
// commands/target.rs
pub fn comparison_from_flags(comparison: Option<&str>, base: Option<&str>) -> Result<Option<String>>; // base "HEAD" -> "."; validates refs
pub struct CliTargetFlags<'a> { pub comparison: Option<&'a str>, pub pr: Option<u64>, pub repo: Option<&'a str> }
pub struct CliTargetEnv { pub comparison: Option<String>, pub pr: Option<u64> }
pub enum CliTarget { Comparison(String), PrIndex { number: u64, repo: Option<String> }, DefaultComparison }
pub fn select_cli_target(flags: &CliTargetFlags<'_>, env: &CliTargetEnv) -> CliTarget;
pub struct ResolvedTarget { pub review_dir: PathBuf, pub comparison: String, pub worktree: Option<PathBuf> }
pub fn resolve_cli_target(target: &CliTarget, current_directory: &Path, state_root: &StateRootInputs) -> Result<ResolvedTarget>;
pub fn build_pr_index_miss_message(owner: &str, repo: &str, number: u64, default_worktree: Option<&Path>) -> String;
```

`select_cli_target` precedence: explicit `--comparison`, else explicit `--pr` (with optional `--repo`), else env `AVA_REVIEW_COMPARISON`, else env `AVA_REVIEW_PR`, else `DefaultComparison`. `resolve_cli_target` probes the current worktree for `Comparison` and `DefaultComparison` (the default uses `find_default_base_branch`), and reads the PR index for `PrIndex` (repository from `--repo`, else `infer_origin_repo`); a miss fails with `build_pr_index_miss_message`, for example `no review is recorded for octo/widgets#7. Run the command inside the pull request's worktree (by default /work/widgets-worktrees/pr-7) with --comparison origin/<base-branch>, or open the review once with :AvaReview open 7.`

Socket discovery for `threads`/`reply`/`prepass-write` stays first: `--socket`, then `$AVA_REVIEW_SOCKET`, then the socket recorded in `<review_dir>/.ava-review/session.json` of the resolved target. With no daemon, the offline store binds to the resolved review dir (`FsStore::new_unbound()` plus `bind_review_dir`) and keeps the current `mutate_local_locked` mechanics until Task 15 replaces them with canonical deltas. `state-path` prints the canonical review dir (`ResolvedTarget.review_dir`) and a newline on stdout. `local` JSON gains `"comparison"`, `"scopeKind"`, and `"reviewDir"`. For `.`, `working`, and `staged`, `local` and `serve --local` build `LocalReviewContext { base_ref: "HEAD", base_sha: <HEAD OID>, comparison: <keyword>, .. }` and never resolve the keyword as a ref (Task 20 then switches the diff sides); `local --comparison <keyword>` never probes GitHub for an open PR (D1).

Palette (`crates/ava-review/src/tui_schema/`): `local` replaces `base_mode` with a discriminant-first `comparison_mode` select (`auto` "Auto-detect", `base` "Base ref", `dot` "Uncommitted vs HEAD [.]", `working` "Unstaged vs index [working]", `staged` "Staged vs HEAD [staged]", default `auto`) and a `base` text step shown only for `base`, prefilled with the default comparison of the current worktree (`prefill.rs`, falling back to empty); only `auto` keeps the PR detection steps. `serve` gains the same comparison steps under `session_mode == local`. `state-path` gains them under `session_mode == local`. `threads`, `reply`, and `prepass-write` gain a `comparison` target option beside socket and PR (with the same comparison steps). Every option has a label, helper text, and a `[id]` badge.

- [ ] **Step 1: Write the failing tests**

`target.rs` unit tests:

```rust
#[test]
fn base_head_is_the_dot_scope_and_comparison_head_is_a_base_ref() {
    assert_eq!(comparison_from_flags(None, Some("HEAD")).unwrap().as_deref(), Some("."));
    assert_eq!(comparison_from_flags(Some("HEAD"), None).unwrap().as_deref(), Some("HEAD"));
    assert_eq!(comparison_from_flags(Some("working"), None).unwrap().as_deref(), Some("working"));
    assert!(comparison_from_flags(Some("-oops"), None).is_err());
}

#[test]
fn an_explicit_target_beats_environment_hints() {
    let env = CliTargetEnv { comparison: Some("develop".into()), pr: Some(9) };
    let flags = CliTargetFlags { comparison: None, pr: Some(7), repo: Some("octo/widgets") };
    assert!(matches!(select_cli_target(&flags, &env), CliTarget::PrIndex { number: 7, .. }));
    let flags = CliTargetFlags { comparison: Some("staged"), pr: None, repo: None };
    assert!(matches!(select_cli_target(&flags, &env), CliTarget::Comparison(label) if label == "staged"));
}

#[test]
fn the_comparison_hint_beats_the_pr_hint_and_both_beat_the_default() {
    let none = CliTargetFlags { comparison: None, pr: None, repo: None };
    let both = CliTargetEnv { comparison: Some("develop".into()), pr: Some(9) };
    assert!(matches!(select_cli_target(&none, &both), CliTarget::Comparison(label) if label == "develop"));
    let pr_only = CliTargetEnv { comparison: None, pr: Some(9) };
    assert!(matches!(select_cli_target(&none, &pr_only), CliTarget::PrIndex { number: 9, repo: None }));
    let empty = CliTargetEnv { comparison: None, pr: None };
    assert!(matches!(select_cli_target(&none, &empty), CliTarget::DefaultComparison));
}

#[test]
fn an_index_miss_names_the_worktree_and_the_comparison_flag() {
    let message = build_pr_index_miss_message("octo", "widgets", 7, Some(Path::new("/work/widgets-worktrees/pr-7")));
    assert!(message.contains("/work/widgets-worktrees/pr-7") && message.contains("--comparison"), "{message}");
}
```

`cli/tests.rs`:

```rust
#[test]
fn comparison_and_base_together_are_a_usage_error() {
    let error = Cli::try_parse_from(["ava-review", "state-path", "--comparison", ".", "--base", "main"]).unwrap_err();
    assert_eq!(error.exit_code(), 2);
    let error = Cli::try_parse_from(["ava-review", "reply", "loc-1", "--body", "x", "--comparison", ".", "--pr", "7"]).unwrap_err();
    assert_eq!(error.exit_code(), 2);
}
```

`crates/ava-review/tests/agent_cli.rs` (temp `XDG_STATE_HOME`, temp git repo with an `origin`): `state_path_prints_the_canonical_review_dir_for_each_scope` (`.`, `working`, `staged`, `develop` against `review_protocol` identities computed in the test), `state_path_from_the_pr_index` (seed the index with `review_store_fs::write_pr_index`), `state_path_index_miss_exits_1_with_guidance`, and `offline_reply_uses_the_comparison_env_hint_before_the_pr_hint`. Update existing offline tests to seed state under the resolved review dir instead of `pr_state_directory`.

`crates/ava-review/src/tui_schema/tests/specs.rs`: `local_comparison_discriminant_skips_irrelevant_steps` (only `base` shows the text step; only `auto` shows PR detection steps), `state_path_and_serve_show_comparison_steps_only_for_local`, `agent_commands_offer_comparison_targeting`; `tests/convert.rs`: `answers_build_comparison_flags` (each option converts to the right `Command` fields: `dot` to `Some(".")`, `base` to the typed ref, `auto` to `None`).

- [ ] **Step 2: Run red**

Run: `cargo test -p ava-review --all-features`
Expected: FAIL to compile (`unresolved import crate::commands::target`).

- [ ] **Step 3: Implement**

Implement the table and seams above. Keep `commands/mod.rs`'s `get_pr_number_from_flag_or_env` only for `checkout`; the agent commands use `target.rs`. Keep each command function under 45 lines by moving decisions into `target.rs`.

- [ ] **Step 4: Run green, including the Rust palette parity suite**

Run: `cargo test -p ava-review --all-features && cargo test -p ava-review --all-features tui_schema && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/ava-review Cargo.lock
git commit -m "feat(cli): add --comparison targeting, PR index lookup, and palette steps"
```

---

### Task 13: Identity drift, the pause, and protocol warnings

High-risk: no

help-me-pick: implement L2 (hours=2 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** A5 and spec 2.7 (drift kinds, pause scope, refusal text naming `:AvaReview retarget` and reopening, self-clearing, GitHub-only actions continue), C4 (`protocolStateChanged`), the drift half of the "Identity" row of 11.2.

**Files:**
- Modify: `crates/review-core/src/session/identity.rs`, `crates/review-core/src/session/{worktree_watch,sync,local,viewed,agent_loop}.rs`, `crates/review-core/src/presenter.rs`
- Test: `crates/review-core/src/session/identity_tests.rs`

**Seams (exact):**

```rust
impl ReviewSession {
    /// Fails when canonical writes or dispatch are paused (pending identity or drift).
    pub(super) fn ensure_protocol_writable(&self, action: &str) -> Result<()>;
    /// Re-probes the branch input and sets or clears branch drift; true when it changed.
    pub(super) fn check_branch_drift(&mut self) -> Result<bool>;
    /// Sets or clears PR base drift from a pulled `baseRefName`; true when it changed.
    pub(super) fn check_pr_base_drift(&mut self, base_ref_name: &str) -> bool;
}
```

Refusal texts (tests assert the substrings `:AvaReview retarget` and `reopen`):
- drift: `review paused: it is pinned to <pinned> but the worktree now shows <observed>. Run :AvaReview retarget to move the review there, or reopen the review.`
- pending: `review state is not writable yet: waiting for GitHub to report this pull request's base branch.`

`check_branch_drift` runs in `poll_worktree_files` (the 2 s tick); `DriftKind::DetachedHead` when the observed branch starts with `detached-`, else `Branch`. `check_pr_base_drift` runs in `apply_pull` and uses `DriftKind::PrBase` with pinned and observed as `origin/<name>` labels. Any change emits `protocolStateChanged`. The guard is called by: `comment_with_origin(.., Origin::Local)`, every local reply/edit/delete/resolve/reaction, `set_viewed_paths`, `update_local_anchors`, `refresh_worktree` renames, `prepare_send`, `prepare_prepass`, `confirm_send`, and (Task 21) `prepare_prep`. Tick-driven writes (disk re-anchoring, disk-hash dismissal) skip silently while paused. GitHub comments, `push`, `submit_review`, and pulls are never guarded.

- [ ] **Step 1: Write the failing tests**

```rust
#[test]
fn switching_branches_pauses_canonical_writes_and_dispatch_until_it_returns() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_local(sample_local_context("develop"));
    fakes.workspace.set_branch_input("other");
    session.poll_worktree_files().expect("ticks");
    let protocol = session.view().protocol.expect("protocol");
    assert!(protocol.is_paused);
    assert_eq!(protocol.drift.expect("drift").observed, "other");
    let error = session.comment_with_origin(Anchor::line("src/a.rs", 1), "hi", Origin::Local).expect_err("paused").to_string();
    assert!(error.contains(":AvaReview retarget") && error.contains("reopen"), "{error}");
    assert!(session.prepare_send(None, AgentKind::Claude).is_err());
    fakes.workspace.set_branch_input("feature/x");
    session.poll_worktree_files().expect("ticks");
    assert!(!session.view().protocol.expect("protocol").is_paused);
}

#[test]
fn a_new_detached_sha_is_detached_head_drift_and_github_actions_continue() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_synced();
    fakes.workspace.set_branch_input("detached-0123456789ab");
    session.poll_worktree_files().expect("ticks");
    assert_eq!(session.view().protocol.expect("p").drift.expect("d").kind, DriftKind::DetachedHead);
    session.comment_with_origin(Anchor::line("src/a.rs", 1), "on GitHub", Origin::Github).expect("GitHub writes continue");
    session.sync().expect("pulls continue");
}

#[test]
fn a_changed_pr_base_is_pr_base_drift_and_emits_protocol_state_changed() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_synced();
    let events = session.subscribe();
    let mut pr = sample_pr();
    pr.base_ref = "release".into();
    fakes.forge.set_pr(pr);
    session.sync().expect("syncs");
    let drift = session.view().protocol.expect("p").drift.expect("d");
    assert_eq!((drift.kind, drift.pinned.as_str(), drift.observed.as_str()), (DriftKind::PrBase, "origin/main", "origin/release"));
    assert!(events.try_iter().any(|event| matches!(event, Event::ProtocolStateChanged { .. })));
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features identity`
Expected: FAIL (`no method named set_branch_input` or drift assertions fail).

- [ ] **Step 3: Implement and wire the guard into the listed call sites**

Order: (1) a pure `classify_branch_drift(pinned: &str, observed: &str) -> Option<DriftKind>` (`None` when equal, `DetachedHead` when the observed branch starts with `detached-`, else `Branch`) with unit tests; (2) `ProtocolState` gains `drift: Option<DriftView>`; `check_branch_drift` and `check_pr_base_drift` set or clear it and return whether it changed, and the callers publish `protocolStateChanged` with the fresh view; (3) `ensure_protocol_writable` returns the pending text when no identity is pinned and the drift text when drift is set; (4) call it first in every listed public method, and make the tick-driven writers return early without error while paused; (5) the presenter sets `is_paused` and `drift`.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-core
git commit -m "feat(session): detect identity drift and pause canonical writes and dispatch"
```

---
### Task 14: Canonical viewed state, content hashes, holds, and pull reconciliation

High-risk: yes

help-me-pick: implement L4 (hours=5 cause=known material=unfamiliar stakes=high verified=yes)

**Spec coverage:** B9, B10, B11, B13 (raw disk bytes in every scope), D3, spec 5.1 to 5.6 in full, the C5 half for `viewed.json`, the "Viewed" row of 11.2.

**Files:**
- Create: `crates/review-core/src/viewed_sync/{mod,dismissal,pull,promotion,toggle}.rs`, `crates/review-core/src/viewed_sync/tests.rs`, `crates/review-core/src/session/canonical.rs`
- Modify: `crates/review-core/src/ports/store.rs` (`SyncRegistry.viewed_holds`, `ViewedHold`; drop `LocalStoreState.local_viewed`), `crates/review-core/src/viewed.rs` (keep `drop_stale_marks`, `collect_directory_toggle_paths`, `is_path_in_directory`; `apply_queued` no longer feeds the view), `crates/review-core/src/session/{mod,viewed,local_files,sync,collapsed}.rs`, `crates/review-core/src/presenter.rs`, `crates/review-core/src/lib.rs`
- Test: `crates/review-core/src/session/viewed/tests.rs`, `crates/review-core/src/session/local_files/tests.rs`, `crates/review-core/src/session/sync/tests.rs`

**Seams (exact):**

```rust
// ports/store.rs
pub struct ViewedHold { pub since: String, pub github_state: ViewedState }   // camelCase
// SyncRegistry gains: #[serde(default)] pub viewed_holds: BTreeMap<String, ViewedHold>,
// viewed_sync
pub fn create_toggle_entries(paths: &[String], is_viewed: bool, hashes: &BTreeMap<String, DiskHash>, now: &str) -> ToggleEntries;
pub struct ToggleEntries { pub entries: Vec<(String, ViewedEntry)>, pub unhashable: Vec<(String, String)> }
pub fn plan_disk_dismissals(document: &ViewedDocument, hashes: &BTreeMap<String, DiskHash>, now: &str) -> Vec<ViewedCas>;
pub struct PullInput<'a> { pub document: &'a ViewedDocument, pub github_files: &'a [ChangedFile],
    pub queued: &'a BTreeMap<String, bool>, pub holds: &'a BTreeMap<String, ViewedHold>,
    pub hashes: &'a BTreeMap<String, DiskHash>, pub now: &'a str }
pub struct PullPlan { pub writes: Vec<ViewedCas>, pub cleared_holds: Vec<String> }
pub fn plan_pull_writes(input: &PullInput<'_>) -> PullPlan;
pub fn plan_promotions(document: &ViewedDocument, github_files: &[ChangedFile], queued: &BTreeMap<String, bool>,
    hashes: &BTreeMap<String, DiskHash>) -> Vec<String>;                       // paths to enqueue as VIEWED
// session/canonical.rs
pub(super) struct CanonicalModel { pub threads: ThreadsDocument, pub viewed: ViewedDocument,
    pub threads_health: FileHealth, pub viewed_health: FileHealth }
pub(super) enum FileHealth { Good, Corrupt(String), Newer(u64) }
```

Rules:
- A file's viewed state in every view is its `viewed.json` entry, absent meaning `UNVIEWED`. Counts, `additions`, `deletions`, `status`, and `previousPath` come from the private stats (`saved.files`); entries outside the changed set are never pruned and never counted.
- `set_viewed_paths` (after the pause guard): one `ViewedDelta::Set` with `VIEWED` plus the current disk hash (`null` plus a per-path warning when unhashable) or `UNVIEWED` plus `null`, `source: "local"`; then, when linked, PR files are enqueued and sent at once as today, and a `VIEWED` toggle clears that path's hold. Directory and multi-path toggles stay one write and one `viewedChanged`.
- Disk-hash dismissal runs on the 2 s tick and before every pull: a `VIEWED` entry with a non-null hash that differs from a hashable current hash becomes `DISMISSED`, `source: "local"`, old hash kept, `updatedAt` now, through `CompareAndSet` with the entry read as `expected`. In a linked session a dismissed PR file also gets `viewed_holds[path] = { since: now, github_state: <last GitHub state> }` and nothing is sent. Newly dismissed paths still expand their collapsed ancestor directories (`create_collapsed_dirs_after_dismiss`).
- A pull (step order of spec 5.5): disk dismissal, then per PR file with no queued mark and no hold, write only when the state differs: GitHub `VIEWED` to (`VIEWED`, current hash, `github`); `DISMISSED` to (`DISMISSED`, prior hash or `null`, `github`); `UNVIEWED` to (`UNVIEWED`, `null`, `github`) only when an entry exists. A held path stays `DISMISSED` while GitHub says `VIEWED`; GitHub `DISMISSED` or `UNVIEWED` clears the hold and is adopted. Queued marks for files the PR no longer changes are dropped from the private queue only. Promotions (spec 5.6) enqueue `source: "local"` `VIEWED` entries with a non-null hash matching disk whose GitHub state is not `VIEWED`; a null hash never qualifies, and an existing queued mark is never dropped because of a null hash. All of one pull's writes are one `CompareAndSet` delta and one `viewedChanged`.
- While paused (Task 13), pulled files are kept in `pending_pulled_files` and reconciled when the pause ends.
- A corrupt or newer `viewed.json` keeps the last good copy, shows a persistent warning with the file and the fix, and refuses toggles with the store's message; GitHub features keep working.
- Remove `local_viewed`, `promote_adopted_local_viewed`, `prune_stale_local_viewed`, and `dismiss_edited_local_viewed`; local-only files are ordinary `viewed.json` entries and are promoted once they appear in the PR's file list with a matching hash.

- [ ] **Step 1: Write the failing pure tests (`viewed_sync/tests.rs`)**

```rust
use std::collections::BTreeMap;

use review_model::{ChangedFile, ViewedState};
use review_protocol::content_hash::ContentHash;
use review_protocol::documents::viewed::{ViewedDocument, ViewedEntry, ViewedFiles, ViewedSource, ViewedStateValue};

use super::*;
use crate::fakes::changed_file;
use crate::ports::{DiskHash, ViewedHold};

const NOW: &str = "2026-12-07T10:00:00Z";

fn hash(letter: char) -> ContentHash {
    ContentHash::from_sha256_hex(&letter.to_string().repeat(64)).expect("valid")
}

fn entry(state: ViewedStateValue, content_hash: Option<ContentHash>, source: ViewedSource) -> ViewedEntry {
    ViewedEntry { state, content_hash, updated_at: "2026-12-06T10:00:00Z".into(), source }
}

fn document(entries: &[(&str, ViewedEntry)]) -> ViewedDocument {
    let mut files = ViewedFiles::default();
    for (path, value) in entries {
        files.insert((*path).into(), value.clone());
    }
    ViewedDocument { version: 1, files }
}

#[test]
fn disk_dismissal_matrix() {
    let doc = document(&[
        ("changed.rs", entry(ViewedStateValue::Viewed, Some(hash('a')), ViewedSource::Local)),
        ("same.rs", entry(ViewedStateValue::Viewed, Some(hash('b')), ViewedSource::Github)),
        ("null.rs", entry(ViewedStateValue::Viewed, None, ViewedSource::Local)),
        ("gone.rs", entry(ViewedStateValue::Viewed, Some(hash('c')), ViewedSource::Local)),
        ("gitlink", entry(ViewedStateValue::Viewed, Some(hash('d')), ViewedSource::Local)),
        ("dismissed.rs", entry(ViewedStateValue::Dismissed, Some(hash('e')), ViewedSource::Local)),
    ]);
    let hashes = BTreeMap::from([
        ("changed.rs".to_owned(), DiskHash::Hash(hash('z'))),
        ("same.rs".to_owned(), DiskHash::Hash(hash('b'))),
        ("null.rs".to_owned(), DiskHash::Hash(hash('y'))),
        ("gone.rs".to_owned(), DiskHash::Hash(ContentHash::Deleted)),
        ("gitlink".to_owned(), DiskHash::Unhashable("is a directory or gitlink".into())),
        ("dismissed.rs".to_owned(), DiskHash::Hash(hash('x'))),
    ]);
    let writes = plan_disk_dismissals(&doc, &hashes, NOW);
    let paths: Vec<&str> = writes.iter().map(|write| write.path.as_str()).collect();
    assert_eq!(paths, ["changed.rs", "gone.rs"]);
    assert_eq!(writes[0].entry.content_hash, Some(hash('a')), "the old hash is kept");
    assert_eq!(writes[0].entry.source, ViewedSource::Local);
    assert_eq!(writes[0].entry.state, ViewedStateValue::Dismissed);
}

#[test]
fn pull_matrix_writes_only_differences_and_respects_queue_and_holds() {
    let files = vec![
        changed_file("new-viewed.rs", ViewedState::Viewed),
        changed_file("already.rs", ViewedState::Viewed),
        changed_file("held.rs", ViewedState::Viewed),
        changed_file("held-released.rs", ViewedState::Dismissed),
        changed_file("absent-unviewed.rs", ViewedState::Unviewed),
        changed_file("to-unviewed.rs", ViewedState::Unviewed),
        changed_file("queued.rs", ViewedState::Viewed),
        changed_file("new-dismissed.rs", ViewedState::Dismissed),
    ];
    let doc = document(&[
        ("already.rs", entry(ViewedStateValue::Viewed, Some(hash('a')), ViewedSource::Local)),
        ("held.rs", entry(ViewedStateValue::Dismissed, Some(hash('b')), ViewedSource::Local)),
        ("held-released.rs", entry(ViewedStateValue::Dismissed, Some(hash('c')), ViewedSource::Local)),
        ("to-unviewed.rs", entry(ViewedStateValue::Viewed, Some(hash('d')), ViewedSource::Local)),
        ("queued.rs", entry(ViewedStateValue::Unviewed, None, ViewedSource::Local)),
    ]);
    let holds = BTreeMap::from([
        ("held.rs".to_owned(), ViewedHold { since: NOW.into(), github_state: ViewedState::Viewed }),
        ("held-released.rs".to_owned(), ViewedHold { since: NOW.into(), github_state: ViewedState::Viewed }),
    ]);
    let queued = BTreeMap::from([("queued.rs".to_owned(), false)]);
    let hashes = BTreeMap::from([("new-viewed.rs".to_owned(), DiskHash::Hash(hash('n')))]);
    let plan = plan_pull_writes(&PullInput { document: &doc, github_files: &files, queued: &queued, holds: &holds, hashes: &hashes, now: NOW });
    let written: Vec<(&str, ViewedStateValue, ViewedSource)> = plan.writes.iter().map(|write| (write.path.as_str(), write.entry.state, write.entry.source)).collect();
    assert_eq!(written, [
        ("new-viewed.rs", ViewedStateValue::Viewed, ViewedSource::Github),
        ("held-released.rs", ViewedStateValue::Dismissed, ViewedSource::Github),
        ("to-unviewed.rs", ViewedStateValue::Unviewed, ViewedSource::Github),
        ("new-dismissed.rs", ViewedStateValue::Dismissed, ViewedSource::Github),
    ]);
    assert_eq!(plan.writes[0].entry.content_hash, Some(hash('n')));
    assert_eq!(plan.writes[1].entry.content_hash, Some(hash('c')), "the prior hash is kept");
    assert_eq!(plan.writes[3].entry.content_hash, None);
    assert_eq!(plan.cleared_holds, ["held-released.rs"]);
}

#[test]
fn promotion_needs_a_local_viewed_entry_with_a_matching_non_null_hash() {
    let files = vec![changed_file("match.rs", ViewedState::Unviewed), changed_file("null.rs", ViewedState::Unviewed),
                     changed_file("github.rs", ViewedState::Unviewed), changed_file("done.rs", ViewedState::Viewed)];
    let doc = document(&[
        ("match.rs", entry(ViewedStateValue::Viewed, Some(hash('a')), ViewedSource::Local)),
        ("null.rs", entry(ViewedStateValue::Viewed, None, ViewedSource::Local)),
        ("github.rs", entry(ViewedStateValue::Viewed, Some(hash('b')), ViewedSource::Github)),
        ("done.rs", entry(ViewedStateValue::Viewed, Some(hash('c')), ViewedSource::Local)),
        ("local-only.rs", entry(ViewedStateValue::Viewed, Some(hash('d')), ViewedSource::Local)),
    ]);
    let hashes = BTreeMap::from([
        ("match.rs".to_owned(), DiskHash::Hash(hash('a'))), ("github.rs".to_owned(), DiskHash::Hash(hash('b'))),
        ("done.rs".to_owned(), DiskHash::Hash(hash('c'))), ("local-only.rs".to_owned(), DiskHash::Hash(hash('d'))),
    ]);
    assert_eq!(plan_promotions(&doc, &files, &BTreeMap::new(), &hashes), ["match.rs"]);
    let queued = BTreeMap::from([("null.rs".to_owned(), true)]);
    assert!(plan_promotions(&doc, &files, &queued, &hashes).iter().all(|path| path != "null.rs"), "an already queued intent is left alone");
}
```

Session-level tests (`session/viewed/tests.rs`) assert: a linked toggle writes `viewed.json` through the canonical fake once, sends one forge call, and emits one `viewedChanged`; an unhashable toggle writes a null hash and a warning; a disk edit on the tick dismisses with a hold and sends nothing; a pull that still says `VIEWED` keeps the held file `DISMISSED`; a pull that writes nothing performs no canonical apply (`canonical.apply_count()` unchanged); a corrupt `viewed.json` keeps the view available and refuses a toggle with a message naming `viewed.json`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features viewed`
Expected: FAIL to compile (`unresolved import super::plan_disk_dismissals`).

- [ ] **Step 3: Implement the pure module, then switch the session**

Implement the rules above. In the session, `CanonicalModel` is loaded at bind (Task 11) from `canonical.load_viewed()`; a `Corrupt`/`Newer` result sets `viewed_health` and a `WarningKey::CanonicalFile("viewed.json")` warning. Build the `hashes` map only for paths the plan needs (the changed set plus `VIEWED` entries), through `workspace.disk_content_hash`.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-core crates/review-store-fs
git commit -m "feat(session): store viewed state in canonical viewed.json with holds and pull reconciliation"
```

---

### Task 15: Canonical local threads, derived agent state, and private thread metadata

High-risk: yes

help-me-pick: implement L4 (hours=5 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** B4, B5, B6, B7, B8, spec 4.1 to 4.6 in full, C5 for `threads.json`, C10 (`agentReply` and `prepassWrite` as canonical deltas, `PrepassFinding` category and severity), the offline `threads`/`reply`/`prepass-write` writes through `threads.lock`, the "Deltas" (session half) and CLI rows of 11.2.

**Files:**
- Create: `crates/review-core/src/canonical_threads.rs` (+ `canonical_threads/tests.rs`)
- Modify: `crates/review-core/src/ports/store.rs` (replace `LocalStoreState` with `ThreadsMeta` and `UiState`; `StoreSnapshot { session, files, registry, meta, ui }`), `crates/review-core/src/session/{mod,local,agent_loop,worktree_watch,collapsed,canonical}.rs`, `crates/review-core/src/session/local_files/rename.rs`, `crates/review-core/src/session/comments/helpers.rs` (`split_and_save_threads` persists GitHub threads only), `crates/review-core/src/agent.rs` (`select_dispatchable_threads` reads derived state), `crates/review-core/src/fakes/store.rs`, `crates/review-core/src/contract.rs`
- Modify: `crates/review-store-fs/src/{lib,format}.rs` (write `threads-meta.json` and `ui.json` v1 envelopes in the bound private dir instead of `local.json`; delete `mutate_local_locked`), delete `crates/review-store-fs/src/lock.rs`
- Modify: `crates/review-rpc/src/params.rs` (findings keep `category`/`severity`), `crates/review-rpc/src/server/agent.rs`
- Modify: `crates/ava-review/src/commands/{threads,reply,prepass_write,socket_client}.rs`
- Test: `crates/review-core/src/session/local/tests.rs`, `crates/review-core/src/session/agent_loop/{tests,prepass_tests}.rs`, `crates/review-core/src/session/worktree_watch/tests.rs`, `crates/ava-review/tests/agent_cli.rs`, `crates/ava-review/tests/agent_cli/prepass.rs`, `crates/review-rpc/tests/serve/comments.rs`

**Seams (exact):**

```rust
// ports/store.rs
pub struct ThreadsMeta { pub next_round: u64, pub threads: BTreeMap<String, ThreadMeta> }          // camelCase
pub struct ThreadMeta { #[serde(default, skip_serializing_if = "Option::is_none")] pub dispatch: Option<DispatchRecord>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub promoted_to: Option<String>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")] pub reactions: BTreeMap<String, Vec<Reaction>> }
pub struct DispatchRecord { pub round: u64, pub last_message_id: String }
pub struct UiState { pub collapsed_dirs: BTreeSet<String> }
// canonical_threads.rs (pure)
pub fn create_wire_thread_from_protocol(thread: &ProtocolThread, meta: Option<&ThreadMeta>) -> Thread;
pub fn create_wire_threads_from_documents(document: &ThreadsDocument, meta: &ThreadsMeta) -> Vec<Thread>;
pub fn wire_anchor_to_protocol(anchor: &Anchor, scope_kind: ScopeKind, head_oid: Option<&str>) -> Result<ProtocolAnchor>;
pub fn derive_agent_state(thread: &ProtocolThread, meta: Option<&ThreadMeta>) -> Option<AgentThreadState>;
pub fn build_human_author(viewer_login: Option<&str>, user_env: Option<&str>) -> String;
pub fn create_finding_draft(finding: &PrepassFinding, author: Option<&str>, anchor: ProtocolAnchor) -> ThreadDraft;
pub fn prune_thread_meta(meta: &mut ThreadsMeta, document: &ThreadsDocument);
```

Rules:
- Mapping (spec 4.1): every canonical thread is `Origin::Local`; `diff` anchors appear on the wire as `pr` (`file: null`, `side: RIGHT`, null bounds); `Message.created`/`updated` are the RFC 3339 `createdAt`/`updatedAt`; `authorRole` is set; `viewerDidAuthor = authorRole == human`; `category` and `severity` are set; reactions and `promotedTo` come from `ThreadMeta`; GitHub threads never enter `threads.json`, and every view merges canonical threads with the private GitHub cache in memory.
- Anchors to disk (spec 4.3): `pr` becomes `diff`; `file` anchors carry `side` (`RIGHT` by default); a `range` with `start == end` becomes `line`; `start > end` is refused; `commit` is the full `head_commit()` OID for base-ref labels (local and PR) and `null` for `.`, `working`, and `staged`; a non-hex value becomes `null`.
- Derived agent state (spec 4.5): resolved threads have none; an open thread whose last message is `agent` is `answered`; an open thread whose last message is `human` is `sent` (round from `dispatch`) when `dispatch.lastMessageId` equals the last message ID, else `unsent`. `localUnsentCount` counts `unsent`. Meta for vanished threads or messages is pruned on the next private write.
- Authorship (spec 4.4): compose float messages are `human` with `build_human_author(viewer_login or cached github.json login, $USER)` falling back to `you`; `agentReply` and `prepassWrite` messages are `agent` with the given author, default `agent`. Compose creates `category: comment` with no severity. `prepassWrite` creates `finding` threads; an explicit `category`/`severity` wins over a leading `[critical]`/`[high]`/`[medium]`/`[low]`/`[nit]` body tag, which is otherwise parsed into `severity` and stripped from the body.
- Operations (spec 4.6 table): `comment` local is `CreateThreads`; local `reply` and `agentReply` are `AppendMessage` (a missing thread fails with the store's "removed by another tool" error); `editMessage`, `deleteMessage`, `setResolved` map to their deltas; `toggleReaction` and `promoteThread` touch `ThreadsMeta` only (promotion still creates the GitHub thread first); `prepassWrite` is one `CreateThreads`; `updateLocalAnchors`, disk re-anchoring, and head-move re-anchoring are `UpdateAnchors` compare-and-set built from the anchors the computation started from; `refreshWorktree` renames are one `RenameFile` per renamed path plus one `ViewedDelta::RenameKeys`; `confirmSend` writes only `ThreadsMeta.dispatch` records and `rounds.jsonl`. Ava Review never edits or deletes an agent's message except through an explicit reviewer action on it. Skill-written threads on re-anchorable sides are re-anchored like any other.
- New IDs come from the store (`thr-`/`msg-`); legacy `loc-` IDs are never renumbered; `allocate_local_id` and `next_local_id` are removed. `is_forbidden_github_thread_target` still guards `agentReply`.
- C5: a corrupt or newer `threads.json` keeps the last good document (or empty), shows the persistent warning, and refuses local thread writes with the store's message; GitHub threads keep working.
- Offline CLI (no daemon): `reply` refuses GitHub-shaped and `tmp-` IDs using the private `github.json` registry, then applies `AppendMessage` with role `agent` through `FsCanonicalStore` bound to the resolved review dir; `prepass-write` applies one `CreateThreads` (disk snapshots filled from the worktree as today); `threads` prints canonical plus cached GitHub threads mapped with `create_wire_threads_from_documents` (and `--local` filters to `origin == "local"`). Output JSON shapes stay compatible, with the new additive fields.

- [ ] **Step 1: Write the failing tests**

`canonical_threads/tests.rs`:

```rust
#[test]
fn derived_agent_state_follows_the_last_message_and_the_dispatch_record() {
    let thread = create_protocol_thread_with_roles(&[AuthorRole::Human]);
    assert_eq!(derive_agent_state(&thread, None), Some(AgentThreadState::Unsent));
    let meta = ThreadMeta { dispatch: Some(DispatchRecord { round: 3, last_message_id: thread.messages[0].id.clone() }), ..ThreadMeta::default() };
    assert_eq!(derive_agent_state(&thread, Some(&meta)), Some(AgentThreadState::Sent { round: 3 }));
    let answered = create_protocol_thread_with_roles(&[AuthorRole::Human, AuthorRole::Agent]);
    assert_eq!(derive_agent_state(&answered, Some(&meta)), Some(AgentThreadState::Answered));
    let mut resolved = answered.clone();
    resolved.state = ProtocolThreadState::Resolved;
    assert_eq!(derive_agent_state(&resolved, None), None);
}

#[test]
fn a_human_reply_after_dispatch_makes_the_thread_unsent_again() {
    let thread = create_protocol_thread_with_roles(&[AuthorRole::Human, AuthorRole::Agent, AuthorRole::Human]);
    let meta = ThreadMeta { dispatch: Some(DispatchRecord { round: 1, last_message_id: thread.messages[0].id.clone() }), ..ThreadMeta::default() };
    assert_eq!(derive_agent_state(&thread, Some(&meta)), Some(AgentThreadState::Unsent));
}

#[test]
fn wire_anchors_map_to_protocol_rules() {
    let pr_anchor = wire_anchor_to_protocol(&Anchor { kind: AnchorKind::Pr, file: None, ..Anchor::file("x") }, ScopeKind::Dot, Some(&"a".repeat(40))).unwrap();
    assert_eq!((pr_anchor.kind, pr_anchor.file.as_deref(), pr_anchor.commit.as_deref()), (ProtocolAnchorKind::Diff, None, None));
    let base_ref = wire_anchor_to_protocol(&Anchor::range("a.rs", Side::Right, 4, 4), ScopeKind::BaseRef, Some(&"b".repeat(40))).unwrap();
    assert_eq!(base_ref.kind, ProtocolAnchorKind::Line);
    assert_eq!(base_ref.commit, Some("b".repeat(40)));
    assert!(wire_anchor_to_protocol(&Anchor::range("a.rs", Side::Right, 5, 2), ScopeKind::Working, None).is_err());
    let mut legacy = Anchor::line("a.rs", 1);
    legacy.commit = Some("not-hex".into());
    assert_eq!(wire_anchor_to_protocol(&legacy, ScopeKind::BaseRef, None).unwrap().commit, None);
}

#[test]
fn an_explicit_finding_field_wins_over_a_body_tag_which_is_otherwise_stripped() {
    let finding = PrepassFinding { anchor: Anchor::line("a.rs", 2), body: "[low] tidy this".into(), author: None, category: None, severity: Some(Severity::High) };
    let draft = create_finding_draft(&finding, None, wire_anchor_to_protocol(&finding.anchor, ScopeKind::Dot, None).unwrap());
    assert_eq!((draft.category, draft.severity), (Category::Finding, Some(Severity::High)));
    let tagged = PrepassFinding { severity: None, ..finding };
    let draft = create_finding_draft(&tagged, Some("critic"), wire_anchor_to_protocol(&tagged.anchor, ScopeKind::Dot, None).unwrap());
    assert_eq!((draft.severity, draft.messages[0].body.as_str(), draft.messages[0].author.as_str()), (Some(Severity::Low), "tidy this", "critic"));
}

#[test]
fn the_human_author_falls_back_from_login_to_user_to_you() {
    assert_eq!(build_human_author(Some("octo"), Some("pablo")), "octo");
    assert_eq!(build_human_author(None, Some("pablo")), "pablo");
    assert_eq!(build_human_author(None, Some("  ")), "you");
}
```

Session tests (`session/local/tests.rs`): a local comment lands in the canonical fake as `thr-…`/`msg-…` with `authorRole: human` and `category: comment`; replying after another tool deleted the thread fails with "removed by another tool"; `agent_reply` appends an `agent` message, emits `agentReplied`, and the derived state becomes `answered`; a reaction touches only meta (canonical `apply_count()` unchanged); promotion records `promotedTo` in meta and leaves the canonical thread byte-identical; imported `loc-3` threads keep their IDs after edits. `worktree_watch/tests.rs`: a disk edit re-anchors a skill-written thread; an external anchor edit between read and write wins (the CAS skip leaves the external anchor).

`crates/ava-review/tests/agent_cli.rs`: `offline_reply_appends_an_agent_message_under_threads_lock` (seed `threads.json` with the helper's shape, run `reply`, check `authorRole: agent` and no `threads.lock` left), `offline_reply_refuses_github_thread_ids`, `offline_threads_prints_canonical_and_cached_github_threads`, and the existing concurrent-replies test rewritten against `threads.json` (all replies present). `tests/agent_cli/prepass.rs`: findings with `severity` and with a tag both land as `finding` threads.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features canonical_threads local && cargo test -p ava-review --test agent_cli`
Expected: FAIL to compile (`unresolved import crate::canonical_threads`).

- [ ] **Step 3: Implement**

Implement the rules above. The FS private store writes `threads-meta.json` as `{"version": 1, "nextRound": n, "threads": {...}}` and `ui.json` as `{"version": 1, "collapsedDirs": [...]}` with the existing atomic writer for now (Task 17 adds per-file locks and corrupt handling).

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(session): keep local threads in canonical threads.json with derived agent state"
```

---

### Task 16: Live reload of external writes and the 500 ms protocol tick

High-risk: yes

help-me-pick: implement L4 (hours=3 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** C3, C4, spec 6.5 (event table, no echo, immediate flush), B11 external writes, 7.2 ("replies may arrive through the helper ... detected by the 500 ms tick"), the "Live watcher" row of 11.2, the acceptance criterion "appears in an open review within one second".

**Files:**
- Create: `crates/review-core/src/protocol_events.rs`, `crates/review-core/src/viewed_sync/external.rs`, `crates/review-core/src/session/protocol_reload.rs` (+ `protocol_reload/tests.rs`)
- Modify: `crates/review-core/src/fakes/canonical.rs` (steering: `append_external_message(thread_id, author, role, body)` and `set_external_viewed_entry(path, state, source)`, both bypassing the fake's own write marks so they look external)
- Modify: `crates/review-core/src/{lib,session/mod}.rs`, `crates/review-rpc/src/server.rs` (`ServeOptions.protocol_every`), `crates/review-rpc/src/server/ticker/{mod,tests}.rs`, `crates/ava-review/src/commands/serve/mod.rs` (`protocol_every: Some(Duration::from_millis(500))`)
- Test: `crates/review-rpc/tests/serve/poller.rs`

**Seams (exact):**

```rust
// protocol_events.rs (pure)
pub struct AgentReplyNotice { pub thread_id: String, pub author: String, pub file: Option<String>, pub line: Option<u32> }
pub struct ThreadChangeSummary { pub has_changed: bool, pub agent_replies: Vec<AgentReplyNotice>, pub new_finding_count: usize }
pub fn summarize_thread_changes(before: &ThreadsDocument, after: &ThreadsDocument, meta: &ThreadsMeta) -> ThreadChangeSummary;
// viewed_sync/external.rs (pure)
pub struct ExternalViewedPlan { pub enqueue: Vec<(String, bool)>, pub holds: Vec<String> }
pub fn plan_external_viewed(before: &ViewedDocument, after: &ViewedDocument, pr_paths: &BTreeSet<String>) -> ExternalViewedPlan;
// ReviewSession
pub fn poll_canonical_files(&mut self) -> Result<bool>;   // true when anything was emitted
```

Rules: any canonical thread change emits `threadsChanged`; each thread with a `dispatch` record that gained an agent-role message emits `agentReplied`; new threads with `category: finding` whose messages are all agent-authored emit one `agentPrepassWritten { count }`; any viewed change emits `viewedChanged`; a file turning corrupt or newer (or healthy again) emits `protocolStateChanged`. In a linked session an external change to a `source: "local"` entry of a PR file enqueues `VIEWED` (true) or `UNVIEWED` (false) in the private queue (the existing 20 s retry tick sends it); `DISMISSED` records a hold without a mutation; `source: "github"` entries are never enqueued. Reloading is a read, so it also runs while paused. The ticker gains `protocol_every`; `get_wake_interval_from_intervals` includes it, so the poller wakes at least every 500 ms; the protocol poll runs before the worktree watch in a tick, and events flush to stdio at once.

- [ ] **Step 1: Write the failing tests**

`protocol_reload/tests.rs` (session over fakes, `MemoryCanonicalStore::write_external_threads`):

```rust
#[test]
fn a_helper_reply_on_a_dispatched_thread_emits_agent_replied_and_answers_it() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_local(sample_local_context("develop"));
    let (thread, _) = session.comment_with_origin(Anchor::line("src/a.rs", 1), "why?", Origin::Local).unwrap();
    let dispatch = session.prepare_send(Some(&thread.id), AgentKind::Claude).unwrap();
    session.confirm_send(dispatch.round, AgentRoundKind::Send, &dispatch.thread_ids, &dispatch.prompt).unwrap();
    let events = session.subscribe();
    fakes.canonical.append_external_message(&thread.id, "agent", AuthorRole::Agent, "Done. (abc1234)");
    assert!(session.poll_canonical_files().unwrap());
    let received: Vec<Event> = events.try_iter().collect();
    assert!(received.iter().any(|event| matches!(event, Event::ThreadsChanged { .. })));
    assert!(received.iter().any(|event| matches!(event, Event::AgentReplied { thread_id, .. } if *thread_id == thread.id)));
    let answered = session.threads().iter().find(|candidate| candidate.id == thread.id).unwrap().agent.clone();
    assert_eq!(answered, Some(AgentThreadState::Answered));
}

#[test]
fn own_writes_do_not_echo_and_a_quiet_poll_emits_nothing() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_local(sample_local_context("develop"));
    session.comment_with_origin(Anchor::line("src/a.rs", 1), "x", Origin::Local).unwrap();
    let events = session.subscribe();
    assert!(!session.poll_canonical_files().unwrap());
    assert_eq!(events.try_iter().count(), 0);
}

#[test]
fn external_local_viewed_writes_enqueue_and_dismissals_hold_in_a_linked_session() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_synced();
    fakes.canonical.set_external_viewed_entry("src/b.rs", ViewedStateValue::Viewed, ViewedSource::Local);
    fakes.canonical.set_external_viewed_entry("src/a.rs", ViewedStateValue::Dismissed, ViewedSource::Local);
    session.poll_canonical_files().unwrap();
    let registry = fakes.store.saved().registry;
    assert_eq!(registry.queued_viewed.get("src/b.rs"), Some(&true));
    assert!(registry.viewed_holds.contains_key("src/a.rs"));
    assert!(fakes.forge.viewed_calls().is_empty(), "the watcher enqueues only");
}

#[test]
fn an_external_github_source_write_is_never_enqueued() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_synced();
    fakes.canonical.set_external_viewed_entry("src/b.rs", ViewedStateValue::Viewed, ViewedSource::Github);
    session.poll_canonical_files().unwrap();
    assert!(fakes.store.saved().registry.queued_viewed.is_empty());
}
```

`crates/review-rpc/tests/serve/poller.rs` (real files): build the session with `FsCanonicalStore` bound to a temp review dir (the other ports fakes), serve with `protocol_every = 500 ms`, write a valid `threads.json` holding one thread with `std::fs::write` through a temp-file rename, and assert a `threadsChanged` event notification arrives within 1 s; then send `agentReply` over the socket for that thread and assert exactly one `threadsChanged` follows (the tick does not echo it).

`crates/review-rpc/src/server/ticker/tests.rs`: `the_wake_interval_includes_the_protocol_tick` and `a_protocol_tick_runs_without_a_poll_interval`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features protocol_reload && cargo test -p review-rpc`
Expected: FAIL to compile (`no method named poll_canonical_files`).

- [ ] **Step 3: Implement**

Order: (1) `protocol_events.rs` and `viewed_sync/external.rs` as pure functions with unit tests mirroring the rules; (2) `poll_canonical_files` calls `ports.canonical.poll_external()`, compares each changed file with the in-memory `CanonicalModel`, replaces the model (or sets its health), rebuilds the merged thread list, saves the private queue and holds when the external viewed plan changed them, and publishes `threadsChanged`, then each `agentReplied`, then `agentPrepassWritten`, then `viewedChanged`, then `protocolStateChanged`; (3) add `protocol_every` to `ServeOptions`, `TickerConfig`, and `TickerActions` (`should_poll_protocol`), include it in `get_wake_interval_from_intervals`, and call `poll_canonical_files` before `poll_worktree_files` in `run_ticker_tick`; (4) `serve` sets `protocol_every: Some(Duration::from_millis(500))`.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(rpc): reload external protocol writes on a 500 ms tick with exact events"
```

---

### Task 17: Private envelopes under `.ava-review/`

High-risk: yes

help-me-pick: implement L4 (hours=4 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** B1, spec 3 layout, 3.1 (every envelope, version rules, same lock and atomic protocol), 3.2 (`s.sock` in the private dir), C5 for private files, spec 6.1 lock order for private files.

**Files:**
- Create: `crates/review-store-fs/src/private/{mod,envelopes}.rs`
- Move: `crates/review-store-fs/src/format.rs` to `crates/review-store-fs/src/legacy/format.rs` and `crates/review-store-fs/src/paths.rs` to `crates/review-store-fs/src/legacy/paths.rs` (both become legacy readers for Task 23; nothing else uses them), create `crates/review-store-fs/src/legacy/mod.rs`
- Delete: `crates/review-store-fs/src/retarget.rs` and the `FsStore` overrides of `retarget_to_pr`/`finalize_retarget` (the trait defaults stay until Task 19), `crates/review-store-fs/src/concurrency_tests.rs` (replaced below), the old `write_atomic` if unused
- Modify: `crates/review-core/src/ports/store.rs` (`ReviewStore::refused_files`), `crates/review-core/src/session/identity.rs` (private warnings), `crates/review-store-fs/src/lib.rs`
- Test: `crates/review-store-fs/tests/private_store.rs`

**Envelopes (exact):**

| File | Body (`version: 1` plus) | Lock |
| --- | --- | --- |
| `session.json` | `pid`, `socket`, `agentSessionId`, `agentKind`, `worktree`, `pr` (with `baseSha`), `lastSyncedAt`, `identity` | `session.lock` |
| `github.json` | `pendingReviewId`, `viewerLogin`, `nextTempId`, `idMap`, `agreedBodies`, `threads`, `queuedOps`, `mentionCandidates`, `queuedViewed`, `viewedHolds` | `github.lock` |
| `files.json` | `files`: path to `{ additions, deletions, status, previousPath, isLocalOnly }` (no viewed state) | `files.lock` |
| `threads-meta.json` | `nextRound`, `threads` (Task 15 shape) | `threads-meta.lock` |
| `ui.json` | `collapsedDirs` | `ui.lock` |
| `rounds.jsonl` | one `AgentRound` JSON per line, `0600`, appended | `rounds.lock` |

Rules: a missing file is the default; a missing or non-integer `version` is corrupt; a newer version is refused and never overwritten; an older one is invalid. `FsStore` remembers the last bytes it read or wrote per file and `save` writes only files whose encoded bytes changed, each under its own lock in file-name order; when a changed file is refused, the others are written and `save` fails with `refusing to write <path>: <reason>; repair or remove the file` (corrupt) or `...; upgrade Ava Review` (newer). `refused_files()` lists them for the session's persistent warnings. Directories are created with `ensure_private_dir_chain` (`0700`), files with `write_private_atomic` (`0600`).

- [ ] **Step 1: Write the failing tests**

`crates/review-store-fs/tests/private_store.rs`:

```rust
//! The private store: v1 envelopes under `<review-dir>/.ava-review/`.

use std::os::unix::fs::PermissionsExt;

use review_core::contract::{check_review_store, check_review_store_rounds};
use review_core::ports::ReviewStore;
use review_store_fs::FsStore;

fn bound_store(review_dir: &std::path::Path) -> FsStore {
    let store = FsStore::new_unbound();
    store.bind_review_dir(review_dir).unwrap();
    store
}

#[test]
fn the_private_store_passes_the_contract_in_the_private_dir() {
    let root = tempfile::tempdir().unwrap();
    let store = bound_store(&root.path().join("review"));
    check_review_store(&store);
    check_review_store_rounds(&store);
    let private_dir = root.path().join("review/.ava-review");
    for name in ["session.json", "github.json", "files.json", "threads-meta.json", "ui.json", "rounds.jsonl"] {
        let metadata = std::fs::metadata(private_dir.join(name)).unwrap();
        assert_eq!(metadata.permissions().mode() & 0o777, 0o600, "{name}");
        if name.ends_with(".json") {
            let value: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(private_dir.join(name)).unwrap()).unwrap();
            assert_eq!(value["version"], 1, "{name}");
        }
    }
    assert_eq!(std::fs::metadata(&private_dir).unwrap().permissions().mode() & 0o777, 0o700);
    assert!(std::fs::read_dir(&private_dir).unwrap().all(|entry| !entry.unwrap().file_name().to_string_lossy().ends_with(".lock")));
    for shared in ["threads.json", "viewed.json"] {
        assert!(!root.path().join("review").join(shared).exists(), "the private store never writes {shared}");
    }
}

#[test]
fn files_json_holds_stats_only() {
    let root = tempfile::tempdir().unwrap();
    let store = bound_store(root.path());
    let mut snapshot = store.load().unwrap();
    snapshot.files = vec![review_core::fakes::changed_file("src/a.rs", review_model::ViewedState::Viewed)];
    store.save(&snapshot).unwrap();
    let text = std::fs::read_to_string(root.path().join(".ava-review/files.json")).unwrap();
    assert!(text.contains("\"additions\"") && !text.contains("VIEWED"), "{text}");
}

#[test]
fn a_newer_private_file_is_refused_only_when_its_content_must_change() {
    let root = tempfile::tempdir().unwrap();
    let private_dir = root.path().join(".ava-review");
    std::fs::create_dir_all(&private_dir).unwrap();
    std::fs::write(private_dir.join("ui.json"), "{\"version\": 2, \"collapsedDirs\": []}\n").unwrap();
    let store = bound_store(root.path());
    let mut snapshot = store.load().unwrap();
    assert_eq!(store.refused_files().len(), 1);
    snapshot.session.pid = Some(1);
    store.save(&snapshot).expect("unrelated files still save");
    snapshot.ui.collapsed_dirs.insert("src".into());
    let error = store.save(&snapshot).expect_err("ui.json is refused").to_string();
    assert!(error.contains("ui.json") && error.contains("upgrade Ava Review"), "{error}");
    assert_eq!(std::fs::read_to_string(private_dir.join("ui.json")).unwrap(), "{\"version\": 2, \"collapsedDirs\": []}\n");
}

#[test]
fn concurrent_round_appends_lose_nothing() {
    let root = tempfile::tempdir().unwrap();
    let handles: Vec<_> = (0..8).map(|index| {
        let directory = root.path().to_path_buf();
        std::thread::spawn(move || {
            let store = bound_store(&directory);
            for round in 0..10 {
                store.append_round(&review_core::contract::create_contract_round(index * 100 + round)).unwrap();
            }
        })
    }).collect();
    for handle in handles { handle.join().unwrap(); }
    assert_eq!(bound_store(root.path()).rounds().unwrap().len(), 80);
}
```

(Expose `create_contract_round` from `contract.rs`; move the useful cases of the deleted `concurrency_tests.rs` here.)

- [ ] **Step 2: Run red**

Run: `cargo test -p review-store-fs --test private_store`
Expected: FAIL (`no method named refused_files`, or files written outside `.ava-review/`).

- [ ] **Step 3: Implement**

Order: (1) `private/envelopes.rs`: one `serde` struct per file holding `version` plus the table's fields, `encode_*` (pretty JSON plus one newline) and `decode_*` returning `review_protocol::codec::DecodeOutcome` after `check_envelope_version`; (2) `private/mod.rs`: `FsStore { state: Arc<Mutex<PrivateState>> }` with `private_dir: Option<PathBuf>`, `last_bytes: BTreeMap<&'static str, Vec<u8>>`, and `refused: BTreeMap<&'static str, String>`; `load` decodes every file and records bytes and refusals; `save` encodes, skips unchanged files, writes the changed ones in file-name order each under `acquire_protocol_lock(<private>/<stem>.lock)` with `write_private_atomic`, and returns the refusal error last; `append_round` locks `rounds.lock`, appends one line opened with `append(true)` and mode `0600`, and `sync_all`s; (3) `ReviewStore::refused_files(&self) -> Vec<(String, String)>` with a default empty body, and `MemoryStore::set_refused` for session tests; (4) the session turns refusals into `WarningKey::PrivateFile` warnings after every bind and load.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(store-fs): keep private state in locked v1 envelopes under .ava-review"
```

---

### Task 18: PR base fetch, mismatch and fork warnings, and the detached PR warning

High-risk: no

help-me-pick: implement L2 (hours=2 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** A4 and spec 2.6 (one unattended refspec fetch after every successful sync when `origin` is the PR's base repository, OID comparison, non-fatal warnings naming both OIDs, fork diagnostic without fetching), D4 (warn when opening a detached PR worktree).

**Files:**
- Modify: `crates/review-core/src/session/{sync,identity}.rs`
- Test: `crates/review-core/src/session/identity_tests.rs`

Rules: after `apply_pull` succeeds in a linked session, parse the pinned `AddressInputs.origin_url` with `parse_origin_owner_repo`; when it equals `(pr.owner, pr.repo)` compared ASCII case-insensitively, call `workspace.fetch_base_ref(&pr.base_ref)`. An error sets `WarningKey::BaseFetch` to `could not fetch origin/<base> (<error>); skill diffs may differ from the viewer's`. An OID different from `pr.base_sha` sets it to `origin/<base> is at <fetched-oid> but GitHub reports base <baseRefOid>; skill diffs may differ from the viewer's`. A match clears it. When `origin` names another repository (or does not parse), nothing is fetched and `WarningKey::ForkOrigin` says `origin is not <owner>/<repo>, so origin/<base> is origin's copy of the base branch and skill diffs may differ from the viewer's`. When the pinned PR identity's branch starts with `detached-`, `WarningKey::DetachedPr` says `this pull request worktree is on a detached HEAD; moving HEAD pauses the review until :AvaReview retarget`. Warning changes emit `protocolStateChanged`.

- [ ] **Step 1: Write the failing tests**

```rust
#[test]
fn a_matching_fetched_base_leaves_no_warning() {
    let fakes = Fakes::new(100);
    fakes.workspace.set_base_ref_fetch("main", Ok(sample_pr().base_sha));
    let mut session = fakes.open_synced();
    session.sync().unwrap();
    assert_eq!(fakes.workspace.fetch_base_ref_calls(), ["main", "main"]);
    assert!(session.view().protocol.unwrap().warnings.is_empty());
}

#[test]
fn a_mismatched_fetched_base_names_both_oids() {
    let fakes = Fakes::new(100);
    fakes.workspace.set_base_ref_fetch("main", Ok("f".repeat(40)));
    let session = fakes.open_synced();
    let message = session.view().protocol.unwrap().warnings[0].message.clone();
    assert!(message.contains(&"f".repeat(40)) && message.contains(&sample_pr().base_sha), "{message}");
}

#[test]
fn a_fork_origin_is_never_fetched_and_gets_a_diagnostic() {
    let fakes = Fakes::new(100);
    let mut inputs = crate::fakes::sample_address_inputs();
    inputs.origin_url = Some("git@github.com:someone/widgets.git".into());
    fakes.workspace.set_address_inputs(inputs);
    let session = fakes.open_synced();
    assert!(fakes.workspace.fetch_base_ref_calls().is_empty());
    assert!(session.view().protocol.unwrap().warnings[0].message.contains("origin's copy"));
}

#[test]
fn a_detached_pr_worktree_warns_at_open() {
    let fakes = Fakes::new(100);
    fakes.workspace.set_branch_input("detached-0123456789ab");
    let session = fakes.open_synced();
    assert!(session.view().protocol.unwrap().warnings.iter().any(|warning| warning.message.contains("detached HEAD")));
}
```

(`set_branch_input` also changes `probe_address_inputs().branch` in the fake so pinning and drift agree.)

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features identity`
Expected: FAIL (no fetch recorded, no warnings).

- [ ] **Step 3: Implement**

Order: (1) a pure `classify_base_fetch(origin_url: Option<&str>, pr: &PullRequest) -> BaseFetchPlan { Fetch, ForkDiagnostic }` in `session/identity.rs`, unit-tested with mixed-case owners and an unparseable origin; (2) after `apply_pull` publishes `Synced`, run the plan: `Fetch` calls `workspace.fetch_base_ref` and maps the outcome to the warning texts above, `ForkDiagnostic` sets the fork warning; (3) set the detached warning in `try_pin_pr_identity`; (4) emit `protocolStateChanged` only when the warning map changed.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-core
git commit -m "feat(session): fetch the PR base ref and warn on mismatched, forked, or detached setups"
```

---

### Task 19: Link copy-merge, explicit retarget, and socket continuity

High-risk: yes

help-me-pick: implement L4 (hours=4 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** A6 and spec 2.8 steps 1 to 8, D1 (only base-ref local reviews link on sync), D2, B12 (`retargetReview`, stdio only), spec 3.2 daemon exclusivity at the target, the removal of renumbering in `session/link.rs`, the "Identity" row of 11.2 (`retargetReview`, divergent duplicates), lock order of spec 6.1 across two review dirs, socket continuity across link and retarget.

**Files:**
- Create: `crates/review-store-fs/src/canonical/copy_merge.rs`, `crates/review-core/src/session/retarget.rs` (+ `retarget_tests.rs`)
- Modify: `crates/review-core/src/ports/{canonical,store}.rs` (`CanonicalStore::copy_merge_into`, `ReviewStore::carry_forward_into`; delete `retarget_to_pr`/`finalize_retarget`), `crates/review-core/src/fakes/{canonical,store}.rs`, `crates/review-core/src/contract.rs`, `crates/review-core/src/session/{link,link_tests,sync,identity}.rs`, `crates/review-store-fs/src/{canonical/mod,private/mod}.rs`
- Modify: `crates/review-rpc/src/server.rs` (route `retargetReview`), `crates/review-rpc/tests/serve/comments.rs` or a new `crates/review-rpc/tests/serve/retarget.rs` (registered in `tests/serve.rs`)
- Test: `crates/review-store-fs/tests/canonical_store.rs` (copy-merge cases)

**Seams (exact):**

```rust
pub struct CopyMergeRequest { pub target_review_dir: PathBuf, pub verified_left_thread_ids: Option<BTreeSet<String>>, pub now: String }
pub struct CopyMergeReport { pub divergent_thread_ids: Vec<String> }
// CanonicalStore
fn copy_merge_into(&self, request: &CopyMergeRequest) -> Result<CopyMergeReport>;   // rebinds to the target on success
// ReviewStore
fn carry_forward_into(&self, target_review_dir: &Path, socket: Option<&str>) -> Result<()>; // rebinds to the target on success
// ReviewSession
pub fn retarget_review(&mut self) -> Result<SessionView>;
```

Steps (spec 2.8): (1) fetch the PR snapshot first (as today) so a network failure changes nothing; (2) resolve the target identity (same repo key and branch, label `origin/<baseRefName>`); compute `verified_left_thread_ids` before any lock by loading the source `threads.json` and checking each `LEFT` `line`/`range` thread's snapshot with `extract_snapshot_from_text` against the new base text (`merge_base(pr.base_sha)` then `file_at`); pass `None` when the old and new merge bases are the same commit; (3) `ReviewDirectory::prepare` the target (live-daemon refusal, legacy import, PR index); (4) to (6) `copy_merge_into` takes `threads.lock` on both dirs then `viewed.lock` on both, each pair ordered by path bytes, merges with Task 6's functions, validates, writes only the target atomically, and leaves the source files untouched; (7) `carry_forward_into` copies private state under the private locks (session agent fields, `github.json` registry and queues, `threads-meta.json` meta merged with the target winning, `ui.json` collapsed dirs unioned, `rounds.jsonl` lines appended when absent), records the running daemon's `pid` and `socket` in the target `session.json`, and clears them from the source `session.json`; divergent IDs become warnings naming each ID; (8) run the first `apply_pull` against the target, which promotes local `VIEWED` entries. Identical addresses promote in place with no copy. Retarget after drift runs the same steps from the pinned identity to the observed one (same label, verified set `None` unless the base commit changed) and fails with `nothing to retarget: the review is not paused` without drift; it clears the drift, reconciles pulled files kept while paused, and emits `protocolStateChanged`. The socket path of the running daemon never changes. Only `SessionTarget::Local` sessions with `ScopeKind::BaseRef` probe `current_branch_pr` on sync.

- [ ] **Step 1: Write the failing tests**

Store-level (`canonical_store.rs`):

```rust
#[test]
fn copy_merge_keeps_target_on_divergence_never_renumbers_and_leaves_the_source_intact() {
    let root = tempfile::tempdir().unwrap();
    let (source_dir, target_dir) = (root.path().join("b-source"), root.path().join("a-target"));
    seed_threads(&source_dir, &[("loc-1", "source body"), ("thr-00000000000a", "only in source")]);
    seed_threads(&target_dir, &[("loc-1", "target body")]);
    let source_bytes = std::fs::read(source_dir.join("threads.json")).unwrap();
    let store = FsCanonicalStore::new_unbound();
    store.bind_review_dir(&source_dir).unwrap();
    let report = store.copy_merge_into(&CopyMergeRequest { target_review_dir: target_dir.clone(), verified_left_thread_ids: None, now: "2026-12-07T10:00:00Z".into() }).unwrap();
    assert_eq!(report.divergent_thread_ids, ["loc-1"]);
    let ids = read_thread_ids(&target_dir);
    assert_eq!(ids, ["loc-1", "thr-00000000000a"]);
    assert_eq!(read_thread_body(&target_dir, "loc-1"), "target body");
    assert_eq!(std::fs::read(source_dir.join("threads.json")).unwrap(), source_bytes);
    assert_eq!(store.review_dir(), Some(target_dir.clone()));
    for directory in [&source_dir, &target_dir] {
        assert!(!directory.join("threads.lock").exists() && !directory.join("viewed.lock").exists());
    }
}

#[test]
fn a_held_target_lock_makes_copy_merge_fail_without_writing() {
    let root = tempfile::tempdir().unwrap();
    let (source_dir, target_dir) = (root.path().join("b-source"), root.path().join("a-target"));
    seed_threads(&source_dir, &[("thr-00000000000a", "only in source")]);
    seed_threads(&target_dir, &[("loc-1", "target body")]);
    std::fs::write(target_dir.join("viewed.lock"), "{\"pid\": 4242, \"createdAt\": \"2026-12-07T10:00:00Z\"}\n").unwrap();
    let target_bytes = std::fs::read(target_dir.join("threads.json")).unwrap();
    let store = FsCanonicalStore::with_lock_timing(LockTiming { timeout: Duration::from_millis(200), ..LockTiming::default() });
    store.bind_review_dir(&source_dir).unwrap();
    let request = CopyMergeRequest { target_review_dir: target_dir.clone(), verified_left_thread_ids: None, now: "2026-12-07T10:00:00Z".into() };
    let error = store.copy_merge_into(&request).unwrap_err().to_string();
    assert!(error.contains("viewed.lock") && error.contains("pid=4242"), "{error}");
    assert_eq!(std::fs::read(target_dir.join("threads.json")).unwrap(), target_bytes);
    assert_eq!(store.review_dir(), Some(source_dir.clone()));
    assert!(!target_dir.join("threads.lock").exists() && !source_dir.join("threads.lock").exists(), "held locks are released on failure");
}
```

`seed_threads(dir, &[(id, body)])` writes a valid v1 `threads.json` with one human `comment` thread per pair; `read_thread_ids` and `read_thread_body` decode it. `FsCanonicalStore::with_lock_timing(timing)` is a test-friendly constructor added in this task (`new_unbound` uses `LockTiming::default()`).

Session-level (`link_tests.rs` rewritten, `retarget_tests.rs`):

```rust
#[test]
fn a_base_ref_local_review_links_by_copy_merge_without_renumbering() {
    let fakes = Fakes::new(100);
    fakes.forge.set_current_branch_pr(Some(sample_pr()));
    let mut session = fakes.open_local(sample_local_context("develop"));
    let (thread, _) = session.comment_with_origin(Anchor::line("src/a.rs", 1), "keep my id", Origin::Local).unwrap();
    session.sync().unwrap();
    assert!(session.is_linked());
    assert_eq!(session.review_identity().unwrap().comparison, "origin/main");
    assert!(session.threads().iter().any(|candidate| candidate.id == thread.id));
}

#[test]
fn dot_working_and_staged_reviews_never_link_on_sync() {
    for comparison in [".", "working", "staged"] {
        let fakes = Fakes::new(100);
        fakes.forge.set_current_branch_pr(Some(sample_pr()));
        let mut session = fakes.open_local(sample_local_context(comparison));
        session.sync().unwrap();
        assert!(!session.is_linked(), "{comparison}");
    }
}

#[test]
fn a_copied_left_thread_whose_snapshot_fails_on_the_new_base_becomes_outdated() {
    let fakes = Fakes::new(100);
    fakes.forge.set_current_branch_pr(Some(sample_pr()));
    let mut session = fakes.open_local(sample_local_context("develop")); // base_sha "d" * 40, not FAKE_MERGE_BASE
    fakes.canonical.write_external_threads(create_left_line_thread_document("src/a.rs", 1, Some("old")));
    session.poll_canonical_files().unwrap();
    fakes.workspace.put_base("src/a.rs", "new\n"); // the text at FAKE_MERGE_BASE, the new merge base
    session.sync().unwrap();
    let target_dir = session.review_identity().unwrap().review_dir.clone();
    let target = fakes.canonical.threads_document_at(&target_dir);
    assert!(target.threads[0].outdated, "the LEFT snapshot no longer matches the new base");
}

#[test]
fn a_verified_left_thread_stays_current_after_linking() {
    let fakes = Fakes::new(100);
    fakes.forge.set_current_branch_pr(Some(sample_pr()));
    let mut session = fakes.open_local(sample_local_context("develop"));
    fakes.canonical.write_external_threads(create_left_line_thread_document("src/a.rs", 1, Some("same")));
    session.poll_canonical_files().unwrap();
    fakes.workspace.put_base("src/a.rs", "same\n");
    session.sync().unwrap();
    let target = fakes.canonical.threads_document_at(&session.review_identity().unwrap().review_dir);
    assert!(!target.threads[0].outdated);
}

#[test]
fn retarget_moves_a_drifted_review_and_clears_the_pause() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_local(sample_local_context("develop"));
    session.comment_with_origin(Anchor::line("src/a.rs", 1), "follow me", Origin::Local).unwrap();
    fakes.workspace.set_branch_input("feature/y");
    session.poll_worktree_files().unwrap();
    let view = session.retarget_review().unwrap();
    let identity = view.protocol.unwrap().identity.unwrap();
    assert_eq!(identity.branch, "feature/y");
    assert!(session.threads().iter().any(|thread| thread.messages[0].body == "follow me"));
    assert!(!session.view().protocol.unwrap().is_paused);
}

#[test]
fn retarget_without_drift_is_refused() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_local(sample_local_context("develop"));
    assert!(session.retarget_review().unwrap_err().to_string().contains("nothing to retarget"));
}
```

(`sample_local_context` sets `base_sha` to `"d".repeat(40)`; `create_left_line_thread_document(file, line, snapshot)` builds a valid v1 document holding one open human `comment` thread with a `LEFT` `line` anchor; `MemoryCanonicalStore::threads_document_at(dir)` reads the fake's document for a given review dir.)

Socket continuity (`crates/review-rpc/tests/serve/retarget.rs`): serve a local session with a real socket and `FsCanonicalStore`/`FsStore` in a temp state root; drift the fake branch; call `retargetReview` over stdio; then call `threads` over the same socket and assert it answers with the threads of the new review dir; assert the target private `session.json` records the socket and the source one no longer does; and assert `retargetReview` over the socket is refused with `-32600`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-store-fs --test canonical_store && cargo test -p review-core --all-features link retarget && cargo test -p review-rpc retarget`
Expected: FAIL to compile (`no method named copy_merge_into`, `retarget_review`).

- [ ] **Step 3: Implement**

Order: (1) `canonical/copy_merge.rs`: `copy_merge_review_dirs(source, target, request, timing)` acquires the four locks in the stated order (the two dirs sorted by `as_os_str().as_bytes()`), reads both documents (refusing corrupt or newer bytes in either), merges with `merge_threads_documents` and `merge_viewed_documents`, validates, writes only the target with `write_private_atomic`, and drops the guards in reverse order; `FsCanonicalStore::copy_merge_into` calls it and rebinds on success; (2) `MemoryCanonicalStore::copy_merge_into` applies the same pure merges between its per-dir documents; (3) `FsStore::carry_forward_into` takes the private locks of both dirs in file-name order (dirs by bytes) and merges each envelope as listed; `MemoryStore` mirrors it; (4) rewrite `session/link.rs` around one private `move_review_to(target_identity, verified_left_thread_ids)` helper that runs steps 3 to 7, delete the renumbering helpers and their tests, and keep step 1 (snapshot first) and step 8 (`apply_pull`) in the link path; (5) `session/retarget.rs::retarget_review` reuses `move_review_to`; (6) route `retargetReview` in `crates/review-rpc/src/server.rs` beside `refreshWorktree` (stdio only; the socket allowlist is untouched).

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(session): link and retarget reviews by locked copy-merge with socket continuity"
```

---

### Task 20: Comparison scopes in diffs and changed files

High-risk: no

help-me-pick: implement L2 (hours=3 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** A2, B13, spec 2.4 (scope table: base side, current side, changed files, editability, re-anchoring; `FileDiffView.currentText` and `isIndexSide`; staged RIGHT anchors are index lines; base-ref reviews keep listing uncommitted changes).

**Files:**
- Modify: `crates/review-core/src/session/{diffs,local_files,worktree_watch,local}.rs`, `crates/review-core/src/session/diffs_tests.rs`, `crates/review-core/src/session/local_files/tests.rs`
- Test: `crates/review-rpc/tests/serve/refresh_worktree.rs` (one staged `fileDiff` round trip)

Rules: `.` diffs `HEAD` text against disk and lists `list_changed_files_in_scope(Dot)`; `working` diffs the index blob against disk and lists `Working`; `staged` diffs `HEAD` against the index blob, lists `Staged`, sets `FileDiffView.current_text` to the index text and `is_index_side: true`, uses index texts in `stream`, captures snapshots from the index for RIGHT anchors, and never re-anchors from disk; base-ref labels keep today's merge-base diff and `list_changed_files_since` superset; `LocalReviewContext.base_ref` is `HEAD` (and `base_sha` the `HEAD` OID) for the three worktree scopes. Content hashes stay raw disk bytes in every scope (Task 14).

- [ ] **Step 1: Write the failing tests (`diffs_tests.rs`)**

```rust
#[test]
fn a_staged_review_diffs_head_against_the_index_and_marks_the_index_side() {
    let fakes = Fakes::new(100);
    fakes.workspace.set_head_commit(&"a".repeat(40));
    fakes.workspace.put_at(&"a".repeat(40), "src/a.rs", "one\n");
    fakes.workspace.put_index("src/a.rs", "one\ntwo\n");
    fakes.workspace.put_disk("src/a.rs", "one\ntwo\nthree\n");
    fakes.workspace.set_scope_files(ScopeKind::Staged, vec!["src/a.rs".into()]);
    let mut session = fakes.open_local(sample_local_context("staged"));
    let diff = session.file_diff("src/a.rs").unwrap();
    assert!(diff.is_index_side);
    assert_eq!(diff.current_text.as_deref(), Some("one\ntwo\n"));
    assert_eq!(diff.added.iter().map(|line| line.line).collect::<Vec<_>>(), [2]);
}

#[test]
fn a_working_review_diffs_the_index_against_disk() {
    let fakes = Fakes::new(100);
    fakes.workspace.put_index("src/a.rs", "one\n");
    fakes.workspace.put_disk("src/a.rs", "one\ntwo\n");
    fakes.workspace.set_scope_files(ScopeKind::Working, vec!["src/a.rs".into()]);
    let mut session = fakes.open_local(sample_local_context("working"));
    let diff = session.file_diff("src/a.rs").unwrap();
    assert_eq!((diff.is_index_side, diff.base_text.as_deref()), (false, Some("one\n")));
}

#[test]
fn a_staged_review_never_reanchors_from_disk() {
    let fakes = Fakes::new(100);
    fakes.workspace.put_index("src/a.rs", "one\ntwo\n");
    fakes.workspace.put_disk("src/a.rs", "one\ntwo\n");
    fakes.workspace.set_scope_files(ScopeKind::Staged, vec!["src/a.rs".into()]);
    let mut session = fakes.open_local(sample_local_context("staged"));
    session.comment_with_origin(Anchor::line("src/a.rs", 2), "about two", Origin::Local).unwrap();
    session.poll_worktree_files().unwrap();
    let applies_before = fakes.canonical.apply_count();
    fakes.workspace.put_disk("src/a.rs", "zero\none\ntwo\n");
    session.poll_worktree_files().unwrap();
    assert_eq!(fakes.canonical.apply_count(), applies_before, "no disk re-anchoring in staged");
    assert_eq!(fakes.canonical.threads_document().threads[0].anchor.start, Some(2));
}

#[test]
fn a_staged_toggle_hashes_the_disk_bytes_not_the_index() {
    let fakes = Fakes::new(100);
    fakes.workspace.put_index("src/a.rs", "index\n");
    fakes.workspace.put_disk("src/a.rs", "disk\n");
    fakes.workspace.set_scope_files(ScopeKind::Staged, vec!["src/a.rs".into()]);
    let disk_hash = ContentHash::from_sha256_hex(&"e".repeat(64)).unwrap();
    fakes.workspace.set_disk_hash("src/a.rs", DiskHash::Hash(disk_hash.clone()));
    let mut session = fakes.open_local(sample_local_context("staged"));
    session.set_viewed("src/a.rs", true).unwrap();
    assert_eq!(fakes.canonical.viewed_document().files.get("src/a.rs").unwrap().content_hash, Some(disk_hash));
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features diffs`
Expected: FAIL (`is_index_side` false, base text from the merge base).

- [ ] **Step 3: Implement**

Order: (1) in `session/diffs.rs`, a private `read_scope_sides(scope_kind, path)` returns the base and current bytes from `file_at(HEAD)`, `file_in_index`, or `file_on_disk` per the scope table, while base refs keep the cached merge-base path; (2) index and `HEAD` texts of the worktree scopes are not cached in `BaseCache` (they change with every `git add`); (3) after building the `FileDiffView`, set `current_text` and `is_index_side` for `staged`; `stream` uses the same side reader; (4) `refresh_local_files` lists `list_changed_files_in_scope` for the three worktree scopes and keeps `list_changed_files_since` for base refs; (5) `poll_worktree_files` skips re-anchoring for `staged`, and local comments created in `staged` capture RIGHT snapshots from the index text.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(session): diff the dot, working, and staged comparison scopes"
```

---

### Task 21: M3 skill prompts, prep dispatch, the commit policy, and the guide

High-risk: no

help-me-pick: implement L2 (hours=2 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** C8, C9, D5, D7, spec 7.1 to 7.6 (prompt content, explicit IDs, fallbacks, critique local-diff target, prep via `preparePrep` and round kind `prep`, commit policy by scope, the rewritten `ava-review guide`), the `docs/decisions.md` "Milestone 5 prompts use the shared review skills" templates, the prompt acceptance criterion.

**Files:**
- Create: `crates/review-core/src/prompts.rs` (+ `prompts/tests.rs`)
- Modify: `crates/review-core/src/agent.rs` (delete `build_send_prompt_from_threads`, `build_local_send_prompt_from_threads`, `build_local_prepass_prompt_from_context`, `build_prepass_prompt_from_pr`; keep `build_conflict_prompt_from_paths` unchanged), `crates/review-core/src/session/agent_loop.rs`, `crates/review-core/src/guide.rs`, `crates/review-core/src/lib.rs`
- Modify: `crates/review-rpc/src/server/agent.rs` (`preparePrep`), `crates/review-rpc/src/params.rs`
- Test: `crates/review-core/src/session/agent_loop/{tests,prepass_tests}.rs`, `crates/review-rpc/tests/rpc.rs`, `crates/review-rpc/src/socket/tests.rs`

**Seams (exact):**

```rust
pub enum ReviewSkill { Prep, Critique, Respond }
pub struct SkillTarget<'a> { pub agent: AgentKind, pub worktree: &'a Path, pub comparison: &'a str, pub review_dir: &'a Path, pub scope_kind: ScopeKind }
pub fn build_skill_token(agent: AgentKind, skill: ReviewSkill) -> String;          // "/review-prep" or "$review-prep"
pub fn quote_shell_word(value: &str) -> String;                                    // bare when [A-Za-z0-9_./@%+=:,-]+, else single quotes
pub fn build_commit_policy_line(comparison: &str, scope_kind: ScopeKind) -> String;
pub fn build_respond_prompt(target: &SkillTarget<'_>, threads: &[&Thread]) -> String;
pub fn build_critique_prompt(target: &SkillTarget<'_>) -> String;
pub fn build_prep_prompt(target: &SkillTarget<'_>) -> String;
// ReviewSession
pub fn prepare_prep(&self, kind: AgentKind) -> Result<AgentDispatch>;            // AgentRoundKind::Prep, no thread IDs
```

Exact prompt text (Claude shown; Codex replaces the leading `/` token with `$`):

```text
/review-respond --repo /work/widgets --comparison develop
Handle only threads thr-0a1b2c3d4e5f, loc-3.
Review directory: /state/ava-review/octo/widgets/feature-x-2b8d4c11/at-develop-a942e91a

1. [thr-0a1b2c3d4e5f] src/a.rs:12
   > let x = 1;
   New comment: why not 2?

2. [loc-3] src/b.rs:4-6
   Thread so far:
     @octo: rename this
     @agent: Done. (abc1234)
   New comment: also the caller

Git policy for develop: run the relevant checks, then create one focused local commit for this round's changes. An explicit instruction from the reviewer overrides this. Never push, never merge, and never touch GitHub.
If the review-respond skill is unavailable, run `ava-review guide` and reply to each thread with `ava-review reply <thread-id> --body "..."`.
```

```text
/review-critique --repo /work/widgets --comparison origin/main
Critique this checkout as a local-diff target in the current worktree. Do not use the pull-request target flow and do not create a review/pr-<n> worktree: this worktree already holds the pull request head.
Review directory: <review-dir>
Never edit code, never push, never merge, and never touch GitHub.
If the review-critique skill is unavailable, run `ava-review guide` and write findings with `ava-review prepass-write`.
```

```text
/review-prep --repo /work/widgets --comparison origin/main
Run Prepare mode for this review: write the guide, summary, test plan, and explainer threads.
Review directory: <review-dir>
Never push, never merge, and never touch GitHub.
```

Commit policy lines: base-ref labels (including `origin/<baseRefName>`) as above; `.` and `working`: `Git policy for <label>: leave your edits unstaged in this worktree. An explicit instruction from the reviewer overrides this. Never push, never merge, and never touch GitHub.`; `staged`: `Git policy for staged: stage this round's files with git add and do not commit. An explicit instruction from the reviewer overrides this. Never push, never merge, and never touch GitHub.`

Dispatch rules: `prepare_send` and `prepare_prepass` (now the critique prompt) and `prepare_prep` require the pause guard and a pinned identity; `prepare_send(Some(id))` refuses a thread whose last message is from the agent with `thread <id> ends with the agent's reply; reply to it before sending it again` (D5); `confirm_send` for `Send` writes `DispatchRecord { round, last_message_id }` for each thread and appends the round; `Prep` and `Prepass` rounds append only. `preparePrep` is a stdio-only RPC (not on the socket allowlist). The respond prompt lists only the selected IDs.

The rewritten `ava-review guide` (`guide.rs`) covers: the shared review directory (`ava-review state-path`, `$AVA_REVIEW_DIR`, `$AVA_REVIEW_COMPARISON`), the three skills with both token syntaxes, always passing `--repo` and `--comparison`, the commit-policy table by comparison, never push or merge or touch GitHub, and the fallbacks `ava-review reply <thread-id> --body "..."` and `ava-review prepass-write` with the finding JSON shape including optional `category` and `severity`.

- [ ] **Step 1: Write the failing tests (`prompts/tests.rs`)**

```rust
#[test]
fn respond_prompts_start_with_the_native_token_and_name_only_the_selected_ids() {
    let target = sample_target(AgentKind::Claude, "develop", ScopeKind::BaseRef);
    let threads = sample_threads(); // thr-0a1b2c3d4e5f and loc-3 as in the plan text
    let prompt = build_respond_prompt(&target, &threads.iter().collect::<Vec<_>>());
    assert!(prompt.starts_with("/review-respond --repo /work/widgets --comparison develop\nHandle only threads thr-0a1b2c3d4e5f, loc-3.\n"));
    assert!(prompt.contains("create one focused local commit"));
    assert!(prompt.contains("Never push, never merge, and never touch GitHub."));
    assert!(prompt.contains("ava-review reply <thread-id>"));
    let codex = build_respond_prompt(&sample_target(AgentKind::Codex, "develop", ScopeKind::BaseRef), &threads.iter().collect::<Vec<_>>());
    assert!(codex.starts_with("$review-respond --repo"));
}

#[test]
fn commit_policy_follows_the_comparison_scope() {
    assert!(build_commit_policy_line(".", ScopeKind::Dot).contains("leave your edits unstaged"));
    assert!(build_commit_policy_line("working", ScopeKind::Working).contains("leave your edits unstaged"));
    assert!(build_commit_policy_line("staged", ScopeKind::Staged).contains("git add and do not commit"));
    assert!(build_commit_policy_line("origin/main", ScopeKind::BaseRef).contains("one focused local commit"));
}

#[test]
fn critique_forbids_the_pull_request_target_flow_and_prep_runs_prepare_mode() {
    let target = sample_target(AgentKind::Claude, "origin/main", ScopeKind::BaseRef);
    let critique = build_critique_prompt(&target);
    assert!(critique.starts_with("/review-critique --repo /work/widgets --comparison origin/main\n"));
    assert!(critique.contains("do not create a review/pr-<n> worktree") && critique.contains("ava-review prepass-write"));
    assert!(build_prep_prompt(&target).starts_with("/review-prep --repo /work/widgets --comparison origin/main\nRun Prepare mode"));
}

#[test]
fn paths_with_spaces_are_single_quoted() {
    assert_eq!(quote_shell_word("/work/my repo"), "'/work/my repo'");
    assert_eq!(quote_shell_word("it's"), "'it'\\''s'");
    assert_eq!(quote_shell_word("origin/main"), "origin/main");
}
```

Session tests (`agent_loop/tests.rs`): `popup_send_refuses_a_thread_ending_with_an_agent_reply`; `confirmed_send_records_dispatch_and_derives_sent`; `prepare_prep_builds_a_prep_round_and_confirm_appends_it`; `dispatch_is_refused_while_paused`. RPC tests: `preparePrep` over stdio returns `{"kind":"prep", ...}`; over the socket it is refused with `-32600`. Guide test: `the_guide_names_the_three_skills_and_the_fallbacks`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features prompts agent_loop && cargo test -p review-rpc`
Expected: FAIL to compile (`unresolved import crate::prompts`).

- [ ] **Step 3: Implement**

Order: (1) `prompts.rs` with the exact strings above, one function per prompt, and `append_thread_item` moved from `agent.rs`; (2) in `agent_loop.rs`, build `SkillTarget` from the pinned identity (`repo_root`, `comparison`, `review_dir`, `scope_kind`) and the requested `AgentKind`; `prepare_send` uses `build_respond_prompt`, `prepare_prepass` uses `build_critique_prompt`, and the new `prepare_prep` uses `build_prep_prompt` with `AgentRoundKind::Prep`; add the D5 check before selecting threads; `confirm_send` writes `DispatchRecord`s for `Send` and appends every round; (3) delete the old builders and their tests; (4) route `preparePrep` in `crates/review-rpc/src/server/agent.rs` beside `preparePrepass`, reading the agent kind the same way; (5) rewrite `build_agent_guide`.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(agent): dispatch the review-respond, review-critique, and review-prep skills"
```

---

### Task 22: Protocol 15 lockstep and the 0.10.0 release version

High-risk: no

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** C10 (`PROTOCOL_VERSION = 15`, unchanged socket allowlist and refusals), spec 8.1, 8.3 lockstep sentence, the Rust rule "bump the crate version" (a user-visible addition: `0.9.0` to `0.10.0`).

**Files:**
- Modify: `crates/review-rpc/src/protocol.rs` (`PROTOCOL_VERSION = 15`), `lua/ava-review/rpc.lua` (`M.PROTOCOL_VERSION = 15`), `tests/lua/fixtures/fake_engine.sh` (default `15`, header comment), `Cargo.toml` (`version = "0.10.0"`), `Cargo.lock`, `lua/ava-review/init.lua` (`M.VERSION = "0.10.0"`), every other literal the commands below find
- Test: `crates/review-rpc/tests/rpc.rs`, `crates/review-rpc/src/socket/tests.rs`, `tests/lua/rpc_spec.lua`, `tests/lua/session_lifecycle_spec.lua`

- [ ] **Step 1: Write the failing tests**

In `crates/review-rpc/tests/rpc.rs`: `initialize_reports_protocol_15` (assert `result["protocolVersion"] == 15`). In `crates/review-rpc/src/socket/tests.rs`: `the_socket_allowlist_is_unchanged` asserting `is_socket_method_allowed` is true for exactly `snapshot`, `threads`, `agentReply`, `prepassWrite`, and false for `retargetReview`, `preparePrep`, `shutdown`, `setViewed`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-rpc initialize_reports_protocol_15`
Expected: FAIL (`left: 14, right: 15`).

- [ ] **Step 3: Bump in lockstep**

```bash
rg -n 'PROTOCOL_VERSION|FAKE_ENGINE_PROTOCOL:-14|protocol 14|0\.9\.0' crates lua tests plugin README.md docs/protocol.md
```

Change each hit that names the current protocol or release (leave historical "Versioning" rows in `docs/protocol.md` for Task 28). Run `cargo build --workspace` so `Cargo.lock` picks up `0.10.0`.

- [ ] **Step 4: Run green (Rust and Lua)**

Run: `cargo test --workspace --all-features && ./scripts/test-lua.sh`
Expected: PASS (the plugin handshake accepts engine protocol 15 and release `0.10.0`).

- [ ] **Step 5: Commit**

```bash
git add crates/review-rpc lua/ava-review/rpc.lua lua/ava-review/init.lua tests/lua Cargo.toml Cargo.lock
git commit -m "feat(rpc): move the engine protocol to 15 and the release to 0.10.0"
```

---
## Phase 4: Migration and the composition root

### Task 23: Legacy sweep, archive, and import on first match

High-risk: yes

help-me-pick: implement L4 (hours=4 cause=known material=familiar stakes=high verified=yes)

**Spec coverage:** B2, B3 (Neovim-side files untouched), spec 10 in full (sweep buckets, legacy detection, verified-inactive same-filesystem rename, nothing deleted, import once with `imported.json`, every import mapping, preserved queued intents, `contentHash: null`, stats and GitHub-synced viewed states not imported, newer legacy version stops the import), the "Migration" row of 11.2, the acceptance criterion "Legacy `pr-<n>` and `local-*` state survives `review_store.py cleanup --apply` and imports once".

**Files:**
- Create: `crates/review-store-fs/src/legacy/{sweep,import}.rs` (with `legacy/mod.rs`, `legacy/format.rs`, and `legacy/paths.rs` from Task 17)
- Modify: `crates/review-store-fs/src/review_dir.rs` (`FsReviewDirectory::with_legacy(LegacyLocator)`, import inside `prepare`), `crates/review-store-fs/src/lib.rs`
- Modify: `crates/review-workspace-git/src/local_ref.rs` (rename `read_current_branch` to `read_legacy_branch_name`; it stays the legacy `git branch --show-current` plus unsized short SHA reader, used only to locate legacy local dirs)
- Modify: `crates/ava-review/src/commands/serve/mod.rs` (run the sweep before opening the store; build the locator)
- Test: `crates/review-store-fs/tests/legacy_migration.rs`, `crates/ava-review/tests/serve_identity.rs`

**Seams (exact):**

```rust
pub struct LegacyLiveness<'a> { pub is_socket_live: &'a dyn Fn(&Path) -> bool, pub is_pid_alive: &'a dyn Fn(u32) -> bool }
pub struct SweepReport { pub archived: Vec<PathBuf>, pub skipped: Vec<(PathBuf, String)> }
pub fn sweep_legacy_buckets(buckets: &[PathBuf], liveness: &LegacyLiveness<'_>) -> Result<SweepReport>;
pub fn is_legacy_review_dir(directory: &Path) -> bool;
pub struct LegacyLocator { pub buckets: Vec<PathBuf>, pub pr_number: Option<u64>, pub local_name: Option<String> }
pub struct ImportReport { pub archive: PathBuf, pub imported_threads: usize, pub warnings: Vec<String> }
pub fn import_legacy_archive(archive: &Path, identity: &ReviewIdentity, now: &str) -> Result<Option<ImportReport>>;
```

Rules:
- Buckets (computed by `serve`): `<state-root>/<owner>/<repo>` for `--repo` exactly as given and lowercased, the origin-inferred `<owner>/<repo>` (case as the legacy code inferred it), and the legacy `_local/<slug>-<worktree hash>` bucket from `legacy::paths`. Duplicates are visited once.
- A child directory is legacy when it holds `session.json` v1 to v3, `github.json` v1 or v2, `local.json` v1, or a `viewed.json` whose `files` is a list, and has no child directory named `dot`, `working`, `staged`, or starting with `at-`.
- It is archived only when verified inactive: its recorded socket does not accept a connection and its recorded `pid` is not alive (`kill -0 <pid>` exits non-zero; no `unsafe`). Archive with `fs::rename` into `<bucket>/.ava-review/legacy/<name>/` (`0700` chain). An occupied archive name or a live daemon skips the directory with a report line; nothing is ever deleted.
- Import on first match, when `prepare` runs for a PR (`pr-<n>`) or local branch (`local-<slug>-<hash>` computed with the legacy algorithm from the worktree root and `read_legacy_branch_name`) and the archive exists without `imported.json`:
  - local threads to `threads.json` through one `ThreadsDelta::ImportThreads`: IDs kept; `authorRole` from `viewerDidAuthor` (`true` is `human`, else `agent`); Unix-second strings to RFC 3339, valid RFC 3339 kept, anything else becomes the import time; `pr` anchors to `diff`; `category: comment`, except threads whose messages are all agent-authored (pre-pass threads), which become `finding` with the severity from the normalized leading tag;
  - agent state, `promotedTo`, reactions, and `nextRound` to `threads-meta.json` (`Sent { round }` on a thread whose last message is human becomes `dispatch { round, lastMessageId: <last message> }`); `rounds.jsonl` lines appended to the private log;
  - `localViewed` entries and queued viewed marks to `viewed.json` through `ViewedDelta::InsertMissing` as `source: "local"` with `contentHash: null` and `updatedAt` the import time; queued marks and `queuedOps` merged into the private `github.json` so queued intents survive;
  - the GitHub registry (`pendingReviewId`, `viewerLogin`, `nextTempId`, `idMap`, `agreedBodies`, `threads`, `mentionCandidates`), `agentSessionId`, `agentKind`, and `collapsedDirs` to their private files;
  - legacy changed-file stats and GitHub-synced viewed states are not imported;
  - `imported.json` (`{"version": 1, "reviewDir": "<dir>", "importedAt": "<ts>"}`) is written last, so an interrupted import repeats idempotently (thread import dedups by ID, viewed import inserts only missing keys).
- A legacy file with a newer version than this build knows stops the import with a warning and leaves the archive untouched.
- `view-mode`, crash logs, and managed clones keep their current paths (B3); nothing in this task touches them.

- [ ] **Step 1: Write the failing tests (`crates/review-store-fs/tests/legacy_migration.rs`)**

```rust
//! Legacy pr-<n> and local-* directories are archived only when inactive and
//! imported once into the protocol layout.

use std::path::Path;

use review_store_fs::legacy::{LegacyLiveness, import_legacy_archive, sweep_legacy_buckets};

fn never(_: &Path) -> bool { false }
fn dead(_: u32) -> bool { false }

/// A legacy PR dir as 0.9.0 wrote it: session v3, github v2 with a queued mark and a
/// queued op, local v1 with a human thread loc-1 (Unix-second timestamps, `pr` anchor),
/// an agent-only pre-pass thread loc-2 ("[high] off by one"), localViewed, collapsedDirs,
/// and a legacy viewed.json list with GitHub states.
fn write_legacy_pr_dir(directory: &Path) { /* uses review_store_fs::legacy::format encoders */ }

#[test]
fn an_inactive_legacy_dir_is_archived_under_the_reserved_dot_dir() {
    let root = tempfile::tempdir().unwrap();
    let bucket = root.path().join("octo/widgets");
    write_legacy_pr_dir(&bucket.join("pr-7"));
    let report = sweep_legacy_buckets(&[bucket.clone()], &LegacyLiveness { is_socket_live: &never, is_pid_alive: &dead }).unwrap();
    assert_eq!(report.archived, [bucket.join(".ava-review/legacy/pr-7")]);
    assert!(!bucket.join("pr-7").exists());
}

#[test]
fn a_live_legacy_dir_is_left_in_place() {
    let root = tempfile::tempdir().unwrap();
    let bucket = root.path().join("octo/widgets");
    write_legacy_pr_dir(&bucket.join("pr-7"));
    let alive = |_: u32| true;
    let report = sweep_legacy_buckets(&[bucket.clone()], &LegacyLiveness { is_socket_live: &never, is_pid_alive: &alive }).unwrap();
    assert!(report.archived.is_empty());
    assert!(bucket.join("pr-7").is_dir());
}

#[test]
fn a_branch_key_dir_with_scope_children_is_not_legacy() {
    let root = tempfile::tempdir().unwrap();
    let branch_dir = root.path().join("octo/widgets/pr-7-1a2b3c4d");
    std::fs::create_dir_all(branch_dir.join("at-origin-main-12345678")).unwrap();
    assert!(!review_store_fs::legacy::is_legacy_review_dir(&branch_dir));
}

#[test]
fn import_maps_threads_meta_viewed_and_queues_once() {
    let root = tempfile::tempdir().unwrap();
    let archive = root.path().join("octo/widgets/.ava-review/legacy/pr-7");
    write_legacy_pr_dir(&archive);
    let identity = sample_identity(root.path()); // review dir under root
    let report = import_legacy_archive(&archive, &identity, "2026-12-07T10:00:00Z").unwrap().expect("imported");
    assert_eq!(report.imported_threads, 2);
    let threads = read_json(&identity.review_dir.join("threads.json"));
    assert_eq!(threads["threads"][0]["id"], "loc-1");
    assert_eq!(threads["threads"][0]["anchor"]["kind"], "diff");
    assert_eq!(threads["threads"][0]["messages"][0]["authorRole"], "human");
    assert_eq!(threads["threads"][0]["messages"][0]["createdAt"], "2023-11-14T22:13:20Z"); // from "1700000000"
    assert_eq!(threads["threads"][1]["category"], "finding");
    assert_eq!(threads["threads"][1]["severity"], "high");
    let viewed = read_json(&identity.review_dir.join("viewed.json"));
    assert_eq!(viewed["files"]["src/local-only.rs"]["contentHash"], serde_json::Value::Null);
    assert_eq!(viewed["files"]["src/local-only.rs"]["source"], "local");
    let github = read_json(&identity.review_dir.join(".ava-review/github.json"));
    assert_eq!(github["queuedViewed"]["src/a.rs"], true, "the queued intent survives");
    assert_eq!(github["queuedOps"].as_array().unwrap().len(), 1);
    assert!(archive.join("imported.json").is_file());
    assert!(import_legacy_archive(&archive, &identity, "2026-12-07T11:00:00Z").unwrap().is_none(), "imported once");
    assert_eq!(read_json(&identity.review_dir.join("threads.json"))["threads"].as_array().unwrap().len(), 2);
}

#[test]
fn a_newer_legacy_file_stops_the_import_and_leaves_the_archive_untouched() {
    let root = tempfile::tempdir().unwrap();
    let archive = root.path().join("octo/widgets/.ava-review/legacy/pr-7");
    write_legacy_pr_dir(&archive);
    std::fs::write(archive.join("local.json"), "{\"version\": 9}\n").unwrap();
    let identity = sample_identity(root.path());
    let error = import_legacy_archive(&archive, &identity, "2026-12-07T10:00:00Z").unwrap_err().to_string();
    assert!(error.contains("local.json") && error.contains("version 9"), "{error}");
    assert!(!archive.join("imported.json").exists());
    assert!(!identity.review_dir.join("threads.json").exists());
}
```

(Write `write_legacy_pr_dir`, `sample_identity`, and `read_json` in full in the test file; the encoders come from `legacy::format`, which keeps the 0.9.0 `encode_session`, `encode_registry`, `encode_local`, and `encode_files` for exactly this purpose.)

`crates/ava-review/tests/serve_identity.rs`: build a temp git repo with an `origin` of `git@github.com:Octo/Widgets.git`, a temp `XDG_STATE_HOME`, and a legacy `Octo/Widgets/pr-7` plus `octo/widgets/local-<legacy-name>` with dead pids; spawn `ava-review serve --local --comparison develop --poll 0`, send `initialize` and `shutdown`, and assert both legacy dirs moved under their buckets' `.ava-review/legacy/`, the local one was imported into the canonical review dir (its threads appear in `threads.json`), and `imported.json` exists.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-store-fs --test legacy_migration && cargo test -p ava-review --test serve_identity`
Expected: FAIL to compile (`unresolved import review_store_fs::legacy::sweep_legacy_buckets`).

- [ ] **Step 3: Implement**

Order: (1) `legacy/sweep.rs` with `is_legacy_review_dir` (version probes through `legacy::format::stored_version`) and `sweep_legacy_buckets`; (2) `legacy/import.rs` as one function per mapping (threads; meta and rounds; viewed and queues; registry, session, and ui), each a pure conversion plus one write, with `imported.json` written last; (3) `FsReviewDirectory::with_legacy(locator)` runs the import inside `prepare` after the live-daemon check and returns import warnings in `ReviewDirReport.warnings`; (4) in `serve`, compute the buckets with `legacy::paths` and `infer_origin_repo`, run `sweep_legacy_buckets` with liveness closures (`UnixStream::connect` for sockets and `Command::new("kill").args(["-0", &pid.to_string()])` for pids, both treated as not alive on error), narrate skips on stderr, and build the locator from the PR number or the legacy local name.

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && cargo clippy --workspace --all-targets --all-features -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates
git commit -m "feat(store-fs): archive inactive legacy review state and import it once"
```

---

## Phase 5: Neovim

### Task 24: Lua comparison step, `:AvaReview local [comparison]`, and the agent environment

High-risk: no

help-me-pick: implement L2 (hours=2 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** spec 8.2 (the Neovim `local` step: `Auto-detect`, `Base ref` with the default from 2.5, `Uncommitted vs HEAD [.]`, `Unstaged vs index [working]`, `Staged vs HEAD [staged]`; only `Auto-detect` attaches to an open PR), spec 9 bullets "Comparison step and argument" and "Agent environment", 7.6 (`AVA_REVIEW_DIR`, `AVA_REVIEW_COMPARISON`), the Lua palette parity suite.

**Files:**
- Modify: `lua/ava-review/commands/schema/init.lua` (local spec, `arg_completions`, `subcommand_arg_completions` honors it), `lua/ava-review/session/open_local.lua` (probe args, default-comparison probe, matching by comparison), `lua/ava-review/binary.lua` (`create_agent_env_from_session(binary_path, socket, pr_number, current_path, identity)`), `lua/ava-review/agent/init.lua` (passes `session.view.protocol.identity`), `tests/lua/fixtures/fake_engine.sh` (snapshot view with `protocol.identity`)
- Test: `tests/lua/local_review_spec.lua`, `tests/lua/palette_and_open_picker_spec/palette.lua`, `tests/lua/build_and_binary_spec.lua`, `tests/lua/agent_spec.lua`, `tests/lua/command_spec.lua`

Rules: the `local` spec's first step is `comparison_mode` (select, default `auto`): `auto` "Auto-detect" (`[auto]`, "Use develop if present else main, and attach to an open PR if one exists."), `base` "Base ref" (`[base]`, "Diff against a branch or ref; stays a local review until synced."), `dot` "Uncommitted vs HEAD" (`[.]`, "Review staged, unstaged, and untracked changes against HEAD."), `working` "Unstaged vs index" (`[working]`, "Review unstaged and untracked changes against the index."), `staged` "Staged vs HEAD" (`[staged]`, "Review only what is staged, read-only."). The `base` text step shows only for `base`, defaults to the engine's default comparison (from `ava-review local --no-pr` JSON `comparison`, run synchronously with a 3 s timeout, cached for the palette session, empty on failure), and keeps `validate_local_base_ref`. Execution: `auto` runs `ava-review local`; `base` runs `ava-review local --base <ref>` (so `HEAD` becomes `.` in Rust); the three keywords run `ava-review local --no-pr --comparison <keyword>`. `:AvaReview local <arg>` with `.`, `working`, or `staged` uses `--comparison`, any other argument uses `--base`; completion offers `.`, `working`, `staged`. A running local session matches when its `view.localContext.comparison` equals the requested comparison. The agent terminal env gains `AVA_REVIEW_DIR = identity.reviewDir` and `AVA_REVIEW_COMPARISON = identity.comparison` when an identity exists.

- [ ] **Step 1: Write the failing specs**

In `tests/lua/build_and_binary_spec.lua`:

```lua
local identity = { reviewDir = "/s/ava-review/octo/widgets/feat-x-1/dot", comparison = "." }
local env_with_identity = binary.create_agent_env_from_session(fake_executable, "/tmp/ava_review.sock", nil, "/usr/bin:/bin", identity)
assert(env_with_identity.AVA_REVIEW_DIR == identity.reviewDir, "exports AVA_REVIEW_DIR")
assert(env_with_identity.AVA_REVIEW_COMPARISON == ".", "exports AVA_REVIEW_COMPARISON")
local env_without_identity = binary.create_agent_env_from_session(fake_executable, "/tmp/ava_review.sock", 42, "/usr/bin:/bin", nil)
assert(env_without_identity.AVA_REVIEW_DIR == nil and env_without_identity.AVA_REVIEW_PR == "42", "no identity, no protocol env")
```

In `tests/lua/palette_and_open_picker_spec/palette.lua` (new test function registered with the others):

```lua
local function test_local_comparison_step_is_discriminant_first(context)
    local commands_schema, tui_schema = context.commands_schema, context.tui_schema
    local spec = commands_schema.find_command_spec("local")
    assert(spec.steps[1].id == "comparison_mode" and spec.steps[1].default == "auto")
    local values = vim.tbl_map(function(option) return option.value end, spec.steps[1].options)
    assert(vim.deep_equal(values, { "auto", "base", "dot", "working", "staged" }))
    local active_for_dot = tui_schema.get_active_steps_from_command(spec, { comparison_mode = "dot" }, {})
    assert(#active_for_dot == 1, "the base text step is skipped for dot")
    local active_for_base = tui_schema.get_active_steps_from_command(spec, { comparison_mode = "base" }, {})
    assert(#active_for_base == 2 and active_for_base[2].id == "base")
    assert(vim.deep_equal(commands_schema.subcommand_arg_completions("local"), { ".", "working", "staged" }))
end
```

In `tests/lua/local_review_spec.lua`: a new numbered section asserting `build_local_probe_args("staged")` returns `{ <binary>, "local", "--no-pr", "--comparison", "staged" }`, `build_local_probe_args("HEAD")` returns `{ <binary>, "local", "--base", "HEAD" }`, and that `open_from_local_probe_result` reuses a tab whose `view.localContext.comparison == "."` for a probe result with `comparison = "."` and shows the mismatch notice for `comparison = "working"` (expose `build_local_probe_args` on the module for the test).

- [ ] **Step 2: Run red**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/build_and_binary_spec.lua; nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua; nvim --headless -u NONE -i NONE -l tests/lua/local_review_spec.lua`
Expected: each FAILS on the new assertions.

- [ ] **Step 3: Implement**

Order: (1) the schema step with the labels, badges, and helper texts listed above, `arg_completions = { ".", "working", "staged" }` on the spec, and `subcommand_arg_completions` returning `command.arg_completions` when present; (2) in `open_local.lua`, export `build_local_probe_args(argument)`, add `probe_default_comparison()` (`vim.system({ binary, "local", "--no-pr" }):wait(3000)`, JSON `comparison`, cached per palette open), compare `localContext.comparison` in `is_matching_session`, and start `serve --local` with the same `--comparison` or `--base` flag the probe used; (3) add the `identity` parameter to `binary.create_agent_env_from_session` and pass `session.view and session.view.protocol and session.view.protocol.identity` from `agent/init.lua`; (4) include `protocol.identity` in the fake engine's snapshot view.

- [ ] **Step 4: Run green (both palette suites)**

Run: `./scripts/test-lua.sh && cargo test -p ava-review --all-features tui_schema`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lua tests/lua
git commit -m "feat(nvim): add the comparison step, local comparison arguments, and protocol env"
```

---

### Task 25: Lua staged index buffers

High-risk: no

help-me-pick: implement L2 (hours=3 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** B13, spec 2.4 (`staged` current side in a read-only `ava-review://index/<path>` buffer carrying the overlay and threads; `gf` on the index buffer opens the worktree file and draws no overlay), spec 9 "Staged buffers".

**Files:**
- Create: `lua/ava-review/views/diff/index_buffer.lua`
- Modify: `lua/ava-review/views/main_window.lua` (`M.edit` routes to the index buffer when `session.view.localContext.scopeKind == "staged"`), `lua/ava-review/views/diff/init.lua` (treat index buffers as diff buffers for overlay and thread drawing; never attach the `BufWritePost` anchor hook), `lua/ava-review/views/cheatsheet.lua` (list `gf` "Open worktree file" for staged index buffers), `tests/lua/fixtures/fake_engine.sh` (a `fileDiff` for `STAGED.md` answering `currentText` and `isIndexSide: true`)
- Test: create `tests/lua/staged_index_spec.lua`

Rules: the buffer is named `ava-review://index/<path>` (path validated with `main_window.validate_worktree_path` first), has `buftype=nofile`, `bufhidden=wipe`, `swapfile=false`, `modifiable=false`, `readonly=true`, its filetype from `vim.filetype.match({ filename = path })`, and its lines from `diff.currentText`; overlays and threads draw exactly as on a changed file. The buffer-local `gf` (a Tier 3 read-only surface key, not a new default in `M.defaults.keys`) opens the worktree file through `main_window.edit` with the index routing bypassed and draws no overlay. Comments from the index buffer anchor on index lines (`gc` still works because the buffer is a commentable diff buffer). Record the `gf` choice in `docs/decisions.md` in Task 28.

- [ ] **Step 1: Write the failing spec (`tests/lua/staged_index_spec.lua`)**

```lua
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
dofile(root .. "/plugin/ava-review.lua")

local helpers = dofile(root .. "/tests/lua/support/helpers.lua")
local index_buffer = require("ava-review.views.diff.index_buffer")

local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree, "p")
vim.fn.writefile({ "on disk" }, worktree .. "/STAGED.md")
local session = helpers.create_fake_session({
    worktree = worktree,
    view = { localContext = { comparison = "staged", scopeKind = "staged" }, files = { { path = "STAGED.md" } } },
})
local diff = { path = "STAGED.md", binary = false, baseText = "one\n", currentText = "one\ntwo\n", isIndexSide = true,
    added = { { line = 2, words = {} } }, removed = {}, threads = {} }

-- 1. The index buffer shows the index text read-only under its own name.
local buffer = index_buffer.create_buffer(session, diff)
assert(vim.api.nvim_buf_get_name(buffer):find("ava%-review://index/STAGED%.md$") ~= nil, "named ava-review://index/<path>")
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buffer, 0, -1, false), { "one", "two" }), "index text")
assert(vim.bo[buffer].modifiable == false and vim.bo[buffer].buftype == "nofile", "read-only scratch buffer")

-- 2. The overlay draws on the index buffer.
index_buffer.draw(session, buffer, diff)
local marks = vim.api.nvim_buf_get_extmarks(buffer, -1, 0, -1, {})
assert(#marks > 0, "overlay extmarks exist")

-- 3. gf opens the worktree file without an overlay.
vim.api.nvim_set_current_buf(buffer)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("gf", true, false, true), "x", false)
local opened = vim.api.nvim_get_current_buf()
assert(vim.api.nvim_buf_get_name(opened) == vim.uv.fs_realpath(worktree .. "/STAGED.md"), "worktree file opened")
assert(#vim.api.nvim_buf_get_extmarks(opened, -1, 0, -1, {}) == 0, "no overlay on the worktree file")

print("staged_index_spec: ok")
```

(If `helpers.create_fake_session` does not exist, add it to `tests/lua/support/helpers.lua` as a plain table builder used only by specs.)

- [ ] **Step 2: Run red**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/staged_index_spec.lua`
Expected: FAIL with `module 'ava-review.views.diff.index_buffer' not found`.

- [ ] **Step 3: Implement**

Order: (1) `index_buffer.lua` with `create_buffer(session, diff)`, `draw(session, buffer, diff)` (reusing `views.diff.draw_overlay` and the `views.threads` placement), `open(session, window, path, line)` (requests `fileDiff`, creates or reuses the named buffer, shows it in the window, draws), and the index-buffer-only `gf`; preserve existing `gf` elsewhere and verify the existing palette action and Plug mapping can still create staged file comments; (2) `main_window.edit` routes to `index_buffer.open` when the session's `scopeKind` is `staged` unless the caller passes `{ bypass_index = true }`; `gf` calls `main_window.edit(session, window, path, line, { bypass_index = true })`; (3) `views/diff/init.lua` treats buffers with `vim.b[buffer].ava_review_index_path` as commentable diff buffers and never attaches the anchor `BufWritePost` hook to them; (4) add the cheatsheet row.

- [ ] **Step 4: Run green**

Run: `./scripts/test-lua.sh`
Expected: PASS, including `shortcut_conventions_spec.lua` (no new default key).

- [ ] **Step 5: Commit**

```bash
git add lua tests/lua
git commit -m "feat(nvim): show the staged side in read-only index buffers"
```

---

### Task 26: Lua category badges, drift and warning display, and the `retarget` and `prep` commands

High-risk: no

help-me-pick: implement L2 (hours=3 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** B6 (compact labels), spec 4.4 (labels in thread previews, the popup header, and conversation card headers; agent-only threads show the category label instead of an agent-state badge), spec 7.4 (`prep` palette command, label and helper text, no keybinding), spec 9 bullets "Badges", "Drift and warnings", "Retarget", "Prep", B12 (palette action), C4 (`protocolStateChanged` handling), the Lua half of 11.3 and both palette suites.

**Files:**
- Modify: `lua/ava-review/render/threads/{init,card_header,popup_layout}.lua`, `lua/ava-review/render/panel/{init,header}.lua`, `lua/ava-review/render/statusline.lua`, `lua/ava-review/session/{events,commands}.lua`, `lua/ava-review/commands/schema/{init,predicates}.lua`, `lua/ava-review/agent/init.lua` (`M.prep`), `lua/ava-review/tui/context.lua` (`is_paused`, `has_drift`, `has_identity`), `lua/ava-review/init.lua` (header comment counts), `tests/lua/fixtures/fake_engine.sh` (`retargetReview`, `preparePrep` answers; a `FAKE_ENGINE_DRIFT=1` snapshot with `protocol.drift` and a warning)
- Test: `tests/lua/threads_render_spec.lua`, `tests/lua/comment_cards_spec.lua`, `tests/lua/popup_spec.lua`, `tests/lua/panel_render_spec.lua`, `tests/lua/statusline_spec.lua`, `tests/lua/palette_and_open_picker_spec/palette.lua`, `tests/lua/agent_spec.lua`, create `tests/lua/protocol_state_spec.lua`

Rules:
- `create_local_tags_from_thread`: a `finding` thread adds `finding · <severity>` (or `finding` without severity), an `explainer` thread adds `explainer`, a `comment` thread adds no category tag; when every message has `authorRole == "agent"`, the category tag replaces the agent-state tag (`local · answered` is not shown). The popup header and `card_header.create_card_header_from_message` show the same tag on the root message.
- Sidebar: while `view.protocol.drift` is set, a persistent line under the title reads `paused: pinned <pinned>, now <observed> (:AvaReview retarget)` in `AvaReviewThreadFailed`-linked warning highlight; each `view.protocol.warnings[i]` renders as one persistent dim warning line (`! <file>: <message>` or `! <message>`). `statusline()` adds `paused` while drifted.
- Events: `protocolStateChanged` replaces the view across sibling tabs, redraws panels and statuslines, and raises one warning toast per warning message the first time it appears in a review (tracked per `ReviewCore` by message text).
- Palette: "Retarget Review to Current Branch" `[retarget]`, helper "Move this paused review to the branch and comparison the worktree now shows.", `when = predicates.is_retarget_executable` (live session with `view.protocol.drift`), executes `session.retarget_current()` which requests `retargetReview` and replaces the view. "Prepare Review Guide" `[prep]`, helper "Ask the coding agent to write the guide, summary, test plan, and explainers for this review.", `when = predicates.is_prep_executable` (live session with an identity and not paused), executes `session.prep_current()` which calls `agent.prep(session)`: request `preparePrep { agent }` then `deliver_dispatch`. Neither has a keybinding. The command count becomes 23 (`#specs == 23`).

- [ ] **Step 1: Write the failing specs**

`tests/lua/threads_render_spec.lua`:

```lua
local threads = require("ava-review.render.threads")
local finding = { origin = "local", category = "finding", severity = "high", agent = { state = "answered" },
    messages = { { authorRole = "agent" } } }
assert(vim.deep_equal(threads.create_local_tags_from_thread(finding), { "finding · high" }), "agent-only finding shows its category")
local explainer = { origin = "local", category = "explainer", messages = { { authorRole = "agent" } } }
assert(vim.deep_equal(threads.create_local_tags_from_thread(explainer), { "explainer" }))
local comment = { origin = "local", category = "comment", agent = { state = "unsent" }, messages = { { authorRole = "human" } } }
assert(vim.deep_equal(threads.create_local_tags_from_thread(comment), { "local · unsent" }), "comments keep the agent badge")
local answered_finding = { origin = "local", category = "finding", agent = { state = "answered" },
    messages = { { authorRole = "agent" }, { authorRole = "human" }, { authorRole = "agent" } } }
assert(vim.deep_equal(threads.create_local_tags_from_thread(answered_finding), { "local · answered", "finding" }))
```

`tests/lua/protocol_state_spec.lua` (fake engine with `FAKE_ENGINE_DRIFT=1`): open a review, emit a `protocolStateChanged` notification from the fake, and assert the sidebar buffer contains `paused:` and `:AvaReview retarget`, `require("ava-review").statusline()` contains `paused`, exactly one warning toast was shown for a warning delivered twice, the palette lists `[retarget]` and hides `[prep]`, and running `:AvaReview retarget` sends `retargetReview` (checked through `FAKE_ENGINE_LOG`).

`tests/lua/palette_and_open_picker_spec/palette.lua`: update `#specs == 21` to `#specs == 23`; add `test_prep_and_retarget_specs_have_labels_help_and_predicates` checking labels, helper texts, and that both have no `keys` entry.

`tests/lua/agent_spec.lua`: `:AvaReview prep` sends `preparePrep` with `agent = "claude"` and delivers the returned prompt (`/review-prep --repo ...`) to the agent terminal; the confirmed round has `kind = "prep"`.

`tests/lua/statusline_spec.lua` and `tests/lua/panel_render_spec.lua`: the `paused` token and the paused and warning lines from a view with `protocol.drift` and two warnings.

- [ ] **Step 2: Run red**

Run: `./scripts/test-lua.sh`
Expected: FAIL in the specs above.

- [ ] **Step 3: Implement**

Order: (1) the pure render changes with their specs (thread tags, card header, popup header, sidebar paused and warning lines, statusline token); (2) `events.lua` handles `protocolStateChanged` with a per-core `shown_warning_messages` set; (3) the two specs in `commands/schema/init.lua` placed after `prepass`, the two predicates, and the `tui/context.lua` fields; (4) `session/commands.lua` `retarget_current` and `prep_current`, and `agent.prep`; (5) the fake engine answers and the drift snapshot; (6) the command-count comments and `#specs` assertions move from `21` to `23`.

- [ ] **Step 4: Run green (both palette suites)**

Run: `./scripts/test-lua.sh && cargo test -p ava-review --all-features tui_schema`
Expected: PASS, including `shortcut_conventions_spec.lua`.

- [ ] **Step 5: Commit**

```bash
git add lua tests/lua
git commit -m "feat(nvim): show category badges and drift, and add retarget and prep commands"
```

---

### Task 27: Actual agent cold-start checks for Claude slash and Codex dollar tokens

High-risk: no

help-me-pick: implement L3 (hours=1.5 cause=unknown material=familiar stakes=none verified=no)

**Spec coverage:** D6 (verify that a cold-start Claude positional prompt invokes the slash skill; if not, launch without an initial prompt and deliver through the ready terminal), spec 7.1 (verify injected Codex skill mentions resolve and submit), the prompt acceptance criterion.

**Files:**
- Scratch only (never committed): `$TMPDIR/m5-agent-check/` with `verify-agent-dispatch.lua`, a throwaway git repo, and stub skills
- Modify only if the Claude check fails: `lua/ava-review/agent/command.lua` (`can_use_cli_initial_prompt`), `tests/lua/agent_command_spec.lua`

This is a real-agent check: it starts the installed `claude` and `codex` CLIs with the user's existing sign-in, spends a few tokens, and runs only in a throwaway repo. It never pushes and touches no real review state (`XDG_STATE_HOME` points into the scratch dir).

- [ ] **Step 1: Build the scratch repo with marker skills**

```bash
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/m5-agent-check.XXXXXX")"
nonce="m5-marker-$(date +%s)"
git -C "$check_dir" init -q -b main && touch "$check_dir/a.txt" && git -C "$check_dir" add a.txt && git -C "$check_dir" -c user.email=check@example.invalid -c user.name=check commit -qm init
for frontend in .claude .agents; do
  mkdir -p "$check_dir/$frontend/skills/review-prep"
  cat > "$check_dir/$frontend/skills/review-prep/SKILL.md" <<EOF
---
name: review-prep
description: Stub used to verify skill invocation. Reply with the marker only.
---

Reply with exactly this text and nothing else: $nonce
EOF
done
echo "$check_dir $nonce"
```

- [ ] **Step 2: Write the headless check script**

Create `$check_dir/verify-agent-dispatch.lua`:

```lua
-- Usage: nvim --headless -u NONE -i NONE -l verify-agent-dispatch.lua <plugin-root> <check-dir> <nonce> <claude|codex>
local plugin_root, check_dir, nonce, kind = arg[1], arg[2], arg[3], arg[4]
package.path = plugin_root .. "/lua/?.lua;" .. plugin_root .. "/lua/?/init.lua;" .. package.path
local command = require("ava-review.agent.command")
local delivery = require("ava-review.agent.delivery")
local prompt = (kind == "codex" and "$" or "/") .. "review-prep --repo " .. check_dir .. " --comparison ."
local plan = { kind = kind, sessionId = kind == "claude" and vim.fn.system("uuidgen"):gsub("%s", ""):lower() or nil, isResume = false }
local initial_prompt = kind == "claude" and prompt or nil
local argv = command.create_launch_argv_from_plan({ agent = kind }, check_dir, plan, vim.env.HOME, initial_prompt)
local output, ready = {}, false
local job = vim.fn.jobstart(argv, {
    cwd = check_dir, pty = true, width = 200, height = 50,
    env = { XDG_STATE_HOME = check_dir .. "/state" },
    on_stdout = function(_, data)
        local text = table.concat(data, "\n")
        output[#output + 1] = text
        ready = ready or text:find("\27%[%?2004h") ~= nil
    end,
})
assert(job > 0, "agent CLI started")
if kind == "codex" then
    assert(vim.wait(60000, function() return ready end, 200), "codex became ready")
    vim.fn.chansend(job, delivery.build_bracketed_paste_from_prompt(prompt))
    vim.wait(300)
    vim.fn.chansend(job, "\r")
end
local found = vim.wait(180000, function() return table.concat(output):find(nonce, 1, true) ~= nil end, 500)
vim.fn.jobstop(job)
print(("%s %s"):format(kind, found and "INVOKED the skill" or "did NOT invoke the skill"))
vim.cmd(found and "qa!" or "cq!")
```

The stub body appears in the transcript only when the skill was invoked, so the marker in the terminal output is the proof. If Claude asks to trust the folder on first run, answer once by hand in a normal terminal (`claude` in `$check_dir`), then re-run the check.

- [ ] **Step 3: Run the Claude cold-start check**

Run: `nvim --headless -u NONE -i NONE -l "$check_dir/verify-agent-dispatch.lua" "$PWD" "$check_dir" "$nonce" claude`
Expected: `claude INVOKED the skill` and exit 0. Record the output.

- [ ] **Step 4: Run the Codex mention check**

Run: `nvim --headless -u NONE -i NONE -l "$check_dir/verify-agent-dispatch.lua" "$PWD" "$check_dir" "$nonce" codex`
Expected: `codex INVOKED the skill` and exit 0. If Codex does not list repo skills from `.agents/skills`, run `codex` once in `$check_dir`, type `/skills`, and note where it discovers skills; place the stub there and re-run. Record the output.

- [ ] **Step 5: Apply the D6 fallback only if the Claude check failed**

If Step 3 printed `did NOT invoke`, first write the failing spec in `tests/lua/agent_command_spec.lua`:

```lua
local command = require("ava-review.agent.command")
assert(command.can_use_cli_initial_prompt("claude", "/review-respond --repo /w --comparison .") == false,
    "slash prompts launch first and are delivered through the ready terminal")
assert(command.can_use_cli_initial_prompt("claude", "plain prompt") == true)
```

Run `nvim --headless -u NONE -i NONE -l tests/lua/agent_command_spec.lua` (FAIL), change `can_use_cli_initial_prompt` to return `false` when the prompt starts with `/`, re-run (PASS), re-run Step 3 with `initial_prompt = nil` plus the Codex-style paste branch to confirm delivery through the ready terminal works, then commit:

```bash
git add lua/ava-review/agent/command.lua tests/lua/agent_command_spec.lua
git commit -m "fix(agent): deliver slash skill prompts through the ready Claude terminal"
```

If both checks passed, no code changes and no commit. Either way, record both results for the docs (Task 28) and the final report, then delete the scratch dir: `rm -rf "$check_dir"`.

---

## Phase 6: Docs and acceptance

### Task 28: Documentation

High-risk: no

help-me-pick: implement L2 (hours=2 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** C11 and spec 12 (all six surfaces), the decisions the plan introduced (eviction re-check, watcher enqueue timing, `gf` on index buffers, Python-semantics origin parsing, content-hash difference from the helper), the D6 result from Task 27.

**Files:**
- Modify: `docs/architecture.md`, `docs/protocol.md`, `docs/decisions.md`, `README.md`, `AGENTS.md` (read through its `CLAUDE.md` symlink)
- Verify: `crates/review-core/src/guide.rs` (Task 21) still matches the docs

- [ ] **Step 1: `docs/architecture.md`**

Add the `review-protocol` crate row; update the `review-model`, `review-core`, `review-store-fs`, `review-workspace-git`, `review-rpc` rows and the "Inside the crates" rows for every new or removed module; replace "State on disk" with the spec 3 layout tree (canonical files, `.ava-review/` envelopes table, PR index, legacy archive), the lock protocol, and lock order; describe the two ticks (500 ms protocol, 2 s worktree) and the `CanonicalStore` and `ReviewDirectory` ports; justify `sha2` (runtime) and `jsonschema` (dev-only); update the protocol version mentions to 15 and the Lua fake engine note; list `tests/lua/staged_index_spec.lua` and `tests/lua/protocol_state_spec.lua`.

- [ ] **Step 2: `docs/protocol.md`**

Title "Engine protocol (version 15)"; document `SessionView.protocol`, `localContext.comparison`/`scopeKind`, `Thread`/`ThreadPreview` `category`/`severity`, `Message.authorRole`, `PrepassFinding` `category`/`severity`, `FileDiffView.currentText`/`isIndexSide`, `retargetReview` and `preparePrep` (stdio only), `AgentRoundKind` `prep`, the `protocolStateChanged` event, the unchanged socket allowlist, and a "Versioning" history row for 15.

- [ ] **Step 3: `docs/decisions.md`**

Add one section per decision (Decision, Why, Consequences, Revisit when): protocol adoption and exact helper-faithful addressing (including Python `re` semantics and the `.git` basename rule); the four scopes and `--base HEAD` as `.`; identity pinning, pause, and retarget; the private layout and envelopes; the legacy archive and import; viewed holds and the B11 enqueue rules (the watcher enqueues and the 20 s retry tick sends); content hashing that never reads outside the worktree, with null hashes plus warnings for unhashable paths, as a documented difference from the helper; lock stale eviction with a `(dev, inode)` re-check; `sha2` and the dev-only validator; `gf` on staged index buffers; the D6 outcome. Amend "The dependency set stays at four crates", "The state files are versioned envelopes", and "CLI agent commands talk to the daemon socket first and fall back to local.lock" to point at the new behavior. Keep the already-committed "Milestone 5 prompts use the shared review skills" entry, adding the cold-start delivery note if Task 27 changed it.

- [ ] **Step 4: `README.md`**

Add "Where review state lives" (the review dir, `ava-review state-path`, shared with other tools), "Comparisons" (`.`, `working`, `staged`, a base ref; the palette step; `:AvaReview local <comparison>`), "Coding-agent skills" (the three skills, both token syntaxes, `--repo` and `--comparison`, the commit policy table, fallbacks), and "Upgrading from 0.9" (legacy archive and one-time import).

- [ ] **Step 5: `AGENTS.md`**

Under "Stack", add the binding rule:

```markdown
- **Shared review state is written only through the store.** Canonical
  `threads.json` and `viewed.json` are shared with other tools and are written
  only through the locked `CanonicalStore` (`crates/review-store-fs`). The
  vendored protocol fixtures under
  `crates/review-protocol/tests/fixtures/review-protocol-v1/` are never edited
  by hand; refresh them with `scripts/review-protocol/sync-fixtures.sh`.
```

Also add a "Known limits" list to `docs/architecture.md` from spec section 14: two worktrees of one PR get two review dirs and two daemons; fork clones compare against `origin`'s copy of the base branch; most sockets use the temp fallback; viewed writes are last-writer-wins per entry; the helper's unconditional unlock could remove an Ava Review lock only after the 30 s stale window.

- [ ] **Step 6: Check the docs**

Run: `rg -n '\x{2014}|PROTOCOL_VERSION = 14|protocol 14|local\.json|local\.lock' docs README.md AGENTS.md`
Expected: no em dashes; any remaining `local.json`/`local.lock` mention is inside a legacy-migration or history passage.

- [ ] **Step 7: Commit**

```bash
git add docs/architecture.md docs/protocol.md docs/decisions.md README.md AGENTS.md
git commit -m "docs: document the review protocol adoption, protocol 15, and migration"
```

---

### Task 29: Helper interop acceptance checks and full verification

High-risk: no

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=none verified=yes)

**Spec coverage:** every acceptance criterion of the spec, run against the real upstream helper; `just check` and `just build`; both palette suites; strict lint.

**Files:**
- Create: `crates/ava-review/tests/helper_interop.rs` (all tests `#[ignore]`, skipped unless `AVA_REVIEW_M1_HELPER` names the helper)

Tests (each builds a temp git repo with `origin = git@github.com:Octo/Widgets.git`, a `develop` branch, a feature branch, and a temp `XDG_STATE_HOME` and `HOME` passed to both tools):

| Test | Proves |
| --- | --- |
| `state_path_matches_resolve_dir_for_every_scope` | For `.`, `working`, `staged`, `develop`, `origin/main` (a fetched ref), and `HEAD`, on a branch and on a detached head, `ava-review state-path --comparison <c>` prints exactly what `python3 $AVA_REVIEW_M1_HELPER --repo <repo> --comparison <c> resolve-dir --raw` prints |
| `helper_writes_are_valid_for_ava_review_and_back` | The helper's `threads create --input`, `threads reply <id> --author a --role agent --body b`, and `viewed set <path> VIEWED` produce files `FsCanonicalStore` loads as `Document`; Ava Review's offline `reply` and a `FsCanonicalStore` viewed write produce files `python3 $AVA_REVIEW_M1_HELPER validate threads <path>` and `validate viewed <path>` accept (exit 0) |
| `a_helper_write_reaches_an_open_review_within_one_second` | Spawn `ava-review serve --local --comparison . --poll 0`, `initialize`, then run the helper's `threads create`; a `threadsChanged` event arrives on stdout within 1 s; then `viewed set` produces `viewedChanged` within 1 s |
| `archived_legacy_state_survives_helper_cleanup` | After the serve sweep archived a legacy `pr-7` dir (dead pid), `python3 $AVA_REVIEW_M1_HELPER --repo <repo> cleanup --apply` leaves `<bucket>/.ava-review/legacy/pr-7` intact, and a later serve for that PR imports it once |

- [ ] **Step 1: Write the ignored tests and watch them fail before the code paths exist, if any are still missing**

Run: `AVA_REVIEW_M1_HELPER="$AVANDAR_CHECKOUT/agent-skills/public-skills/review-protocol/tools/review_store.py" cargo test -p ava-review --test helper_interop -- --ignored`
Expected: PASS. Any failure is a real interop bug: fix it in the owning task's module with a focused regression test first, then re-run.

- [ ] **Step 2: Run the full verification**

```bash
cargo fmt --all --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace --all-features
cargo test -p ava-review --all-features tui_schema
nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua
./scripts/test-lua.sh
just check
just build
```

Expected: every command exits 0. Record the summary lines (test counts and the Lua `ok` lines).

- [ ] **Step 3: Commit**

```bash
git add crates/ava-review/tests/helper_interop.rs
git commit -m "test: add opt-in interop checks against the M1 review_store helper"
```

---

## Final review

help-me-pick: bug-hunting-and-code-review L4 (hours=4 cause=unknown material=unfamiliar stakes=high verified=yes)

Run by the original coordinating chat after Task 29, as a Superpowers final branch review (`requesting-code-review` under `super-wrapper`, using the current Codex Super Wrapper final-review policy) of `81cc5c48eb928453a69bac95ea694efe28c6f729..feat/review-protocol-m5`, against the approved spec and this plan. Brief the reviewer with the diff range, the spec path, the "Review Focus" list above, and the acceptance criteria; ask for findings ranked by severity with file and line. Every finding returns through an implementer plus both unit reviews; repeat this final review only after a Critical finding. Afterwards re-run Task 29 Step 2 in full. If avandar-code-review changes source after this review, verify the fixup and repeat the Superpowers branch review from the original base before recording final readiness.

## Completion

These steps follow the binding AGENTS.md order: the Superpowers final review above is complete and green before they start, and `/diff-review` runs immediately after `/avandar-code-review` is committed and green.

- [ ] **Step 1: Full `/avandar-code-review`**

Run the `avandar-code-review` skill across the whole branch (`main...feat/review-protocol-m5`). Fix every violation it reports, run `just check`, and commit with explicit paths:

```bash
git add <each fixed path>
git commit -m "refactor: address avandar-code-review findings for the review protocol milestone"
```

- [ ] **Step 2: Full `/diff-review` in Initial mode against `main`**

Immediately after Step 1, run the `diff-review` skill in Initial mode (never `walkthrough`-only) for `main...feat/review-protocol-m5`, following that skill's own routing. It writes the difit review under `.difit/` (ignored) and `.difit/<stem>-walkthrough.md`.

- [ ] **Step 3: Commit the walkthrough**

```bash
cp ".difit/<stem>-walkthrough.md" docs/code-walkthroughs/2026-12-07_m5-review-protocol.md
rg -n '\x{2014}' docs/code-walkthroughs/2026-12-07_m5-review-protocol.md || true
git add docs/code-walkthroughs/2026-12-07_m5-review-protocol.md
git commit -m "docs: add code walkthrough for the review protocol milestone"
just check
```

Expected: the walkthrough is committed; `just check` passes. Never commit `.difit/`, walkthrough PDFs, or generated skill links.

- [ ] **Step 4: Final branch and clean-Git check**

```bash
git branch --show-current
git log --oneline 81cc5c48eb928453a69bac95ea694efe28c6f729..HEAD
git status --short
git status --short --ignored | grep -v '^!! target/' || true
```

Expected: the branch is `feat/review-protocol-m5`; `git status --short` is empty except, possibly. If that is the only entry, re-run Task 1 Step 3's semantic comparison; when it prints `True`, report it to the coordinator as the pre-existing, format-only skills-installer rewrite and wait for the coordinator's instruction (restore it with `git restore skills-lock.json` only when the coordinator approves). The ignored list shows only expected generated paths (`.agents/`, `.claude/skills/`, `.difit/`). Nothing was pushed, no PR exists, and nothing was merged, published, or released.

- [ ] **Step 5: Report with the phase status checklist**

```markdown
- ✅ Spec written
- ✅ Plan written
- ✅ Full plan implemented
- ✅ Resolved loose ends
- ✅ Finished avandar code review
- ✅ Finished diff-review and code walkthrough
- 👍 Ready for full-branch review, awaiting approval
```

Use `- [ ]` for any phase not finished and keep the last line `- ❌ Ready for full-branch review, awaiting approval` until every other line is `✅`.

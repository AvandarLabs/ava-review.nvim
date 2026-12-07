# Ava Review on the Standardized Review Protocol (Milestone 5 Design)

## Intent

Adapt Ava Review (`ava-review.nvim`) so its local review state is the
tool-agnostic Milestone 1 review protocol under `$XDG_STATE_HOME/ava-review/`,
and so its coding-agent dispatch drives the Milestone 3 skills
(`review-respond`, `review-critique`, `review-prep`) with an explicit
comparison and explicit thread IDs.

After this milestone, a local thread, an agent finding, an agent reply, or a
viewed mark written by Ava Review, by a skill through `review_store.py`, or by
another viewer lands in the same `threads.json` and `viewed.json`, and every
writer sees the others' writes live. GitHub state, agent dispatch state, the
daemon socket, and UI state stay private to Ava Review under reserved
`.ava-review/` directories.

## Roadmap context

| Milestone | Scope | Status |
| --- | --- | --- |
| M1 | Canonical XDG layout, addressing, versioned schemas, lock contract, commit policy, fixtures, `review_store.py` | Complete upstream |
| M2 | Lift-and-shift of the browser viewer into `apps/difit-wrapper` | Complete upstream |
| M3 | Tool-agnostic `review-prep`, `review-critique`, `review-respond` skills | Complete upstream |
| M4 | Adapt `apps/difit-wrapper` to M1 and M3 | Design approved upstream |
| **M5 (this spec)** | Adapt `ava-review.nvim` to M1 and M3 | Design |
| M6 | Companion artifact UI in `ava-review.nvim`, legacy `/diff-review` retirement, `.difit/` cleanup | Not started |

## Normative upstream sources

M5 implements these read-only sources as they stood at `avandar` commit
`ae44e2cb5c9d0da340800f7d84cd78fba37789e9` (the M1 package last changed in
`25ae28a8ece5cd414b375d9d3e4081084978322d`). Where M1 prose is looser than
the reference helper, the helper's behavior is normative for M5 (decision A1).

| Source (paths relative to the `avandar` repository) | Used for |
| --- | --- |
| `agent-skills/public-skills/review-protocol/SPEC.md` | Addressing, JSON rules, schemas, locks, commit policy |
| `agent-skills/public-skills/review-protocol/schemas/{threads,viewed,guide}.schema.json` | Vendored schemas (section 11) |
| `agent-skills/public-skills/review-protocol/fixtures/**` | Vendored conformance fixtures (section 11) |
| `agent-skills/public-skills/review-protocol/tools/review_store_lib/{addressing,storage,operations,schema_validation}.py` | Byte-level reference behavior |
| `agent-skills/public-skills/skills/review-respond/` (`SKILL.md`, `contracts/threads.md`, `contracts/git-policy.md`) | Respond dispatch, selected IDs, commit policy |
| `agent-skills/public-skills/skills/review-critique/` (`SKILL.md`, `contracts/findings.md`) | Critique dispatch, finding shape, severity rubric |
| `agent-skills/public-skills/skills/review-prep/` (`SKILL.md`, `contracts/artifacts.md`, `contracts/guide.md`) | Prep dispatch, anchor `commit` rule, viewed rules |
| `docs/superpowers/specs/2026-12-06-review-protocol-design.md` and `2026-12-06-review-skills-m3-design.md` | Viewer reconciliation contract, M3 decision D7 |

## Goals

- Resolve every review directory exactly as `review_store.py resolve-dir`
  does, from the same Git inputs, for every entry point: the CLI, the RPC
  server, and the Neovim plugin, in linked PR and unlinked local sessions.
- Support all four M1 comparison scopes: `<base-ref>`, `.`, `working`, and
  `staged`.
- Store local threads only in canonical `threads.json` v1 and file viewed
  state only in canonical `viewed.json` v1, with full anchors, authorship,
  category, and severity.
- Keep every Ava Review private byte (GitHub cache and queues, changed-file
  stats, dispatch rounds, thread metadata, session record, socket, UI state)
  in reserved `.ava-review/` directories.
- Follow the M1 lock and atomic-write protocol so Ava Review, the skills, and
  other viewers never lose or clobber each other's writes, and reload external
  writes live.
- Dispatch the M3 skills with explicit comparison labels and thread IDs while
  keeping today's socket and CLI agent commands working.
- Prove conformance with vendored, byte-identical M1 fixtures and standalone
  Rust tests for paths, schemas, locks, atomic writes, and the live watcher.

## Non-goals

- No companion artifact UI: Ava Review does not render `guide.json`,
  `guide.md`, `summary.md`, `test-plan.md`, `walkthrough.md`, or PDFs (M6).
  It only validates `guide.json` in tests.
- No change to the upstream protocol, schemas, fixtures, helper, or skills,
  and no edit to any other repository or worktree.
- No GitHub behavior change beyond viewed reconciliation: comment sync,
  replay, pending reviews, push, and head moves keep their current rules.
- No `cleanup` command: branch-directory pruning stays the job of
  `review_store.py cleanup` (Ava Review only protects its own data from it).
- No Windows support for protocol storage (M1 and M3 are POSIX-only).

## Decisions

The coordinator approved rounds A through C during brainstorming and the
follow-up decisions in section 13 during spec signoff.

### Round A: addressing, scopes, identity, retarget

| ID | Decision | Choice |
| --- | --- | --- |
| A1 | Address inputs | The reference helper's exact Git commands and edge cases (including a dangling symlink hashing as `deleted`). A non-UTF-8 origin URL, common-dir path, or branch name refuses protocol storage with an error naming the value. |
| A2 | Scopes | All four M1 scopes. `staged` shows its index side read-only. The legacy `--base HEAD` maps to `.`. The effective canonical comparison label is always passed explicitly to skills. |
| A3 | Default comparison | The M1 four-step probe, then Ava Review's `origin/HEAD` and `master` fallbacks before failing. The effective label is always passed explicitly. |
| A4 | PR identity | Branch = the branch checked out in the review worktree; label = `origin/<baseRefName>`. The viewer diff keeps GitHub's `baseRefOid`. Sync fetches only `refs/remotes/origin/<baseRefName>`, and only when `origin` is the PR's base repository; otherwise it reports a clear mismatch diagnostic. |
| A5 | Pinning | Identity is pinned once at open. Branch, detached-SHA, or PR-base drift raises a warning and pauses scope-dependent canonical writes and skill dispatch until reopen or explicit retarget. |
| A6 | Local to PR | When linking changes the label, a lock-protected copy-merge of both canonical stores: IDs deduplicated, the target kept on divergent duplicates with a warning, the newest `updatedAt` wins for viewed entries, private state carried forward, and the source canonical files left intact. |
| A7 | PR lookup | A private PR index at `<state-root>/.ava-review/prs/<owner>/<repo>/pr-<n>.json`. `serve` always derives the address from Git. An index miss names the worktree and `--comparison`. |

### Round B: private layout, migration, threads, viewed

| ID | Decision | Choice |
| --- | --- | --- |
| B1 | Private layout | Locked, versioned per-review private envelopes in `<review-dir>/.ava-review/` (section 3). |
| B2 | Legacy migration | Archive verified-inactive legacy directories under the reserved legacy path, import idempotently on first match, preserve queued intents, and write `contentHash: null` where the previous disk hash is unknown (section 10). |
| B3 | Neovim-side files | Global Neovim state (`view-mode`, crash logs) and managed clones keep their current paths. |
| B4 | IDs | Random 12-hex `thr-` and `msg-` IDs; legacy `loc-` IDs kept verbatim; no renumbering. |
| B5 | Authorship | Human author fallback chain; the wire `viewerDidAuthor` means `authorRole == "human"`. |
| B6 | Category and severity | Exposed on the wire with compact UI labels; legacy pre-pass severity tags normalized into the field. |
| B7 | Unrepresentable local features | Reactions, promotion links, and dispatch rounds live in private thread metadata. |
| B8 | Anchors | `pr` maps to `diff`; `commit` is `null` for `.`, `working`, and `staged`; re-anchoring compares the original anchor under `threads.lock` so an external edit wins. |
| B9 | Local dismissal of a PR file | A private dismissal hold, never a GitHub mutation. |
| B10 | Applying a pull | Disk-hash refresh first, then non-churning reconciliation. |
| B11 | What reaches GitHub | Changed `source: "local"` `VIEWED`/`UNVIEWED` from live external writes are enqueued when linked; `source: "local"` `DISMISSED` becomes a hold; `source: "github"` writes are never enqueued. |
| B12 | Explicit retarget | A stdio-only `retargetReview` RPC and a palette action. |
| B13 | Working and staged rendering | `working`: index to editable disk. `staged`: `HEAD` to index in a read-only virtual buffer, no disk re-anchoring. Raw disk bytes are hashed in every scope. |

### Round C: crates, ports, watcher, dependencies, prompts, compatibility

| ID | Decision | Choice |
| --- | --- | --- |
| C1 | Crate split | Pure `crates/review-protocol`; protocol file IO in `review-store-fs`; Git address probes in `review-workspace-git`. |
| C2 | Store port | Typed, locked, per-operation `CanonicalStore` deltas. |
| C3 | Live reload | A 500 ms stat and SHA-256 poll of the shared files, plus the existing 2 s worktree tick. |
| C4 | Events | `threadsChanged`, `agentReplied`, `agentPrepassWritten`, `viewedChanged`, and a new `protocolStateChanged`, with an additive `SessionView.protocol`. |
| C5 | Corrupt or future file | The viewer stays available, shows a persistent warning, and refuses writes to that file. |
| C6 | Dependencies | `sha2` at runtime; narrow M1 timestamp parsing; a dev-only Draft 2020-12 validator with format checking validates the vendored schemas directly. |
| C7 | Fixtures | Exact vendored schemas and fixtures with provenance, a tested SHA-256 manifest, and a manual sync script. `guide.json` is validation only. |
| C8 | Prompts | `review-respond`, `review-critique`, and a palette-only `review-prep`, with scope and ID behavior and legacy fallbacks. Claude uses native slash syntax; Codex uses its `$skill-name` mention syntax. |
| C9 | Commit policy | The M3 policy by scope, with explicit caller override, never push or merge. |
| C10 | Compatibility | Socket allowlist and legacy methods preserved as canonical deltas, two new agent environment fields, offline fallback, comparison flags, `PROTOCOL_VERSION = 15`. |
| C11 | Docs | `docs/architecture.md`, `docs/protocol.md`, `docs/decisions.md`, `README.md`, the `ava-review guide` text, and `AGENTS.md`. |
| C12 | Process | This spec stays uncommitted until upstream signoff. |

## 1. Architecture

```
Neovim (lua/ava-review) --JSON-RPC v15 stdio--> ava-review serve (one per review dir)
                                                   |  pinned ReviewIdentity
                                                   |
     agent terminal --$AVA_REVIEW_SOCKET--> Unix socket (snapshot, threads,
                                                   |  agentReply, prepassWrite)
     skills (review_store.py) ---------+           |
     other viewers --------------------+--> <review-dir>/threads.json  (threads.lock)
                                       +--> <review-dir>/viewed.json   (viewed.lock)
                                                   ^   500 ms stat + SHA-256 poll
                                                   |
                                      <review-dir>/.ava-review/  (private, locked)
```

| Crate | M5 responsibility | New or changed |
| --- | --- | --- |
| `review-protocol` | Pure M1 model and rules: v1 document types, cross-field validators with the M1 diagnostics, `slugify`, FNV-1a, origin URL parsing, repo, branch, and scope keys, `ReviewIdentity`, safe paths, strict RFC 3339 parsing and formatting, content-hash formatting, anchor normalization, ID shapes. No filesystem, Git, process, or clock access. | New generic crate |
| `review-model` | Wire types gain `category`, `severity`, `authorRole`, `SessionView.protocol`, and the `staged` index side. | Changed |
| `review-core` | `CanonicalStore` port and its contract, the session's canonical model, derived agent state, viewed reconciliation with holds, identity pinning and drift, retarget, prompt builders. | Changed |
| `review-store-fs` | `FsCanonicalStore` (M1 locks, locked read-modify-write, atomic writes, fingerprints), the private store under `.ava-review/`, the PR index, legacy archive and import. | Changed |
| `review-workspace-git` | `probe_review_address` (the exact M1 Git commands), index reads for `working` and `staged`, scope-aware changed-file listing, raw disk hashing input, base-ref refresh. | Changed |
| `review-rpc` | Protocol 15, `retargetReview`, `preparePrep`, the 500 ms protocol tick, unchanged socket allowlist. | Changed |
| `ava-review` | Composition root: identity resolution at open, `--comparison` flags, CLI fallback through `threads.lock`, `state-path` lookup, legacy sweep, palette schemas. | Changed |
| `lua/ava-review` | Comparison step, badges, staged virtual buffers, drift and warning display, `retarget` and `prep` palette commands, agent environment. | Changed |

`review-protocol` depends only on `serde`, `serde_json`, and `anyhow`, so the
dependency rule holds: no Neovim, Lua, UI, or frontend crate is reachable from
any `review-*` crate.

## 2. Addressing

### 2.1 State root

`<state-root>` is `$XDG_STATE_HOME/ava-review` when `XDG_STATE_HOME` is set
and absolute, else `$HOME/.local/state/ava-review`, exactly as today.

### 2.2 Address inputs (A1)

`review_workspace_git::probe_review_address(worktree)` runs these commands in
the worktree with Git's repository environment variables cleared (the same set
the helper clears: `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`,
`GIT_OBJECT_DIRECTORY`, `GIT_ALTERNATE_OBJECT_DIRECTORIES`, `GIT_COMMON_DIR`,
`GIT_SHALLOW_FILE`, `GIT_PREFIX`) and returns raw stdout bytes:

| Input | Command | Normalization |
| --- | --- | --- |
| Repository root | `git rev-parse --show-toplevel` | Trim, then canonicalize (symlinks resolved) |
| Common Git dir | `git rev-parse --path-format=absolute --git-common-dir` | Trim, then canonicalize |
| Origin URL | `git remote get-url origin` | Absent on non-zero exit or empty output |
| Branch | `git symbolic-ref --quiet --short HEAD` | Trim; when it fails or is empty, `detached-<git rev-parse --short=12 HEAD>`, or `detached-unborn` when that also fails |

Today's `git branch --show-current` and unsized `git rev-parse --short` are
replaced for addressing, because they differ from the helper for ambiguous
refs (`symbolic-ref --short` can print `heads/<name>`) and detached heads.
"Trim" means Python's `str.strip()`: the Python whitespace set, not Rust's
`char::is_whitespace`.

Every input must be valid UTF-8. A non-UTF-8 origin URL, common-dir path, or
branch name stops protocol storage with an error that names the offending
value (lossily rendered) and says that the review protocol requires UTF-8,
because the Python helper cannot hash such a value the same way.

### 2.3 Keys

`review-protocol` ports `addressing.py` function for function:

- **`slugify(value, max_len, fallback)`** and **`fnv1a_32_hex(bytes)`** as in
  SPEC section 1.2.
- **Origin parsing** reproduces the helper's two regular expressions with
  Python `re` semantics (Unicode `\s` and `\d`), URL form first, then SCP
  form: strip one trailing `/`, then one case-insensitive `.git`, require
  exactly two segments of ASCII `!` to `~` that are not `.` or `..`, and
  lowercase both.
- **Repo key**: `<owner>/<repo>`, or `_local/<slugify(dir_name, 32, "repo")>-<fnv1a(common_dir)>`
  where `dir_name` is the common dir's parent basename only when the common
  dir's own basename is exactly `.git`, else its own basename (the helper's
  rule, which differs from the SPEC prose for a separate Git dir).
- **Branch key**: `<slugify(branch, 40, "branch")>-<fnv1a(branch)>`.
- **Scope key**: `dot`, `working`, `staged`, or
  `at-<slugify(label, 37, "diff")>-<fnv1a(label)>` for a trimmed base ref.
- **Review dir**: `<state-root>/<repo-key>/<branch-key>/<scope-key>/`, plus
  `scopeSlug` and `pdfName` exactly as `resolve-dir` prints them.

`ReviewIdentity` holds the state root, the three keys, the branch, the
canonical comparison label, the scope kind (`baseRef`, `dot`, `working`,
`staged`), the repository root, and the review dir. It is computed by one pure
constructor from the probed inputs, so the fixture test in section 11 runs it
without Git.

### 2.4 Comparison scopes (A2, B13)

| Label | Base side | Current side | Changed files | Editable | Disk re-anchoring |
| --- | --- | --- | --- | --- | --- |
| `<base-ref>` (local) | Merge base of the ref and `HEAD` | Disk | `git diff --name-only <ref>...HEAD`, plus local worktree changes as today | Yes | Yes |
| `origin/<baseRefName>` (PR) | Merge base of `baseRefOid` and `HEAD` (unchanged) | Disk | GitHub's file list, plus local-only files as today | Yes | Yes |
| `.` | `HEAD` | Disk | `git diff --name-only HEAD` plus untracked | Yes | Yes |
| `working` | Index blob | Disk | `git diff --name-only` plus untracked | Yes | Yes |
| `staged` | `HEAD` | Index blob, in a read-only `ava-review://index/<path>` buffer | `git diff --name-only --staged` | No | No |

- For `.`, `working`, and `staged`, changed-file sets match the helper's
  `_diff_files_for_comparison`. For base-ref labels, Ava Review keeps listing
  uncommitted worktree changes as it does today, a superset of the helper's
  committed `<ref>...HEAD` set, so `guide check-coverage` can report those
  files as extra until they are committed.
- `GitWorkspace` gains `file_in_index(path)` (`git cat-file --batch` on
  `:<path>`, through the existing unlocked batch reader) and a scope-aware
  `list_changed_files(scope)`.
- In `staged`, `fileDiff` and `stream` read the index as the current side;
  `FileDiffView` gains `currentText` and `isIndexSide` so the plugin draws the
  overlay in the virtual buffer. Opening the real worktree file from a staged
  review is a separate explicit action (`gf` on the index buffer) and draws no
  overlay. RIGHT anchors in `staged` are index line numbers.
- In `working`, the disk buffer is editable and anchors follow disk edits as
  in base-ref reviews.
- `--base HEAD` (CLI, palette, or `:AvaReview local HEAD`) is the canonical
  `.` scope, never `at-head-<hash>`.

### 2.5 Default comparison (A3)

When the reviewer gives no comparison, the label is the first existing of
`develop`, `origin/develop`, `main`, `origin/main` (the M1 probe), then the
target of `refs/remotes/origin/HEAD` when it exists, then `master`, then
`origin/master`; with none of them, the command fails and names
`--comparison`. The M1 literal `main` fallback is not used, because Ava Review
cannot diff a missing ref. The effective label is passed explicitly to every
prompt and helper invocation, so the divergence never splits a review.

### 2.6 PR identity (A4)

- A PR session's branch is whatever the review worktree has checked out
  (`pr-<n>` after Ava Review's default checkout), and its label is
  `origin/<baseRefName>`, matching M3 decision D7.
- The viewer diff stays anchored on GitHub's `baseRefOid` merge base.
- On every successful sync, when `origin` parses to the PR's base repository
  (`pr.owner`/`pr.repo`, compared case-insensitively), the session runs one
  unattended `git fetch origin refs/heads/<baseRefName>:refs/remotes/origin/<baseRefName>`
  with the existing 90 second deadline. Compare the fetched ref's OID with
  GitHub's `baseRefOid`. A fetch failure or OID mismatch raises a non-fatal
  warning in `SessionView.protocol.warnings` because the skill comparison
  and viewer diff may differ. An OID mismatch names both OIDs.
- When `origin` is another repository (a fork clone), nothing is fetched and
  the view carries a diagnostic: the label names `origin`'s copy of the base
  branch, which can differ from GitHub's base, so skill diffs may differ from
  the viewer's.

### 2.7 Identity pinning and drift (A5)

- The identity is pinned the first time it resolves and is stored in the
  private `session.json`. A local review pins at open from the Git checkout
  and selected scope. A PR review pins from the Git checkout and verified
  GitHub base metadata for the requested PR. It stays in the loading state
  without canonical writes until that metadata is available. `serve` never
  reads the PR index. Only link (A6) or explicit retarget (B12) can change the
  pinned review directory.
- The 2 s worktree tick re-probes the branch input. A different branch, a new
  detached SHA, or a sync reporting a different `baseRefName` sets
  `SessionView.protocol.drift` (`kind`, `pinned`, `observed`) and emits
  `protocolStateChanged`.
- While drift is set, the session is paused: every `threads.json` and
  `viewed.json` write (comments, replies, edits, deletions, resolution,
  reactions on local threads, viewed toggles, re-anchoring, dismissals,
  pull reconciliation writes) and every agent dispatch (`prepareSend`,
  `preparePrep`, `preparePrepass`, `confirmSend`) fails with an error naming
  `:AvaReview retarget` and reopening. GitHub-only actions and pulls continue;
  pulled viewed states are kept in memory and applied when the pause ends.
- Drift that returns to the pinned identity clears itself.
- A detached PR worktree shows a warning at open. A subsequent head move
  triggers the usual drift pause, with explicit retarget available (D4).

### 2.8 Linking a local review to its PR (A6)

On sync, only a local base-ref review probes GitHub for the branch's open PR.
Review scopes `.`, `working`, and `staged` stay local (D1). Linking uses the
`origin/<baseRefName>` label. When both addresses are identical, promote the
session in place and skip the copy. A link between distinct addresses:

1. Fetches the PR snapshot first, as today, so a network failure changes
   nothing.
2. Resolves the target identity (same repo key and branch, new label).
3. Takes `threads.lock` then `viewed.lock` on the source and the target,
   ordered by review-dir path bytes so two Ava Review processes cannot
   deadlock.
4. Copy-merges `threads.json`: target threads stay in order; source threads
   whose ID is absent are appended; an identical duplicate is dropped; a
   divergent duplicate keeps the target copy and adds a warning naming the ID.
   Messages are never renumbered. When the base changes, a copied LEFT line
   or range anchor becomes outdated if its snapshot cannot be verified at
   the same lines on the new base, including when the snapshot is absent
   (D2). Read target-side Git data before acquiring the store locks.
5. Copy-merges `viewed.json`: per path, the entry with the newer `updatedAt`
   wins (the target on a tie); target key order is kept and new keys are
   appended.
6. Validates both resulting documents, writes the target atomically, and
   leaves the source canonical files untouched.
7. Carries the private state forward into the target `.ava-review/`
   (section 3), updates the PR index, and releases the locks.
8. Runs the first `apply_pull` against the target, which promotes local
   `VIEWED` entries (section 5.6).

Retarget after drift (B12) runs the same steps from the pinned identity to the
observed one. Today's ID renumbering in `session/link.rs` is removed.

### 2.9 PR index (A7)

`<state-root>/.ava-review/prs/<owner>/<repo>/pr-<n>.json`, with GitHub's owner
and repository lowercased, is a private v1 envelope:
`{ "version", "reviewDir", "worktree", "repoKey", "branch", "comparison", "updatedAt" }`.
A session writes it under its own lock when it opens, links, or retargets a
PR review. `serve` derives the address from the Git checkout and verified PR
base metadata and never reads the index. `state-path --pr` and the CLI agent
commands' `--pr`/`--repo` fallback read it. A miss fails
with a message naming the worktree to run in and `--comparison`.

### 2.10 Entry points

| Entry point | Identity source |
| --- | --- |
| `ava-review serve --pr <n> --repo <o/r>` | Git probe in the worktree and label `origin/<baseRefName>` from verified metadata for the requested PR (section 2.7) |
| `ava-review serve --local [--comparison <c> \| --base <ref>]` | Git probe, label from the flag or section 2.5 |
| `ava-review local [--comparison <c> \| --base <ref>]` | Same; the JSON gains `comparison`, `scopeKind`, and `reviewDir` |
| `ava-review state-path [--comparison <c> \| --base <ref>]` | Git probe in the current worktree; prints the canonical review dir |
| `ava-review state-path --pr <n> --repo <o/r>` | PR index |
| `ava-review threads`, `reply`, `prepass-write` | The socket first (unchanged); with no daemon, the order in section 8.2 |
| `:AvaReview open`, `:AvaReview local [comparison]` | The engine's identity, shown in `SessionView.protocol.identity` |

On initial open, `ava-review local` attaches to an open PR only under
`Auto-detect`. Later sync may link a base-ref review (D1).

## 3. On-disk layout

```text
<state-root>/
├── .ava-review/
│   └── prs/<owner>/<repo>/pr-<n>.json      # A7 PR index (+ pr-<n>.lock)
└── <repo-key>/
    ├── .ava-review/
    │   └── legacy/<legacy-name>/           # B2 archived legacy directories
    └── <branch-key>/<scope-key>/
        ├── threads.json  threads.lock      # canonical, shared (M1)
        ├── viewed.json   viewed.lock       # canonical, shared (M1)
        ├── guide.json ...                  # skill artifacts, read-only here
        └── .ava-review/                    # B1 private, 0700
            ├── session.json  session.lock
            ├── github.json   github.lock
            ├── files.json    files.lock
            ├── threads-meta.json  threads-meta.lock
            ├── ui.json       ui.lock
            ├── rounds.jsonl  rounds.lock
            └── s.sock                      # or the existing short temp fallback
```

Legacy buckets that differ from `<repo-key>` (case-preserved `--repo`
owners, or the legacy `_local` worktree hash) get their own
`<bucket>/.ava-review/legacy/`.

### 3.1 Private envelopes (B1)

Each private JSON file is a versioned envelope starting at `version: 1` in its
new location. A missing or non-integer `version` is corrupt; a newer version is
refused and never overwritten. Each is written with the same lock and atomic
protocol as the canonical files (section 6).

| File | Holds | Replaces |
| --- | --- | --- |
| `session.json` | `pid`, `socket`, `agentSessionId`, `agentKind`, `worktree`, `pr` (with `baseSha`), `lastSyncedAt`, pinned `identity` | Legacy `session.json` v3 |
| `github.json` | `pendingReviewId`, `viewerLogin`, `nextTempId`, `idMap`, `agreedBodies`, GitHub `threads` cache, `queuedOps`, `mentionCandidates`, `queuedViewed`, `viewedHolds` (B9) | Legacy `github.json` v2 |
| `files.json` | Changed-file stats per path: `additions`, `deletions`, `status`, `previousPath`, `isLocalOnly` | The stats half of legacy `viewed.json` v1 |
| `threads-meta.json` | `nextRound`, and per thread ID: `dispatch` (`round`, `lastMessageId`), `promotedTo`, and `reactions` per message ID | Agent, promotion, and reaction fields of legacy `local.json` |
| `ui.json` | `collapsedDirs` | Legacy `local.json` `collapsedDirs` |
| `rounds.jsonl` | Append-only `AgentRound` log (`0600`) | Legacy `rounds.jsonl` |

Viewed state no longer lives in any private file: `viewed.json` (canonical)
is the only source of a file's viewed state. Legacy `localViewed` folds into
it.

### 3.2 Socket and daemon exclusivity

`s.sock` lives in `<review-dir>/.ava-review/` when the path fits the existing
96-byte budget, else in the existing per-process temp fallback, and is recorded
in the private `session.json`. A second `serve` for the same review dir refuses
to start when the recorded socket answers, as today.

## 4. Canonical threads

### 4.1 Mapping

| Ava Review wire field | `threads.json` v1 | Notes |
| --- | --- | --- |
| `Thread.id` | `id` | Opaque, never rewritten |
| `Thread.origin == "local"` | Implied | Every canonical thread is local |
| `Thread.anchor` | `anchor` | Section 4.3 |
| `Thread.state` | `state` | `open` or `resolved` |
| `Thread.outdated` | `outdated` | |
| `Thread.category` (new) | `category` | `comment`, `finding`, `explainer` |
| `Thread.severity` (new) | `severity` | Optional, `null` when absent |
| `Thread.agent` | Derived (section 4.5) | Not stored canonically |
| `Thread.promotedTo` | Private `threads-meta.json` | B7 |
| `Message.id`, `author`, `body` | Same | |
| `Message.authorRole` (new) | `authorRole` | `human` or `agent` |
| `Message.created`, `updated` | `createdAt`, `updatedAt` | RFC 3339 UTC `Z` on the wire for local messages |
| `Message.viewerDidAuthor` | Derived: `authorRole == "human"` | B5 |
| `Message.reactions` | Private `threads-meta.json` | B7 |
| `Message.sync`, `syncError`, `databaseId`, `recoverableBody` | None | GitHub-only, unchanged |

GitHub threads never enter `threads.json`. The session merges the canonical
threads with the private GitHub cache in memory to build every view, as today
(`origin` distinguishes them).

### 4.2 IDs (B4)

New threads and messages get `thr-<12 lowercase hex>` and
`msg-<12 lowercase hex>` from 6 bytes of `/dev/urandom`, regenerated on a
collision found under `threads.lock`. Imported legacy `loc-N` and `loc-m-N`
IDs stay verbatim. `is_forbidden_github_thread_target` keeps refusing
GitHub-shaped and `tmp-` IDs for agent replies.

### 4.3 Anchors (B8)

- Ava Review's `pr` anchor kind is M1 `diff` (`file: null`, `side: "RIGHT"`,
  null bounds). The Conversation view lists every canonical `diff` thread,
  including skill-written ones. The wire keeps the name `pr` for both origins
  so the plugin's anchor handling does not change.
- `file` anchors always carry `side` (`RIGHT` by default).
- `range` with `start == end` normalizes to `line`; `start > end` is refused.
- `commit` is the full `git rev-parse HEAD` OID for base-ref labels (local and
  PR) and `null` for `.`, `working`, and `staged`; a non-hex legacy value
  becomes `null`.
- `snapshot` holds the anchored lines of the anchored side, as today.
- Every write validates the complete document against the M1 invariants
  before it reaches disk.

Live re-anchoring (buffer extmarks through `updateLocalAnchors`, disk edits
through the worktree tick, head moves) may move any canonical thread on a
re-anchorable side, including threads a skill wrote. Each update is a
compare-and-set delta: under `threads.lock`, it applies only when the thread's
stored anchor still equals the anchor the computation started from; otherwise
the external edit wins and the session recomputes on the next tick. `staged`
reviews never re-anchor from disk.

### 4.4 Authorship (B5), category and severity (B6)

- Human messages written by Ava Review use `authorRole: "human"` and
  `author` = the GitHub viewer login when known (live or cached in the private
  `github.json`), else `$USER`, else `you`.
- Agent replies (`agentReply`) and pre-pass findings (`prepassWrite`) use
  `authorRole: "agent"` and the given author, default `agent`.
- A human-role message written by any tool counts as the reviewer's
  (`viewerDidAuthor: true`) for dispatch and counts.
- Ava Review's compose float always creates `category: "comment"` with no
  severity. `prepassWrite` creates `category: "finding"`; `PrepassFinding`
  gains optional `category` and `severity`, and an explicit field wins over a
  leading `[critical]`, `[high]`, `[medium]`, `[low]`, or `[nit]` body tag,
  which is otherwise parsed into `severity` and stripped from the body. Legacy
  import normalizes the same tag the same way.
- The plugin shows compact labels for the non-default categories,
  `finding · high` (severity when present) and `explainer`, in thread
  previews, the thread popup header, and conversation card headers; a
  `comment` thread shows no category label. A thread whose messages are all
  agent-authored shows its category label instead of an agent-state badge.

### 4.5 Derived agent state and private metadata (B7)

`threads-meta.json` stores, per thread ID: `dispatch` (`round` and the
`lastMessageId` that was sent), `promotedTo`, and `reactions` per message ID.
Agent state is derived on every read, so writes from any tool keep it right:

| Derived state | Rule |
| --- | --- |
| `answered` | The last message is `authorRole: "agent"` |
| `sent` (round N) | Open, last message human, and `dispatch.lastMessageId` equals the last message ID |
| `unsent` | Open, last message human, and no matching `dispatch` |
| None | Resolved threads are never dispatchable |

`localUnsentCount` counts `unsent` threads. Metadata for a thread or message
that has disappeared from `threads.json` is pruned on the next private write.

### 4.6 Operations as canonical deltas (C2)

| Operation | Delta under `threads.lock` |
| --- | --- |
| `comment` (local) | Create a thread |
| `reply` (local), `agentReply` | Append a message to an existing thread; a missing thread fails with "the thread was removed by another tool" |
| `editMessage` (local) | Replace `body`, set `updatedAt` |
| `deleteMessage` (local) | Remove the message; removing the last one removes the thread |
| `setResolved` (local) | Set `state` |
| `toggleReaction` (local) | Private `threads-meta.json` only |
| `promoteThread` | GitHub create, then private `promotedTo`; the canonical thread is unchanged |
| `prepassWrite` | Create finding threads in one write |
| `updateLocalAnchors`, disk and head-move re-anchoring | Compare-and-set anchor and `outdated` update |
| `refreshWorktree` renames | Rewrite `anchor.file` for affected threads and move `viewed.json` keys, one delta per file |
| `confirmSend` | Private `dispatch` records and `rounds.jsonl` only |

Thread order is preserved; new threads append. Ava Review never edits or
deletes a message an agent wrote except through an explicit reviewer action on
it.

## 5. Canonical viewed state

### 5.1 Content hash

`contentHash` follows the helper's `compute_disk_content_hash` for hashable
paths. The path must be a safe repo-relative path. When it does not exist following
symlinks (including a dangling symlink), the hash is `"deleted"`; when the
final component is a symlink, the hash is SHA-256 of the UTF-8 link target as
Python's `str(Path.readlink())` renders it (repeated slashes collapsed except
a leading `//`, `.` segments and a trailing slash dropped); otherwise it is
SHA-256 of the raw file bytes, in every scope (B13). Hashes are cached in
memory by `(dev, inode, size, mtime nanoseconds)` and recomputed only when
that fingerprint changes. Unhashable paths such as gitlinks or paths that
escape through a directory symlink get a null hash and a warning (D3). The
viewer never reads file bytes outside the worktree. Document this difference
from the reference helper in `docs/decisions.md`.

### 5.2 The view

A file's viewed state is its `viewed.json` entry (absent means `UNVIEWED`).
Counts, `additions`, `deletions`, `status`, and `previousPath` come from the
private `files.json`. Entries for files outside the current changed set are
never pruned and never counted.

### 5.3 Local toggles

`setViewed` writes the entries (`source: "local"`; `VIEWED` with the current
disk hash, `UNVIEWED` with `null`), then, in a linked session, enqueues and
sends the GitHub marks at once as today. Directory and multi-path toggles stay
one write and one `viewedChanged`.

### 5.4 Disk-hash dismissal and holds (B9)

On the 2 s worktree tick and before every pull, any `VIEWED` entry with a
non-null `contentHash` that differs from the current disk hash becomes
`DISMISSED` (`source: "local"`, the old hash kept, `updatedAt` now), as a
compare-and-set delta that applies only if the entry is unchanged since it was
read. In a linked session, the dismissal also records a private hold
(`viewedHolds[path] = { since, githubState }`) and sends nothing to GitHub,
which has no dismiss mutation. A pull that still reports `VIEWED` for a held
path leaves the local `DISMISSED`; the hold clears when GitHub reports
`DISMISSED` or `UNVIEWED` (Ava Review adopts it) or when the reviewer marks
the file `VIEWED` again.

### 5.5 Applying a GitHub pull (B10)

1. Run the disk-hash refresh (section 5.4), so offline edits become holds.
2. For each PR file with no queued mark and no hold, compare GitHub's state
   with the entry and write only when the state differs:
   - `VIEWED`: `VIEWED`, current disk hash, `source: "github"`.
   - `DISMISSED`: `DISMISSED`, prior hash kept (`null` when none),
     `source: "github"`.
   - `UNVIEWED`: `UNVIEWED`, `null` hash, `source: "github"`, only when an
     entry exists.
3. Drop queued marks for files the PR no longer changes from the private
   queue only.

All changes of one pull are one locked delta and one `viewedChanged`.

### 5.6 What reaches GitHub (B11)

- Ava Review's own toggles are enqueued as in section 5.3.
- On link (A6) and on linked open or sync, a `source: "local"` `VIEWED`
  entry with a non-null hash matching disk qualifies for promotion (queued
  mark). A known disk-hash mismatch becomes a dismissal with a hold. A null
  hash never qualifies for automatic matching-hash promotion. Preserve any
  previously queued local intent, even when the legacy entry's hash is null.
- A local-only file's `VIEWED` entry is promoted once the file appears in the
  PR's file list with a matching hash (replacing
  `promote_adopted_local_viewed`).
- In a linked session, an external write that changes a `source: "local"`
  entry (a skill's `viewed set` or `viewed refresh`) is enqueued like a local
  toggle when it is `VIEWED` or `UNVIEWED`, and becomes a hold without a
  mutation when it is `DISMISSED`. A `source: "github"` entry is never
  enqueued, whoever wrote it.

## 6. Concurrency and durability

### 6.1 Lock protocol

`review-store-fs` implements SPEC section 4 for every canonical and private
file:

1. Ensure the directory chain exists, creating each missing component with
   mode `0700`, and set the review dir and `.ava-review/` to `0700`.
2. Create `<stem>.lock` with `O_CREAT | O_EXCL | O_WRONLY` and mode `0600`,
   write `{"pid": <pid>, "createdAt": "<RFC 3339 Z>"}` and a newline, and
   `fsync` it.
3. On `EEXIST`, sleep starting at 25 ms, growing by 1.25 up to 50 ms, until
   5.0 seconds have passed. Once per acquisition, a lockfile whose `mtime` is
   older than 30 seconds is unlinked as stale and creation is retried.
4. A timeout fails with the lock path and the holder's `pid` and `createdAt`
   read from the payload.
5. Release unlinks the lock only while it is still this guard's file (device
   and inode match, as today's `local.lock` guard does). This is stricter than
   the helper's unconditional unlink and interoperates with it.

Locks are never held across a network call, a child process, or user input.
Lock order inside one process is: canonical before private, `threads.lock`
before `viewed.lock`, private locks by file name, and two review dirs by path
bytes.

### 6.2 Locked read-modify-write

Every canonical mutation is one `CanonicalStore` delta: lock, read the current
bytes, check the envelope (missing or non-integer `version` is corrupt, a newer
version is refused, an older one is invalid), validate, apply the delta in
memory without dropping or reordering unrelated entries, validate the result,
write atomically, record the written bytes' SHA-256, unlock, and return the
document. The session replaces its canonical model with that document, so a
write also absorbs any external change it found, and emits events for both.
The whole-snapshot `ReviewStore::save` never touches `threads.json` or
`viewed.json`.

`viewed.json` `files` keeps its on-disk key order through an order-preserving
deserializer (no new dependency): existing keys stay in place, new keys
append, and a duplicate key resolves to the last occurrence, as Python's
`json` does.

### 6.3 Atomic writes

Pretty UTF-8 JSON with a 2-space indent and one trailing newline goes to
`.<name>.<pid>.<12 hex>.tmp` beside the target (`O_EXCL`, `0600`), is flushed
and `fsync`ed, renamed over the target, and the directory is `fsync`ed best
effort. A failed write removes its temporary file.

### 6.4 Validation, corrupt files, and newer versions (C5)

`review-protocol` validators reproduce the M1 rules and the diagnostic
substrings in `fixtures/invalid_expectations.json` (for example
`duplicate thread id`, `safe repo-relative path`, `ISO-8601`,
`unknown field`, `version 2`). Timestamps are parsed narrowly: the M1 schema
pattern, a real calendar date, hours 00 to 23, minutes and seconds 00 to 59,
and offsets up to `23:59`. Accept schema-valid fractional seconds even when
Python 3.10 cannot parse that width. Write whole-second UTC timestamps for
cross-tool compatibility (D8).

When a canonical or private file is corrupt or newer, the session stays open,
keeps its last good copy (or an empty document when it never had one),
refuses every write to that file with an error naming the file and the fix
(upgrade Ava Review, or repair the file), shows a persistent entry in
`SessionView.protocol.warnings`, and keeps GitHub features working. Ava Review
never overwrites such a file.

### 6.5 Live reload (C3, C4)

- **Shared files:** a 500 ms protocol tick in the server poller stats
  `threads.json` and `viewed.json`. When `(dev, inode, size, mtime
  nanoseconds)` changes, it reads the bytes and compares their SHA-256 with
  the last bytes Ava Review wrote or loaded. Equal bytes update only the
  fingerprint (so its own writes never echo); different bytes are validated
  and replace the canonical model.
- **Worktree:** the existing 2 s tick keeps file digests, re-anchoring, and git
  status, and also runs disk-hash dismissal and identity drift checks.

| Change found | Event |
| --- | --- |
| Any canonical thread change | `threadsChanged` |
| A new agent-role message on a thread with a `dispatch` record | `agentReplied` (per thread) |
| New agent-authored `finding` threads | `agentPrepassWritten` with their count |
| Any viewed change | `viewedChanged` |
| Identity, drift, pause, or warning change | `protocolStateChanged` (new) |

Events from a reload flush to stdio at once, like socket-driven events today.

## 7. Agents and the M3 skills (C8, C9)

### 7.1 Invocation syntax

| Action | Claude Code | Codex |
| --- | --- | --- |
| Prepare | `/review-prep` | `$review-prep` |
| Critique | `/review-critique` | `$review-critique` |
| Respond | `/review-respond` | `$review-respond` |

Start the prompt with the native token, then give `--repo <worktree>` and
`--comparison <comparison>` and, for Respond, the selected thread IDs.
This matches the approved M4 design's native tokens and explicit targeting
(D7). Verify that a cold-start Claude positional prompt invokes the slash
skill. If it does not, launch without an initial prompt and deliver the
slash prompt through the ready terminal (D6). Verify that injected Codex
skill mentions resolve and submit.

### 7.2 Respond (`:AvaReview send`, `gS`, popup `s`)

The prompt starts with the skill invocation and then states, explicitly:

- the repository (`--repo <worktree>`), the effective comparison label
  (`--comparison <label>`), and the review dir;
- "handle only these thread IDs", followed by the selected IDs (the M3
  respond contract handles only named IDs that are open with a human last
  message, and reports the rest);
- today's inline thread context (anchor label, snapshot, prior messages, new
  comment);
- the git policy line for the label (section 7.5);
- the fallback: if the `review-respond` skill is unavailable, run
  `ava-review guide` and reply to each ID with `ava-review reply <id> --body "..."`.

When popup `s` targets a thread whose latest message is from the agent,
refuse dispatch with a hint to reply first (D5).

The agent's replies may arrive through the helper (`threads reply`, detected by
the 500 ms tick) or through `ava-review reply` (socket); both derive
`answered` and emit `agentReplied`.

### 7.3 Critique (`:AvaReview prepass`)

`review-critique` runs as a local-diff target in the current worktree with the
same explicit `--repo` and `--comparison`, and the prompt forbids its
pull-request target flow (no `review/pr-<n>` worktree), because the review
worktree already holds the PR head. Fallback: `ava-review guide` and
`ava-review prepass-write`. New finding threads raise `agentPrepassWritten`.

### 7.4 Prep (`:AvaReview prep`, palette only)

A new palette command, "Prepare Review Guide [prep]", with helper text "Ask
the coding agent to write the guide, summary, test plan, and explainers for
this review.", dispatches `review-prep` Prepare mode with the explicit
`--repo` and `--comparison`. It has no keybinding (no new `<leader>` or editor
shortcut). It uses a new stdio-only RPC `preparePrep` and the round kind
`prep`, confirmed through `confirmSend` like `prepass`. Ava Review does not
render what it produces (M6).

### 7.5 Commit policy (C9)

Prompts state the M3 default for the effective label: a base-ref label
(including `origin/<baseRefName>`) runs checks and creates one focused local
commit; `.` and `working` leave edits unstaged; `staged` stages the round's
files without committing. A caller instruction may override it, and every
prompt says never push, never merge, and never touch GitHub. This replaces
today's "never commit" wording for unlinked local reviews; the conflict
resolution prompt is unchanged.

### 7.6 Agent environment and guide

The agent terminal keeps `AVA_REVIEW_SOCKET` and `AVA_REVIEW_PR` and gains
`AVA_REVIEW_DIR` for orientation and `AVA_REVIEW_COMPARISON` for orientation
and offline CLI lookup (D9). Prompts always state the effective comparison.
`ava-review guide` is rewritten to describe the shared review
directory, the three skills, explicit `--repo` and `--comparison`, the commit
policy table, and the `ava-review reply` and `prepass-write` fallbacks.

## 8. Socket, CLI, and RPC compatibility (C10)

### 8.1 Socket

The allowlist stays `snapshot`, `threads`, `agentReply`, `prepassWrite`, with
compatible request shapes. `PrepassFinding` accepts optional `category` and
`severity`. `agentReply` and `prepassWrite` become canonical deltas. Results
gain only additive fields. Refusals (`-32600` for any other
method, `-32000` for GitHub thread targets) are unchanged.

### 8.2 CLI

| Command | Change |
| --- | --- |
| `local`, `serve --local`, `state-path` | Gain `--comparison <c>` with M1 vocabulary. `--base <ref>` stays as a base-ref alias (`HEAD` becomes `.`). Both together is a usage error (exit `2`). |
| `threads`, `reply`, `prepass-write` | Socket first, unchanged. With no daemon, resolve using explicit `--comparison` with the worktree or explicit `--pr`/`--repo` with the PR index. Without explicit targeting, try `AVA_REVIEW_COMPARISON` with the current worktree, then `AVA_REVIEW_PR` with the PR index, then the default comparison for the current worktree. `AVA_REVIEW_DIR` is informational. Read or write `threads.json` under `threads.lock` and `threads-meta.json` under its own lock. |
| `state-path` | Prints the canonical review dir; `--pr`/`--repo` reads the PR index; `--local` stays accepted as the worktree default. |

Every new flag is registered in the Rust palette schema
(`crates/ava-review/src/tui_schema/`) with a label, helper text, smart
default, and discriminant-first steps, and the Neovim `local` command's base
step becomes a discriminant-first comparison step: `Auto-detect`, `Base ref`
(text, default from section 2.5), `Uncommitted vs HEAD [.]`, `Unstaged vs
index [working]`, and `Staged vs HEAD [staged]`. As today, only `Auto-detect`
attaches to an open PR when the review opens. On sync only base-ref reviews
can link (D1).

### 8.3 RPC protocol 15

| Change | Shape |
| --- | --- |
| `SessionView.protocol` | `{ identity: { reviewDir, repoKey, branchKey, scopeKey, branch, comparison, scopeKind }, isPaused, drift?: { kind, pinned, observed }, warnings: [{ file?, message }] }` |
| `SessionView.localContext` | Gains `comparison` and `scopeKind` |
| `Thread`, `ThreadPreview` | `category`, `severity` (local threads only) |
| `Message` | `authorRole` (local threads only) |
| `PrepassFinding` | Optional `category`, `severity` |
| `FileDiffView` | `currentText` and `isIndexSide` for `staged` |
| New requests | `retargetReview` (stdio only), `preparePrep` (stdio only) |
| `AgentRoundKind` | Adds `prep` |
| New event | `protocolStateChanged` |

`PROTOCOL_VERSION` in `crates/review-rpc/src/protocol.rs` and
`M.PROTOCOL_VERSION` in `lua/ava-review/rpc.lua` move to 15 together.

## 9. Neovim plugin

- **Comparison step and argument:** `:AvaReview local [comparison]` accepts
  `.`, `working`, `staged`, or a ref, with completion of the three keywords.
- **Staged buffers:** `ava-review://index/<path>` read-only buffers carry the
  overlay and threads; `gf` opens the worktree file without an overlay.
- **Badges:** category and severity labels (section 4.4) in
  `ava-review.render.threads`, the popup, and `card_header.lua`.
- **Drift and warnings:** while drifted, the sidebar shows a persistent
  `paused` line under the title naming the pinned and observed identity, and
  `statusline()` shows `paused`; each protocol warning shows as a persistent
  sidebar line and raises one warning toast when it first appears.
- **Retarget:** "Retarget Review to Current Branch [retarget]", visible in the
  palette only while `drift` is set, calls `retargetReview`.
- **Prep:** section 7.4.
- **Agent environment:** `AVA_REVIEW_DIR` and `AVA_REVIEW_COMPARISON` in
  `create_agent_env_from_session`.
- **Unchanged:** keybindings (no new defaults), view-mode and crash-log paths
  (B3), the multi-tab `ReviewCore` model.

Both palette schemas keep their completeness tests green for the new
commands, steps, and flags.

## 10. Legacy migration (B2)

- **Sweep:** on every `serve` start, before opening the store, the session
  scans the legacy buckets that could hold its old state
  (`<state-root>/<owner>/<repo>` as `--repo` names it and lowercased, the
  origin-inferred `<owner>/<repo>`, and the legacy `_local/<slug>-<worktree
  hash>` bucket). A child directory is legacy when it holds legacy envelopes
  (`session.json` v1 to v3, `github.json` v1 or v2, `local.json` v1, or the
  legacy `viewed.json` list shape) and no scope subdirectories. A legacy
  directory is archived by a same-filesystem rename into
  `<bucket>/.ava-review/legacy/<name>/` only when it is verified inactive: its
  recorded socket does not answer and its recorded `pid` is not alive. Nothing
  is ever deleted. The archive keeps M1 `cleanup --apply` from deleting unsent
  local threads or queued GitHub operations.
- **Import on first match:** when a PR (`pr-<n>`) or local branch (the legacy
  `local-<slug>-<hash>` name) is opened, its archived directory is imported
  once, idempotently, recording `imported.json` (`version`, target
  `reviewDir`, `importedAt`) in the archive:
  - local threads to `threads.json` (IDs kept, `authorRole` from
    `viewerDidAuthor`, Unix-second timestamps to RFC 3339, `pr` to `diff`,
    `category: "comment"` except agent-only pre-pass threads, which become
    `finding` with the normalized severity), deduplicated by ID;
  - agent state, `promotedTo`, reactions, and `nextRound` to
    `threads-meta.json`; `rounds.jsonl` appended to the private log;
  - `localViewed` and queued viewed marks to `viewed.json` as
    `source: "local"` entries with `contentHash: null`, and the queued marks
    and `queuedOps` to the private `github.json` (queued intents preserved);
  - the GitHub registry, agent session ID and kind, and `collapsedDirs` to
    their private files;
  - legacy changed-file stats and GitHub-synced viewed states are not
    imported: the first sync rewrites them (section 5.5).
- A legacy file with a newer version than this build knows stops the import
  with a warning and leaves the archive untouched.

## 11. Testing

### 11.1 Vendored fixtures (C7)

`crates/review-protocol/tests/fixtures/review-protocol-v1/` holds
byte-identical copies of the M1 `schemas/*.schema.json`,
`fixtures/paths.json`, `fixtures/invalid_expectations.json`, and
`fixtures/{threads,viewed,guide}/{valid,invalid}/*.json`, with:

- `PROVENANCE.md`: the upstream package path, the commit in "Normative
  upstream sources", and the rule that these files are never edited by hand;
- `manifest.sha256`: one line per file, checked by a test that fails on any
  byte change or on a file missing from or extra to the manifest;
- `scripts/review-protocol/sync-fixtures.sh <avandar-checkout>`: a manual,
  local script that recopies the files and regenerates the manifest.

### 11.2 Standalone Rust tests

| Area | Crate | Proves |
| --- | --- | --- |
| Paths | `review-protocol` | Every `slugifyCases`, `originUrlCases`, and `reviewPathCases` vector in `paths.json`, the XDG absolute and relative rule, the `.git` basename rule, `pdfName` and `scopeSlug` |
| Schemas | `review-protocol` | Every valid fixture passes and every invalid fixture fails with its expected substring; `guide.json` coverage of duplicates and unsafe paths |
| Schema parity | `review-protocol` (dev only) | The vendored Draft 2020-12 schemas accept every valid fixture with format checking enabled. Invalid fixtures fail at the layer defining the rule: the schema for structural constraints, or the Rust validator for extra invariants such as uniqueness across IDs, groups and paths. |
| Timestamps and paths | `review-protocol` | Narrow RFC 3339 acceptance and refusal; safe-path refusal of `\`, NUL, CR, LF, `.`, `..`, `.git` in any case |
| Address probing | `review-workspace-git` | Temp repositories: linked worktrees share the common-dir key; `--short=12` detached and unborn branches; an ambiguous branch name reproduces `symbolic-ref --short`; bare-repo naming; non-UTF-8 refusal (Linux only, where the filesystem allows it) |
| Locks | `review-store-fs` | `0600` lock with the JSON payload; contention times out at 5 s naming the holder; a 31-second-old lock is evicted once; a foreign lock written as the helper writes it is honored; release never unlinks another holder's lock |
| Atomic writes | `review-store-fs` | `0600` files in `0700` dirs, no leftover `.tmp`, a newer version never overwritten, key order kept |
| Concurrency | `review-store-fs` | Many threads and child processes appending threads and viewed entries through the store lose nothing |
| Deltas | `review-store-fs`, `review-core` contract | Each `CanonicalStore` operation, compare-and-set re-anchoring losing to an external edit, removed-thread errors |
| Live watcher | `review-store-fs`, `review-rpc` | An external write is detected within the tick and emits the right events; Ava Review's own write does not echo; two writes within one mtime granularity are still detected by size, inode, or hash |
| Viewed | `review-core` | Hash matrix (`deleted`, dangling symlink, symlink target normalization, raw bytes in every scope), holds, the pull matrix of section 5.5, promotion and the B11 enqueue rules |
| Identity | `review-core` | Pinning, drift pause and refusal messages, `retargetReview`, link copy-merge with divergent duplicates |
| Migration | `ava-review` integration | Legacy fixture directories are archived only when inactive, imported once, and keep queued intents and null hashes |
| CLI | `ava-review` integration | `threads`, `reply`, `prepass-write` fallbacks under `threads.lock`; `state-path` from the worktree and from the PR index; flag conflicts exit `2` |

### 11.3 Lua specs

The fake engine moves to protocol 15 and covers the comparison step, staged
index buffers, category and severity labels, drift display, the `retarget`
and `prep` palette commands and their executability predicates, and the agent
environment. `tests/lua/shortcut_conventions_spec.lua` stays green because no
default keybinding is added.

### 11.4 Dependencies (C6)

- `sha2` (RustCrypto) at runtime for content hashes and byte fingerprints,
  justified in `docs/architecture.md` and `docs/decisions.md`.
- A Draft 2020-12 JSON Schema validator with format checking as a
  dev-dependency of `review-protocol` only (for example the `jsonschema`
  crate), pinned to an exact version in the implementation plan.
- No `chrono`, `time`, `notify`, `rand`, or `indexmap`: the existing
  `format_unix_seconds_to_iso8601` moves into `review-protocol`, randomness
  reads `/dev/urandom`, and key order uses a small deserializer.

## 12. Documentation (C11)

| File | Update |
| --- | --- |
| `docs/architecture.md` | The `review-protocol` crate, changed crate rows, the on-disk layout replacing "State on disk", the two ticks, the `CanonicalStore` port, `sha2` |
| `docs/protocol.md` | Version 15 changes, socket notes, new requests and event, versioning history entry |
| `docs/decisions.md` | Protocol adoption, exact addressing, scopes, pinning and retarget, private layout, legacy archive, viewed holds, `sha2`, and M4-compatible skill prompt templates. Amend the entries about versioned state files and the socket fallback. |
| `README.md` | Where review state lives, comparisons, the three skills, the commit policy, migration of existing state |
| `ava-review guide` text | Section 7.6 |
| `AGENTS.md` (also read through its `CLAUDE.md` symlink) | A short binding rule: canonical `threads.json` and `viewed.json` are shared with other tools and are written only through the locked `CanonicalStore`; vendored protocol fixtures are never edited by hand |

## 13. Approved signoff decisions

| ID | Decision |
| --- | --- |
| D1 | Auto-link on initial open only in Auto-detect. Later sync links base-ref local reviews only. |
| D2 | On copy-merge across bases, mark a copied LEFT line or range thread outdated when its snapshot is absent or fails verification against the new base. |
| D3 | Unhashable paths can be marked viewed with a warning and null hash. Null hashes do not auto-dismiss or qualify for matching-hash promotion. |
| D4 | Warn when opening a detached PR worktree. A head move triggers the normal drift pause. Use explicit retarget to resume. |
| D5 | Popup send requires a human last message. An answered thread must get a new human reply before dispatch. |
| D6 | Verify Claude cold-start slash dispatch. Use launch-then-deliver if a positional prompt does not invoke the skill. |
| D7 | Use M4's native slash and dollar tokens and explicit comparison and selected thread IDs. Document the syntax and templates in `docs/decisions.md`. |
| D8 | Accept schema-valid fractional seconds with calendar checks and emit whole-second UTC timestamps. |
| D9 | An explicit CLI target takes precedence over environment hints. Use `AVA_REVIEW_COMPARISON` in the offline fallback, and keep `AVA_REVIEW_DIR` informational. |

## 14. Risks and known limits

- **Two worktrees, one PR.** Review dirs are keyed by branch, so the same PR
  reviewed from two worktrees on different branches has two review dirs, two
  daemons, and two GitHub queues, as M1 addressing implies.
- **Fork clones.** The label `origin/<baseRefName>` names the fork's copy of
  the base branch; section 2.6 reports the gap instead of guessing a remote.
- **Socket paths.** Deep review dirs usually exceed the 96-byte budget, so
  most sockets live in the existing temp fallback.
- **Last-writer-wins per entry.** Two tools toggling the same file's viewed
  state race per entry; the lock prevents lost files, not lost intent.
- **Helper unlock.** The helper unlinks its lock unconditionally; a helper run
  that outlives the 30 second stale window could remove an Ava Review lock.
  Ava Review writes complete in milliseconds, so the window is theoretical.

## Acceptance criteria

- Every `paths.json` vector, valid fixture, and invalid fixture (with its
  expected diagnostic) passes in `review-protocol`, and the manifest test
  proves the vendored copies are byte-identical.
- For the same repository, branch, and explicit comparison,
  `ava-review state-path --comparison <c>` prints exactly what
  `review_store.py --comparison <c> resolve-dir --raw` prints.
- A thread or viewed mark written by `review_store.py` appears in an open
  review within one second without a restart, and one written by Ava Review
  is readable by `review_store.py` without validation errors.
- No `threads.json` or `viewed.json` write by Ava Review loses a concurrent
  write by another process.
- `send`, `prepass`, and `prep` prompts name the skill in each agent's
  native syntax with explicit `--repo`, `--comparison`, and (for respond)
  thread IDs, and the legacy `ava-review reply` and `prepass-write` paths
  still work over the socket and offline.
- Legacy `pr-<n>` and `local-*` state survives `review_store.py cleanup
  --apply` and imports once into the new layout.
- `just check` passes, both palette schema completeness suites pass, and the
  six documentation surfaces in section 12 match the shipped behavior.

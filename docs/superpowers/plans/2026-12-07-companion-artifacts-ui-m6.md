# Ava Review Companion Artifacts (Milestone 6a) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. The execution controller loads `super-wrapper` and chooses the execution strategy after plan signoff; this plan does not choose it.

**Goal:** Let a reviewer read every file `review-prep` prepared (the structured diff guide with live viewed and open-thread badges, `guide.md`, `summary.md`, `test-plan.md`, `walkthrough.md`, and the exact walkthrough PDF) from inside an Ava Review session, read-only, and move this repository's finishing process from `/diff-review` and `.difit/` to `review-prep` Prepare and the XDG review directory.

**Architecture:** `review-protocol` gains the strict typed `guide.json` decoder and the companion kinds and file names. `review-model` gains `CompanionView` and its parts, `Event::CompanionChanged`, and `IdentityView.pdfName`. `review-core` gains a read-only `CompanionStore` port (fake and shared contract), a session shell that polls it on the existing 500 ms protocol tick and rebinds it with the canonical store, and a pure presenter join of `guide.json` with the effective changed files and open threads. `review-store-fs` gains `FsCompanionStore` (lstat fingerprints, regular-file checks, a 1 MiB bound, UTF-8, never opening the PDF). `review-rpc` gains the stdio-only `companionDocument` request and moves to protocol 16. The Neovim plugin gains a pure Diff Guide renderer, Diff Guide and Markdown buffers, a PDF opener, an optional sidebar row, six palette actions, tab cloning of the new buffers, and event handling.

**Tech Stack:** Rust edition 2024 workspace (existing `serde`, `serde_json`, `anyhow`, `sha2`, `tempfile`; existing lockfile `libc` for Unix open flags only), Neovim 0.11 Lua, headless Neovim specs (`./scripts/test-lua.sh`), `just check`, `just build`.

**Spec:** [`docs/superpowers/specs/2026-12-07-companion-artifacts-ui-m6-design.md`](../specs/2026-12-07-companion-artifacts-ui-m6-design.md) (approved for Stage 3, uncommitted until Task 1). Section numbers such as "spec 3" and decision IDs such as "A4" or "B1" below refer to it.

**Original base:** `bdfa8260062bfb9d65a24a8258476c9e930e9ff0` on `main`. **Final branch:** `feat/companion-artifacts-ui-m6`.

**Normative upstream (read-only):** the `avandar` checkout selected through `AVANDAR_CHECKOUT` at `develop` commit `cf5447e1f820e4994422474a5c03fc10b0336a74`: `agent-skills/public-skills/review-protocol/` (SPEC section 1.5, schemas, fixtures) and `agent-skills/public-skills/skills/review-prep/` (`contracts/artifacts.md`, `contracts/guide.md`, `modes/prepare.md`, `modes/walkthrough.md`, `scripts/save-artifact.py`, `scripts/render-pdf.py`). Never edit that checkout.

---

## Global Constraints

- **Scope:** Implement exactly the approved spec plus the approved refinements below. Ava Review never writes, renames, repairs, creates, or deletes any companion file or directory. `:AvaReview prep` stays Prepare only (A5). No new prep mode. No new `ava-review` CLI subcommand and no change to the Rust CLI palette schema.
- **Sidebar unchanged:** No change to the sidebar tree, its rows, keys, filter, collapse rules, or next-file order. The only sidebar addition is the optional `🧭 Diff guide` row (A1). The existing M5 sidebar counts (`FileRow.threads` and `FileRow.localThreads`, open and resolved) stay exactly as they are; only the guide uses open-only local and PR counts.
- **No guide viewed toggle:** The Diff Guide binds only `<CR>`, `o`, `?`, and `q`; it never sends `setViewed` (B3).
- **Bounds and safety:** `MAX_TEXT_BYTES = 1_048_576` (1 MiB) for every text kind, including `guide.json` (B1). A file of exactly 1,048,576 bytes is `ready`; 1,048,577 is `tooLarge`. Never follow a final symlink and never open a symlink, directory, FIFO, socket, or other non-regular file. The PDF is stat-only: never opened, never read, never listed or globbed; its path is exactly `<reviewDir>/pdfs/<pdfName>` from `ReviewIdentity`.
- **Literal Markdown:** Buffer text is exactly the `companionDocument` text. No asset scanning, link resolution, or rewriting; relative links and Mermaid fences stay source text (B2).
- **Watcher:** The companion poll runs inside the existing 500 ms protocol step in `review-rpc`'s ticker, under the same session lock, after `poll_protocol_state`. No new thread or timer.
- **Wire:** `PROTOCOL_VERSION = 16` in `crates/review-rpc/src/protocol.rs` and `M.PROTOCOL_VERSION = 16` in `lua/ava-review/rpc.lua`, changed together (Task 9). `companionDocument` is stdio only; the socket allowlist (`snapshot`, `threads`, `agentReply`, `prepassWrite`) does not change.
- **Release:** The workspace and plugin version move from `0.10.0` to `0.11.0` (a user-visible addition, `docs/rules/rust.md`), with `Cargo.lock` and `lua/ava-review/init.lua` in the same commit (Task 9).
- **Dependency rule:** Only `review-store-fs` may add a direct Unix dependency on the existing locked `libc` package, exclusively for safe `OpenOptionsExt::custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)`. No `review-*` crate reaches Neovim, Lua, `cli-tui`, a UI crate, or `ava-review` (`cargo test -p ava-review --test dependency_rule`).
- **Neovim rules:** `M.defaults.keys` and `plugin/ava-review.lua` gain nothing; no new `<leader>` mapping; no new highlight group; `tests/lua/shortcut_conventions_spec.lua` stays green. Every new `:AvaReview` command is in the Lua schema with a label, `[id]`, helper text, and predicate.
- **Skills (A7):** `skills-lock.json` stays byte-identical to the original base. Never create or edit anything under `.agents/`, `.claude/skills/`, `.cursor/skills/`, `.opencode/`, or `.codex/`. `just skills-install` may run before reviews; if it rewrites `skills-lock.json` without a content change, restore it with `git checkout -- skills-lock.json`. The skill swap to `review-prep`, `review-critique`, and `review-respond` is deferred until upstream publishes; it is only documented.
- **Legacy output (A8):** `.difit/` stays in `.gitignore` with the relabeled legacy comment.
- **Archive (B4):** Archive only the walkthrough Markdown. Never commit a PDF, `walkthrough-assets/`, `.difit/`, or anything else from the review directory.
- **Rust rules:** `docs/rules/rust.md`: no `unsafe`, clippy pedantic and nursery clean with `-D warnings`, pure decisions separated from IO, one module per file, about 400 production lines per file at most, `///` on every exported item, `anyhow` context at each layer.
- **Naming and size:** Functions at most 45 lines (Rust and Lua); `create*`, `build*`, `*From*`, `*To*` builders; descriptive names with auxiliary verbs; no abbreviations such as `val`.
- **Copy style:** No em dashes in code, comments, strings, docs, or commit messages.
- **TDD:** Red, then green, then refactor. Each task lists the failing test, the command that shows it failing, and the command that shows it passing.
- **Git:** Commit inside this worktree on `feat/companion-artifacts-ui-m6` with explicit paths (never `git add -A` or `git add .`). Never stage `skills-lock.json`, `.difit/`, generated skill directories, PDFs, or `target/`. Never push, open a PR, merge, publish, release, or edit the `avandar` checkout, and run no remote smoke test.
- **Builds:** Never run two cargo builds or test runs at once in this worktree.

## Review Focus

- **A swapped-in symlink or FIFO between the check and the read:** a file replaced by a symlink or FIFO after `symlink_metadata` must never be followed or block the tick; the read sees an identity mismatch and keeps the previous mark until the next tick (Task 5, `a_symlink_directory_or_fifo_is_unreadable_and_never_blocks` and `an_entry_swapped_after_the_check_is_not_trusted`).
- **A response from the previous review directory after retarget or link:** a `companionDocument` answer for the old directory that arrives after a `companionChanged` rebind must never paint into the new directory's buffer; buffers clear and refetch (Task 14, `a_rebind_invalidates_in_flight_requests_and_clears_old_text`).
- **Line endings and odd bytes in Markdown:** CRLF, no trailing newline, a NUL byte, and a 20,000-character line must reach the buffer unchanged, and a whole-buffer yank of a newline-terminated file equals its bytes (Task 11, `the_buffer_holds_exactly_the_document_text`).
- **Typed commands before the pin or after a crash:** `:AvaReview diff-guide`, `walkthrough`, and `walkthrough-pdf` while a PR review is still loading (no `companion`) or after the engine crashed give one clear toast, never a Lua error (Tasks 13 and 16).
- **A buffer or tab closed while a request is in flight:** a late `companionDocument` result for a wiped buffer or a closed tab is dropped without error (Tasks 11 and 14).

## File Structure

- **`crates/review-protocol`:** new `src/companion.rs` (kinds, file names, bound), new `src/documents/guide.rs`; modify `src/lib.rs`, `src/documents/mod.rs`, `src/codec.rs` (`decode_guide_bytes`), `src/identity.rs` (`companion_path`); new test `tests/companion.rs`.
- **`crates/review-model`:** new `src/companion_view.rs`; modify `src/lib.rs`, `src/protocol_view.rs` (`pdf_name`), `src/view/mod.rs` (`SessionView.companion`, `Event::CompanionChanged`); new test `src/view/tests/companion.rs`; modify `src/view/tests.rs`, `src/view/tests/protocol.rs`.
- **`crates/review-core`:** new `src/ports/companion.rs`, new `src/contract/companion.rs`, new `src/fakes/companion.rs`, new `src/fakes/review_dir.rs`, new `src/presenter/companion.rs` (+ `src/presenter/companion/tests.rs`), new `src/session/companion.rs`, new `src/session/companion_tests.rs`; modify `src/ports.rs`, `src/ports/review_dir.rs` (`ProtocolPorts.companion`), `src/contract.rs`, `src/fakes.rs`, `src/presenter.rs`, `src/session/mod.rs`, `src/session/identity.rs`, `src/session/retarget.rs`, `src/session/identity_tests.rs`.
- **`crates/review-store-fs`:** move `src/canonical/fingerprint.rs` to new `src/fingerprint.rs`; new `src/companion/mod.rs`, new `src/companion/probe.rs`; modify `src/lib.rs`, `src/canonical/mod.rs`; new test `tests/companion_store.rs`.
- **`crates/review-rpc`:** modify `src/protocol.rs`, `src/server.rs`, `src/params.rs` (+ `src/params/tests.rs`), `src/server/ticker/mod.rs`, `src/socket/tests.rs`, `tests/serve.rs`; new `tests/serve/companion.rs`.
- **`crates/ava-review`:** modify `src/commands/serve/mod.rs`, `src/tui_schema/tests/specs.rs`; new tests `tests/companion_serve.rs`, `tests/companion_interop.rs` (opt-in).
- **Lua:** new `lua/ava-review/companion/init.lua`, `lua/ava-review/companion/pdf.lua`, `lua/ava-review/companion/events.lua`, `lua/ava-review/render/guide.lua`, `lua/ava-review/views/guide.lua`, `lua/ava-review/views/companion_doc.lua`, `lua/ava-review/commands/schema/companion.lua`, `lua/ava-review/session/companion.lua`; modify `lua/ava-review/rpc.lua`, `lua/ava-review/init.lua` (`VERSION` only), `lua/ava-review/commands/schema/{init,predicates}.lua`, `lua/ava-review/commands/dispatch.lua`, `lua/ava-review/tui/context.lua`, `lua/ava-review/session/{init,events}.lua`, `lua/ava-review/session/clone/{snapshot,editor,init}.lua`, `lua/ava-review/render/panel/{init,header,file_row}.lua`, `lua/ava-review/views/panel/{init,navigation}.lua`, `lua/ava-review/views/cheatsheet.lua`, `tests/lua/fixtures/fake_engine.sh`.
- **Lua specs:** new `tests/lua/guide_render_spec.lua`, `guide_view_spec.lua`, `companion_doc_spec.lua`, `companion_pdf_spec.lua`; modify `panel_render_spec/*.lua`, `panel_view_spec/*.lua`, `palette_and_open_picker_spec/*.lua`, `command_spec/*.lua`, `cheatsheet_spec.lua`, `rpc_spec.lua`, `session_lifecycle_spec.lua`, `multi_tab_clone_spec.lua`.
- **Docs and process:** `docs/architecture.md`, `docs/protocol.md`, `docs/decisions.md`, `README.md`, `docs/review-protocol-roadmap-status.md`, `docs/skills.md`, `AGENTS.md` (read through its `CLAUDE.md` and `.cursor/rules/agents.mdc` symlinks), `.gitignore`, and the archived walkthrough under `docs/code-walkthroughs/`.

## Shared Test Commands

| Purpose | Command | Notes |
| --- | --- | --- |
| Focused Rust test | `cargo test -p <crate> --all-features <filter>` | Exits 0 on the untouched baseline even when the filter matches nothing |
| Full Rust tests | `cargo test --workspace --all-features` | `just test` |
| Strict lint | `cargo clippy --workspace --all-targets --all-features -- -D warnings` | `just lint` |
| Format check | `cargo fmt --all --check` | `just fmt-check`; fix with `just fmt` |
| One Lua spec | `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/<name>_spec.lua` | Prints `<name>_spec: ok` |
| All Lua specs | `./scripts/test-lua.sh` | `just test-lua` |
| Rust palette parity | `cargo test -p ava-review --all-features tui_schema` | |
| Lua palette parity | `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua` | |
| Everything | `just check` then `just build` | |

At the end of every task, run the focused tests, then `cargo test --workspace --all-features`, then the strict lint, then `cargo fmt --all --check`, and for any task that touches Lua, `./scripts/test-lua.sh`.

## Plan Decisions

These settle points the spec leaves open. Each is recorded in `docs/decisions.md` by Task 17.

| ID | Point | Decision |
| --- | --- | --- |
| P1 | No-follow and nonblocking open | Gate initial reads with `symlink_metadata`, then use safe Unix `OpenOptionsExt::custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)` behind the filesystem adapter's platform boundary. Validate a regular descriptor with the same identity before reading and unchanged metadata after the bounded read. Retry swaps on the next tick. Require the fixed `pdfs` parent to be a real directory before exposing its exact PDF path. |
| P2 | "Logged once per kind and status" (spec 8) | Surfaced once per status or message change through `ArtifactView.message` and the `companionChanged` event; generic crates still write nothing to stderr. |
| P3 | `guide.json` with invalid UTF-8 | It is a text kind: `unreadable` with `not valid UTF-8`, before JSON parsing. |
| P4 | `ArtifactView.message` text | `missing`: `not found`; `unreadable`: `not a regular file (symlink)`, `(directory)`, `(other)`, `permission denied`, `not valid UTF-8`, or the IO error; `tooLarge`: `larger than 1 MiB (<n> bytes)`; `invalid`: the decoder diagnostics; `newer`: `newer_version_message(v)`; `mismatch`: `prepared for comparison <guide> but this review compares <pinned>`. |
| P5 | `groups[].viewedCount` of a generated group | Counts viewed changed files like every group; only `reviewableCount` is 0. The renderer shows no count for a generated group. |
| P6 | `<files>` in the guide header | `#view.files`, the changed-file count the sidebar shows. |
| P7 | Promoted local threads | Counted by origin and state like every thread: an open promoted local thread counts as local and its GitHub copy as PR, matching the sidebar's origin split. |
| P8 | Opening a non-`ready` Markdown kind | `missing` (typed command only): error toast naming the path. Any other non-`ready` status: the buffer opens empty with the diagnostic as a virtual line and no request is sent. |
| P9 | Read-only after a crash | Opening a Markdown kind with no cached buffer reports read-only, like the conversation view; a cached buffer shows its text and a refresh warns once per core with `Review notes cannot refresh while the review is read-only; showing the last text.` The structured Diff Guide renders from the last view. |
| P10 | Virtual header above line 1 | After painting, every window showing a companion buffer with `topline == 1` gets `winrestview({ topfill = <header line count> })` so the header is visible. |
| P11 | Text splitting | `vim.split(text, "\n", { plain = true })`, dropping one final empty element when the text ends with `"\n"`. |
| P12 | Dispatch order | The six specs follow `conversation` in `create_command_specs()`: `diff-guide`, `guide-markdown`, `prep-summary`, `test-plan`, `walkthrough`, `walkthrough-pdf` (29 commands in all). |

---

### Task 1: Branch, baseline, and design commit

help-me-pick: implement L1 (hours=0.25 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Files:**
- Commit: `docs/superpowers/specs/2026-12-07-companion-artifacts-ui-m6-design.md`, `docs/superpowers/plans/2026-12-07-companion-artifacts-ui-m6.md`

The coordinating chat names the branch before this task: if it is still `jpsyx/companion-artifacts-ui-m6`, the coordinator runs `git branch -m feat/companion-artifacts-ui-m6` in this worktree. A worker never renames it. If the design commit already exists, verify its scope with `git log --stat bdfa8260062bfb9d65a24a8258476c9e930e9ff0..HEAD`, confirm the branch and a clean status, run Step 4, and skip Step 5.

- [ ] **Step 1: Confirm the starting point**

```bash
git rev-parse HEAD
git merge-base HEAD main
git status --short
```

Expected: `HEAD` and the merge base are both `bdfa8260062bfb9d65a24a8258476c9e930e9ff0`; status shows only `?? docs/superpowers/specs/2026-12-07-companion-artifacts-ui-m6-design.md` and `?? docs/superpowers/plans/2026-12-07-companion-artifacts-ui-m6.md`. Anything else: stop and report.

- [ ] **Step 2: Confirm the branch**

Run: `git branch --show-current`
Expected: `feat/companion-artifacts-ui-m6`. Otherwise report the mismatch to the coordinating chat and wait.

- [ ] **Step 3: Confirm the lockfile is untouched**

Run: `git --no-pager diff --exit-code bdfa8260062bfb9d65a24a8258476c9e930e9ff0 -- skills-lock.json`
Expected: exit 0.

- [ ] **Step 4: Record the green baseline**

Run: `just check && just build`
Expected: both exit 0. Otherwise stop and report the failing output before any change.

- [ ] **Step 5: Commit the approved design**

```bash
git add docs/superpowers/specs/2026-12-07-companion-artifacts-ui-m6-design.md docs/superpowers/plans/2026-12-07-companion-artifacts-ui-m6.md
git diff --cached --stat
git commit -m "docs: add milestone 6a companion artifacts design and plan"
```

Expected: exactly those two files are committed.

---

## Phase 1: Protocol and model

### Task 2: Strict guide documents and companion kinds in `review-protocol`

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** spec 1 (`review-protocol` row), spec 2 (kinds and paths), spec 4 first paragraph, B1, 9.1 "Guide decode".

**Files:**
- Create: `crates/review-protocol/src/companion.rs`, `crates/review-protocol/src/documents/guide.rs`, `crates/review-protocol/tests/companion.rs`
- Modify: `crates/review-protocol/src/lib.rs` (`pub mod companion;`), `crates/review-protocol/src/documents/mod.rs` (`pub mod guide;`), `crates/review-protocol/src/codec.rs`, `crates/review-protocol/src/identity.rs`

**Interfaces:**
- Produces:

```rust
// companion.rs
pub const MAX_TEXT_BYTES: u64 = 1_048_576;
pub const PDFS_DIR: &str = "pdfs";
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CompanionKind { GuideJson, GuideMarkdown, Summary, TestPlan, Walkthrough, WalkthroughPdf }
impl CompanionKind {
    pub const ALL: [Self; 6];              // declaration order
    pub const MARKDOWN: [Self; 4];         // GuideMarkdown, Summary, TestPlan, Walkthrough
    pub const fn is_text(self) -> bool;    // every kind but WalkthroughPdf
    pub const fn is_markdown(self) -> bool;
    pub const fn wire_name(self) -> &'static str;          // "guideJson", ...
    pub fn relative_path(self, pdf_name: &str) -> PathBuf; // "guide.json", "guide.md", "summary.md", "test-plan.md", "walkthrough.md", "pdfs/<pdf_name>"
}
// documents/guide.rs (serde camelCase + deny_unknown_fields on all three)
pub const GENERATED_GROUP_KIND: &str = "generated";
pub struct GuideDocument { pub version: u64, pub comparison: String, pub generated_at: String, pub groups: Vec<GuideGroup> }
pub struct GuideGroup { pub n: u64, pub kind: String, #[serde(default)] pub ticket: Option<String>, pub name: String, pub orient: String, pub files: Vec<GuideFile> }
impl GuideGroup { pub fn is_generated(&self) -> bool; }   // kind == "generated"
pub struct GuideFile { pub path: String, pub tag: String }
// codec.rs
pub fn decode_guide_bytes(bytes: &[u8]) -> DecodeOutcome<GuideDocument>;
// identity.rs
impl ReviewIdentity { pub fn companion_path(&self, kind: CompanionKind) -> PathBuf; } // review_dir.join(kind.relative_path(&self.pdf_name))
```

- [ ] **Step 1: Write the failing tests** in `crates/review-protocol/tests/companion.rs`

```rust
#[test]
fn every_valid_guide_fixture_decodes_to_a_typed_document() {
    // for each file in guide/valid: assert!(matches!(decode_guide_bytes(&bytes), DecodeOutcome::Document(_)))
    let DecodeOutcome::Document(guide) = decode_guide_bytes(&read("guide/valid/multi-group.json")) else { panic!("decodes") };
    assert_eq!((guide.comparison.as_str(), guide.groups.len()), ("develop", 2));
    assert_eq!(guide.groups[0].ticket.as_deref(), Some("AVA-412"));
    assert!(guide.groups[1].ticket.is_none() && guide.groups[1].is_generated());
    assert_eq!(guide.groups[1].files[0].path, "pnpm-lock.yaml");
}

#[test]
fn every_invalid_guide_fixture_fails_with_its_expected_substring() {
    // for (file, substring) in invalid_expectations.json["guide"]:
    //   Corrupt(message) must contain substring; Newer(v) maps to newer_version_message(v) and must contain it ("version 2").
}

#[test]
fn a_missing_or_fractional_version_and_unknown_fields_are_refused() {
    assert!(matches!(decode_guide_bytes(br#"{"comparison":"main","generatedAt":"2026-12-07T10:00:00Z","groups":[]}"#), DecodeOutcome::Corrupt(m) if m.contains("version")));
    assert!(matches!(decode_guide_bytes(br#"{"version":1.5,"comparison":"main","generatedAt":"2026-12-07T10:00:00Z","groups":[]}"#), DecodeOutcome::Corrupt(m) if m.contains("version")));
    assert!(matches!(decode_guide_bytes(br#"{"version":2,"comparison":"main","generatedAt":"2026-12-07T10:00:00Z","groups":[]}"#), DecodeOutcome::Newer(2)));
    // a group with "extra": 1 -> Corrupt containing "unknown field"; a group without "ticket" -> Document with ticket None
}

#[test]
fn companion_kinds_use_wire_names_and_review_directory_paths() {
    assert_eq!(serde_json::to_value(CompanionKind::TestPlan).unwrap(), serde_json::json!("testPlan"));
    let paths: Vec<PathBuf> = CompanionKind::ALL.iter().map(|kind| kind.relative_path("b--dot-walkthrough.pdf")).collect();
    assert_eq!(paths, ["guide.json", "guide.md", "summary.md", "test-plan.md", "walkthrough.md", "pdfs/b--dot-walkthrough.pdf"].map(PathBuf::from));
    assert!(!CompanionKind::WalkthroughPdf.is_text() && CompanionKind::GuideJson.is_text() && !CompanionKind::GuideJson.is_markdown());
    assert_eq!(MAX_TEXT_BYTES, 1_048_576);
}

#[test]
fn the_identity_names_the_exact_pdf_path() {
    // identity from create_review_identity_from_inputs(state, inputs with branch "feature/x", ".")
    assert_eq!(identity.companion_path(CompanionKind::WalkthroughPdf), identity.review_dir.join("pdfs").join(&identity.pdf_name));
    assert_eq!(identity.companion_path(CompanionKind::Summary), identity.review_dir.join("summary.md"));
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-protocol --all-features --test companion`
Expected: FAIL to compile (`unresolved import review_protocol::companion`, `decode_guide_bytes`).

- [ ] **Step 3: Implement** the interfaces above. `decode_guide_bytes` is `decode(bytes, DocumentKind::Guide, serde_json::from_value)`, so the envelope check and `validate/guide.rs` run before deserialization, exactly as for threads and viewed. Leave the vendored fixtures and `fixture_manifest.rs` untouched.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-protocol --all-features`
Expected: PASS, including the unchanged `document_conformance`, `schema_parity`, and `fixture_manifest` suites.

- [ ] **Step 5: Commit**

```bash
git add crates/review-protocol/src crates/review-protocol/tests/companion.rs
git commit -m "feat(protocol): decode strict guide documents and name companion artifacts"
```

---

### Task 3: Companion view models, `companionChanged`, and `pdfName`

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** spec 1 (`review-model` row), spec 2 statuses, spec 5 table (types and the event), 9.1 "RPC" (`companionChanged` serialization).

**Files:**
- Create: `crates/review-model/src/companion_view.rs`, `crates/review-model/src/view/tests/companion.rs`
- Modify: `crates/review-model/src/lib.rs`, `crates/review-model/src/protocol_view.rs`, `crates/review-model/src/view/mod.rs`, `crates/review-model/src/view/tests.rs` (`mod companion;`), `crates/review-model/src/view/tests/protocol.rs`, `crates/review-core/src/session/mod.rs` (`get_view_from_event`), `crates/review-core/src/presenter.rs` (`companion: None` in the literal), every other `SessionView { .. }` or `IdentityView { .. }` literal the compiler reports

**Interfaces:**
- Consumes: `review_protocol::companion::CompanionKind` (Task 2).
- Produces (all `#[serde(rename_all = "camelCase")]`, `Debug, Clone, PartialEq, Eq, Serialize, Deserialize`):

```rust
pub use review_protocol::companion::CompanionKind;
pub enum ArtifactStatus { Missing, Ready, Unreadable, TooLarge, Invalid, Newer, Mismatch }
pub struct ArtifactView {
    pub kind: CompanionKind, pub path: String, pub status: ArtifactStatus,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub message: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub size_bytes: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")] pub modified_at: Option<String>,
}
pub struct CompanionArtifacts { pub guide_json: ArtifactView, pub guide_markdown: ArtifactView, pub summary: ArtifactView,
                                pub test_plan: ArtifactView, pub walkthrough: ArtifactView, pub walkthrough_pdf: ArtifactView }
impl CompanionArtifacts { pub const fn get(&self, kind: CompanionKind) -> &ArtifactView; }
pub struct CompanionView { pub review_dir: String, pub has_any: bool, pub artifacts: CompanionArtifacts,
                           #[serde(default, skip_serializing_if = "Option::is_none")] pub guide: Option<GuideView> }
pub struct GuideProgress { pub viewed: usize, pub total: usize }
pub struct GuideFileView { pub path: String, pub tag: String, pub is_changed: bool, pub open_local_threads: usize, pub open_pr_threads: usize }
pub struct GuideGroupView { pub n: u64, pub kind: String, pub ticket: Option<String>, pub name: String, pub orient: String,
                            pub is_generated: bool, pub viewed_count: usize, pub reviewable_count: usize, pub files: Vec<GuideFileView> }
pub struct GuideView { pub comparison: String, pub generated_at: String, pub groups: Vec<GuideGroupView>,
                       pub not_in_guide: Vec<String>, pub no_longer_changed: usize, pub progress: GuideProgress }
pub struct CompanionDocument { pub kind: CompanionKind, pub path: String, pub text: String,
                               #[serde(default, skip_serializing_if = "Option::is_none")] pub modified_at: Option<String> }
// view/mod.rs
pub struct SessionView { /* existing */ #[serde(default, skip_serializing_if = "Option::is_none")] pub companion: Option<CompanionView> }
pub enum Event { /* existing */ CompanionChanged { kinds: Vec<CompanionKind>, view: Box<SessionView> } }
// protocol_view.rs
pub struct IdentityView { /* existing */ pub pdf_name: String }   // From<&ReviewIdentity> copies identity.pdf_name
```

- [ ] **Step 1: Write the failing tests** in `crates/review-model/src/view/tests/companion.rs`

```rust
#[test]
fn a_companion_view_serializes_camel_case_statuses_and_omits_absent_fields() {
    let json = serde_json::to_value(create_sample_companion_view()).unwrap(); // summary ready (12 bytes, modifiedAt), guideJson invalid with message, others missing, guide None
    assert_eq!(json["hasAny"], true);
    assert_eq!(json["artifacts"]["guideJson"]["status"], "invalid");
    assert_eq!(json["artifacts"]["testPlan"]["status"], "missing");
    assert_eq!(json["artifacts"]["summary"]["sizeBytes"], 12);
    assert!(json["artifacts"]["testPlan"].get("sizeBytes").is_none());
    assert_eq!(json["artifacts"]["walkthroughPdf"]["kind"], "walkthroughPdf");
    assert!(json.get("guide").is_none());
}

#[test]
fn a_guide_view_keeps_null_tickets_and_progress() {
    let json = serde_json::to_value(create_sample_guide_view()).unwrap();
    assert_eq!(json["groups"][1]["ticket"], serde_json::Value::Null);
    assert_eq!(json["groups"][1]["isGenerated"], true);
    assert_eq!(json["groups"][0]["files"][0]["openPrThreads"], 2);
    assert_eq!(json["progress"], serde_json::json!({ "viewed": 1, "total": 2 }));
    assert_eq!(json["noLongerChanged"], 3);
}

#[test]
fn the_companion_changed_event_carries_kinds_and_a_view() {
    let event = Event::CompanionChanged { kinds: vec![CompanionKind::GuideJson, CompanionKind::WalkthroughPdf], view: Box::new(create_empty_view()) };
    let json = serde_json::to_value(&event).unwrap();
    assert_eq!(json["type"], "companionChanged");
    assert_eq!(json["kinds"], serde_json::json!(["guideJson", "walkthroughPdf"]));
    assert!(json["view"].get("companion").is_none());
}

#[test]
fn identity_view_reports_the_pdf_name() {
    let json = serde_json::to_value(IdentityView::from(&sample_identity())).unwrap();
    assert_eq!(json["pdfName"], sample_identity().pdf_name);
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-model --all-features companion`
Expected: FAIL to compile (`cannot find type CompanionView`).

- [ ] **Step 3: Implement** the types, then run `cargo build --workspace --all-targets --all-features` and fix each compiler error: add `Event::CompanionChanged { view, .. }` to `get_view_from_event` in `crates/review-core/src/session/mod.rs` beside the other view-carrying arms, `companion: None` to `session_view` in `presenter.rs` and to every test `SessionView` literal, and `pdf_name` to every `IdentityView` literal.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-model --all-features && cargo test --workspace --all-features`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-model crates/review-core/src/session/mod.rs crates/review-core/src/presenter.rs
git status --short   # expect nothing else modified; the only literals at the base are in these files
git commit -m "feat(model): add companion views, the companionChanged event, and pdfName"
```

---

## Phase 2: Store, port, and session

### Task 4: `CompanionStore` port, memory fake, and shared contract

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** spec 1 (`review-core` port, fake, contract), spec 3 step 4 (what counts as a change), 9.1 "Port contract".

**Files:**
- Create: `crates/review-core/src/ports/companion.rs`, `crates/review-core/src/contract/companion.rs`, `crates/review-core/src/fakes/companion.rs`
- Modify: `crates/review-core/src/ports.rs` (`mod companion; pub use companion::{...}`), `crates/review-core/src/contract.rs` (`mod companion; pub use companion::{CompanionFixture, check_companion_store};`), `crates/review-core/src/fakes.rs` (`mod companion; pub use companion::MemoryCompanionStore;`)

**Interfaces:**
- Consumes: `CompanionKind`, `MAX_TEXT_BYTES` (Task 2).
- Produces:

```rust
// ports/companion.rs
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProbeStatus { Missing, Ready, Unreadable(String), TooLarge }
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArtifactProbe { pub path: PathBuf, pub status: ProbeStatus, pub size_bytes: Option<u64>, pub modified_at: Option<String> }
#[derive(Debug, Default)]
pub struct CompanionPoll {
    /// Kinds whose status, bytes (text kinds), or fingerprint (PDF) changed, in `CompanionKind::ALL` order.
    pub changed: Vec<CompanionKind>,
    /// The latest observation of every kind; empty while unbound.
    pub artifacts: BTreeMap<CompanionKind, ArtifactProbe>,
    /// `guide.json` bytes read on this poll, present only when `GuideJson` changed and is `Ready`.
    pub guide_bytes: Option<Vec<u8>>,
}
pub struct CompanionText { pub path: PathBuf, pub text: String, pub modified_at: Option<String> }
pub trait CompanionStore: Send {
    /// Points the store at a review directory, forgetting every mark; a no-op when `(review_dir, pdf_name)` is unchanged.
    fn bind_review_dir(&self, review_dir: &Path, pdf_name: &str);
    fn review_dir(&self) -> Option<PathBuf>;
    /// Observes every kind; the first poll after a (re)bind reports all six kinds as changed.
    fn poll(&self) -> CompanionPoll;
    /// Re-reads a text kind under the same checks and bound, never from a cache. Errors name the path and the reason.
    fn read_text(&self, kind: CompanionKind) -> Result<CompanionText>;
}
// contract/companion.rs
pub trait CompanionFixture { fn put(&self, kind: CompanionKind, bytes: &[u8]); fn remove(&self, kind: CompanionKind); }
pub fn check_companion_store(store: &dyn CompanionStore, fixture: &dyn CompanionFixture, review_dir: &Path, pdf_name: &str);
// fakes/companion.rs
#[derive(Debug, Clone, Default)] pub struct MemoryCompanionStore(/* Arc<Mutex<..>> */);
impl MemoryCompanionStore {
    pub fn put(&self, kind: CompanionKind, bytes: &[u8]);                    // into the bound directory
    pub fn put_in(&self, review_dir: &Path, kind: CompanionKind, bytes: &[u8]);
    pub fn remove(&self, kind: CompanionKind);
    pub fn fail(&self, kind: CompanionKind, message: &str);                 // poll reports Unreadable(message); read_text errors
}
impl CompanionStore for MemoryCompanionStore {}  impl CompanionFixture for MemoryCompanionStore {}
```

The memory fake applies the same rules as the filesystem: bytes over `MAX_TEXT_BYTES` are `TooLarge`, invalid UTF-8 in a text kind is `Unreadable("not valid UTF-8")`, a PDF is `Ready` whatever its bytes, re-putting identical bytes is not a change, and `read_text` refuses `WalkthroughPdf`.

- [ ] **Step 1: Write the contract and its failing test**

`check_companion_store` asserts, in order: unbound `poll()` has no artifacts and no changes, and `read_text(Summary)` errors; after `bind_review_dir`, the first poll reports all six kinds changed and `Missing`, with paths `review_dir.join(kind.relative_path(pdf_name))`; a second poll reports nothing; `put(Summary, b"- One line.\n")` then poll reports exactly `[Summary]`, `Ready`, `size_bytes == Some(12)`, and `read_text(Summary).text == "- One line.\n"`; putting the same bytes again reports nothing; `put(GuideJson, ..)` reports `[GuideJson]` with `guide_bytes == Some(bytes)`; `put(WalkthroughPdf, b"%PDF-1.7")` reports `[WalkthroughPdf]` and `Ready`, and `read_text(WalkthroughPdf)` errors; `remove(Summary)` reports `[Summary]` and `Missing`, and `read_text(Summary)` errors with a message containing the summary path; 1,048,576 bytes in `Walkthrough` is `Ready`, 1,048,577 is `TooLarge` and `read_text` errors containing `1 MiB`; `[0xff]` in `TestPlan` is `Unreadable` containing `UTF-8`; re-binding the same directory reports nothing; binding `review_dir.join("elsewhere")` reports all six kinds.

In `crates/review-core/src/fakes/companion.rs`:

```rust
#[test]
fn the_memory_store_passes_the_companion_contract() {
    let store = MemoryCompanionStore::default();
    crate::contract::check_companion_store(&store, &store, Path::new("/state/review"), "feature-x--dot-walkthrough.pdf");
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features companion_contract`
Expected: FAIL to compile (`cannot find trait CompanionStore`).

- [ ] **Step 3: Implement** the port types, the contract, and the fake.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-core --all-features the_memory_store_passes_the_companion_contract`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-core/src/ports.rs crates/review-core/src/ports/companion.rs crates/review-core/src/contract.rs crates/review-core/src/contract/companion.rs crates/review-core/src/fakes.rs crates/review-core/src/fakes/companion.rs
git commit -m "feat(core): add the read-only companion store port, fake, and contract"
```

---

### Task 5: `FsCompanionStore` with safe bounded reads

help-me-pick: implement L4 (hours=3 cause=known material=familiar stakes=high verified=yes)

High-risk: yes

**Spec coverage:** spec 2 (statuses), spec 3 (per-tick algorithm, every detected case, cost), spec 8 rows 1, 3, 4, 5, 7, B1, 9.1 "Companion store", acceptance "A symlinked companion file is refused", P1, P3, P4.

**Files:**
- Move: `crates/review-store-fs/src/canonical/fingerprint.rs` to `crates/review-store-fs/src/fingerprint.rs` (with `git mv`)
- Create: `crates/review-store-fs/src/companion/mod.rs`, `crates/review-store-fs/src/companion/probe.rs`, `crates/review-store-fs/tests/companion_store.rs`
- Modify: `crates/review-store-fs/Cargo.toml` and `Cargo.lock` (existing `libc` package as a Unix-only direct dependency, P1)
- Modify: `crates/review-store-fs/src/lib.rs` (`mod companion; mod fingerprint; pub use companion::FsCompanionStore;`), `crates/review-store-fs/src/canonical/mod.rs` (import from `crate::fingerprint`)

**Interfaces:**
- Consumes: `CompanionStore`, `ArtifactProbe`, `ProbeStatus`, `CompanionPoll`, `CompanionText`, `check_companion_store`, `CompanionFixture` (Task 4); `CompanionKind`, `MAX_TEXT_BYTES`, `timestamp::format_unix_seconds_to_rfc3339` (review-protocol).
- Produces:

```rust
// fingerprint.rs (crate-private; canonical behavior unchanged)
pub(crate) struct Fingerprint { file_type: std::fs::FileType, device: u64, inode: u64, size: u64, modified: (i64, i64), changed: (i64, i64) }
pub(crate) fn read_fingerprint(path: &Path) -> Result<Option<Fingerprint>>;          // follows links, as canonical does today
pub(crate) fn read_entry_fingerprint(path: &Path) -> std::io::Result<Option<(Fingerprint, Metadata)>>; // symlink_metadata; None for NotFound and NotADirectory (a missing or non-directory parent)
// companion/mod.rs
#[derive(Debug, Clone, Default)] pub struct FsCompanionStore(/* Arc<Mutex<State>> */);
impl FsCompanionStore { #[must_use] pub fn new_unbound() -> Self; }
impl CompanionStore for FsCompanionStore {}
// companion/probe.rs (one decision per function, unit-tested)
pub(super) enum ReadOutcome { Text { text: String, hash: [u8; 32] }, TooLarge(u64), Unreadable(String), Changed }
pub(super) fn read_regular_text(path: &Path, expected: &Fingerprint) -> ReadOutcome;
pub(super) fn describe_entry_kind(file_type: FileType) -> Option<&'static str>; // None for a regular file, else "symlink", "directory", or "other"
pub(super) fn modified_at_from_metadata(metadata: &Metadata) -> Option<String>;  // whole-second RFC 3339 UTC, None before the epoch
```

Per-kind poll algorithm (spec 3): `read_entry_fingerprint`; `NotFound` or a missing parent is `Missing`; another IO error is `Unreadable` (`permission denied` for `PermissionDenied`, else the error text); a non-regular entry is `Unreadable("not a regular file (<kind>)")` and is never opened; an unchanged fingerprint with a known previous probe reports nothing and reads nothing; the PDF first checks the fixed `pdfs` parent with `symlink_metadata`, requiring a real directory, then records the fingerprint and reports a change when the fingerprint or status changed; a text kind over `MAX_TEXT_BYTES` by its lstat size is `TooLarge` without reading; otherwise `read_regular_text` opens the file using the Unix-only safe flags from P1, requires `file.metadata()` to be a regular file with the lstat's `(dev, inode)`, reads at most `MAX_TEXT_BYTES + 1` bytes through `Read::take`, and requires the post-read size and times to equal the lstat's; any mismatch returns `Changed`, which keeps the previous mark untouched so the next tick retries (P1). A text kind is reported changed when its status or SHA-256 differs from its last mark. `read_text` runs the same lstat and `read_regular_text` path without touching the poll marks, and maps every non-`Text` outcome to an error naming the path and reason (`changed while it was being read; try again` for `Changed`).

- [ ] **Step 1: Write the failing tests** in `crates/review-store-fs/tests/companion_store.rs` (each builds a `tempfile::tempdir()` review dir; a `FsFixture` implements `CompanionFixture` by writing a sibling temp file and renaming it into place, creating `pdfs/` as needed)

```rust
#[test]
fn the_fs_store_passes_the_companion_contract() { check_companion_store(&store, &fixture, dir.path(), PDF_NAME); }

#[test]
fn text_kinds_report_ready_too_large_and_unreadable_at_the_bound() {
    // 1_048_576 bytes -> Ready; 1_048_577 bytes -> TooLarge; [0xff] -> Unreadable containing "UTF-8";
    // mode 0o000 -> Unreadable containing "permission denied"; guide.json with [0xff] -> Unreadable (P3)
}

#[test]
fn a_symlink_directory_or_fifo_is_unreadable_and_never_blocks() {
    // summary.md -> symlink to a readable file: Unreadable containing "symlink"; read_text errors
    // walkthrough.md as a directory: Unreadable containing "directory"
    // test-plan.md as a FIFO (Command::new("mkfifo")): poll runs on a spawned thread and answers within 2 s; Unreadable containing "not a regular file"
}

#[test]
fn an_entry_swapped_after_the_check_is_not_trusted() {
    // after a poll recorded summary.md, replace it by a symlink to other bytes: the next poll reports Unreadable("...symlink"), never the other bytes
    // (the unit test `read_regular_text_refuses_a_different_identity` in companion/probe.rs proves
    //  read_regular_text(path, &fingerprint_of_a_different_file) == ReadOutcome::Changed)
}

#[test]
fn the_pdf_is_stat_only() {
    // pdfs/<pdf_name> with mode 0o000 -> Ready (it is never opened); read_text(WalkthroughPdf) errors;
    // a symlinked PDF or symlinked pdfs directory -> Unreadable; another *.pdf in pdfs/ is never reported
}

#[test]
fn atomic_replace_in_place_rewrite_deletion_and_recreation_are_detected() {
    // each step polls and asserts changed == [Summary]
}

#[test]
fn a_same_size_rewrite_with_a_restored_mtime_is_detected() {
    // write "aaaa", poll; overwrite in place with "bbbb", restore the old mtime with File::set_times(FileTimes); poll -> [Summary]
}

#[test]
fn touch_and_chmod_without_a_byte_or_status_change_report_nothing() {
    // set_modified(now + 2 s) then poll -> changed empty; set_permissions(0o640) then poll -> changed empty
}

#[test]
fn a_missing_review_or_pdfs_directory_is_missing_and_cleanup_is_detected() {
    // bind to an absent dir: all Missing; create files: changed; remove_dir_all: every previously present kind is reported Missing
}

#[test]
fn read_text_rereads_fresh_bytes_under_the_same_checks() {
    // poll; rewrite summary.md; read_text(Summary).text is the new text before any further poll
}

#[test]
fn the_store_never_writes_into_the_review_directory() {
    // record (path, len, mtime) of every entry; run polls and read_text for each kind; the record is identical and no entry was added
}
```

Add unit tests in `companion/probe.rs` for `describe_entry_kind`, `modified_at_from_metadata`, the `read_regular_text` bound (exactly `MAX_TEXT_BYTES` is `Text`, one more byte is `TooLarge`), and `read_regular_text_refuses_a_different_identity`.
Capture regular-file metadata, then replace the entry with a symlink and separately a FIFO before calling the private open helper. Assert that neither returns text, the symlink fails at open, and the FIFO case returns within two seconds. The timeout guards against reintroducing a blocking open.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-store-fs --all-features --test companion_store`
Expected: FAIL to compile (`no FsCompanionStore in the root`).

- [ ] **Step 3: Move the fingerprint and implement**

Move the file with `git mv`, add the `file_type` field (`FileType` is `Copy + Eq`), keep `read_fingerprint`, `read_snapshot`, `mark_for_file`, and `FileMark` behavior identical for the canonical store, then implement `FsCompanionStore` and `probe.rs` as specified.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-store-fs --all-features`
Expected: PASS, including the unchanged `canonical_store`, `canonical_concurrency`, `protocol_durability`, and `private_store` suites.

- [ ] **Step 5: Commit**

```bash
git add Cargo.lock crates/review-store-fs/Cargo.toml crates/review-store-fs/src/lib.rs crates/review-store-fs/src/fingerprint.rs crates/review-store-fs/src/canonical crates/review-store-fs/src/companion crates/review-store-fs/tests/companion_store.rs
git commit -m "feat(store): watch companion artifacts with safe, bounded, read-only probes"
```

---

### Task 6: Session companion state, polling, rebinding, and documents

help-me-pick: implement L4 (hours=3 cause=known material=familiar stakes=high verified=yes)

High-risk: yes

**Spec coverage:** spec 3 (the tick inside the session, the guide cache, one event per tick, rebinding, drift), spec 4 (`mismatch` against the pinned label), spec 5 (`companionDocument` semantics), spec 7.6 scopes, spec 8 rows 2, 6, 7, A4, A6 of M5 (link), 9.1 "Session", P4.

**Files:**
- Create: `crates/review-core/src/presenter/companion.rs` (artifact views and guide classification only; the join comes in Task 7), `crates/review-core/src/presenter/companion/tests.rs`, `crates/review-core/src/session/companion.rs`, `crates/review-core/src/session/companion_tests.rs`, `crates/review-core/src/fakes/review_dir.rs`
- Modify: `crates/review-core/src/ports/review_dir.rs` (`ProtocolPorts.companion`), `crates/review-core/src/presenter.rs` (`mod companion;` and re-exports), `crates/review-core/src/session/mod.rs` (field, module, `view_with_status`), `crates/review-core/src/session/identity.rs` (`pin_identity` calls `bind_companion`), `crates/review-core/src/session/retarget.rs` (`refresh_retargeted_session` calls `bind_companion`), `crates/review-core/src/session/identity_tests.rs` (the `ProtocolPorts` literal), `crates/review-core/src/fakes.rs` (`mod review_dir; pub use review_dir::{FakeReviewDirectory, create_fake_protocol_ports};`), `crates/ava-review/src/commands/serve/mod.rs` (`companion: Box::new(FsCompanionStore::new_unbound())`)

**Interfaces:**
- Consumes: Tasks 2 to 5.
- Produces:

```rust
// ports/review_dir.rs
pub struct ProtocolPorts { pub canonical: Box<dyn CanonicalStore>, pub directory: Box<dyn ReviewDirectory>, pub companion: Box<dyn CompanionStore> }
// presenter/companion.rs (pure)
#[derive(Debug, Clone, PartialEq, Eq)] pub struct GuideProblem { pub status: ArtifactStatus, pub message: String }
pub fn classify_guide_bytes(bytes: &[u8], pinned_comparison: &str) -> Result<GuideDocument, GuideProblem>; // invalid, newer, or mismatch (P4)
pub fn create_artifact_view(kind: CompanionKind, probe: &ArtifactProbe, guide_problem: Option<&GuideProblem>) -> ArtifactView;
pub struct CompanionViewInput<'a> {
    pub review_dir: &'a Path, pub pdf_name: &'a str,
    pub probes: &'a BTreeMap<CompanionKind, ArtifactProbe>,
    pub guide: Option<&'a GuideDocument>, pub guide_problem: Option<&'a GuideProblem>,
    pub files: &'a [FileRow], pub tree: &'a [TreeRow], pub threads: &'a [Thread],
}
pub fn create_companion_view(input: &CompanionViewInput<'_>) -> CompanionView; // guide: None until Task 7
// session/companion.rs
impl ReviewSession {
    /// Polls companion artifacts once; emits one `CompanionChanged` naming exactly the changed kinds. A no-op before the pin.
    pub fn poll_companion_state(&mut self) -> Result<()>;
    /// Reads one Markdown kind fresh; errors before the pin, for a non-Markdown kind, and for any non-ready file, naming the path.
    pub fn companion_document(&self, kind: CompanionKind) -> Result<CompanionDocument>;
    pub(super) fn bind_companion(&mut self);
    pub(super) fn companion_view(&self, files: &[FileRow], tree: &[TreeRow]) -> Option<CompanionView>;
}
// fakes/review_dir.rs
#[derive(Debug, Clone, Default)] pub struct FakeReviewDirectory;   // state root /state, home /home/user, prepare is a no-op
pub fn create_fake_protocol_ports(canonical: &MemoryCanonicalStore, companion: &MemoryCompanionStore) -> ProtocolPorts;
```

Session rules: `CompanionState { review_dir: Option<PathBuf>, probes: BTreeMap<CompanionKind, ArtifactProbe>, guide: Option<GuideDocument>, guide_problem: Option<GuideProblem> }`. `bind_companion` binds the store to the pinned identity's `review_dir` and `pdf_name`, resets the state when the directory differs from the last bound one, then polls at once, so the first pin and every directory change emit one `CompanionChanged` naming all six kinds. `poll_companion_state` returns early without protocol ports or an identity, never checks drift, replaces the probes, and re-classifies `guide.json` only when `GuideJson` is in `changed` (bytes present: `classify_guide_bytes`; otherwise clear the guide and the problem). `view_with_status` sets `view.companion = self.companion_view(&view.files, &view.tree)` after the presenter runs, so every event view carries it.

- [ ] **Step 1: Write the failing tests**

In `crates/review-core/src/presenter/companion/tests.rs`:

```rust
#[test]
fn guide_bytes_classify_as_ready_invalid_newer_or_mismatch() {
    assert!(classify_guide_bytes(valid_guide("develop").as_bytes(), "develop").is_ok());
    assert_eq!(classify_guide_bytes(b"{", "develop").unwrap_err().status, ArtifactStatus::Invalid);
    assert_eq!(classify_guide_bytes(newer_guide().as_bytes(), "develop").unwrap_err().status, ArtifactStatus::Newer);
    let mismatch = classify_guide_bytes(valid_guide("develop").as_bytes(), "origin/main").unwrap_err();
    assert_eq!(mismatch.status, ArtifactStatus::Mismatch);
    assert!(mismatch.message.contains("develop") && mismatch.message.contains("origin/main"));
}

#[test]
fn artifact_views_carry_messages_sizes_and_has_any() {
    // Missing -> message "not found"; TooLarge -> "larger than 1 MiB"; a GuideProblem overrides Ready for GuideJson only;
    // has_any is false when every kind is Missing and true otherwise; paths are absolute strings
}
```

In `crates/review-core/src/session/companion_tests.rs` (sessions over `create_fake_protocol_ports` and the existing fakes):

```rust
#[test]
fn nothing_is_polled_or_shown_before_the_pin() {
    // ReviewSession::open(7, ..) before sync: view().companion is None; poll_companion_state emits nothing;
    // companion_document(Summary) errors containing "pinned"
}

#[test]
fn a_local_pin_reads_every_kind_for_each_scope() {
    // for comparison in [".", "working", "staged", "develop"]: open_local pins and polls at once;
    // view.companion.review_dir == identity.review_dir; every status Missing; has_any false;
    // artifacts.walkthrough_pdf.path ends with identity.pdf_name;
    // then companion.put(Summary, ..) and poll_companion_state: artifacts.summary.status == Ready and has_any
}

#[test]
fn a_pr_pin_reads_the_origin_base_directory() {
    // open(7) then sync(): companion present; review_dir is the origin/main identity's directory
}

#[test]
fn a_poll_emits_one_event_with_exactly_the_changed_kinds() {
    // put Summary and TestPlan; poll -> one CompanionChanged { kinds: [Summary, TestPlan] }; poll again -> no event
}

#[test]
fn guide_json_reports_invalid_newer_mismatch_and_ready() {
    // pinned "develop": a guide for "origin/main" -> guide_json Mismatch naming both; "{" -> Invalid; version 2 -> Newer; a valid "develop" guide -> Ready
}

#[test]
fn drift_does_not_stop_polling() {
    // set_branch_input("other"); poll_worktree_files (paused); put Summary; poll_companion_state -> CompanionChanged [Summary]
}

#[test]
fn retargeting_rebinds_and_names_every_kind() {
    // put Summary in the pinned directory; drift then retarget_review(): one CompanionChanged with all six kinds;
    // its view's review_dir is the new identity's directory and summary is Missing there (the old directory is no longer read);
    // put Summary again (now into the new directory) and poll: Ready
}

#[test]
fn linking_into_a_new_directory_rebinds_and_linking_in_place_does_not() {
    // local "develop" review, PR base "main": sync links, CompanionChanged names all six kinds
    // local "origin/main" review, PR base "main": sync links in place, no CompanionChanged
}

#[test]
fn companion_document_reads_fresh_text_and_refuses_other_kinds() {
    // Summary ready -> text and path; after put of new bytes without polling -> the new text
    // Missing kind -> error containing its path; GuideJson and WalkthroughPdf -> errors
}

#[test]
fn an_unreadable_kind_is_never_fatal() {
    // companion.fail(Summary, "permission denied"); poll Ok; artifacts.summary is Unreadable with that message
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features companion`
Expected: FAIL to compile (`no method named poll_companion_state`, missing `companion` field).

- [ ] **Step 3: Implement**

Order: (1) the pure `presenter/companion.rs` functions with their tests; (2) the `ProtocolPorts.companion` field, `FakeReviewDirectory`, `create_fake_protocol_ports`, the `identity_tests.rs` literal, and the `serve/mod.rs` wiring with `FsCompanionStore::new_unbound()`; (3) `session/companion.rs`, the `ReviewSession` field, `view_with_status`, and the two `bind_companion` call sites (end of `pin_identity`, and `refresh_retargeted_session` before it publishes `ProtocolStateChanged`).

- [ ] **Step 4: Run green**

Run: `cargo test -p review-core --all-features && cargo test --workspace --all-features`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-core/src crates/ava-review/src/commands/serve/mod.rs
git commit -m "feat(core): poll, rebind, and serve companion artifacts from the pinned review"
```

---

### Task 7: Guide-to-diff join with canonical viewed and open local and PR counts

help-me-pick: implement L3 (hours=1.5 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** spec 4 table and the paragraph after it, acceptance "Marking a file viewed anywhere ... updates the Diff Guide's badge and progress without a companion event", 9.1 "Join", P5, P7.

**Files:**
- Modify: `crates/review-core/src/presenter/companion.rs`, `crates/review-core/src/presenter/companion/tests.rs`, `crates/review-core/src/session/companion_tests.rs`

**Interfaces:**
- Consumes: Task 6.
- Produces: `pub fn build_guide_view(guide: &GuideDocument, files: &[FileRow], tree: &[TreeRow], threads: &[Thread]) -> GuideView;` and `create_companion_view` now sets `guide` to `build_guide_view(..)` exactly when the `GuideJson` probe is `Ready` and there is no `GuideProblem`.

Rules: a guide file `is_changed` when its path is a `FileRow.path`; viewed means `FileRow.viewed == ViewedState::Viewed`; open counts take threads with `state == ThreadState::Open` and `anchor.file == Some(path)`, split by `Origin::Local` and `Origin::Github`; `not_in_guide` walks `tree` rows with `file: Some(index)` and keeps paths no group names; `no_longer_changed` counts guide files outside the changed set; `progress` covers changed files in non-generated groups. `FileRow.threads` and `FileRow.local_threads` keep counting every thread.

- [ ] **Step 1: Write the failing tests** in `presenter/companion/tests.rs`

```rust
#[test]
fn groups_keep_guide_order_and_mark_changed_files() {
    let view = build_guide_view(&guide_with(&[("feature", &["src/b.rs", "src/a.rs", "gone.rs"]), ("generated", &["Cargo.lock"])]), &files, &tree, &[]);
    assert_eq!(paths_of(&view.groups[0]), ["src/b.rs", "src/a.rs", "gone.rs"]);
    assert_eq!(view.groups[0].files.iter().map(|file| file.is_changed).collect::<Vec<_>>(), [true, true, false]);
    assert_eq!(view.no_longer_changed, 1);
    assert_eq!((view.comparison.as_str(), view.generated_at.as_str()), ("develop", "2026-12-06T12:00:00Z"));
    assert_eq!(view.groups[0].n, 1);
}

#[test]
fn not_in_guide_follows_the_sidebar_tree_order() {
    // files z.rs, src/new.rs, a.rs (forge order); tree orders src/new.rs, a.rs, z.rs; guide names none -> not_in_guide == ["src/new.rs", "a.rs", "z.rs"]
}

#[test]
fn generated_groups_are_excluded_from_progress_and_reviewable_counts() {
    // feature: a.rs VIEWED, b.rs UNVIEWED; generated: Cargo.lock VIEWED
    // groups[0] viewed_count 1, reviewable_count 2; groups[1] is_generated, viewed_count 1, reviewable_count 0; progress {1, 2}
}

#[test]
fn dismissed_files_are_not_viewed_and_local_only_files_join_like_any_change() {}

#[test]
fn open_counts_split_local_and_pr_and_exclude_resolved_while_sidebar_counts_stay_whole() {
    // a.rs: github open, github resolved, local open, local resolved
    // guide file a.rs: open_pr_threads 1, open_local_threads 1; the FileRow for a.rs still reports threads 4, local_threads 2
}
```

In `session/companion_tests.rs`:

```rust
#[test]
fn viewed_changes_elsewhere_update_guide_progress_without_a_companion_event() {
    // local "." review with scope file src/a.rs; a valid "." guide naming src/a.rs; poll once
    // set_viewed("src/a.rs", true): the ViewedChanged view has guide.progress {1, 1}; no CompanionChanged was emitted
    // an external viewed.json write marking it UNVIEWED + poll_protocol_state: the ViewedChanged view has progress {0, 1}; no CompanionChanged
}

#[test]
fn thread_changes_update_open_counts_without_a_companion_event() {
    // comment_with_origin(line on src/a.rs, Local): the ThreadsChanged view's guide file has open_local_threads 1
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-core --all-features companion`
Expected: FAIL (`cannot find function build_guide_view`, then `guide` is `None`).

- [ ] **Step 3: Implement** `build_guide_view` (split helpers keep each function at or under 45 lines) and wire it into `create_companion_view`.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-core --all-features`
Expected: PASS, including the unchanged `presenter` tests for sidebar counts.

- [ ] **Step 5: Commit**

```bash
git add crates/review-core/src/presenter/companion.rs crates/review-core/src/presenter/companion/tests.rs crates/review-core/src/session/companion_tests.rs
git commit -m "feat(core): join the guide with viewed state and open local and PR threads"
```

---

### Task 8: `companionDocument`, the companion tick, and the composition root

help-me-pick: implement L3 (hours=2.5 cause=known material=familiar stakes=high verified=yes)

High-risk: yes

**Spec coverage:** spec 3 (inside the existing 500 ms step, after canonical events, flushed at once), spec 5 (`companionDocument`, stdio only, `-32000`, socket `-32600`), spec 8 rows 3 and 6, 9.1 "RPC" and "Composition", acceptance "within one second" and "writes nothing in the review directory".

**Files:**
- Modify: `crates/review-rpc/src/server.rs`, `crates/review-rpc/src/params.rs`, `crates/review-rpc/src/params/tests.rs`, `crates/review-rpc/src/server/ticker/mod.rs`, `crates/review-rpc/src/socket/tests.rs`, `crates/review-rpc/tests/serve.rs` (`mod companion;`)
- Create: `crates/review-rpc/tests/serve/companion.rs`, `crates/ava-review/tests/companion_serve.rs`

**Interfaces:**
- Consumes: `ReviewSession::{poll_companion_state, companion_document}` (Task 6), `create_fake_protocol_ports`, `MemoryCompanionStore` (Tasks 4 and 6).
- Produces:

```rust
// params.rs
/// The `kind` param of `companionDocument`: one of guideMarkdown, summary, testPlan, walkthrough; anything else is INVALID_PARAMS.
pub fn get_companion_kind_from_params(params: &Value) -> Result<CompanionKind, RpcError>;
// server.rs: "companionDocument" => to_value(&engine_result_to_rpc(lock(session)?.companion_document(kind))?)
// ticker/mod.rs
fn run_protocol_step(session: &Mutex<ReviewSession>); // one lock: poll_protocol_state, then poll_companion_state, errors ignored
```

- [ ] **Step 1: Write the failing tests**

`crates/review-rpc/src/params/tests.rs`: `companion_kind_accepts_only_markdown_kinds` (`summary` and `testPlan` parse; `guideJson`, `walkthroughPdf`, `"x"`, and a missing `kind` give `RpcError::INVALID_PARAMS`).

`crates/review-rpc/src/socket/tests.rs`: add `"companionDocument"` to the refused list in `allowlist_permits_only_expected_socket_methods`.

`crates/review-rpc/tests/serve/companion.rs` (a local `.` session over `create_fake_protocol_ports`):

```rust
#[test]
fn companion_document_answers_text_and_engine_errors() {
    // companion.put(Summary, b"- One line.\n") before open
    // {"kind":"summary"} -> result {"kind":"summary","path":<abs>,"text":"- One line.\n"}
    // {"kind":"testPlan"} (missing) -> error code -32000 whose message contains the test-plan.md path
    // {"kind":"guideJson"} -> error code -32602
}

#[test]
fn companion_document_before_the_pin_is_an_engine_error() {
    // PR session 7 over protocol ports, never synced: {"kind":"summary"} -> -32000
}

#[test]
fn the_protocol_step_polls_companions_after_canonical_events_and_flushes() {
    // serve with protocol_every = 20 ms; after start, write an external viewed document and put Summary
    // within 1 s the writer holds a viewedChanged event followed by companionChanged with kinds ["summary"]
}
```

`crates/ava-review/tests/companion_serve.rs` (no opt-in; real binary, real files): build a temp Git repository like `helper_interop.rs`'s `Sandbox` (branch `feature/Review`, a changed `sample.txt`, temp `HOME` and `XDG_STATE_HOME`), spawn `ava-review serve --local --comparison . --poll 0`, `initialize`, then:

```rust
#[test]
fn serve_watches_companion_files_and_answers_documents() {
    // snapshot: companion.hasAny == false, every status "missing", identity.pdfName set, companion.reviewDir == identity.reviewDir
    // write summary.md through a temp file + rename: a companionChanged event with kinds ["summary"] arrives within 1 s
    // companionDocument {"kind":"summary"} returns the exact text
    // write pdfs/<pdfName>: companionChanged ["walkthroughPdf"] within 1 s, status "ready"
    // replace summary.md with a symlink: companionChanged ["summary"], status "unreadable"
    // afterwards the companion files' bytes and mtimes are unchanged and no companion file was created by the server
}
```

- [ ] **Step 2: Run red**

Run: `cargo test -p review-rpc --all-features companion && cargo test -p ava-review --all-features --test companion_serve`
Expected: FAIL (`method not found` for `companionDocument`; no `companionChanged` event within 1 s).

- [ ] **Step 3: Implement** the param reader, the `handle` arm, and `run_protocol_step`, replacing the inline protocol block in `spawn_ticker` so both polls share one lock and `write_events` runs after them in the same loop iteration.

- [ ] **Step 4: Run green**

Run: `cargo test -p review-rpc --all-features && cargo test -p ava-review --all-features --test companion_serve --test dependency_rule`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/review-rpc crates/ava-review/tests/companion_serve.rs
git commit -m "feat(rpc): serve companion documents and poll companions on the protocol tick"
```

---

### Task 9: Protocol 16 lockstep and the 0.11.0 release version

help-me-pick: implement L2 (hours=0.75 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** A4 (`PROTOCOL_VERSION = 16` on both sides), spec 5 first paragraph, 9.1 "protocol 16 in the handshake", 9.2 fake engine at protocol 16, the Rust rule "bump the crate version".

**Files:**
- Modify: `crates/review-rpc/src/protocol.rs`, `crates/review-rpc/tests/serve.rs` (both `protocolVersion` assertions), `lua/ava-review/rpc.lua`, `tests/lua/fixtures/fake_engine.sh` (default `16` and its header comment), `Cargo.toml` (`version = "0.11.0"`), `Cargo.lock`, `lua/ava-review/init.lua` (`M.VERSION = "0.11.0"`)

- [ ] **Step 1: Make the tests expect 16**

Change both `assert_eq!(..["protocolVersion"], 15)` in `crates/review-rpc/tests/serve.rs` to `16`, and the fake engine default `${FAKE_ENGINE_PROTOCOL:-15}` to `16`.

- [ ] **Step 2: Run red**

Run: `cargo test -p review-rpc --all-features --test serve && XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/rpc_spec.lua`
Expected: the Rust test fails (`left: 15, right: 16`) and `rpc_spec.lua` fails its handshake assertion.

- [ ] **Step 3: Bump in lockstep**

Set `PROTOCOL_VERSION = 16`, `M.PROTOCOL_VERSION = 16`, the workspace version and `M.VERSION` to `0.11.0`, then run `cargo build --workspace` so `Cargo.lock` follows. Then run:

```bash
git grep -n -e 'PROTOCOL_VERSION = 15' -e 'FAKE_ENGINE_PROTOCOL:-15' -e '0\.10\.0' -- crates lua tests plugin
```

Expected: no hit (documentation mentions are Task 17's).

- [ ] **Step 4: Run green**

Run: `cargo test --workspace --all-features && ./scripts/test-lua.sh`
Expected: PASS (`command_spec` confirms `M.VERSION` equals the Cargo workspace version).

- [ ] **Step 5: Commit**

```bash
git add crates/review-rpc/src/protocol.rs crates/review-rpc/tests/serve.rs lua/ava-review/rpc.lua lua/ava-review/init.lua tests/lua/fixtures/fake_engine.sh Cargo.toml Cargo.lock
git commit -m "feat(rpc): move the engine protocol to 16 and the release to 0.11.0"
```

---

## Phase 3: Neovim

### Task 10: Pure Diff Guide renderer and shared badge helpers

help-me-pick: implement L3 (hours=2 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** spec 7.3 (all three states, the structured layout, `Notes:` line, generated groups, folded untrusted text), spec 7.6 "Paused", spec 7.7 (no new highlight group), 9.2 `guide_render_spec.lua`, P6.

**Files:**
- Create: `lua/ava-review/render/guide.lua`, `tests/lua/guide_render_spec.lua`
- Modify: `lua/ava-review/render/panel/header.lua`, `lua/ava-review/render/panel/file_row.lua`, `lua/ava-review/render/panel/init.lua` (use `build_paused_text`)

**Interfaces:**
- Produces:

```lua
-- render/panel/header.lua
function M.build_threads_badge_from_counts(github_count, local_count) -- "[2]", "[2 · 1L]", "[1L]", or nil; build_threads_badge_from_file delegates to it
function M.build_paused_text(drift) -- "paused: pinned <a>, now <b> (:AvaReview retarget)", the panel's current text
-- render/panel/file_row.lua
function M.build_viewed_mark(viewed) -- "✓", "●", or " "
-- render/guide.lua
--- @param view table SessionView
--- @param options table|nil { fallback_text = string|nil, can_prep = boolean }
--- @return table { lines = string[], highlights = { line, col_start, col_end, group }[], rows = table<integer, { kind = "group", n = integer } | { kind = "file", path = string }> }
function M.build(view, options)
function M.build_guide_diagnostic(artifact) -- "guide.json invalid: <message>", or "no guide.json" when missing
```

Layout (P6): line 1 `Diff guide: <identity.branch> vs <comparison>` (`AvaReviewTitle`), the paused line next when `protocol.drift` is set (`AvaReviewThreadFailed`). Structured: `<#view.files> files · <#groups> groups · generated <generatedAt> · <viewed>/<total> reviewable viewed` (`AvaReviewMuted`); `Notes: ` plus ` · `-joined `Prepared summary [prep-summary]`, `Manual test plan [test-plan]`, `Walkthrough [walkthrough]`, `PDF [walkthrough-pdf]` for kinds not `missing` (omitted when none); a blank line before every `## ` heading; group heading `## <n>. <name>  (<kind>[ · <ticket>])[  <viewed>/<reviewable> viewed]`, the count omitted for generated groups and when `reviewableCount == 0`; the `orient` line when non-empty; a file row `"  " .. mark .. " " .. ("✎ " when isModified) .. path` plus `"  " .. badge` (open counts), `"  [local]"` (linked sessions only, `isLocalOnly`), and `"  " .. tag` when non-empty; rows with `isChanged == false` are not drawn; a generated group's lines are all `AvaReviewMuted`; `## Not in guide (<n>)` with plain file rows (mark, `✎`, path, `[local]`); then `<n> guide files are no longer changed. Run :AvaReview prep to regenerate the guide.` (`1 guide file is no longer changed. ...` for one). Fallback: the diagnostic line (`AvaReviewThreadFailed`), a blank line, then the `fallback_text` lines (P11) or `Loading guide.md…`. Empty: `No diff guide for <comparison> yet.`, the diagnostic when `guideJson` exists, and `Run :AvaReview prep to prepare one.` when `can_prep`. Every untrusted string goes through `header.one_line`.

- [ ] **Step 1: Write the failing spec** `tests/lua/guide_render_spec.lua`

```lua
local built = guide_render.build(create_structured_view(), { can_prep = true })
assert(built.lines[1] == "Diff guide: feature/x vs develop", built.lines[1])
assert(built.lines[2] == "4 files · 2 groups · generated 2026-12-06T12:00:00Z · 1/2 reviewable viewed", built.lines[2])
assert(built.lines[3] == "Notes: Prepared summary [prep-summary] · PDF [walkthrough-pdf]", built.lines[3])
assert(vim.tbl_contains(built.lines, "## 1. review protocol core  (feature · AVA-412)  1/2 viewed"))
assert(vim.tbl_contains(built.lines, "  ✓ src/a.rs  [2 · 1L]  schema validator"))
assert(vim.tbl_contains(built.lines, "    ✎ src/b.rs  [local]  helper"))
assert(vim.tbl_contains(built.lines, "## 2. Generated: review not required  (generated)"))
assert(vim.tbl_contains(built.lines, "## Not in guide (1)") and vim.tbl_contains(built.lines, "    src/new.rs"))
assert(vim.tbl_contains(built.lines, "1 guide file is no longer changed. Run :AvaReview prep to regenerate the guide."))
assert(not vim.tbl_contains(built.lines, "  ✓ gone.rs"), "rows for files no longer changed are not drawn")
-- highlights: every line of group 2 is AvaReviewMuted; file row marks use AvaReviewViewed; rows map the a.rs line to { kind = "file", path = "src/a.rs" } and the heading to { kind = "group", n = 1 }
-- folding: a group name "two\nlines" renders as "two lines"
-- fallback: guideJson invalid + fallback_text "# Guide\n\n- item\n" -> lines {title, "guide.json invalid: root.groups: must be an array", "", "# Guide", "", "- item"}
-- missing guide.json + no guide.md + can_prep -> {"Diff guide: feature/x vs develop", "No diff guide for develop yet.", "Run :AvaReview prep to prepare one."}
-- paused drift adds the panel's paused text as line 2
-- a no-groups guide renders the header and no "## " heading
```

Also extend `tests/lua/panel_render_spec/header_and_badges.lua`: `build_threads_badge_from_file` returns the same strings as before for `{3, 0}`, `{3, 2}`, `{2, 2}`, `{0, 0}`, and the paused line text is unchanged.

- [ ] **Step 2: Run red**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/guide_render_spec.lua`
Expected: FAIL (`module 'ava-review.render.guide' not found`).

- [ ] **Step 3: Implement** the helpers and the renderer as pure functions (no windows or buffers).

- [ ] **Step 4: Run green**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/guide_render_spec.lua && XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/panel_render_spec.lua && ./scripts/test-lua.sh`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/render/guide.lua lua/ava-review/render/panel/header.lua lua/ava-review/render/panel/file_row.lua lua/ava-review/render/panel/init.lua tests/lua/guide_render_spec.lua tests/lua/panel_render_spec
git commit -m "feat(lua): render the structured diff guide with shared sidebar badges"
```

---

### Task 11: Read-only Markdown companion buffers

help-me-pick: implement L3 (hours=2 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** A2, B2, spec 6, spec 7.4 (buffer name, literal text, virtual header, options, keys, keeping text on a non-ready status, latest request only), spec 7.6 read-only, 9.2 `companion_doc_spec.lua`, acceptance "preserves relative asset links and Mermaid fences", P8 to P11.

**Files:**
- Create: `lua/ava-review/companion/init.lua`, `lua/ava-review/views/companion_doc.lua`, `tests/lua/companion_doc_spec.lua`
- Modify: `tests/lua/fixtures/fake_engine.sh`, `lua/ava-review/session/init.lua` (`OPTIONAL_TAB_VIEWS` gains `"ava-review.views.companion_doc"`)

**Interfaces:**
- Produces:

```lua
-- companion/init.lua
M.MARKDOWN_COMMANDS = { ["guide-markdown"] = "guideMarkdown", ["prep-summary"] = "summary", ["test-plan"] = "testPlan", walkthrough = "walkthrough" }
M.LABELS = { guideJson = "guide.json", guideMarkdown = "Diff guide Markdown", summary = "Prepared summary", testPlan = "Manual test plan", walkthrough = "Walkthrough Markdown", walkthroughPdf = "Walkthrough PDF" }
function M.get_companion(view)            -- view.companion table or nil
function M.get_artifact(view, kind)       -- view.companion.artifacts[kind] or nil
function M.split_document_text(text)      -- P11
function M.build_diagnostic_text(artifact) -- "<path>: <status>: <message>"
function M.open_document(session, kind)   -- no companion: error "The <label> path is not known until the review directory is pinned."; missing: error "No <label> at <path>. Run :AvaReview prep to prepare review notes."; else companion_doc.show
-- views/companion_doc.lua
function M.show(session, kind, options)    -- options { win, focus, restore_view, initial_text }
function M.refresh(session, options)       -- options { kinds = string[], is_directory_changed = boolean }
function M.close(session, kind)            -- kind nil closes every companion buffer of the session
function M.find_kind_by_buffer(session, buffer)
```

State: `session.companion_docs[kind] = { buf, request_id, text, path, modified_at, review_dir }`; `vim.b[buf].ava_review_companion_kind = kind`. Buffer name `ava-review://companion/<kind>/<buf_key>`. Options (spec 7.4): `buftype=nofile`, `bufhidden=hide`, `swapfile=false`, `modeline=false`, `filetype=markdown`, `readonly=true`, `modifiable=false` (true only inside the paint). Painting sets lines from `split_document_text`, then one extmark at row 0 with `virt_lines_above = true` holding the path line, `modified <modifiedAt>` when known, and any diagnostic, then applies P10, restoring each window's saved view. `show` follows the conversation view's window handling (`main_window.find`, `diff_view.clear`, closing the stream's left window). Keys: `q` closes (`M.close(session, kind)`), `?` opens the cheatsheet; nothing else is mapped. A request result is applied only when `state.request_id` still matches, the buffer is valid, and the session is not closing.

Fake engine: `companionDocument` answers the contents of `$FAKE_ENGINE_COMPANION_DOC_DIR/<kind>.json` when that file exists, else `{"code":-32000,"message":"fake: no companion document for <kind>"}`; when `FAKE_ENGINE_COMPANION_FILE` names a file, its JSON is spliced into every view as `"companion":<contents>`; when `FAKE_ENGINE_COMPANION_EVENT_FILE` names a file, a `refreshWorktree` request first prints `{"jsonrpc":"2.0","method":"event","params":<contents>}` (a full `companionChanged` payload), so a spec can make the engine emit the event (used in Task 14).

- [ ] **Step 1: Write the failing spec** `tests/lua/companion_doc_spec.lua` (session started on the fake engine as `conversation_view_spec.lua` does)

```lua
-- options and name
companion_doc.show(review, "summary")
local buffer = vim.api.nvim_get_current_buf()
assert(vim.api.nvim_buf_get_name(buffer):find("ava-review://companion/summary/", 1, true))
for option, expected in pairs({ buftype = "nofile", bufhidden = "hide", swapfile = false, modifiable = false, readonly = true, modeline = false, filetype = "markdown" }) do
    assert(vim.bo[buffer][option] == expected, option)
end

-- the_buffer_holds_exactly_the_document_text
local text = "# Walkthrough\n\n![flow](walkthrough-assets/flow.png)\n\n```mermaid\ngraph TD; A-->B\n```\n"
-- after the fake answers this text: lines equal split_document_text(text); "ggyG" then getreg('"') == text
-- "a\r\nb" -> lines { "a\r", "b" }; a NUL-bearing text and a 20,000-character line arrive unchanged

-- the virtual header is above line 1 and visible
local marks = vim.api.nvim_buf_get_extmarks(buffer, -1, 0, 0, { details = true })
assert(marks[1][4].virt_lines_above == true and table.concat(collect_virt_text(marks[1]), "\n"):find(doc_path, 1, true))
assert(vim.fn.winsaveview().topfill == #marks[1][4].virt_lines)

-- :w never writes
assert(pcall(vim.cmd, "write") == false and vim.fn.getftime(doc_path) == original_mtime)

-- latest request wins: stub session.request to capture two callbacks; answer the second then the first; the buffer shows the second
-- a wiped buffer or closing session ignores a late answer without error
-- a non-ready status (tooLarge) opens an empty buffer with a "tooLarge" diagnostic and sends no companionDocument
-- missing kind via companion.open_document -> one error toast naming the path
-- read-only without a cached buffer -> report_read_only; with a cached buffer -> cached text and one warn toast across two refreshes
-- q wipes the buffer; ? opens the cheatsheet; only q and ? are buffer-local normal maps
```

- [ ] **Step 2: Run red**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/companion_doc_spec.lua`
Expected: FAIL (`module 'ava-review.views.companion_doc' not found`).

- [ ] **Step 3: Implement** the modules and the fake engine additions.

- [ ] **Step 4: Run green**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/companion_doc_spec.lua && ./scripts/test-lua.sh`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/companion/init.lua lua/ava-review/views/companion_doc.lua lua/ava-review/session/init.lua tests/lua/companion_doc_spec.lua tests/lua/fixtures/fake_engine.sh
git commit -m "feat(lua): show prepared Markdown in safe read-only companion buffers"
```

---

### Task 12: The Diff Guide buffer

help-me-pick: implement L3 (hours=2 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** A1, A2 fallback, B3, spec 7.3 (buffer, states, keys, redraw with the cursor kept), spec 7.4 options, 9.2 `guide_view_spec.lua`.

**Files:**
- Create: `lua/ava-review/views/guide.lua`, `tests/lua/guide_view_spec.lua`
- Modify: `lua/ava-review/session/init.lua` (`OPTIONAL_TAB_VIEWS` gains `"ava-review.views.guide"`)

**Interfaces:**
- Consumes: `render.guide.build` (Task 10), `companion.get_artifact`, `companion.split_document_text` (Task 11), `predicates.is_prep_executable` (existing). The prep hint's context is built from the guide's own session (`has_session = true`, `is_read_only`, `has_identity`, and `is_paused` from `session.view.protocol`), never from `tui.context`, which reads the current tab.
- Produces:

```lua
function M.show(session, options)    -- options { win, focus, restore_view }
function M.refresh(session, options) -- options { kinds = string[]|nil, is_directory_changed = boolean|nil }; redraws when visible
function M.close(session)
function M.is_visible(session)
```

State: `session.guide = { buf, rows, fallback_text, request_id, review_dir }`. Buffer name `ava-review://guide/<buf_key>`, the same options as Task 11. Paint: `render.guide.build(session.view, { fallback_text = state.fallback_text, can_prep = predicates.is_prep_executable(prep_context) })` with the session-built context above, highlights through a dedicated namespace, the cursor kept on the row with the same `path`, else the same group `n`, else the same line (clamped). Fallback (`guideJson` not `ready`, `guideMarkdown` `ready`): request `companionDocument { kind = "guideMarkdown" }` when `fallback_text` is nil, the directory changed, or `kinds` names `guideMarkdown` or `guideJson`; never on other events. Keys: `<CR>` and `o` on a `file` row call `main_window.edit(session, main_window.find(session), row.path)` (which refuses unsafe paths exactly as the sidebar does), no-ops elsewhere; `?` cheatsheet; `q` closes like the conversation view. Nothing else is bound, so no `setViewed` can originate here.

- [ ] **Step 1: Write the failing spec** `tests/lua/guide_view_spec.lua`

```lua
-- show: name "ava-review://guide/<buf_key>", Task 11 options, lines equal render.guide.build(review.view, ...).lines
-- keys: <CR> on the src/a.rs row calls main_window.edit with "src/a.rs" (stubbed); o the same; <CR> on a group heading calls nothing
-- a guide path "../escape.rs" -> main_window.edit refuses with one error toast
-- only <CR>, o, ?, q are buffer-local normal maps; pressing v and gv sends no setViewed (FAKE_ENGINE_LOG)
-- redraw: cursor on src/b.rs; a viewedChanged view inserting a file above it -> after refresh the cursor is on src/b.rs's new line, and the heading count changed
-- a threadsChanged view raising open counts redraws the badge without a companionDocument request
-- fallback: guideJson invalid, guideMarkdown ready -> exactly one companionDocument guideMarkdown request; a later threadsChanged refresh sends none
-- empty state with prep executable shows the prep hint
```

- [ ] **Step 2: Run red**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/guide_view_spec.lua`
Expected: FAIL (`module 'ava-review.views.guide' not found`).

- [ ] **Step 3: Implement** `views/guide.lua`.

- [ ] **Step 4: Run green**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/guide_view_spec.lua && ./scripts/test-lua.sh`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/views/guide.lua lua/ava-review/session/init.lua tests/lua/guide_view_spec.lua
git commit -m "feat(lua): add the read-only Diff Guide buffer with file navigation"
```

---

### Task 13: Exact walkthrough PDF opener

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** A3, spec 7.5, spec 8 row 5, 9.2 `companion_pdf_spec.lua`, acceptance "passes exactly `<reviewDir>/pdfs/<pdfName>`".

**Files:**
- Create: `lua/ava-review/companion/pdf.lua`, `tests/lua/companion_pdf_spec.lua`

**Interfaces:**
- Produces: `function M.open(session)`. The path comes only from `session.view.companion.artifacts.walkthroughPdf.path`. `ready`: `local ok, _, open_error = pcall(vim.ui.open, path)`; a thrown error or a returned error message shows `Could not open <path>: <error>`. Any other status: `No walkthrough PDF at <path> (<status>). review-prep writes it when it writes a walkthrough.` No `companion`: `The walkthrough PDF path is not known until the review directory is pinned.` It works from the last known view in a read-only session.

- [ ] **Step 1: Write the failing spec**

```lua
-- stub vim.ui.open recording its arguments and returning (nil, nil)
pdf.open(review_with_pdf("ready")); assert(opened_path == review_dir .. "/pdfs/feature-x--dot-walkthrough.pdf" and opened_arg_count == 1)
-- returned error -> one error toast containing the exact path and the message; a thrown error -> the same
-- status "missing" -> no vim.ui.open call; toast contains the path, "missing", and "review-prep writes it"
-- no companion -> the "not known until the review directory is pinned" toast
-- read-only session with a ready PDF -> vim.ui.open still called
```

- [ ] **Step 2: Run red**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/companion_pdf_spec.lua`
Expected: FAIL (`module 'ava-review.companion.pdf' not found`).

- [ ] **Step 3: Implement** `companion/pdf.lua`.

- [ ] **Step 4: Run green**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/companion_pdf_spec.lua`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/companion/pdf.lua tests/lua/companion_pdf_spec.lua
git commit -m "feat(lua): open the review's exact walkthrough PDF with the system viewer"
```

---

### Task 14: `companionChanged`, live guide redraws, tab fan-out, and rebind races

help-me-pick: implement L3 (hours=2 cause=known material=familiar stakes=high verified=yes)

High-risk: yes

**Spec coverage:** spec 3 (plugin side of rebinding), spec 7.3 redraw list, spec 7.4 refresh on its kind only, spec 7.6 (tabs, retarget and link, read-only), spec 8 row 1, 9.2 `session_lifecycle_spec.lua` (tab fan-out) and `rpc_spec.lua`.

**Files:**
- Create: `lua/ava-review/companion/events.lua`
- Modify: `lua/ava-review/session/events.lua`, `tests/lua/session_lifecycle_spec.lua`, `tests/lua/rpc_spec.lua`, `tests/lua/companion_doc_spec.lua`, `tests/lua/guide_view_spec.lua`

**Interfaces:**
- Consumes: `views.guide.refresh`, `views.companion_doc.refresh` (Tasks 11 and 12), `session_core.list_tabs`.
- Produces:

```lua
-- companion/events.lua
function M.on_companion_changed(session, params) -- apply params.view, render every sibling panel, refresh guides and documents across tabs
function M.refresh_guides(session)              -- redraw every visible Diff Guide across sibling tabs from session.view
-- session/events.lua: "companionChanged" dispatches to on_companion_changed; after the dispatch chain,
-- synced, protocolStateChanged, viewedChanged, threadsChanged, filesChanged, and headMoved call refresh_guides
```

`is_directory_changed` is true when the previous view's `companion.reviewDir` differs from the new one; then every open companion buffer bumps its `request_id`, clears its lines, shows `Loading <path>…` as its virtual header, and refetches when its kind is `ready`; the Diff Guide drops `fallback_text`. Otherwise a document refreshes only when `kinds` names its kind: `ready` refetches; any other status keeps the text and repaints the virtual header with the diagnostic naming the path.

- [ ] **Step 1: Write the failing specs**

`tests/lua/companion_doc_spec.lua`:

```lua
-- refresh on its kind only: with summary and testPlan buffers open, companionChanged { kinds = { "summary" } } sends exactly one companionDocument (summary)
-- a summary that becomes "missing" keeps its text and shows a diagnostic containing its path; cursor line and topline are kept across a refetch
```

`tests/lua/session_lifecycle_spec.lua`:

```lua
-- tab fan-out: two tab sessions of one core, each with a summary buffer; one companionChanged { kinds = { "summary" } } -> each buffer requests once and both show the new text; both panels render
-- a_rebind_invalidates_in_flight_requests_and_clears_old_text: capture an in-flight summary request; deliver companionChanged with a new reviewDir; answer the old request -> ignored; the buffer was cleared and a new request went out
-- a closed tab while a request is in flight -> no error when the answer arrives
-- viewedChanged with a view whose guide progress changed redraws an open Diff Guide in every tab without any companionDocument request
```

`tests/lua/rpc_spec.lua`: with `FAKE_ENGINE_COMPANION_EVENT_FILE` set, a `refreshWorktree` request makes the fake engine emit `companionChanged`, which reaches the client's `on_notification("event", params)` with `kinds` and `view` intact, before the `refreshWorktree` result.

- [ ] **Step 2: Run red**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/session_lifecycle_spec.lua`
Expected: FAIL (no request after `companionChanged`).

- [ ] **Step 3: Implement** `companion/events.lua` and the two hooks in `session/events.lua` (keep that file under 400 lines; the new logic lives in the new module).

- [ ] **Step 4: Run green**

Run: `./scripts/test-lua.sh`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/companion/events.lua lua/ava-review/session/events.lua tests/lua/session_lifecycle_spec.lua tests/lua/rpc_spec.lua tests/lua/companion_doc_spec.lua tests/lua/guide_view_spec.lua
git commit -m "feat(lua): refresh guides and review notes on companion and view events"
```

---

### Task 15: The sidebar Diff guide row and tab cloning

help-me-pick: implement L3 (hours=2 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** A1, spec 7.2, spec 7.6 "Tabs" (clone leaves), 9.2 `panel_render_spec.lua` and `panel_view_spec.lua`, acceptance "The sidebar tree, its keys, and next-file order behave exactly as before".

**Files:**
- Modify: `lua/ava-review/render/panel/init.lua`, `lua/ava-review/views/panel/init.lua`, `lua/ava-review/views/panel/navigation.lua`, `lua/ava-review/session/clone/snapshot.lua`, `lua/ava-review/session/clone/editor.lua`, `lua/ava-review/session/clone/init.lua` (doc comment of `open_in_new_tab`), `tests/lua/panel_render_spec/header_and_badges.lua`, `tests/lua/panel_render_spec/tree_and_filter.lua`, `tests/lua/panel_view_spec/navigation_and_mouse.lua`, `tests/lua/multi_tab_clone_spec.lua`

**Interfaces:**
- Consumes: `views.guide.show` (Task 12), `views.companion_doc.show` and `find_kind_by_buffer` (Task 11).
- Produces: `render.panel.build(...)` returns `guide_line` (nil when absent) and `rows[guide_line] = { kind = "guide" }`; `panel.guide_line`; `open_under_cursor` routes the row (`"current"` shows the guide in the main window, `"vsplit"`/`"split"` in `main_window.open_split`, `"tab"` through `clone.open_in_new_tab(session, { kind = "guide" })`); `navigation.find_preserved_cursor_line` keeps a `guide` row; clone leaves `{ kind = "guide" }` and `{ kind = "companion", companion_kind, text }` are recorded by `snapshot.lua` (and counted by `is_source_ui_buffer`) and reopened by `editor.lua`; `apply_override_target` handles `kind = "guide"`.

Row: when `view.companion and view.companion.hasAny`, directly below the Conversation (or Local Notes) row, `  🧭 Diff guide` (`AvaReviewTitle`), plus ` [<viewed>/<total>]` (`AvaReviewMuted`) when `companion.guide` is present, or ` !` (`AvaReviewMuted`) when `guideJson` is neither `ready` nor `missing`.

- [ ] **Step 1: Write the failing specs**

```lua
-- panel_render_spec: a view with companion.hasAny == false builds lines, rows, paths, and selectable_lines identical to the same view without companion; guide_line nil
-- hasAny with guide progress {1,2} -> the line after the conversation line is "  🧭 Diff guide [1/2]" with a muted highlight on " [1/2]"
-- guideJson invalid -> "  🧭 Diff guide !"; tree rows equal the no-companion build shifted by one line; find_next_unviewed_path returns the same path for both views
-- panel_view_spec: <CR>, o, and a <LeftMouse> click on the row show the Diff Guide in the main window; <C-v> and <C-x> open it in a vertical and horizontal split; <C-t> opens a new review tab showing it; v on the row sends no setViewed
-- multi_tab_clone_spec: a tab with the Diff Guide in one split and the summary buffer in another; :tabnew recreates both buffers in the new tab (names carry the new buf_key, summary text present without waiting for a request)
```

- [ ] **Step 2: Run red**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/panel_render_spec.lua`
Expected: FAIL (no guide row).

- [ ] **Step 3: Implement** the row, routing, cursor preservation, and clone leaves.

- [ ] **Step 4: Run green**

Run: `./scripts/test-lua.sh`
Expected: PASS, including the unchanged `panel_cursor_spec.lua`, `panel_open_targets_spec.lua`, `panel_view_spec/comments_and_filter.lua`, and `shortcut_conventions_spec.lua`.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/render/panel/init.lua lua/ava-review/views/panel lua/ava-review/session/clone tests/lua/panel_render_spec tests/lua/panel_view_spec tests/lua/multi_tab_clone_spec.lua
git commit -m "feat(lua): add the optional Diff guide sidebar row and clone companion buffers"
```

---

### Task 16: Palette actions, predicates, dispatch, completion, and cheatsheet

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** spec 7.1 (six actions, labels, helper text, predicates, typed dispatch, executable non-ready statuses, both completeness suites), spec 7.7, the AGENTS.md schema invariant, P12.

**Files:**
- Create: `lua/ava-review/commands/schema/companion.lua`, `lua/ava-review/session/companion.lua`
- Modify: `lua/ava-review/commands/schema/init.lua` (insert the six specs after `conversation`; "23" becomes "29" in its comments), `lua/ava-review/commands/schema/predicates.lua`, `lua/ava-review/commands/dispatch.lua` (`ZERO_ARG_SESSION_METHODS`), `lua/ava-review/tui/context.lua`, `lua/ava-review/session/init.lua` (`require("ava-review.session.companion").attach(M)`), `lua/ava-review/views/cheatsheet.lua`, `crates/ava-review/src/tui_schema/tests/specs.rs`, `tests/lua/palette_and_open_picker_spec/{palette,filtering}.lua`, `tests/lua/command_spec/{dispatch,surface}.lua`, `tests/lua/cheatsheet_spec.lua`

**Interfaces:**
- Produces:

| Id | Label | Helper text | Predicate | Session method |
| --- | --- | --- | --- | --- |
| `diff-guide` | Open Diff Guide | Show the prepared diff guide with live viewed and comment badges. | `predicates.has_companion` | `diff_guide_current` |
| `guide-markdown` | Open Diff Guide Markdown | Read the rendered guide.md that review-prep wrote, read-only. | `guideMarkdown` not `missing` | `guide_markdown_current` |
| `prep-summary` | Open Prepared Summary | Read the review-prep summary.md for this review, read-only. | `summary` not `missing` | `prep_summary_current` |
| `test-plan` | Open Manual Test Plan | Read the review-prep test-plan.md for this review, read-only. | `testPlan` not `missing` | `test_plan_current` |
| `walkthrough` | Open Walkthrough Markdown | Read the prepared walkthrough Markdown. | `walkthrough` not `missing` | `walkthrough_current` |
| `walkthrough-pdf` | Open Walkthrough PDF | Open this review's exact walkthrough PDF in the system viewer. | `walkthroughPdf` is `ready` | `walkthrough_pdf_current` |

```lua
-- predicates.lua
function M.has_companion(context)                 -- context.has_session and type(context.companion) == "table"
function M.is_artifact_present(context, kind)     -- has_companion and status ~= "missing"
function M.is_artifact_ready(context, kind)       -- has_companion and status == "ready"
-- tui/context.lua: companion = (view.companion table or nil)
-- session/companion.lua: M.attach(session_module) defines the six *_current methods through session_module.with_current
```

- [ ] **Step 1: Write the failing specs**

```lua
-- palette.lua: #specs == 29; ids equal ava_review.subcommands; each new spec has the label and help above, requires_session true, no steps
-- filtering.lua: a pr tab whose view has companion { hasAny = true, artifacts = summary ready, guideJson invalid, others missing }
--   -> visible ids include diff-guide and prep-summary, exclude guide-markdown, test-plan, walkthrough, walkthrough-pdf
--   -> a walkthroughPdf "ready" view adds walkthrough-pdf; a summary "unreadable" view keeps prep-summary; a tooLarge walkthrough keeps walkthrough
--   -> every existing exact-list assertion (views without companion) is unchanged
-- command_spec/dispatch.lua: each of the six typed commands calls its *_current method; a trailing argument errors "does not accept arguments"
-- command_spec/surface.lua: the full completion list has the six ids after "conversation"; "p" filters to { "panel", "prep-summary", "pr-comment", "push", "prepass", "prep" }; "w" -> { "walkthrough", "walkthrough-pdf" }
-- typed :AvaReview diff-guide with no companion -> one error toast "No diff guide is available until the review directory is pinned." and no Lua error
-- cheatsheet_spec.lua: a "Diff guide and review notes" section listing the six :AvaReview ids, "<CR> / o", "?", "q", and native "gx"
```

`crates/ava-review/src/tui_schema/tests/specs.rs`:

```rust
#[test]
fn companion_actions_stay_neovim_only() {
    let ids: Vec<String> = build_command_specs().iter().map(|spec| spec.id.to_string()).collect();
    for id in ["diff-guide", "guide-markdown", "prep-summary", "test-plan", "walkthrough", "walkthrough-pdf"] {
        assert!(!ids.iter().any(|candidate| candidate == id), "{id} must not be an ava-review CLI command");
    }
}
```

- [ ] **Step 2: Run red**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua`
Expected: FAIL (`#specs == 29`). The Rust test passes on the baseline by design (it pins the absence) and stays green.

- [ ] **Step 3: Implement** the schema module, predicates, context field, dispatch entries, session methods (`diff_guide_current` errors with the toast above when there is no `companion`, else `views.guide.show`; the four Markdown methods call `companion.open_document`; `walkthrough_pdf_current` calls `companion.pdf.open`), and the cheatsheet section.

- [ ] **Step 4: Run green**

Run: `./scripts/test-lua.sh && cargo test -p ava-review --all-features tui_schema`
Expected: PASS, including `shortcut_conventions_spec.lua` (no key added).

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/commands lua/ava-review/session/companion.lua lua/ava-review/session/init.lua lua/ava-review/tui/context.lua lua/ava-review/views/cheatsheet.lua crates/ava-review/src/tui_schema/tests/specs.rs tests/lua/palette_and_open_picker_spec tests/lua/command_spec tests/lua/cheatsheet_spec.lua
git commit -m "feat(lua): add the six companion palette actions and cheatsheet section"
```

---

## Phase 4: Documentation, process, and acceptance

### Task 17: Documentation

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** spec 11 (every row but `AGENTS.md` and `.gitignore`), spec 10.2 (roadmap and skills follow-up), spec 12 (known limits), P1 to P12.

**Files:**
- Modify: `docs/architecture.md`, `docs/protocol.md`, `docs/decisions.md`, `README.md`, `docs/review-protocol-roadmap-status.md`, `docs/skills.md`

- [ ] **Step 1: `docs/architecture.md`**

Update the `review-protocol`, `review-model`, `review-core`, `review-store-fs`, `review-rpc` (protocol 16), and `ava-review` rows and "Inside the crates" with the modules from spec 1; describe the companion poll inside the 500 ms protocol step and its rebinding with the canonical store; add the companion files to "State on disk" as read-only entries the skill writes; list the new Lua modules (`ava-review.companion`, `.companion.pdf`, `.companion.events`, `.render.guide`, `.views.guide`, `.views.companion_doc`, `.commands.schema.companion`, `.session.companion`) and the `M.PROTOCOL_VERSION = 16` row; list the new Rust and Lua tests; add the known limits from spec 12 and justify the scoped Unix `libc` dependency from P1.

- [ ] **Step 2: `docs/protocol.md`**

Title `Engine protocol (version 16)`; the `initialize` example becomes `16` and `0.11.0`; add `companionDocument` (stdio only, params, result, `-32000` and `-32602` errors) to Requests; add `companionChanged` to Notifications; add `CompanionView`, `ArtifactView`, `ArtifactStatus`, `GuideView`, `GuideGroupView`, `GuideFileView`, `CompanionDocument`, and `IdentityView.pdfName` to Types; add a **Version 16** bullet under Versioning; add a "Companion artifacts in protocol 16" section (kinds and paths, statuses, the 1 MiB bound, the tick, rebinding, the unchanged socket allowlist).

- [ ] **Step 3: `docs/decisions.md`**

One section each (Decision, Why, Consequences, Revisit when): companion artifacts are read-only and shown in dedicated buffers rather than a guide-ordered tree (A1, A2, B3); the exact PDF path (A3); literal Markdown with no asset handling (B2); the 1 MiB bound for every text kind (B1, P3); the companion watcher on the existing tick and the scoped Unix `libc` flags for safe reads (A4, P1, P2); open-only guide counts beside the unchanged sidebar counts (P5, P7); the finishing process on `review-prep` with a Markdown-only archive (A6, B4); the deferred skill swap (A7); `.difit/` kept ignored as legacy protection (A8).

- [ ] **Step 4: `README.md`**

Add rows to the `## Use` command table for the six commands (after `:AvaReview conversation`), a short "Diff guide and review notes" paragraph below the sidebar key table (the `🧭 Diff guide` row, its suffixes, that files come from `review-prep` in the review directory found with `ava-review state-path --comparison <c>`, and the PDF opener), and mention the Diff guide row in the sidebar `<CR>`/`<C-t>`/`<C-v>`/`<C-x>` rows.

- [ ] **Step 5: Roadmap and skills**

`docs/review-protocol-roadmap-status.md`: the M6 row reads `M6a implemented on feat/companion-artifacts-ui-m6, awaiting review; M6b not started`, and a new `## Follow-ups` section records: once `review-prep` is published at a pushed `avandar` commit, run `npx skills remove diff-review` and `npx skills add AvandarLabs/avandar --skill review-prep review-critique review-respond --agent claude-code cursor opencode codex`, then commit the `skills-lock.json` change. `docs/skills.md`: one line under "Changing the skill set" pointing at that follow-up.

- [ ] **Step 6: Check the docs**

Run: `git grep -n -e $'\xe2\x80\x94' -e 'version 15)' -e 'PROTOCOL_VERSION = 15' -- docs/architecture.md docs/protocol.md docs/decisions.md README.md docs/review-protocol-roadmap-status.md docs/skills.md`
Expected: no hit, except a `PROTOCOL_VERSION = 15` or `protocol 15` inside a historical passage (the "Shared review state in protocol 15" section and Versioning history stay).

- [ ] **Step 7: Commit**

```bash
git add docs/architecture.md docs/protocol.md docs/decisions.md README.md docs/review-protocol-roadmap-status.md docs/skills.md
git commit -m "docs: document companion artifacts, protocol 16, and the deferred skill swap"
```

---

### Task 18: Finishing process on `review-prep` and the legacy `.difit/` label

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** A6, A7, A8, B4, spec 10.1, spec 10.3, acceptance "`AGENTS.md` describes the `review-prep` finishing process, `.gitignore` carries the relabeled `.difit/` line, and `skills-lock.json` is byte-identical to the base".

**Files:**
- Modify: `AGENTS.md`, `.gitignore`

- [ ] **Step 1: Replace the heading and items 2 and 3 of "Mandatory code review and diff-review after implementing a plan"** (item 1 is unchanged) with this exact text, then the paragraph after the list:

```markdown
### Mandatory code review and review-prep walkthrough after implementing a plan

2. **Run `review-prep` Prepare for the exact comparison:** Immediately after
   `/avandar-code-review` is committed and green, run the `review-prep` skill
   in Prepare mode and pass the branch's base explicitly:
   from the worktree root with `/review-prep <base>` (`$review-prep <base>`
   in Codex), for example `/review-prep main`. Prepare writes the guide, summary,
   test plan, explainer threads, and, when none exists yet, the walkthrough
   and its PDF in the XDG review directory. When a walkthrough already existed
   and Prepare reports it may be stale, run
   `/review-prep walkthrough <base>` explicitly
   before archiving. Request a text-only walkthrough with no capture
   dependencies.
3. **Archive only the Markdown walkthrough:** Find the review directory with
   `ava-review state-path --comparison <base>` (or the `reviewDir` the skill
   printed). Copy its `walkthrough.md` to `docs/code-walkthroughs/` named with
   a date prefix, the milestone number (when the plan belongs to one), and a
   short plan slug:
   - With a milestone: `docs/code-walkthroughs/{YYYY-MM-DD}_m{N}-{short-plan-title}.md`
     (for example `docs/code-walkthroughs/2026-11-21_m0-server-foundations.md`).
   - Without a milestone: `docs/code-walkthroughs/{YYYY-MM-DD}_{short-plan-title}.md`.
   Commit only that Markdown file on the working branch before reporting ready
   for full-branch human review. Never commit the PDF, `walkthrough-assets/`,
   or anything else from the review directory.

`just skills-install` may be run before these reviews to restore the ignored
generated skill directories. Nothing under them is edited by hand. If that run
rewrites `skills-lock.json` without a content change (formatting only),
restore it with `git checkout -- skills-lock.json` before committing.
```

- [ ] **Step 2: Update the phase checklist text in the same section**

Replace "or completing `/diff-review` and saving the walkthrough" with "or completing `review-prep` and archiving the walkthrough"; the readiness gate's "the full `/diff-review` (including copying and committing the walkthrough in `docs/code-walkthroughs/`)" with "`review-prep` Prepare (including archiving and committing the Markdown walkthrough in `docs/code-walkthroughs/`)"; "Finished diff-review and code walkthrough" with "Finished review-prep and code walkthrough" in both examples; and "(after `/avandar-code-review`, full `/diff-review`, and saving the walkthrough to `docs/code-walkthroughs/` are committed and verified)" with "(after `/avandar-code-review`, `review-prep` Prepare, and archiving the walkthrough Markdown to `docs/code-walkthroughs/` are committed and verified)".

- [ ] **Step 3: Relabel `.gitignore`**

Replace `# Difit session comments` above `.difit/` with:

```gitignore
# Legacy difit and /diff-review output. Kept ignored as a safety net so stray
# legacy runs never reach Git; review-prep writes to the XDG state directory.
```

- [ ] **Step 4: Verify**

```bash
git grep -n -e 'diff-review' -e '\.difit' -- AGENTS.md .gitignore
git --no-pager diff --exit-code bdfa8260062bfb9d65a24a8258476c9e930e9ff0 -- skills-lock.json
git check-ignore -v .difit/probe
```

Expected: the only hits are the `.gitignore` comment and `.difit/` line; the lockfile diff exits 0; `.difit/probe` is ignored by `.gitignore`.

- [ ] **Step 5: Commit**

```bash
git add AGENTS.md .gitignore
git commit -m "docs: move the finishing process to review-prep and label .difit as legacy"
```

---

### Task 19: Acceptance checks and full verification

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=none verified=yes)

High-risk: no

**Spec coverage:** every acceptance criterion; `just check` and `just build`; both palette suites; strict lint.

**Files:**
- Create: `crates/ava-review/tests/companion_interop.rs` (all tests `#[ignore = "requires AVA_REVIEW_PREP_SKILL_DIR"]`)

Each test builds the `companion_serve.rs` sandbox, spawns `ava-review serve --local --comparison . --poll 0`, and runs the upstream writer read-only from `$AVA_REVIEW_PREP_SKILL_DIR/scripts/save-artifact.py --repo <sandbox> --comparison .` with the same `HOME` and `XDG_STATE_HOME`:

| Test | Proves |
| --- | --- |
| `real_prep_writes_reach_an_open_review_within_one_second` | `summary.md` (`- One line.`) and `test-plan.md` (`1. Run the sample.`) saved by `save-artifact.py` each produce `companionChanged` naming exactly that kind within 1 s, and `companionDocument` returns the saved bytes |
| `a_real_guide_shows_structured_with_badges` | A `guide.json` for comparison `.` covering `sample.txt`, saved by `save-artifact.py` (which also renders `guide.md`), produces one `companionChanged` naming `guideJson` and `guideMarkdown`, and the next view has `guide.groups[0].files[0].isChanged == true` and `progress.total == 1`; a `setViewed` for `sample.txt` then yields a `viewedChanged` view with `progress.viewed == 1` and no `companionChanged` |
| `ava_review_never_writes_companion_files` | After the tests above, every companion file's bytes and mtime equal what `save-artifact.py` wrote |

If `save-artifact.py` rejects an input, print its stderr and fix the input to its documented contract (`contracts/artifacts.md`, `contracts/guide.md`), never the Rust code under test.

- [ ] **Step 1: Run the opt-in acceptance tests**

Run: `AVA_REVIEW_PREP_SKILL_DIR="$AVANDAR_CHECKOUT/agent-skills/public-skills/skills/review-prep" cargo test -p ava-review --all-features --test companion_interop -- --ignored`
Expected: PASS. A failure is a real bug: fix it in the owning task's module with a focused regression test first, then re-run.

- [ ] **Step 2: Run the full verification**

```bash
cargo fmt --all --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace --all-features
cargo test -p ava-review --all-features tui_schema
XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua
XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua
./scripts/test-lua.sh
just check
just build
git --no-pager diff --exit-code bdfa8260062bfb9d65a24a8258476c9e930e9ff0 -- skills-lock.json
```

Expected: every command exits 0. Record the summary lines (test counts and the Lua `ok` lines).

- [ ] **Step 3: Commit**

```bash
git add crates/ava-review/tests/companion_interop.rs
git commit -m "test: add opt-in acceptance checks against the review-prep writer"
```

---

## Final review

help-me-pick: bug-hunting-and-code-review L4 (hours=3 cause=unknown material=unfamiliar stakes=high verified=yes)

Run by the original coordinating chat after completion Step 2, as a Superpowers final branch review (`requesting-code-review` under `super-wrapper`, using the current frontend's final-review policy) of `bdfa8260062bfb9d65a24a8258476c9e930e9ff0..feat/companion-artifacts-ui-m6`, against the approved spec and this plan. Brief the reviewer with the diff range, the spec path, the Review Focus list, the Plan Decisions table, and the acceptance criteria; ask for findings ranked by severity with file and line. Every finding returns through an implementer plus both unit reviews; repeat this final review only after a Critical finding. Afterwards re-run Task 19 Step 2 in full before dispatching the walkthrough.

## Completion

These steps follow the finishing process Task 18 wrote into `AGENTS.md`. Run the final branch review above after Step 2 and before Step 3. Nothing in them pushes, opens a PR, merges, publishes, or edits the `avandar` checkout.

- [ ] **Step 1: Restore review skills**

Run `just skills-install` now to restore the ignored generated skill directories; never edit anything under them. Then run `git --no-pager diff --exit-code bdfa8260062bfb9d65a24a8258476c9e930e9ff0 -- skills-lock.json`; if it fails only on formatting, run `git checkout -- skills-lock.json` and re-check.

- [ ] **Step 2: Full `/avandar-code-review`**

Run the `avandar-code-review` skill across `main...feat/companion-artifacts-ui-m6`. Fix every violation, run `just check`, and commit with explicit paths:

```bash
git add <each fixed path>
git commit -m "refactor: address avandar-code-review findings for the companion artifacts milestone"
```

- [ ] **Step 3: Independent, text-only `review-prep` Prepare for `main`**

After Step 2 and the final branch review are complete and green, a fresh agent context that did not implement the plan runs `review-prep` Prepare from the local checkout's `$AVANDAR_CHECKOUT/agent-skills/public-skills/skills/review-prep/`, read-only, from the worktree root as `/review-prep main` (`$review-prep main` in Codex), asking for a text-only walkthrough with no capture dependencies. Its scripts write only to the XDG review directory. When Prepare reports that an existing walkthrough may be stale, run `/review-prep walkthrough main` explicitly with the same text-only request.

- [ ] **Step 4: Archive only the walkthrough Markdown**

```bash
review_dir="$(cargo run -q -p ava-review -- state-path --comparison main)"
archive="docs/code-walkthroughs/2026-12-07_m6-companion-artifacts-ui.md"
cp "$review_dir/walkthrough.md" "$archive"
if rg -n $'\xe2\x80\x94' "$archive"; then exit 1; fi
```

Then set the roadmap M6 row's Artifacts cell to the spec, plan, and this walkthrough, and its Verification Evidence cell to the Task 19 Step 2 results, the final review, `avandar-code-review`, and the independent walkthrough.

```bash
git add "$archive" docs/review-protocol-roadmap-status.md
git commit -m "docs: archive the companion artifacts milestone walkthrough"
just check
```

Expected: only the Markdown walkthrough and the roadmap row are committed; never the PDF, `walkthrough-assets/`, or `.difit/`.

- [ ] **Step 5: Final branch and clean-Git check**

```bash
git branch --show-current
git log --oneline bdfa8260062bfb9d65a24a8258476c9e930e9ff0..HEAD
git status --short
git status --short --ignored | grep -v '^!! target/' || true
git --no-pager diff --exit-code bdfa8260062bfb9d65a24a8258476c9e930e9ff0 -- skills-lock.json
```

Expected: the branch is `feat/companion-artifacts-ui-m6`; `git status --short` is empty; the ignored list shows only expected generated paths (`.agents/`, `.claude/skills/`, and any legacy `.difit/`); the lockfile is byte-identical to the base. Nothing was pushed, no PR exists, and nothing was merged, published, or released.

- [ ] **Step 6: Report with the phase status checklist**

```markdown
- ✅ Spec written
- ✅ Plan written
- ✅ Full plan implemented
- ✅ Resolved loose ends
- ✅ Finished avandar code review
- ✅ Finished review-prep and code walkthrough
- 👍 Ready for full-branch review, awaiting approval
```

Use `- [ ]` for any phase not finished, and keep the last line `- ❌ Ready for full-branch review, awaiting approval` until every other line is `✅`.

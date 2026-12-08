# Ava Review Companion Artifacts (Milestone 6a Design)

## Intent

Let a reviewer read what the `review-prep` skill prepared for a review
without leaving Neovim: the diff guide with live viewed and thread badges,
the rendered guide, the summary, the manual test plan, the walkthrough
Markdown, and the exact walkthrough PDF. Ava Review stays a reader of these
files. It never writes, renames, or deletes them; only the skill does.

The same milestone moves this repository's own finishing process from the
legacy `/diff-review` skill and its repo-local `.difit/` output to the
canonical `review-prep` skill and the XDG review directory.

## Roadmap context

| Milestone | Scope | Status |
| --- | --- | --- |
| M1 to M3 | Canonical XDG protocol, difit-wrapper lift, split public skills | Complete upstream |
| M4 | Adapt `apps/difit-wrapper` to M1 and M3 | Complete upstream (`2958ed65` on `avandar` `develop`) |
| M5 | Adapt `ava-review.nvim` to M1 and M3 | Complete (`cacee3d6`) |
| **M6a (this spec)** | Optional companion artifact UI in `ava-review.nvim`, finishing docs moved to `review-prep` | Design |
| M6b | Legacy `/diff-review` retirement and `.difit/` cleanup in `avandar` | Not started |

## Normative sources

Read-only, at `avandar` `develop` commit `cf5447e1f` (the M1 package and
`review-prep` contracts are unchanged since the M5 baseline):

| Source (paths relative to the `avandar` repository) | Used for |
| --- | --- |
| `agent-skills/public-skills/review-protocol/SPEC.md` section 1.5 | The companion file names and locations inside a review directory |
| `agent-skills/public-skills/review-protocol/schemas/guide.schema.json` and `fixtures/guide/**` | Strict `guide.json` v1 rules (already vendored by M5) |
| `docs/superpowers/specs/2026-12-06-review-protocol-design.md`, "Schema 3" | `guide.json` invariants and the companion Markdown and PDF contracts |
| `agent-skills/public-skills/skills/review-prep/contracts/artifacts.md`, `contracts/guide.md`, `contracts/reporting.md` | Who writes each file, the rendered `guide.md` shape, the generated group, reviewable files, the navigation summary |
| `agent-skills/public-skills/skills/review-prep/modes/prepare.md`, `modes/walkthrough.md`, `walkthrough/structure.md`, `walkthrough/figures.md` | When a walkthrough is written or regenerated, `walkthrough-assets/` links, the PDF |
| `docs/superpowers/specs/2026-12-07-difit-wrapper-m4-design.md`, "Guide, companion artifacts, and badges" | Prior art: live badges, soft failure on a bad guide, PDF-or-Markdown walkthrough serving |
| `apps/difit-wrapper/src/web/{groups.rs,groups_json.rs,walkthrough.rs}` | Prior art for the group roster and the exact-PDF lookup |

## Goals

- Show the structured diff guide from `guide.json` in a read-only buffer, with
  live per-file viewed state, thread counts, and group progress that follow
  every viewed and thread change.
- Show `guide.md`, `summary.md`, `test-plan.md`, and `walkthrough.md` in
  safe, read-only Markdown buffers through explicit palette actions.
- Open exactly `<reviewDir>/pdfs/<pdfName>`, as `ReviewIdentity` computes it,
  with the system viewer, and name that path when it cannot.
- Detect every companion file change on the existing 500 ms protocol tick and
  tell the plugin which kinds changed.
- Keep the file tree, its keybindings, and next-file order exactly as they
  are today.
- Move this repository's finishing instructions to `review-prep` Prepare for
  the exact comparison, archiving only the walkthrough Markdown.

## Non-goals

- No writes to any companion file, no regeneration from Ava Review beyond the
  existing `:AvaReview prep` (Prepare only), and no new prep modes.
- No change to the sidebar tree, its order, its keys, or next-file
  advancement. No guide-ordered sidebar mode.
- Images and Mermaid diagrams are available in the PDF. The Markdown
  buffer preserves the source, including relative links and fenced blocks.
- No new `ava-review` CLI subcommand. The companion UI is a Neovim session
  feature, so the Rust CLI palette schema does not change.
- No change to `skills-lock.json` and no edits under the generated skill
  directories. The skill swap is recorded as a follow-up (A7).
- No change to the upstream protocol, schemas, fixtures, helper, skills, or
  any other repository.

## Decisions

The coordinator approved A1 to A8 during brainstorming and B1 to B4 at
spec signoff.

| ID | Decision | Choice |
| --- | --- | --- |
| A1 | Guide surface | A dedicated read-only Diff Guide buffer, reached from the palette and from an optional sidebar row that appears only when companion artifacts exist. The file tree, keybindings, and next-file order are unchanged. |
| A2 | Markdown artifacts | Explicit palette actions open safe read-only Markdown buffers for `guide.md`, `summary.md`, `test-plan.md`, and `walkthrough.md`. When `guide.json` cannot be shown, the Diff Guide falls back to `guide.md` and states the `guide.json` problem separately. |
| A3 | Walkthrough PDF | A separate "Open Walkthrough PDF" action opens the exact `ReviewIdentity` path through `vim.ui.open` and names that path on failure. The Markdown stays independently available. |
| A4 | Watcher and wire | The existing 500 ms Rust protocol tick, strict canonical `guide.json` validation, typed companion metadata in `SessionView`, a bounded on-demand `companionDocument` request, a `companionChanged` event carrying the changed kinds, live badges on thread and viewed events, and `PROTOCOL_VERSION = 16` on both sides. |
| A5 | Regeneration | `:AvaReview prep` stays Prepare only. |
| A6 | Finishing docs | `AGENTS.md` moves to canonical `review-prep` Prepare for the exact comparison, explicitly regenerates a stale walkthrough when needed, and archives only Markdown. |
| A7 | Skills | `just skills-install` may restore the ignored generated directories before reviews, with no manual edits there; a formatting-only rewrite of `skills-lock.json` is restored. The lockfile stays unchanged; the post-push skill swap is recorded; M6a's own walkthrough uses the local `review-prep` read-only. |
| A8 | `.difit/` | Keep it in `.gitignore`, relabeled as legacy safety protection. |
| B1 | Document size bound | 1 MiB for every companion text file, including `guide.json`. |
| B2 | Walkthrough text | Keep the Markdown literal. The separate PDF presents images and Mermaid diagrams. |
| B3 | Diff Guide actions | The guide supports navigation and reflects viewed changes made elsewhere. |
| B4 | Archive | Write a text-only independent milestone walkthrough and archive only its Markdown. |

## Approaches considered

| Approach | Trade-off | Outcome |
| --- | --- | --- |
| Guide-ordered sidebar mode (groups replace the tree) | Closest to the M4 shell and drives review order, but changes the tree, its keys, and next-file order | Rejected (A1) |
| Dedicated Diff Guide buffer plus Markdown buffers and a PDF action | Leaves every existing surface alone, has room for `orient` and tags, and adds one optional sidebar row | Chosen (A1, A2, A3) |
| Fold everything into the existing Diff summary buffer | One document, but the walkthrough is too long and the PR description would sink below it | Rejected (A2) |
| Lua reads the review directory with `vim.uv` watchers | No protocol change, but strict guide validation and the guide-to-diff join would live in Lua, against the dependency rule's "decisions in Rust" | Rejected (A4) |
| Reuse `protocolStateChanged` for companion changes | Smaller protocol change, but the plugin could not tell which open buffer to refresh | Rejected (A4) |

## 1. Architecture

```text
review-prep (skill) --save-artifact.py / render-pdf.py--> <review-dir>/guide.json, guide.md,
                                                          summary.md, test-plan.md,
                                                          walkthrough.md,
                                                          pdfs/<pdfName>
                                                                 ^ stat every 500 ms
                                                                 | (read only, never written)
ava-review serve --CompanionStore port--> FsCompanionStore ------+
      |  SessionView.companion (metadata, structured guide joined with the diff)
      |  companionDocument {kind} (bounded text), event companionChanged {kinds}
      v
Neovim: Diff Guide buffer, Markdown buffers, sidebar row, palette actions, vim.ui.open(PDF)
```

| Crate or module | M6a responsibility | New or changed |
| --- | --- | --- |
| `review-protocol` | Typed strict `GuideDocument` and `decode_guide_bytes` (reusing the existing guide validator), companion file names and kinds. No filesystem access. | Changed |
| `review-model` | `CompanionView`, `ArtifactView`, `ArtifactStatus`, `CompanionKind`, `GuideView`, `GuideGroupView`, `GuideFileView`, `CompanionDocument`, `Event::CompanionChanged`, `IdentityView.pdfName`, and `SessionView.companion` | Changed |
| `review-core` | The `CompanionStore` port, its fake and contract, `session/companion.rs` (poll, rebind, document reads), and the presenter's guide-to-diff join | Changed |
| `review-store-fs` | `FsCompanionStore`: fingerprints, regular-file checks, size bounds, and UTF-8 decoding. The fingerprint helper moves from `canonical/` to a shared module. | Changed |
| `review-rpc` | `companionDocument` (stdio only), the companion poll inside the existing 500 ms protocol step, `companionChanged` event writing, `PROTOCOL_VERSION = 16` | Changed |
| `ava-review` | Builds `FsCompanionStore` into `ProtocolPorts` | Changed |
| `lua/ava-review` | Diff Guide and Markdown views, pure renderers, the sidebar row, six palette actions and predicates, PDF opener, event handling, cheatsheet, `M.PROTOCOL_VERSION = 16` | Changed |

The dependency rule holds: every new Rust type lives in a `review-*` crate
with no editor or UI dependency. The filesystem adapter depends directly on
the existing Unix `libc` package solely for safe no-follow and nonblocking
open flags.

## 2. Artifacts, kinds, and statuses

| Kind (wire) | Path in the review directory | Read as | Shown by |
| --- | --- | --- | --- |
| `guideJson` | `guide.json` | Strict v1 guide (section 4) | Diff Guide (structured) |
| `guideMarkdown` | `guide.md` | UTF-8 text | "Open Diff Guide Markdown" and the Diff Guide fallback |
| `summary` | `summary.md` | UTF-8 text | "Open Prepared Summary" |
| `testPlan` | `test-plan.md` | UTF-8 text | "Open Manual Test Plan" |
| `walkthrough` | `walkthrough.md` | UTF-8 text | "Open Walkthrough Markdown" |
| `walkthroughPdf` | `pdfs/<pdfName>` | Stat only, never read | "Open Walkthrough PDF" |

`pdfName` is `ReviewIdentity.pdf_name`
(`<branch-slug>--<scope-slug>-walkthrough.pdf`). Ava Review never lists or
globs `pdfs/`. It validates the fixed `pdfs` component as a real directory
before offering its exact PDF path.

Each artifact reports one status:

| Status | When |
| --- | --- |
| `missing` | No entry at the path (also when the review directory or `pdfs/` is absent) |
| `ready` | A regular file that passes every check for its kind |
| `unreadable` | Not a regular file (a symlink, directory, FIFO, or socket is never followed or opened), permission denied, another IO error, or invalid UTF-8 in a text kind |
| `tooLarge` | A text kind over 1 MiB (B1); the PDF has no bound |
| `invalid` | `guideJson` only: invalid JSON, a missing or non-integer `version`, or any v1 rule violation, with the validator's diagnostics |
| `newer` | `guideJson` only: `version` greater than 1 |
| `mismatch` | `guideJson` only: valid, but its `comparison` differs from the pinned comparison label; the message names both |

## 3. Watcher (A4)

The existing 500 ms protocol step in `review-rpc`'s ticker calls
`ReviewSession::poll_protocol_state` and then a new
`ReviewSession::poll_companion_state`, under the same session lock. No new
thread or timer is added. Before an identity is pinned (a PR review still
loading), the companion poll does nothing and `SessionView.companion` is
absent.

Per tick, `FsCompanionStore::poll` does the following for each kind:

1. `symlink_metadata` the path (never following a final symlink) and build
   the fingerprint `(file type, dev, inode, size, mtime ns, ctime ns)`, the
   existing canonical fingerprint plus the file type.
2. When the fingerprint equals the last one, nothing happens.
3. When it differs, a text kind re-reads the bytes with the existing
   safe Unix open flags `O_NOFOLLOW | O_NONBLOCK` and "unchanged while read"
   check (a file that changes mid-read keeps its
   previous mark and is retried next tick, so the change is never lost),
   applies the size bound, and compares the SHA-256 with the last bytes it
   read. The PDF compares fingerprints only.
4. A kind is reported as changed when its status, its bytes (text kinds), or
   its PDF fingerprint changed. A `touch` or a permission change on a text
   file that leaves the bytes and status alone does not emit a change.

These cases are all detected: creation, deletion, atomic replacement by
rename (as `save-artifact.py` and `render-pdf.py` write), in-place rewrites
within one mtime tick (through size, inode, ctime, or hash), the review
directory or `pdfs/` appearing or disappearing (for example after
`review_store.py cleanup --apply`), a regular file becoming a symlink, and a
permission change that makes a file unreadable.

The session caches the parsed `GuideDocument` and re-parses it only when the
`guideJson` bytes change. When anything changed, the session emits one
`companionChanged { kinds, view }` after any canonical events from the same
tick, and the RPC server flushes it to stdio at once, as protocol tick events
are today.

**Rebinding.** `bind_review_dir` runs whenever the canonical store binds:
at the first pin, on link (A6 of M5), and on explicit retarget. Rebinding
forgets every fingerprint, reads every kind fresh, and emits
`companionChanged` naming all kinds when the review directory changes.
The plugin invalidates old document requests and clears text from the old
directory before refetching. During drift (M5 A5), the watcher still reads
from the pinned directory until retarget or reopen.

**Cost.** A metadata check per artifact per tick. Hashing happens only after
text fingerprints change. The watcher never reads PDF contents.

## 4. Strict guide and the guide-to-diff join

`review-protocol` gains `documents/guide.rs` (`GuideDocument`, `GuideGroup`,
`GuideFile` with `#[serde(deny_unknown_fields)]`, `ticket` as
`Option<String>`) and `codec::decode_guide_bytes`, which runs the same
envelope check and the existing `validate/guide.rs` rules as the threads and
viewed decoders. Every vendored `fixtures/guide/{valid,invalid}` file keeps
its expected result and diagnostic.

The session compares `guide.comparison` with the pinned comparison label
exactly (`ReviewIdentity.comparison`, which is also the value
`save-artifact.py` expects). A difference gives `mismatch`.

The presenter builds `CompanionView.guide` only when `guideJson` is `ready`,
joining it with the session's current changed-file set: the same effective
files the sidebar shows, including local-only worktree files, in every scope.

| Field | Rule |
| --- | --- |
| `groups[]` | Guide array order (the review order), each with `n`, `kind`, `ticket`, `name`, `orient`, `isGenerated` (`kind == "generated"`), and `files[]` of `{ path, tag, isChanged, openLocalThreads, openPrThreads }` in guide order |
| `groups[].viewedCount`, `groups[].reviewableCount` | Over files with `isChanged`; `reviewableCount` is 0 for a generated group |
| `notInGuide[]` | Changed files that no group names, in sidebar tree order. A base-ref review also lists uncommitted files here until they are committed and the guide is regenerated (M5 section 2.4). |
| `noLongerChanged` | The count of guide paths outside the changed set |
| `progress` | `{ viewed, total }` over changed files in non-generated groups (the M4 and `review-prep` definition of reviewable) |
| `comparison`, `generatedAt` | Copied from the document |

A file counts as viewed when its effective `FileRow.viewed` is `VIEWED`.
The presenter counts open local and PR threads by file anchor and origin.
The guide shares the sidebar's badge formatting and viewed state while
using its own open-thread totals. The sidebar retains its existing counts
of open and resolved threads. Because the
presenter rebuilds the view for every event, `viewedChanged`,
`threadsChanged`, `filesChanged`, `synced`, and `headMoved` carry current
guide progress without a companion event.

## 5. Wire protocol 16 (A4)

`PROTOCOL_VERSION` in `crates/review-rpc/src/protocol.rs` and
`M.PROTOCOL_VERSION` in `lua/ava-review/rpc.lua` move to 16 together.

| Change | Shape |
| --- | --- |
| `IdentityView` | Gains `pdfName` |
| `SessionView.companion` | Optional, absent until an identity is pinned: `{ reviewDir, hasAny, artifacts: { guideJson, guideMarkdown, summary, testPlan, walkthrough, walkthroughPdf }, guide?: GuideView }` |
| `ArtifactView` | `{ kind, path, status, message?, sizeBytes?, modifiedAt? }`: `path` is absolute, `message` explains any non-`ready` status, `modifiedAt` is RFC 3339 UTC from the file's mtime |
| `GuideView` | `{ comparison, generatedAt, groups: GuideGroupView[], notInGuide: string[], noLongerChanged, progress: { viewed, total } }` |
| `hasAny` | True when any kind is not `missing` |
| New request `companionDocument` | Params `{ "kind": "guideMarkdown" \| "summary" \| "testPlan" \| "walkthrough" }`. Result `{ kind, path, text, modifiedAt }`. Error `-32000` naming the path and reason when the kind is not `ready`, or before an identity is pinned. Stdio only: the socket allowlist is unchanged, so the socket refuses it with `-32600`. |
| New event | `{ "type": "companionChanged", "kinds": CompanionKind[], "view": SessionView }` |

`companionDocument` reads the file again under the same checks and bound
(section 2) and never serves an older cached copy, so the text matches what is
on disk at the time of the request. The response preserves the original
Markdown, including relative links and Mermaid fences.

## 6. Walkthrough presentation (B2)

The Markdown buffer displays the prepared text directly. Ava Review does not
inspect the image directory or resolve asset links. Use Open Walkthrough PDF
to view rendered images and Mermaid diagrams.

## 7. Neovim UI

### 7.1 Palette actions (A2, A3)

Six session actions join `lua/ava-review/commands/schema/init.lua` next to
`summary` and `conversation`. None has a default keybinding or an argument
step.

| Id | Label | Helper text | Executable when |
| --- | --- | --- | --- |
| `diff-guide` | Open Diff Guide | Show the prepared diff guide with live viewed and comment badges. | The session has `companion` (identity pinned) |
| `guide-markdown` | Open Diff Guide Markdown | Read the rendered guide.md that review-prep wrote, read-only. | `guideMarkdown` is not `missing` |
| `prep-summary` | Open Prepared Summary | Read the review-prep summary.md for this review, read-only. | `summary` is not `missing` |
| `test-plan` | Open Manual Test Plan | Read the review-prep test-plan.md for this review, read-only. | `testPlan` is not `missing` |
| `walkthrough` | Open Walkthrough Markdown | Read the prepared walkthrough Markdown. | `walkthrough` is not `missing` |
| `walkthrough-pdf` | Open Walkthrough PDF | Open this review's exact walkthrough PDF in the system viewer. | `walkthroughPdf` is `ready` |

`ava-review.tui.context` captures the current tab's `companion` view for
these predicates. The palette lists only executable actions, as it does
today. Typed commands
(`:AvaReview walkthrough-pdf`) always dispatch, so a missing artifact still
reaches its error. An artifact that exists but is `unreadable`, `tooLarge`, or
(for the guide) `invalid`, `newer`, or `mismatch` stays executable, so the
reviewer can see why. The Lua palette suite covers the new entries. The Rust CLI palette suite
verifies that its existing command surface is unchanged.

### 7.2 Sidebar row (A1)

When `companion.hasAny` is true, `ava-review.render.panel` adds one
selectable row, `  🧭 Diff guide`, directly below the Conversation (or Local
Notes) row. It carries a muted `[viewed/total]` suffix when the structured
guide is shown, and a muted `!` when `guideJson` has a non-`ready`,
non-`missing` status. `<CR>`, `o`, and `<LeftMouse>` open the Diff Guide; the
configured `panel_open_tab`, `panel_open_vsplit`, and `panel_open_split` keys
open it in a new review tab or split, as they do for the Diff summary and
Conversation rows. No tree row, key, filter, collapse rule, or next-file
behavior changes.

### 7.3 Diff Guide buffer (A1, A2)

`ava-review://guide/<buf_key>` opens in the main window through
`ava-review.views.main_window`, like the conversation view. A pure
`ava-review.render.guide` builds its lines and highlights; the view only
paints them. The content depends on what exists:

| State | Content |
| --- | --- |
| `guideJson` is `ready` | Structured guide (below) |
| `guideJson` is not `ready`, `guideMarkdown` is `ready` | A diagnostic line naming the `guide.json` status and message (or "no guide.json"), then the `guide.md` text from `companionDocument`, without live badges |
| Neither | "No diff guide for `<comparison>` yet." with the `guide.json` diagnostic when the file exists but cannot be shown, and a hint to run `:AvaReview prep` when that action is executable |

The structured guide:

```text
Diff guide: <branch> vs <comparison>
<files> files · <groups> groups · generated <generatedAt> · <viewed>/<total> reviewable viewed
Notes: Prepared summary [prep-summary] · Manual test plan [test-plan] · Walkthrough [walkthrough] · PDF [walkthrough-pdf]

## 1. <name>  (<kind> · <ticket>)  <viewed>/<reviewable> viewed
<orient>
  ✓ src/a.rs  [2 · 1L]  <tag>
    src/b.rs  <tag>

## 2. Generated: review not required  (generated)
  ✓ Cargo.lock  lockfile

## Not in guide (1)
    src/new.rs
3 guide files are no longer changed. Run :AvaReview prep to regenerate the guide.
```

- The `Notes:` line lists only artifacts that are not `missing`, each with
  its palette id.
- File rows reuse the sidebar's viewed mark, `✎` modified, and `[local]`
  badges, plus the guide's open PR and local thread counts. Rows for files with
  `isChanged` false are not drawn; the `noLongerChanged` line reports them.
- A generated group and its files are drawn in `AvaReviewMuted` and excluded
  from progress.
- Untrusted text (`name`, `orient`, `tag`, `ticket`, paths) has newlines
  folded into spaces, like the sidebar title.

Buffer-local keys (tier 3, read-only surface): `<CR>` and `o` open the file
under the cursor through `main_window` (refused paths behave as in the
sidebar), `?` opens the cheatsheet, and `q` closes as the conversation
view does. Viewed changes elsewhere update the guide through normal events.
Nothing else is bound.

The view redraws on `companionChanged` (`guideJson` or `guideMarkdown`), and
on every event that carries a new `SessionView` (`viewedChanged`,
`threadsChanged`, `filesChanged`, `synced`, `headMoved`,
`protocolStateChanged`), keeping the cursor on the same file row or group
header as the conversation view keeps its message.

### 7.4 Markdown buffers (A2)

`ava-review://companion/<kind>/<buf_key>` for `guideMarkdown`, `summary`,
`testPlan`, and `walkthrough`, opened in the main window. The buffer text is
the `companionDocument` text and nothing else, so a yank copies exactly what
the file holds. The source path, `modifiedAt`, and any diagnostics are
drawn as virtual lines above line 1, never as buffer text.

Every companion buffer, structured or Markdown, is created with
`buftype=nofile`, `bufhidden=hide`, `swapfile=false`, `modifiable=false`
(true only while repainting), `readonly=true`, `modeline=false`, and
`filetype=markdown`. The text comes from the engine through
`nvim_buf_set_lines`, never `:edit`, so no file in the review directory is
ever a buffer that `:w` could write. Keys: `q` closes, `?` opens the
cheatsheet, and every native Vim motion, search, yank, and `gx` works. A
document that becomes `missing` or not `ready` while its buffer is open keeps
its last text and shows a virtual-line diagnostic naming the path.

On `companionChanged` naming its kind, an open buffer requests
`companionDocument` again and repaints,
keeping the cursor line and view. Each buffer keeps only the answer to its
latest request.

### 7.5 Opening the PDF (A3)

`ava-review.companion.pdf` takes the path only from
`companion.artifacts.walkthroughPdf.path`, which the engine built from the
pinned identity's `reviewDir` and `pdfName`.

- `ready`: call `vim.ui.open(path)` with the path as a single argument (no
  shell). When `vim.ui.open` returns an error, show an error toast naming the
  exact path and the error.
- Any other status (typed command only): an error toast naming the exact path
  and status, with the hint that `review-prep` writes the PDF when it writes a
  walkthrough.

### 7.6 Sessions, tabs, scopes, and failure modes

- **Scopes:** the same support for PR reviews (`origin/<baseRefName>`), local
  base-ref reviews, and `.`, `working`, and `staged`. The companion files are
  the pinned review directory's, so they always match what `review-prep`
  wrote for the same `--comparison`.
- **Tabs:** buffers are per tab through `buf_key`, and `companionChanged`
  fans out to every sibling tab of a `ReviewCore`, like other events.
  `ava-review.session.clone` gains `guide` and `companion` leaf kinds beside
  today's `conversation` kind (`snapshot.lua` records them, `editor.lua`
  reopens them), so `:tabnew` and the sidebar's `panel_open_tab` recreate an
  open Diff Guide or Markdown buffer in the new tab.
- **Retarget and link:** a new identity rebinds the watcher (section 3);
  open buffers refetch through the `companionChanged` that follows.
- **Read-only fallback after a crash:** open companion buffers keep their
  text; refetches fail quietly with one warning toast; the PDF action keeps
  working from the last known view.
- **Paused (drift):** reading continues; the Diff Guide header shows the
  existing `paused` state from `SessionView.protocol`.

### 7.7 Cheatsheet and highlights

`ava-review.views.cheatsheet` gains a "Diff guide and review notes" section:
the six palette ids, the Diff Guide keys (`<CR>`/`o`, `?`, `q`), and the
Markdown buffer keys (`q`, `?`, native `gx`). The renderers reuse existing
`AvaReview*` highlight groups; no new group is added.

## 8. Errors and malformed input

| Condition | Behavior |
| --- | --- |
| Review directory missing or removed | Every kind `missing`; the sidebar row disappears; open buffers keep their text with a diagnostic |
| `guide.json` invalid, newer, mismatched, unreadable, or over 1 MiB | Status and message in `companion.artifacts.guideJson`; the Diff Guide falls back to `guide.md`; the sidebar row shows `!`; nothing is written |
| A companion text file over 1 MiB, not UTF-8, unreadable, or not a regular file | Its status says why; `companionDocument` fails with `-32000` naming the path; the palette action stays visible so the reason can be seen |
| A file changes while being read | Previous mark kept, retried next tick |
| PDF missing, not a regular file, or the opener fails | Error toast with the exact path (section 7.5) |
| `companionDocument` before an identity is pinned | `-32000` |
| A companion poll IO error | Reported as that kind's `unreadable` with a diagnostic; a status or diagnostic change triggers the companion event without failing the session |

Ava Review never creates, repairs, moves, or deletes a companion file or
directory in any of these cases.

## 9. Testing

Red/green TDD throughout. Functions stay at or under 45 lines, no `unsafe`,
clippy pedantic and nursery clean.

### 9.1 Rust

| Area | Crate | Proves |
| --- | --- | --- |
| Guide decode | `review-protocol` | Every vendored `fixtures/guide` valid file decodes to `GuideDocument`; every invalid one fails with its expected substring; newer and missing versions; unknown fields refused |
| Companion store | `review-store-fs` | Each status for each kind; a symlink is `unreadable` and never followed; 1 MiB bound; non-UTF-8; atomic replace, same-size same-second rewrite, deletion, and recreation are detected; `touch` and `chmod` without a byte or status change are not; the PDF is never opened |
| Port contract | `review-core` (`fakes`) | The fake and `FsCompanionStore` pass the same `CompanionStore` contract |
| Join | `review-core` | Group order, `isChanged`, `notInGuide` in tree order, `noLongerChanged`, generated groups excluded from progress, local-only files, `mismatch` against the pinned label, badge progress following viewed changes elsewhere, and separate open local and PR counts that exclude resolved threads |
| Session | `review-core` | `companionChanged` carries exactly the changed kinds during polling; one event per tick after canonical events; no event when nothing changed; rebind on link and retarget emits all kinds when the directory changes; drift does not stop polling; no polling before the pin |
| RPC | `review-rpc` | `companionDocument` results and every error; socket refusal with `-32600`; `companionChanged` serialization; the 500 ms step runs the companion poll; protocol 16 in the handshake |
| Composition | `ava-review` | `serve` wires `FsCompanionStore`; the dependency rule test stays green |

### 9.2 Lua

- The fake engine moves to protocol 16, includes `companion` in its views,
  answers `companionDocument`, and can emit `companionChanged`.
- New specs: `guide_render_spec.lua` (pure structured, fallback, and empty
  states, `Notes:` line, muted generated group, folded newlines),
  `guide_view_spec.lua` (navigation keys, no viewed mutation, redraw on
  viewed and thread events with the cursor kept), `companion_doc_spec.lua` (buffer options, virtual-line
  header, literal Markdown including asset links and fenced Mermaid,
  refresh on its kind only),
  `companion_pdf_spec.lua` (`vim.ui.open` stubbed: exact path, error toasts).
- Updated specs: `panel_render_spec.lua` (row present only with `hasAny`,
  suffixes), `panel_view_spec.lua` (row opens and splits),
  `palette_and_open_picker_spec.lua` (six entries and predicates),
  `cheatsheet_spec.lua`, `rpc_spec.lua`, `session_lifecycle_spec.lua` (tab
  fan-out). `shortcut_conventions_spec.lua` stays green because
  `M.defaults.keys` gains nothing.

## 10. Finishing process migration (A6, A7, A8)

### 10.1 `AGENTS.md` (also read as `CLAUDE.md`)

"Mandatory code review and diff-review after implementing a plan" becomes
"Mandatory code review and review-prep walkthrough after implementing a
plan":

1. `/avandar-code-review` is unchanged.
2. **Run `review-prep` Prepare for the exact comparison.** Pass the branch's
   base explicitly: from the worktree root with `/review-prep <base>` (`$review-prep <base>`
   in Codex), for example `/review-prep main`. Prepare writes
   the guide, summary, test plan, explainer threads, and, when none exists
   yet, the walkthrough and its PDF in the XDG review directory. When a
   walkthrough already existed and Prepare reports it may be stale, run
   `/review-prep walkthrough <base>`
   explicitly before archiving.
3. **Archive only the Markdown walkthrough.** Find the directory with
   `ava-review state-path --comparison <base>` (or the `reviewDir` the skill
   printed). Copy `walkthrough.md` to
   `docs/code-walkthroughs/{YYYY-MM-DD}_m{N}-{short-plan-title}.md` (or the
   name without a milestone, as today). Request a text-only walkthrough
   with no capture dependencies for archiving. Commit only the walkthrough
   Markdown on the working branch (B4).

`just skills-install` may be run before these reviews to restore the ignored
generated skill directories. Nothing under them is edited by hand. If that run
rewrites `skills-lock.json` without a content change (formatting only),
restore it with `git checkout -- skills-lock.json` before committing.

The phase checklist's item "Finished diff-review and code walkthrough"
becomes "Finished review-prep and code walkthrough" in both examples, and
every other `/diff-review` and `.difit/` mention in that section is replaced.

### 10.2 Skills lock follow-up (A7)

`skills-lock.json` still pins the legacy `diff-review` and has no
`review-prep`; M6a leaves it unchanged. `docs/review-protocol-roadmap-status.md`
records the follow-up: once `review-prep` is published at a pushed `avandar`
commit, run
`npx skills remove diff-review` and
`npx skills add AvandarLabs/avandar --skill review-prep review-critique review-respond --agent claude-code cursor opencode codex`,
and commit the lock change. `docs/skills.md` gets one line pointing at that
follow-up. Until the swap, an agent uses a `review-prep` available to it.
M6a's own independent walkthrough uses the local `avandar` checkout's
`agent-skills/public-skills/skills/review-prep/` read-only: its scripts run
from there, write only to the XDG review directory, and nothing in `avandar`
is edited.

### 10.3 `.gitignore` (A8)

The `.difit/` line stays. Its comment becomes:

```gitignore
# Legacy difit and /diff-review output. Kept ignored as a safety net so stray
# legacy runs never reach Git; review-prep writes to the XDG state directory.
.difit/
```

## 11. Documentation

| File | Update |
| --- | --- |
| `docs/architecture.md` | New and changed crate and module rows (section 1), the companion watcher beside the 500 ms canonical poll, companion files as read-only entries in "State on disk", the new Lua modules, test list |
| `docs/protocol.md` | Requests table (`companionDocument`), notifications (`companionChanged`), types (`CompanionView`, `ArtifactView`, `GuideView`, `IdentityView.pdfName`), a version 16 entry, and a "Companion artifacts in protocol 16" section |
| `docs/decisions.md` | Companion artifacts are read-only and shown in dedicated buffers rather than a guide-ordered tree; the exact PDF path; literal Markdown rendering; the 1 MiB bound; the finishing process on `review-prep`; the deferred skill swap; `.difit/` kept ignored |
| `README.md` | The six actions, the sidebar row, where the files come from (`review-prep`), the PDF opener |
| `docs/review-protocol-roadmap-status.md` | The M6a row's progress and the section 10.2 follow-up |
| `docs/skills.md` | The pending swap from `diff-review` to `review-prep`, `review-critique`, and `review-respond` |
| `AGENTS.md`, `.gitignore` | Section 10 |

## 12. Risks and known limits

- **Stale walkthrough.** `review-prep` regenerates the guide when the diff
  changes but leaves an existing walkthrough alone. Ava Review shows whatever
  is on disk; the staleness signal is the skill's report, not the UI.
- **Uncommitted files in base-ref reviews** appear under "Not in guide" until
  they are committed and the guide is regenerated (M5 section 2.4).
- **`vim.ui.open` exit status.** Neovim detaches the opener, so a viewer that
  starts and then fails is not reported; only an immediate error is.
- **Rendered figures.** Open the walkthrough PDF for images and diagrams.
- **Skill availability.** Until the follow-up lock swap, a fresh clone does
  not install `review-prep` from `skills-lock.json`.

## Acceptance criteria

- A `review-prep` run against the same `--repo` and `--comparison` as an open
  review makes the sidebar row and the matching palette actions appear within
  one second, without a restart, and the Diff Guide shows its groups with
  viewed badges and open local and PR thread counts.
- Marking a file viewed in the sidebar, stream, or with
  `review_store.py viewed set` updates the Diff Guide's badge and progress
  without a companion event.
- Editing, replacing, or deleting any companion file is reflected in open
  buffers within one second, and `companionChanged` names exactly the changed
  kinds.
- An invalid, newer, or mismatched `guide.json` shows its diagnostic and the
  `guide.md` fallback, and Ava Review writes nothing in the review directory
  in any test.
- "Open Walkthrough PDF" passes exactly `<reviewDir>/pdfs/<pdfName>` to
  `vim.ui.open` and never another PDF in `pdfs/`.
- A symlinked companion file is refused. The walkthrough Markdown preserves
  relative asset links and Mermaid fences as source text.
- The sidebar tree, its keys, and next-file order behave exactly as before.
- `AGENTS.md` describes the `review-prep` finishing process, `.gitignore`
  carries the relabeled `.difit/` line, and `skills-lock.json` is
  byte-identical to the base.
- `just check` passes, both palette completeness suites and the shortcut
  conventions spec pass, and the documentation surfaces in section 11 match
  the shipped behavior.

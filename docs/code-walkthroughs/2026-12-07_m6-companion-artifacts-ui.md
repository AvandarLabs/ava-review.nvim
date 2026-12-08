# M6a: read-only companion artifacts in Ava Review

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>91</td><td>Insertions (+)</td><td>4,129</td></tr>
> <tr><td>Added</td><td>32</td><td>Deletions (-)</td><td>216</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+3,913</td></tr>
> </table>

</small>

## 1. Purpose

Review authors prepare a diff guide, a summary, manual checks, a walkthrough, and a PDF for a branch, but Ava Review previously made reviewers leave Neovim to find and read them. That separation also hid whether a guide still matched the open comparison and whether its file badges reflected current viewed marks and comments. This change gives the open review read-only access to the prepared material while leaving `review-prep` as its only writer.

This change:

- Pins every prepared artifact to the open review's branch and comparison (§4).
- Detects artifact replacement safely and reports changes on the existing protocol clock (§5).
- Adds read-only guide, Markdown, and PDF surfaces without changing file-tree navigation (§6).
- Rebinds open companion views only after an explicit review-scope change (§7).
- Advances both clients to protocol 16 and moves branch finishing to the canonical review preparation workflow (§8).

## 2. Background technical context

```text
crates/
├── review-protocol/              (changed)
│   └── ReviewIdentity            (changed)
├── review-store-fs/              (changed)
│   └── FsCompanionStore          (new)
├── review-core/                  (changed)
│   └── ReviewSession             (changed)
├── review-rpc/                   (changed)
│   └── stdio server              (changed)
└── review-model/                 (changed)
    └── SessionView               (changed)
lua/ava-review/
├── session/                      (changed)
├── render/guide.lua              (new)
└── views/
    ├── guide.lua                 (new)
    └── companion_doc.lua         (new)
```

<small>

| Unit | What it is |
| --- | --- |
| `ReviewIdentity` | The pinned address of one review, including its branch, comparison, XDG review directory<sup>G5</sup>, and exact PDF name. |
| `FsCompanionStore` | The read-only filesystem adapter that observes the six fixed artifact paths under one pinned review directory<sup>G5</sup>. |
| `ReviewSession` | The frontend-neutral review state and operation facade. It binds the companion store and rebuilds companion views from current files and threads. |
| `stdio server` | The JSON-RPC connection between Neovim and the Rust engine. Its existing protocol ticker now polls companion state too. |
| `SessionView` | The complete read model sent to a frontend after review events. Protocol 16 adds optional companion metadata and a live structured guide<sup>G6</sup>. |
| `session/` | The Lua session layer that receives engine events and fans updated views out to every Neovim tab sharing the review. |
| `render/guide.lua` | The pure Lua renderer for structured, fallback, and absent guide states. |
| `views/guide.lua` | The controller for one tab's dedicated Diff Guide buffer, including navigation, refresh, and stale-response protection. |
| `views/companion_doc.lua` | The controller for literal prepared Markdown in session-scoped, non-writable buffers. |

</small>

## 3. Prepared files flow through a fixed read-only boundary

The solution does not make Ava Review another review-artifact producer. `review-prep` writes six known paths, the Rust engine observes those exact paths, and Neovim paints only the view models or text the engine returns.

```mermaid
flowchart TD
    A[review-prep writes one review directory] -->|atomic text replacement| B[FsCompanionStore observes six fixed paths]
    B -->|validated metadata and structured guide| C[ReviewSession joins current review state]
    C -->|protocol 16 SessionView and companionChanged| D[Neovim read-only buffers]
    D -->|file navigation only| E[Existing changed-file views]
    D -->|one exact identity-derived path| F[System PDF viewer]
```
> *Only `review-prep` writes companion files. Ava Review observes fixed paths, carries current state over protocol 16, and never opens a review-directory file as an editable buffer.*

The six artifact kinds are `guideJson`, `guideMarkdown`, `summary`, `testPlan`, `walkthrough`, and `walkthroughPdf`. Text files are capped at 1 MiB. The PDF is observed only through metadata, because Ava Review needs to know whether the exact file is available but never needs its bytes.

The prepared guide has a second data path. The engine validates `guide.json`, verifies its `comparison` against the pinned identity, then joins its group order with the session's current changed files, viewed marks, and open local and GitHub thread counts. This makes prepared review order stable while badge values remain live.

## 4. The pinned review identity determines every artifact and guide status

This strand defines what Ava Review may read and how a guide becomes eligible for the structured view.

### 4.1 Fixed paths prevent directory search from choosing the wrong artifact

**File: `crates/review-protocol/src/companion.rs`**

```rust {2-9}
pub fn relative_path(self, pdf_name: &str) -> PathBuf {
    match self {
        Self::GuideJson => PathBuf::from("guide.json"),
        Self::GuideMarkdown => PathBuf::from("guide.md"),
        Self::Summary => PathBuf::from("summary.md"),
        Self::TestPlan => PathBuf::from("test-plan.md"),
        Self::Walkthrough => PathBuf::from("walkthrough.md"),
        Self::WalkthroughPdf => PathBuf::from(PDFS_DIR).join(pdf_name),
    }
}
```

`ReviewIdentity::companion_path` joins this relative path to the pinned review directory<sup>G5</sup>. The PDF name is computed from the branch slug and scope slug, so the opener cannot select a different PDF by listing the directory or accepting a caller-supplied path.

The pinned review<sup>G2</sup> remains absent until the engine resolves an identity. A pull-request session that is still loading therefore has no `CompanionView`, and a document request fails with `no pinned review directory` instead of guessing a scope.

### 4.2 A guide passes both document validation and comparison validation

The guide decoder first distinguishes invalid JSON or invalid version-1 structure from a format version newer than the binary supports. A decoded version-1 guide is still rejected for the structured view when its `comparison` differs from the pinned identity's label.

| `guide.json` condition | Status | Diff Guide behavior |
| --- | --- | --- |
| Path absent | `missing` | Use ready `guide.md`, or show the absent-guide message. |
| Invalid JSON, missing fields, unknown fields, or another version-1 rule failure | `invalid` | Show the validation diagnostic, then ready `guide.md` literally. |
| `version` greater than 1 | `newer` | Preserve the file, show the newer-version diagnostic, then use ready `guide.md`. |
| Valid guide for another comparison | `mismatch` | Name both comparisons and use ready `guide.md`. |
| Symlink, directory, FIFO, socket, permission failure, or invalid UTF-8 | `unreadable` | Show the fixed path and reason; never follow or repair the entry. |
| Text larger than 1 MiB | `tooLarge` | Report the size and refuse the document request. |
| Valid guide for the pinned comparison | `ready` | Build the structured guide<sup>G6</sup> with live session state. |

Invalid, newer, and mismatched inputs are soft failures. They remove only the structured `GuideView`; they do not fail the review session, change the files, or prevent a ready Markdown guide from being shown.

### 4.3 Structured guide progress uses current files rather than stored counts

The presenter keeps prepared group and file order, drops no guide metadata, and marks each guide path with `isChanged`. Rows that are no longer changed are omitted from the rendered roster and counted in a separate stale-file message. Current changed files absent from every group appear under `Not in guide` in the existing sidebar tree order.

Viewed progress counts only changed files in non-generated groups. A generated group's changed files may carry viewed marks, but its `reviewableCount` is zero. Open thread counts include only open threads and remain separated into local and GitHub values, so resolving a thread removes its badge without rewriting the guide.

## 5. The protocol ticker detects changes without accepting path swaps

This strand explains why a concurrent writer can replace artifacts atomically without letting a malicious or accidental path replacement redirect the reader.

### 5.1 One existing ticker polls canonical state, then companion state

The RPC server reuses its protocol interval, which is 500 ms in the normal server configuration. Under the same session lock it polls canonical protocol files first and companion artifacts<sup>G1</sup> second, then drains events in publication order. No new watcher thread or Lua filesystem watcher exists.

For each artifact, the store compares a fingerprint containing file type, device, inode, size, modification time, and change time. An unchanged fingerprint avoids a read. A changed text fingerprint triggers a bounded read and SHA-256 comparison; a touch that leaves status and bytes unchanged emits nothing. A PDF change compares fingerprints only.

When a kind's status, text bytes, or PDF fingerprint changes, one `companionChanged` event names exactly the changed kinds and carries a rebuilt `SessionView`. Viewed marks and review threads follow their existing events instead. Those events already carry rebuilt session views, so guide progress and thread badges update without inventing companion-file changes.

### 5.2 Text reads verify both the descriptor and the path before and after reading

**File: `crates/review-store-fs/src/companion/probe.rs`**

```rust {6-12,17-22}
fn read_open_text(
    path: &Path,
    mut file: File,
    expected: Fingerprint,
) -> io::Result<Option<String>> {
    let before = file.metadata()?;
    if !before.is_file()
        || Fingerprint::from(&before) != expected
        || !path_has_fingerprint(path, expected)
    {
        return Ok(None);
    }
    let mut bytes = Vec::new();
    (&mut file)
        .take(MAX_TEXT_BYTES + 1)
        .read_to_end(&mut bytes)?;
    if Fingerprint::from(&file.metadata()?) != expected
        || !path_has_fingerprint(path, expected)
        || bytes.len() as u64 > MAX_TEXT_BYTES
    {
        return Ok(None);
    }
    String::from_utf8(bytes)
        .map(Some)
        .map_err(|_| io::Error::new(ErrorKind::InvalidData, "not valid UTF-8"))
}
```

Unix opens add `O_NOFOLLOW | O_NONBLOCK`. `O_NOFOLLOW` refuses a final symlink, and `O_NONBLOCK` prevents a FIFO replacement from stalling the protocol tick<sup>G3</sup>. The four fingerprint comparisons close two different races: the open descriptor must still represent the originally observed regular file, and the path must still name that same file before and after the read. A rename after `open` therefore cannot make bytes from the old descriptor look current at a path that now names a different entry.

A change during reading returns no new observation. The store keeps the previous mark and retries on the next tick, so an atomic producer replacement cannot be lost. Stable invalid UTF-8 is cached until the file changes. A transient I/O error deliberately clears the cached fingerprint, which allows the next tick to recover even when the producer did not rewrite the file.

### 5.3 PDF availability also protects the parent directory

The PDF leaf is never opened, but leaf-only metadata is insufficient on Unix: `pdfs/` could be swapped for a symlink while the leaf is checked. The final implementation fingerprints the real `pdfs` directory before inspection, rejects a non-directory, and confirms the parent retains the same fingerprint afterwards. A directory replacement invalidates even a leaf result that appeared regular through the replacement.

```mermaid
stateDiagram-v2
    state "Changed during read;<br/>retain mark and retry next tick" as Retry
    [*] --> Missing
    Missing --> Ready: regular file appears and validates
    Ready --> Retry: file identity changes during read
    Retry --> Ready
    Ready --> Unreadable: stable validation fails
```
> *A mid-read replacement never commits a new mark. The next protocol tick<sup>G3</sup> either observes stable bytes or reports the current path's status.*

## 6. Neovim exposes exact read-only states without changing file navigation

This strand covers what a reviewer sees and how every surface avoids turning an external artifact into a writable editor file.

### 6.1 The palette and sidebar add entry points, not another file order

Six schema-backed actions appear only when their prerequisites are known: Open Diff Guide, Open Diff Guide Markdown, Open Prepared Summary, Open Manual Test Plan, Open Walkthrough Markdown, and Open Walkthrough PDF. A typed command still dispatches when an artifact is missing or invalid, which lets the action report its exact path and status.

When any artifact is present, one selectable `🧭 Diff guide` row appears directly below Conversation or Local Notes. A ready structured guide<sup>G6</sup> adds a muted `[viewed/total]` suffix. A non-missing, non-ready `guide.json` adds a muted `!`. The final review fix limits the title highlight to `Diff guide` and paints only the suffix with `AvaReviewMuted`.

The existing sidebar tree, filters, collapse state, file keys, and next-file order do not use guide order. The new row accepts the same main-window, tab, vertical split, and horizontal split targets as other panel documents.

### 6.2 The Diff Guide renders structured, fallback, and absent states

The exact text layout is represented below. The archived walkthrough is text-only, so this wireframe replaces a captured Neovim window.

```text
SIDEBAR                              MAIN WINDOW
Conversation                        Diff guide: feat/notes vs main
🧭 Diff guide [2/7]                 98 files · 9 groups · generated ... · 2/7 reviewable viewed
src/                                Notes: Prepared summary [prep-summary] · Manual test plan [test-plan]
  ...
                                     ## 1. Companion artifact protocol  (feature)  2/7 viewed
                                     Start with the fixed artifact vocabulary...
                                       ✓ crates/review-protocol/src/companion.rs  [2 · 1L]  defines artifact paths
                                         crates/review-model/src/companion_view.rs  defines frontend views

                                     ## Not in guide (1)
                                         src/new.rs
                                     3 guide files are no longer changed. Run :AvaReview prep to regenerate the guide.

Fallback when guide.json is newer:
guide.json newer: version 2 is newer than supported version 1

# Diff guide: feat/notes vs main
... literal guide.md text ...

Absent state:
No diff guide for main yet.
Run :AvaReview prep to prepare one.
```

Structured file rows reuse viewed, dismissed, modified, and local-only indicators, then add separate open GitHub and local thread counts plus the prepared file tag. `<CR>` and `o` open a changed file under the cursor. `?` opens help and `q` closes the buffer. No guide key changes viewed state.

If `guide.json` is absent, invalid, newer, mismatched, unreadable, or too large, a ready `guide.md` is requested through `companionDocument` and placed below the diagnostic without live badges. When neither representation is usable, the view names the comparison and offers `:AvaReview prep` when preparation is executable.

### 6.3 Markdown buffers contain only producer text

**File: `lua/ava-review/views/companion_buffer.lua`**

```lua {4-11}
function M.create_buffer(name, close)
    local buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buffer, name)
    local options = vim.bo[buffer]
    options.buftype = "nofile"
    options.bufhidden = "hide"
    options.swapfile = false
    options.modeline = false
    options.filetype = "markdown"
    options.readonly = true
    options.modifiable = false
    ...
end
```

Summary, manual test plan, walkthrough, and rendered guide Markdown use session-scoped URI buffers. The engine reads the file afresh for each request, and `nvim_buf_set_lines` paints the returned bytes as text. Ava Review never uses `:edit` on the source path, so `:w` cannot write back to the review directory<sup>G5</sup>. The source path, modification time, and diagnostic are virtual lines above line 1, which means a yank of the buffer copies the literal artifact and nothing Ava Review added.

An open document refetches only when its own kind changes or the review directory<sup>G5</sup> changes. It preserves window position and accepts only the response for its latest request. If a file disappears or becomes unreadable, the buffer keeps its last good text and displays the current diagnostic. If the engine crashes and the session becomes read-only, every companion surface keeps cached text and produces one shared warning instead of repeating a toast per tab.

### 6.4 The PDF opener receives one path and no shell command

The PDF action reads `companion.artifacts.walkthroughPdf.path`. When its status is `ready`, it calls `vim.ui.open(path)` with that path as one argument. Missing, unreadable, or immediately unopenable PDFs produce an error naming the same exact path. The code neither searches `pdfs/` nor constructs a shell string.

## 7. Drift keeps the old scope until retargeting rebinds every open view

This strand explains the lifecycle across branch drift, explicit retargeting<sup>G4</sup>, local-to-PR linking, sibling tabs, and asynchronous requests.

### 7.1 Paused drift continues to read the pinned review directory

When the worktree branch or base drifts, Ava Review pauses mutating review operations but does not silently change identity. Companion polling continues against the old pinned directory, and the Diff Guide header shows the existing paused diagnostic. This preserves the rule that artifacts belong to an explicit comparison rather than whichever branch happens to be checked out now.

`bind_companion` runs after the first identity pin, after a local review links to a pull request when the address changes, and after explicit retargeting<sup>G4</sup>. The store clears all fingerprints only when the directory or PDF name changes. The first poll under the new binding reports all six kinds, which gives every open surface one complete invalidation signal.

```mermaid
stateDiagram-v2
    state "Identity pending;<br/>no companion view" as IdentityPending
    state "Pinned review;<br/>read pinned directory" as Pinned
    state "Paused after drift;<br/>keep pinned directory" as Paused
    state "Rebound review;<br/>clear prior observations" as Rebound
    [*] --> IdentityPending
    IdentityPending --> Pinned: first identity is resolved
    Pinned --> Paused: branch or base drift is detected
    Paused --> Rebound: reviewer runs explicit retarget
    Rebound --> Pinned: all six paths are observed
```
> *Worktree drift pauses the session without moving its artifact scope. Only explicit retargeting<sup>G4</sup> binds the new review directory<sup>G5</sup>.*

### 7.2 Retargeting clears old text before any new response can paint

Each open document stores its bound review directory<sup>G5</sup> and a request counter. When a new `SessionView` names another directory, Lua increments or replaces the request generation, clears cached old-scope text, and issues a fresh request when appropriate. A response is accepted only if its generation is current, its returned path equals the current artifact path, and the session still names the same review directory.

The final review found a hidden-buffer edge case: an invalidated guide could retain old fallback text until a later ordinary refresh because hidden views avoid requests. The as-built fix paints the new header and clears old content even while hidden, adds a `BufWinEnter` refresh, and retries a failed fallback once on explicit reopening. Returning through native buffer navigation therefore cannot flash a previous review's guide.

### 7.3 Companion events fan out while buffers remain tab-local

One Rust `ReviewCore` can back several Neovim tabs. `companionChanged` updates the shared session view, redraws each panel, then asks the companion event module to refresh each tab's already-open guide and Markdown buffers. Ordinary viewed, thread, file, sync, head-move, and protocol events also refresh guide presentation because each carries a new `SessionView`.

Clone snapshots recognize guide and Markdown buffers as review UI. Opening a sibling review tab recreates the same leaf kind and cached text in a distinct buffer, so window-local cursor and scroll state remain independent.

## 8. Protocol 16 and repository workflow complete the read-only integration

This strand records the wire change, the evidence that the real writer and reader interoperate, and the repository workflow that now produces the artifacts this UI reads.

### 8.1 Both protocol peers advance together

Rust `PROTOCOL_VERSION` and Lua `M.PROTOCOL_VERSION` are both 16. The wire adds `IdentityView.pdfName`, optional `SessionView.companion`, `companionDocument { kind }`, and `companionChanged { kinds, view }`. `companionDocument` accepts only the four Markdown kinds and remains unavailable on the restricted Unix socket allowlist; agents connected through that socket do not gain arbitrary review-directory reads.

The document response preserves original UTF-8 text, including relative asset links, CRLF line endings, and fenced Mermaid source. The plugin does not resolve images or render diagrams in Markdown. The separate PDF action is the presentation path for rendered figures.

### 8.2 Tests cover contracts, races, UI behavior, and the real writer

Rust tests exercise every vendored guide fixture, exact path derivation, the fake and filesystem store contract, status transitions, guide joins, scope binding, event kinds, protocol routing, socket refusal, and composition. Dedicated Unix tests cover symlink and FIFO swaps, replacement after opening, PDF parent replacement, stable invalid UTF-8, and transient I/O recovery.

Lua specs cover structured, fallback, and absent rendering; literal read-only buffers; exact PDF opening; event fan-out; retarget<sup>G4</sup> invalidation; hidden-buffer refresh; sidebar suffix highlighting; palette predicates; split targets; and unchanged shortcut conventions. The real interoperability test starts `ava-review serve`, writes artifacts through the actual `review-prep` writer, requires matching `companionChanged` events within one second, reads literal Markdown through RPC, updates viewed state, and proves the prepared files' bytes and modification times remain unchanged.

The final reviewed revision passed `just check`, `just build`, all four canonical helper interoperability tests, and the real review-prep interoperability test with its one-second event deadline.

### 8.3 Repository finishing now archives only the independent Markdown walkthrough

The branch-finishing instructions now run `review-prep` Prepare for the exact base comparison after the Avandar code review. Prepare owns the guide, summary, test plan, explainer state, walkthrough, and PDF under the XDG state directory. The repository archives only the text-only walkthrough Markdown under `docs/code-walkthroughs/`.

The generated skill directories and `skills-lock.json` remain untouched in this milestone. A documented follow-up replaces the legacy review skill after the upstream packages are published. `.difit/` remains ignored as a safety net for stray legacy runs rather than as the active review location.

## 9. Decisions

- **The dedicated Diff Guide supplements the existing sidebar tree instead of replacing its order.** A guide-ordered tree was rejected because it would change file navigation, collapse behavior, shortcuts, and next-file advancement; evidence that reviewers need the guide as primary navigation would justify revisiting the choice.
- **Rust owns validation, filesystem observation, and the guide-to-review join.** Lua filesystem watchers were rejected because each frontend would otherwise duplicate safety and domain decisions; a frontend-specific artifact contract would reverse this choice.
- **Markdown stays literal and rendered figures remain in the exact PDF.** Rewriting asset links or rendering prepared Markdown inside Neovim was rejected because it would change producer bytes and add another renderer; a requirement for in-editor visual parity could justify a separate rendering design.
- **The existing protocol ticker observes companion paths.** A second thread was rejected because six metadata checks fit the current serialized polling boundary and preserve event order; measured ticker latency or filesystem cost would justify another mechanism.
- **Every text file is bounded at 1 MiB and every path is fixed by identity.** Unbounded reads and directory search were rejected because they weaken responsiveness and can select the wrong scope; a versioned contract for larger streamed artifacts would justify raising or replacing the bound.
- **Branch drift never retargets<sup>G4</sup> artifact reads implicitly.** Following the worktree automatically was rejected because it would display another comparison's notes inside a paused review; a product decision to make checkout itself authoritative would reverse this rule.

## 10. Deliberately not handled

- Ava Review does not generate, repair, regenerate, rename, or delete companion artifacts<sup>G1</sup>.
- The Markdown view does not render images or Mermaid diagrams. The exact prepared PDF remains the visual presentation.
- The sidebar file tree does not adopt prepared group order.
- The socket client cannot call `companionDocument`.
- Walkthrough staleness remains a `review-prep` workflow concern. Ava Review displays the bytes currently at the pinned path.
- The deferred skill-lock migration and legacy review-state cleanup remain later roadmap work.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Confirm the checkout names the reviewed commits and run the complete repository checks.

   ```sh
   git rev-parse main HEAD
   just check
   just build
   ```

   The expected revisions are `bdfa8260062bfb9d65a24a8258476c9e930e9ff0` for `main` and `868b8d7efd7dbffb87f5c56b984086b20d3e0ce1` for `HEAD`.

2. Run the canonical helper interoperability tests and the real review-prep writer test.

   ```sh
   : "${AVANDAR_CHECKOUT:?set AVANDAR_CHECKOUT to an avandar repository checkout}"
   AVA_REVIEW_M1_HELPER="$AVANDAR_CHECKOUT/agent-skills/public-skills/review-protocol/tools/review_store.py" \
     cargo test -p ava-review --test helper_interop -- --ignored
   ```

   ```sh
   AVA_REVIEW_PREP_SKILL_DIR="$AVANDAR_CHECKOUT/agent-skills/public-skills/skills/review-prep" \
     cargo test -p ava-review --test companion_interop -- --ignored
   ```

   The first command passes four ignored helper tests. The second passes the real writer test, whose artifact-event assertions use a one-second deadline.

3. Open this worktree in Neovim, run `:AvaReview local main`, then run `:AvaReview prep`. Confirm the `🧭 Diff guide` row appears below Conversation within one second without reopening the session.

4. Open **Diff guide** and confirm group order, orientation text, tags, separate PR and local thread counts, and generated-file muting. Mark a reviewable file viewed in the sidebar and add or resolve a local comment.

   - **Before this change:** prepared groups and notes were outside Neovim, so no live guide progress or thread badge existed in the review session.
   - **Now:** the open guide updates its viewed progress and local-thread count through ordinary review events without rewriting `guide.json`.

5. In an isolated XDG state root, keep a valid `guide.md`, replace `guide.json` first with invalid JSON and then with `{"version":2}`, and wait one second after each replacement. Confirm the view shows `invalid` and `newer` diagnostics respectively, followed by the literal Markdown fallback.

6. Remove both guide files in the isolated state. Confirm the guide says no guide exists for `main` and offers `:AvaReview prep`. An already open Markdown document must retain its last good text and show the missing-path diagnostic as virtual text above line 1.

7. Open **Prepared summary**, **Manual test plan**, and **Walkthrough Markdown**. For each buffer, run:

   ```vim
   :setlocal buftype? bufhidden? swapfile? modeline? readonly? modifiable? filetype?
   ```

   Confirm `buftype=nofile`, `bufhidden=hide`, `noswapfile`, `nomodeline`, `readonly`, `nomodifiable`, and `filetype=markdown`. Yanking the buffer must copy only the prepared file text, not its displayed path or modification time.

8. Run **Open Walkthrough PDF** and confirm the system viewer opens the PDF named by the current review identity. Temporarily rename that exact file in the isolated state and run the typed command again. Confirm the error names the expected path and does not open another PDF from the directory.

9. With a companion Markdown buffer open, check out another branch so the review pauses. Confirm the old pinned notes remain visible, then run `:AvaReview retarget`. Confirm cached old text clears, every artifact kind refreshes from the new directory, and returning to a hidden guide buffer cannot show the former branch header or fallback.

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Companion artifact | One review-prep file that Ava Review may display but never modify: the guide, summary, manual test plan, walkthrough, or exact walkthrough PDF. |
| **G2** Pinned review | The branch and comparison Ava Review committed to when it opened or explicitly retargeted<sup>G4</sup> a session. Files remain associated with this address even when the worktree later drifts. |
| **G3** Protocol tick | The recurring engine step that checks canonical review state and companion files, then publishes any resulting session events to Neovim. |
| **G4** Retarget | The explicit operation that moves a paused review to the branch and comparison currently observed in its worktree. |
| **G5** Review directory | The XDG state directory derived from repository, branch, and comparison. It contains shared review files plus a reserved viewer-private subdirectory. |
| **G6** Structured guide | A validated `guide.json` whose prepared groups are joined with the current review's changed files, viewed marks, and open comment counts. |

</small>

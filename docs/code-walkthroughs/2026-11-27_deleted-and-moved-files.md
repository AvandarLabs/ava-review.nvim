# Deleted and Moved File Indicators and Read-Only Deleted Buffers

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>38</td><td>Insertions (+)</td><td>828</td></tr>
> <tr><td>Added</td><td>4</td><td>Deletions (-)</td><td>145</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+683</td></tr>
> </table>

</small>

## 1. Purpose

When a pull request or local branch deleted a file, jpr's sidebar displayed `+0 -N` line counts instead of indicating that the file itself was removed, and opening that file created an empty writable Neovim buffer (`[New File]`) where typing or running `:w` could recreate the deleted file on disk. Moved and renamed files also lacked a sidebar or stream indicator showing where the file came from, and local renames could appear as duplicate deleted and added rows.

This change:

- Propagates file change status (`added`, `modified`, `deleted`, `renamed`), rename source<sup>G3</sup> paths, and deleted-file flags across the Rust engine and JSON-RPC protocol v13 (§4).
- Replaces line counts with a red `✕ deleted` indicator for deleted files and renders move/rename indicators in the sidebar and diff stream<sup>G1</sup> headers (§5).
- Opens deleted or missing-on-disk files in non-modifiable read-only buffers while keeping moved destination files editable (§6).

## 2. Background technical context

```text
crates/
├── review-model/src/
│   ├── pr.rs                                 (changed)
│   ├── view/mod.rs                           (changed)
│   └── diff.rs                               (changed)
├── review-store-fs/src/
│   └── format.rs                             (changed)
├── review-forge-github/src/
│   ├── graphql/documents.rs                  (changed)
│   └── graphql.rs                            (changed)
├── review-diff/src/
│   ├── text.rs                               (changed)
│   ├── overlay.rs                            (changed)
│   └── stream.rs                             (changed)
├── review-core/src/
│   ├── presenter.rs                          (changed)
│   └── session/
│       ├── diffs.rs                          (changed)
│       ├── sync.rs                           (changed)
│       └── local_files.rs                    (changed)
└── review-rpc/src/
    └── protocol.rs                           (changed)
lua/ava-review/
├── rpc.lua                                   (changed)
├── render/
│   ├── panel/
│   │   ├── tree.lua                          (changed)
│   │   └── file_row.lua                      (new)
│   └── stream.lua                            (changed)
└── views/
    ├── main_window.lua                       (changed)
    └── diff/
        ├── paths.lua                         (changed)
        └── init.lua                          (changed)
```

<small>

| Unit | What it is |
| --- | --- |
| `review-model/src/pr.rs` | Defines pull request and changed-file domain types (`ChangedFile`, `FileChangeKind`) shared by every crate. |
| `review-model/src/view/mod.rs` | Defines `SessionView` and `FileRow`, the read model frontends draw in the sidebar. |
| `review-model/src/diff.rs` | Defines `FileDiffView` and `StreamRow`, the read models for single-file overlays and the full diff stream<sup>G1</sup>. |
| `review-store-fs/src/format.rs` | Encodes and decodes versioned on-disk review state (`viewed.json`, `session.json`, `github.json`, `local.json`). |
| `review-forge-github/src/graphql.rs` | Parses GitHub GraphQL responses (including pull request file lists) into `review-model` types. |
| `review-diff/src/overlay.rs` | Builds `FileDiffView` from base and on-disk `FileText` values for unified and split single-file views. |
| `review-diff/src/stream.rs` | Builds `StreamView` rows (file headers, hunks, lines, notes, threads) across all changed files. |
| `review-core/src/session/sync.rs` | Pulls GitHub state into `ReviewSession`, reconciles viewed marks, and updates local worktree tracking. |
| `review-core/src/session/local_files.rs` | Merges pull request files with local worktree changes and migrates renames. |
| `review-core/src/presenter.rs` | Turns `ReviewSession` state into `SessionView` for frontends. |
| `lua/ava-review/render/panel/file_row.lua` | Pure Lua formatter that builds each sidebar file line and its highlight spans. |
| `lua/ava-review/render/stream.lua` | Pure Lua formatter that builds the full diff stream<sup>G1</sup> layout and file header lines. |
| `lua/ava-review/views/main_window.lua` | Opens a selected file from the sidebar or stream in the main Neovim editor window. |
| `lua/ava-review/views/diff/init.lua` | Requests `fileDiff` from the engine and draws unified extmark overlays or split base diffs on open buffers. |

</small>

## 3. Shape of the solution

This section gives the end-to-end data flow connecting the three strands: engine status detection (§4), sidebar and stream rendering (§5), and read-only buffer enforcement (§6). Every classification decision stays in Rust per the engine dependency rule, and Lua renders the view models and enforces Neovim buffer editability.

```mermaid
flowchart TD
    GH["GitHub GraphQL FILES query\nreturns path, counts, changeType"] --> CORE["ReviewSession in review-core\nenriches renames from BaseCache\nand deduplicates local old paths"]
    GIT["GitWorkspace in review-workspace-git\nreads merge-base renames and disk bytes"] --> CORE
    CORE --> VIEW["SessionView FileRow\ncarries status and previousPath"]
    CORE --> STREAM["StreamView File header\ncarries status and previousPath"]
    CORE --> DIFF["FileDiffView\ncarries isDeleted from missing disk"]
    VIEW --> PANEL["Neovim sidebar file_row.lua\ndraws deleted badge or move arrow"]
    STREAM --> SUI["Neovim stream.lua\ndraws deleted or move header"]
    VIEW --> MAIN["Neovim main_window.lua\nopens deleted files as nofile readonly"]
    DIFF --> GUARD["Neovim diff/init.lua\nlocks manual opens when isDeleted"]
```

> *All file-status classification and rename pairing happen in Rust inside `ReviewSession`, while Neovim consumes `status`, `previousPath`, and `isDeleted` over JSON-RPC protocol v13 to draw indicators and block edits on absent files.*

## 4. Engine status detection, rename enrichment, and protocol v13

This strand covers how the Rust engine determines whether each changed file was added, modified, deleted, or renamed, pairs renamed files with their merge-base source path, and sends that metadata over protocol v13 without breaking persisted `viewed.json` files.

### 4.1 Modeling file status with backward-compatible storage

`ChangedFile` (`crates/review-model/src/pr.rs`), `FileRow` (`crates/review-model/src/view/mod.rs`), and `StreamRow::File` (`crates/review-model/src/diff.rs`) each gain `status: FileChangeKind` (`added`, `modified`, `deleted`, or `renamed`, defaulting to `modified`) and `previous_path: Option<String>` (omitted when `None`). `FileDiffView` gains `is_deleted: bool`, set directly from `current.is_missing()` in `crates/review-diff/src/overlay.rs`.

Because `StoredChangedFile` in `crates/review-store-fs/src/format.rs` applies `#[serde(default)]` to both new fields, existing `viewed.json` version 1 files written by earlier builds deserialize cleanly with `status = Modified` and `previous_path = None` until the next sync populates them. Because the wire shape of `FileRow`, `StreamRow::File`, and `FileDiffView` changed, both `crates/review-rpc/src/protocol.rs` and `lua/ava-review/rpc.lua` bump `PROTOCOL_VERSION` from 12 to 13.

### 4.2 Conditional merge-base preparation for GitHub renames

GitHub's GraphQL `PullRequestChangedFile` exposes `changeType` (`ADDED`, `COPIED`, `DELETED`, `MODIFIED`, `CHANGED`, `RENAMED`) but does not expose `previousPath`. The local `BaseCache` in `crates/review-core/src/session/diffs.rs` already computes `(old_path, new_path)` pairs via `git diff-index --name-status -z -M <merge_base>`, stored in `base_cache.renamed_from`.

**File: `crates/review-core/src/session/sync.rs`**

```rust {4-11}
impl ReviewSession {
    fn reconcile_viewed_and_local_files(&mut self, incoming_files: &mut Vec<ChangedFile>) {
        ...
        if self.base_cache.merge_base.is_empty()
            && self
                .saved
                .files
                .iter()
                .any(|file| file.status == review_model::FileChangeKind::Renamed)
        {
            let _ = self.prepare_base();
        }
        ...
    }
}
```

Normally `sync` avoids calling `prepare_base()` so pull requests without local diffs do not trigger git fetches during initial sync. The highlighted guard calls `prepare_base()` during `sync` only when GitHub reported at least one `Renamed` file, so the very first `SessionView` returned to the sidebar already carries `previousPath`, while non-rename pull requests pay zero extra git cost. If `prepare_base()` fails (for example when offline without the base commit), the error is ignored and the sidebar still renders a generic move indicator (`↪ new.rs  moved`).

### 4.3 Local file classification and rename-source deduplication

When a file is moved or renamed in the local worktree (such as with `git mv old.rs new.rs`), `git diff-index --name-only -z <merge_base>` outputs both `old.rs` and `new.rs` because `--name-only` does not collapse renames. Without filtering, `refresh_local_files` would emit both a deleted `old.rs` row and a renamed `new.rs` row.

**File: `crates/review-core/src/session/local_files.rs`**

```rust {5-19}
impl ReviewSession {
    pub(super) fn refresh_local_files(&mut self) -> bool {
        ...
        let changed_set: BTreeSet<&str> = changed_paths.iter().map(String::as_str).collect();
        let paired_rename_sources: BTreeSet<String> = self
            .base_cache
            .renamed_from
            .iter()
            .filter(|(new_path, old_path)| {
                (saved_paths.contains(*new_path) || changed_set.contains(new_path.as_str()))
                    && !saved_paths.contains(*old_path)
                    && self
                        .ports
                        .workspace
                        .file_on_disk(old_path)
                        .ok()
                        .flatten()
                        .is_none()
            })
            .map(|(_, old_path)| old_path.clone())
            .collect();
        ...
    }
}
```

For example, when `src/old.rs` is renamed to `src/new.rs` and `src/old.rs` is no longer on disk, `renamed_from` contains `("src/new.rs", "src/old.rs")`. Because `src/new.rs` is tracked and `src/old.rs` is absent on disk, `src/old.rs` enters `paired_rename_sources` and is skipped from `local_files`. Each remaining local file is classified by `classify_local_file_change` in priority order: absent on disk (`Deleted`), present in `renamed_from` (`Renamed` with `previous_path`), missing at merge base<sup>G2</sup> (`Added`), otherwise `Modified`.

## 5. Sidebar and stream rendering for deleted and moved files

This strand covers how the Neovim sidebar (`lua/ava-review/render/panel/file_row.lua`) and full diff stream<sup>G1</sup> (`lua/ava-review/render/stream.lua`) present deleted and moved files using plain Unicode symbols compatible with terminals without Nerd Fonts.

Interactive Neovim terminal screenshots are blocked in this headless environment; the ASCII wireframe below shows the exact sidebar and stream header output verified by `tests/lua/panel_render_spec/tree_and_filter.lua` and `tests/lua/stream_render_spec.lua`.

```text
Sidebar panel (lua/ava-review/render/panel/file_row.lua):
  ▾ src/
      gone.rs  ✕ deleted [1]
      old_name.rs → new_name.rs
      ↪ edited_move.rs  ← old/dir/origin.rs  +3 -1
      ↪ unknown_origin.rs  moved
      regular.rs  +12 -3

Stream headers (lua/ava-review/render/stream.lua):
  ▾   src/gone.rs  ✕ deleted
  ▾   src/old_name.rs → src/new_name.rs
  ▸ ✓ old/dir/origin.rs → src/edited_move.rs  +3 -1
```

In `file_row.lua`, `build_file_stats_info` suppresses `+0 -N` for deleted files and returns `✕ deleted` highlighted with `AvaReviewRemoved`. For renamed files, `build_renamed_label` compares the directory of `previousPath` against the directory of `file.path`: a same-directory rename renders `old_name.rs → new_name.rs`, while a cross-directory move renders `↪ new_name.rs  ← old/dir/origin.rs`. Pure moves (`additions == 0` and `deletions == 0`) omit `+0 -0`; edited moves append `+x -y`.

## 6. Read-only deleted buffers and editable moved destinations

This strand prevents reviewers from accidentally editing or recreating deleted files or the absent original path of a moved file, while keeping the all-red unified diff overlay and split base diff working normally.

```mermaid
stateDiagram-v2
    [*] --> ScratchReadOnly: Sidebar or stream opens deleted file\nvia main_window.edit
    [*] --> WritableFile: User opens file on disk\n(including moved destination)
    [*] --> ManualMissing: User runs :edit on deleted\nor original moved path
    ManualMissing --> LockedReadOnly: fileDiff returns isDeleted = true\n(ava_review_deleted_readonly = true)
    LockedReadOnly --> WritableFile: File reappears on disk and\nfileDiff returns isDeleted = false
    ScratchReadOnly --> [*]: Buffer wiped on hide
```

> *Deleted files opened through jpr never create a writable file buffer on disk; manually opened missing paths are locked non-modifiable as soon as `fileDiff` confirms `isDeleted = true`.*

**File: `lua/ava-review/views/main_window.lua`**

```lua {7-14}
local function open_deleted_readonly_buffer(session, win, path)
    local buf_key = require("ava-review.session").buf_key(session)
    local buf_name = ("ava-review://deleted/%s/%s"):format(buf_key, path)
    local existing = vim.fn.bufnr(buf_name)
    local buf = (existing ~= -1 and vim.api.nvim_buf_is_valid(existing)) and existing or vim.api.nvim_create_buf(false, true)
    ...
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true
    vim.b[buf].ava_review_deleted_path = path
    local matched_filetype = vim.filetype.match({ filename = path })
    if type(matched_filetype) == "string" and matched_filetype ~= "" then
        vim.bo[buf].filetype = matched_filetype
    end
    ...
end
```

Setting `buftype = "nofile"`, `modifiable = false`, and `readonly = true` prevents both in-buffer edits (`E21`) and `:w` writes to the worktree, while matching `filetype` from `path` preserves syntax highlighting on the red virtual lines drawn by `ava-review.views.diff`. Because `lua/ava-review/views/diff/paths.lua` checks `vim.b[buf].ava_review_deleted_path` before requiring `buftype == ""`, unified overlays<sup>G4</sup>, split base diffs, thread markers, and `v` viewed toggles work identically on deleted-file buffers. For a moved file, `file.path` is the new path on disk, so `is_deleted_changed_file` returns `false` and `main_window.edit` opens the real editable file buffer.

As a second line of defense, `lua/ava-review/views/diff/init.lua` checks `diff.isDeleted == true` inside the `fileDiff` callback and sets `modifiable = false`, `readonly = true`, and `vim.b[buf].ava_review_deleted_readonly = true`, protecting any deleted or original-moved path opened manually with `:edit`. If that path later reappears on disk (for instance after a checkout or agent edit), the same callback restores `modifiable = true` and `readonly = false` on regular buffers that it previously locked.

## 7. Decisions

- **Compute file status and rename provenance in Rust and bump JSON-RPC protocol v12 to v13.** The alternative was guessing deleted and moved state in Lua using `vim.uv.fs_stat` and ad-hoc `git` calls; that was rejected because `docs/architecture.md` keeps review rules in generic `review-*` crates so future frontends inherit the same behavior. This choice would only be reversed if a client needed file-status indicators against an older engine binary without upgrading.
- **Call `prepare_base()` during `sync` only when GitHub reports at least one `Renamed` file.** The alternative was always preparing the merge-base cache on every `sync`; that was rejected to avoid adding a git subprocess or remote fetch to pull requests that contain no renames. Reversed if future features need merge-base metadata on every initial `sync`.
- **Open deleted files in a `buftype = "nofile"` read-only buffer rather than `:edit` with `nomodifiable`.** The alternative was opening the nonexistent worktree path via `:edit` and toggling `modifiable = false`; that was rejected because `:w!` could still write a new file back to the deleted path on disk. Reversed only if users need `:w` to resurrect deleted files from inside the diff view.

## 8. Deliberately not handled

- Unstaged local moves created with plain `mv` (where the new file is untracked in git) are not paired by `git diff-index -M`; they appear as a read-only `Deleted` old file and an editable `Added` new file until staged or committed.
- Binary deleted files still display the existing binary-file info message without attempting line rendering.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Rebuild the bundled Rust binary so Neovim speaks protocol v13:

   ```sh
   cargo build --release -p ava-review
   ```

2. In a git repository with a branch or pull request that deletes one file, renames one file in the same directory, and moves one file across directories, open Neovim and start a review with `:AvaReview local` or `:AvaReview open <number>`.
3. Inspect the left sidebar panel:
   - **Before this change:** the deleted file showed `+0 -N`, and moved files showed no rename indicator or old path.
   - **Now:** the deleted file shows `✕ deleted` in red without line counts, the same-directory rename shows `old.rs → new.rs`, and the cross-directory move shows `↪ new.rs  ← old/dir/old.rs`.
4. Press `<CR>` on the deleted file in the sidebar:
   - **Before this change:** Neovim opened an empty writable `[New File]` buffer where typing or `:w` could recreate the file.
   - **Now:** the all-red removed lines render as before, and typing (`i`, `dd`) or `:w` is blocked because `modifiable` is off and `buftype` is `nofile`.
5. Press `<CR>` on the moved/renamed file in the sidebar and confirm the new file opens as a normal editable buffer and saves to disk.
6. Run `:AvaReview stream` and confirm file headers display `✕ deleted` for deleted files and `old/path → new/path` for moved files.
7. Run the full automated check suite (formatting, clippy, Rust tests, and Lua specs):

   ```sh
   just check
   ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Diff stream | The scrolling multi-file diff view (`:AvaReview stream`) built from `StreamRow` entries (file headers, hunks, lines, notes, and threads). |
| **G2** Merge base | The common ancestor commit between the pull request's base branch and the checked-out `HEAD`, used as the left side of every diff. |
| **G3** Rename source | The original repository-relative path a moved or renamed file had at the merge base<sup>G2</sup> (`previousPath`). |
| **G4** Unified overlay | Extmarks and red virtual lines painted directly onto a Neovim file buffer to show additions and removals in place. |

</small>

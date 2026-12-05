# Deleted and Moved File Handling

## Intent

When a pull request or local branch deletes a file, showing `+0 -N` in the sidebar frames the change as line edits rather than a file deletion, and opening the file creates an empty modifiable Neovim buffer where the reviewer can accidentally type or `:w` to recreate the deleted file. Similarly, moved/renamed files need a clear sidebar and stream indicator showing where the file moved from, while ensuring only the new file is editable and the original (deleted/absent) path can never be edited.

## Goals

- Surface file change status (`added`, `modified`, `deleted`, `renamed`) and optional `previousPath` from the Rust review engine for both GitHub PR sessions and local worktree sessions.
- Render deleted files in the sidebar with a red Unicode icon (`✕ deleted`) instead of `+0 -N` line counts.
- Render moved/renamed files in the sidebar as a single row at the new path with a move indicator (`→`), showing `old.rs → new.rs` when renamed within the same directory or `new.rs ← old/dir/old.rs` when moved across directories, and omitting `+0 -0` on pure moves (showing `+x -y` only when content also changed).
- Reflect deleted and renamed status consistently in the full diff stream file headers (`StreamRow::File`).
- Keep the all-red diff overlay and split-view base for deleted files in the editor, while locking deleted or missing-on-disk buffers non-modifiable (`modifiable = false`, `readonly = true`, `buftype = "nofile"` when opened as deleted) so they cannot be edited or written back to disk.
- Keep moved files editable only at their new path; any original/deleted path stays non-editable.

## Non-Goals

- Changing how added or modified files display `+add -del` line counts.
- Introducing Nerd Font dependencies; all sidebar/stream symbols remain plain Unicode matching existing marks (`✓`, `●`, `✎`).
- Adding new `:AvaReview` commands or palette options.

## Approaches Considered

1. **Engine-driven status + `previousPath` + read-only deleted buffers (Selected):** Add `FileChangeKind` (`added`, `modified`, `deleted`, `renamed`) and `previous_path: Option<String>` to `ChangedFile`, `FileRow`, and `StreamRow::File`, plus `is_deleted: bool` on `FileDiffView` (bumping `PROTOCOL_VERSION` 12 -> 13). Populate status from GitHub GraphQL `changeType` and local `GitWorkspace::renames` / disk presence in Rust; draw indicators and enforce read-only deleted buffers in Lua. Keeps all review rules in Rust per the dependency rule.
2. **Lua-only filesystem heuristics:** Guess deleted/renamed status in Lua by running `git` or `fs_stat` per file. Rejected because it violates the engine dependency rule and would not work for future frontends or before local checkout matches GitHub.

## Key Design Decisions

- **Persistence compatibility:** `StoredChangedFile` in `review-store-fs` adds `status` (defaulting to `Modified`) and `previous_path` (omitted when `None`) with `#[serde(default)]`, keeping `viewed.json` version 1 backward-compatible.
- **Deduplicating local renames:** When `git diff-index -M` pairs `old_path -> new_path` in `BaseCache.renamed_from`, `refresh_local_files` omits `old_path` from `local_files` when `new_path` is already tracked and `old_path` does not exist on disk, preventing duplicate deleted + renamed rows.
- **Read-only guard in Lua:**
  - `main_window.edit` detects deleted files (via `FileRow.status == "deleted"` or missing file on disk for a changed path) and opens a read-only buffer (`modifiable = false`, `readonly = true`, `buftype = "nofile"`, `ava_review_deleted_path = path`) with the right filetype so syntax highlighting and the all-red unified overlay / split diff work without creating an editable `[New File]`.
  - `ava-review.views.diff.paths.buffer_to_changed_path` recognizes `vim.b[buf].ava_review_deleted_path` so overlays, split diffs, threads, and navigation work identically on deleted-file buffers.
  - `ava-review.views.diff.apply` also enforces `modifiable = false` / `readonly = true` whenever `diff.isDeleted == true` (e.g., if a user opened a deleted path manually via `:e`), and restores modifiability if a previously locked buffer exists on disk again.

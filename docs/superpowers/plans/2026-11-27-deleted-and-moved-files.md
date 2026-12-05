# Implementation Plan: Deleted and Moved File Handling

## Task 1: Model, Store, GitHub GraphQL, and Diff Views (Rust)
- Add `FileChangeKind` (`Added`, `Modified`, `Deleted`, `Renamed`) to `review-model` with `parse_github_change_type`.
- Add `status: FileChangeKind` and `previous_path: Option<String>` to `ChangedFile`, `FileRow`, and `StreamRow::File`; add `is_deleted: bool` to `FileDiffView`.
- Update `StoredChangedFile` in `review-store-fs` with `#[serde(default)]` backward compatibility.
- Update `FILES` GraphQL query and `parse_files_page` in `review-forge-github` to read `changeType`.
- Update `review-diff` (`FileText::is_missing`, `create_file_diff_view_with_threads`, `create_stream_view_from_inputs`) to propagate `is_deleted`, `status`, and `previous_path`.
- Bump `PROTOCOL_VERSION` to 13 in `crates/review-rpc/src/protocol.rs` and `lua/ava-review/rpc.lua`.
- Add unit tests covering serialization, defaults, GraphQL parsing, and diff/stream views.

## Task 2: Session Status & Rename Enrichment (Rust)
- In `review-core`, enrich `effective_files()` with `base_cache.renamed_from` (`status = Renamed`, `previous_path = Some(old_path)`) and disk absence (`status = Deleted` when missing on disk).
- In `refresh_local_files()` and `build_local_changed_file()`, detect `Added`, `Modified`, `Deleted`, `Renamed` (with `previous_path`) and skip rename source paths that are paired with a tracked destination and absent on disk.
- Propagate `status` and `previous_path` in `presenter::session_view` (`FileRow`).
- Add unit tests in `review-core` for PR deleted/renamed files, local deleted/renamed files, and presenter output.

## Task 3: Sidebar, Stream, and Read-Only Deleted Buffers (Lua)
- Update `lua/ava-review/render/panel.lua`:
  - Deleted files: render red `✕ deleted` in place of `+0 -N` (no line counts).
  - Renamed/moved files: render move indicator `→` with `old.rs → new.rs` (same directory) or `new.rs ← old/dir/old.rs` (cross-directory); show `+x -y` only when `additions > 0 or deletions > 0`.
- Update `lua/ava-review/render/stream.lua`:
  - `build_file_header`: render `✕ deleted` for deleted files and `old -> new` / move indicator for renamed files (omitting `+0 -0` on pure moves).
- Update `lua/ava-review/views/main_window.lua`, `lua/ava-review/views/diff/paths.lua`, and `lua/ava-review/views/diff/init.lua`:
  - Open deleted/missing files in a non-modifiable, read-only scratch buffer (`buftype = "nofile"`, `modifiable = false`, `readonly = true`, `ava_review_deleted_path = path`, filetype detected from `path`) so the all-red unified overlay and split diff render cleanly without allowing edits or `:w`.
  - Also lock any manually opened buffer whose `fileDiff` reports `isDeleted == true`, and unlock it if the file reappears on disk.
  - Ensure moved files open the editable new path on disk, while any deleted/original path is strictly read-only.
- Add Lua unit tests for panel rendering, stream headers, and read-only deleted/moved buffer behavior.

## Task 4: Documentation, Verification, and Review Gates
- Update `docs/protocol.md` and `docs/architecture.md` for protocol version 13 and deleted/moved file behavior.
- Run `just check` (fmt, clippy, Rust tests, Lua specs) and verify green.
- Run `/avandar-code-review`, fix any findings, re-verify `just check`, and commit.
- Run full `/diff-review`, copy walkthrough to `docs/code-walkthroughs/2026-11-27_deleted-and-moved-files.md`, and commit.

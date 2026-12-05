# Collapse Expanded File in Full Diff Stream with `h` or `<Left>` on File Header (`JPR-8`) Design

## Intent and Why

In the full branch diff stream (`ava-review.views.stream`), viewed files start collapsed as header-inclusive manual folds (`▸ ✓ path  +N -M`). Reviewers routinely expand a collapsed file with `l` or `<Right>` (historically relying on Neovim's default `foldopen` `hor` behavior), inspect the diff, and want the symmetrical `h` / `<Left>` motion on the file header line to collapse it back - as well as the ability to collapse any expanded unviewed file out of the way without marking it viewed.

Today three gaps break that symmetry:

1. **No `h` / `<Left>` collapse binding:** Pressing `h` or `<Left>` on an expanded file header moves horizontally instead of collapsing the file, and pressing `h` or `<Left>` on an already-collapsed file can unexpectedly open it via Neovim's `foldopen=hor` option.
2. **Unviewed files have no manual fold ranges:** `lua/ava-review/render/stream.lua` only records `layout.folds` entries when `row.folded` is true (viewed files). Pressing `h`, `<Left>`, `zc`, or `za` on an expanded unviewed or dismissed file's header does nothing because Neovim has no manual fold defined for that file.
3. **Split-mode `l` / `<Right>` desynchronizes panes:** Because `l` and `<Right>` are unmapped, pressing them on a collapsed file header in split stream mode triggers Neovim's native `foldopen=hor` only in the focused window, leaving the opposite split pane collapsed (and doing nothing at all if the user removed `hor` from `'foldopen'`).

`JPR-8` makes file folding in the full diff stream symmetrical across both unified and split modes: every file with body lines gets a manual fold range (viewed files start closed, unviewed/dismissed files start open), `h` / `<Left>` on a file header collapses the file in lockstep across split panes while preserving normal horizontal cursor movement on all body lines, and `l` / `<Right>` on a collapsed file expands it in lockstep across split panes while preserving normal horizontal movement on expanded lines.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Emit a fold range `{ first, last, closed }` in `layout.folds` for every file in the stream that has at least one body row below its header (`first < last`), with `closed = true` for `row.folded == true` (viewed files) and `closed = false` for expanded files (unviewed/dismissed). Header-only files (zero body rows) emit no fold range.
  - Add a pure helper `render.is_file_header_line(layout, line)` in `lua/ava-review/render/stream.lua`.
  - Update `lua/ava-review/views/stream/folds.lua` so:
    - `M.set_folds(win, folds)` creates every manual fold range, immediately opens entries where `fold.closed == false`, and preserves the window's view (`winsaveview` / `winrestview`) across redraws.
    - `M.foldtext()` replaces a leading `▾` with `▸` before sanitizing with `vim.fn.strtrans`, so manually collapsed unviewed or dismissed files render with the collapsed `▸` glyph while preserving their viewed-status marker (`▸   path  +N -M` or `▸ ● path  +N -M`).
    - `M.toggle_fold(session, command)` resolves the paired split window within `session.tab` and runs `syncbind` after toggling across split panes.
  - Bind Normal-mode `h`, `<Left>`, `l`, and `<Right>` on both `main` and `left` stream buffers in `lua/ava-review/views/stream/navigation.lua`:
    - `h` / `<Left>`: no-op when already on a closed fold (never triggers `foldopen=hor`); collapses the file via `toggle_fold(session, "zc")` when on an expanded file header line with `foldlevel(line) > 0`; falls back to native horizontal motion (`vim.v.count1` + `"h"` or `<Left>`) everywhere else (body lines, hunks, notes, threads, filler lines, and header-only files).
    - `l` / `<Right>`: normalizes cursor to `foldclosed(line)` and expands via `toggle_fold(session, "zo")` when on a closed fold (synchronized across split panes, independent of `'foldopen'`); falls back to native horizontal motion (`vim.v.count1` + `"l"` or `<Right>`) on expanded lines (including expanded file headers so long paths can still scroll horizontally).
  - Document the new stream fold shortcuts in the keyboard shortcuts cheatsheet (`lua/ava-review/views/cheatsheet.lua`) and active docs (`README.md`, `docs/architecture.md`, `docs/decisions.md`).
  - Cover all unified, split, content-movement, count-prefix, header-only, and cheatsheet behaviors with headless Neovim Lua specs.
- **Non-Goals:**
  - Persisting manual stream fold overrides across full stream redraws (`docs/decisions.md` documents that stream folds rebuild on draw).
  - Mutating buffer header text (`▸` vs `▾`) when a viewed file is temporarily expanded with `zo` / `l` (stream buffers stay `modifiable = false` outside `M.fill`).
  - Adding configurable `setup({ keys = ... })` entries or `<Plug>` mappings: stream buffers are Tier 3 read-only surfaces (`AGENTS.md`), matching `zo`, `zc`, `za`, `v`, `]f`, and `]h`.
  - Changing any Rust crates (`crates/`), JSON-RPC protocol, or `:AvaReview` Command Palette schema.
- **Anti-Goals:**
  - Collapsing a file when pressing `h` or `<Left>` inside its diff contents (hunks, code lines, notes, threads, or split filler lines).
  - Allowing `h` or `<Left>` on an already-collapsed file to fall through to native horizontal motion and accidentally open the fold via `'foldopen'`.
  - Binding `h`, `<Left>`, `l`, or `<Right>` in Visual or Operator-pending mode (which would break visual range comments `gc`/`gC` and yanking).

## Approaches Considered

1. **Pre-create manual fold ranges for all files with body rows (`layout.folds` with `closed` flag) + Normal-mode `h`/`<Left>` and `l`/`<Right>` handlers in `navigation.lua` (Chosen):**
   - Gives every file with body rows consistent manual folding for `h`/`<Left>`, `l`/`<Right>`, `zo`/`zc`/`za`, `<2-LeftMouse>`, and native `zM`/`zR`.
   - Keeps `layout.folds` as the single source of truth for stream folds while staying backwards-compatible in `set_folds` when `fold.closed` is omitted (defaults to closed).
   - Preserves `topline` and `lnum` on redraw via `winsaveview()` / `winrestview()` inside `set_folds`, which is required now that unviewed files also create manual folds.
   - Keeps split panes synchronized on both `h`/`<Left>` collapse and `l`/`<Right>` expand regardless of the user's `'foldopen'` setting.
2. **Viewed-files-only fold ranges (keep `layout.folds` unchanged, only bind `h`/`<Left>` and `l`/`<Right>`) (Rejected):**
   - Pressing `h` or `<Left>` on an expanded viewed file collapses it, while pressing the same key on an expanded unviewed file header right above it does nothing. That breaks user expectations and fails the acceptance criterion for collapsing any expanded file on its header line.
3. **Create manual folds lazily inside `handle_left` only when `h`/`<Left>` is pressed on an unviewed file (Rejected):**
   - Duplicates fold-range calculation between `render/stream.lua` and `views/stream/navigation.lua` and leaves `zc` / `za` broken on unviewed files until `h` has been pressed at least once.

## Component Design

### 1. Stream Layout & File Header Lookup (`lua/ava-review/render/stream.lua`)

- Replace `close_fold(layout, first_line, last_line)` with `record_file_fold(layout, first_line, last_line, is_closed)`:
  - When `first_line and first_line < last_line`, appends `{ first = first_line, last = last_line, closed = is_closed == true }` to `layout.folds`.
- In `M.create_layout_from_stream(stream, opts)`:
  - Track `file_start` and `is_file_closed` for every `row.kind == "file"` (recording the previous file's range before starting the next, and recording the final file's range after the loop).
  - Header-only files (`file_start == last_line`) still produce no fold entry.
  - Keep `M.build_file_header(row)` unchanged so viewed files retain `▸ ✓` and unviewed/dismissed files retain `▾` in buffer lines.
- Add pure helper `M.is_file_header_line(layout, line)`:
  - Validates `layout`, `layout.files`, and numeric `line`, calls `M.find_file_at_line(layout, line)`, and returns `file ~= nil and file.line == line`.

### 2. Stream Fold Management (`lua/ava-review/views/stream/folds.lua`)

- **`M.foldtext()`:**
  - Read `vim.fn.getline(vim.v.foldstart)`, replace a leading `"▾"` with `"▸"` via `line_text:gsub("^▾", "▸")`, and return `{ { vim.fn.strtrans(collapsed_line), "AvaReviewFileHeader" } }`.
  - Viewed collapsed headers (`▸ ✓ ...`) are unchanged; manually collapsed unviewed (`▾   ...`) and dismissed (`▾ ● ...`) headers display with `▸` while keeping their viewed-status marker and control-byte sanitization.
- **`M.set_folds(win, folds)`:**
  - Inside `vim.api.nvim_win_call(win, ...)`: save `local saved_view = vim.fn.winsaveview()`, run `silent! normal! zE`, create each fold with `("%d,%dfold"):format(fold.first, fold.last)`, immediately open folds with `fold.closed == false` via `("silent! %dfoldopen"):format(fold.first)`, and restore `vim.fn.winrestview(saved_view)`.
  - `winrestview` preserves `lnum` and `topline` for open folds and does not reopen closed folds when `saved_view.lnum` falls inside a closed fold.
- **`M.toggle_fold(session, command)`:**
  - Extract `find_tab_window_for_buf(session, buf)` to prefer the window in `session.tab` when resolving `main_win` for split synchronization, falling back to `wins[1]`.
  - Execute `command` at `cursor_line` across `{ current_win }` (unified) or `{ current_win, peer_win }` (split).
  - When `#windows > 1`, run `vim.cmd("syncbind")` inside `current_win` so both split windows keep aligned scroll positions.

### 3. Stream Navigation Keymaps (`lua/ava-review/views/stream/navigation.lua`)

- Precompute replaced termcodes once at module scope:
  - `LEFT_MOTION = vim.api.nvim_replace_termcodes("<Left>", true, false, true)`
  - `RIGHT_MOTION = vim.api.nvim_replace_termcodes("<Right>", true, false, true)`
- Add `run_horizontal_motion(motion)`:
  - Executes `vim.cmd("silent! normal! " .. vim.v.count1 .. motion)` so Normal-mode counts (such as `3h`, `2<Left>`, `4<Right>`) and `'whichwrap'` semantics for `h` vs `<Left>` and `l` vs `<Right>` work natively without remapping.
- Add `handle_left(stream_mod, session, fallback_motion)`:
  - Reads `line = vim.api.nvim_win_get_cursor(0)[1]`.
  - If `vim.fn.foldclosed(line) ~= -1`, returns immediately (idempotent no-op; prevents `'foldopen'` `hor` from opening an already-collapsed file).
  - If `layout` exists and `render.is_file_header_line(layout, line)` and `vim.fn.foldlevel(line) > 0`, calls `stream_mod.toggle_fold(session, "zc")`.
  - Otherwise runs `run_horizontal_motion(fallback_motion)`.
- Add `handle_right(stream_mod, session, fallback_motion)`:
  - Reads `line = vim.api.nvim_win_get_cursor(0)[1]` and `closed_start = vim.fn.foldclosed(line)`.
  - If `closed_start ~= -1`, places cursor at `{ closed_start, 0 }` (normalizing any logical line inside a closed fold onto its file header so an immediate `h` collapses it back) and calls `stream_mod.toggle_fold(session, "zo")`.
  - Otherwise runs `run_horizontal_motion(fallback_motion)`.
- Bind Normal-mode (`"n"` only, `nowait = true`) mappings for `h`, `<Left>`, `l`, and `<Right>` in `map_keys(stream_mod, session, buf)` (which runs for both `main` and `left` stream buffers). Visual and Operator-pending modes remain untouched.

### 4. Cheatsheet and Documentation

- **`lua/ava-review/views/cheatsheet.lua`:** Add `h / <Left>`, `l / <Right>`, and `zo / zc / za` rows to `create_diff_section_from_keys` (`Diff & Stream Views`), matching the `PR Sidebar Panel` key formatting (`"h / <Left>"`, `"l / <Right>"`).
- **`README.md`:** Add `h / <Left>`, `l / <Right>`, and `zo / zc / za` to the stream key table and update the fold note beneath it.
- **`docs/architecture.md`:** Update the `ava-review.render.stream` and `ava-review.views.stream` entries to describe all-file fold ranges (`closed` flag), `is_file_header_line`, `foldtext()` `▸` normalization, and synchronized `h`/`<Left>` / `l`/`<Right>` stream folding.
- **`docs/decisions.md`:** Update "The stream's known limits" (noting that `zo`/`zc`/`za`/`h`/`<Left>`/`l`/`<Right>` mirror folds between split halves while unmapped raw Vim fold commands do not) and the header-inclusive stream folding note under directory-level viewed toggling.

### 5. Test Strategy (Red/Green TDD)

- **`tests/lua/stream_render_spec.lua`:**
  - Verify `layout.folds` records `{ first, last, closed }` for all files with body rows (`closed = false` for unviewed/dismissed, `closed = true` for viewed) and omits header-only files.
  - Verify `stream.is_file_header_line(layout, line)` for file headers, body rows, out-of-range lines, and `nil` layouts.
- **`tests/lua/stream_view_spec/folds.lua`** (loaded by `tests/lua/stream_view_spec.lua`):
  - Exercise real Normal-mode keypresses (`nvim_feedkeys(..., "xt", false)`) in headless Neovim:
    - Unified mode: `l`/`<Right>` expand collapsed viewed file (including when `'foldopen'` is empty and when cursor starts on a hidden line inside the closed fold), `h`/`<Left>` on header line (col 0 and mid-line) collapse it back, `h`/`<Left>` on already-collapsed file stays collapsed.
    - Unified mode: `h`/`<Left>` on expanded unviewed file header collapses it and renders `▸` in `foldtext()`, `l`/`<Right>` expands it back, and `l`/`<Right>` on an already-expanded header moves horizontally.
    - Unified mode: `h`, `3h`, `<Left>`, `2<Left>`, `l`, and `2<Right>` on hunk headers and diff code lines move the cursor horizontally without collapsing the file.
    - Unified mode: `h`/`<Left>` on a header-only file (no body lines) moves horizontally cleanly with no error.
    - Split mode: `h`, `<Left>`, `l`, and `<Right>` synchronize fold state across both `main_win` and `left_win` when triggered from either pane, while `h`/`<Left>` inside file contents in either pane performs normal horizontal movement without collapsing either pane.
- **`tests/lua/cheatsheet_spec.lua`:**
  - Verify `h / <Left>`, `l / <Right>`, and `zo / zc / za` stream fold entries appear in the default cheatsheet layout with no em dashes.
- **Full verification:** Run `just check` (`fmt-check`, `lint`, `test`, `test-lua`).

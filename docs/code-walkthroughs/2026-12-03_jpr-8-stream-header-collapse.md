# Collapse Expanded File in Full Diff Stream with `h` or `<Left>` on File Header

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>9</td><td>Insertions (+)</td><td>383</td></tr>
> <tr><td>Added</td><td>1</td><td>Deletions (-)</td><td>20</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+363</td></tr>
> </table>

</small>

## 1. Purpose

In `ava-review.nvim`'s full branch diff stream<sup>G2</sup>, viewed files start collapsed onto a single header line as manual Neovim folds. Reviewers could expand a collapsed viewed file with `l` or `<Right>` through Neovim's default `foldopen` horizontal-motion rule, but pressing `h` or `<Left>` on that file's header line moved the cursor horizontally instead of collapsing it back, and pressing `h` or `<Left>` on an already-collapsed file could open it unexpectedly. Expanded unviewed and dismissed files had no manual fold<sup>G4</sup> ranges at all, so reviewers could not collapse them temporarily without marking them viewed. In side-by-side split stream mode<sup>G5</sup>, unmapped `l` and `<Right>` opened only the focused pane, leaving the paired base or head pane collapsed out of alignment.

This change:

- Gives every file with diff body rows a manual fold<sup>G4</sup> range while preserving viewport scroll on redraw and showing `▸` on collapsed headers (§4).
- Maps `h` and `<Left>` to collapse expanded files on header lines and `l` and `<Right>` to expand collapsed folds across split panes (§5).
- Documents the new stream fold shortcuts in the keyboard cheatsheet modal and user documentation (§6).

## 2. Background technical context

```text
lua/ava-review/
├── render/
│   └── stream.lua          (changed)
└── views/
    ├── cheatsheet.lua      (changed)
    └── stream/
        ├── init.lua
        ├── folds.lua       (changed)
        └── navigation.lua  (changed)
```

<small>

| Unit | What it is |
| --- | --- |
| `render/stream.lua` | Pure layout builder turning engine `StreamView` rows into unified/split columns, file headers, anchors, and fold ranges<sup>G1</sup>. Called by `views/stream/init.lua` and `navigation.lua`. |
| `views/cheatsheet.lua` | Centered floating keyboard shortcuts modal (`:AvaReview keys` and `?` in read-only views) combining `ava-review.config.keys` with fixed view shortcut rows. |
| `views/stream/init.lua` | Lifecycle controller for `ava-review://stream/<n>` and split `/base` buffers; places the scroll-bound left window and delegates fold setup and keymaps to `folds.lua` and `navigation.lua`. |
| `views/stream/folds.lua` | Manages manual fold<sup>G4</sup> options, single-line `foldtext`, draw-time fold creation, and split-pane fold toggling; re-exported onto `ava-review.views.stream` by `init.lua`. |
| `views/stream/navigation.lua` | Binds read-only Normal-mode navigation and fold keys (`h`/`<Left>`, `l`/`<Right>`, `zo`/`zc`/`za`, `]f`/`[f`, `]h`/`[h`, `<CR>`, `v`, `?`) on main and split-left stream buffers. |

</small>

## 3. Shape of the solution

This section connects the pure stream layout renderer to the Neovim fold and keymap handlers that drive interactive collapsing and expansion. Two strands work together: Strand 4 establishes a manual fold<sup>G4</sup> range for every file with diff body rows and renders collapsed headers consistently across redraws, and Strand 5 binds `h`/`<Left>` and `l`/`<Right>` to operate on those fold ranges<sup>G1</sup> while keeping horizontal cursor movement intact on body lines and keeping split panes aligned.

```mermaid
%%{init: {'themeVariables': {'fontSize': '18px'}, 'flowchart': {'wrappingWidth': 360, 'nodeSpacing': 32, 'rankSpacing': 34}}}%%
flowchart TD
  A["Engine sends StreamView rows -> render/stream.lua<br/>builds layout.files, layout.folds (with closed flag),<br/>and exposes is_file_header_line"]
  B["views/stream/init.lua fills buffers, places main +<br/>optional split left window, and calls folds.set_folds"]
  C["views/stream/folds.lua creates all manual folds,<br/>opens entries where closed is false, restores view"]
  D["Reviewer presses h, Left, l, or Right<br/>in main or split left stream window"]
  E["views/stream/navigation.lua checks foldclosed,<br/>is_file_header_line, and foldlevel"]
  F["folds.toggle_fold runs zc or zo<br/>on both split panes in active tab<br/>and runs syncbind"]
  G["Native horizontal motion runs with<br/>vim.v.count1 preserving whichwrap"]
  A -->|"layout columns and folds"| B
  B -->|"window id + layout.folds"| C
  C -->|"ready stream window"| D
  D -->|"Normal-mode keypress"| E
  E -->|"header collapse or closed-fold expand"| F
  E -->|"body line, expanded right, or header-only"| G
```

> *Every foldable file receives a manual fold<sup>G4</sup> range during stream draw, so both `h`/`<Left>` on expanded file headers and `l`/`<Right>` on collapsed folds route through `folds.toggle_fold` across split panes without duplicating range math.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **StreamView** | JSON-RPC payload of ordered file headers, hunks, diff lines, notes, and threads produced by the Rust engine. |
> | **layout.folds** | List of `{ first, last, closed }` 1-based line ranges covering each file that has body rows below its header. |
> | **foldclosed** | Neovim built-in returning the first line of the closed fold containing a line, or `-1` when the line is visible. |
> | **foldlevel** | Neovim built-in returning the fold nesting depth at a line (`0` when no fold covers the line). |
> | **syncbind** | Neovim command that aligns `scrollbind` windows so paired split stream panes share the same top line. |
> | **whichwrap** | Neovim option controlling whether horizontal motions wrap across line boundaries (`h`/`l` separately from `<Left>`/`<Right>`). |

## 4. Every file with diff body rows gets a manual fold range that survives redraws without scrolling

This strand explains how `lua/ava-review/render/stream.lua` records fold ranges<sup>G1</sup> for every file that has body rows and how `lua/ava-review/views/stream/folds.lua` applies those open and closed folds on draw without disrupting scroll position or header glyphs.

### 4.1 Recording open and closed fold ranges for every foldable file

This subsection covers the changed `layout.folds` data shape in `lua/ava-review/render/stream.lua` and the resulting lifecycle of each file section in a stream window.

**File: `lua/ava-review/render/stream.lua`**

```lua {3-7}
local function record_file_fold(layout, first_line, last_line, is_closed)
    if first_line and first_line < last_line then
        layout.folds[#layout.folds + 1] = {
            first = first_line,
            last = last_line,
            closed = is_closed == true,
        }
    end
end
```

**File: `lua/ava-review/render/stream.lua`**

```lua {3-4,9-11,15}
function M.create_layout_from_stream(stream, opts)
    ...
    local file_start
    local is_file_closed = false
    local hunk_index = 0
    for _, row in ipairs(stream.rows or {}) do
        local line = #layout.columns[1].lines + 1
        if row.kind == "file" then
            record_file_fold(layout, file_start, line - 1, is_file_closed)
            file_start = line
            is_file_closed = row.folded == true
            ...
        end
    end
    record_file_fold(layout, file_start, #layout.columns[1].lines, is_file_closed)
    return layout
end
```

Neovim's manual `zc` and `za` fold commands require an existing fold range<sup>G1</sup> on the cursor line, so emitting `layout.folds` entries only for viewed files would leave unviewed and dismissed files uncollapsible. Recording a fold range for every `row.kind == "file"` whenever `first_line < last_line` gives every file with hunks, diff lines, notes, or file threads a uniform fold boundary, while still omitting header-only files<sup>G3</sup> (zero body rows) where `first_line == last_line`.

For a unified stream containing unviewed `a.rs` (lines 1 to 5), viewed `b.rs` (lines 6 to 8), dismissed binary `c.png` with a note row (lines 9 to 10), and header-only `empty.rs` (line 11), `layout.folds` contains three entries: `{ first = 1, last = 5, closed = false }`, `{ first = 6, last = 8, closed = true }`, and `{ first = 9, last = 10, closed = false }`, with no entry for line 11.

```mermaid
%%{init: {'themeVariables': {'fontSize': '18px'}}}%%
stateDiagram-v2
  direction TB
  [*] --> NoFold: Header-only file (zero body rows)
  [*] --> Open: Stream draw (unviewed / dismissed, closed = false)
  [*] --> Closed: Stream draw (viewed, closed = true)
  Open --> Closed: h / Left on header, zc / za, or redraw after viewed
  Closed --> Open: l / Right, zo / za, 2-LeftMouse, or redraw after unviewed
  Closed --> Closed: h / Left (idempotent no-op)
```

> *Foldable files move symmetrically between open and closed states in memory and reset to their viewed-derived initial state whenever the stream redraws; header-only files<sup>G3</sup> never enter a fold state.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **closed** | Boolean flag on each `layout.folds` entry (`true` for `VIEWED` files, `false` for `UNVIEWED` and `DISMISSED`). |
> | **zc / zo / za** | Standard Vim manual fold<sup>G4</sup> commands mapped in stream buffers to close, open, or toggle a fold across split panes. |
> | **2-LeftMouse** | Double-click mapping on stream buffers that expands a closed fold in place instead of opening the real file. |

### 4.2 Applying open and closed folds while preserving viewport scroll and collapsed glyphs

This subsection explains why `set_folds` saves and restores the window view around manual fold<sup>G4</sup> creation and why `foldtext` normalizes leading header indicators.

**File: `lua/ava-review/views/stream/folds.lua`**

```lua {3,7-9,11}
function M.set_folds(win, folds)
    vim.api.nvim_win_call(win, function()
        local saved_view = vim.fn.winsaveview()
        vim.cmd("silent! normal! zE")
        for _, fold in ipairs(folds) do
            vim.cmd(("%d,%dfold"):format(fold.first, fold.last))
            if fold.closed == false then
                vim.cmd(("silent! %dfoldopen"):format(fold.first))
            end
        end
        vim.fn.winrestview(saved_view)
    end)
end
```

Neovim's `:first,last fold` command always creates a closed fold and jumps the window cursor to `first`. Once unviewed files also create manual folds<sup>G4</sup> during draw, a 100-line unviewed file scrolled to `topline = 50, lnum = 60` would snap back to line 1 on every redraw unless `set_folds` captures `winsaveview()` beforehand and calls `winrestview(saved_view)` afterwards. In Neovim, `winrestview` restores both `topline` and `lnum` for open folds and keeps closed folds closed even when `saved_view.lnum` falls inside a newly closed fold range<sup>G1</sup>. Checking `fold.closed == false` explicitly preserves backwards compatibility with callers that omit `closed` (defaulting to closed).

**File: `lua/ava-review/views/stream/folds.lua`**

```lua {3-4}
function M.foldtext()
    local line_text = vim.fn.getline(vim.v.foldstart)
    local collapsed_line = line_text:gsub("^▾", "▸")
    return { { vim.fn.strtrans(collapsed_line), "AvaReviewFileHeader" } }
end
```

Because `render/stream.lua` writes `▾   a.md  +1 -0` for unviewed files and `▾ ● d.md  +1 -0` for dismissed files into the read-only buffer, collapsing one of those files without modifying `foldtext()` would display a downward `▾` arrow on a collapsed fold. Replacing only a leading `▾` with `▸` before `vim.fn.strtrans` renders collapsed unviewed headers as `▸   a.md  +1 -0` and collapsed dismissed headers as `▸ ● d.md  +1 -0` (keeping both the viewed-status column and control-character sanitization intact) without unlocking `modifiable` on the buffer.

## 5. Pressing `h` or `<Left>` collapses expanded file headers while `l` or `<Right>` expands closed folds across both split panes

This strand traces how `lua/ava-review/views/stream/navigation.lua` dispatches Normal-mode horizontal keys on stream buffers and how `lua/ava-review/views/stream/folds.lua` keeps split stream windows synchronized.

### 5.1 Separating file-header collapse from body-line movement and `foldopen=hor`

#### The Problem

Neovim's default `'foldopen'` option includes `hor`, which makes native horizontal motions (`h`, `<Left>`, `l`, `<Right>`) open a closed fold under the cursor. That caused three defects in the stream: (1) pressing `h` or `<Left>` on an expanded file header moved left instead of collapsing the file; (2) pressing `h` or `<Left>` on an already-collapsed file could open it via `foldopen=hor`; and (3) pressing `l` or `<Right>` on a collapsed file opened only the focused pane in split mode, or did nothing if the reviewer removed `hor` from `'foldopen'`.

#### The Solution

`lua/ava-review/views/stream/navigation.lua` binds Normal-mode `h`, `<Left>`, `l`, and `<Right>` on both `main` and `left` stream buffers (leaving Visual and Operator-pending modes untouched so range comments and yanks keep native motions). On left keys, an already-closed fold short-circuits as a no-op before any horizontal motion runs; an expanded file header with `foldlevel > 0` calls `toggle_fold(session, "zc")`; every body row, hunk row, or header-only row falls back to native `normal!` motion with `vim.v.count1`. On right keys, any closed fold normalizes the cursor to `foldclosed(cursor_line)` and calls `toggle_fold(session, "zo")`, independent of `'foldopen'`.

```mermaid
%%{init: {'themeVariables': {'fontSize': '18px'}, 'flowchart': {'wrappingWidth': 360, 'nodeSpacing': 32, 'rankSpacing': 34}}}%%
flowchart TD
  StartL["Normal-mode h or Left pressed"]
  ClosedL{"foldclosed(cursor_line) ~= -1?"}
  NoopL["Return without moving<br/>(stays collapsed; blocks foldopen=hor)"]
  HeaderL{"is_file_header_line(layout, cursor_line)<br/>and foldlevel(cursor_line) > 0?"}
  CollapseL["stream_view.toggle_fold(session, zc)<br/>collapses file in active and split pane"]
  MoveL["silent! normal! count1 + h or Left<br/>moves horizontally inside contents"]
  StartL --> ClosedL
  ClosedL -->|"yes (already collapsed)"| NoopL
  ClosedL -->|"no (visible line)"| HeaderL
  HeaderL -->|"yes (foldable file header)"| CollapseL
  HeaderL -->|"no (body, hunk, or header-only)"| MoveL
```

> *Checking `foldclosed` before `is_file_header_line` prevents Neovim's `foldopen=hor` from opening a closed fold on `h`/`<Left>`, even when the logical cursor line sits on a hidden body line inside that fold.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **foldclosed** | Neovim built-in returning the closed fold's header line number, or `-1` when the line is visible. |
> | **foldopen=hor** | Default Neovim option that opens a closed fold whenever a horizontal motion moves the cursor on it. |
> | **is_file_header_line** | Pure lookup in `render/stream.lua` returning `true` only when `cursor_line` matches a file's header row in `layout.files`. |
> | **foldlevel** | Neovim built-in returning `> 0` when a manual fold<sup>G4</sup> covers `cursor_line`, and `0` on header-only files<sup>G3</sup>. |
> | **count1** | Neovim's `vim.v.count1` count prefix (`1` when omitted) forwarded to native `normal!` horizontal movement. |

**File: `lua/ava-review/views/stream/navigation.lua`**

```lua {3-9}
local function collapse_header_or_move_left(stream_view, session, fallback_motion)
    local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
    if vim.fn.foldclosed(cursor_line) ~= -1 then
        return
    end
    local layout = session.stream and session.stream.layout
    if layout and render.is_file_header_line(layout, cursor_line) and vim.fn.foldlevel(cursor_line) > 0 then
        return stream_view.toggle_fold(session, "zc")
    end
    run_horizontal_motion(fallback_motion)
end
```

**File: `lua/ava-review/views/stream/navigation.lua`**

```lua {3-7}
local function expand_fold_or_move_right(stream_view, session, fallback_motion)
    local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
    local closed_fold_start = vim.fn.foldclosed(cursor_line)
    if closed_fold_start ~= -1 then
        pcall(vim.api.nvim_win_set_cursor, 0, { closed_fold_start, 0 })
        return stream_view.toggle_fold(session, "zo")
    end
    run_horizontal_motion(fallback_motion)
end
```

Passing replaced `<Left>` and `<Right>` termcodes separately from `"h"` and `"l"` preserves Neovim's `'whichwrap'` distinction between `h`/`l` and `<`/`>` on fallback lines, while `vim.v.count1` preserves numeric counts (`3h`, `2<Left>`, `2<Right>`). In `expand_fold_or_move_right`, moving the cursor to `closed_fold_start` before `toggle_fold(session, "zo")` guarantees that even if a redraw left the logical cursor on an inner hidden line (such as line 7 inside closed fold 4..8), expanding with `l` or `<Right>` places the cursor on the file header (line 4) so an immediate `h` collapses the file back.

`render.is_file_header_line(layout, line)` in `lua/ava-review/render/stream.lua` delegates to `M.find_file_at_line(layout, line)` and checks `file ~= nil and file.line == line`, reusing the single sorted `layout.files` index with no secondary lookup table that could drift.

Concrete trace on a unified stream with unviewed `a.md` (lines 1..3), viewed `b.md` (lines 4..8, initially closed), and header-only `empty.md` (line 9):

1. Cursor at `{ 1, 0 }` (`a.md` header): `h` sees `foldclosed(1) == -1`, `is_file_header_line(layout, 1) == true`, `foldlevel(1) == 1` -> calls `toggle_fold(session, "zc")` -> `foldclosed(1) == 1`, `foldclosedend(1) == 3`, screen row renders `▸   a.md  +1 -0`.
2. Cursor at `{ 3, 18 }` (inside `a.md` diff body after re-expanding): `3h` sees `is_file_header_line(layout, 3) == false` -> runs `silent! normal! 3h` -> cursor moves to `{ 3, 15 }` while `foldclosed(1)` stays `-1`.
3. With `vim.o.foldopen = ""` and cursor at `{ 7, 0 }` (hidden inside closed fold `b.md` 4..8): `l` sees `closed_fold_start == 4` -> moves cursor to `{ 4, 0 }` -> calls `toggle_fold(session, "zo")` -> `foldclosed(4) == -1`, cursor sits on line 4; pressing `h` immediately collapses 4..8 back, and pressing `h` again returns early with `foldclosed(4) == 4`.
4. Cursor at `{ 9, 8 }` (`empty.md`, zero body rows): `h` sees `is_file_header_line(layout, 9) == true` and `foldlevel(9) == 0` -> falls back to `silent! normal! 1h` -> cursor moves to `{ 9, 7 }` with no error.

### 5.2 Synchronizing folds across split panes within the active review tab

This subsection explains how `toggle_fold` in `lua/ava-review/views/stream/folds.lua` pairs the split base and head windows and keeps their scroll positions aligned.

**File: `lua/ava-review/views/stream/folds.lua`**

```lua {6-12,20,28-32}
local function find_tab_window_for_buffer(session, target_buffer)
    if not target_buffer or not vim.api.nvim_buf_is_valid(target_buffer) then
        return nil
    end
    local candidate_windows = vim.fn.win_findbuf(target_buffer)
    if session and session.tab and vim.api.nvim_tabpage_is_valid(session.tab) then
        for _, candidate_window in ipairs(candidate_windows) do
            if vim.api.nvim_win_get_tabpage(candidate_window) == session.tab then
                return candidate_window
            end
        end
    end
    return candidate_windows[1]
end

function M.toggle_fold(session, command)
    ...
    if state and state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
        local main_buffer = state.buffers and state.buffers.main
        local main_window = find_tab_window_for_buffer(session, main_buffer)
        if current_win == main_window then
            windows[#windows + 1] = state.left_win
        elseif current_win == state.left_win and main_window and vim.api.nvim_win_is_valid(main_window) then
            windows[#windows + 1] = main_window
        end
    end
    ...
    if #windows > 1 then
        vim.api.nvim_win_call(current_win, function()
            vim.cmd("syncbind")
        end)
    end
end
```

Because `views/stream/init.lua` binds `map_keys` on both `buffers.main` and `buffers.left`, pressing `h`/`<Left>` or `l`/`<Right>` from either split pane enters `toggle_fold`. `find_tab_window_for_buffer` selects the window showing `buffers.main` in `session.tab` (falling back to the first matching window when `session.tab` is absent), avoiding cross-tab ambiguity when a buffer appears in multiple windows. Running `syncbind` in `current_win` whenever two panes were toggled guarantees both `scrollbind` panes stay locked to the same top line after the fold height changes.

## 6. Interface changes

Screenshot capture is blocked because `ava-review.nvim` is a terminal Neovim plugin with no web server or browser UI, so the wireframes below show the updated terminal rendering and cheatsheet rows.

```text
Unified stream (before pressing h on a.md header):
  ▾   a.md  +1 -0            <- cursor here; press h or <Left>
  @@ -0,0 +1,1 @@
            1 + a
  ▸ ✓ b.md  +1 -0            <- viewed file starts collapsed
  ▾ ● d.md  +1 -0            <- dismissed file starts expanded
Unified stream (after pressing h on a.md header):
  ▸   a.md  +1 -0            <- collapsed via foldtext() (▾ -> ▸), blank viewed mark kept
  ▸ ✓ b.md  +1 -0            <- press l or <Right> to expand cleanly
  ▾ ● d.md  +1 -0            <- pressing h on header collapses to: ▸ ● d.md  +1 -0
Split stream (pressing h/<Left> or l/<Right> in either pane):
  Left pane (ava-review://stream/7/base)     | Right pane (ava-review://stream/7)
  ▸   a.md  +1 -0                     | ▸   a.md  +1 -0          <- both panes collapse together
  ▸ ✓ b.md  +1 -0                     | ▸ ✓ b.md  +1 -0          <- both panes expand together
Key: ▾ / ▸ expanded / collapsed indicator; ✓ / ● viewed / dismissed (blank = unviewed)
```

In the `?` / `:AvaReview keys` keyboard shortcuts modal (`lua/ava-review/views/cheatsheet.lua`), three rows are added under **Diff & Stream Views**:

```text
Diff & Stream Views
  <CR>                Open real file at cursor (stream)
  <2-LeftMouse>       Open real file or toggle closed fold (stream)
  h / <Left>          Collapse file diff on file header (stream)
  l / <Right>         Expand collapsed file diff (stream)
  zo / zc / za        Open / close / toggle file diff fold (stream)
  v                   Toggle viewed and jump to next unviewed (stream)

Key:
  Highlight group AvaReviewHunk colors the left key column for each active shortcut.
```

## 7. Decisions

- **Every file with diff body rows receives a manual fold<sup>G4</sup> range on draw rather than creating folds only for viewed files or lazily on `h`.** Viewed-only folds would leave `h`/`<Left>`, `zc`, and `za` silently broken on expanded unviewed and dismissed files; lazy creation inside `navigation.lua` would duplicate range calculation and leave `zc`/`za` inconsistent until `h` ran first. Revisit if huge PRs with thousands of files show measurable draw latency from creating open manual folds.
- **`h` and `<Left>` return early on already-collapsed folds while `l` and `<Right>` explicitly call `toggle_fold(session, "zo")` instead of relying on Neovim's `'foldopen'`.** Falling through to native motion lets `foldopen=hor` open a closed fold on `h`/`<Left>`, breaks expansion when a user disables `hor`, and desynchronizes split panes on `l`/`<Right>`. Revisit only if Neovim introduces native split-pane fold mirroring across `scrollbind` windows.
- **Leading `▾` indicators flip to `▸` inside `foldtext()` instead of mutating read-only buffer lines when folds open or close.** Stream buffers stay `modifiable = false` outside `M.fill`, avoiding buffer-line churn, undo entries, and extmark/syntax drift while still giving manually collapsed unviewed and dismissed files a clear `▸` glyph. Revisit if reviewers ask for expanded viewed files to flip their buffer header from `▸ ✓` to `▾ ✓` live.
- **Stream `h`/`<Left>` and `l`/`<Right>` are bound as non-configurable Tier 3 Normal-mode buffer keymaps rather than `setup({ keys = ... })` entries.** Full diff stream buffers are read-only (`modifiable = false`) and follow the same Tier 3 convention as `zo`/`zc`/`za`, `v`, and sidebar `h`/`l`, while leaving Visual mode untouched for range comments (`gc`/`gC`). Revisit if users request disabling stream `h`/`l` independently of other read-only surfaces.

## 8. Deliberately not handled

- **Persisting manual fold<sup>G4</sup> toggles across stream redraws:** Folds rebuild from `layout.folds` on every draw (`v`, save, sync, or mode toggle), matching the existing stream design documented in `docs/decisions.md`.
- **Flipping viewed file header text from `▸ ✓` to `▾ ✓` while expanded:** Expanded viewed files continue showing their buffer line (`▸ ✓`) until unmarked unviewed, keeping stream buffers strictly read-only after `M.fill`.
- **Mirroring unmapped Vim fold commands across split panes:** Mapped stream keys (`h`/`<Left>`, `l`/`<Right>`, `zo`/`zc`/`za`, `<2-LeftMouse>`) synchronize both split halves; unmapped native Vim fold commands such as `zM` or `zR` remain local to the focused window.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Build the engine binary and start Neovim inside a git repository with multiple changed files relative to `main`:

   ```sh
   just build && nvim
   ```

2. Open a local review session so the full branch diff stream<sup>G2</sup> renders:

   > :AvaReview local main

3. In unified stream mode, place the cursor on an expanded unviewed file's header line (such as `▾   lua/ava-review/render/stream.lua  +...`) and press `h` or `<Left>`.
   - **Before this change:** the cursor stayed on the header line (or moved left if past column 0) and the file stayed expanded because unviewed files had no manual fold<sup>G4</sup> range and `h`/`<Left>` were unmapped.
   - **Now:** the file collapses onto a single header line beginning with `▸` (preserving its blank viewed column) with no `+-- N lines` banner.
4. Keep the cursor on that collapsed file header line and press `h` or `<Left>` again.
   - **Before this change:** on a collapsed viewed file, Neovim's `foldopen=hor` could expand the fold on horizontal motion.
   - **Now:** the file stays collapsed.
5. Press `l` or `<Right>` on the collapsed file header line, then press `l` a second time.
   - **Now:** the first press expands the file and keeps the cursor on its header line; the second press moves the cursor right along the header text.
6. Move down into a hunk header (`@@ ...`) or a diff code line, move right several characters, and press `h`, `3h`, `<Left>`, and `2<Left>`.
   - **Now:** the cursor moves left by 1, 3, 1, and 2 columns respectively without collapsing the file.
7. Mark a file viewed with `v`, jump back to its collapsed header (`▸ ✓ ...`) with `[f`, expand it with `l` or `<Right>`, and collapse it again with `h` or `<Left>` (from column 0 or mid-line).
   - **Now:** expanding and collapsing round-trip cleanly on viewed files.
8. Switch to split stream mode<sup>G5</sup> and repeat steps 3 to 6 from both the right pane and the left base pane:

   > :AvaReview toggle split

   - **Before this change:** pressing `l` or `<Right>` on a collapsed file opened only the focused pane, leaving the opposite split pane collapsed.
   - **Now:** `h`/`<Left>` on a header collapses both panes together, `l`/`<Right>` on a collapsed fold expands both panes together, and `h`/`<Left>` inside file contents moves horizontally without collapsing either pane.
9. Press `?` in the stream buffer to open the keyboard shortcuts modal.
   - **Now:** **Diff & Stream Views** lists `h / <Left>`, `l / <Right>`, and `zo / zc / za` stream fold rows.
10. Run the automated Lua fold specs and full repository check (all specs report `: ok` and `just check` exits 0):

    ```sh
    XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/stream_render_spec.lua
    ```

    ```sh
    XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/stream_view_spec.lua
    ```

    ```sh
    just check
    ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Fold range | A contiguous 1-based line interval (`first` through `last`) in a stream buffer covering one file's header line and all diff body rows below it, paired with a `closed` flag setting its initial collapsed state. |
| **G2** Full branch diff stream | The read-only Neovim view (`ava-review://stream/<n>`) that renders every changed file in a pull request or local review in one continuous scrolling buffer (unified) or two scroll-bound buffers (split). |
| **G3** Header-only file | A changed file row in the stream that has zero hunk, diff line, note, or file-thread rows below its header (for example an empty file), so it emits no fold range<sup>G1</sup>. |
| **G4** Manual fold | A Neovim fold created explicitly via `:first,last fold` under `foldmethod = "manual"` so plugin code controls exact file boundaries and open/closed state. |
| **G5** Split stream mode | The two-window stream layout that pairs a scroll-bound base buffer (`ava-review://stream/<n>/base`) on the left with the main head buffer (`ava-review://stream/<n>`) on the right. |

</small>

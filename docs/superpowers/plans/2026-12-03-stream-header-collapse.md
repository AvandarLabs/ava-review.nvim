# JPR-8 Collapse Stream File with `h` / `<Left>` on File Header Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enable collapsing any expanded file diff in the full diff stream by pressing `h` or `<Left>` on its file header line (synchronized across split panes), while preserving normal horizontal movement inside file contents and synchronized `l` / `<Right>` expansion on collapsed file headers.

**Architecture:** Extend `lua/ava-review/render/stream.lua` so every file with body rows emits a `{ first, last, closed }` entry in `layout.folds` and add `is_file_header_line(layout, line)`. Update `lua/ava-review/views/stream/folds.lua` to create open manual folds for unviewed files while preserving the window view on redraw, display `▸` in `foldtext()` for manually collapsed unviewed/dismissed files, and keep split panes synchronized with `syncbind`. Bind Normal-mode `h`, `<Left>`, `l`, and `<Right>` in `lua/ava-review/views/stream/navigation.lua`, add stream fold shortcuts to `lua/ava-review/views/cheatsheet.lua`, and update active docs and Lua specs.

**Tech Stack:** Neovim Lua (`lua/ava-review/`), headless Neovim Lua spec suite (`./scripts/test-lua.sh`), `just check`.

---

## File Structure

- `lua/ava-review/render/stream.lua`: Emit `{ first, last, closed }` fold ranges for every file with at least one body row below its header (omitting header-only files), and export pure helper `M.is_file_header_line(layout, line)`.
- `lua/ava-review/views/stream/folds.lua`: Normalize leading `▾` to `▸` in `M.foldtext()`, open `fold.closed == false` ranges while preserving window view (`winsaveview` / `winrestview`) in `M.set_folds(win, folds)`, and resolve tab-scoped `main_win` + `syncbind` in `M.toggle_fold(session, command)`.
- `lua/ava-review/views/stream/navigation.lua`: Add Normal-mode `h`, `<Left>`, `l`, and `<Right>` mappings with count-preserving horizontal fallback, header-only collapse via `toggle_fold(session, "zc")`, idempotent closed-fold guard on left motion, and synchronized `toggle_fold(session, "zo")` expand on right motion.
- `lua/ava-review/views/cheatsheet.lua`: Document `h / <Left>`, `l / <Right>`, and `zo / zc / za` stream fold shortcuts under `Diff & Stream Views`.
- `tests/lua/stream_render_spec.lua`: Unit tests for `{ first, last, closed }` fold ranges on all foldable files and `stream.is_file_header_line`.
- `tests/lua/stream_view_spec/folds.lua` & `tests/lua/stream_view_spec.lua`: Headless Neovim integration specs exercising real `h`, `<Left>`, `l`, `<Right>` keypresses (including counts, viewed/unviewed/header-only files, body-line movement, `'foldopen'` independence, `foldtext()` glyph, and split-pane synchronization from both panes).
- `tests/lua/cheatsheet_spec.lua`: Verify the new stream fold shortcut rows appear in the default cheatsheet layout.
- `README.md`, `docs/architecture.md`, `docs/decisions.md`: Keep user and architectural docs current.

---

### Task 1: Emit all-file fold ranges and add `is_file_header_line` in `lua/ava-review/render/stream.lua`

**Files:**
- Modify: `lua/ava-review/render/stream.lua:178-261`
- Test: `tests/lua/stream_render_spec.lua:49-65, 97-103`

- [ ] **Step 1: Write failing tests in `tests/lua/stream_render_spec.lua`**

Update the `unified.folds` and `note_only_folded.folds` assertions and add `is_file_header_line` assertions in `tests/lua/stream_render_spec.lua`:

```lua
assert(
    vim.deep_equal(unified.folds, {
        { first = 1, last = 5, closed = false },
        { first = 6, last = 8, closed = true },
        { first = 9, last = 10, closed = false },
    }),
    "every file with body rows gets a fold range with viewed files closed: " .. vim.inspect(unified.folds)
)
```

```lua
assert(
    vim.deep_equal(note_only_folded.folds, { { first = 1, last = 2, closed = true } }),
    "a 1-line note folds with its header, while a header-only file needs no fold: " .. vim.inspect(note_only_folded.folds)
)
```

Right after `assert(stream.find_file_at_line(unified, 5).path == "a.rs" ...)`:

```lua
assert(stream.is_file_header_line(unified, 1) == true, "line 1 is a.rs header")
assert(stream.is_file_header_line(unified, 6) == true, "line 6 is b.rs header")
assert(stream.is_file_header_line(unified, 9) == true, "line 9 is c.png header")
assert(stream.is_file_header_line(unified, 2) == false, "hunk line is not a file header")
assert(stream.is_file_header_line(unified, 5) == false, "code line is not a file header")
assert(stream.is_file_header_line(unified, 10) == false, "note line is not a file header")
assert(stream.is_file_header_line(unified, 0) == false, "line 0 is not a file header")
assert(stream.is_file_header_line(unified, 99) == false, "out-of-range line is not a file header")
assert(stream.is_file_header_line(nil, 1) == false, "nil layout returns false")
```

- [ ] **Step 2: Run `stream_render_spec.lua` to verify it fails**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/stream_render_spec.lua`
Expected: FAIL on `every file with body rows gets a fold range with viewed files closed` because `unified.folds` currently only contains `{ { first = 6, last = 8 } }`.

- [ ] **Step 3: Implement all-file fold recording and `M.is_file_header_line` in `lua/ava-review/render/stream.lua`**

Replace `close_fold` (`lua/ava-review/render/stream.lua:178-184`) with:

```lua
--- Records a file's fold range from `first_line` to `last_line` when the file
--- has at least one body line below its header.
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

Update `M.create_layout_from_stream` (`lua/ava-review/render/stream.lua:229-248`):

```lua
    local file_start
    local is_file_closed = false
    local hunk_index = 0
    for _, row in ipairs(stream.rows or {}) do
        local line = #layout.columns[1].lines + 1
        if row.kind == "file" then
            record_file_fold(layout, file_start, line - 1, is_file_closed)
            file_start = line
            is_file_closed = row.folded == true
            hunk_index = 0
            add_line_to_all_columns(layout.columns, M.build_file_header(row), "AvaReviewFileHeader")
            layout.files[#layout.files + 1] = { line = line, path = row.path, viewed = row.viewed }
            layout.targets[line] = { path = row.path, line = 1 }
        else
            if row.kind == "hunk" then
                hunk_index = hunk_index + 1
            end
            add_body_row(layout, row, line, is_expanded, hunk_index)
        end
    end
    record_file_fold(layout, file_start, #layout.columns[1].lines, is_file_closed)
    return layout
```

Add `M.is_file_header_line` right after `M.find_file_at_line`:

```lua
--- Whether `line` is a file header row in `layout`.
function M.is_file_header_line(layout, line)
    if type(layout) ~= "table" or type(layout.files) ~= "table" or type(line) ~= "number" then
        return false
    end
    local file = M.find_file_at_line(layout, line)
    return file ~= nil and file.line == line
end
```

- [ ] **Step 4: Run `stream_render_spec.lua` to verify it passes**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/stream_render_spec.lua`
Expected: `stream_render_spec: ok`

- [ ] **Step 5: Commit Task 1**

```bash
git add lua/ava-review/render/stream.lua tests/lua/stream_render_spec.lua
git commit -m "feat(stream): emit fold ranges for all files and add header-line lookup"
```

---

### Task 2: Support open/closed folds in `folds.lua` and bind `h` / `<Left>` / `l` / `<Right>` in `navigation.lua`

**Files:**
- Modify: `lua/ava-review/views/stream/folds.lua:1-92`
- Modify: `lua/ava-review/views/stream/navigation.lua:128-155`
- Create: `tests/lua/stream_view_spec/folds.lua`
- Modify: `tests/lua/stream_view_spec.lua:33-36`

- [ ] **Step 1: Write failing tests in `tests/lua/stream_view_spec/folds.lua` and wire it in `tests/lua/stream_view_spec.lua`**

In `tests/lua/stream_view_spec.lua`, load `folds.lua` right after `core.lua`:

```lua
dofile(root .. "/tests/lua/stream_view_spec/core.lua")(context)
dofile(root .. "/tests/lua/stream_view_spec/folds.lua")(context)
dofile(root .. "/tests/lua/stream_view_spec/lifecycle.lua")(context)
dofile(root .. "/tests/lua/stream_view_spec/threads.lua")(context)
```

Create `tests/lua/stream_view_spec/folds.lua`:

```lua
return function(context)
    local create_file_row = context.create_file_row
    local create_hunk_row = context.create_hunk_row
    local create_added_row = context.create_added_row
    local review = context.review
    local folded_stream = context.folded_stream

    local stream_view = require("ava-review.views.stream")

    local function press_normal_key(lhs)
        local keys = vim.api.nvim_replace_termcodes(lhs, true, false, true)
        vim.api.nvim_feedkeys(keys, "xt", false)
    end

    local function foldclosed_in(win, line)
        return vim.api.nvim_win_call(win, function()
            return vim.fn.foldclosed(line)
        end)
    end

    local function foldclosedend_in(win, line)
        return vim.api.nvim_win_call(win, function()
            return vim.fn.foldclosedend(line)
        end)
    end

    local function read_screen_row(win, row)
        vim.cmd("redraw")
        local top_row, left_col = unpack(vim.fn.win_screenpos(win))
        local cells = {}
        for column = left_col, left_col + vim.api.nvim_win_get_width(win) - 1 do
            cells[#cells + 1] = vim.fn.screenstring(top_row + row - 1, column)
        end
        return table.concat(cells)
    end

    local function draw_and_focus(stream)
        stream_view.draw(review, stream, {})
        local main_win = vim.fn.win_findbuf(review.stream.buffers.main)[1]
        vim.api.nvim_set_current_win(main_win)
        return main_win
    end

    -- Unified mode: l/<Right> expand and h/<Left> collapse viewed and unviewed files on their headers.
    local stream_win = draw_and_focus(folded_stream)
    assert(foldclosed_in(stream_win, 1) == -1, "unviewed a.md starts expanded")
    assert(foldclosed_in(stream_win, 4) == 4 and foldclosedend_in(stream_win, 4) == 8, "viewed b.md starts collapsed")

    -- Expand collapsed viewed file with l, then collapse back with h.
    vim.api.nvim_win_set_cursor(stream_win, { 4, 0 })
    press_normal_key("l")
    assert(foldclosed_in(stream_win, 4) == -1, "l expands collapsed viewed file")
    assert(vim.api.nvim_win_get_cursor(stream_win)[1] == 4, "cursor stays on b.md header after l")
    press_normal_key("h")
    assert(foldclosed_in(stream_win, 4) == 4 and foldclosedend_in(stream_win, 4) == 8, "h on header collapses expanded viewed file")

    -- Expand with <Right>, collapse from mid-header column with <Left>, and confirm h/<Left> on closed fold stays closed.
    press_normal_key("<Right>")
    assert(foldclosed_in(stream_win, 4) == -1, "<Right> expands collapsed viewed file")
    vim.api.nvim_win_set_cursor(stream_win, { 4, 8 })
    press_normal_key("<Left>")
    assert(foldclosed_in(stream_win, 4) == 4, "<Left> from mid-header collapses viewed file")
    press_normal_key("h")
    assert(foldclosed_in(stream_win, 4) == 4, "h on already-collapsed file keeps it collapsed")
    press_normal_key("<Left>")
    assert(foldclosed_in(stream_win, 4) == 4, "<Left> on already-collapsed file keeps it collapsed")

    -- Expanding a closed fold works even when foldopen does not include hor, and normalizes logical inner cursor line to header.
    local original_foldopen = vim.o.foldopen
    local is_foldopen_ok, foldopen_err = pcall(function()
        vim.o.foldopen = ""
        vim.api.nvim_win_set_cursor(stream_win, { 7, 0 })
        press_normal_key("l")
        assert(foldclosed_in(stream_win, 4) == -1, "l expands closed fold even when foldopen is empty")
        assert(vim.api.nvim_win_get_cursor(stream_win)[1] == 4, "l lands on file header line when expanding closed fold")
        press_normal_key("h")
        assert(foldclosed_in(stream_win, 4) == 4, "immediate h after l collapses file back")
    end)
    vim.o.foldopen = original_foldopen
    assert(is_foldopen_ok, tostring(foldopen_err))

    -- Unviewed file collapses via h on its header, shows collapsed ▸ icon, and re-expands via l; l on expanded header moves right.
    vim.api.nvim_win_set_cursor(stream_win, { 1, 0 })
    press_normal_key("h")
    assert(foldclosed_in(stream_win, 1) == 1 and foldclosedend_in(stream_win, 1) == 3, "h on unviewed header collapses a.md")
    local collapsed_a = read_screen_row(stream_win, 1)
    assert(vim.startswith(collapsed_a, "▸   a.md  +1 -0"), "collapsed unviewed file renders with ▸ glyph: " .. collapsed_a)
    press_normal_key("l")
    assert(foldclosed_in(stream_win, 1) == -1, "l re-expands collapsed unviewed file")
    local expanded_a = read_screen_row(stream_win, 1)
    assert(vim.startswith(expanded_a, "▾   a.md  +1 -0"), "re-expanded unviewed file restores ▾ glyph: " .. expanded_a)
    vim.api.nvim_win_set_cursor(stream_win, { 1, 0 })
    press_normal_key("l")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] > 0, "l on already-expanded header moves cursor right")

    -- Inside file contents (diff line and hunk header), h/<Left>/l/<Right> perform normal horizontal movement and do not collapse.
    local content_stream = {
        mode = "unified",
        rows = {
            create_file_row("a.md", false),
            create_hunk_row("a.md", 1),
            create_added_row("a.md", 1, "hello world from diff"),
            create_file_row("empty.md", false),
        },
    }
    stream_win = draw_and_focus(content_stream)
    vim.api.nvim_win_set_cursor(stream_win, { 3, 18 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 17 and foldclosed_in(stream_win, 1) == -1, "h moves left on diff line")
    press_normal_key("3h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 14 and foldclosed_in(stream_win, 1) == -1, "3h moves left by count on diff line")
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 13 and foldclosed_in(stream_win, 1) == -1, "<Left> moves left on diff line")
    press_normal_key("2<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 11 and foldclosed_in(stream_win, 1) == -1, "2<Left> moves left by count on diff line")
    press_normal_key("l")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 12 and foldclosed_in(stream_win, 1) == -1, "l moves right on diff line")
    press_normal_key("2<Right>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 14 and foldclosed_in(stream_win, 1) == -1, "2<Right> moves right by count on diff line")

    vim.api.nvim_win_set_cursor(stream_win, { 2, 6 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 5 and foldclosed_in(stream_win, 1) == -1, "h moves left on hunk line")
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 4 and foldclosed_in(stream_win, 1) == -1, "<Left> moves left on hunk line")

    -- Header-only file (no body lines) falls back safely to horizontal movement.
    vim.api.nvim_win_set_cursor(stream_win, { 4, 8 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 7 and foldclosed_in(stream_win, 4) == -1, "h moves left on header-only file")
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 6 and foldclosed_in(stream_win, 4) == -1, "<Left> moves left on header-only file")

    -- Split mode: h/<Left> and l/<Right> keep main_win and left_win folds synchronized from either pane.
    local split_stream = {
        mode = "split",
        rows = {
            create_file_row("a.md", false),
            create_hunk_row("a.md", 1),
            {
                kind = "line",
                path = "a.md",
                left = { line = 1, text = "old line content", change = "removed", words = {} },
                right = { line = 1, text = "new line content", change = "added", words = {} },
                target = 1,
            },
            create_file_row("b.md", true),
            create_hunk_row("b.md", 1),
            {
                kind = "line",
                path = "b.md",
                left = { line = 1, text = "b old", change = "removed", words = {} },
                right = { line = 1, text = "b new", change = "added", words = {} },
                target = 1,
            },
        },
    }
    local main_win = draw_and_focus(split_stream)
    local left_win = review.stream.left_win
    assert(left_win and vim.api.nvim_win_is_valid(left_win), "split left_win is open")
    assert(foldclosed_in(main_win, 1) == -1 and foldclosed_in(left_win, 1) == -1, "split unviewed a.md starts open in both panes")
    assert(foldclosed_in(main_win, 4) == 4 and foldclosed_in(left_win, 4) == 4, "split viewed b.md starts closed in both panes")

    -- Expand and collapse b.md from main_win with l/h and <Right>/<Left>.
    vim.api.nvim_set_current_win(main_win)
    vim.api.nvim_win_set_cursor(main_win, { 4, 0 })
    press_normal_key("l")
    assert(foldclosed_in(main_win, 4) == -1 and foldclosed_in(left_win, 4) == -1, "split l expands b.md in both panes")
    press_normal_key("h")
    assert(foldclosed_in(main_win, 4) == 4 and foldclosed_in(left_win, 4) == 4, "split h collapses b.md in both panes")
    press_normal_key("<Right>")
    assert(foldclosed_in(main_win, 4) == -1 and foldclosed_in(left_win, 4) == -1, "split <Right> expands b.md in both panes")
    press_normal_key("<Left>")
    assert(foldclosed_in(main_win, 4) == 4 and foldclosed_in(left_win, 4) == 4, "split <Left> collapses b.md in both panes")

    -- Collapse and expand a.md from left_win.
    vim.api.nvim_set_current_win(left_win)
    vim.api.nvim_win_set_cursor(left_win, { 1, 0 })
    press_normal_key("h")
    assert(foldclosed_in(left_win, 1) == 1 and foldclosed_in(main_win, 1) == 1, "split h from left_win collapses a.md in both panes")
    press_normal_key("<Right>")
    assert(foldclosed_in(left_win, 1) == -1 and foldclosed_in(main_win, 1) == -1, "split <Right> from left_win expands a.md in both panes")

    -- Content lines in both split panes retain normal horizontal movement without collapsing.
    vim.api.nvim_set_current_win(main_win)
    vim.api.nvim_win_set_cursor(main_win, { 3, 12 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(main_win)[2] == 11, "split main_win h moves left on content line")
    assert(foldclosed_in(main_win, 1) == -1 and foldclosed_in(left_win, 1) == -1, "split main_win h on content line does not collapse")

    vim.api.nvim_set_current_win(left_win)
    vim.api.nvim_win_set_cursor(left_win, { 3, 12 })
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(left_win)[2] == 11, "split left_win <Left> moves left on content line")
    assert(foldclosed_in(left_win, 1) == -1 and foldclosed_in(main_win, 1) == -1, "split left_win <Left> on content line does not collapse")

    -- Restore unified folded_stream state for downstream spec modules.
    draw_and_focus(folded_stream)
end
```

- [ ] **Step 2: Run `stream_view_spec.lua` to verify it fails**

Run: `XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/stream_view_spec.lua`
Expected: FAIL in `tests/lua/stream_view_spec/folds.lua` (`unviewed a.md starts expanded` fails because `set_folds` does not open `closed == false` folds yet, and `h` / `<Left>` / `l` / `<Right>` mappings do not exist yet).

- [ ] **Step 3: Update `lua/ava-review/views/stream/folds.lua` and `lua/ava-review/views/stream/navigation.lua`**

Update `M.foldtext`, `M.toggle_fold`, and `M.set_folds` in `lua/ava-review/views/stream/folds.lua`:

```lua
--- Virtual-text foldtext for collapsed files: renders only the sanitized file
--- header line with a collapsed `▸` indicator in `AvaReviewFileHeader` and no banner.
function M.foldtext()
    local line_text = vim.fn.getline(vim.v.foldstart)
    local collapsed_line = line_text:gsub("^▾", "▸")
    return { { vim.fn.strtrans(collapsed_line), "AvaReviewFileHeader" } }
end
```

```lua
local function find_tab_window_for_buf(session, buf)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return nil
    end
    local wins = vim.fn.win_findbuf(buf)
    if session and session.tab and vim.api.nvim_tabpage_is_valid(session.tab) then
        for _, win in ipairs(wins) do
            if vim.api.nvim_win_get_tabpage(win) == session.tab then
                return win
            end
        end
    end
    return wins[1]
end

--- Executes manual fold command `command` (`zo`, `zc`, or `za`) at the cursor
--- line, keeping both split stream panes synchronized when split.
function M.toggle_fold(session, command)
    local current_win = vim.api.nvim_get_current_win()
    local cursor_line = vim.api.nvim_win_get_cursor(current_win)[1]
    local state = session and session.stream
    local windows = { current_win }
    if state and state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
        local main_buf = state.buffers and state.buffers.main
        local main_win = find_tab_window_for_buf(session, main_buf)
        if current_win == main_win then
            windows[#windows + 1] = state.left_win
        elseif current_win == state.left_win and main_win and vim.api.nvim_win_is_valid(main_win) then
            windows[#windows + 1] = main_win
        end
    end
    for _, win in ipairs(windows) do
        vim.api.nvim_win_call(win, function()
            local max_line = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
            pcall(vim.api.nvim_win_set_cursor, win, { math.max(1, math.min(cursor_line, max_line)), 0 })
            vim.cmd("silent! normal! " .. command)
        end)
    end
    if #windows > 1 then
        vim.api.nvim_win_call(current_win, function()
            vim.cmd("syncbind")
        end)
    end
end

--- Creates manual fold ranges for all foldable files in `win`, opening entries
--- with `closed == false` while preserving the window's view across redraws.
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

In `lua/ava-review/views/stream/navigation.lua`, add `LEFT_MOTION`, `RIGHT_MOTION`, `run_horizontal_motion`, `handle_left`, and `handle_right`, and register the mappings in `map_keys`:

```lua
local LEFT_MOTION = vim.api.nvim_replace_termcodes("<Left>", true, false, true)
local RIGHT_MOTION = vim.api.nvim_replace_termcodes("<Right>", true, false, true)
```

```lua
local function run_horizontal_motion(motion)
    vim.cmd("silent! normal! " .. vim.v.count1 .. motion)
end

local function handle_left(stream_mod, session, fallback_motion)
    local line = vim.api.nvim_win_get_cursor(0)[1]
    if vim.fn.foldclosed(line) ~= -1 then
        return
    end
    local layout = session.stream and session.stream.layout
    if layout and render.is_file_header_line(layout, line) and vim.fn.foldlevel(line) > 0 then
        return stream_mod.toggle_fold(session, "zc")
    end
    run_horizontal_motion(fallback_motion)
end

local function handle_right(stream_mod, session, fallback_motion)
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local closed_start = vim.fn.foldclosed(line)
    if closed_start ~= -1 then
        pcall(vim.api.nvim_win_set_cursor, 0, { closed_start, 0 })
        return stream_mod.toggle_fold(session, "zo")
    end
    run_horizontal_motion(fallback_motion)
end
```

Inside `map_keys(stream_mod, session, buf)`:

```lua
    map("h", function(current_session) handle_left(stream_mod, current_session, "h") end, "Collapse file diff on file header or move left")
    map("<Left>", function(current_session) handle_left(stream_mod, current_session, LEFT_MOTION) end, "Collapse file diff on file header or move left")
    map("l", function(current_session) handle_right(stream_mod, current_session, "l") end, "Expand collapsed file diff or move right")
    map("<Right>", function(current_session) handle_right(stream_mod, current_session, RIGHT_MOTION) end, "Expand collapsed file diff or move right")
```

- [ ] **Step 4: Run `stream_view_spec.lua` and `stream_render_spec.lua` to verify they pass**

Run: `XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/stream_view_spec.lua && nvim --headless -u NONE -i NONE -l tests/lua/stream_render_spec.lua`
Expected: `stream_view_spec: ok` and `stream_render_spec: ok`

- [ ] **Step 5: Commit Task 2**

```bash
git add lua/ava-review/views/stream/folds.lua lua/ava-review/views/stream/navigation.lua tests/lua/stream_view_spec.lua tests/lua/stream_view_spec/folds.lua
git commit -m "feat(stream): collapse expanded files with h and Left on file header"
```

---

### Task 3: Document stream fold shortcuts in `lua/ava-review/views/cheatsheet.lua`

**Files:**
- Modify: `lua/ava-review/views/cheatsheet.lua:35-42`
- Test: `tests/lua/cheatsheet_spec.lua:95-99`

- [ ] **Step 1: Write failing assertions in `tests/lua/cheatsheet_spec.lua`**

Add the following entries to `EXPECTED_DEFAULT_ITEMS` in `tests/lua/cheatsheet_spec.lua` right after `"]h / [h"`:

```lua
    "Collapse file diff on file header (stream)",
    "Expand collapsed file diff (stream)",
    "zo / zc / za",
```

- [ ] **Step 2: Run `cheatsheet_spec.lua` to verify it fails**

Run: `XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua`
Expected: FAIL with `default layout missing: Collapse file diff on file header (stream)`.

- [ ] **Step 3: Add stream fold entries in `lua/ava-review/views/cheatsheet.lua`**

In `create_diff_section_from_keys` (`lua/ava-review/views/cheatsheet.lua:35-41`), add:

```lua
            { key = "<CR>", desc = "Open real file at cursor (stream)" },
            { key = "<2-LeftMouse>", desc = "Open real file or toggle closed fold (stream)" },
            { key = "h / <Left>", desc = "Collapse file diff on file header (stream)" },
            { key = "l / <Right>", desc = "Expand collapsed file diff (stream)" },
            { key = "zo / zc / za", desc = "Open / close / toggle file diff fold (stream)" },
            { key = "v", desc = "Toggle viewed and jump to next unviewed (stream)" },
```

- [ ] **Step 4: Run `cheatsheet_spec.lua` to verify it passes**

Run: `XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua`
Expected: `cheatsheet_spec: ok`

- [ ] **Step 5: Commit Task 3**

```bash
git add lua/ava-review/views/cheatsheet.lua tests/lua/cheatsheet_spec.lua
git commit -m "feat(cheatsheet): document stream fold shortcuts"
```

---

### Task 4: Update active docs (`README.md`, `docs/architecture.md`, `docs/decisions.md`) and run `just check`

**Files:**
- Modify: `README.md:164-176`
- Modify: `docs/architecture.md:365, 378`
- Modify: `docs/decisions.md:288-304, 1144-1153`

- [ ] **Step 1: Update `README.md` stream shortcuts table and fold description**

Update the stream table (`README.md:164-175`) to document `h` / `<Left>`, `l` / `<Right>`, and `zo` / `zc` / `za`, and note that viewed files start folded while any file with diff lines can be collapsed on its header line.

- [ ] **Step 2: Update `docs/architecture.md` `ava-review.render.stream` and `ava-review.views.stream` entries**

Document all-file fold ranges (`{ first, last, closed }`), `is_file_header_line`, `foldtext()` `▸` normalization, view-preserving `set_folds`, and synchronized `h`/`<Left>` and `l`/`<Right>` stream folding alongside `zo`/`zc`/`za`.

- [ ] **Step 3: Update `docs/decisions.md`**

Update "The stream's known limits" (noting that `h`/`<Left>`, `l`/`<Right>`, and `zo`/`zc`/`za` synchronize folds across split panes while unmapped raw Vim fold commands such as `zM`/`zR` do not) and update item 2 of "Directory-level viewed toggling, header-inclusive stream folding, and full-diff navigation" to reflect all-file fold ranges and `h`/`<Left>` / `l`/`<Right>` stream folding.

- [ ] **Step 4: Run `just check`**

Run: `just check`
Expected: formatting check, clippy, all Rust tests, and all Lua specs pass with exit code 0.

- [ ] **Step 5: Commit Task 4**

```bash
git add README.md docs/architecture.md docs/decisions.md
git commit -m "docs: document JPR-8 stream header fold collapse and split sync"
```

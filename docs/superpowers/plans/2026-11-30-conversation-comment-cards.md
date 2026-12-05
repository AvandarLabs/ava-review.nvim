# Conversation Comment Cards Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Render each PR conversation comment in the Diff summary + Conversation buffer as a card, with replies as indented cards (text included), while the buffer text stays Markdown, so render-markdown draws the tables, links, bold, and code inside comments.

**Architecture:** Pure builders in `lua/ava-review/render/threads/` turn each message into Markdown lines (a header line, blank spacer lines, the body) plus extmark specs (card background, top and bottom rules, inline notes, reactions, and the reply indent) and a per-line card map. `lua/ava-review/views/conversation/` paints those extmarks and draws every card's left rail through a window-local `statuscolumn` evaluated per screen row. Reply text is shifted two cells by inline padding, and long reply paragraph and list item lines are reflowed into soft line breaks at the window width (relaid out on `WinResized`), because Neovim cannot indent the soft-wrapped rows of one line without leading buffer whitespace. The ASCII box (`build_box_lines`) is removed.

**Tech Stack:** Lua (Neovim 0.12 API: extmarks, `statuscolumn`, `nvim_eval_statusline`, `screenstring`), headless Neovim Lua specs (`./scripts/test-lua.sh`), `just check`.

**Spec:** `docs/superpowers/specs/2026-11-30-conversation-comment-cards-design.md`

**Note:** `close_unterminated_fence` was later renamed `close_unterminated_blocks` (it also closes raw HTML blocks); the tasks below keep the original name as history.

**Worktree:** a `wt` worktree on branch `feat/conversation-comment-cards`. Commit per task on this branch; never push.

## Global Constraints

- Buffer text stays Markdown with the original meaning: no `|` rails, `____` rules, leading spaces, character-level wraps, or `[...]` badges in conversation buffer lines (decisions A1 and C1). Reply reflow only turns spaces into soft line breaks.
- Replies are indented cards, text included, with a `↳` marker and a different rail color (decisions A2 and C1).
- `layout.message_ranges` covers every card line, header included.
- Layout builders stay pure (no buffers, windows, or `vim.api` calls); painting stays in `lua/ava-review/views/conversation/`.
- Window options are set with `scope = "local"` only, never with `vim.wo[win].x = ...` or `vim.o`.
- Functions stay at or under 45 lines; names follow `CLAUDE.md` (`create*`, `build*`, `*_to_*`, `*_from_*`); no em dashes anywhere.
- No `:AvaReview` command or option changes, so the Command Palette schemas stay untouched.
- Focused spec command: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/<spec>.lua` (a spec fails by raising an error and prints `<name>: ok` when it passes).
- `just check` (fmt, clippy, Rust tests, Lua specs) is green at the end of every task.

## Review Focus

1. **Reply text is indented on every row it can be:** reflowed reply rows all start `  │    `, and an unbreakable reply line's wrapped rows start `  │  ` (the documented limitation), pinned in Task 8 by `screenstring` reads.
2. **Reflow keeps the Markdown's meaning:** it never breaks before a block-start word, inside a code span, right after a word ending in `\`, or right after a list marker or task checkbox, and keeps tables (through their pipe-less continuation rows), code, raw `<pre>`/`<textarea>`/`<script>`/`<style>` blocks, `$$` math blocks, headings, quotes, HTML, definitions, and indented lines whole (Task 5).
3. **Markdown never merges across cards:** every card ends in blank buffer lines, and an unclosed code fence is closed (Tasks 1, 6, and 8).
4. **No bracket badges in buffer text:** `vercel[bot]` shows as `vercel (bot)`, tags are `· failed`, `· local · unsent`, `· promoted` (Tasks 4, 6, and 8).
5. **Options stay local to the conversation buffer** in the shared main window (Tasks 7 and 8).
6. **Relayout keeps actions on the right message:** after a resize, the cursor stays on its message and `e`, `d`, `+`, `X`, `r`, `p`, `s` resolve correctly (Tasks 6 and 8).
7. **Derived gutter groups follow the source groups** on every `define_highlights`, which runs on `ColorScheme` (Task 3).

## File Map

| File | Change | Responsibility |
| --- | --- | --- |
| `lua/ava-review/render/comment_text.lua` | modify | `close_unterminated_fence` (Task 1), `reflow_markdown_lines` (Task 5); remove the box builder (Task 9) |
| `lua/ava-review/render/threads/init.lua` | modify | `create_local_tags_from_thread` (Task 2), `append_card_message` (Task 6), drop `opts` from `append_formatted_message` (Task 9) |
| `lua/ava-review/highlights/init.lua` | modify | card groups and derived gutter groups (Task 3) |
| `lua/ava-review/render/threads/card_header.lua` | create | pure header text and spans (Task 4) |
| `lua/ava-review/render/threads/card_gutter.lua` | create | pure gutter text, reply indent chunks, widths, card group names (Task 4) |
| `lua/ava-review/render/threads/card_layout.lua` | create | pure card lines, parts, extmark specs, reply reflow, range (Task 6) |
| `lua/ava-review/render/threads/popup_layout.lua` | modify | layout gains `extmarks` and `card_lines`, shared `add_message_range` (Task 6); boxed path removed (Task 9) |
| `lua/ava-review/views/conversation/gutter.lua` | create | gutter registry, `statuscolumn` entry, text width, window options (Task 7) |
| `lua/ava-review/views/conversation/layout.lua` | modify | threads as cards with widths, PR body fences, paint extmarks, attach gutter, anchor cursors (Task 8) |
| `lua/ava-review/views/conversation/init.lua` | modify | apply options, cache threads, relayout on `WinResized`, detach on wipe (Task 8) |
| `tests/lua/support/helpers.lua` | modify | `collect_virt_text` (Task 8) |
| `tests/lua/comment_cards_spec.lua` | create | pure card specs (Tasks 4 and 6) |
| `tests/lua/conversation_gutter_spec.lua` | create | gutter and screen specs (Tasks 7 and 8) |
| `docs/architecture.md`, `docs/decisions.md`, `README.md` | modify | documentation (Task 10) |

---

### Task 1: Close unterminated code fences

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/render/comment_text.lua` (add after `M.render_body`)
- Test: `tests/lua/comment_text_spec.lua`

**Interfaces:**
- Produces: `comment_text.close_unterminated_fence(lines: string[]) -> string[]` (a new list; the input is never mutated; the appended closer keeps the opener's indent).
- Produces (file-local, reused by Task 5): `read_fence(line) -> { indent, char, length, rest } | nil`, `can_open_fence(fence)`, `is_closing_fence(fence, open_fence)`, and `advance_fence_state(open_fence, line) -> open_fence, is_code_line`.

- [x] **Step 1: Write the failing test**

In `tests/lua/comment_text_spec.lua`, insert this block directly above the line `local layout = threads.create_message_layout()`:

````lua
-- close_unterminated_fence: a body's open code fence is closed so it cannot
-- swallow the Markdown of the next card.
local unclosed = comment_text.close_unterminated_fence({ "see", "```lua", "local x = 1" })
assert(vim.deep_equal(unclosed, { "see", "```lua", "local x = 1", "```" }), vim.inspect(unclosed))
local balanced = { "```", "code", "```", "after" }
assert(vim.deep_equal(comment_text.close_unterminated_fence(balanced), balanced), "closed fences stay as they are")
local long_opener = comment_text.close_unterminated_fence({ "~~~~", "~~~", "still code" })
assert(vim.deep_equal(long_opener, { "~~~~", "~~~", "still code", "~~~~" }), vim.inspect(long_opener))
local tick_info = { "``` not a fence ` here", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_fence(tick_info), tick_info), "a backtick in the info string means no fence")
local indented_code = { "    ```", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_fence(indented_code), indented_code), "four spaces of indent is code, not a fence")
local closer_with_text = comment_text.close_unterminated_fence({ "```", "``` not a closer" })
assert(vim.deep_equal(closer_with_text, { "```", "``` not a closer", "```" }), vim.inspect(closer_with_text))
local list_fence = comment_text.close_unterminated_fence({ "- item", "  ```lua", "  code" })
assert(vim.deep_equal(list_fence, { "- item", "  ```lua", "  code", "  ```" }), "the closer keeps the opener's indent: " .. vim.inspect(list_fence))
local original = { "```" }
comment_text.close_unterminated_fence(original)
assert(#original == 1, "the input list is not mutated")
````

- [x] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: FAIL with `attempt to call field 'close_unterminated_fence' (a nil value)`.

- [x] **Step 3: Write the minimal implementation**

In `lua/ava-review/render/comment_text.lua`, insert directly after the `M.render_body` function:

```lua
local function read_fence(line)
    local indent, run = line:match("^( *)(```+)")
    if not run then
        indent, run = line:match("^( *)(~~~+)")
    end
    if not run or #indent > 3 then
        return nil
    end
    return { indent = indent, char = run:sub(1, 1), length = #run, rest = line:sub(#indent + #run + 1) }
end

local function can_open_fence(fence)
    return fence.char ~= "`" or not fence.rest:find("`", 1, true)
end

local function is_closing_fence(fence, open_fence)
    return fence.char == open_fence.char and fence.length >= open_fence.length and vim.trim(fence.rest) == ""
end

local function advance_fence_state(open_fence, line)
    local fence = read_fence(line)
    if open_fence == nil then
        if fence and can_open_fence(fence) then
            return fence, true
        end
        return nil, false
    end
    if fence and is_closing_fence(fence, open_fence) then
        return nil, true
    end
    return open_fence, true
end

--- Returns a copy of `lines` with a closing fence appended when the last fenced
--- code block (up to 3 spaces of indent, then 3 or more backticks or tildes)
--- never closes, so one comment's code block cannot swallow the Markdown that
--- follows it in the same buffer. The closer keeps the opener's indent so a
--- fence inside a list item stays in that item.
function M.close_unterminated_fence(lines)
    local open_fence = nil
    for _, line in ipairs(lines or {}) do
        open_fence = advance_fence_state(open_fence, line)
    end
    local closed = vim.list_extend({}, lines or {})
    if open_fence ~= nil then
        closed[#closed + 1] = open_fence.indent .. string.rep(open_fence.char, open_fence.length)
    end
    return closed
end
```

- [x] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: PASS, prints `comment_text_spec: ok`.

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/render/comment_text.lua tests/lua/comment_text_spec.lua
git commit -m "feat(render): close unterminated code fences in comment bodies"
```

---

### Task 2: Bracket-free local thread tags

help-me-pick: implement L1 (hours=0.25 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/render/threads/init.lua` (`M.build_local_badge_from_thread`)
- Test: `tests/lua/threads_render_spec.lua`

**Interfaces:**
- Produces: `threads.create_local_tags_from_thread(thread) -> string[]`, for example `{ "local · unsent" }` or `{ "local · answered", "promoted" }`, and `{}` for non-local threads.
- Keeps: `threads.build_local_badge_from_thread(thread)` output byte-for-byte (`[local · unsent]`, `[local · answered] [promoted]`, `""`).

- [x] **Step 1: Write the failing test**

In `tests/lua/threads_render_spec.lua`, insert directly above the final `print("threads_render_spec: ok")`:

```lua
-- create_local_tags_from_thread: bracket-free tags for Markdown card headers.
assert(vim.deep_equal(render.create_local_tags_from_thread({ origin = "github" }), {}), "GitHub threads have no local tags")
assert(vim.deep_equal(render.create_local_tags_from_thread(local_unsent), { "local · unsent" }), "unsent tag")
assert(vim.deep_equal(render.create_local_tags_from_thread(local_sent), { "local · sent #2" }), "sent tag carries the round")
assert(vim.deep_equal(render.create_local_tags_from_thread(local_promoted), { "local · answered", "promoted" }), "promoted is its own tag")
assert(vim.deep_equal(render.create_local_tags_from_thread(local_nil_fields), { "local" }), "vim.NIL fields fall back to local")
assert(vim.deep_equal(render.create_local_tags_from_thread(vim.NIL), {}), "a vim.NIL thread has no tags")
```

- [x] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/threads_render_spec.lua`
Expected: FAIL with `attempt to call field 'create_local_tags_from_thread' (a nil value)`.

- [x] **Step 3: Write the minimal implementation**

In `lua/ava-review/render/threads/init.lua`, replace the whole `M.build_local_badge_from_thread` function (its doc comment included) with:

```lua
--- Lists the bracket-free agent delivery and promotion tags for a local thread
--- (`{ "local · unsent" }`, `{ "local · answered", "promoted" }`), or `{}` for
--- non-local threads. Markdown buffers show these without brackets.
function M.create_local_tags_from_thread(thread)
    if not M.is_local_thread(thread) then
        return {}
    end
    local agent = type(thread.agent) == "table" and thread.agent or nil
    local status_tag = "local"
    if agent and agent.state == "unsent" then
        status_tag = "local · unsent"
    elseif agent and agent.state == "sent" then
        local round = type(agent.round) == "number" and agent.round or 1
        status_tag = ("local · sent #%d"):format(round)
    elseif agent and agent.state == "answered" then
        status_tag = "local · answered"
    end
    local is_promoted = thread.promotedTo ~= nil and thread.promotedTo ~= vim.NIL and thread.promotedTo ~= ""
    return is_promoted and { status_tag, "promoted" } or { status_tag }
end

--- Formats the agent delivery state and promotion badge for a local thread,
--- or returns `""` for non-local threads.
function M.build_local_badge_from_thread(thread)
    local badges = vim.tbl_map(function(tag)
        return "[" .. tag .. "]"
    end, M.create_local_tags_from_thread(thread))
    return table.concat(badges, " ")
end
```

- [x] **Step 4: Run the tests to verify they pass**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/threads_render_spec.lua`
Expected: PASS, prints `threads_render_spec: ok` (the existing `[local ...]` badge assertions still pass).

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/render/threads/init.lua tests/lua/threads_render_spec.lua
git commit -m "feat(render): expose bracket-free local thread tags"
```

---

### Task 3: Comment card highlight groups

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/highlights/init.lua`
- Test: `tests/lua/highlights_spec.lua`

**Interfaces:**
- Produces: semantic links `AvaReviewCommentCard -> NormalFloat`, `AvaReviewCommentReplyCard -> AvaReviewCommentCard`, `AvaReviewCommentRail -> DiagnosticInfo`, `AvaReviewCommentReplyRail -> DiagnosticOk` (all `default = true`).
- Produces: derived `AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter` (rail `fg`/`ctermfg` on card `bg`/`ctermbg`), set on every `define_highlights`.
- Produces: pure `highlights.create_card_gutter_highlight(rail_highlight, card_highlight) -> { fg, ctermfg, bg, ctermbg }`.

- [x] **Step 1: Write the failing test**

In `tests/lua/highlights_spec.lua`, insert directly above the final `print("highlights_spec: ok")`:

```lua
-- Comment card groups: semantic links plus derived statuscolumn gutter groups.
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentCard", link = true }).link == "NormalFloat", "AvaReviewCommentCard links to NormalFloat")
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyCard", link = true }).link == "AvaReviewCommentCard", "reply cards share the card background")
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentRail", link = true }).link == "DiagnosticInfo", "root rail links to DiagnosticInfo")
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyRail", link = true }).link == "DiagnosticOk", "reply rail links to DiagnosticOk")
assert(
    vim.deep_equal(
        highlights.create_card_gutter_highlight(
            { fg = 0x8caaee, ctermfg = 111, bold = true },
            { bg = 0x232634, ctermbg = 235, fg = 0xffffff }
        ),
        { fg = 0x8caaee, ctermfg = 111, bg = 0x232634, ctermbg = 235 }
    ),
    "a gutter group takes only the rail foreground and the card background"
)
vim.api.nvim_set_hl(0, "AvaReviewCommentRail", { fg = 0x8caaee, ctermfg = 111 })
vim.api.nvim_set_hl(0, "AvaReviewCommentCard", { bg = 0x232634, ctermbg = 235 })
vim.api.nvim_set_hl(0, "AvaReviewCommentReplyRail", { fg = 0xa6d189, ctermfg = 150 })
jpr.define_highlights()
local root_gutter = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentGutter", link = false })
assert(
    root_gutter.fg == 0x8caaee and root_gutter.ctermfg == 111 and root_gutter.bg == 0x232634 and root_gutter.ctermbg == 235,
    vim.inspect(root_gutter)
)
local reply_gutter = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyGutter", link = false })
assert(reply_gutter.fg == 0xa6d189 and reply_gutter.bg == 0x232634, "reply gutter follows the linked card: " .. vim.inspect(reply_gutter))
vim.api.nvim_set_hl(0, "AvaReviewCommentRail", { fg = 0xe78284, ctermfg = 210 })
vim.api.nvim_exec_autocmds("ColorScheme", {})
local refreshed_gutter = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentGutter", link = false })
assert(refreshed_gutter.fg == 0xe78284 and refreshed_gutter.ctermfg == 210, "ColorScheme refreshes the gutter: " .. vim.inspect(refreshed_gutter))
```

- [x] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/highlights_spec.lua`
Expected: FAIL with `AvaReviewCommentCard links to NormalFloat`.

- [x] **Step 3: Write the minimal implementation**

In `lua/ava-review/highlights/init.lua`:

1. Replace the first three header comment lines with:

```lua
-- Highlight group definitions for jpr: semantic UI links, soft background-only
-- diff tints blended from the active colorscheme's Normal.bg, lazy OKLCH
-- contrast-adjusted foreground companion groups, and the conversation card
-- gutter groups derived from the card and rail groups.
```

2. In `SEMANTIC_LINKS`, add these four entries directly after `AvaReviewAuthor = "Identifier",`:

```lua
    AvaReviewCommentCard = "NormalFloat",
    AvaReviewCommentReplyCard = "AvaReviewCommentCard",
    AvaReviewCommentRail = "DiagnosticInfo",
    AvaReviewCommentReplyRail = "DiagnosticOk",
```

3. Directly after the `SEMANTIC_LINKS` table, add:

```lua
local CARD_GUTTER_SOURCES = {
    AvaReviewCommentGutter = { rail = "AvaReviewCommentRail", card = "AvaReviewCommentCard" },
    AvaReviewCommentReplyGutter = { rail = "AvaReviewCommentReplyRail", card = "AvaReviewCommentReplyCard" },
}
```

4. Directly above `M.define_highlights`, add:

```lua
--- Creates the spec for a card gutter group: `rail_highlight`'s foreground on
--- `card_highlight`'s background. A 'statuscolumn' item takes exactly one
--- highlight group, so the rail cannot be stacked over the card there.
function M.create_card_gutter_highlight(rail_highlight, card_highlight)
    return {
        fg = rail_highlight.fg,
        ctermfg = rail_highlight.ctermfg,
        bg = card_highlight.bg,
        ctermbg = card_highlight.ctermbg,
    }
end

local function apply_card_gutter_highlights()
    for group_name, sources in pairs(CARD_GUTTER_SOURCES) do
        local rail_highlight = vim.api.nvim_get_hl(0, { name = sources.rail, link = false })
        local card_highlight = vim.api.nvim_get_hl(0, { name = sources.card, link = false })
        vim.api.nvim_set_hl(0, group_name, M.create_card_gutter_highlight(rail_highlight, card_highlight))
    end
end
```

5. In `M.define_highlights`, call it right after the `SEMANTIC_LINKS` loop:

```lua
    for group_name, target in pairs(SEMANTIC_LINKS) do
        vim.api.nvim_set_hl(0, group_name, { link = target, default = true })
    end
    apply_card_gutter_highlights()
    apply_diff_highlights()
```

- [x] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/highlights_spec.lua`
Expected: PASS, prints `highlights_spec: ok`.

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/highlights/init.lua tests/lua/highlights_spec.lua
git commit -m "feat(highlights): add conversation card and gutter groups"
```

---

### Task 4: Pure card header and gutter text

help-me-pick: implement L1 (hours=0.75 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Create: `lua/ava-review/render/threads/card_header.lua`
- Create: `lua/ava-review/render/threads/card_gutter.lua`
- Test: `tests/lua/comment_cards_spec.lua` (create)

**Interfaces:**
- Produces: `card_header.create_card_header(message, opts?) -> { text, spans = { { col_start, col_end, group } } }` with `opts.is_reply` and `opts.local_tags`; `card_header.login_to_display_text(author) -> string`; `card_header.REPLY_MARKER = "↳ "`.
- Produces: `card_gutter.build_gutter_text(card_line?, opts?) -> string` (a `statuscolumn` format string, always `GUTTER_WIDTH` cells) with `card_line = { part = "top"|"inner"|"bottom", is_reply }`, `opts.virtnum`, `opts.is_cursor_line`.
- Produces: `card_gutter.create_reply_indent_chunk(part) -> { text, group }` (the last `REPLY_INDENT` cells of a reply card's prefix); `card_gutter.pick_card_groups(is_reply) -> { card, gutter, rail }`; `card_gutter.GUTTER_WIDTH = 5`; `card_gutter.REPLY_INDENT = 2`.

- [x] **Step 1: Write the failing test**

Create `tests/lua/comment_cards_spec.lua`:

```lua
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local card_header = require("ava-review.render.threads.card_header")
local card_gutter = require("ava-review.render.threads.card_gutter")

local function find_span_text(header, group)
    for _, span in ipairs(header.spans) do
        if span.group == group then
            return header.text:sub(span.col_start + 1, span.col_end)
        end
    end
    return nil
end

local function strip_groups(gutter_text)
    return (gutter_text:gsub("%%#[^#]*#", ""))
end

-- Header: author, time, and edit mark as Markdown-safe text with spans.
local root_header = card_header.create_card_header({
    author = "alice",
    created = "2026-11-20T00:00:00Z",
    updated = "2026-11-20T00:00:00Z",
})
assert(root_header.text == "@alice · 2026-11-20T00:00:00Z", root_header.text)
assert(find_span_text(root_header, "AvaReviewAuthor") == "@alice", vim.inspect(root_header.spans))
assert(find_span_text(root_header, "AvaReviewMuted") == " · 2026-11-20T00:00:00Z", vim.inspect(root_header.spans))

local edited_reply = card_header.create_card_header({
    author = "bob",
    created = "2026-11-20T01:00:00Z",
    updated = "2026-11-20T02:00:00Z",
    sync = "failed",
}, { is_reply = true })
assert(edited_reply.text == "↳ @bob · 2026-11-20T01:00:00Z (edited) · failed", edited_reply.text)
assert(find_span_text(edited_reply, "AvaReviewCommentReplyRail") == "↳ ", vim.inspect(edited_reply.spans))
assert(find_span_text(edited_reply, "AvaReviewThreadFailed") == "failed", vim.inspect(edited_reply.spans))

for sync_state, tag in pairs({ draft = "draft", queued = "queued", pending = "sending" }) do
    local header = card_header.create_card_header({ author = "a", created = "c", updated = "c", sync = sync_state })
    assert(header.text == "@a · c · " .. tag, header.text)
    assert(find_span_text(header, "AvaReviewThreadDraft") == tag, vim.inspect(header.spans))
end
local published = card_header.create_card_header({ author = "a", created = "c", updated = "c", sync = "published" })
assert(published.text == "@a · c", "published messages carry no sync tag: " .. published.text)

-- Local tags and bot logins: no square brackets ever reach the Markdown buffer.
local local_header = card_header.create_card_header(
    { author = "claude", created = "c", updated = "c" },
    { local_tags = { "local · unsent", "promoted" } }
)
assert(local_header.text == "@claude · c · local · unsent · promoted", local_header.text)
local local_spans = vim.tbl_filter(function(span)
    return span.group == "AvaReviewThreadLocal"
end, local_header.spans)
assert(#local_spans == 2, vim.inspect(local_header.spans))
local bot_header = card_header.create_card_header({ author = "vercel[bot]", created = "c", updated = "c" })
assert(bot_header.text == "@vercel (bot) · c", bot_header.text)
assert(bot_header.text:find("[", 1, true) == nil, bot_header.text)
assert(card_header.login_to_display_text("a\nb") == "a b", "logins stay on one line")

-- Gutter: one five-cell 'statuscolumn' string per screen row. A reply's
-- prefix is the root shape shifted right by REPLY_INDENT cells.
local root_top = { part = "top", is_reply = false }
local root_inner = { part = "inner", is_reply = false }
local root_bottom = { part = "bottom", is_reply = false }
local reply_top = { part = "top", is_reply = true }
local reply_inner = { part = "inner", is_reply = true }
local reply_bottom = { part = "bottom", is_reply = true }
local gutter_cases = {
    { nil, { virtnum = 0 }, "     " },
    { root_top, { virtnum = 0 }, "╭─── " },
    { root_inner, { virtnum = 0 }, "│    " },
    { root_bottom, { virtnum = 0 }, "╰────" },
    { reply_top, { virtnum = 0 }, "  ╭──" },
    { reply_inner, { virtnum = 0 }, "  │  " },
    { reply_bottom, { virtnum = 0 }, "  ╰──" },
    { root_top, { virtnum = 1 }, "│    " },
    { reply_top, { virtnum = 1 }, "  │  " },
    { reply_inner, { virtnum = 2 }, "  │  " },
    { root_inner, { virtnum = -1 }, "│    " },
    { root_bottom, { virtnum = 1 }, "     " },
    { reply_bottom, { virtnum = -1 }, "     " },
    { root_inner, { virtnum = 0, is_cursor_line = true }, "┃    " },
    { root_top, { virtnum = 0, is_cursor_line = true }, "┎─── " },
    { reply_top, { virtnum = 0, is_cursor_line = true }, "  ┎──" },
    { reply_inner, { virtnum = 1, is_cursor_line = true }, "  ┃  " },
    { root_bottom, { virtnum = 0, is_cursor_line = true }, "╰────" },
}
for index, case in ipairs(gutter_cases) do
    local gutter_text = card_gutter.build_gutter_text(case[1], case[2])
    assert(strip_groups(gutter_text) == case[3], index .. ": [" .. strip_groups(gutter_text) .. "]")
    assert(vim.fn.strdisplaywidth(strip_groups(gutter_text)) == card_gutter.GUTTER_WIDTH, index .. ": width")
end
assert(card_gutter.build_gutter_text(nil) == "%#Normal#     ", "outside a card the gutter is blank Normal")
assert(card_gutter.build_gutter_text(root_top, { virtnum = 0 }):find("%#AvaReviewCommentGutter#", 1, true), "root rail on the card background")
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#AvaReviewCommentReplyGutter#", 1, true), "reply rail group")
assert(card_gutter.build_gutter_text(reply_bottom, { virtnum = 0 }):find("%#AvaReviewCommentReplyRail#", 1, true), "bottom edge has no card background")
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#Normal#  ", 1, true) == 1, "reply indent stays outside the card")
assert(vim.deep_equal(card_gutter.pick_card_groups(true), { card = "AvaReviewCommentReplyCard", gutter = "AvaReviewCommentReplyGutter", rail = "AvaReviewCommentReplyRail" }), "reply groups")

-- Reply indent chunks: the last two prefix cells, drawn inline on first rows.
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("top"), { "─ ", "AvaReviewCommentReplyGutter" }), "header continues the top edge")
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("inner"), { "  ", "AvaReviewCommentReplyCard" }), "inner lines get card padding")
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("bottom"), { "──", "AvaReviewCommentReplyRail" }), "bottom edge continues")

print("comment_cards_spec: ok")
```

- [x] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: FAIL with `module 'jpr.render.threads.card_header' not found`.

- [x] **Step 3: Write the minimal implementation**

Create `lua/ava-review/render/threads/card_header.lua`:

```lua
-- Pure header line for one PR conversation comment card: the author, time,
-- edit mark, and sync and local tags as Markdown-safe text (never `[...]`,
-- which Markdown renderers conceal) plus the highlight spans over it.
local one_line = require("ava-review.render.panel").one_line

local M = {}

--- The marker that starts a reply card's header line.
M.REPLY_MARKER = "↳ "

local SYNC_TAGS = {
    draft = { text = "draft", group = "AvaReviewThreadDraft" },
    queued = { text = "queued", group = "AvaReviewThreadDraft" },
    pending = { text = "sending", group = "AvaReviewThreadDraft" },
    failed = { text = "failed", group = "AvaReviewThreadFailed" },
}

--- Converts a GitHub login to header text on one line, showing a bot's
--- `name[bot]` as `name (bot)` because Markdown hides shortcut-link brackets.
function M.login_to_display_text(author)
    local login = one_line(author or "")
    local bot_name = login:match("^(.+)%[bot%]$")
    if bot_name then
        return bot_name .. " (bot)"
    end
    return login
end

local function append_span(header, text, group)
    local col_start = #header.text
    header.text = header.text .. text
    header.spans[#header.spans + 1] = { col_start = col_start, col_end = #header.text, group = group }
end

local function append_tag(header, tag_text, group)
    append_span(header, " · ", "AvaReviewMuted")
    append_span(header, tag_text, group)
end

--- Creates `{ text, spans }` for `message`'s card header, where each span is
--- `{ col_start, col_end, group }` in 0-based bytes. `opts.is_reply` adds the
--- reply marker and `opts.local_tags` (a local thread's root card) appends
--- tags such as `local · unsent` and `promoted`.
function M.create_card_header(message, opts)
    local options = opts or {}
    local header = { text = "", spans = {} }
    if options.is_reply then
        append_span(header, M.REPLY_MARKER, "AvaReviewCommentReplyRail")
    end
    append_span(header, "@" .. M.login_to_display_text(message.author), "AvaReviewAuthor")
    local is_edited = message.updated ~= nil and message.updated ~= message.created
    append_span(header, " · " .. one_line(message.created or "") .. (is_edited and " (edited)" or ""), "AvaReviewMuted")
    local sync_tag = SYNC_TAGS[message.sync]
    if sync_tag then
        append_tag(header, sync_tag.text, sync_tag.group)
    end
    for _, local_tag in ipairs(options.local_tags or {}) do
        append_tag(header, local_tag, "AvaReviewThreadLocal")
    end
    return header
end

return M
```

Create `lua/ava-review/render/threads/card_gutter.lua`:

```lua
-- Pure 'statuscolumn' text for PR conversation comment cards. The gutter draws
-- each card's rounded left edge on every screen row, so soft-wrapped rows keep
-- their rail. A reply card is the root card's shape shifted right by
-- REPLY_INDENT cells: the gutter draws its first GUTTER_WIDTH cells and an
-- inline chunk at column 0 draws the rest on each line's first screen row.
local M = {}

--- Width in cells of the conversation gutter; buffer text starts right after it.
M.GUTTER_WIDTH = 5

--- How many cells a reply card (rail and text) sits right of a root card.
M.REPLY_INDENT = 2

local ROOT_GROUPS = { card = "AvaReviewCommentCard", gutter = "AvaReviewCommentGutter", rail = "AvaReviewCommentRail" }
local REPLY_GROUPS = { card = "AvaReviewCommentReplyCard", gutter = "AvaReviewCommentReplyGutter", rail = "AvaReviewCommentReplyRail" }
local ROOT_PREFIXES = { top = "╭─── ", inner = "│    ", bottom = "╰────" }
local HEAVY_PREFIXES = { top = "┎─── ", inner = "┃    " }
local REPLY_CHUNK_GROUPS = { top = REPLY_GROUPS.gutter, inner = REPLY_GROUPS.card, bottom = REPLY_GROUPS.rail }

--- Picks the `{ card, gutter, rail }` highlight groups for a root or reply card.
function M.pick_card_groups(is_reply)
    return is_reply and REPLY_GROUPS or ROOT_GROUPS
end

local function build_item(group, text)
    return "%#" .. group .. "#" .. text
end

local function pick_row_part(part, virtnum)
    if virtnum == 0 then
        return part
    end
    return part ~= "bottom" and "inner" or nil
end

--- Builds the 'statuscolumn' format string for one screen row. `card_line` is
--- `{ part = "top"|"inner"|"bottom", is_reply }`, or nil outside a card.
--- `opts.virtnum` is `v:virtnum` (positive on wrapped rows, negative on virtual
--- lines) and `opts.is_cursor_line` draws the cursor line's rail heavy.
function M.build_gutter_text(card_line, opts)
    local options = opts or {}
    local virtnum = tonumber(options.virtnum) or 0
    local part = card_line and pick_row_part(card_line.part, virtnum) or nil
    if part == nil then
        return build_item("Normal", string.rep(" ", M.GUTTER_WIDTH))
    end
    local groups = M.pick_card_groups(card_line.is_reply)
    local is_heavy = options.is_cursor_line == true and virtnum >= 0
    local prefix = (is_heavy and HEAVY_PREFIXES[part]) or ROOT_PREFIXES[part]
    local edge_group = part == "bottom" and groups.rail or groups.gutter
    if not card_line.is_reply then
        return build_item(edge_group, prefix)
    end
    local shown_prefix = vim.fn.strcharpart(prefix, 0, M.GUTTER_WIDTH - M.REPLY_INDENT)
    return build_item("Normal", string.rep(" ", M.REPLY_INDENT)) .. build_item(edge_group, shown_prefix)
end

--- Creates the inline `{ text, group }` chunk that draws the last REPLY_INDENT
--- cells of a reply card's prefix for `part` on a line's first screen row.
function M.create_reply_indent_chunk(part)
    local text = vim.fn.strcharpart(ROOT_PREFIXES[part], M.GUTTER_WIDTH - M.REPLY_INDENT)
    return { text, REPLY_CHUNK_GROUPS[part] }
end

return M
```

- [x] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: PASS, prints `comment_cards_spec: ok`.

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/render/threads/card_header.lua lua/ava-review/render/threads/card_gutter.lua tests/lua/comment_cards_spec.lua
git commit -m "feat(render): add pure comment card header and gutter text"
```

---

### Task 5: Reflow long Markdown lines into soft line breaks

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/render/comment_text.lua` (add after `M.close_unterminated_fence`)
- Test: `tests/lua/comment_text_spec.lua`

**Interfaces:**
- Consumes: the file-local `advance_fence_state` from Task 1.
- Produces: `comment_text.reflow_markdown_lines(lines: string[], width: integer?) -> string[]` (a new list; widths under 20 or nil return a copy).

- [x] **Step 1: Write the failing test**

In `tests/lua/comment_text_spec.lua`, insert this block directly above the line `local layout = threads.create_message_layout()`:

````lua
-- reflow_markdown_lines: long paragraph and list item lines become soft line
-- breaks that fit the width; everything else is kept as it is.
local function reflow(lines, width)
    return comment_text.reflow_markdown_lines(lines, width)
end
local twelve_words = "one two three four five six seven eight nine ten eleven twelve"
assert(
    vim.deep_equal(reflow({ twelve_words }, 22), { "one two three four", "five six seven eight", "nine ten eleven twelve" }),
    vim.inspect(reflow({ twelve_words }, 22))
)
assert(
    vim.deep_equal(reflow({ "- alpha beta gamma delta epsilon zeta eta theta" }, 20), { "- alpha beta gamma", "delta epsilon zeta", "eta theta" }),
    "list items continue as lazy continuation lines"
)
assert(
    vim.deep_equal(reflow({ "- supercalifragilisticexpialidocious word" }, 20), { "- supercalifragilisticexpialidocious", "word" }),
    "a list marker never ends a line alone"
)
assert(
    vim.deep_equal(reflow({ "aaaa bbbb cccc dddd - eeee # ffff > gggg 1. hhhh" }, 20), { "aaaa bbbb cccc dddd -", "eeee # ffff > gggg 1.", "hhhh" }),
    "never breaks before a word that could start a block"
)
assert(
    vim.deep_equal(reflow({ "run `cmd with many words inside` please now" }, 20), { "run `cmd with many words inside`", "please now" }),
    "never breaks inside an inline code span"
)
assert(
    vim.deep_equal(reflow({ "alpha beta gamma delta epsilon zeta  " }, 20), { "alpha beta gamma", "delta epsilon zeta  " }),
    "a trailing hard line break stays on the last piece"
)
assert(
    vim.deep_equal(reflow({ "alpha  beta gamma delta epsilon zeta" }, 20), { "alpha  beta gamma", "delta epsilon zeta" }),
    "spacing inside a piece is kept"
)
local kept_lines = {
    "| a long table row | with many cells | that is wide |",
    "",
    "$$ a long display math line that keeps going and going $$",
    "- - - - - - - - - - - - - - - -",
    "# a long heading line that keeps going and going",
    "> a long quote line that keeps going and going",
    "    an indented code line that keeps going and going",
    "<details> an html line that keeps going and going",
    "[vc]: #a-long-reference-definition that keeps going",
    "```",
    "code inside a fence that keeps going and going on",
    "```",
    "short line",
}
assert(vim.deep_equal(reflow(kept_lines, 20), kept_lines), vim.inspect(reflow(kept_lines, 20)))
assert(vim.deep_equal(reflow({ twelve_words }, 10), { twelve_words }), "widths under 20 do not reflow")
assert(vim.deep_equal(reflow({ twelve_words }, nil), { twelve_words }), "no width, no reflow")
local long_url = "see https://example.com/a/very/long/path/that/never/fits/anywhere ok"
assert(
    vim.deep_equal(reflow({ long_url }, 20), { "see https://example.com/a/very/long/path/that/never/fits/anywhere", "ok" }),
    "a word longer than the width stays whole"
)
assert(
    vim.deep_equal(reflow({ "alpha beta gamma (delta epsilon)" }, 20), { "alpha beta gamma", "(delta epsilon)" }),
    "a word starting with ( can start a continuation line"
)
local reflowed_words = reflow({ twelve_words }, 20)
local function assert_block_kept(block_lines, message)
    local input = vim.list_extend(vim.list_extend({}, block_lines), { twelve_words })
    local expected = vim.list_extend(vim.list_extend({}, block_lines), reflowed_words)
    assert(vim.deep_equal(reflow(input, 20), expected), message .. ": " .. vim.inspect(reflow(input, 20)))
end
assert_block_kept({
    "| a | b |",
    "| - | - |",
    "| 1 | 2 |",
    "a long lazy table row without pipes that keeps going",
    "",
}, "a table continues until a blank line")
assert_block_kept({ "<pre>", "a long line inside pre that keeps going and going", "</pre>" }, "pre block")
assert_block_kept({ "<textarea>", "a long line inside a textarea that keeps going", "</textarea>" }, "textarea block")
assert_block_kept({ "<SCRIPT type=x>", "a long line inside a script that keeps going", "</script>" }, "script block")
assert_block_kept({ "<style>", "a long line inside a style that keeps going and going", "</style>" }, "style block")
assert_block_kept({ "<pre>one line</pre>" }, "a raw block can close on its own line")
assert_block_kept({ "$$", "a long line inside display math that keeps going", "$$" }, "display math block")
assert(
    vim.deep_equal(reflow({ "aaaa bbbb cccc C:\\ dddd eeee" }, 20), { "aaaa bbbb cccc C:\\ dddd", "eeee" }),
    "never breaks right after a backslash: " .. vim.inspect(reflow({ "aaaa bbbb cccc C:\\ dddd eeee" }, 20))
)
for _, task_line in ipairs({ "- [ ] supercalifragilisticexpialidocious word", "* [x] supercalifragilisticexpialidocious word" }) do
    local expected = { task_line:sub(1, -6), "word" }
    assert(vim.deep_equal(reflow({ task_line }, 20), expected), "a task checkbox never ends a line alone: " .. vim.inspect(reflow({ task_line }, 20)))
end
local reflow_input = { twelve_words }
reflow(reflow_input, 20)
assert(#reflow_input == 1 and reflow_input[1] == twelve_words, "the input list is not mutated")
````

- [x] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: FAIL with `attempt to call field 'reflow_markdown_lines' (a nil value)`.

- [x] **Step 3: Write the minimal implementation**

In `lua/ava-review/render/comment_text.lua`, insert directly after the `M.close_unterminated_fence` function:

```lua
local MIN_REFLOW_WIDTH = 20

local KEPT_LINE_PATTERNS = {
    "^%s",
    "^#",
    "^>",
    "^<",
    "^%[[^%]]*%]:",
    "^[-*_=][-*_=%s]*$",
}

local RAW_HTML_TAGS = { pre = true, textarea = true, script = true, style = true }

local TASK_PREFIX_PATTERNS = { "^[-*+]%s+%[[ xX]%]%s", "^%d+[.)]%s+%[[ xX]%]%s" }

local function is_reflowable_line(line)
    for _, pattern in ipairs(KEPT_LINE_PATTERNS) do
        if line:match(pattern) then
            return false
        end
    end
    return true
end

local function has_block_closer(block, line, search_from)
    if block.kind == "math" then
        return line:find("$$", search_from, true) ~= nil
    end
    return line:lower():find(block.closer, search_from, true) ~= nil
end

local function open_kept_block(line)
    local tag = (line:match("^<(%a+)") or ""):lower()
    if RAW_HTML_TAGS[tag] then
        return { kind = "html", closer = "</" .. tag }, #tag + 2
    end
    if line:match("^%$%$") then
        return { kind = "math" }, 3
    end
    if line:find("|", 1, true) then
        return { kind = "table" }, nil
    end
    return nil, nil
end

-- Advances the kept block (a table until a blank line, a raw `<pre>`,
-- `<textarea>`, `<script>`, or `<style>` block until its closing tag, or `$$`
-- math until the closing `$$`) past `line`, and says whether `line` is in one.
local function advance_kept_block(block, line)
    if block == nil then
        local opened, search_from = open_kept_block(line)
        if opened ~= nil and search_from ~= nil and has_block_closer(opened, line, search_from) then
            return nil, true
        end
        return opened, opened ~= nil
    end
    if block.kind == "table" then
        if vim.trim(line) == "" then
            return nil, false
        end
        return block, true
    end
    if has_block_closer(block, line, 1) then
        return nil, true
    end
    return block, true
end

-- Advances the fenced code and kept block state past `line`, and says whether
-- `line` must be kept whole. Fences only open outside raw HTML and math.
local function advance_reflow_state(state, line)
    if state.block == nil or state.block.kind == "table" then
        local open_fence, is_code_line = advance_fence_state(state.fence, line)
        if is_code_line then
            return { fence = open_fence, block = nil }, true
        end
    end
    local block, is_kept_line = advance_kept_block(state.block, line)
    return { fence = nil, block = block }, is_kept_line
end

local function can_start_continuation(word)
    return word:match("^[%w\128-\255%(\"'!]") ~= nil and word:match("^%d+[.)]$") == nil
end

local function list_words(line)
    local words = {}
    for start_at, text, after_at in line:gmatch("()(%S+)()") do
        words[#words + 1] = { start_at = start_at, end_at = after_at - 1, text = text }
    end
    return words
end

local function has_odd_backticks(text)
    local _, count = text:gsub("`", "")
    return count % 2 == 1
end

-- The index of the first word a line may break before: never before the word
-- after a list marker, or after a task list item's checkbox.
local function find_first_break_index(line)
    for _, pattern in ipairs(TASK_PREFIX_PATTERNS) do
        local task_prefix = line:match(pattern)
        if task_prefix then
            return #list_words(task_prefix) + 2
        end
    end
    return 3
end

local function can_break_before(word, previous_word, is_in_code)
    return not is_in_code and previous_word.text:sub(-1) ~= "\\" and can_start_continuation(word.text)
end

local function split_line(line, width)
    local pieces, piece_start, previous_word, is_in_code = {}, 1, nil, false
    local first_break_index = find_first_break_index(line)
    for index, word in ipairs(list_words(line)) do
        local is_too_wide = vim.fn.strdisplaywidth(line:sub(piece_start, word.end_at)) > width
        if index >= first_break_index and is_too_wide and can_break_before(word, previous_word, is_in_code) then
            pieces[#pieces + 1] = line:sub(piece_start, previous_word.end_at)
            piece_start = word.start_at
        end
        is_in_code = is_in_code ~= has_odd_backticks(word.text)
        previous_word = word
    end
    pieces[#pieces + 1] = line:sub(piece_start)
    return pieces
end

--- Returns a copy of `lines` where each paragraph or list item line wider than
--- `width` display cells is split at spaces into soft line breaks, so the
--- Markdown means the same. Fenced code, tables (and every line after a `|` row
--- until a blank line), raw `<pre>`, `<textarea>`, `<script>`, and `<style>`
--- blocks, `$$` math blocks, headings, quotes, HTML, link definitions, thematic
--- breaks, and indented lines are kept whole. A line never breaks before a word
--- that could start a block, inside an inline code span, right after a word
--- ending in `\`, or before the first word after a list marker or task
--- checkbox. Widths under 20 (or nil) do nothing.
function M.reflow_markdown_lines(lines, width)
    local reflowed, state = {}, {}
    local is_too_narrow = type(width) ~= "number" or width < MIN_REFLOW_WIDTH
    for _, line in ipairs(lines or {}) do
        local is_kept_line
        state, is_kept_line = advance_reflow_state(state, line)
        if is_too_narrow or is_kept_line or vim.fn.strdisplaywidth(line) <= width or not is_reflowable_line(line) then
            reflowed[#reflowed + 1] = line
        else
            vim.list_extend(reflowed, split_line(line, width))
        end
    end
    return reflowed
end
```

- [x] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: PASS, prints `comment_text_spec: ok`.

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/render/comment_text.lua tests/lua/comment_text_spec.lua
git commit -m "feat(render): reflow long Markdown lines into soft line breaks"
```

---

### Task 6: Pure card layout

help-me-pick: implement L2 (hours=1.25 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Create: `lua/ava-review/render/threads/card_layout.lua`
- Modify: `lua/ava-review/render/threads/popup_layout.lua` (`create_message_layout`, new `add_message_range`, `append_formatted_message`)
- Modify: `lua/ava-review/render/threads/init.lua` (require `card_layout`, add `append_card_message`, header comment)
- Test: `tests/lua/comment_cards_spec.lua`

**Interfaces:**
- Consumes: `card_header.create_card_header`, `card_gutter.pick_card_groups`, `card_gutter.create_reply_indent_chunk`, `card_gutter.REPLY_INDENT`, `comment_text.render_body`, `comment_text.close_unterminated_fence`, `comment_text.reflow_markdown_lines`, `threads.build_reactions_line`.
- Produces: `create_message_layout()` returns `{ lines, highlights, message_ranges, extmarks = {}, card_lines = {}, add }`.
- Produces: `popup_layout.add_message_range(layout, thread, message, first_line)` (range `first_line .. #layout.lines`).
- Produces: `threads.append_card_message(layout, thread, message, opts?)` with `opts.is_reply`, `opts.local_tags`, `opts.rule_width`, `opts.text_width` (window width minus the gutter; reply bodies are reflowed to `text_width - REPLY_INDENT`); fills `layout.lines`, `layout.highlights`, `layout.extmarks` (`{ line = 0-based, col = 0, opts }`), `layout.card_lines` (`[line_number] = { part, is_reply }`), and one `layout.message_ranges` entry.

- [x] **Step 1: Write the failing test**

In `tests/lua/comment_cards_spec.lua`, insert directly above the final `print("comment_cards_spec: ok")`:

````lua
-- Card layout: Markdown lines, card parts, chrome specs, and ranges.
local threads = require("ava-review.render.threads")

local function find_specs(layout, line_number)
    return vim.tbl_filter(function(spec)
        return spec.line == line_number - 1
    end, layout.extmarks)
end

local function find_line_hl_group(layout, line_number)
    for _, spec in ipairs(find_specs(layout, line_number)) do
        if spec.opts.line_hl_group then
            return spec.opts.line_hl_group
        end
    end
    return nil
end

local function find_virt_chunks(layout, line_number, position)
    for _, spec in ipairs(find_specs(layout, line_number)) do
        if spec.opts.virt_text_pos == position then
            return spec.opts.virt_text, spec.opts.priority
        end
    end
    return nil, nil
end

local function has_highlight(layout, line_number, group)
    for _, highlight in ipairs(layout.highlights) do
        if highlight.line == line_number - 1 and highlight.group == group then
            return true
        end
    end
    return false
end

local recover_note = "concurrent edit on GitHub won; press e to recover your offline text"
local card_thread = { id = "T1", origin = "github", anchor = { kind = "pr", side = "RIGHT" } }
local root_message = {
    id = "M1",
    author = "vercel[bot]",
    created = "2026-11-30T20:17:00Z",
    updated = "2026-11-30T20:20:00Z",
    body = "Learn more about [Vercel](https://vercel.link).\n\n| Project | Status |\n| :--- | :--- |\n| avandar | Ready |",
    reactions = { { content = "THUMBS_UP", count = 2, viewerHasReacted = true } },
}
local reply_message = {
    id = "M2",
    author = "pablo",
    created = "2026-11-30T20:30:00Z",
    updated = "2026-11-30T20:30:00Z",
    body = "Looks **good**.",
    sync = "failed",
    syncError = "rate\nlimited",
    recoverableBody = "offline text",
    reactions = {},
}
local layout = threads.create_message_layout()
threads.append_card_message(layout, card_thread, root_message, { rule_width = 30 })
threads.append_card_message(layout, card_thread, reply_message, { is_reply = true, rule_width = 30 })

assert(vim.deep_equal(layout.lines, {
    "@vercel (bot) · 2026-11-30T20:17:00Z (edited)",
    "",
    "Learn more about [Vercel](https://vercel.link).",
    "",
    "| Project | Status |",
    "| :--- | :--- |",
    "| avandar | Ready |",
    "",
    "",
    "",
    "↳ @pablo · 2026-11-30T20:30:00Z · failed",
    "",
    "",
    "",
    "Looks **good**.",
    "",
    "",
}), vim.inspect(layout.lines))

local expected_parts = {
    "top", "inner", "inner", "inner", "inner", "inner", "inner", "inner", "inner", "bottom",
    "top", "inner", "inner", "inner", "inner", "inner", "bottom",
}
for line_number, part in ipairs(expected_parts) do
    local card_line = layout.card_lines[line_number]
    assert(card_line ~= nil and card_line.part == part, line_number .. ": " .. vim.inspect(card_line))
    assert(card_line.is_reply == (line_number >= 11), line_number .. ": reply flag " .. vim.inspect(card_line))
    local expected_group = nil
    if part ~= "bottom" then
        expected_group = line_number >= 11 and "AvaReviewCommentReplyCard" or "AvaReviewCommentCard"
    end
    assert(find_line_hl_group(layout, line_number) == expected_group, line_number .. ": card background")
end

local rule = string.rep("─", 30)
assert(vim.deep_equal(find_virt_chunks(layout, 1, "eol"), { { rule, "AvaReviewCommentGutter" } }), vim.inspect(find_specs(layout, 1)))
assert(vim.deep_equal(find_virt_chunks(layout, 11, "eol"), { { rule, "AvaReviewCommentReplyGutter" } }), vim.inspect(find_specs(layout, 11)))
assert(vim.deep_equal(find_virt_chunks(layout, 10, "overlay"), { { rule, "AvaReviewCommentRail" } }), vim.inspect(find_specs(layout, 10)))
assert(vim.deep_equal(find_virt_chunks(layout, 17, "overlay"), { { rule, "AvaReviewCommentReplyRail" } }), vim.inspect(find_specs(layout, 17)))
assert(find_virt_chunks(layout, 1, "inline") == nil and find_virt_chunks(layout, 3, "inline") == nil, "root lines get no indent chunk")
assert(vim.deep_equal(find_virt_chunks(layout, 9, "inline"), { { "👍 2*", "AvaReviewReactionActive" } }), vim.inspect(find_specs(layout, 9)))
local reply_header_chunks, inline_priority = find_virt_chunks(layout, 11, "inline")
assert(vim.deep_equal(reply_header_chunks, { { "─ ", "AvaReviewCommentReplyGutter" } }) and inline_priority == 0, vim.inspect(find_specs(layout, 11)))
assert(
    vim.deep_equal(find_virt_chunks(layout, 12, "inline"), { { "  ", "AvaReviewCommentReplyCard" }, { "error: rate limited", "AvaReviewError" } }),
    vim.inspect(find_specs(layout, 12))
)
assert(
    vim.deep_equal(find_virt_chunks(layout, 13, "inline"), { { "  ", "AvaReviewCommentReplyCard" }, { recover_note, "AvaReviewThreadDraft" } }),
    vim.inspect(find_specs(layout, 13))
)
assert(vim.deep_equal(find_virt_chunks(layout, 15, "inline"), { { "  ", "AvaReviewCommentReplyCard" } }), "reply body lines are indented")
assert(vim.deep_equal(find_virt_chunks(layout, 17, "inline"), { { "──", "AvaReviewCommentReplyRail" } }), "the reply bottom edge continues")
assert(has_highlight(layout, 1, "AvaReviewAuthor") and has_highlight(layout, 11, "AvaReviewThreadFailed"), vim.inspect(layout.highlights))

assert(layout.message_ranges[1].first == 1 and layout.message_ranges[1].last == 10, vim.inspect(layout.message_ranges[1]))
assert(layout.message_ranges[2].first == 11 and layout.message_ranges[2].last == 17, vim.inspect(layout.message_ranges[2]))
assert(layout.message_ranges[2].thread_id == "T1" and layout.message_ranges[2].message_id == "M2", vim.inspect(layout.message_ranges[2]))
assert(threads.find_message_at_line(layout, 11).message_id == "M2", "a header line belongs to its own message")
assert(threads.find_message_at_line(layout, 10).message_id == "M1", "a bottom edge belongs to its own message")
for _, line in ipairs(layout.lines) do
    assert(line:find("[bot]", 1, true) == nil and line:find("____", 1, true) == nil, "no bracket badges or box rules: " .. line)
end

-- An empty body has no spacer; an unclosed fence is closed inside its card.
local empty_layout = threads.create_message_layout()
threads.append_card_message(empty_layout, card_thread, { id = "M3", author = "a", created = "c", updated = "c", body = "" }, { rule_width = 8 })
assert(vim.deep_equal(empty_layout.lines, { "@a · c", "", "" }), vim.inspect(empty_layout.lines))
local fenced_layout = threads.create_message_layout()
threads.append_card_message(fenced_layout, card_thread, { id = "M4", author = "a", created = "c", updated = "c", body = "```lua\nlocal x = 1" }, { rule_width = 8 })
assert(vim.deep_equal(fenced_layout.lines, { "@a · c", "", "```lua", "local x = 1", "```", "", "" }), vim.inspect(fenced_layout.lines))

-- Reply bodies are reflowed to the text width minus the reply indent; root bodies are not.
local long_body = "one two three four five six seven eight nine ten eleven twelve"
local reflow_layout = threads.create_message_layout()
threads.append_card_message(reflow_layout, card_thread, { id = "M5", author = "b", created = "c", updated = "c", body = long_body }, { rule_width = 8, text_width = 24 })
threads.append_card_message(
    reflow_layout,
    card_thread,
    { id = "M6", author = "c", created = "c", updated = "c", body = long_body },
    { is_reply = true, rule_width = 8, text_width = 24 }
)
assert(vim.deep_equal(reflow_layout.lines, {
    "@b · c", "", long_body, "", "",
    "↳ @c · c", "", "one two three four", "five six seven eight", "nine ten eleven twelve", "", "",
}), vim.inspect(reflow_layout.lines))

-- Local tags reach the header with the AvaReviewThreadLocal highlight.
local local_layout = threads.create_message_layout()
threads.append_card_message(
    local_layout,
    { id = "loc-1", origin = "local" },
    { id = "loc-m-1", author = "claude", created = "c", updated = "c", body = "note" },
    { local_tags = { "local · unsent" }, rule_width = 8 }
)
assert(local_layout.lines[1] == "@claude · c · local · unsent", local_layout.lines[1])
assert(has_highlight(local_layout, 1, "AvaReviewThreadLocal"), vim.inspect(local_layout.highlights))
````

- [x] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: FAIL with `attempt to call field 'append_card_message' (a nil value)`.

- [x] **Step 3: Write the minimal implementation**

In `lua/ava-review/render/threads/popup_layout.lua`:

1. Replace `M.create_message_layout`'s doc comment and first line with:

```lua
--- Creates an empty `{ lines, highlights, message_ranges, extmarks,
--- card_lines, add }` layout buffer.
function M.create_message_layout()
    local layout = { lines = {}, highlights = {}, message_ranges = {}, extmarks = {}, card_lines = {} }
```

2. Replace the whole `M.append_formatted_message` function (doc comment included) with:

```lua
--- Records that lines `first_line` through the current last line of `layout`
--- show `message` from `thread`, for cursor-to-message lookups.
function M.add_message_range(layout, thread, message, first_line)
    layout.message_ranges[#layout.message_ranges + 1] = {
        first = first_line,
        last = #layout.lines,
        thread_id = thread.threadId or thread.id,
        message_id = message.id,
        message = message,
        thread = thread,
    }
end

--- Appends one formatted `message` from `thread` into `layout`.
function M.append_formatted_message(threads_mod, layout, thread, message, opts)
    local first_line = #layout.lines + 1
    if type(opts) == "table" and opts.box then
        append_boxed_message(threads_mod, layout, message, opts)
    else
        append_plain_message(threads_mod, layout, message)
    end
    M.add_message_range(layout, thread, message, first_line)
end
```

Create `lua/ava-review/render/threads/card_layout.lua`:

```lua
-- Pure comment card layout for the PR conversation buffer. Buffer lines stay
-- Markdown (a header line, blank spacer lines, and the comment body, reflowed
-- for replies) while the card chrome is described as extmark specs and
-- per-line card parts that the conversation view paints and its gutter draws.
local card_gutter = require("ava-review.render.threads.card_gutter")
local card_header = require("ava-review.render.threads.card_header")
local comment_text = require("ava-review.render.comment_text")
local one_line = require("ava-review.render.panel").one_line
local popup_layout = require("ava-review.render.threads.popup_layout")

local M = {}

local CARD_PRIORITY = 10
local INLINE_PRIORITY = 0
local RECOVER_NOTE = "concurrent edit on GitHub won; press e to recover your offline text"

local function add_extmark(layout, line_number, opts)
    layout.extmarks[#layout.extmarks + 1] = { line = line_number - 1, col = 0, opts = opts }
end

local function add_inline_chunks(layout, card, line_number, part, note_chunk)
    local chunks = {}
    if card.is_reply then
        chunks[#chunks + 1] = card_gutter.create_reply_indent_chunk(part)
    end
    if note_chunk then
        chunks[#chunks + 1] = note_chunk
    end
    if #chunks > 0 then
        add_extmark(layout, line_number, { virt_text = chunks, virt_text_pos = "inline", priority = INLINE_PRIORITY })
    end
end

local function add_card_line(layout, card, text, part, note_chunk)
    layout.add(text)
    local line_number = #layout.lines
    layout.card_lines[line_number] = { part = part, is_reply = card.is_reply }
    if part ~= "bottom" then
        add_extmark(layout, line_number, { line_hl_group = card.groups.card, priority = CARD_PRIORITY })
    end
    add_inline_chunks(layout, card, line_number, part, note_chunk)
    return line_number
end

local function append_header(layout, card, message)
    local header = card_header.create_card_header(message, { is_reply = card.is_reply, local_tags = card.local_tags })
    local line_number = add_card_line(layout, card, header.text, "top")
    for _, span in ipairs(header.spans) do
        layout.highlights[#layout.highlights + 1] = {
            line = line_number - 1,
            col_start = span.col_start,
            col_end = span.col_end,
            group = span.group,
        }
    end
    add_extmark(layout, line_number, { virt_text = { { card.rule, card.groups.gutter } }, virt_text_pos = "eol" })
end

local function append_notes(layout, card, message)
    if message.syncError then
        add_card_line(layout, card, "", "inner", { "error: " .. one_line(message.syncError), "AvaReviewError" })
    end
    if message.recoverableBody then
        add_card_line(layout, card, "", "inner", { RECOVER_NOTE, "AvaReviewThreadDraft" })
    end
end

local function create_body_lines(card, message)
    local body = comment_text.render_body(message.body)
    if body == "" then
        return {}
    end
    local body_lines = comment_text.close_unterminated_fence(vim.split(body, "\n", { plain = true }))
    if card.is_reply and card.text_width then
        return comment_text.reflow_markdown_lines(body_lines, card.text_width - card_gutter.REPLY_INDENT)
    end
    return body_lines
end

local function append_body(layout, card, message)
    local body_lines = create_body_lines(card, message)
    if #body_lines == 0 then
        return
    end
    add_card_line(layout, card, "", "inner")
    for _, body_line in ipairs(body_lines) do
        add_card_line(layout, card, body_line, "inner")
    end
end

local function append_closing_lines(threads_mod, layout, card, message)
    add_card_line(layout, card, "", "inner")
    local reaction_text = threads_mod.build_reactions_line(message.reactions)
    if reaction_text ~= "" then
        add_card_line(layout, card, "", "inner", { reaction_text, "AvaReviewReactionActive" })
    end
    local bottom_line = add_card_line(layout, card, "", "bottom")
    add_extmark(layout, bottom_line, { virt_text = { { card.rule, card.groups.rail } }, virt_text_pos = "overlay" })
end

--- Appends `message` from `thread` to `layout` as one comment card and records
--- its message range from the header line through the bottom edge.
--- `opts.is_reply` makes it a reply card (indented, body reflowed to
--- `opts.text_width` minus the reply indent), `opts.local_tags` adds header
--- tags, and `opts.rule_width` is how many cells the top and bottom rules run
--- before the window clips them.
function M.append_card(threads_mod, layout, thread, message, opts)
    local options = opts or {}
    local is_reply = options.is_reply == true
    local card = {
        is_reply = is_reply,
        local_tags = options.local_tags,
        text_width = tonumber(options.text_width),
        groups = card_gutter.pick_card_groups(is_reply),
        rule = string.rep("─", math.max(1, math.floor(tonumber(options.rule_width) or 80))),
    }
    local first_line = #layout.lines + 1
    append_header(layout, card, message)
    append_notes(layout, card, message)
    append_body(layout, card, message)
    append_closing_lines(threads_mod, layout, card, message)
    popup_layout.add_message_range(layout, thread, message, first_line)
end

return M
```

In `lua/ava-review/render/threads/init.lua`:

1. Replace the first two header comment lines and the requires with:

```lua
-- Pure: turns ThreadPreview lists into sign + EOL extmarks, expanded virtual
-- lines, reaction pills, popup buffer layouts, and conversation comment
-- cards. No windows or buffers here.
local card_layout = require("ava-review.render.threads.card_layout")
local extmarks = require("ava-review.render.threads.extmarks")
local popup_layout = require("ava-review.render.threads.popup_layout")
```

2. Directly after the `M.append_formatted_message` wrapper, add:

```lua
--- Appends `message` from `thread` to `layout` as one conversation comment card.
function M.append_card_message(layout, thread, message, opts)
    return card_layout.append_card(M, layout, thread, message, opts)
end
```

- [x] **Step 4: Run the tests to verify they pass**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: PASS, prints `comment_cards_spec: ok`.

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/threads_render_spec.lua && XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: PASS (popup ranges and the still-present box path are unchanged).

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/render/threads/card_layout.lua lua/ava-review/render/threads/popup_layout.lua lua/ava-review/render/threads/init.lua tests/lua/comment_cards_spec.lua
git commit -m "feat(render): build conversation comment cards as Markdown lines and extmark specs"
```

---

### Task 7: Conversation gutter runtime and window options

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Create: `lua/ava-review/views/conversation/gutter.lua`
- Test: `tests/lua/conversation_gutter_spec.lua` (create)

**Interfaces:**
- Consumes: `card_gutter.build_gutter_text`, `card_gutter.GUTTER_WIDTH`.
- Produces: `gutter.STATUSCOLUMN` (the `statuscolumn` expression), `gutter.attach(buf, card_lines)`, `gutter.detach(buf)`, `gutter.render() -> string` (reads `g:statusline_winid`, `v:lnum`, `v:virtnum`), `gutter.measure_text_width(buf) -> integer?`, `gutter.apply_window_options(win)`.

- [x] **Step 1: Write the failing test**

Create `tests/lua/conversation_gutter_spec.lua`:

```lua
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

require("ava-review.highlights").define_highlights()
local gutter = require("ava-review.views.conversation.gutter")

-- Global window values a file buffer gets; the card options must not leak into them.
vim.o.number = true
vim.o.signcolumn = "yes"

local function evaluate_gutter(win, line_number)
    return vim.api.nvim_eval_statusline(gutter.STATUSCOLUMN, {
        winid = win,
        use_statuscol_lnum = line_number,
        highlights = true,
    })
end

local function has_group(evaluated, group)
    for _, item in ipairs(evaluated.highlights or {}) do
        if item.group == group then
            return true
        end
    end
    return false
end

vim.cmd("vsplit")
local win = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_width(win, 40)
local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "Conversation (2 comments)", "@alice · c", "", "root body", "", "", "↳ @bob · c", "", "reply body", "", "",
})
vim.api.nvim_win_set_buf(win, buf)
gutter.apply_window_options(win)
gutter.attach(buf, {
    [2] = { part = "top", is_reply = false },
    [3] = { part = "inner", is_reply = false },
    [4] = { part = "inner", is_reply = false },
    [5] = { part = "inner", is_reply = false },
    [6] = { part = "bottom", is_reply = false },
    [7] = { part = "top", is_reply = true },
    [8] = { part = "inner", is_reply = true },
    [9] = { part = "inner", is_reply = true },
    [10] = { part = "inner", is_reply = true },
    [11] = { part = "bottom", is_reply = true },
})

-- Window options: soft wrap, no numbers or signs, the card gutter.
assert(vim.wo[win].statuscolumn == gutter.STATUSCOLUMN, vim.wo[win].statuscolumn)
assert(vim.wo[win].wrap and vim.wo[win].linebreak and vim.wo[win].breakindent, "soft wrap at word boundaries")
assert(vim.wo[win].showbreak == "NONE", "no showbreak mark after the rail: " .. vim.wo[win].showbreak)
assert(not vim.wo[win].number and not vim.wo[win].relativenumber, "no line numbers beside the cards")
assert(vim.wo[win].signcolumn == "no" and vim.wo[win].foldcolumn == "0", "the gutter is exactly five cells")
assert(not vim.wo[win].scrollbind and not vim.wo[win].cursorbind, "not bound to a diff split")

-- The text width is the window width minus the gutter, nil without a window.
assert(gutter.measure_text_width(buf) == 35, tostring(gutter.measure_text_width(buf)))
assert(gutter.measure_text_width(vim.api.nvim_create_buf(false, true)) == nil, "a hidden buffer has no text width")

-- One gutter string per buffer line, five cells wide.
local expected_rows = {
    [1] = "     ",
    [2] = "╭─── ",
    [4] = "│    ",
    [6] = "╰────",
    [7] = "  ╭──",
    [9] = "  │  ",
    [11] = "  ╰──",
}
for line_number, expected in pairs(expected_rows) do
    local evaluated = evaluate_gutter(win, line_number)
    assert(evaluated.str == expected, line_number .. ": [" .. evaluated.str .. "]")
    assert(evaluated.width == 5, line_number .. ": width " .. evaluated.width)
end
assert(has_group(evaluate_gutter(win, 2), "AvaReviewCommentGutter"), "root rail draws on the card background")
assert(has_group(evaluate_gutter(win, 9), "AvaReviewCommentReplyGutter"), "reply rail uses the reply gutter group")
assert(has_group(evaluate_gutter(win, 11), "AvaReviewCommentReplyRail"), "reply bottom edge uses the reply rail group")

-- Cursor marker: a heavy rail on the cursor line, only while 'cursorline' is set.
vim.api.nvim_win_set_cursor(win, { 4, 0 })
assert(evaluate_gutter(win, 4).str == "│    ", "no marker without cursorline")
vim.api.nvim_set_option_value("cursorline", true, { win = win, scope = "local" })
assert(evaluate_gutter(win, 4).str == "┃    ", evaluate_gutter(win, 4).str)
vim.api.nvim_win_set_cursor(win, { 7, 0 })
assert(evaluate_gutter(win, 7).str == "  ┎──", evaluate_gutter(win, 7).str)
assert(evaluate_gutter(win, 4).str == "│    ", "the marker follows the cursor")
vim.api.nvim_set_option_value("cursorline", false, { win = win, scope = "local" })

-- A gone window or a detached buffer draws a blank gutter.
vim.g.statusline_winid = 999999
assert(gutter.render() == "%#Normal#     ", gutter.render())
gutter.detach(buf)
assert(evaluate_gutter(win, 2).str == "     ", "a detached buffer draws blank gutters")

-- Options stay with the conversation buffer: another buffer in the window keeps its own.
local file_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(win, file_buf)
assert(vim.wo[win].statuscolumn == "", "no card gutter on other buffers: " .. vim.wo[win].statuscolumn)
assert(vim.wo[win].number and vim.wo[win].signcolumn == "yes", "other buffers keep their numbers and signs")
assert(vim.wo[win].showbreak == "" and not vim.wo[win].linebreak, "other buffers keep their wrap options")
vim.api.nvim_win_set_buf(win, buf)
assert(vim.wo[win].statuscolumn == gutter.STATUSCOLUMN, "the card gutter returns with the conversation buffer")

print("conversation_gutter_spec: ok")
```

- [x] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: FAIL with `module 'jpr.views.conversation.gutter' not found`.

- [x] **Step 3: Write the minimal implementation**

Create `lua/ava-review/views/conversation/gutter.lua`:

```lua
-- The PR conversation buffer's card gutter: a window-local 'statuscolumn'
-- that draws each comment card's rail from the painted layout's card lines,
-- the text width reply reflow uses, and the window options the card view
-- needs, local to the conversation buffer so files and diffs shown later in
-- the same window keep their own.
local card_gutter = require("ava-review.render.threads.card_gutter")

local M = {}

--- The 'statuscolumn' expression the conversation window evaluates per screen row.
M.STATUSCOLUMN = "%!v:lua.require'ava-review.views.conversation.gutter'.render()"

local WINDOW_OPTIONS = {
    wrap = true,
    linebreak = true,
    breakindent = true,
    showbreak = "NONE",
    number = false,
    relativenumber = false,
    signcolumn = "no",
    foldcolumn = "0",
    statuscolumn = M.STATUSCOLUMN,
    scrollbind = false,
    cursorbind = false,
}

local card_lines_by_buf = {}

--- Remembers `card_lines` (1-based line number to `{ part, is_reply }`) for `buf`.
function M.attach(buf, card_lines)
    card_lines_by_buf[buf] = card_lines
end

--- Forgets `buf`'s card lines once the buffer is wiped.
function M.detach(buf)
    card_lines_by_buf[buf] = nil
end

local function is_cursor_line(win, line_number)
    return vim.wo[win].cursorline and vim.api.nvim_win_get_cursor(win)[1] == line_number
end

--- Evaluates the gutter for the screen row being drawn (`v:lnum`, `v:virtnum`)
--- in `g:statusline_winid`, or a blank gutter when that window is gone.
function M.render()
    local win = vim.g.statusline_winid
    if type(win) ~= "number" or not vim.api.nvim_win_is_valid(win) then
        return card_gutter.build_gutter_text(nil)
    end
    local card_lines = card_lines_by_buf[vim.api.nvim_win_get_buf(win)] or {}
    local line_number = vim.v.lnum
    return card_gutter.build_gutter_text(card_lines[line_number], {
        virtnum = vim.v.virtnum,
        is_cursor_line = is_cursor_line(win, line_number),
    })
end

--- The text width (window width minus the gutter) of a window showing `buf`,
--- or nil when no window shows it.
function M.measure_text_width(buf)
    local win = vim.fn.win_findbuf(buf)[1]
    if win == nil then
        return nil
    end
    return vim.api.nvim_win_get_width(win) - card_gutter.GUTTER_WIDTH
end

--- Sets the card view's options on `win` with `scope = "local"`, which Neovim
--- keeps per buffer in a window, so call it after the conversation buffer is
--- shown in `win`.
function M.apply_window_options(win)
    for name, value in pairs(WINDOW_OPTIONS) do
        vim.api.nvim_set_option_value(name, value, { win = win, scope = "local" })
    end
end

return M
```

- [x] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: PASS, prints `conversation_gutter_spec: ok`.

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/views/conversation/gutter.lua tests/lua/conversation_gutter_spec.lua
git commit -m "feat(conversation): add the comment card statuscolumn gutter"
```

---

### Task 8: Draw the conversation as cards

help-me-pick: implement L2 (hours=2 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/views/conversation/layout.lua`
- Modify: `lua/ava-review/views/conversation/init.lua`
- Modify: `lua/ava-review/views/conversation/gutter.lua` (`measure_text_width` prefers the current window when it shows the buffer, a review follow-up to Task 7)
- Modify: `tests/lua/support/helpers.lua`
- Modify: `tests/lua/conversation_gutter_spec.lua`
- Modify: `tests/lua/conversation_view_spec/render_and_compose.lua`
- Modify: `tests/lua/conversation_view_spec/actions.lua`

**Interfaces:**
- Consumes: `threads.append_card_message`, `threads.create_local_tags_from_thread`, `comment_text.close_unterminated_fence`, `gutter.attach`, `gutter.detach`, `gutter.apply_window_options`, `gutter.measure_text_width`.
- Produces: `layout_mod.create_layout_from_threads(session, threads, widths)` with `widths = { rule_width, text_width }` (the third argument was the box width); the layout records `layout.text_width`.
- Produces: `layout_mod.paint_buffer(buf, layout, previous_layout?)` also paints `layout.extmarks`, attaches `layout.card_lines` to the gutter, and keeps each window's cursor on its message from `previous_layout`.
- Produces: the conversation state caches `state.threads` and redraws from it on `WinResized` when the measured text width changed.
- Produces: `helpers.collect_virt_text(buf) -> string` (every extmark's virtual text, one mark per line).

- [x] **Step 1: Write the failing tests**

1. Append to `tests/lua/support/helpers.lua`, directly above `return M`:

```lua
--- Joins the virtual text of every extmark in `buf`, one mark per line.
function M.collect_virt_text(buf)
    local texts = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
        local parts = {}
        for _, chunk in ipairs((mark[4] and mark[4].virt_text) or {}) do
            parts[#parts + 1] = chunk[1]
        end
        if #parts > 0 then
            texts[#texts + 1] = table.concat(parts)
        end
    end
    return table.concat(texts, "\n")
end
```

2. In `tests/lua/conversation_gutter_spec.lua`, insert directly above the final `print("conversation_gutter_spec: ok")`:

```lua
-- Painted conversations in a 40-column window: cards, indented replies, and edges.
local layout_mod = require("ava-review.views.conversation.layout")
local window_width = 40
local session_stub = {
    mode = "pr",
    number = 7,
    view = { pr = { number = 7, title = "Cards", body = "" }, files = {}, viewedCount = 0 },
}

local function create_message(id, author, body)
    return { id = id, author = author, created = "2026-11-20T00:00:00Z", updated = "2026-11-20T00:00:00Z", body = body, reactions = {} }
end

local function paint_and_read_rows(messages)
    local card_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(win, card_buf)
    vim.api.nvim_win_set_width(win, window_width)
    gutter.apply_window_options(win)
    local thread = { id = "T", origin = "github", anchor = { kind = "pr", side = "RIGHT" }, state = "open", messages = messages }
    local card_layout = layout_mod.create_layout_from_threads(session_stub, { thread }, {
        rule_width = 200,
        text_width = gutter.measure_text_width(card_buf),
    })
    layout_mod.paint_buffer(card_buf, card_layout)
    vim.fn.winrestview({ lnum = card_layout.conversation_start_line, topline = card_layout.conversation_start_line })
    vim.cmd("redraw")
    local top_row, left_col = unpack(vim.fn.win_screenpos(win))
    local rows = {}
    for row = 1, vim.api.nvim_win_get_height(win) do
        local cells = {}
        for column = left_col, left_col + window_width - 1 do
            cells[#cells + 1] = vim.fn.screenstring(top_row + row - 1, column)
        end
        rows[row] = table.concat(cells)
    end
    return rows
end

local function find_screen_row(rows, prefix)
    for index, row_text in ipairs(rows) do
        if vim.startswith(row_text, prefix) then
            return index
        end
    end
    return nil
end

local rows = paint_and_read_rows({
    create_message("M_ROOT", "alice", "Root body words that keep going until they wrap onto another screen row."),
    create_message("M_REPLY", "bob", "Reply body words that keep going until they wrap onto another screen row."),
})
local screen_text = table.concat(rows, "\n")
local root_header_row = find_screen_row(rows, "╭─── @alice · 2026-11-20T00:00:00Z")
assert(root_header_row and vim.endswith(rows[root_header_row], "─"), "root header with its top rule:\n" .. screen_text)
local root_body_row = find_screen_row(rows, "│    Root body")
assert(root_body_row, "root body beside its rail:\n" .. screen_text)
assert(rows[root_body_row + 1]:match("^│    %S") and not rows[root_body_row + 1]:find("Root", 1, true), "wrapped root row keeps its rail:\n" .. screen_text)
assert(find_screen_row(rows, "  ╭─── ↳ @bob · 2026-11-20T00:00:00Z"), "reply header shifted right by the reply indent:\n" .. screen_text)
local reply_body_row = find_screen_row(rows, "  │    Reply body")
assert(reply_body_row, "reply text indented beside its rail:\n" .. screen_text)
assert(
    rows[reply_body_row + 1]:match("^  │    %S") and rows[reply_body_row + 2]:match("^  │    %S"),
    "every reflowed reply row is indented:\n" .. screen_text
)
assert(find_screen_row(rows, "╰" .. string.rep("─", window_width - 1)), "root bottom edge reaches the window edge:\n" .. screen_text)
assert(find_screen_row(rows, "  ╰" .. string.rep("─", window_width - 3)), "reply bottom edge starts at the reply indent:\n" .. screen_text)
assert(not screen_text:find("|", 1, true) and not screen_text:find("____", 1, true), "no ASCII box characters:\n" .. screen_text)

-- Known limitation: a reply line that cannot be reflowed (one long token)
-- soft-wraps, and its wrapped row starts at the root text column.
local long_token = "https://example.com/" .. string.rep("segment/", 6)
rows = paint_and_read_rows({
    create_message("M_ROOT2", "alice", "Root."),
    create_message("M_REPLY2", "carol", "see " .. long_token .. " ok"),
})
screen_text = table.concat(rows, "\n")
local token_row = find_screen_row(rows, "  │    see https://example.com/")
assert(token_row, "unbreakable reply line starts indented:\n" .. screen_text)
assert(rows[token_row + 1]:match("^  │  %S"), "its wrapped row starts at the root text column:\n" .. screen_text)
```

3. In `tests/lua/conversation_view_spec/render_and_compose.lua`, replace this block:

```lua
assert(conversation_text:find("|", 1, true) ~= nil, "conversation comments are boxed: " .. conversation_text)
assert(conversation_text:find("_", 1, true) ~= nil, "comment boxes use underscore rules: " .. conversation_text)
local comment_box_line = nil
for _, line in ipairs(conversation_lines) do
    if line:find("Overall looks clean!", 1, true) then
        comment_box_line = line
    end
end
assert(comment_box_line ~= nil and comment_box_line:find("|", 1, true) ~= nil, "comment body sits inside a box: " .. tostring(comment_box_line))
```

with:

```lua
assert(conversation_text:find("____", 1, true) == nil, "no ASCII box rules in the Markdown buffer: " .. conversation_text)
local comment_line_number = helpers.find_line_number(conversation_lines, "Overall looks clean!")
assert(conversation_lines[comment_line_number] == "Overall looks clean!", "comment body is plain Markdown: " .. tostring(conversation_lines[comment_line_number]))
assert(helpers.find_line_number(conversation_lines, "@alice · 2026-11-20T00:00:00Z") ~= nil, "card header line rendered: " .. conversation_text)
assert(vim.wo[win].statuscolumn == require("ava-review.views.conversation.gutter").STATUSCOLUMN, "conversation draws card rails in its statuscolumn")
```

4. In the same file, directly after the line `assert(vim.api.nvim_win_get_buf(main_window.find(review)) == conversation_buf, "reuses ava-review://conversation/7")`, insert:

```lua

-- 2c. Card window options stay local to the conversation buffer in the shared main window.
local conversation_gutter = require("ava-review.views.conversation.gutter")
local card_win = main_window.find(review)
assert(vim.wo[card_win].statuscolumn == conversation_gutter.STATUSCOLUMN, "conversation sets its card gutter")
main_window.edit(review, card_win, "README.md", 1)
assert(vim.wait(3000, function()
    return find_tab_win_by_buf_name(review.tab, "ava-review://base/7/README.md") ~= nil
end), "README.md reopens with its split diff")
assert(vim.wo[card_win].statuscolumn == "", "README.md does not inherit the card gutter: " .. vim.wo[card_win].statuscolumn)
assert(vim.wo[card_win].showbreak ~= "NONE" and not vim.wo[card_win].linebreak, "README.md does not inherit card wrapping")
session.conversation_current()
assert(vim.wo[main_window.find(review)].statuscolumn == conversation_gutter.STATUSCOLUMN, "reopening the conversation restores its gutter")
```

5. In `tests/lua/conversation_view_spec/actions.lua`, give `T_PR_1` a long reply. Replace:

```lua
                reactions = {
                    { content = "THUMBS_UP", count = 2, viewerHasReacted = true },
                },
            },
        },
    },
    {
        id = "T_PR_2",
```

with:

```lua
                reactions = {
                    { content = "THUMBS_UP", count = 2, viewerHasReacted = true },
                },
            },
            {
                id = "M_PR_REPLY",
                author = "bob",
                body = "Agreed, and one more thought that runs long on purpose so the conversation has to reflow this reply into several shorter lines at any normal window width, and again when the window narrows.",
                created = "2026-11-20T00:30:00Z",
                updated = "2026-11-20T00:30:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    },
    {
        id = "T_PR_2",
```

6. In the same file, replace:

```lua
local rendered_lines = vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false)
local rendered_text = table.concat(rendered_lines, "\n")
assert(rendered_text:find("should not appear in conversation", 1, true) == nil, rendered_text)
assert(rendered_text:find(render_threads.REACTION_EMOJI.THUMBS_UP .. " 2*", 1, true) ~= nil, "reactions rendered: " .. rendered_text)
assert(rendered_text:find("[failed]", 1, true) ~= nil, "failed badge rendered: " .. rendered_text)
assert(rendered_text:find("rate limited", 1, true) ~= nil, "syncError rendered: " .. rendered_text)
assert(rendered_text:find("[local · unsent]", 1, true) ~= nil, "local badge rendered: " .. rendered_text)
```

with:

```lua
local rendered_lines = vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false)
local rendered_text = table.concat(rendered_lines, "\n")
local rendered_virt_text = helpers.collect_virt_text(conversation_buf)
assert(rendered_text:find("should not appear in conversation", 1, true) == nil, rendered_text)
assert(rendered_virt_text:find(render_threads.REACTION_EMOJI.THUMBS_UP .. " 2*", 1, true) ~= nil, "reactions rendered: " .. rendered_virt_text)
assert(rendered_text:find("@pablo · 2026-11-20T01:00:00Z · failed", 1, true) ~= nil, "failed tag rendered: " .. rendered_text)
assert(rendered_virt_text:find("error: rate limited", 1, true) ~= nil, "syncError rendered: " .. rendered_virt_text)
assert(rendered_virt_text:find("press e to recover your offline text", 1, true) ~= nil, "recoverable note rendered: " .. rendered_virt_text)
assert(rendered_text:find("@claude · 2026-11-20T02:00:00Z · local · unsent", 1, true) ~= nil, "local tags rendered: " .. rendered_text)
assert(rendered_text:find("[local", 1, true) == nil and rendered_text:find("[failed]", 1, true) == nil, "no bracket badges: " .. rendered_text)
```

7. In the same file, replace `local badge_line = helpers.find_line_number(rendered_lines, "[local · unsent]")` with `local badge_line = helpers.find_line_number(rendered_lines, "· local · unsent")`, and replace `return text:find("[promoted]", 1, true) ~= nil` with `return text:find("· promoted", 1, true) ~= nil`.

8. In the same file, insert directly above the line `-- Stale threads request_id guard.`:

```lua
-- Reply text is reflowed to the window width, a resize reflows it again, and
-- the cursor stays on its message across the relayout.
local function find_reply_range()
    for _, entry in ipairs(review.conversation.layout.message_ranges) do
        if entry.message_id == "M_PR_REPLY" then
            return entry
        end
    end
    return nil
end
local narrow_width = review.conversation.layout.text_width
assert(narrow_width == vim.api.nvim_win_get_width(conversation_win) - 5, "the layout records the window text width: " .. tostring(narrow_width))
local narrow_range = find_reply_range()
for _, line in ipairs(vim.api.nvim_buf_get_lines(conversation_buf, narrow_range.first, narrow_range.last, false)) do
    assert(not line:match("^%s"), "reply body lines carry no leading spaces: [" .. line .. "]")
    assert(vim.fn.strdisplaywidth(line) <= narrow_width - 2, "reply body lines fit beside the reply indent: " .. line)
end
local own_line = helpers.find_line_number(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "Offline follow-up")
vim.api.nvim_win_set_cursor(conversation_win, { own_line, 0 })
vim.api.nvim_win_set_width(conversation_win, narrow_width + 5 + 10)
local wide_width = vim.api.nvim_win_get_width(conversation_win) - 5
assert(wide_width > narrow_width, "the conversation window widened")
vim.api.nvim_exec_autocmds("WinResized", {})
assert(review.conversation.layout.text_width == wide_width, "WinResized reflows at the new width")
local wide_range = find_reply_range()
assert(wide_range.last - wide_range.first < narrow_range.last - narrow_range.first, "a wider window gives the reply fewer lines")
local cursor_line = vim.api.nvim_win_get_cursor(conversation_win)[1]
assert(
    vim.api.nvim_buf_get_lines(conversation_buf, cursor_line - 1, cursor_line, false)[1] == "Offline follow-up",
    "the cursor stays on its message across the relayout"
)
vim.api.nvim_win_set_width(conversation_win, narrow_width + 5)
vim.api.nvim_exec_autocmds("WinResized", {})
assert(review.conversation.layout.text_width == narrow_width, "narrowing reflows back")

```

9. Review follow-ups folded into `tests/lua/conversation_gutter_spec.lua`: an `:edit` then `:buffer` switch in the card window keeps the card options local; `gutter.measure_text_width` follows the current window when two windows of different widths show the buffer; and `paint_and_read_rows` asserts `vim.fn.getwininfo(win)[1].textoff == 5` before reading the screen (the root body's wrapped row and the unbreakable reply's wrapped row are both read).

- [x] **Step 2: Run the tests to verify they fail**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: FAIL with `root header with its top rule:` followed by boxed `|` rows (the layout still draws ASCII boxes).

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua`
Expected: FAIL with `no ASCII box rules in the Markdown buffer`.

- [x] **Step 3: Write the minimal implementation**

In `lua/ava-review/views/conversation/layout.lua`:

1. Replace the header comment and the `render` require (lines 1 to 3) with:

```lua
-- Pure layout builder and buffer painter for the unified Diff summary and PR
-- conversation buffer. Comments are cards: Markdown lines, extmark chrome,
-- and a per-line card map that the conversation gutter draws.
local comment_text = require("ava-review.render.comment_text")
local gutter = require("ava-review.views.conversation.gutter")
local render = require("ava-review.render.threads")
```

2. Delete the whole `highlight_local_badge` function and replace the whole `append_thread` function with:

```lua
local function append_thread(layout, thread, widths)
    local local_tags = render.create_local_tags_from_thread(thread)
    for index, message in ipairs(thread.messages or {}) do
        render.append_card_message(layout, thread, message, {
            is_reply = index > 1,
            local_tags = index == 1 and local_tags or nil,
            rule_width = widths.rule_width,
            text_width = widths.text_width,
        })
    end
    layout.add("")
end
```

3. Replace the whole `append_pr_body_lines` function with:

```lua
local function append_pr_body_lines(layout, body)
    local normalized = tostring(body or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    if vim.trim(normalized) == "" then
        layout.add("  (no PR description)", "AvaReviewMuted")
        return
    end
    local body_lines = comment_text.close_unterminated_fence(vim.split(normalized, "\n", { plain = true }))
    for _, body_line in ipairs(body_lines) do
        layout.add(body_line)
    end
end
```

4. In `M.create_layout_from_threads`, replace its doc comment and first three lines:

```lua
--- Builds the lines, highlights, and message ranges for `session`'s PR conversation.
function M.create_layout_from_threads(session, threads, width)
    local pr_threads = filter_pr_threads(threads)
    local layout = render.create_message_layout()
```

with:

```lua
--- Builds the lines, highlights, card chrome, and message ranges for
--- `session`'s PR conversation. `widths.rule_width` is how many cells each
--- card's rules run before the window clips them, and `widths.text_width`
--- (the window width minus the gutter, nil when hidden) is what reply text is
--- reflowed to; the layout records it as `text_width`.
function M.create_layout_from_threads(session, threads, widths)
    local card_widths = widths or {}
    local pr_threads = filter_pr_threads(threads)
    local layout = render.create_message_layout()
    layout.text_width = card_widths.text_width
```

and inside it replace `append_thread(layout, thread, width)` with `append_thread(layout, thread, card_widths)`.

5. Replace the whole `M.paint_buffer` function (doc comment included) with:

```lua
local function apply_extmarks(buf, layout)
    for _, highlight in ipairs(layout.highlights) do
        vim.api.nvim_buf_set_extmark(buf, namespace, highlight.line, highlight.col_start, {
            end_col = highlight.col_end,
            hl_group = highlight.group,
            strict = false,
        })
    end
    for _, spec in ipairs(layout.extmarks or {}) do
        vim.api.nvim_buf_set_extmark(buf, namespace, spec.line, spec.col, vim.tbl_extend("force", { strict = false }, spec.opts))
    end
end

local function find_cursor_anchor(layout, line_number)
    for _, entry in ipairs((layout and layout.message_ranges) or {}) do
        if line_number >= entry.first and line_number <= entry.last then
            return { message_id = entry.message_id, offset = line_number - entry.first }
        end
    end
    return nil
end

local function find_anchored_line(layout, anchor, fallback_line)
    for _, entry in ipairs(anchor and layout.message_ranges or {}) do
        if entry.message_id == anchor.message_id then
            return math.min(entry.first + anchor.offset, entry.last)
        end
    end
    return math.max(1, math.min(fallback_line, #layout.lines))
end

--- Paints `layout` (lines, highlights, and card extmarks) into `buf`, hands its
--- card lines to the conversation gutter, and keeps each window's cursor on the
--- message it was on in `previous_layout` (same offset, clamped), or on the same
--- line number, clamped, when the cursor was outside every message.
function M.paint_buffer(buf, layout, previous_layout)
    local saved_cursors = {}
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        local cursor = vim.api.nvim_win_get_cursor(win)
        saved_cursors[win] = { cursor = cursor, anchor = find_cursor_anchor(previous_layout, cursor[1]) }
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, layout.lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    apply_extmarks(buf, layout)
    gutter.attach(buf, layout.card_lines or {})
    for win, saved in pairs(saved_cursors) do
        local line_number = find_anchored_line(layout, saved.anchor, saved.cursor[1])
        pcall(vim.api.nvim_win_set_cursor, win, { line_number, saved.cursor[2] })
    end
end
```

In `lua/ava-review/views/conversation/init.lua`:

1. Directly after `local actions = require("ava-review.views.conversation.actions")`, add:

```lua
local gutter = require("ava-review.views.conversation.gutter")
```

2. Directly above `local function get_or_create_state(session)`, add:

```lua
local function draw_threads(session, state, threads)
    local previous_layout = state.layout
    local layout = layout_mod.create_layout_from_threads(session, threads, {
        rule_width = vim.o.columns,
        text_width = gutter.measure_text_width(state.buf),
    })
    state.threads = threads
    state.layout = layout
    layout_mod.paint_buffer(state.buf, layout, previous_layout)
end

--- Redraws the cached threads when the conversation window's text width no
--- longer matches the painted layout (a resize, or a cached read-only view).
local function redraw_for_width(session, state)
    if session.closing or session.conversation ~= state or state.threads == nil then
        return
    end
    if not vim.api.nvim_buf_is_valid(state.buf) then
        return
    end
    local text_width = gutter.measure_text_width(state.buf)
    if text_width == nil or (state.layout ~= nil and state.layout.text_width == text_width) then
        return
    end
    draw_threads(session, state, state.threads)
end

local function watch_window_width(session, state)
    local group = vim.api.nvim_create_augroup("ava-review-conversation-width-" .. state.buf, { clear = true })
    vim.api.nvim_create_autocmd("WinResized", {
        group = group,
        callback = function()
            redraw_for_width(session, state)
        end,
    })
    return group
end
```

3. In `get_or_create_state`, replace:

```lua
    local state = { buf = buf, request_id = 0 }
    session.conversation = state
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = buf,
        once = true,
        callback = function()
            if session.conversation == state then
                session.conversation = nil
            end
        end,
    })
```

with:

```lua
    local state = { buf = buf, request_id = 0 }
    session.conversation = state
    local width_group = watch_window_width(session, state)
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = buf,
        once = true,
        callback = function()
            gutter.detach(buf)
            pcall(vim.api.nvim_del_augroup_by_id, width_group)
            if session.conversation == state then
                session.conversation = nil
            end
        end,
    })
```

4. In `fetch_and_draw`, replace:

```lua
        local width = 80
        for _, win in ipairs(vim.fn.win_findbuf(buf)) do
            if vim.api.nvim_win_is_valid(win) then
                width = vim.api.nvim_win_get_width(win)
                break
            end
        end
        local layout = layout_mod.create_layout_from_threads(session, (result and result.threads) or {}, width)
        state.layout = layout
        layout_mod.paint_buffer(buf, layout)
        if state.pending_target then
            local target = state.pending_target
            state.pending_target = nil
            scroll_to_target(buf, layout, target)
        end
```

with:

```lua
        draw_threads(session, state, (result and result.threads) or {})
        if state.pending_target then
            local target = state.pending_target
            state.pending_target = nil
            scroll_to_target(buf, state.layout, target)
        end
```

5. In `M.show`, replace:

```lua
    vim.api.nvim_set_option_value("wrap", true, { win = main_win, scope = "local" })
    vim.api.nvim_set_option_value("scrollbind", false, { win = main_win, scope = "local" })
    vim.api.nvim_set_option_value("cursorbind", false, { win = main_win, scope = "local" })
```

with:

```lua
    gutter.apply_window_options(main_win)
```

and replace:

```lua
    else
        state.pending_target = nil
    end
```

with:

```lua
    else
        state.pending_target = nil
        redraw_for_width(session, state)
    end
```

- [x] **Step 4: Run the tests to verify they pass**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: PASS, prints `conversation_gutter_spec: ok`.

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua`
Expected: PASS, prints `conversation_view_spec: ok`.

Run: `./scripts/test-lua.sh`
Expected: PASS (no `FAILED:` lines; `session_lifecycle_spec` and `panel_view_spec` still find their conversation ranges).

- [x] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/ava-review/views/conversation/gutter.lua lua/ava-review/views/conversation/layout.lua lua/ava-review/views/conversation/init.lua tests/lua/support/helpers.lua tests/lua/conversation_gutter_spec.lua tests/lua/conversation_view_spec/render_and_compose.lua tests/lua/conversation_view_spec/actions.lua
git commit -m "feat(conversation): draw PR comments as extmark cards with indented, reflowed replies"
```

---

### Task 9: Remove the ASCII box path

help-me-pick: implement L1 (hours=0.25 cause=known material=familiar stakes=none verified=yes)

This is a removal of now-unused code, so no new failing test is written (a test that a deleted function is absent would be tautological). The grep in Step 3 is the check.

**Files:**
- Modify: `lua/ava-review/render/comment_text.lua`
- Modify: `lua/ava-review/render/threads/popup_layout.lua`
- Modify: `lua/ava-review/render/threads/init.lua`
- Modify: `tests/lua/comment_text_spec.lua`

**Interfaces:**
- Removes: `comment_text.build_box_lines`, the `box`, `width`, `indent`, and `local_badge` options of `append_formatted_message`.
- Changes: `threads.append_formatted_message(layout, thread, message)` (no `opts`).

- [x] **Step 1: Delete the box test**

In `tests/lua/comment_text_spec.lua`, delete the block that starts with `local layout = threads.create_message_layout()` and ends with `assert(layout.message_ranges[2].first > layout.message_ranges[1].last, vim.inspect(layout.message_ranges))` (the two boxed `append_formatted_message` calls with `box = true` and every assertion on `boxed`, `saw_reply`, and `layout.message_ranges`). Keep the `plain` block that follows it.

- [x] **Step 2: Delete the box code**

In `lua/ava-review/render/comment_text.lua`:

1. Replace the first three lines (header comment and the `wrap_text` require) with:

```lua
-- Pure rendering of GitHub comment bodies: HTML and Markdown images become
-- readable text, a body's unclosed code fence can be closed so it never
-- swallows the Markdown after it, and long lines can be reflowed into soft
-- line breaks.
```

2. Delete the `pad_display` and `append_segment_rows` local functions and the whole `M.build_box_lines` function with its doc comment.

In `lua/ava-review/render/threads/popup_layout.lua`:

1. Replace the two header comment lines with:

```lua
-- Pure plain message layouts for thread popups, plus the shared message
-- layout buffer and the message ranges both popups and conversation cards use.
```

2. Replace the whole `build_author_line` function with:

```lua
local function build_author_line(message)
    local badge = SYNC_BADGE[message.sync] and (" " .. SYNC_BADGE[message.sync]) or ""
    local edited_tag = (message.updated and message.updated ~= message.created) and " (edited)" or ""
    return ("@%s · %s%s%s"):format(one_line(message.author or ""), one_line(message.created or ""), edited_tag, badge)
end
```

3. Delete the `message_segments` and `append_boxed_message` local functions.

4. Replace the whole `M.append_formatted_message` function with:

```lua
--- Appends one formatted `message` from `thread` into `layout` as plain popup lines.
function M.append_formatted_message(threads_mod, layout, thread, message)
    local first_line = #layout.lines + 1
    append_plain_message(threads_mod, layout, message)
    M.add_message_range(layout, thread, message, first_line)
end
```

In `lua/ava-review/render/threads/init.lua`, replace the `M.append_formatted_message` wrapper with:

```lua
--- Appends one formatted `message` from `thread` into `layout` as plain popup lines.
function M.append_formatted_message(layout, thread, message)
    return popup_layout.append_formatted_message(M, layout, thread, message)
end
```

- [x] **Step 3: Verify nothing references the box path**

Run: `grep -rn -e build_box_lines -e append_boxed_message -e message_segments -e "box = true" -e "opts.box" -e append_segment_rows -e pad_display lua tests`
Expected: no output.

- [x] **Step 4: Run the specs and `just check`**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: PASS, prints `comment_text_spec: ok`.

Run: `just check`
Expected: PASS.

- [x] **Step 5: Commit**

```bash
git add lua/ava-review/render/comment_text.lua lua/ava-review/render/threads/popup_layout.lua lua/ava-review/render/threads/init.lua tests/lua/comment_text_spec.lua
git commit -m "refactor(render): remove ASCII comment boxes"
```

---

### Task 10: Documentation

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `docs/architecture.md`
- Modify: `docs/decisions.md`
- Modify: `README.md`

- [x] **Step 1: Update `docs/architecture.md`**

1. In the `ava-review.highlights` row, replace `while locking OKLab hue |` with:

```markdown
while locking OKLab hue. It also defines the conversation card groups (`AvaReviewCommentCard` -> `NormalFloat`, `AvaReviewCommentReplyCard` -> `AvaReviewCommentCard`, `AvaReviewCommentRail` -> `DiagnosticInfo`, `AvaReviewCommentReplyRail` -> `DiagnosticOk`) and derives the `statuscolumn` groups `AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter` (rail foreground on card background) on every `define_highlights` |
```

2. In the `ava-review.render.comment_text` row, replace `` `build_box_lines` draws those rows inside an ASCII box (`_`, `|`) |`` with:

```markdown
`close_unterminated_fence` closes a body's last unclosed code fence so one comment (or the PR description) cannot swallow the Markdown after it, and `reflow_markdown_lines` splits long paragraph and list item lines at spaces into soft line breaks (never before a block-start word, inside a code span, or after a lone list marker; tables, code, headings, quotes, HTML, and indented lines stay whole) |
```

3. In the `ava-review.render.threads` row, replace ``reaction pills, and floating popup message layouts. Comment bodies go through `ava-review.render.comment_text`. `append_formatted_message` can box a message and indent a reply |`` with:

```markdown
reaction pills, floating popup message layouts, bracket-free local tags (`create_local_tags_from_thread`), and conversation comment cards (`card_layout.lua`, `card_header.lua`, `card_gutter.lua`): Markdown-safe header lines (`@login · time (edited) · tags`, a `name[bot]` login shown as `name (bot)`, `↳ ` on replies), bodies left as Markdown (reply bodies reflowed to the window text width), notes and reactions as inline virtual text on blank card lines, per-line card parts, extmark specs for the card background, rules, and reply indent, and the pure `statuscolumn` rail text. Comment bodies go through `ava-review.render.comment_text` |
```

4. In the `ava-review.views.conversation` row, replace `inside ASCII boxes, with replies indented under the root comment.` with:

```markdown
as cards, with replies as indented cards (text included) under the root comment. Buffer text stays Markdown for the reviewer's Markdown renderer; card backgrounds and rules are extmarks, and `ava-review.views.conversation.gutter` draws each card's rail through a `statuscolumn` evaluated per screen row. Reply text is shifted by inline padding on each line's first screen row, and long reply paragraph and list item lines are reflowed to the window width, because Neovim cannot indent the soft-wrapped rows of one line without leading buffer whitespace; the view caches the threads it drew and reflows them on `WinResized`, keeping the cursor on its message. The card window options (`wrap`, `linebreak`, `breakindent`, `showbreak=NONE`, no numbers, signs, or folds, the `statuscolumn`) are set with `scope = "local"`, which Neovim keeps per buffer in a window, so files and diffs shown later in the main window keep their own.
```

5. In the Lua spec list, replace the line:

```markdown
  `tests/lua/repo_picker_spec.lua`, and `tests/lua/rpc_spec.lua` cover the
```

with:

```markdown
  `tests/lua/repo_picker_spec.lua`, `tests/lua/comment_cards_spec.lua`,
  `tests/lua/conversation_gutter_spec.lua`, and `tests/lua/rpc_spec.lua` cover the
```

and replace these two lines:

```markdown
  sidebar menu, inline path resolution/input, native LSP rename/create, and
  local-only compose destination locking).
```

with:

```markdown
  sidebar menu, inline path resolution/input, native LSP rename/create,
  local-only compose destination locking, and conversation comment cards).
```

- [x] **Step 2: Append a decision to `docs/decisions.md`**

Append at the end of the file:

```markdown

## Conversation comments are extmark cards with a `statuscolumn` rail and reflowed replies

**Decision.** The Diff summary + Conversation buffer keeps comment bodies as
Markdown lines. Each message is a card: a real header line
(`@login · time (edited) · tags`, `↳ ` on replies) plus blank spacer, note,
reaction, and bottom-edge lines. Card backgrounds and the top and bottom rules
are extmarks, notes (`syncError`, the recoverable-body hint) and reactions are
inline virtual text on blank lines, and the left rail is a window-local
`statuscolumn` that reads a per-line card map. A reply card, text included, is
the root card shifted two cells right: the gutter draws the reply rail, inline
padding at column 0 shifts each reply line's first screen row, and long reply
paragraph and list item lines are reflowed into soft line breaks at the window
width (again on `WinResized`). The ASCII box (`build_box_lines`) is gone.

**Why.** The box was buffer text in a Markdown buffer: `|` rows parsed as
tables, `____` as thematic breaks, and hard wrapping split lines, so tables and
links inside comments broke. Extmarks are invisible to the parser. A
`statuscolumn` is evaluated per screen row (`v:virtnum`), so wrapped rows keep
the rail at the card's indent, and render-markdown's table borders stay
aligned. Neovim 0.12 has no per-line indent for soft-wrapped rows other than
leading buffer whitespace (which would turn indented text into code blocks):
`breakindent` ignores inline virtual text, `virt_text_repeat_linebreak` does
not repeat inline text, and `showbreak` and `breakindentopt` are per window.
Reflowing replies is the only way to keep reply prose fully indented. Header
tags are bracket-free buffer text because end-of-line virtual text is clipped
at the window edge and Markdown conceals `[...]` (a bot's `name[bot]` shows as
`name (bot)`).

**Consequences.** Reply lines that cannot be reflowed (wide table rows, code,
headings, quotes, HTML, a token longer than the width) still soft-wrap, and
their wrapped rows start two cells left, at the root text column. Reflow
measures raw text, so a reply line with a long concealed link can end short of
the window edge, and yanking a reply copies the reflowed lines. Repaints keep
the cursor on its message. The card options are set with `scope = "local"`,
which Neovim keeps per buffer in a window, so files and diffs shown later in
the main window keep their own. A background-only `CursorLine` is drawn beneath
the card background, so while `cursorline` is set the gutter draws the cursor
line's rail heavy (`┃`, `┎`). A `statuscolumn` item takes one highlight group,
so `AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter` are derived from the rail and
card groups on every `define_highlights`. A body's (or the PR description's)
unclosed code fence is closed so it cannot swallow later cards.

**Revisit when.** Neovim gains a per-line continuation indent (for example
`breakindent` counting inline virtual text), which would let replies drop the
reflow, or a second frontend draws the conversation.
```

- [x] **Step 3: Document the card groups in `README.md`**

Insert this paragraph directly above the `## Statusline` heading (after the paragraph that ends `(such as Termius on iPad).`):

```markdown
PR conversation comment cards use `AvaReviewCommentCard` (card background, linked to
`NormalFloat`), `AvaReviewCommentReplyCard` (linked to `AvaReviewCommentCard`),
`AvaReviewCommentRail` (root rail and rules, linked to `DiagnosticInfo`), and
`AvaReviewCommentReplyRail` (reply rail, rules, and `↳`, linked to `DiagnosticOk`).
The gutter groups `AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter` are derived
from them (rail foreground on card background) and recomputed on
`ColorScheme`, so override the four source groups rather than the gutter
groups.

```

- [x] **Step 4: Verify no em dashes and run `just check`**

Run: `grep -n "$(printf '\342\200\224')" docs/architecture.md docs/decisions.md README.md docs/superpowers/specs/2026-11-30-conversation-comment-cards-design.md docs/superpowers/plans/2026-11-30-conversation-comment-cards.md lua/ava-review/render/comment_text.lua lua/ava-review/render/threads/card_*.lua lua/ava-review/views/conversation/*.lua`
Expected: no output.

Run: `just check`
Expected: PASS.

- [x] **Step 5: Commit**

```bash
git add docs/architecture.md docs/decisions.md README.md
git commit -m "docs: document conversation comment cards, reply reflow, and the card gutter"
```

---

## Final Review

help-me-pick: bug-hunting-and-code-review L3 (hours=1 cause=unknown material=familiar stakes=none verified=yes)

After Task 10 passes `just check`, run the repository's mandatory completion sequence on `feat/conversation-comment-cards`:

1. **Visual check in the reviewer's Neovim** (render-markdown loaded): open a PR whose conversation has a bot comment with a table, a reply with a long paragraph, a list, and a table, and compare with the final rendering in the spec. Confirm: table borders inside both cards, links and bold rendered, every reflowed reply row starts at the reply indent, no `[...]` badges, rules reach the window edge, resizing the window reflows replies and keeps the cursor on its message, the heavy rail follows the cursor with `cursorline` on, and opening a file from the sidebar afterwards shows its own numbers and signs.
2. **Branch review focus** (from the original base): the seven Review Focus items above, plus `statuscolumn` errors (any Lua error in `gutter.render()` repeats on every redraw), extmark specs with `strict = false` on short lines, `vim.NIL` fields in messages (`syncError`, `updated`, `author`), and reflow edge cases (multi-backtick code spans, CJK text without spaces, emoji widths).
3. `/avandar-code-review` across the branch, fix every finding, run `just check`, and commit the review changes.
4. Full `/diff-review` (Initial mode, never walkthrough-only), then copy `.difit/<stem>-walkthrough.md` to `docs/code-walkthroughs/<YYYY-MM-DD>_conversation-comment-cards.md` (the date the review runs) and commit it.
5. Report with the phase status checklist from `CLAUDE.md`, and ask for full-branch human review only once every item before it is checked.

## Follow-ups (out of scope)

- Strip link reference definitions such as Vercel's `[vc]: #...` from rendered comment bodies.
- Replace the footer's `[c]omment` style hint brackets in Markdown buffers, which render-markdown conceals.

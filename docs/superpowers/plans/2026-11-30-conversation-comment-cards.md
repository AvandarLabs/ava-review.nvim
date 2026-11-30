# Conversation Comment Cards Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Render each PR conversation comment in the Diff summary + Conversation buffer as a card (replies as indented cards) while the buffer text stays pure Markdown, so render-markdown draws the tables, links, bold, and code inside comments.

**Architecture:** Pure builders in `lua/jpr/render/threads/` turn each message into plain Markdown lines (a header line, blank spacer lines, the body) plus extmark specs (card background, top and bottom rules, inline notes and reactions) and a per-line card map. `lua/jpr/views/conversation/` paints those extmarks and draws every card's left rail through a window-local `statuscolumn` evaluated per screen row, so soft-wrapped rows of indented replies keep their rail. The ASCII box (`build_box_lines`) is removed.

**Tech Stack:** Lua (Neovim 0.12 API: extmarks, `statuscolumn`, `nvim_eval_statusline`, `screenstring`), headless Neovim Lua specs (`./scripts/test-lua.sh`), `just check`.

**Spec:** `docs/superpowers/specs/2026-11-30-conversation-comment-cards-design.md`

**Worktree:** `/Users/pablo/src/worktrees/jpsyx/feat/conversation-comment-cards` on branch `feat/conversation-comment-cards`. Commit per task on this branch; never push.

## Global Constraints

- Buffer text stays pure Markdown: no `|` rails, `____` rules, hard wraps, or `[...]` badges in conversation buffer lines (decision A1).
- Replies are indented cards with a `↳` marker and a different rail color (decision A2).
- `layout.message_ranges` covers every card line, header included.
- Layout builders stay pure (no buffers, windows, or `vim.api` calls); painting stays in `lua/jpr/views/conversation/`.
- Window options are set with `scope = "local"` only, never with `vim.wo[win].x = ...` or `vim.o`.
- Functions stay at or under 45 lines; names follow `CLAUDE.md` (`create*`, `build*`, `*_to_*`, `*_from_*`); no em dashes anywhere.
- No `:Jpr` command or option changes, so the Command Palette schemas stay untouched.
- Focused spec command: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/<spec>.lua` (a spec fails by raising an error and prints `<name>: ok` when it passes).
- `just check` (fmt, clippy, Rust tests, Lua specs) is green at the end of every task.

## Review Focus

1. **Wrapped rows keep the rail at the card's indent:** a soft-wrapped reply row starts with `  │  `, not a column 0 `showbreak` (pinned in Task 7 by a `screenstring` read).
2. **Markdown never merges across cards:** every card ends in blank buffer lines, and a body or PR description with an unclosed code fence is closed (pinned in Tasks 1, 5, and 7).
3. **No bracket badges in buffer text:** `vercel[bot]` shows as `vercel (bot)`, sync and local tags are `· failed`, `· local · unsent`, `· promoted` (pinned in Tasks 4, 5, and 7).
4. **Options stay local to the conversation buffer:** a file or diff opened later in the shared main window keeps an empty `statuscolumn`, its own `number` and `signcolumn`, and no `linebreak` (pinned in Tasks 6 and 7).
5. **Cursor actions resolve the right message** from header, note, body, reaction, and bottom-edge lines (pinned in Tasks 5 and 7).
6. **Derived gutter groups follow the source groups** on every `define_highlights`, which runs on `ColorScheme` (pinned in Task 3).

## File Map

| File | Change | Responsibility |
| --- | --- | --- |
| `lua/jpr/render/comment_text.lua` | modify | add `close_unterminated_fence` (Task 1); remove the box builder (Task 8) |
| `lua/jpr/render/threads/init.lua` | modify | `create_local_tags_from_thread` (Task 2), `append_card_message` (Task 5), drop `opts` from `append_formatted_message` (Task 8) |
| `lua/jpr/highlights/init.lua` | modify | card groups and derived gutter groups (Task 3) |
| `lua/jpr/render/threads/card_header.lua` | create | pure header text and spans (Task 4) |
| `lua/jpr/render/threads/card_gutter.lua` | create | pure gutter text, widths, card group names (Task 4) |
| `lua/jpr/render/threads/card_layout.lua` | create | pure card lines, parts, extmark specs, range (Task 5) |
| `lua/jpr/render/threads/popup_layout.lua` | modify | layout gains `extmarks` and `card_lines`, shared `add_message_range` (Task 5); boxed path removed (Task 8) |
| `lua/jpr/views/conversation/gutter.lua` | create | gutter registry, `statuscolumn` entry, window options (Task 6) |
| `lua/jpr/views/conversation/layout.lua` | modify | threads as cards, PR body fences, paint extmarks, attach gutter (Task 7) |
| `lua/jpr/views/conversation/init.lua` | modify | apply options, detach on wipe, pass `vim.o.columns` (Task 7) |
| `tests/lua/support/helpers.lua` | modify | `collect_virt_text` (Task 7) |
| `tests/lua/comment_cards_spec.lua` | create | pure card specs (Tasks 4 and 5) |
| `tests/lua/conversation_gutter_spec.lua` | create | gutter and screen specs (Tasks 6 and 7) |
| `docs/architecture.md`, `docs/decisions.md`, `README.md` | modify | documentation (Task 9) |

---

### Task 1: Close unterminated code fences

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/jpr/render/comment_text.lua` (add after `M.render_body`)
- Test: `tests/lua/comment_text_spec.lua`

**Interfaces:**
- Produces: `comment_text.close_unterminated_fence(lines: string[]) -> string[]` (a new list; the input is never mutated).

- [ ] **Step 1: Write the failing test**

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
local original = { "```" }
comment_text.close_unterminated_fence(original)
assert(#original == 1, "the input list is not mutated")
````

- [ ] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: FAIL with `attempt to call field 'close_unterminated_fence' (a nil value)`.

- [ ] **Step 3: Write the minimal implementation**

In `lua/jpr/render/comment_text.lua`, insert directly after the `M.render_body` function:

```lua
local function read_fence(line)
    local indent, run = line:match("^( *)(```+)")
    if not run then
        indent, run = line:match("^( *)(~~~+)")
    end
    if not run or #indent > 3 then
        return nil
    end
    return { char = run:sub(1, 1), length = #run, rest = line:sub(#indent + #run + 1) }
end

local function can_open_fence(fence)
    return fence.char ~= "`" or not fence.rest:find("`", 1, true)
end

local function is_closing_fence(fence, open_fence)
    return fence.char == open_fence.char and fence.length >= open_fence.length and vim.trim(fence.rest) == ""
end

--- Returns a copy of `lines` with a closing fence appended when the last fenced
--- code block (up to 3 spaces of indent, then 3 or more backticks or tildes)
--- never closes, so one comment's code block cannot swallow the Markdown that
--- follows it in the same buffer.
function M.close_unterminated_fence(lines)
    local open_fence = nil
    for _, line in ipairs(lines or {}) do
        local fence = read_fence(line)
        if fence and open_fence == nil and can_open_fence(fence) then
            open_fence = fence
        elseif fence and open_fence ~= nil and is_closing_fence(fence, open_fence) then
            open_fence = nil
        end
    end
    local closed = vim.list_extend({}, lines or {})
    if open_fence ~= nil then
        closed[#closed + 1] = string.rep(open_fence.char, open_fence.length)
    end
    return closed
end
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: PASS, prints `comment_text_spec: ok`.

- [ ] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/jpr/render/comment_text.lua tests/lua/comment_text_spec.lua
git commit -m "feat(render): close unterminated code fences in comment bodies"
```

---

### Task 2: Bracket-free local thread tags

help-me-pick: implement L1 (hours=0.25 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/jpr/render/threads/init.lua` (`M.build_local_badge_from_thread`)
- Test: `tests/lua/threads_render_spec.lua`

**Interfaces:**
- Produces: `threads.create_local_tags_from_thread(thread) -> string[]`, for example `{ "local · unsent" }` or `{ "local · answered", "promoted" }`, and `{}` for non-local threads.
- Keeps: `threads.build_local_badge_from_thread(thread)` output byte-for-byte (`[local · unsent]`, `[local · answered] [promoted]`, `""`).

- [ ] **Step 1: Write the failing test**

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

- [ ] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/threads_render_spec.lua`
Expected: FAIL with `attempt to call field 'create_local_tags_from_thread' (a nil value)`.

- [ ] **Step 3: Write the minimal implementation**

In `lua/jpr/render/threads/init.lua`, replace the whole `M.build_local_badge_from_thread` function (its doc comment included) with:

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

- [ ] **Step 4: Run the tests to verify they pass**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/threads_render_spec.lua`
Expected: PASS, prints `threads_render_spec: ok` (the existing `[local ...]` badge assertions still pass).

- [ ] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/jpr/render/threads/init.lua tests/lua/threads_render_spec.lua
git commit -m "feat(render): expose bracket-free local thread tags"
```

---

### Task 3: Comment card highlight groups

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/jpr/highlights/init.lua`
- Test: `tests/lua/highlights_spec.lua`

**Interfaces:**
- Produces: semantic links `JprCommentCard -> NormalFloat`, `JprCommentReplyCard -> JprCommentCard`, `JprCommentRail -> DiagnosticInfo`, `JprCommentReplyRail -> DiagnosticOk` (all `default = true`).
- Produces: derived `JprCommentGutter` and `JprCommentReplyGutter` (rail `fg`/`ctermfg` on card `bg`/`ctermbg`), set on every `define_highlights`.
- Produces: pure `highlights.create_card_gutter_highlight(rail_highlight, card_highlight) -> { fg, ctermfg, bg, ctermbg }`.

- [ ] **Step 1: Write the failing test**

In `tests/lua/highlights_spec.lua`, insert directly above the final `print("highlights_spec: ok")`:

```lua
-- Comment card groups: semantic links plus derived statuscolumn gutter groups.
assert(vim.api.nvim_get_hl(0, { name = "JprCommentCard", link = true }).link == "NormalFloat", "JprCommentCard links to NormalFloat")
assert(vim.api.nvim_get_hl(0, { name = "JprCommentReplyCard", link = true }).link == "JprCommentCard", "reply cards share the card background")
assert(vim.api.nvim_get_hl(0, { name = "JprCommentRail", link = true }).link == "DiagnosticInfo", "root rail links to DiagnosticInfo")
assert(vim.api.nvim_get_hl(0, { name = "JprCommentReplyRail", link = true }).link == "DiagnosticOk", "reply rail links to DiagnosticOk")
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
vim.api.nvim_set_hl(0, "JprCommentRail", { fg = 0x8caaee, ctermfg = 111 })
vim.api.nvim_set_hl(0, "JprCommentCard", { bg = 0x232634, ctermbg = 235 })
vim.api.nvim_set_hl(0, "JprCommentReplyRail", { fg = 0xa6d189, ctermfg = 150 })
jpr.define_highlights()
local root_gutter = vim.api.nvim_get_hl(0, { name = "JprCommentGutter", link = false })
assert(
    root_gutter.fg == 0x8caaee and root_gutter.ctermfg == 111 and root_gutter.bg == 0x232634 and root_gutter.ctermbg == 235,
    vim.inspect(root_gutter)
)
local reply_gutter = vim.api.nvim_get_hl(0, { name = "JprCommentReplyGutter", link = false })
assert(reply_gutter.fg == 0xa6d189 and reply_gutter.bg == 0x232634, "reply gutter follows the linked card: " .. vim.inspect(reply_gutter))
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/highlights_spec.lua`
Expected: FAIL with `JprCommentCard links to NormalFloat`.

- [ ] **Step 3: Write the minimal implementation**

In `lua/jpr/highlights/init.lua`:

1. Replace the first three header comment lines with:

```lua
-- Highlight group definitions for jpr: semantic UI links, soft background-only
-- diff tints blended from the active colorscheme's Normal.bg, lazy OKLCH
-- contrast-adjusted foreground companion groups, and the conversation card
-- gutter groups derived from the card and rail groups.
```

2. In `SEMANTIC_LINKS`, add these four entries directly after `JprAuthor = "Identifier",`:

```lua
    JprCommentCard = "NormalFloat",
    JprCommentReplyCard = "JprCommentCard",
    JprCommentRail = "DiagnosticInfo",
    JprCommentReplyRail = "DiagnosticOk",
```

3. Directly after the `SEMANTIC_LINKS` table, add:

```lua
local CARD_GUTTER_SOURCES = {
    JprCommentGutter = { rail = "JprCommentRail", card = "JprCommentCard" },
    JprCommentReplyGutter = { rail = "JprCommentReplyRail", card = "JprCommentReplyCard" },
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

- [ ] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/highlights_spec.lua`
Expected: PASS, prints `highlights_spec: ok`.

- [ ] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/jpr/highlights/init.lua tests/lua/highlights_spec.lua
git commit -m "feat(highlights): add conversation card and gutter groups"
```

---

### Task 4: Pure card header and gutter text

help-me-pick: implement L1 (hours=0.75 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Create: `lua/jpr/render/threads/card_header.lua`
- Create: `lua/jpr/render/threads/card_gutter.lua`
- Test: `tests/lua/comment_cards_spec.lua` (create)

**Interfaces:**
- Produces: `card_header.create_card_header(message, opts?) -> { text, spans = { { col_start, col_end, group } } }` with `opts.is_reply` and `opts.local_tags`; `card_header.login_to_display_text(author) -> string`; `card_header.REPLY_MARKER = "↳ "`.
- Produces: `card_gutter.build_gutter_text(card_line?, opts?) -> string` (a `statuscolumn` format string) with `card_line = { part = "top"|"inner"|"bottom", is_reply }`, `opts.virtnum`, `opts.is_cursor_line`; `card_gutter.pick_card_groups(is_reply) -> { card, gutter, rail }`; `card_gutter.GUTTER_WIDTH = 5`; `card_gutter.REPLY_INDENT = 2`.

- [ ] **Step 1: Write the failing test**

Create `tests/lua/comment_cards_spec.lua`:

```lua
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local card_header = require("jpr.render.threads.card_header")
local card_gutter = require("jpr.render.threads.card_gutter")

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
assert(find_span_text(root_header, "JprAuthor") == "@alice", vim.inspect(root_header.spans))
assert(find_span_text(root_header, "JprMuted") == " · 2026-11-20T00:00:00Z", vim.inspect(root_header.spans))

local edited_reply = card_header.create_card_header({
    author = "bob",
    created = "2026-11-20T01:00:00Z",
    updated = "2026-11-20T02:00:00Z",
    sync = "failed",
}, { is_reply = true })
assert(edited_reply.text == "↳ @bob · 2026-11-20T01:00:00Z (edited) · failed", edited_reply.text)
assert(find_span_text(edited_reply, "JprCommentReplyRail") == "↳ ", vim.inspect(edited_reply.spans))
assert(find_span_text(edited_reply, "JprThreadFailed") == "failed", vim.inspect(edited_reply.spans))

for sync_state, tag in pairs({ draft = "draft", queued = "queued", pending = "sending" }) do
    local header = card_header.create_card_header({ author = "a", created = "c", updated = "c", sync = sync_state })
    assert(header.text == "@a · c · " .. tag, header.text)
    assert(find_span_text(header, "JprThreadDraft") == tag, vim.inspect(header.spans))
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
    return span.group == "JprThreadLocal"
end, local_header.spans)
assert(#local_spans == 2, vim.inspect(local_header.spans))
local bot_header = card_header.create_card_header({ author = "vercel[bot]", created = "c", updated = "c" })
assert(bot_header.text == "@vercel (bot) · c", bot_header.text)
assert(bot_header.text:find("[", 1, true) == nil, bot_header.text)
assert(card_header.login_to_display_text("a\nb") == "a b", "logins stay on one line")

-- Gutter: one five-cell 'statuscolumn' string per screen row.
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
    { reply_top, { virtnum = 0 }, "  ╭─ " },
    { reply_inner, { virtnum = 0 }, "  │  " },
    { reply_bottom, { virtnum = 0 }, "  ╰──" },
    { root_top, { virtnum = 1 }, "│    " },
    { reply_inner, { virtnum = 2 }, "  │  " },
    { root_inner, { virtnum = -1 }, "│    " },
    { root_bottom, { virtnum = 1 }, "     " },
    { reply_bottom, { virtnum = -1 }, "     " },
    { root_inner, { virtnum = 0, is_cursor_line = true }, "┃    " },
    { root_top, { virtnum = 0, is_cursor_line = true }, "┎─── " },
    { reply_inner, { virtnum = 1, is_cursor_line = true }, "  ┃  " },
    { root_bottom, { virtnum = 0, is_cursor_line = true }, "╰────" },
}
for index, case in ipairs(gutter_cases) do
    local gutter_text = card_gutter.build_gutter_text(case[1], case[2])
    assert(strip_groups(gutter_text) == case[3], index .. ": [" .. strip_groups(gutter_text) .. "]")
    assert(vim.fn.strdisplaywidth(strip_groups(gutter_text)) == card_gutter.GUTTER_WIDTH, index .. ": width")
end
assert(card_gutter.build_gutter_text(nil) == "%#Normal#     ", "outside a card the gutter is blank Normal")
assert(card_gutter.build_gutter_text(root_top, { virtnum = 0 }):find("%#JprCommentGutter#", 1, true), "root rail on the card background")
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#JprCommentReplyGutter#", 1, true), "reply rail group")
assert(card_gutter.build_gutter_text(reply_bottom, { virtnum = 0 }):find("%#JprCommentReplyRail#", 1, true), "bottom edge has no card background")
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#Normal#  ", 1, true) == 1, "reply indent stays outside the card")
assert(vim.deep_equal(card_gutter.pick_card_groups(true), { card = "JprCommentReplyCard", gutter = "JprCommentReplyGutter", rail = "JprCommentReplyRail" }), "reply groups")

print("comment_cards_spec: ok")
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: FAIL with `module 'jpr.render.threads.card_header' not found`.

- [ ] **Step 3: Write the minimal implementation**

Create `lua/jpr/render/threads/card_header.lua`:

```lua
-- Pure header line for one PR conversation comment card: the author, time,
-- edit mark, and sync and local tags as Markdown-safe text (never `[...]`,
-- which Markdown renderers conceal) plus the highlight spans over it.
local one_line = require("jpr.render.panel").one_line

local M = {}

--- The marker that starts a reply card's header line.
M.REPLY_MARKER = "↳ "

local SYNC_TAGS = {
    draft = { text = "draft", group = "JprThreadDraft" },
    queued = { text = "queued", group = "JprThreadDraft" },
    pending = { text = "sending", group = "JprThreadDraft" },
    failed = { text = "failed", group = "JprThreadFailed" },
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
    append_span(header, " · ", "JprMuted")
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
        append_span(header, M.REPLY_MARKER, "JprCommentReplyRail")
    end
    append_span(header, "@" .. M.login_to_display_text(message.author), "JprAuthor")
    local is_edited = message.updated ~= nil and message.updated ~= message.created
    append_span(header, " · " .. one_line(message.created or "") .. (is_edited and " (edited)" or ""), "JprMuted")
    local sync_tag = SYNC_TAGS[message.sync]
    if sync_tag then
        append_tag(header, sync_tag.text, sync_tag.group)
    end
    for _, local_tag in ipairs(options.local_tags or {}) do
        append_tag(header, local_tag, "JprThreadLocal")
    end
    return header
end

return M
```

Create `lua/jpr/render/threads/card_gutter.lua`:

```lua
-- Pure 'statuscolumn' text for PR conversation comment cards. The gutter
-- draws each card's rounded left edge on every screen row, so soft-wrapped
-- rows of a root or reply card keep their rail at the card's own indent.
local M = {}

--- Width in cells of the conversation gutter; buffer text starts right after it.
M.GUTTER_WIDTH = 5

--- How many cells a reply card's rail sits right of a root card's rail.
M.REPLY_INDENT = 2

local ROOT_GROUPS = { card = "JprCommentCard", gutter = "JprCommentGutter", rail = "JprCommentRail" }
local REPLY_GROUPS = { card = "JprCommentReplyCard", gutter = "JprCommentReplyGutter", rail = "JprCommentReplyRail" }

--- Picks the `{ card, gutter, rail }` highlight groups for a root or reply card.
function M.pick_card_groups(is_reply)
    return is_reply and REPLY_GROUPS or ROOT_GROUPS
end

local function build_item(group, text)
    return "%#" .. group .. "#" .. text
end

local function build_edge_text(part, inner_width, is_heavy)
    if part == "top" then
        return (is_heavy and "┎" or "╭") .. string.rep("─", inner_width - 2) .. " "
    end
    if part == "bottom" then
        return "╰" .. string.rep("─", inner_width - 1)
    end
    return (is_heavy and "┃" or "│") .. string.rep(" ", inner_width - 1)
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
    local indent = card_line.is_reply and M.REPLY_INDENT or 0
    local groups = M.pick_card_groups(card_line.is_reply)
    local is_heavy = options.is_cursor_line == true and virtnum >= 0 and part ~= "bottom"
    local pad = indent > 0 and build_item("Normal", string.rep(" ", indent)) or ""
    local edge_group = part == "bottom" and groups.rail or groups.gutter
    return pad .. build_item(edge_group, build_edge_text(part, M.GUTTER_WIDTH - indent, is_heavy))
end

return M
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: PASS, prints `comment_cards_spec: ok`.

- [ ] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/jpr/render/threads/card_header.lua lua/jpr/render/threads/card_gutter.lua tests/lua/comment_cards_spec.lua
git commit -m "feat(render): add pure comment card header and gutter text"
```

---

### Task 5: Pure card layout

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=low verified=yes)

**Files:**
- Create: `lua/jpr/render/threads/card_layout.lua`
- Modify: `lua/jpr/render/threads/popup_layout.lua` (`create_message_layout`, new `add_message_range`, `append_formatted_message`)
- Modify: `lua/jpr/render/threads/init.lua` (require `card_layout`, add `append_card_message`, header comment)
- Test: `tests/lua/comment_cards_spec.lua`

**Interfaces:**
- Consumes: `card_header.create_card_header`, `card_gutter.pick_card_groups`, `comment_text.render_body`, `comment_text.close_unterminated_fence`, `threads.build_reactions_line`.
- Produces: `create_message_layout()` returns `{ lines, highlights, message_ranges, extmarks = {}, card_lines = {}, add }`.
- Produces: `popup_layout.add_message_range(layout, thread, message, first_line)` (range `first_line .. #layout.lines`).
- Produces: `threads.append_card_message(layout, thread, message, opts?)` with `opts.is_reply`, `opts.local_tags`, `opts.rule_width`; fills `layout.lines`, `layout.highlights`, `layout.extmarks` (`{ line = 0-based, col = 0, opts }`), `layout.card_lines` (`[line_number] = { part, is_reply }`), and one `layout.message_ranges` entry.

- [ ] **Step 1: Write the failing test**

In `tests/lua/comment_cards_spec.lua`, insert directly above the final `print("comment_cards_spec: ok")`:

````lua
-- Card layout: plain Markdown lines, card parts, chrome specs, and ranges.
local threads = require("jpr.render.threads")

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

local function find_virt_text(layout, line_number, position)
    for _, spec in ipairs(find_specs(layout, line_number)) do
        if spec.opts.virt_text_pos == position then
            return spec.opts.virt_text[1][1], spec.opts.virt_text[1][2]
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
        expected_group = line_number >= 11 and "JprCommentReplyCard" or "JprCommentCard"
    end
    assert(find_line_hl_group(layout, line_number) == expected_group, line_number .. ": card background")
end

local top_rule, top_rule_group = find_virt_text(layout, 1, "eol")
assert(top_rule == string.rep("─", 30) and top_rule_group == "JprCommentGutter", vim.inspect(find_specs(layout, 1)))
local reply_rule, reply_rule_group = find_virt_text(layout, 11, "eol")
assert(reply_rule == string.rep("─", 30) and reply_rule_group == "JprCommentReplyGutter", vim.inspect(find_specs(layout, 11)))
local bottom_rule, bottom_group = find_virt_text(layout, 10, "overlay")
assert(bottom_rule == string.rep("─", 30) and bottom_group == "JprCommentRail", vim.inspect(find_specs(layout, 10)))
local _, reply_bottom_group = find_virt_text(layout, 17, "overlay")
assert(reply_bottom_group == "JprCommentReplyRail", vim.inspect(find_specs(layout, 17)))

local reaction_text, reaction_group = find_virt_text(layout, 9, "inline")
assert(reaction_text == "👍 2*" and reaction_group == "JprReactionActive", vim.inspect(find_specs(layout, 9)))
local error_text, error_group = find_virt_text(layout, 12, "inline")
assert(error_text == "error: rate limited" and error_group == "JprError", vim.inspect(find_specs(layout, 12)))
local recover_text, recover_group = find_virt_text(layout, 13, "inline")
assert(
    recover_text == "concurrent edit on GitHub won; press e to recover your offline text" and recover_group == "JprThreadDraft",
    vim.inspect(find_specs(layout, 13))
)
assert(has_highlight(layout, 1, "JprAuthor") and has_highlight(layout, 11, "JprThreadFailed"), vim.inspect(layout.highlights))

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

-- Local tags reach the header with the JprThreadLocal highlight.
local local_layout = threads.create_message_layout()
threads.append_card_message(
    local_layout,
    { id = "loc-1", origin = "local" },
    { id = "loc-m-1", author = "claude", created = "c", updated = "c", body = "note" },
    { local_tags = { "local · unsent" }, rule_width = 8 }
)
assert(local_layout.lines[1] == "@claude · c · local · unsent", local_layout.lines[1])
assert(has_highlight(local_layout, 1, "JprThreadLocal"), vim.inspect(local_layout.highlights))
````

- [ ] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: FAIL with `attempt to call field 'append_card_message' (a nil value)`.

- [ ] **Step 3: Write the minimal implementation**

In `lua/jpr/render/threads/popup_layout.lua`:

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

Create `lua/jpr/render/threads/card_layout.lua`:

```lua
-- Pure comment card layout for the PR conversation buffer. Buffer lines stay
-- plain Markdown (a header line, blank spacer lines, and the comment body)
-- while the card chrome is described as extmark specs and per-line card parts
-- that the conversation view paints and its gutter draws.
local card_gutter = require("jpr.render.threads.card_gutter")
local card_header = require("jpr.render.threads.card_header")
local comment_text = require("jpr.render.comment_text")
local one_line = require("jpr.render.panel").one_line
local popup_layout = require("jpr.render.threads.popup_layout")

local M = {}

local CARD_PRIORITY = 10
local RECOVER_NOTE = "concurrent edit on GitHub won; press e to recover your offline text"

local function add_extmark(layout, line_number, opts)
    layout.extmarks[#layout.extmarks + 1] = { line = line_number - 1, col = 0, opts = opts }
end

local function add_card_line(layout, card, text, part)
    layout.add(text)
    local line_number = #layout.lines
    layout.card_lines[line_number] = { part = part, is_reply = card.is_reply }
    if part ~= "bottom" then
        add_extmark(layout, line_number, { line_hl_group = card.groups.card, priority = CARD_PRIORITY })
    end
    return line_number
end

local function add_note_line(layout, card, note_text, group)
    local line_number = add_card_line(layout, card, "", "inner")
    add_extmark(layout, line_number, { virt_text = { { note_text, group } }, virt_text_pos = "inline" })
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
        add_note_line(layout, card, "error: " .. one_line(message.syncError), "JprError")
    end
    if message.recoverableBody then
        add_note_line(layout, card, RECOVER_NOTE, "JprThreadDraft")
    end
end

local function append_body(layout, card, message)
    local body = comment_text.render_body(message.body)
    if body == "" then
        return
    end
    add_card_line(layout, card, "", "inner")
    for _, body_line in ipairs(comment_text.close_unterminated_fence(vim.split(body, "\n", { plain = true }))) do
        add_card_line(layout, card, body_line, "inner")
    end
end

local function append_closing_lines(threads_mod, layout, card, message)
    add_card_line(layout, card, "", "inner")
    local reaction_text = threads_mod.build_reactions_line(message.reactions)
    if reaction_text ~= "" then
        add_note_line(layout, card, reaction_text, "JprReactionActive")
    end
    local bottom_line = add_card_line(layout, card, "", "bottom")
    add_extmark(layout, bottom_line, { virt_text = { { card.rule, card.groups.rail } }, virt_text_pos = "overlay" })
end

--- Appends `message` from `thread` to `layout` as one comment card and records
--- its message range from the header line through the bottom edge.
--- `opts.is_reply` makes it an indented reply card, `opts.local_tags` adds
--- header tags, and `opts.rule_width` is how many cells the top and bottom
--- rules run before the window clips them.
function M.append_card(threads_mod, layout, thread, message, opts)
    local options = opts or {}
    local is_reply = options.is_reply == true
    local card = {
        is_reply = is_reply,
        local_tags = options.local_tags,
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

In `lua/jpr/render/threads/init.lua`:

1. Replace the first two header comment lines and the requires with:

```lua
-- Pure: turns ThreadPreview lists into sign + EOL extmarks, expanded virtual
-- lines, reaction pills, popup buffer layouts, and conversation comment
-- cards. No windows or buffers here.
local card_layout = require("jpr.render.threads.card_layout")
local extmarks = require("jpr.render.threads.extmarks")
local popup_layout = require("jpr.render.threads.popup_layout")
```

2. Directly after the `M.append_formatted_message` wrapper, add:

```lua
--- Appends `message` from `thread` to `layout` as one conversation comment card.
function M.append_card_message(layout, thread, message, opts)
    return card_layout.append_card(M, layout, thread, message, opts)
end
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua`
Expected: PASS, prints `comment_cards_spec: ok`.

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/threads_render_spec.lua && XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: PASS (popup ranges and the still-present box path are unchanged).

- [ ] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/jpr/render/threads/card_layout.lua lua/jpr/render/threads/popup_layout.lua lua/jpr/render/threads/init.lua tests/lua/comment_cards_spec.lua
git commit -m "feat(render): build conversation comment cards as Markdown lines and extmark specs"
```

---

### Task 6: Conversation gutter runtime and window options

help-me-pick: implement L2 (hours=1 cause=known material=familiar stakes=low verified=yes)

**Files:**
- Create: `lua/jpr/views/conversation/gutter.lua`
- Test: `tests/lua/conversation_gutter_spec.lua` (create)

**Interfaces:**
- Consumes: `card_gutter.build_gutter_text`.
- Produces: `gutter.STATUSCOLUMN` (the `statuscolumn` expression), `gutter.attach(buf, card_lines)`, `gutter.detach(buf)`, `gutter.render() -> string` (reads `g:statusline_winid`, `v:lnum`, `v:virtnum`), `gutter.apply_window_options(win)`.

- [ ] **Step 1: Write the failing test**

Create `tests/lua/conversation_gutter_spec.lua`:

```lua
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

require("jpr.highlights").define_highlights()
local gutter = require("jpr.views.conversation.gutter")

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

-- One gutter string per buffer line, five cells wide.
local expected_rows = {
    [1] = "     ",
    [2] = "╭─── ",
    [4] = "│    ",
    [6] = "╰────",
    [7] = "  ╭─ ",
    [9] = "  │  ",
    [11] = "  ╰──",
}
for line_number, expected in pairs(expected_rows) do
    local evaluated = evaluate_gutter(win, line_number)
    assert(evaluated.str == expected, line_number .. ": [" .. evaluated.str .. "]")
    assert(evaluated.width == 5, line_number .. ": width " .. evaluated.width)
end
assert(has_group(evaluate_gutter(win, 2), "JprCommentGutter"), "root rail draws on the card background")
assert(has_group(evaluate_gutter(win, 9), "JprCommentReplyGutter"), "reply rail uses the reply gutter group")
assert(has_group(evaluate_gutter(win, 11), "JprCommentReplyRail"), "reply bottom edge uses the reply rail group")

-- Cursor marker: a heavy rail on the cursor line, only while 'cursorline' is set.
vim.api.nvim_win_set_cursor(win, { 4, 0 })
assert(evaluate_gutter(win, 4).str == "│    ", "no marker without cursorline")
vim.api.nvim_set_option_value("cursorline", true, { win = win, scope = "local" })
assert(evaluate_gutter(win, 4).str == "┃    ", evaluate_gutter(win, 4).str)
vim.api.nvim_win_set_cursor(win, { 7, 0 })
assert(evaluate_gutter(win, 7).str == "  ┎─ ", evaluate_gutter(win, 7).str)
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

- [ ] **Step 2: Run the test to verify it fails**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: FAIL with `module 'jpr.views.conversation.gutter' not found`.

- [ ] **Step 3: Write the minimal implementation**

Create `lua/jpr/views/conversation/gutter.lua`:

```lua
-- The PR conversation buffer's card gutter: a window-local 'statuscolumn'
-- that draws each comment card's rail from the painted layout's card lines,
-- plus the window options the card view needs, local to the conversation
-- buffer so files and diffs shown later in the same window keep their own.
local card_gutter = require("jpr.render.threads.card_gutter")

local M = {}

--- The 'statuscolumn' expression the conversation window evaluates per screen row.
M.STATUSCOLUMN = "%!v:lua.require'jpr.views.conversation.gutter'.render()"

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

- [ ] **Step 4: Run the test to verify it passes**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: PASS, prints `conversation_gutter_spec: ok`.

- [ ] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/jpr/views/conversation/gutter.lua tests/lua/conversation_gutter_spec.lua
git commit -m "feat(conversation): add the comment card statuscolumn gutter"
```

---

### Task 7: Draw the conversation as cards

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=low verified=yes)

**Files:**
- Modify: `lua/jpr/views/conversation/layout.lua`
- Modify: `lua/jpr/views/conversation/init.lua`
- Modify: `tests/lua/support/helpers.lua`
- Modify: `tests/lua/conversation_gutter_spec.lua`
- Modify: `tests/lua/conversation_view_spec/render_and_compose.lua`
- Modify: `tests/lua/conversation_view_spec/actions.lua`

**Interfaces:**
- Consumes: `threads.append_card_message`, `threads.create_local_tags_from_thread`, `comment_text.close_unterminated_fence`, `gutter.attach`, `gutter.detach`, `gutter.apply_window_options`.
- Produces: `layout_mod.create_layout_from_threads(session, threads, rule_width)` (the third argument was the box width); `layout_mod.paint_buffer(buf, layout)` also paints `layout.extmarks` and attaches `layout.card_lines` to the gutter.
- Produces: `helpers.collect_virt_text(buf) -> string` (every extmark's virtual text, one mark per line).

- [ ] **Step 1: Write the failing tests**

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
-- A painted conversation in a 40-column window: cards, wrapped rails, and edges.
local layout_mod = require("jpr.views.conversation.layout")
local session_stub = {
    mode = "pr",
    number = 7,
    view = { pr = { number = 7, title = "Cards", body = "" }, files = {}, viewedCount = 0 },
}
local card_threads = {
    {
        id = "T_ROOT",
        origin = "github",
        anchor = { kind = "pr", side = "RIGHT" },
        state = "open",
        messages = {
            {
                id = "M_ROOT",
                author = "alice",
                created = "2026-11-20T00:00:00Z",
                updated = "2026-11-20T00:00:00Z",
                body = "Root body words that keep going until they wrap onto another screen row.",
                reactions = {},
            },
            {
                id = "M_REPLY",
                author = "bob",
                created = "2026-11-20T01:00:00Z",
                updated = "2026-11-20T01:00:00Z",
                body = "Reply body words that keep going until they wrap onto another screen row.",
                reactions = {},
            },
        },
    },
}
local window_width = 40
local card_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(win, card_buf)
vim.api.nvim_win_set_width(win, window_width)
gutter.apply_window_options(win)
local card_layout = layout_mod.create_layout_from_threads(session_stub, card_threads, 200)
layout_mod.paint_buffer(card_buf, card_layout)
vim.fn.winrestview({ lnum = card_layout.conversation_start_line, topline = card_layout.conversation_start_line })
vim.cmd("redraw")

local top_row, left_col = unpack(vim.fn.win_screenpos(win))
local screen_rows = {}
for row = 1, vim.api.nvim_win_get_height(win) do
    local cells = {}
    for column = left_col, left_col + window_width - 1 do
        cells[#cells + 1] = vim.fn.screenstring(top_row + row - 1, column)
    end
    screen_rows[row] = table.concat(cells)
end
local screen_text = table.concat(screen_rows, "\n")
local function find_screen_row(prefix)
    for index, row_text in ipairs(screen_rows) do
        if vim.startswith(row_text, prefix) then
            return index
        end
    end
    return nil
end

local root_header_row = find_screen_row("╭─── @alice · 2026-11-20T00:00:00Z")
assert(root_header_row and vim.endswith(screen_rows[root_header_row], "─"), "root header with its top rule:\n" .. screen_text)
assert(find_screen_row("  ╭─ ↳ @bob · 2026-11-20T01:00:00Z"), "indented reply header:\n" .. screen_text)
local root_body_row = find_screen_row("│    Root body")
assert(root_body_row, "root body beside its rail:\n" .. screen_text)
local root_wrapped = screen_rows[root_body_row + 1]
assert(vim.startswith(root_wrapped, "│    ") and not root_wrapped:find("Root", 1, true), "wrapped root row keeps its rail:\n" .. screen_text)
local reply_body_row = find_screen_row("  │  Reply body")
assert(reply_body_row, "reply body beside its indented rail:\n" .. screen_text)
assert(vim.startswith(screen_rows[reply_body_row + 1], "  │  "), "wrapped reply row keeps the rail at the reply indent:\n" .. screen_text)
assert(find_screen_row("╰" .. string.rep("─", window_width - 1)), "root bottom edge reaches the window edge:\n" .. screen_text)
assert(find_screen_row("  ╰" .. string.rep("─", window_width - 3)), "reply bottom edge starts at the reply indent:\n" .. screen_text)
assert(not screen_text:find("|", 1, true) and not screen_text:find("____", 1, true), "no ASCII box characters:\n" .. screen_text)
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
assert(vim.wo[win].statuscolumn == require("jpr.views.conversation.gutter").STATUSCOLUMN, "conversation draws card rails in its statuscolumn")
```

4. In the same file, directly after the line `assert(vim.api.nvim_win_get_buf(main_window.find(review)) == conversation_buf, "reuses jpr://conversation/7")`, insert:

```lua

-- 2c. Card window options stay local to the conversation buffer in the shared main window.
local conversation_gutter = require("jpr.views.conversation.gutter")
local card_win = main_window.find(review)
assert(vim.wo[card_win].statuscolumn == conversation_gutter.STATUSCOLUMN, "conversation sets its card gutter")
main_window.edit(review, card_win, "README.md", 1)
assert(vim.wait(3000, function()
    return find_tab_win_by_buf_name(review.tab, "jpr://base/7/README.md") ~= nil
end), "README.md reopens with its split diff")
assert(vim.wo[card_win].statuscolumn == "", "README.md does not inherit the card gutter: " .. vim.wo[card_win].statuscolumn)
assert(vim.wo[card_win].showbreak ~= "NONE" and not vim.wo[card_win].linebreak, "README.md does not inherit card wrapping")
session.conversation_current()
assert(vim.wo[main_window.find(review)].statuscolumn == conversation_gutter.STATUSCOLUMN, "reopening the conversation restores its gutter")
```

5. In `tests/lua/conversation_view_spec/actions.lua`, replace:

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

6. In the same file, replace `local badge_line = helpers.find_line_number(rendered_lines, "[local · unsent]")` with `local badge_line = helpers.find_line_number(rendered_lines, "· local · unsent")`, and replace `return text:find("[promoted]", 1, true) ~= nil` with `return text:find("· promoted", 1, true) ~= nil`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: FAIL with `root header with its top rule:` followed by boxed `|` rows (the layout still draws ASCII boxes).

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua`
Expected: FAIL with `no ASCII box rules in the Markdown buffer`.

- [ ] **Step 3: Write the minimal implementation**

In `lua/jpr/views/conversation/layout.lua`:

1. Replace the header comment and the `render` require (lines 1 to 3) with:

```lua
-- Pure layout builder and buffer painter for the unified Diff summary and PR
-- conversation buffer. Comments are cards: plain Markdown lines, extmark
-- chrome, and a per-line card map that the conversation gutter draws.
local comment_text = require("jpr.render.comment_text")
local gutter = require("jpr.views.conversation.gutter")
local render = require("jpr.render.threads")
```

2. Delete the whole `highlight_local_badge` function and replace the whole `append_thread` function with:

```lua
local function append_thread(layout, thread, rule_width)
    local local_tags = render.create_local_tags_from_thread(thread)
    for index, message in ipairs(thread.messages or {}) do
        render.append_card_message(layout, thread, message, {
            is_reply = index > 1,
            local_tags = index == 1 and local_tags or nil,
            rule_width = rule_width,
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
        layout.add("  (no PR description)", "JprMuted")
        return
    end
    local body_lines = comment_text.close_unterminated_fence(vim.split(normalized, "\n", { plain = true }))
    for _, body_line in ipairs(body_lines) do
        layout.add(body_line)
    end
end
```

4. In `M.create_layout_from_threads`, replace the doc comment and signature with:

```lua
--- Builds the lines, highlights, card chrome, and message ranges for
--- `session`'s PR conversation. `rule_width` is how many cells each card's top
--- and bottom rules run before the window clips them.
function M.create_layout_from_threads(session, threads, rule_width)
```

and inside it replace `append_thread(layout, thread, width)` with `append_thread(layout, thread, rule_width)`.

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

--- Paints `layout` (lines, highlights, and card extmarks) into `buf`, hands its
--- card lines to the conversation gutter, and restores window cursors clamped
--- to the new line count.
function M.paint_buffer(buf, layout)
    local cursors = {}
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        cursors[win] = vim.api.nvim_win_get_cursor(win)
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, layout.lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    apply_extmarks(buf, layout)
    gutter.attach(buf, layout.card_lines or {})
    for win, cursor in pairs(cursors) do
        local clamped_line = math.max(1, math.min(cursor[1], #layout.lines))
        pcall(vim.api.nvim_win_set_cursor, win, { clamped_line, cursor[2] })
    end
end
```

In `lua/jpr/views/conversation/init.lua`:

1. Directly after `local actions = require("jpr.views.conversation.actions")`, add:

```lua
local gutter = require("jpr.views.conversation.gutter")
```

2. In `get_or_create_state`, replace the `BufWipeout` callback body with:

```lua
        callback = function()
            gutter.detach(buf)
            if session.conversation == state then
                session.conversation = nil
            end
        end,
```

3. In `fetch_and_draw`, replace:

```lua
        local width = 80
        for _, win in ipairs(vim.fn.win_findbuf(buf)) do
            if vim.api.nvim_win_is_valid(win) then
                width = vim.api.nvim_win_get_width(win)
                break
            end
        end
        local layout = layout_mod.create_layout_from_threads(session, (result and result.threads) or {}, width)
```

with:

```lua
        local layout = layout_mod.create_layout_from_threads(session, (result and result.threads) or {}, vim.o.columns)
```

4. In `M.show`, replace:

```lua
    vim.api.nvim_set_option_value("wrap", true, { win = main_win, scope = "local" })
    vim.api.nvim_set_option_value("scrollbind", false, { win = main_win, scope = "local" })
    vim.api.nvim_set_option_value("cursorbind", false, { win = main_win, scope = "local" })
```

with:

```lua
    gutter.apply_window_options(main_win)
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua`
Expected: PASS, prints `conversation_gutter_spec: ok`.

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua`
Expected: PASS, prints `conversation_view_spec: ok`.

Run: `./scripts/test-lua.sh`
Expected: PASS (no `FAILED:` lines; `session_lifecycle_spec` and `panel_view_spec` still find their conversation ranges).

- [ ] **Step 5: Run `just check` and commit**

Run: `just check`
Expected: PASS.

```bash
git add lua/jpr/views/conversation/layout.lua lua/jpr/views/conversation/init.lua tests/lua/support/helpers.lua tests/lua/conversation_gutter_spec.lua tests/lua/conversation_view_spec/render_and_compose.lua tests/lua/conversation_view_spec/actions.lua
git commit -m "feat(conversation): draw PR comments as extmark cards over plain Markdown"
```

---

### Task 8: Remove the ASCII box path

help-me-pick: implement L1 (hours=0.25 cause=known material=familiar stakes=none verified=yes)

This is a removal of now-unused code, so no new failing test is written (a test that a deleted function is absent would be tautological). The grep in Step 3 is the check.

**Files:**
- Modify: `lua/jpr/render/comment_text.lua`
- Modify: `lua/jpr/render/threads/popup_layout.lua`
- Modify: `lua/jpr/render/threads/init.lua`
- Modify: `tests/lua/comment_text_spec.lua`

**Interfaces:**
- Removes: `comment_text.build_box_lines`, the `box`, `width`, `indent`, and `local_badge` options of `append_formatted_message`.
- Changes: `threads.append_formatted_message(layout, thread, message)` (no `opts`).

- [ ] **Step 1: Delete the box test**

In `tests/lua/comment_text_spec.lua`, delete the block that starts with `local layout = threads.create_message_layout()` and ends with `assert(layout.message_ranges[2].first > layout.message_ranges[1].last, vim.inspect(layout.message_ranges))` (the two boxed `append_formatted_message` calls with `box = true` and every assertion on `boxed`, `saw_reply`, and `layout.message_ranges`). Keep the `plain` block that follows it.

- [ ] **Step 2: Delete the box code**

In `lua/jpr/render/comment_text.lua`:

1. Replace the first three lines (header comment and the `wrap_text` require) with:

```lua
-- Pure rendering of GitHub comment bodies: HTML and Markdown images become
-- readable text, and a body's unclosed code fence can be closed so it never
-- swallows the Markdown that follows it.
```

2. Delete the `pad_display` and `append_segment_rows` local functions and the whole `M.build_box_lines` function with its doc comment.

In `lua/jpr/render/threads/popup_layout.lua`:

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

In `lua/jpr/render/threads/init.lua`, replace the `M.append_formatted_message` wrapper with:

```lua
--- Appends one formatted `message` from `thread` into `layout` as plain popup lines.
function M.append_formatted_message(layout, thread, message)
    return popup_layout.append_formatted_message(M, layout, thread, message)
end
```

- [ ] **Step 3: Verify nothing references the box path**

Run: `grep -rn -e build_box_lines -e append_boxed_message -e message_segments -e "box = true" -e "opts.box" -e append_segment_rows -e pad_display lua tests`
Expected: no output.

- [ ] **Step 4: Run the specs and `just check`**

Run: `XDG_STATE_HOME="$(mktemp -d)" nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua`
Expected: PASS, prints `comment_text_spec: ok`.

Run: `just check`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lua/jpr/render/comment_text.lua lua/jpr/render/threads/popup_layout.lua lua/jpr/render/threads/init.lua tests/lua/comment_text_spec.lua
git commit -m "refactor(render): remove ASCII comment boxes"
```

---

### Task 9: Documentation

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `docs/architecture.md`
- Modify: `docs/decisions.md`
- Modify: `README.md`

- [ ] **Step 1: Update `docs/architecture.md`**

1. In the `jpr.highlights` row, replace `while locking OKLab hue |` with:

```markdown
while locking OKLab hue. It also defines the conversation card groups (`JprCommentCard` -> `NormalFloat`, `JprCommentReplyCard` -> `JprCommentCard`, `JprCommentRail` -> `DiagnosticInfo`, `JprCommentReplyRail` -> `DiagnosticOk`) and derives the `statuscolumn` groups `JprCommentGutter` and `JprCommentReplyGutter` (rail foreground on card background) on every `define_highlights` |
```

2. In the `jpr.render.comment_text` row, replace `` `build_box_lines` draws those rows inside an ASCII box (`_`, `|`) |`` with:

```markdown
`close_unterminated_fence` closes a body's last unclosed code fence so one comment (or the PR description) cannot swallow the Markdown after it |
```

3. In the `jpr.render.threads` row, replace ``reaction pills, and floating popup message layouts. Comment bodies go through `jpr.render.comment_text`. `append_formatted_message` can box a message and indent a reply |`` with:

```markdown
reaction pills, floating popup message layouts, bracket-free local tags (`create_local_tags_from_thread`), and conversation comment cards (`card_layout.lua`, `card_header.lua`, `card_gutter.lua`): Markdown-safe header lines (`@login · time (edited) · tags`, a `name[bot]` login shown as `name (bot)`, `↳ ` on replies), bodies left as Markdown, notes and reactions as inline virtual text on blank card lines, per-line card parts, extmark specs for the card background and rules, and the pure `statuscolumn` rail text. Comment bodies go through `jpr.render.comment_text` |
```

4. In the `jpr.views.conversation` row, replace `inside ASCII boxes, with replies indented under the root comment.` with:

```markdown
as cards, with replies as indented cards under the root comment. Buffer text stays pure Markdown for the reviewer's Markdown renderer; card backgrounds and rules are extmarks, and `jpr.views.conversation.gutter` draws each card's rail through a `statuscolumn` evaluated per screen row, so soft-wrapped rows keep the rail at the card's indent. The card window options (`wrap`, `linebreak`, `breakindent`, `showbreak=NONE`, no numbers, signs, or folds, the `statuscolumn`) are set with `scope = "local"`, which Neovim keeps per buffer in a window, so files and diffs shown later in the main window keep their own.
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

- [ ] **Step 2: Append a decision to `docs/decisions.md`**

Append at the end of the file:

```markdown

## Conversation comments are extmark cards with a `statuscolumn` rail

**Decision.** The Diff summary + Conversation buffer keeps comment bodies as
unmodified Markdown lines. Each message is a card: a real header line
(`@login · time (edited) · tags`, `↳ ` on replies) plus blank spacer, note,
reaction, and bottom-edge lines. Card backgrounds and the top and bottom rules
are extmarks, notes (`syncError`, the recoverable-body hint) and reactions are
inline virtual text on blank lines, and the left rail is a window-local
`statuscolumn` that reads a per-line card map. Replies are cards indented two
cells with their own rail color. The ASCII box (`build_box_lines`) is gone.

**Why.** The box was buffer text in a Markdown buffer: `|` rows parsed as
tables, `____` as thematic breaks, and hard wrapping split lines, so tables and
links inside comments broke. Extmarks are invisible to the parser. An inline
virtual-text rail was validated first, but soft-wrapped rows of an indented
reply showed `showbreak` at column 0, because `breakindent` ignores inline
virtual text and `showbreak` is one value per window. A `statuscolumn` is
evaluated per screen row (`v:virtnum`), so wrapped rows keep the rail at the
card's indent, and with nothing inline in the text area render-markdown's
table borders stay aligned. Header tags are bracket-free buffer text because
end-of-line virtual text is clipped at the window edge and Markdown conceals
`[...]` (a bot's `name[bot]` shows as `name (bot)`).

**Consequences.** Root and reply text start at the same column because the
gutter has one width per window; the reply card's rail, background, and rules
carry the indent. The card options are set with `scope = "local"`, which
Neovim keeps per buffer in a window, so files and diffs shown later in the main
window keep their own. A background-only `CursorLine` is drawn beneath the card
background, so while `cursorline` is set the gutter draws the cursor line's
rail heavy (`┃`, `┎`). A `statuscolumn` item takes one highlight group, so
`JprCommentGutter` and `JprCommentReplyGutter` are derived from the rail and
card groups on every `define_highlights`. A body's (or the PR description's)
unclosed code fence is closed so it cannot swallow later cards.

**Revisit when.** A second frontend draws the conversation, or Neovim lets
`breakindent` count inline virtual text.
```

- [ ] **Step 3: Document the card groups in `README.md`**

Insert this paragraph directly above the `## Statusline` heading (after the paragraph that ends `(such as Termius on iPad).`):

```markdown
PR conversation comment cards use `JprCommentCard` (card background, linked to
`NormalFloat`), `JprCommentReplyCard` (linked to `JprCommentCard`),
`JprCommentRail` (root rail and rules, linked to `DiagnosticInfo`), and
`JprCommentReplyRail` (reply rail, rules, and `↳`, linked to `DiagnosticOk`).
The gutter groups `JprCommentGutter` and `JprCommentReplyGutter` are derived
from them (rail foreground on card background) and recomputed on
`ColorScheme`, so override the four source groups rather than the gutter
groups.

```

- [ ] **Step 4: Verify no em dashes and run `just check`**

Run: `grep -n "$(printf '\342\200\224')" docs/architecture.md docs/decisions.md README.md docs/superpowers/specs/2026-11-30-conversation-comment-cards-design.md docs/superpowers/plans/2026-11-30-conversation-comment-cards.md lua/jpr/render/threads/card_*.lua lua/jpr/views/conversation/*.lua`
Expected: no output.

Run: `just check`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add docs/architecture.md docs/decisions.md README.md
git commit -m "docs: document conversation comment cards and their gutter"
```

---

## Final Review

help-me-pick: bug-hunting-and-code-review L3 (hours=1 cause=unknown material=familiar stakes=low verified=yes)

After Task 9 passes `just check`, run the repository's mandatory completion sequence on `feat/conversation-comment-cards`:

1. **Visual check in the reviewer's Neovim** (render-markdown loaded): open a PR whose conversation has a bot comment with a table, a reply, and a long line, and compare with the target rendering in the spec. Confirm: table borders inside the card, links and bold rendered, wrapped reply rows keep `  │  `, no `[...]` badges, rules reach the window edge, the heavy rail follows the cursor with `cursorline` on, and opening a file from the sidebar afterwards shows its own numbers and signs.
2. **Branch review focus** (from the original base): the six Review Focus items above, plus `statuscolumn` errors (any Lua error in `gutter.render()` repeats on every redraw), extmark specs with `strict = false` on short lines, and `vim.NIL` fields in messages (`syncError`, `updated`, `author`).
3. `/avandar-code-review` across the branch, fix every finding, run `just check`, and commit the review changes.
4. Full `/diff-review` (Initial mode, never walkthrough-only), then copy `.difit/<stem>-walkthrough.md` to `docs/code-walkthroughs/<YYYY-MM-DD>_conversation-comment-cards.md` (the date the review runs) and commit it.
5. Report with the phase status checklist from `CLAUDE.md`, and ask for full-branch human review only once every item before it is checked.

## Follow-ups (out of scope)

- Strip link reference definitions such as Vercel's `[vc]: #...` from rendered comment bodies.
- Replace the footer's `[c]omment` style hint brackets in Markdown buffers, which render-markdown conceals.

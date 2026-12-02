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
local root_header = card_header.create_card_header_from_message({
    author = "alice",
    created = "2026-11-20T00:00:00Z",
    updated = "2026-11-20T00:00:00Z",
})
assert(root_header.text == "@alice · 2026-11-20T00:00:00Z", root_header.text)
assert(find_span_text(root_header, "JprAuthor") == "@alice", vim.inspect(root_header.spans))
assert(find_span_text(root_header, "JprMuted") == " · 2026-11-20T00:00:00Z", vim.inspect(root_header.spans))

local edited_reply = card_header.create_card_header_from_message({
    author = "bob",
    created = "2026-11-20T01:00:00Z",
    updated = "2026-11-20T02:00:00Z",
    sync = "failed",
}, { is_reply = true })
assert(edited_reply.text == "↳ @bob · 2026-11-20T01:00:00Z (edited) · failed", edited_reply.text)
assert(find_span_text(edited_reply, "JprCommentReplyRail") == "↳ ", vim.inspect(edited_reply.spans))
assert(find_span_text(edited_reply, "JprThreadFailed") == "failed", vim.inspect(edited_reply.spans))

for sync_state, tag in pairs({ draft = "draft", queued = "queued", pending = "sending" }) do
    local header = card_header.create_card_header_from_message({ author = "a", created = "c", updated = "c", sync = sync_state })
    assert(header.text == "@a · c · " .. tag, header.text)
    assert(find_span_text(header, "JprThreadDraft") == tag, vim.inspect(header.spans))
end
local published = card_header.create_card_header_from_message({ author = "a", created = "c", updated = "c", sync = "published" })
assert(published.text == "@a · c", "published messages carry no sync tag: " .. published.text)

-- Local tags and bot logins: no square brackets ever reach the Markdown buffer.
local local_header = card_header.create_card_header_from_message(
    { author = "claude", created = "c", updated = "c" },
    { local_tags = { "local · unsent", "promoted" } }
)
assert(local_header.text == "@claude · c · local · unsent · promoted", local_header.text)
local local_spans = vim.tbl_filter(function(span)
    return span.group == "JprThreadLocal"
end, local_header.spans)
assert(#local_spans == 2, vim.inspect(local_header.spans))
local bot_header = card_header.create_card_header_from_message({ author = "vercel[bot]", created = "c", updated = "c" })
assert(bot_header.text == "@vercel (bot) · c", "a bot login shows as `name (bot)`, never in square brackets: " .. bot_header.text)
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
assert(card_gutter.build_gutter_text(root_top, { virtnum = 0 }):find("%#JprCommentGutter#", 1, true), "root rail on the card background")
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#JprCommentReplyGutter#", 1, true), "reply inner rows draw the rail on the reply card background")
assert(card_gutter.build_gutter_text(reply_bottom, { virtnum = 0 }):find("%#JprCommentReplyRail#", 1, true), "bottom edge has no card background")
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#Normal#  ", 1, true) == 1, "reply indent stays outside the card")

-- Reply indent chunks: the last two prefix cells, drawn inline on first rows.
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("top"), { "─ ", "JprCommentReplyGutter" }), "header continues the top edge")
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("inner"), { "  ", "JprCommentReplyCardLine" }), "inner lines get card padding")
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("bottom"), { "──", "JprCommentReplyRail" }), "bottom edge continues")

-- Card layout: Markdown lines, card parts, chrome specs, and ranges.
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
        expected_group = line_number >= 11 and "JprCommentReplyCardLine" or "JprCommentCardLine"
    end
    assert(find_line_hl_group(layout, line_number) == expected_group, line_number .. ": card background")
end

local rule = string.rep("─", 30)
assert(vim.deep_equal(find_virt_chunks(layout, 1, "eol"), { { rule, "JprCommentGutter" } }), vim.inspect(find_specs(layout, 1)))
assert(vim.deep_equal(find_virt_chunks(layout, 11, "eol"), { { rule, "JprCommentReplyGutter" } }), vim.inspect(find_specs(layout, 11)))
assert(vim.deep_equal(find_virt_chunks(layout, 10, "overlay"), { { rule, "JprCommentRail" } }), vim.inspect(find_specs(layout, 10)))
assert(vim.deep_equal(find_virt_chunks(layout, 17, "overlay"), { { rule, "JprCommentReplyRail" } }), vim.inspect(find_specs(layout, 17)))
assert(find_virt_chunks(layout, 1, "inline") == nil and find_virt_chunks(layout, 3, "inline") == nil, "root lines get no indent chunk")
assert(vim.deep_equal(find_virt_chunks(layout, 9, "inline"), { { "👍 2*", "JprReactionActive" } }), vim.inspect(find_specs(layout, 9)))
local reply_header_chunks, inline_priority = find_virt_chunks(layout, 11, "inline")
assert(vim.deep_equal(reply_header_chunks, { { "─ ", "JprCommentReplyGutter" } }) and inline_priority == 0, vim.inspect(find_specs(layout, 11)))
assert(
    vim.deep_equal(find_virt_chunks(layout, 12, "inline"), { { "  ", "JprCommentReplyCardLine" }, { "error: rate limited", "JprError" } }),
    vim.inspect(find_specs(layout, 12))
)
assert(
    vim.deep_equal(find_virt_chunks(layout, 13, "inline"), { { "  ", "JprCommentReplyCardLine" }, { recover_note, "JprThreadDraft" } }),
    vim.inspect(find_specs(layout, 13))
)
assert(vim.deep_equal(find_virt_chunks(layout, 15, "inline"), { { "  ", "JprCommentReplyCardLine" } }), "reply body lines are indented")
assert(vim.deep_equal(find_virt_chunks(layout, 17, "inline"), { { "──", "JprCommentReplyRail" } }), "the reply bottom edge continues")
assert(has_highlight(layout, 1, "JprAuthor") and has_highlight(layout, 11, "JprThreadFailed"), vim.inspect(layout.highlights))
assert(has_highlight(layout, 1, "JprMuted") and has_highlight(layout, 11, "JprAuthor"), "header spans keep their groups: " .. vim.inspect(layout.highlights))
for _, spec in ipairs(layout.extmarks) do
    assert(spec.col == 0, "every card extmark starts at column 0: " .. vim.inspect(spec))
    if spec.opts.line_hl_group then
        assert(spec.opts.priority == 10, "the card background has priority 10: " .. vim.inspect(spec))
    end
end
local reply_author_span = nil
for _, highlight in ipairs(layout.highlights) do
    if highlight.line == 10 and highlight.group == "JprAuthor" then
        reply_author_span = highlight
    end
end
assert(
    reply_author_span ~= nil and reply_author_span.col_start == #"↳ " and reply_author_span.col_end == #"↳ @pablo",
    "the reply author span covers @pablo after the arrow: " .. vim.inspect(reply_author_span)
)
local root_error_layout = threads.create_message_layout()
threads.append_card_message(
    root_error_layout,
    card_thread,
    { id = "M8", author = "a", created = "c", updated = "c", body = "", syncError = "rate\nlimited" },
    { rule_width = 8 }
)
assert(
    vim.deep_equal(find_virt_chunks(root_error_layout, 2, "inline"), { { "error: rate limited", "JprError" } }),
    "a root card's sync error has no indent chunk: " .. vim.inspect(find_specs(root_error_layout, 2))
)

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

-- An unclosed raw HTML block is closed inside its card, and in the PR description.
local raw_layout = threads.create_message_layout()
threads.append_card_message(raw_layout, card_thread, { id = "M7", author = "a", created = "c", updated = "c", body = "<pre>\nraw text" }, { rule_width = 8 })
assert(vim.deep_equal(raw_layout.lines, { "@a · c", "", "<pre>", "raw text", "</pre>", "", "" }), vim.inspect(raw_layout.lines))
local conversation_layout = require("jpr.views.conversation.layout")
local description_layout = conversation_layout.create_layout_from_threads({
    mode = "pr",
    number = 7,
    view = { pr = { number = 7, title = "Raw", body = "intro\n<style>\na {}" }, files = {}, viewedCount = 0 },
}, {}, { rule_width = 8 })
local style_line = nil
for line_number, line in ipairs(description_layout.lines) do
    if line == "a {}" then
        style_line = line_number
    end
end
assert(style_line ~= nil and description_layout.lines[style_line + 1] == "</style>", vim.inspect(description_layout.lines))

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
local table_body = "Intro\n| a | b |\n| - | - |\n| 1 | 2 |"
local table_layout = threads.create_message_layout()
threads.append_card_message(table_layout, card_thread, { id = "M10", author = "b", created = "c", updated = "c", body = table_body }, { rule_width = 8 })
threads.append_card_message(
    table_layout,
    card_thread,
    { id = "M11", author = "c", created = "c", updated = "c", body = table_body },
    { is_reply = true, rule_width = 8, text_width = 40 }
)
assert(vim.deep_equal(table_layout.lines, {
    "@b · c", "", "Intro", "| a | b |", "| - | - |", "| 1 | 2 |", "", "",
    "↳ @c · c", "", "Intro", "", "| a | b |", "| - | - |", "| 1 | 2 |", "", "",
}), "a reply table gets a real blank line above it for its top border: " .. vim.inspect(table_layout.lines))
local unmeasured_layout = threads.create_message_layout()
threads.append_card_message(
    unmeasured_layout,
    card_thread,
    { id = "M9", author = "c", created = "c", updated = "c", body = long_body },
    { is_reply = true, rule_width = 8 }
)
assert(
    vim.deep_equal(unmeasured_layout.lines, { "↳ @c · c", "", long_body, "", "" }),
    "a reply with no text width is not reflowed: " .. vim.inspect(unmeasured_layout.lines)
)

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

print("comment_cards_spec: ok")

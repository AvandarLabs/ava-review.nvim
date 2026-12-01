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
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#JprCommentReplyGutter#", 1, true), "reply rail group")
assert(card_gutter.build_gutter_text(reply_bottom, { virtnum = 0 }):find("%#JprCommentReplyRail#", 1, true), "bottom edge has no card background")
assert(card_gutter.build_gutter_text(reply_inner, { virtnum = 0 }):find("%#Normal#  ", 1, true) == 1, "reply indent stays outside the card")
assert(vim.deep_equal(card_gutter.pick_card_groups(true), { card = "JprCommentReplyCard", gutter = "JprCommentReplyGutter", rail = "JprCommentReplyRail" }), "reply groups")

-- Reply indent chunks: the last two prefix cells, drawn inline on first rows.
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("top"), { "─ ", "JprCommentReplyGutter" }), "header continues the top edge")
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("inner"), { "  ", "JprCommentReplyCard" }), "inner lines get card padding")
assert(vim.deep_equal(card_gutter.create_reply_indent_chunk("bottom"), { "──", "JprCommentReplyRail" }), "bottom edge continues")

print("comment_cards_spec: ok")

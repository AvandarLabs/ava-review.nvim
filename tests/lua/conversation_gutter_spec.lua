local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

require("ava-review.highlights").define_highlights()
local gutter = require("ava-review.views.conversation.gutter")
local card_gutter = require("ava-review.render.threads.card_gutter")

local function find_line_number(lines, text)
    for line_number, line in ipairs(lines) do
        if line == text then
            return line_number
        end
    end
    return nil
end

-- Global window values a file buffer gets; the card options must not leak into them.
vim.o.number = true
vim.o.signcolumn = "yes"

local function evaluate_gutter(window, line_number)
    return vim.api.nvim_eval_statusline(gutter.STATUSCOLUMN, {
        winid = window,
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
local gutter_window = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_width(gutter_window, 40)
local conversation_buffer = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(conversation_buffer, 0, -1, false, {
    "Conversation (2 comments)", "@alice · c", "", "root body", "", "", "↳ @bob · c", "", "reply body", "", "",
})
vim.api.nvim_win_set_buf(gutter_window, conversation_buffer)
gutter.apply_window_options(gutter_window)
gutter.attach(conversation_buffer, {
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
assert(vim.wo[gutter_window].statuscolumn == gutter.STATUSCOLUMN, vim.wo[gutter_window].statuscolumn)
assert(vim.wo[gutter_window].wrap and vim.wo[gutter_window].linebreak and vim.wo[gutter_window].breakindent, "soft wrap at word boundaries")
assert(vim.wo[gutter_window].showbreak == "NONE", "no showbreak mark after the rail: " .. vim.wo[gutter_window].showbreak)
assert(not vim.wo[gutter_window].number and not vim.wo[gutter_window].relativenumber, "no line numbers beside the cards")
assert(vim.wo[gutter_window].signcolumn == "no" and vim.wo[gutter_window].foldcolumn == "0", "the gutter is exactly five cells")
assert(not vim.wo[gutter_window].scrollbind and not vim.wo[gutter_window].cursorbind, "not bound to a diff split")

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
    local evaluated = evaluate_gutter(gutter_window, line_number)
    assert(evaluated.str == expected, line_number .. ": [" .. evaluated.str .. "]")
    assert(evaluated.width == 5, line_number .. ": width " .. evaluated.width)
end
assert(has_group(evaluate_gutter(gutter_window, 2), "AvaReviewCommentGutter"), "root rail draws on the card background")
assert(has_group(evaluate_gutter(gutter_window, 9), "AvaReviewCommentReplyGutter"), "reply rail uses the reply gutter group")
assert(has_group(evaluate_gutter(gutter_window, 11), "AvaReviewCommentReplyRail"), "reply bottom edge uses the reply rail group")

-- Cursor marker: a heavy rail on the cursor line, only while 'cursorline' is set.
vim.api.nvim_win_set_cursor(gutter_window, { 4, 0 })
assert(evaluate_gutter(gutter_window, 4).str == "│    ", "no marker without cursorline")
vim.api.nvim_set_option_value("cursorline", true, { win = gutter_window, scope = "local" })
assert(evaluate_gutter(gutter_window, 4).str == "┃    ", evaluate_gutter(gutter_window, 4).str)
vim.api.nvim_win_set_cursor(gutter_window, { 7, 0 })
assert(evaluate_gutter(gutter_window, 7).str == "  ┎─ ", evaluate_gutter(gutter_window, 7).str)
assert(evaluate_gutter(gutter_window, 4).str == "│    ", "the marker follows the cursor")
vim.api.nvim_set_option_value("cursorline", false, { win = gutter_window, scope = "local" })

-- A gone window or a detached buffer draws a blank gutter.
vim.g.statusline_winid = 999999
assert(gutter.render() == "%#Normal#     ", gutter.render())
gutter.detach(conversation_buffer)
assert(evaluate_gutter(gutter_window, 2).str == "     ", "a detached buffer draws blank gutters")

-- Options stay with the conversation buffer: another buffer in the window keeps its own.
local file_buffer = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(gutter_window, file_buffer)
assert(vim.wo[gutter_window].statuscolumn == "", "no card gutter on other buffers: " .. vim.wo[gutter_window].statuscolumn)
assert(vim.wo[gutter_window].number and vim.wo[gutter_window].signcolumn == "yes", "other buffers keep their numbers and signs")
assert(vim.wo[gutter_window].showbreak == "" and not vim.wo[gutter_window].linebreak, "other buffers keep their wrap options")
vim.api.nvim_win_set_buf(gutter_window, conversation_buffer)
assert(vim.wo[gutter_window].statuscolumn == gutter.STATUSCOLUMN, "the card gutter returns with the conversation buffer")

-- An `:edit`-style switch in the same window keeps the card options local too.
local edited_path = vim.fn.tempname() .. ".txt"
vim.fn.writefile({ "plain file" }, edited_path)
vim.api.nvim_set_current_win(gutter_window)
vim.cmd.edit(vim.fn.fnameescape(edited_path))
assert(vim.api.nvim_win_get_buf(gutter_window) ~= conversation_buffer, ":edit replaced the conversation buffer")
assert(vim.wo[gutter_window].statuscolumn == "", ":edit does not inherit the card gutter: " .. vim.wo[gutter_window].statuscolumn)
assert(vim.wo[gutter_window].number and vim.wo[gutter_window].signcolumn == "yes", ":edit keeps numbers and signs")
assert(vim.wo[gutter_window].showbreak == "" and not vim.wo[gutter_window].linebreak, ":edit keeps its wrap options")
vim.cmd.buffer(conversation_buffer)
assert(vim.wo[gutter_window].statuscolumn == gutter.STATUSCOLUMN, "the card gutter returns after :buffer")

-- Painted conversations in a 40-column window: cards, nested reply cards, and edges.
local layout_module = require("ava-review.views.conversation.layout")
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
    local card_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(gutter_window, card_buffer)
    vim.api.nvim_win_set_width(gutter_window, window_width)
    gutter.apply_window_options(gutter_window)
    local thread = { id = "T", origin = "github", anchor = { kind = "pr", side = "RIGHT" }, state = "open", messages = messages }
    local card_layout = layout_module.create_layout_from_threads(session_stub, { thread }, { rule_width = 200 })
    layout_module.paint_buffer(card_buffer, card_layout)
    vim.fn.winrestview({ lnum = card_layout.conversation_start_line, topline = card_layout.conversation_start_line })
    vim.cmd("redraw")
    assert(vim.fn.getwininfo(gutter_window)[1].textoff == 5, "the conversation gutter is five cells: " .. vim.fn.getwininfo(gutter_window)[1].textoff)
    local top_row, left_column = unpack(vim.fn.win_screenpos(gutter_window))
    local rows = {}
    for row = 1, vim.api.nvim_win_get_height(gutter_window) do
        local cells = {}
        for column = left_column, left_column + window_width - 1 do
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
assert(find_screen_row(rows, "  ╭─ ↳ @bob · 2026-11-20T00:00:00Z"), "reply header beside its nested top corner:\n" .. screen_text)
local reply_body_row = find_screen_row(rows, "  │  Reply body")
assert(reply_body_row, "reply text starts at the root text column, beside its nested rail:\n" .. screen_text)
assert(
    vim.fn.strcharpart(rows[root_body_row], card_gutter.GUTTER_WIDTH, 4) == "Root"
        and vim.fn.strcharpart(rows[reply_body_row], card_gutter.GUTTER_WIDTH, 5) == "Reply",
    "root and reply text start at the same column:\n" .. screen_text
)
assert(
    rows[reply_body_row + 1]:match("^  │  %S") and not rows[reply_body_row + 1]:find("Reply", 1, true),
    "a soft-wrapped reply row keeps the nested rail and the text column:\n" .. screen_text
)
assert(find_screen_row(rows, "╰" .. string.rep("─", window_width - 1)), "root bottom edge reaches the window edge:\n" .. screen_text)
assert(find_screen_row(rows, "  ╰" .. string.rep("─", window_width - 3)), "reply bottom edge starts under the nested rail:\n" .. screen_text)
assert(not screen_text:find("____", 1, true), "no ASCII box rules:\n" .. screen_text)

-- Painted card lines use the background-only line groups, never the source
-- card group, whose foreground would cover the header's author and date.
vim.api.nvim_set_hl(0, "AvaReviewCommentCard", { fg = 0xffffff, bg = 0x2c323c })
require("ava-review.highlights").define_highlights()
local painted_groups = {}
local card_extmarks = vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(gutter_window), -1, 0, -1, { details = true })
for _, extmark in ipairs(card_extmarks) do
    local details = extmark[4]
    if details.line_hl_group then
        painted_groups[details.line_hl_group] = true
    end
end
assert(
    vim.deep_equal(painted_groups, { AvaReviewCommentCardLine = true, AvaReviewCommentReplyCardLine = true }),
    "card lines are painted with the line groups: " .. vim.inspect(painted_groups)
)
for group_name in pairs(painted_groups) do
    local painted = vim.api.nvim_get_hl(0, { name = group_name, link = false })
    assert(painted.fg == nil and painted.bg == 0x2c323c, group_name .. " has the card background and no foreground: " .. vim.inspect(painted))
end

-- Reply bodies stay as written: no reflow and no blank line before a table, and
-- every wrapped row of a long token, quote, or table row keeps its alignment.
local long_token = "https://example.com/" .. string.rep("segment/", 6)
local long_quote = "> A long quote that wraps and stays aligned on every screen row."
local reply_body = "see " .. long_token .. " ok\n" .. long_quote .. "\n| Check | State |\n| - | - |\n| CI | green |"
rows = paint_and_read_rows({
    create_message("M_ROOT2", "alice", "Root."),
    create_message("M_REPLY2", "carol", reply_body),
})
screen_text = table.concat(rows, "\n")
local buffer_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(gutter_window), 0, -1, false)
local body_line_number = find_line_number(buffer_lines, "see " .. long_token .. " ok")
assert(body_line_number, "the reply's long line is not reflowed:\n" .. table.concat(buffer_lines, "\n"))
assert(
    buffer_lines[body_line_number + 1] == long_quote and buffer_lines[body_line_number + 2] == "| Check | State |",
    "no blank line is added before a reply table:\n" .. table.concat(buffer_lines, "\n")
)
local token_row = find_screen_row(rows, "  │  see https://example.com/")
assert(token_row, "the long reply line starts at the text column:\n" .. screen_text)
assert(rows[token_row + 1]:match("^  │  %S"), "its wrapped row keeps the text column:\n" .. screen_text)
local quote_row = find_screen_row(rows, "  │  > A long quote")
assert(quote_row and rows[quote_row + 1]:match("^  │  %S"), "a wrapped quote keeps the text column:\n" .. screen_text)
assert(find_screen_row(rows, "  │  | Check | State |"), "a reply table starts at the text column:\n" .. screen_text)

print("conversation_gutter_spec: ok")

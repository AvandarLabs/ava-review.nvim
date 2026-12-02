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
assert(has_group(evaluate_gutter(win, 2), "JprCommentGutter"), "root rail draws on the card background")
assert(has_group(evaluate_gutter(win, 9), "JprCommentReplyGutter"), "reply rail uses the reply gutter group")
assert(has_group(evaluate_gutter(win, 11), "JprCommentReplyRail"), "reply bottom edge uses the reply rail group")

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

-- An `:edit`-style switch in the same window keeps the card options local too.
local edited_path = vim.fn.tempname() .. ".txt"
vim.fn.writefile({ "plain file" }, edited_path)
vim.api.nvim_set_current_win(win)
vim.cmd.edit(vim.fn.fnameescape(edited_path))
assert(vim.api.nvim_win_get_buf(win) ~= buf, ":edit replaced the conversation buffer")
assert(vim.wo[win].statuscolumn == "", ":edit does not inherit the card gutter: " .. vim.wo[win].statuscolumn)
assert(vim.wo[win].number and vim.wo[win].signcolumn == "yes", ":edit keeps numbers and signs")
assert(vim.wo[win].showbreak == "" and not vim.wo[win].linebreak, ":edit keeps its wrap options")
vim.cmd.buffer(buf)
assert(vim.wo[win].statuscolumn == gutter.STATUSCOLUMN, "the card gutter returns after :buffer")

-- The text width prefers the current window when it shows the buffer.
vim.api.nvim_set_current_win(win)
vim.cmd("vsplit")
local other_win = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_width(other_win, 20)
assert(vim.api.nvim_win_get_width(other_win) ~= vim.api.nvim_win_get_width(win), "the two windows differ in width")
for _, current_win in ipairs({ other_win, win, other_win }) do
    vim.api.nvim_set_current_win(current_win)
    local expected_width = vim.api.nvim_win_get_width(current_win) - 5
    assert(gutter.measure_text_width(buf) == expected_width, "current window text width: " .. tostring(gutter.measure_text_width(buf)))
end
vim.api.nvim_set_current_win(win)
vim.api.nvim_win_close(other_win, true)

-- Otherwise the text width prefers a window in the current tab page over one in another tab.
local first_tab_win = win
vim.cmd("tabnew")
local scratch_win = vim.api.nvim_get_current_win()
assert(gutter.measure_text_width(buf) == 35, "no window in this tab, so the other tab's: " .. tostring(gutter.measure_text_width(buf)))
-- A floating window in the current tab showing the buffer is not measured.
local float_win = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 30, height = 5 })
assert(gutter.measure_text_width(buf) == 35, "floats are skipped: " .. tostring(gutter.measure_text_width(buf)))
vim.api.nvim_win_close(float_win, true)
vim.cmd("split")
local second_tab_win = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_buf(second_tab_win, buf)
vim.api.nvim_set_current_win(scratch_win)
assert(vim.api.nvim_win_get_buf(scratch_win) ~= buf, "the current window does not show the buffer")
assert(vim.api.nvim_win_get_width(second_tab_win) ~= vim.api.nvim_win_get_width(first_tab_win), "the two tabs' windows differ in width")
local expected_tab_width = vim.api.nvim_win_get_width(second_tab_win) - 5
assert(gutter.measure_text_width(buf) == expected_tab_width, "current tab text width: " .. tostring(gutter.measure_text_width(buf)))
vim.cmd("tabclose")
vim.api.nvim_set_current_win(win)

-- Painted conversations in a 40-column window: cards, indented replies, and edges.
local layout_mod = require("jpr.views.conversation.layout")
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
    assert(vim.fn.getwininfo(win)[1].textoff == 5, "the conversation gutter is five cells: " .. vim.fn.getwininfo(win)[1].textoff)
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

-- Painted card lines use the background-only line groups, never the source
-- card group, whose foreground would cover the header's author and date.
vim.api.nvim_set_hl(0, "JprCommentCard", { fg = 0xffffff, bg = 0x2c323c })
require("jpr.highlights").define_highlights()
local painted_groups = {}
local card_extmarks = vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(win), -1, 0, -1, { details = true })
for _, extmark in ipairs(card_extmarks) do
    local details = extmark[4]
    if details.line_hl_group then
        painted_groups[details.line_hl_group] = true
    end
end
assert(
    vim.deep_equal(painted_groups, { JprCommentCardLine = true, JprCommentReplyCardLine = true }),
    "card lines are painted with the line groups: " .. vim.inspect(painted_groups)
)
for group_name in pairs(painted_groups) do
    local painted = vim.api.nvim_get_hl(0, { name = group_name, link = false })
    assert(painted.fg == nil and painted.bg == 0x2c323c, group_name .. " has the card background and no foreground: " .. vim.inspect(painted))
end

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

print("conversation_gutter_spec: ok")

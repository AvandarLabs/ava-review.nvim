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

print("conversation_gutter_spec: ok")

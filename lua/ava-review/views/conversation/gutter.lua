-- The PR conversation buffer's card gutter: a window-local 'statuscolumn'
-- that draws each comment card's rail from the painted layout's card lines,
-- and the window options the card view needs, local to the conversation
-- buffer so files and diffs shown later in the same window keep their own.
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

local card_lines_by_buffer = {}

--- Remembers `card_lines` (1-based line number to `{ part, is_reply }`) for `buffer_id`.
function M.attach(buffer_id, card_lines)
    card_lines_by_buffer[buffer_id] = card_lines
end

--- Forgets `buffer_id`'s card lines once the buffer is wiped.
function M.detach(buffer_id)
    card_lines_by_buffer[buffer_id] = nil
end

local function is_cursor_line(window_id, line_number)
    return vim.api.nvim_get_option_value("cursorline", { win = window_id })
        and vim.api.nvim_win_get_cursor(window_id)[1] == line_number
end

--- Evaluates the gutter for the screen row being drawn (`v:lnum`, `v:virtnum`)
--- in `g:statusline_winid`, or a blank gutter when that window is gone.
function M.render()
    local window_id = vim.g.statusline_winid
    if type(window_id) ~= "number" or not vim.api.nvim_win_is_valid(window_id) then
        return card_gutter.build_gutter_text(nil)
    end
    local card_lines = card_lines_by_buffer[vim.api.nvim_win_get_buf(window_id)] or {}
    local line_number = vim.v.lnum
    return card_gutter.build_gutter_text(card_lines[line_number], {
        virtnum = vim.v.virtnum,
        is_cursor_line = is_cursor_line(window_id, line_number),
    })
end

--- Sets the card view's options on `window_id` with `scope = "local"`, which
--- Neovim keeps per buffer in a window, so call it after the conversation
--- buffer is shown in `window_id`.
function M.apply_window_options(window_id)
    for name, value in pairs(WINDOW_OPTIONS) do
        vim.api.nvim_set_option_value(name, value, { win = window_id, scope = "local" })
    end
end

return M

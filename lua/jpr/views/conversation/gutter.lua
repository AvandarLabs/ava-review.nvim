-- The PR conversation buffer's card gutter: a window-local 'statuscolumn'
-- that draws each comment card's rail from the painted layout's card lines,
-- the text width reply reflow uses, and the window options the card view
-- needs, local to the conversation buffer so files and diffs shown later in
-- the same window keep their own.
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
    return vim.api.nvim_get_option_value("cursorline", { win = win })
        and vim.api.nvim_win_get_cursor(win)[1] == line_number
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

--- The window showing `buf` that sets its text width: the current window when
--- it shows `buf`, then a non-floating window in the current tab page, then
--- any window, or nil when no window shows it.
local function find_measured_window(buf)
    local current_win = vim.api.nvim_get_current_win()
    if vim.api.nvim_win_get_buf(current_win) == buf then
        return current_win
    end
    for _, tab_win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local is_floating = vim.api.nvim_win_get_config(tab_win).relative ~= ""
        if not is_floating and vim.api.nvim_win_get_buf(tab_win) == buf then
            return tab_win
        end
    end
    return vim.fn.win_findbuf(buf)[1]
end

--- The text width (window width minus the gutter) of the window that
--- `find_measured_window` picks for `buf`, or nil when no window shows it.
function M.measure_text_width(buf)
    local win = find_measured_window(buf)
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

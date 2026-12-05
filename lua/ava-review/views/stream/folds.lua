-- Foldtext, fold-option save/restore, and synchronized split fold toggling
-- for the full branch diff stream.
local M = {}

local STREAM_FOLD_OPTIONS = { "foldtext", "fillchars", "foldminlines" }

--- Virtual-text foldtext for collapsed files: renders only the sanitized file
--- header line with a collapsed `▸` indicator in `AvaReviewFileHeader` and no banner.
function M.foldtext()
    local line_text = vim.fn.getline(vim.v.foldstart)
    local collapsed_line = line_text:gsub("^▾", "▸")
    return { { vim.fn.strtrans(collapsed_line), "AvaReviewFileHeader" } }
end

local function merge_fold_fillchars(existing)
    local kept = {}
    for _, entry in ipairs(vim.split(tostring(existing or ""), ",", { plain = true, trimempty = true })) do
        if not vim.startswith(entry, "fold:") then
            kept[#kept + 1] = entry
        end
    end
    kept[#kept + 1] = "fold: "
    return table.concat(kept, ",")
end

--- Saves and applies window-local fold display options for stream window `window`.
function M.apply_window_fold_options(window)
    if type(vim.w[window].ava_review_stream_fold_opts) ~= "table" then
        local saved = {}
        for _, name in ipairs(STREAM_FOLD_OPTIONS) do
            saved[name] = vim.api.nvim_get_option_value(name, { win = window, scope = "local" })
        end
        vim.w[window].ava_review_stream_fold_opts = saved
    end
    vim.api.nvim_set_option_value("foldmethod", "manual", { win = window, scope = "local" })
    vim.api.nvim_set_option_value("foldenable", true, { win = window, scope = "local" })
    vim.api.nvim_set_option_value("foldminlines", 0, { win = window, scope = "local" })
    vim.api.nvim_set_option_value("foldtext", "v:lua.require('ava-review.views.stream').foldtext()", { win = window, scope = "local" })
    vim.api.nvim_set_option_value("fillchars", merge_fold_fillchars(vim.w[window].ava_review_stream_fold_opts.fillchars), { win = window, scope = "local" })
end

--- Restores window-local fold display options saved by `apply_window_fold_options`
--- so real files opened in the main window inherit no stream fold styling.
function M.restore_window_fold_options(window)
    if not window or not vim.api.nvim_win_is_valid(window) then
        return
    end
    local saved = vim.w[window].ava_review_stream_fold_opts
    if type(saved) ~= "table" then
        return
    end
    vim.w[window].ava_review_stream_fold_opts = nil
    for _, name in ipairs(STREAM_FOLD_OPTIONS) do
        vim.api.nvim_set_option_value(name, saved[name], { win = window, scope = "local" })
    end
end

local function find_tab_window_for_buffer(session, target_buffer)
    if not target_buffer or not vim.api.nvim_buf_is_valid(target_buffer) then
        return nil
    end
    local candidate_windows = vim.fn.win_findbuf(target_buffer)
    if session and session.tab and vim.api.nvim_tabpage_is_valid(session.tab) then
        for _, candidate_window in ipairs(candidate_windows) do
            if vim.api.nvim_win_get_tabpage(candidate_window) == session.tab then
                return candidate_window
            end
        end
    end
    return candidate_windows[1]
end

--- Executes manual fold command `command` (`zo`, `zc`, or `za`) at the cursor
--- line, keeping both split stream panes synchronized when split.
function M.toggle_fold(session, command)
    local current_window = vim.api.nvim_get_current_win()
    local cursor_line = vim.api.nvim_win_get_cursor(current_window)[1]
    local state = session and session.stream
    local windows = { current_window }
    if state and state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
        local main_buffer = state.buffers and state.buffers.main
        local main_window = find_tab_window_for_buffer(session, main_buffer)
        if current_window == main_window then
            windows[#windows + 1] = state.left_win
        elseif current_window == state.left_win and main_window and vim.api.nvim_win_is_valid(main_window) then
            windows[#windows + 1] = main_window
        end
    end
    for _, window in ipairs(windows) do
        vim.api.nvim_win_call(window, function()
            local max_line = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(window))
            pcall(vim.api.nvim_win_set_cursor, window, { math.max(1, math.min(cursor_line, max_line)), 0 })
            vim.cmd("silent! normal! " .. command)
        end)
    end
    if #windows > 1 then
        vim.api.nvim_win_call(current_window, function()
            vim.cmd("syncbind")
        end)
    end
end

--- Creates manual fold ranges for all foldable files in `window`, opening entries
--- with `closed == false` while preserving the window's view across redraws.
function M.set_folds(window, folds)
    vim.api.nvim_win_call(window, function()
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

return M

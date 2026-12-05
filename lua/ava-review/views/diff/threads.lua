-- Signcolumn management and in-place thread redrawing for diff windows (`ava-review.views.diff`).
local M = {}

--- Ensures `window` displays a sign column while `has_threads` is true.
function M.set_window_signcolumn(session, window, has_threads)
    if not session.diff then
        return
    end
    if not vim.api.nvim_win_is_valid(window) then
        session.diff.saved_signcolumn[window] = nil
        return
    end
    if has_threads then
        if session.diff.saved_signcolumn[window] == nil then
            session.diff.saved_signcolumn[window] = vim.api.nvim_get_option_value("signcolumn", { win = window, scope = "local" })
        end
        vim.api.nvim_set_option_value("signcolumn", "yes", { win = window, scope = "local" })
    elseif session.diff.saved_signcolumn[window] ~= nil then
        vim.api.nvim_set_option_value("signcolumn", session.diff.saved_signcolumn[window], { win = window, scope = "local" })
        session.diff.saved_signcolumn[window] = nil
    end
end

--- Draws threads for unified mode on `buffer` and updates `window`'s signcolumn.
function M.draw_unified_threads(session, window, buffer, diff)
    require("ava-review.views.threads").draw_on_buffer(session, buffer, diff.threads)
    local list = session.buf_threads and session.buf_threads[buffer]
    M.set_window_signcolumn(session, window, list ~= nil and #list > 0)
end

--- Draws threads for split mode on `base_buffer` and `buffer` and updates both signcolumns.
function M.draw_split_threads(session, base_window, window, base_buffer, buffer, diff)
    require("ava-review.views.threads").draw_split(session, base_buffer, buffer, diff)
    local base_list = session.buf_threads and session.buf_threads[base_buffer]
    local file_list = session.buf_threads and session.buf_threads[buffer]
    M.set_window_signcolumn(session, base_window, base_list ~= nil and #base_list > 0)
    M.set_window_signcolumn(session, window, file_list ~= nil and #file_list > 0)
end

--- Attaches `redraw_threads` onto `diff_module`.
function M.attach(diff_module, is_current)
    --- Refreshes thread marks on a drawn diff window without tearing down split windows.
    local function redraw_window_threads(session, window, applied)
        if not is_current(session, window, applied) then
            return
        end
        local path = diff_module.buffer_to_changed_path(session, applied.buf)
        if not path then
            return
        end
        require("ava-review.session").request(session, "fileDiff", { path = path }, function(diff)
            if not is_current(session, window, applied) or type(diff) ~= "table" or diff.binary then
                return
            end
            if applied.mode == "unified" then
                return M.draw_unified_threads(session, window, applied.buf, diff)
            end
            local base_split = session.diff.splits[window]
            if base_split and vim.api.nvim_win_is_valid(base_split.base_win) and vim.api.nvim_buf_is_valid(base_split.base_buf) then
                return M.draw_split_threads(session, base_split.base_win, window, base_split.base_buf, applied.buf, diff)
            end
            diff_module.clear(session, window)
            if vim.api.nvim_win_is_valid(window) then
                diff_module.apply(session, window)
            end
        end)
    end

    --- Redraws threads on every drawn diff window in `session` without tearing
    --- down existing split windows.
    function diff_module.redraw_threads(session)
        if not session.diff or not session.client then
            return
        end
        local targets = {}
        for window, applied in pairs(session.diff.applied) do
            targets[#targets + 1] = { win = window, applied = applied }
        end
        for _, target in ipairs(targets) do
            redraw_window_threads(session, target.win, target.applied)
        end
    end
end

return M

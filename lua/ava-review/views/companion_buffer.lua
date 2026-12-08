-- Read-only scratch windows shared by the companion views.
local main_window = require("ava-review.views.main_window")
local M = {}

--- Creates a review-only scratch buffer with local close and help actions.
function M.create_buffer(name, close)
    local buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buffer, name)
    local options = vim.bo[buffer]
    options.buftype = "nofile"
    options.bufhidden = "hide"
    options.swapfile = false
    options.modeline = false
    options.filetype = "markdown"
    options.readonly = true
    options.modifiable = false
    vim.keymap.set("n", "q", close, { buffer = buffer, silent = true })
    vim.keymap.set("n", "?", function()
        require("ava-review.views.cheatsheet").open()
    end, { buffer = buffer, silent = true })
    return buffer
end

--- Shows a companion buffer in a review editor window.
function M.show(session, buffer, options)
    local window = options.win or main_window.find(session)
    local stream = session.stream
    if stream and stream.buffers and vim.api.nvim_win_get_buf(window) == stream.buffers.main then
        require("ava-review.views.stream").close_left_window(session)
    end
    require("ava-review.views.diff").clear(session, window)
    vim.api.nvim_win_set_buf(window, buffer)
    if options.focus ~= false then
        vim.api.nvim_set_current_win(window)
    end
    return window
end

--- Repaints lines without making an editable file buffer.
function M.set_lines(buffer, lines, has_end_of_line)
    local options = vim.bo[buffer]
    options.modifiable = true
    options.readonly = false
    vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
    options.endofline = has_end_of_line == true
    options.modified = false
    options.readonly = true
    options.modifiable = false
end

--- Closes a companion buffer without closing its windows.
function M.close(buffer)
    if not vim.api.nvim_buf_is_valid(buffer) then
        return
    end
    main_window.release_windows(buffer)
    pcall(vim.api.nvim_buf_delete, buffer, { force = true })
end

return M

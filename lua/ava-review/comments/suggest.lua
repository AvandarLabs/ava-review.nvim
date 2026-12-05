-- `:AvaReview suggest`: turns the reviewer's edit at the cursor line into a
-- GitHub `suggestion` draft comment and reverts just that hunk in the buffer
-- (and on disk when the buffer was already saved).
local diff_view = require("ava-review.views.diff")
local view_mode = require("ava-review.view_mode")

local M = {}

local function read_disk_bytes(full_path)
    local handle = io.open(full_path, "rb")
    if not handle then
        return nil
    end
    local content = handle:read("*a")
    handle:close()
    return content
end

local function write_reverted_text(buffer, full_path, reverted_text, was_modified)
    local has_trailing_newline = reverted_text:sub(-1) == "\n"
    local body = has_trailing_newline and reverted_text:sub(1, -2) or reverted_text
    local lines = vim.split(body, "\n", { plain = true })
    vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
    vim.bo[buffer].eol = has_trailing_newline
    if not was_modified then
        if has_trailing_newline then
            vim.fn.writefile(lines, full_path)
        else
            vim.fn.writefile(lines, full_path, "b")
        end
    end
    local disk_bytes = read_disk_bytes(full_path)
    vim.bo[buffer].modified = (disk_bytes ~= reverted_text)
end

local function refresh_diff_views(session, buffer)
    diff_view.refresh_buffer(session, buffer)
    if view_mode.get() == "split" then
        diff_view.redraw_threads(session)
    end
    require("ava-review.views.stream").refresh(session, true)
end

--- Turns the local edit at the cursor line in the active changed worktree
--- buffer into a GitHub draft suggestion and reverts only that hunk.
function M.run(session)
    if not session or session.closing then
        return
    end
    local window = vim.api.nvim_get_current_win()
    local buffer = vim.api.nvim_win_get_buf(window)
    local path = diff_view.buffer_to_changed_path(session, buffer)
    if not path then
        return require("ava-review").error(":AvaReview suggest must be run inside a changed worktree file")
    end
    local initial_tick = vim.api.nvim_buf_get_changedtick(buffer)
    local was_modified = vim.bo[buffer].modified
    local has_end_of_line = vim.bo[buffer].eol
    local cursor_line = vim.api.nvim_win_get_cursor(window)[1]
    local buffer_lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
    local edited_text = table.concat(buffer_lines, "\n") .. (has_end_of_line and "\n" or "")
    local full_path = vim.api.nvim_buf_get_name(buffer)
    require("ava-review.session").request(session, "suggestFromEdit", {
        path = path,
        editedText = edited_text,
        cursorLine = cursor_line,
    }, function(result)
        if session.closing or not vim.api.nvim_buf_is_valid(buffer) then
            return
        end
        if vim.api.nvim_buf_get_changedtick(buffer) ~= initial_tick then
            return
        end
        if not result or not result.suggested or type(result.suggested.revertedText) ~= "string" then
            return
        end
        write_reverted_text(buffer, full_path, result.suggested.revertedText, was_modified)
        refresh_diff_views(session, buffer)
        require("ava-review").info(("created suggestion draft on %s"):format(path))
    end)
end

return M

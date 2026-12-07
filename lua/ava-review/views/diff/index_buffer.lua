-- Read-only staged contents, separate from the editable worktree file.
local M = {}

--- Whether this review shows the Git index as its current side.
function M.is_staged(session)
    local context = session.view and session.view.localContext
    return type(context) == "table" and context.scopeKind == "staged"
end

--- Shows the worktree file without applying an index overlay.
function M.bind_open_worktree(session, buffer)
    local path = vim.b[buffer].ava_review_index_path
    vim.keymap.set("n", "gf", function()
        local window = vim.api.nvim_get_current_win()
        local line = vim.api.nvim_win_get_cursor(window)[1]
        return require("ava-review.views.main_window").edit(session, window, path, line, { worktree = true })
    end, { buffer = buffer, desc = "Open worktree file" })
end

local function find_buffer_name(session, path)
    local name = "ava-review://index/" .. path
    local existing = vim.fn.bufnr(name)
    if existing ~= -1 and vim.b[existing].ava_review_index_worktree ~= session.worktree then
        local key = vim.fn.sha256(session.worktree):sub(1, 12)
        return "ava-review://index/" .. key .. "/" .. path
    end
    return name
end

--- Opens the index buffer for a validated worktree-relative path.
function M.open(session, window, path, line)
    local name = find_buffer_name(session, path)
    local buffer = vim.fn.bufnr(name)
    if buffer == -1 or not vim.api.nvim_buf_is_valid(buffer) then
        buffer = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_name(buffer, name)
        vim.bo[buffer].buftype = "nofile"
        vim.bo[buffer].bufhidden = "wipe"
        vim.bo[buffer].swapfile = false
        vim.bo[buffer].modifiable = false
        vim.bo[buffer].readonly = true
        vim.b[buffer].ava_review_index_path = path
        vim.b[buffer].ava_review_index_worktree = session.worktree
        vim.bo[buffer].filetype = vim.filetype.match({ filename = path }) or ""
    end
    vim.b[buffer].ava_review_index_line = line
    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_buf(window, buffer)
    M.bind_open_worktree(session, buffer)
    return buffer
end

--- Refreshes the read-only text from a successful staged fileDiff response.
function M.apply_text(buffer, window, diff)
    local text = type(diff.currentText) == "string" and diff.currentText or ""
    local lines = vim.split(text:gsub("\r\n", "\n"), "\n", { plain = true })
    if #lines > 1 and lines[#lines] == "" then
        table.remove(lines)
    end
    local previous = vim.api.nvim_win_get_cursor(window)
    vim.bo[buffer].readonly = false
    vim.bo[buffer].modifiable = true
    vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
    vim.bo[buffer].modified = false
    vim.bo[buffer].modifiable = false
    vim.bo[buffer].readonly = true
    local line = vim.b[buffer].ava_review_index_line or previous[1]
    vim.b[buffer].ava_review_index_line = nil
    vim.api.nvim_win_set_cursor(window, { math.max(1, math.min(line, vim.api.nvim_buf_line_count(buffer))), 0 })
end

return M

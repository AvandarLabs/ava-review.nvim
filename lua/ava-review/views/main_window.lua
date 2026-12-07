-- The window beside the panel, where the stream and the files show. Ava Review's
-- side windows (the panel, a base file, the stream's left half) never count.
local M = {}

--- Whether `window` is one of Ava Review's side windows (or a floating window) rather than the main window.
function M.is_side(session, window)
    if (session.panel ~= nil and window == session.panel.win) or vim.w[window].ava_review_side == true then
        return true
    end
    local is_ok, config = pcall(vim.api.nvim_win_get_config, window)
    return is_ok and type(config) == "table" and config.relative ~= nil and config.relative ~= ""
end

--- Records `window` as the most recently focused editor window in `session.tab`
--- when it is a valid, non-side, non-floating window belonging to `session.tab`.
function M.track_last_editor_window(session, window)
    if not session or not window or not vim.api.nvim_win_is_valid(window) then
        return
    end
    if session.tab ~= nil and vim.api.nvim_win_get_tabpage(window) ~= session.tab then
        return
    end
    if not M.is_side(session, window) then
        session.last_editor_win = window
    end
end

local function is_valid_editor_window(session, window)
    return window ~= nil
        and vim.api.nvim_win_is_valid(window)
        and vim.api.nvim_win_get_tabpage(window) == session.tab
        and not M.is_side(session, window)
end

--- The main window of `session`'s tab when one is already open, preferring the
--- most recently focused editor window, or nil when the editor is closed.
--- Sidebar and agent side windows do not count.
function M.find_existing(session)
    if not session or not session.tab or not vim.api.nvim_tabpage_is_valid(session.tab) then
        return nil
    end
    if is_valid_editor_window(session, session.last_editor_win) then
        return session.last_editor_win
    end
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(session.tab)) do
        if not M.is_side(session, window) then
            return window
        end
    end
    return nil
end

--- The main window of `session`'s tab, opened right of the panel when there
--- is none. Callers that only inspect the editor use `find_existing`.
function M.find(session)
    local existing = M.find_existing(session)
    if existing then
        return existing
    end
    local panel = session.panel
    local anchor = (panel and vim.api.nvim_win_is_valid(panel.win)) and panel.win or vim.api.nvim_get_current_win()
    local placeholder = vim.api.nvim_create_buf(false, true)
    vim.bo[placeholder].bufhidden = "wipe"
    local window = vim.api.nvim_open_win(placeholder, false, { split = "right", win = anchor })
    session.last_editor_win = window
    require("ava-review.views.layout").reconcile(session, { force = true })
    return window
end

--- Opens a new vertical (`"vertical"`, always `"right"`) or horizontal
--- (`"horizontal"`, always `"below"`) split relative to the active editor
--- window in `session.tab`, falling back to `M.find(session)` when no editor
--- window is currently open.
function M.open_split(session, direction)
    local anchor = M.find_existing(session)
    if not anchor then
        return M.find(session)
    end
    local split_side = direction == "vertical" and "right" or "below"
    local placeholder = vim.api.nvim_create_buf(false, true)
    vim.bo[placeholder].bufhidden = "wipe"
    local window = vim.api.nvim_open_win(placeholder, true, { split = split_side, win = anchor })
    session.last_editor_win = window
    return window
end

local function find_file_row(session, path)
    local files = session and session.view and session.view.files or {}
    for _, file in ipairs(files) do
        if file.path == path then
            return file
        end
    end
    return nil
end

local function is_deleted_changed_file(session, path, full_path)
    local file = find_file_row(session, path)
    if file and file.status == "deleted" then
        return true
    end
    return vim.uv.fs_stat(full_path) == nil
end

local function open_deleted_readonly_buffer(session, window, path)
    local buffer_key = require("ava-review.session").buf_key(session)
    local buffer_name = ("ava-review://deleted/%s/%s"):format(buffer_key, path)
    local existing = vim.fn.bufnr(buffer_name)
    local buffer = (existing ~= -1 and vim.api.nvim_buf_is_valid(existing)) and existing or vim.api.nvim_create_buf(false, true)
    if existing == -1 or not vim.api.nvim_buf_is_valid(existing) then
        pcall(vim.api.nvim_buf_set_name, buffer, buffer_name)
    end
    vim.bo[buffer].buftype = "nofile"
    vim.bo[buffer].bufhidden = "wipe"
    vim.bo[buffer].swapfile = false
    vim.bo[buffer].modifiable = false
    vim.bo[buffer].readonly = true
    vim.b[buffer].ava_review_deleted_path = path
    local matched_filetype = vim.filetype.match({ filename = path })
    if type(matched_filetype) == "string" and matched_filetype ~= "" then
        vim.bo[buffer].filetype = matched_filetype
    end
    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_buf(window, buffer)
    require("ava-review").bind_session_keys(buffer)
    require("ava-review").bind_buffer_keys(buffer)
    require("ava-review.views.diff").apply(session, window)
end

--- Validates that `path` is a plain relative path inside `session.worktree`.
--- Returns `full_path` on success, or `nil, error_message` on refusal.
function M.validate_worktree_path(session, path)
    if type(path) ~= "string" or path == "" then
        return nil, "refusing to open empty file path"
    end
    local full_path = session.worktree .. "/" .. path
    if require("ava-review.views.diff").name_to_relative_path(session.worktree, full_path) ~= path then
        return nil, ("refusing to open %s: not a plain file path inside the worktree"):format(path)
    end
    return full_path, nil
end

--- Opens `path` (from the pull request, so untrusted) in `window`, focused, at
--- `line` when given. Only a plain path inside the worktree opens: one with
--- `..`, `.`, `//`, a leading `/`, or a symlink (even a dangling or looping
--- one) is refused, so a save can never write outside the worktree. Deleted
--- files open in a non-modifiable read-only buffer so the red diff renders
--- without allowing edits or recreating the file on disk.
function M.edit(session, window, path, line, options)
    -- Anchored in the worktree, so a leading `+cmd`, `~` or `-` is not
    -- special, and escaped, so `%`, `#` and spaces are taken literally.
    local full_path, validation_error = M.validate_worktree_path(session, path)
    if not full_path then
        return require("ava-review").error(validation_error)
    end
    local index_buffer = require("ava-review.views.diff.index_buffer")
    local is_worktree = options and options.worktree
    if index_buffer.is_staged(session) and not is_worktree and find_file_row(session, path) then
        local buffer = index_buffer.open(session, window, path, line)
        require("ava-review").bind_session_keys(buffer)
        require("ava-review.views.diff").apply(session, window)
        return
    end
    if is_worktree and vim.uv.fs_stat(full_path) == nil then
        return require("ava-review").info(("No worktree file for %s"):format(path))
    end
    if not is_worktree and is_deleted_changed_file(session, path, full_path) then
        return open_deleted_readonly_buffer(session, window, path)
    end
    vim.api.nvim_set_current_win(window)
    vim.cmd.edit(vim.fn.fnameescape(full_path))
    M.track_last_editor_window(session, window)
    require("ava-review").bind_session_keys(vim.api.nvim_win_get_buf(window))
    if line then
        local last_line = vim.api.nvim_buf_line_count(0)
        vim.api.nvim_win_set_cursor(window, { math.max(1, math.min(line, last_line)), 0 })
    end
end

--- Shows an empty scratch buffer in every window currently displaying `buffer`
--- so wiping `buffer` never closes the main window or tab.
function M.release_windows(buffer)
    for _, window in ipairs(vim.fn.win_findbuf(buffer)) do
        local empty = vim.api.nvim_create_buf(false, true)
        vim.bo[empty].bufhidden = "wipe"
        pcall(vim.api.nvim_win_set_buf, window, empty)
    end
end

return M

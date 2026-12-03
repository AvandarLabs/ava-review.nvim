-- The window beside the panel, where the stream and the files show. jpr's
-- side windows (the panel, a base file, the stream's left half) never count.
local M = {}

--- Whether `win` is one of jpr's side windows (or a floating window) rather than the main window.
function M.is_side(session, win)
    if (session.panel ~= nil and win == session.panel.win) or vim.w[win].jpr_side == true then
        return true
    end
    local ok, config = pcall(vim.api.nvim_win_get_config, win)
    return ok and type(config) == "table" and config.relative ~= nil and config.relative ~= ""
end

--- Records `win` as the most recently focused editor window in `session.tab`
--- when it is a valid, non-side, non-floating window belonging to `session.tab`.
function M.track_last_editor_window(session, win)
    if not session or not win or not vim.api.nvim_win_is_valid(win) then
        return
    end
    if session.tab ~= nil and vim.api.nvim_win_get_tabpage(win) ~= session.tab then
        return
    end
    if not M.is_side(session, win) then
        session.last_editor_win = win
    end
end

local function is_valid_editor_window(session, win)
    return win ~= nil
        and vim.api.nvim_win_is_valid(win)
        and vim.api.nvim_win_get_tabpage(win) == session.tab
        and not M.is_side(session, win)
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
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(session.tab)) do
        if not M.is_side(session, win) then
            return win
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
    local win = vim.api.nvim_open_win(placeholder, false, { split = "right", win = anchor })
    session.last_editor_win = win
    require("jpr.views.layout").reconcile(session, { force = true })
    return win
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
    local win = vim.api.nvim_open_win(placeholder, true, { split = split_side, win = anchor })
    session.last_editor_win = win
    return win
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

local function open_deleted_readonly_buffer(session, win, path)
    local buf_key = require("jpr.session").buf_key(session)
    local buf_name = ("jpr://deleted/%s/%s"):format(buf_key, path)
    local existing = vim.fn.bufnr(buf_name)
    local buf = (existing ~= -1 and vim.api.nvim_buf_is_valid(existing)) and existing or vim.api.nvim_create_buf(false, true)
    if existing == -1 or not vim.api.nvim_buf_is_valid(existing) then
        pcall(vim.api.nvim_buf_set_name, buf, buf_name)
    end
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true
    vim.b[buf].jpr_deleted_path = path
    local matched_filetype = vim.filetype.match({ filename = path })
    if type(matched_filetype) == "string" and matched_filetype ~= "" then
        vim.bo[buf].filetype = matched_filetype
    end
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_win_set_buf(win, buf)
    require("jpr").bind_session_keys(buf)
    require("jpr").bind_buffer_keys(buf)
    require("jpr.views.diff").apply(session, win)
end

--- Validates that `path` is a plain relative path inside `session.worktree`.
--- Returns `full_path` on success, or `nil, error_message` on refusal.
function M.validate_worktree_path(session, path)
    if type(path) ~= "string" or path == "" then
        return nil, "refusing to open empty file path"
    end
    local full_path = session.worktree .. "/" .. path
    if require("jpr.views.diff").name_to_relative_path(session.worktree, full_path) ~= path then
        return nil, ("refusing to open %s: not a plain file path inside the worktree"):format(path)
    end
    return full_path, nil
end

--- Opens `path` (from the pull request, so untrusted) in `win`, focused, at
--- `line` when given. Only a plain path inside the worktree opens: one with
--- `..`, `.`, `//`, a leading `/`, or a symlink (even a dangling or looping
--- one) is refused, so a save can never write outside the worktree. Deleted
--- files open in a non-modifiable read-only buffer so the red diff renders
--- without allowing edits or recreating the file on disk.
function M.edit(session, win, path, line)
    -- Anchored in the worktree, so a leading `+cmd`, `~` or `-` is not
    -- special, and escaped, so `%`, `#` and spaces are taken literally.
    local full_path, validation_error = M.validate_worktree_path(session, path)
    if not full_path then
        return require("jpr").error(validation_error)
    end
    if is_deleted_changed_file(session, path, full_path) then
        return open_deleted_readonly_buffer(session, win, path)
    end
    vim.api.nvim_set_current_win(win)
    vim.cmd.edit(vim.fn.fnameescape(full_path))
    M.track_last_editor_window(session, win)
    require("jpr").bind_session_keys(vim.api.nvim_win_get_buf(win))
    if line then
        local last_line = vim.api.nvim_buf_line_count(0)
        vim.api.nvim_win_set_cursor(win, { math.max(1, math.min(line, last_line)), 0 })
    end
end

--- Shows an empty scratch buffer in every window currently displaying `buf` so
--- wiping `buf` never closes the main window or tab.
function M.release_windows(buf)
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        local empty = vim.api.nvim_create_buf(false, true)
        vim.bo[empty].bufhidden = "wipe"
        pcall(vim.api.nvim_win_set_buf, win, empty)
    end
end

return M

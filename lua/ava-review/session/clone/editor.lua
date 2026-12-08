-- Editor split tree reconstruction, panel cursor restoration, focus placement,
-- and placeholder cleanup for cloned Ava Review tabs.
local main_window = require("ava-review.views.main_window")
local panel_view = require("ava-review.views.panel")
local clone_snapshot = require("ava-review.session.clone.snapshot")

local M = {}

local function restore_window_view(window, view, cursor)
    if not window or not vim.api.nvim_win_is_valid(window) then
        return
    end
    if type(view) == "table" then
        pcall(vim.api.nvim_win_call, window, function()
            vim.fn.winrestview(view)
        end)
    elseif type(cursor) == "table" then
        local line_count = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(window))
        pcall(vim.api.nvim_win_set_cursor, window, { math.max(1, math.min(cursor[1], line_count)), cursor[2] or 0 })
    end
end

local function populate_editor_leaf(new_session, window, leaf)
    if leaf.kind == "stream" then
        require("ava-review.views.stream").clone_into_window(new_session, window, {
            focus = false,
            after_draw = function()
                restore_window_view(window, leaf.view, leaf.cursor)
            end,
        })
        return
    end
    if leaf.kind == "conversation" then
        require("ava-review.views.conversation").show(new_session, {
            win = window,
            focus = false,
            initial_threads = leaf.threads,
            restore_view = leaf.view,
        })
        return
    end
    if leaf.kind == "guide" then
        return require("ava-review.views.guide").show(new_session, {
            win = window, focus = false, initial_text = leaf.text, restore_view = leaf.view,
        })
    end
    if leaf.kind == "companion" then
        return require("ava-review.views.companion_doc").show(new_session, leaf.companion_kind, {
            win = window, focus = false, initial_text = leaf.text, restore_view = leaf.view,
        })
    end
    if leaf.kind == "deleted" and type(leaf.path) == "string" then
        main_window.edit(new_session, window, leaf.path)
        restore_window_view(window, leaf.view, leaf.cursor)
        return
    end
    if leaf.buf and vim.api.nvim_buf_is_valid(leaf.buf) then
        vim.api.nvim_win_set_buf(window, leaf.buf)
        require("ava-review").bind_session_keys(leaf.buf)
        restore_window_view(window, leaf.view, leaf.cursor)
    end
end

local function create_editor_windows_from_layout(new_session, root_window, node, created_leaves)
    if node.type == "leaf" then
        populate_editor_leaf(new_session, root_window, node)
        created_leaves[#created_leaves + 1] = { win = root_window, leaf = node }
        return root_window
    end
    local split_direction = node.type == "row" and "right" or "below"
    local current_window = root_window
    local child_windows = { root_window }
    for index = 2, #node.children do
        local scratch = vim.api.nvim_create_buf(false, true)
        vim.bo[scratch].bufhidden = "wipe"
        current_window = vim.api.nvim_open_win(scratch, false, { split = split_direction, win = current_window })
        child_windows[index] = current_window
    end
    for index, child in ipairs(node.children) do
        create_editor_windows_from_layout(new_session, child_windows[index], child, created_leaves)
    end
    return child_windows[1]
end

local function apply_override_target(new_session, target_window, override_target)
    if override_target.kind == "file" and type(override_target.path) == "string" then
        main_window.edit(new_session, target_window, override_target.path)
        return target_window
    end
    if override_target.kind == "summary" or override_target.kind == "conversation" then
        require("ava-review.views.conversation").show(new_session, {
            target = override_target.kind,
            win = target_window,
            focus = true,
        })
        return target_window
    end
    if override_target.kind == "guide" then
        require("ava-review.views.guide").show(new_session, { win = target_window })
    end
    return target_window
end

--- Populates the editor area of `new_session` from `override_target`, an
--- explicitly opened initial buffer, or `snapshot.editor_layout`. Returns
--- `focused_editor_window, should_close_placeholder`.
function M.setup_cloned_editor(new_session, initial_window, snapshot, override_target, should_keep_initial_buffer)
    if type(override_target) == "table" then
        local editor_window = apply_override_target(new_session, initial_window, override_target)
        new_session.last_editor_win = editor_window
        return editor_window, false
    end
    if should_keep_initial_buffer then
        local initial_buffer = vim.api.nvim_win_get_buf(initial_window)
        require("ava-review").bind_session_keys(initial_buffer)
        new_session.last_editor_win = initial_window
        return initial_window, false
    end
    if snapshot.editor_layout == nil then
        return nil, true
    end
    local created_leaves = {}
    create_editor_windows_from_layout(new_session, initial_window, snapshot.editor_layout, created_leaves)
    local focused_window = created_leaves[1] and created_leaves[1].win or initial_window
    for _, entry in ipairs(created_leaves) do
        if entry.leaf.is_focused then
            focused_window = entry.win
        end
    end
    if #created_leaves > 1 then
        for _, entry in ipairs(created_leaves) do
            if vim.api.nvim_win_is_valid(entry.win) then
                pcall(vim.api.nvim_win_set_width, entry.win, entry.leaf.width)
                pcall(vim.api.nvim_win_set_height, entry.win, entry.leaf.height)
            end
        end
    end
    new_session.last_editor_win = focused_window
    return focused_window, false
end

--- Restores `snapshot`'s sidebar scroll view and cursor row in `new_session`.
function M.restore_panel_cursor(new_session, snapshot)
    if not panel_view.is_open(new_session) then
        return
    end
    if type(snapshot.panel_view) == "table" then
        pcall(vim.api.nvim_win_call, new_session.panel.win, function()
            vim.fn.winrestview(snapshot.panel_view)
        end)
    end
    if type(snapshot.panel_cursor) == "table" then
        local line_count = vim.api.nvim_buf_line_count(new_session.panel.buf)
        local line = math.max(1, math.min(snapshot.panel_cursor[1], line_count))
        pcall(vim.api.nvim_win_set_cursor, new_session.panel.win, { line, 0 })
    end
end

--- Closes an unused tabnew placeholder window (when another window exists) and
--- deletes an unused empty unnamed placeholder buffer.
function M.close_unused_placeholder(placeholder_window, placeholder_buffer)
    if placeholder_window and vim.api.nvim_win_is_valid(placeholder_window) then
        local tab = vim.api.nvim_win_get_tabpage(placeholder_window)
        if #vim.api.nvim_tabpage_list_wins(tab) > 1 then
            pcall(vim.api.nvim_win_close, placeholder_window, true)
        end
    end
    if
        placeholder_buffer
        and clone_snapshot.is_clean_empty_buffer(placeholder_buffer)
        and #vim.fn.win_findbuf(placeholder_buffer) == 0
    then
        pcall(vim.api.nvim_buf_delete, placeholder_buffer, { force = true })
    end
end

--- Moves focus in `new_session` to match the user's explicit target or the
--- source tab's focus role.
function M.apply_cloned_focus(new_session, snapshot, focused_editor_window, should_focus_editor)
    if should_focus_editor and focused_editor_window and vim.api.nvim_win_is_valid(focused_editor_window) then
        pcall(vim.api.nvim_set_current_win, focused_editor_window)
        return
    end
    if snapshot.focus_role == "panel" and panel_view.is_open(new_session) then
        pcall(vim.api.nvim_set_current_win, new_session.panel.win)
    elseif focused_editor_window and vim.api.nvim_win_is_valid(focused_editor_window) then
        pcall(vim.api.nvim_set_current_win, focused_editor_window)
    elseif panel_view.is_open(new_session) then
        pcall(vim.api.nvim_set_current_win, new_session.panel.win)
    end
end

return M

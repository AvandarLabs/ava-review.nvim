-- Editor split tree reconstruction, panel cursor restoration, focus placement,
-- and placeholder cleanup for cloned Jpr review tabs.
local main_window = require("jpr.views.main_window")
local panel_view = require("jpr.views.panel")
local snapshot_mod = require("jpr.session.clone.snapshot")

local M = {}

local function restore_window_view(win, view, cursor)
    if not win or not vim.api.nvim_win_is_valid(win) then
        return
    end
    if type(view) == "table" then
        pcall(vim.api.nvim_win_call, win, function()
            vim.fn.winrestview(view)
        end)
    elseif type(cursor) == "table" then
        local line_count = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
        pcall(vim.api.nvim_win_set_cursor, win, { math.max(1, math.min(cursor[1], line_count)), cursor[2] or 0 })
    end
end

local function populate_editor_leaf(new_session, win, leaf)
    if leaf.kind == "stream" then
        require("jpr.views.stream").clone_into_window(new_session, win, {
            focus = false,
            after_draw = function()
                restore_window_view(win, leaf.view, leaf.cursor)
            end,
        })
        return
    end
    if leaf.kind == "conversation" then
        require("jpr.views.conversation").show(new_session, {
            win = win,
            focus = false,
            initial_threads = leaf.threads,
            restore_view = leaf.view,
        })
        return
    end
    if leaf.kind == "deleted" and type(leaf.path) == "string" then
        main_window.edit(new_session, win, leaf.path)
        restore_window_view(win, leaf.view, leaf.cursor)
        return
    end
    if leaf.buf and vim.api.nvim_buf_is_valid(leaf.buf) then
        vim.api.nvim_win_set_buf(win, leaf.buf)
        require("jpr").bind_session_keys(leaf.buf)
        restore_window_view(win, leaf.view, leaf.cursor)
    end
end

local function create_editor_windows_from_layout(new_session, root_win, node, created_leaves)
    if node.type == "leaf" then
        populate_editor_leaf(new_session, root_win, node)
        created_leaves[#created_leaves + 1] = { win = root_win, leaf = node }
        return root_win
    end
    local split_dir = node.type == "row" and "right" or "below"
    local current_win = root_win
    local child_wins = { root_win }
    for index = 2, #node.children do
        local scratch = vim.api.nvim_create_buf(false, true)
        vim.bo[scratch].bufhidden = "wipe"
        current_win = vim.api.nvim_open_win(scratch, false, { split = split_dir, win = current_win })
        child_wins[index] = current_win
    end
    for index, child in ipairs(node.children) do
        create_editor_windows_from_layout(new_session, child_wins[index], child, created_leaves)
    end
    return child_wins[1]
end

local function apply_override_target(new_session, target_win, override_target)
    if override_target.kind == "file" and type(override_target.path) == "string" then
        main_window.edit(new_session, target_win, override_target.path)
        return target_win
    end
    if override_target.kind == "summary" or override_target.kind == "conversation" then
        require("jpr.views.conversation").show(new_session, {
            target = override_target.kind,
            win = target_win,
            focus = true,
        })
        return target_win
    end
    return target_win
end

--- Populates the editor area of `new_session` from `override_target`, an
--- explicitly opened initial buffer, or `snapshot.editor_layout`. Returns
--- `focused_editor_win, should_close_placeholder`.
function M.setup_cloned_editor(new_session, initial_win, snapshot, override_target, keep_initial_buf)
    if type(override_target) == "table" then
        local win = apply_override_target(new_session, initial_win, override_target)
        new_session.last_editor_win = win
        return win, false
    end
    if keep_initial_buf then
        local buf = vim.api.nvim_win_get_buf(initial_win)
        require("jpr").bind_session_keys(buf)
        new_session.last_editor_win = initial_win
        return initial_win, false
    end
    if snapshot.editor_layout == nil then
        return nil, true
    end
    local created_leaves = {}
    create_editor_windows_from_layout(new_session, initial_win, snapshot.editor_layout, created_leaves)
    local focused_win = created_leaves[1] and created_leaves[1].win or initial_win
    for _, entry in ipairs(created_leaves) do
        if entry.leaf.is_focused then
            focused_win = entry.win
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
    new_session.last_editor_win = focused_win
    return focused_win, false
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
function M.close_unused_placeholder(placeholder_win, placeholder_buf)
    if placeholder_win and vim.api.nvim_win_is_valid(placeholder_win) then
        local tab = vim.api.nvim_win_get_tabpage(placeholder_win)
        if #vim.api.nvim_tabpage_list_wins(tab) > 1 then
            pcall(vim.api.nvim_win_close, placeholder_win, true)
        end
    end
    if
        placeholder_buf
        and snapshot_mod.is_clean_empty_buffer(placeholder_buf)
        and #vim.fn.win_findbuf(placeholder_buf) == 0
    then
        pcall(vim.api.nvim_buf_delete, placeholder_buf, { force = true })
    end
end

--- Moves focus in `new_session` to match the user's explicit target or the
--- source tab's focus role.
function M.apply_cloned_focus(new_session, snapshot, focused_editor_win, should_focus_editor)
    if should_focus_editor and focused_editor_win and vim.api.nvim_win_is_valid(focused_editor_win) then
        pcall(vim.api.nvim_set_current_win, focused_editor_win)
        return
    end
    if snapshot.focus_role == "panel" and panel_view.is_open(new_session) then
        pcall(vim.api.nvim_set_current_win, new_session.panel.win)
    elseif focused_editor_win and vim.api.nvim_win_is_valid(focused_editor_win) then
        pcall(vim.api.nvim_set_current_win, focused_editor_win)
    elseif panel_view.is_open(new_session) then
        pcall(vim.api.nvim_set_current_win, new_session.panel.win)
    end
end

return M

-- Visual state snapshot capture and UI/breakout classification for tab cloning.
local main_window = require("jpr.views.main_window")
local panel_view = require("jpr.views.panel")

local M = {}

--- Returns whether `win` is a floating window.
function M.is_floating_window(win)
    local ok, config = pcall(vim.api.nvim_win_get_config, win)
    return ok and type(config) == "table" and type(config.relative) == "string" and config.relative ~= ""
end

--- Returns whether `buf` is a valid, unmodified, empty unnamed buffer.
function M.is_clean_empty_buffer(buf)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return false
    end
    if vim.api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].modified then
        return false
    end
    return vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
end

local function find_visible_in_tab_agent(source_session)
    local agent_state = source_session.agent
    if not agent_state or not agent_state.buf or not vim.api.nvim_buf_is_valid(agent_state.buf) then
        return nil
    end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(source_session.tab)) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == agent_state.buf then
            return win
        end
    end
    return nil
end

local function create_agent_snapshot_from_session(source_session)
    local agent_win = find_visible_in_tab_agent(source_session)
    if not agent_win then
        return { open = false, buf = source_session.agent and source_session.agent.buf or nil }
    end
    local direction = "horizontal"
    if M.is_floating_window(agent_win) then
        direction = "float"
    elseif vim.w[agent_win].jpr_agent_vertical == true then
        direction = "vertical"
    end
    local has_editor = main_window.find_existing(source_session) ~= nil
    return {
        open = true,
        win = agent_win,
        buf = source_session.agent.buf,
        kind = source_session.agent.kind,
        direction = direction,
        width = (direction == "vertical" and has_editor) and vim.api.nvim_win_get_width(agent_win) or nil,
        height = direction == "horizontal" and vim.api.nvim_win_get_height(agent_win) or nil,
    }
end

local function find_focused_editor_win(source_session, source_win)
    if source_session.diff and source_session.diff.splits then
        for editor_win, split_info in pairs(source_session.diff.splits) do
            if split_info.base_win == source_win then
                return editor_win
            end
        end
    end
    if source_session.stream and source_session.stream.left_win == source_win then
        local main_buf = source_session.stream.buffers and source_session.stream.buffers.main
        if main_buf and vim.api.nvim_buf_is_valid(main_buf) then
            for _, win in ipairs(vim.fn.win_findbuf(main_buf)) do
                if vim.api.nvim_win_get_tabpage(win) == source_session.tab then
                    return win
                end
            end
        end
    end
    return source_win
end

local function create_editor_leaf_from_window(source_session, win, focused_editor_win)
    local buf = vim.api.nvim_win_get_buf(win)
    local ok_view, saved_view = pcall(vim.api.nvim_win_call, win, vim.fn.winsaveview)
    local ok_cursor, cursor = pcall(vim.api.nvim_win_get_cursor, win)
    local leaf = {
        type = "leaf",
        kind = "file",
        buf = buf,
        view = ok_view and saved_view or nil,
        cursor = ok_cursor and cursor or nil,
        width = vim.api.nvim_win_get_width(win),
        height = vim.api.nvim_win_get_height(win),
        is_focused = win == focused_editor_win,
    }
    local stream_main = source_session.stream and source_session.stream.buffers and source_session.stream.buffers.main
    local conversation_buf = source_session.conversation and source_session.conversation.buf
    local deleted_path = vim.b[buf].jpr_deleted_path
    if stream_main and buf == stream_main then
        leaf.kind = "stream"
    elseif conversation_buf and buf == conversation_buf then
        leaf.kind = "conversation"
        leaf.threads = source_session.conversation.threads
    elseif type(deleted_path) == "string" and deleted_path ~= "" then
        leaf.kind = "deleted"
        leaf.path = deleted_path
    end
    return leaf
end

local function filter_winlayout_node(source_session, node, focused_editor_win)
    if type(node) ~= "table" then
        return nil
    end
    local node_type, payload = node[1], node[2]
    if node_type == "leaf" then
        if not vim.api.nvim_win_is_valid(payload) or main_window.is_side(source_session, payload) then
            return nil
        end
        return create_editor_leaf_from_window(source_session, payload, focused_editor_win)
    end
    if node_type ~= "row" and node_type ~= "col" then
        return nil
    end
    local children = {}
    for _, child in ipairs(payload or {}) do
        local kept = filter_winlayout_node(source_session, child, focused_editor_win)
        if kept then
            children[#children + 1] = kept
        end
    end
    if #children == 0 then
        return nil
    end
    if #children == 1 then
        return children[1]
    end
    return { type = node_type, children = children }
end

local function get_focus_role_from_window(source_session, source_win, agent_info, has_editor)
    if panel_view.is_open(source_session) and source_win == source_session.panel.win then
        return "panel"
    end
    if agent_info.open and source_win == agent_info.win then
        return "agent"
    end
    if has_editor then
        return "editor"
    end
    if panel_view.is_open(source_session) then
        return "panel"
    end
    return agent_info.open and "agent" or "editor"
end

local function count_non_floating_windows(tab)
    local window_count = 0
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if not M.is_floating_window(win) then
            window_count = window_count + 1
        end
    end
    return window_count
end

--- Captures `source_session`'s visual state (sidebar, visible in-tab agent,
--- editor split tree, and focus role) so a new tab can mirror it.
function M.capture_tab_snapshot(source_session)
    local source_win = vim.api.nvim_get_current_win()
    local panel_open = panel_view.is_open(source_session)
    local panel_win = panel_open and source_session.panel.win or nil
    local ok_pview, panel_view_state = false, nil
    if panel_win then
        ok_pview, panel_view_state = pcall(vim.api.nvim_win_call, panel_win, vim.fn.winsaveview)
    end
    local agent_info = create_agent_snapshot_from_session(source_session)
    local focused_editor_win = find_focused_editor_win(source_session, source_win)
    if M.is_floating_window(focused_editor_win) then
        focused_editor_win = main_window.find_existing(source_session)
    end
    local tab_nr = vim.api.nvim_tabpage_get_number(source_session.tab)
    local editor_layout = filter_winlayout_node(source_session, vim.fn.winlayout(tab_nr), focused_editor_win)
    return {
        source_session = source_session,
        source_tab = source_session.tab,
        panel_open = panel_open,
        panel_width = (panel_win and count_non_floating_windows(source_session.tab) > 1)
                and vim.api.nvim_win_get_width(panel_win)
            or nil,
        panel_cursor = panel_win and vim.api.nvim_win_get_cursor(panel_win) or nil,
        panel_view = ok_pview and panel_view_state or nil,
        panel_hide_viewed = source_session.panel_hide_viewed == true,
        source_panel_buf = source_session.panel and source_session.panel.buf or nil,
        agent = agent_info,
        editor_layout = editor_layout,
        focus_role = get_focus_role_from_window(source_session, source_win, agent_info, editor_layout ~= nil),
    }
end

--- Whether `new_buf` matches `target_buf` and was moved out of `source_tab`
--- (for example via `<C-w>T`), meaning the tab should not be cloned.
function M.is_window_moved_out(source_tab, target_buf, new_buf)
    if not target_buf or new_buf ~= target_buf or not vim.api.nvim_tabpage_is_valid(source_tab) then
        return false
    end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(source_tab)) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == target_buf then
            return false
        end
    end
    return true
end

--- Whether `buf` is one of `snapshot`'s source-tab Jpr UI buffers (panel,
--- agent, stream, conversation, or split-diff base) rather than a user file.
function M.is_source_ui_buffer(snapshot, buf)
    local source = snapshot.source_session
    if buf == snapshot.source_panel_buf or buf == snapshot.agent.buf then
        return true
    end
    local stream_buffers = source.stream and source.stream.buffers
    if stream_buffers and (buf == stream_buffers.main or buf == stream_buffers.left) then
        return true
    end
    if source.conversation and buf == source.conversation.buf then
        return true
    end
    return type(vim.b[buf].jpr_base_path) == "string" and vim.b[buf].jpr_base_path ~= ""
end

return M

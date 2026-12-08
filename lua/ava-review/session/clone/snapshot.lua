-- Visual state snapshot capture and UI/breakout classification for tab cloning.
local main_window = require("ava-review.views.main_window")
local panel_view = require("ava-review.views.panel")

local M = {}

--- Returns whether `window` is a floating window.
function M.is_floating_window(window)
    local is_ok, config = pcall(vim.api.nvim_win_get_config, window)
    return is_ok and type(config) == "table" and type(config.relative) == "string" and config.relative ~= ""
end

--- Returns whether `buffer` is a valid, unmodified, empty unnamed buffer.
function M.is_clean_empty_buffer(buffer)
    if not buffer or not vim.api.nvim_buf_is_valid(buffer) then
        return false
    end
    if vim.api.nvim_buf_get_name(buffer) ~= "" or vim.bo[buffer].modified then
        return false
    end
    return vim.api.nvim_buf_line_count(buffer) == 1 and vim.api.nvim_buf_get_lines(buffer, 0, 1, false)[1] == ""
end

local function find_visible_in_tab_agent(source_session)
    local agent_state = source_session.agent
    if not agent_state or not agent_state.buf or not vim.api.nvim_buf_is_valid(agent_state.buf) then
        return nil
    end
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(source_session.tab)) do
        if vim.api.nvim_win_is_valid(window) and vim.api.nvim_win_get_buf(window) == agent_state.buf then
            return window
        end
    end
    return nil
end

local function create_agent_snapshot_from_session(source_session)
    local agent_window = find_visible_in_tab_agent(source_session)
    if not agent_window then
        return { open = false, buf = source_session.agent and source_session.agent.buf or nil }
    end
    local direction = "horizontal"
    if M.is_floating_window(agent_window) then
        direction = "float"
    elseif vim.w[agent_window].ava_review_agent_vertical == true then
        direction = "vertical"
    end
    local has_editor = main_window.find_existing(source_session) ~= nil
    return {
        open = true,
        win = agent_window,
        buf = source_session.agent.buf,
        kind = source_session.agent.kind,
        direction = direction,
        width = (direction == "vertical" and has_editor) and vim.api.nvim_win_get_width(agent_window) or nil,
        height = direction == "horizontal" and vim.api.nvim_win_get_height(agent_window) or nil,
    }
end

local function find_focused_editor_window(source_session, source_window)
    if source_session.diff and source_session.diff.splits then
        for editor_window, split_info in pairs(source_session.diff.splits) do
            if split_info.base_win == source_window then
                return editor_window
            end
        end
    end
    if source_session.stream and source_session.stream.left_win == source_window then
        local main_buffer = source_session.stream.buffers and source_session.stream.buffers.main
        if main_buffer and vim.api.nvim_buf_is_valid(main_buffer) then
            for _, window in ipairs(vim.fn.win_findbuf(main_buffer)) do
                if vim.api.nvim_win_get_tabpage(window) == source_session.tab then
                    return window
                end
            end
        end
    end
    return source_window
end

local function create_editor_leaf_from_window(source_session, window, focused_editor_window)
    local buffer = vim.api.nvim_win_get_buf(window)
    local has_saved_view, saved_view = pcall(vim.api.nvim_win_call, window, vim.fn.winsaveview)
    local has_cursor, cursor = pcall(vim.api.nvim_win_get_cursor, window)
    local leaf = {
        type = "leaf",
        kind = "file",
        buf = buffer,
        view = has_saved_view and saved_view or nil,
        cursor = has_cursor and cursor or nil,
        width = vim.api.nvim_win_get_width(window),
        height = vim.api.nvim_win_get_height(window),
        is_focused = window == focused_editor_window,
    }
    local stream_main = source_session.stream and source_session.stream.buffers and source_session.stream.buffers.main
    local conversation_buffer = source_session.conversation and source_session.conversation.buf
    local guide = source_session.guide
    local documents = package.loaded["ava-review.views.companion_doc"]
    local companion_kind, companion_text
    if documents then
        companion_kind, companion_text = documents.find_kind_by_buffer(source_session, buffer)
    end
    local deleted_path = vim.b[buffer].ava_review_deleted_path
    if stream_main and buffer == stream_main then
        leaf.kind = "stream"
    elseif conversation_buffer and buffer == conversation_buffer then
        leaf.kind = "conversation"
        leaf.threads = source_session.conversation.threads
    elseif guide and guide.buf == buffer then
        leaf.kind = "guide"
        leaf.text = guide.fallback_text
    elseif companion_kind then
        leaf.kind = "companion"
        leaf.companion_kind = companion_kind
        leaf.text = companion_text
    elseif type(deleted_path) == "string" and deleted_path ~= "" then
        leaf.kind = "deleted"
        leaf.path = deleted_path
    end
    return leaf
end

local function filter_winlayout_node(source_session, node, focused_editor_window)
    if type(node) ~= "table" then
        return nil
    end
    local node_type, payload = node[1], node[2]
    if node_type == "leaf" then
        if not vim.api.nvim_win_is_valid(payload) or main_window.is_side(source_session, payload) then
            return nil
        end
        return create_editor_leaf_from_window(source_session, payload, focused_editor_window)
    end
    if node_type ~= "row" and node_type ~= "col" then
        return nil
    end
    local children = {}
    for _, child in ipairs(payload or {}) do
        local kept = filter_winlayout_node(source_session, child, focused_editor_window)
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

local function get_focus_role_from_window(source_session, source_window, agent_info, has_editor)
    if panel_view.is_open(source_session) and source_window == source_session.panel.win then
        return "panel"
    end
    if agent_info.open and source_window == agent_info.win then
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
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if not M.is_floating_window(window) then
            window_count = window_count + 1
        end
    end
    return window_count
end

--- Captures `source_session`'s visual state (sidebar, visible in-tab agent,
--- editor split tree, and focus role) so a new tab can mirror it.
function M.capture_tab_snapshot(source_session)
    local source_window = vim.api.nvim_get_current_win()
    local is_panel_open = panel_view.is_open(source_session)
    local panel_window = is_panel_open and source_session.panel.win or nil
    local has_panel_view, panel_view_state = false, nil
    if panel_window then
        has_panel_view, panel_view_state = pcall(vim.api.nvim_win_call, panel_window, vim.fn.winsaveview)
    end
    local agent_info = create_agent_snapshot_from_session(source_session)
    local focused_editor_window = find_focused_editor_window(source_session, source_window)
    if M.is_floating_window(focused_editor_window) then
        focused_editor_window = main_window.find_existing(source_session)
    end
    local tab_number = vim.api.nvim_tabpage_get_number(source_session.tab)
    local editor_layout = filter_winlayout_node(source_session, vim.fn.winlayout(tab_number), focused_editor_window)
    return {
        source_session = source_session,
        source_tab = source_session.tab,
        panel_open = is_panel_open,
        panel_width = (panel_window and count_non_floating_windows(source_session.tab) > 1)
                and vim.api.nvim_win_get_width(panel_window)
            or nil,
        panel_cursor = panel_window and vim.api.nvim_win_get_cursor(panel_window) or nil,
        panel_view = has_panel_view and panel_view_state or nil,
        panel_hide_viewed = source_session.panel_hide_viewed == true,
        source_panel_buf = source_session.panel and source_session.panel.buf or nil,
        agent = agent_info,
        editor_layout = editor_layout,
        focus_role = get_focus_role_from_window(source_session, source_window, agent_info, editor_layout ~= nil),
    }
end

--- Whether `new_buffer` matches `target_buffer` and was moved out of `source_tab`
--- (for example via `<C-w>T`), meaning the tab should not be cloned.
function M.is_window_moved_out(source_tab, target_buffer, new_buffer)
    if not target_buffer or new_buffer ~= target_buffer or not vim.api.nvim_tabpage_is_valid(source_tab) then
        return false
    end
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(source_tab)) do
        if vim.api.nvim_win_is_valid(window) and vim.api.nvim_win_get_buf(window) == target_buffer then
            return false
        end
    end
    return true
end

--- Whether `buffer` is one of `snapshot`'s source-tab Ava Review UI buffers
--- rather than a user file.
function M.is_source_ui_buffer(snapshot, buffer)
    local source = snapshot.source_session
    if buffer == snapshot.source_panel_buf or buffer == snapshot.agent.buf then
        return true
    end
    local stream_buffers = source.stream and source.stream.buffers
    if stream_buffers and (buffer == stream_buffers.main or buffer == stream_buffers.left) then
        return true
    end
    if source.conversation and buffer == source.conversation.buf then
        return true
    end
    if source.guide and buffer == source.guide.buf then
        return true
    end
    local companion_documents = package.loaded["ava-review.views.companion_doc"]
    if companion_documents and companion_documents.find_kind_by_buffer(source, buffer) then
        return true
    end
    return type(vim.b[buffer].ava_review_base_path) == "string" and vim.b[buffer].ava_review_base_path ~= ""
end

return M

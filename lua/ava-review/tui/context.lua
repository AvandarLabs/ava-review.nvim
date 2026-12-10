-- Captures current tab session, repository, agent, and cursor-view state
-- for interactive `:AvaReview` Command Palette filtering and wizard defaults.
local comment_mode = require("ava-review.comments.mode")

local M = {}

local function inspect_stream_cursor(current_session, window)
    local line = vim.api.nvim_win_get_cursor(window)[1]
    local anchor = require("ava-review.views.stream").anchor_at_range(current_session, window, line, line)
    local is_on_diff_line = anchor ~= nil and (anchor.kind == "line" or anchor.kind == "range")
    local layout = current_session.stream and current_session.stream.layout
    local can_comment_file = (anchor ~= nil and anchor.kind == "file")
        or (layout ~= nil and require("ava-review.render.stream").find_file_at_line(layout, line) ~= nil)
    return {
        is_on_diff_line = is_on_diff_line,
        can_comment_file = can_comment_file,
        is_in_changed_worktree_file = false,
    }
end

local function inspect_panel_cursor(current_session)
    local info = require("ava-review.views.panel").get_row_under_cursor(current_session)
    local row = info and info.row or nil
    return {
        is_on_diff_line = false,
        can_comment_file = row ~= nil and row.kind == "file",
        is_in_changed_worktree_file = false,
    }
end

local function inspect_cursor_view_context(current_session)
    if not current_session then
        return {
            is_on_diff_line = false,
            can_comment_file = false,
            is_in_changed_worktree_file = false,
        }
    end
    local window = vim.api.nvim_get_current_win()
    local buffer = vim.api.nvim_win_get_buf(window)
    local panel = current_session.panel
    if panel ~= nil and buffer == panel.buf then
        return inspect_panel_cursor(current_session)
    end
    local conversation = current_session.conversation
    if conversation ~= nil and buffer == conversation.buf then
        return {
            is_on_diff_line = false,
            can_comment_file = false,
            is_in_changed_worktree_file = false,
        }
    end
    local buffers = current_session.stream and current_session.stream.buffers
    if buffers ~= nil and (buffer == buffers.main or buffer == buffers.left) then
        return inspect_stream_cursor(current_session, window)
    end
    local is_base_diff_buffer = type(vim.b[buffer].ava_review_base_path) == "string" and vim.b[buffer].ava_review_base_path ~= ""
    local is_changed_worktree_file = not is_base_diff_buffer
        and require("ava-review.views.diff").buffer_to_changed_path(current_session, buffer) ~= nil
    local is_commentable_diff = is_base_diff_buffer or is_changed_worktree_file
    return {
        is_on_diff_line = is_commentable_diff,
        can_comment_file = is_commentable_diff,
        is_in_changed_worktree_file = is_changed_worktree_file,
    }
end

local function is_linked_pr_session(current_session)
    if not current_session then
        return false
    end
    if current_session.mode ~= "local" then
        return true
    end
    return type(current_session.view) == "table" and type(current_session.view.pr) == "table"
end

local function has_cached_conversation_buffer(current_session)
    local conversation = current_session and current_session.conversation
    return conversation ~= nil
        and conversation.buf ~= nil
        and vim.api.nvim_buf_is_valid(conversation.buf)
end

local function read_agent_state(current_session)
    local agent_module = require("ava-review.agent")
    local target = current_session
        or (type(agent_module.find_target_for_current) == "function" and agent_module.find_target_for_current(false) or nil)
    if target == nil then
        return false, false
    end
    local is_agent_open = type(agent_module.is_open) == "function"
        and agent_module.is_open(target) == true
    local has_live_agent = type(agent_module.has_live_agent) == "function"
        and agent_module.has_live_agent(target) == true
    return is_agent_open, has_live_agent
end

--- Builds the runtime TUI context snapshot for `session` and `command_options`, used
--- by the Command Palette and steppers to filter commands and preselect defaults.
--- @param session table
--- @param command_options table|nil
--- @return table
function M.create_context_from_session(session, command_options)
    local current_session = type(session.current) == "function" and session.current() or nil
    local current_tab = vim.api.nvim_get_current_tabpage()
    local has_pending_tab = current_session == nil
        and type(session.has_pending_tab) == "function"
        and session.has_pending_tab(current_tab) == true
    local is_agent_open, has_live_agent = read_agent_state(current_session)
    local cursor_view = inspect_cursor_view_context(current_session)
    local local_unsent_count = current_session ~= nil
            and type(current_session.view) == "table"
            and tonumber(current_session.view.localUnsentCount)
        or 0
    local is_stream_visible = current_session ~= nil
        and require("ava-review.views.stream").is_visible(current_session) == true
    local protocol = current_session and current_session.view and current_session.view.protocol
    protocol = type(protocol) == "table" and protocol or {}
    return {
        cmd_opts = command_options,
        companion = current_session and require("ava-review.companion").get_companion(current_session.view) or nil,
        is_paused = protocol.isPaused == true,
        has_identity = type(protocol.identity) == "table",
        has_drift = type(protocol.drift) == "table",
        has_session = current_session ~= nil,
        has_pending_tab = has_pending_tab,
        is_read_only = current_session ~= nil and current_session.is_read_only == true,
        is_linked_pr = is_linked_pr_session(current_session),
        has_cached_conversation = has_cached_conversation_buffer(current_session),
        local_unsent_count = local_unsent_count,
        is_agent_open = is_agent_open,
        has_live_agent = has_live_agent,
        is_on_diff_line = cursor_view.is_on_diff_line,
        can_comment_file = cursor_view.can_comment_file,
        is_in_changed_worktree_file = cursor_view.is_in_changed_worktree_file,
        is_stream_visible = is_stream_visible,
        comment_mode = current_session ~= nil and comment_mode.get_active_mode_from_session(current_session) or nil,
    }
end

return M

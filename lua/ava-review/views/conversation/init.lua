-- PR conversation view (`:AvaReview conversation`): lists top-level PR issue
-- comments (`anchor.kind == "pr"`) in the main window beside the panel.
local actions = require("ava-review.views.conversation.actions")
local gutter = require("ava-review.views.conversation.gutter")
local diff_view = require("ava-review.views.diff")
local conversation_layout = require("ava-review.views.conversation.layout")
local main_window = require("ava-review.views.main_window")
local stream_view = require("ava-review.views.stream")

local M = {}

local function is_visible(session)
    local state = session and session.conversation
    return state ~= nil
        and state.buf ~= nil
        and vim.api.nvim_buf_is_valid(state.buf)
        and #vim.fn.win_findbuf(state.buf) > 0
end

local function draw_threads(session, state, threads)
    local previous_layout = state.layout
    local layout = conversation_layout.create_layout_from_threads(session, threads, { rule_width = vim.o.columns })
    state.threads = threads
    state.layout = layout
    conversation_layout.paint_buffer(state.buf, layout, previous_layout)
end

--- Redraws the cached threads when the terminal width ('columns') grew past
--- the painted layout's rule width, so the card rules still reach the window
--- edge after the terminal grows. A shrink redraws nothing: the window clips
--- the longer rules.
local function redraw_for_rule_width(session, state)
    if session.closing or session.conversation ~= state or state.threads == nil then
        return
    end
    if not vim.api.nvim_buf_is_valid(state.buf) or #vim.fn.win_findbuf(state.buf) == 0 then
        return
    end
    if state.layout ~= nil and (tonumber(state.layout.rule_width) or 0) >= vim.o.columns then
        return
    end
    draw_threads(session, state, state.threads)
end

-- Redraws the rules on a terminal resize, and when the buffer is shown again
-- outside `show()` (`:b`, `<C-^>`, `<C-o>`) after a resize while it was hidden.
local function watch_terminal_width(session, state)
    local group = vim.api.nvim_create_augroup("ava-review-conversation-width-" .. state.buf, { clear = true })
    vim.api.nvim_create_autocmd("VimResized", {
        group = group,
        callback = function()
            redraw_for_rule_width(session, state)
        end,
    })
    vim.api.nvim_create_autocmd("BufWinEnter", {
        group = group,
        buffer = state.buf,
        callback = function()
            vim.schedule(function()
                redraw_for_rule_width(session, state)
            end)
        end,
    })
    return group
end

local function get_or_create_state(session)
    local existing = session.conversation
    if existing and existing.buf and vim.api.nvim_buf_is_valid(existing.buf) then
        return existing
    end
    local buffer_id = vim.api.nvim_create_buf(false, true)
    local buffer_key = require("ava-review.session").buf_key(session)
    pcall(vim.api.nvim_buf_set_name, buffer_id, "ava-review://conversation/" .. buffer_key)
    vim.bo[buffer_id].buftype = "nofile"
    vim.bo[buffer_id].filetype = "markdown"
    vim.bo[buffer_id].modifiable = true
    vim.api.nvim_buf_set_lines(buffer_id, 0, -1, false, { "Loading PR conversation..." })
    vim.bo[buffer_id].modifiable = false
    local state = { buf = buffer_id, request_id = 0 }
    session.conversation = state
    local width_group = watch_terminal_width(session, state)
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = buffer_id,
        once = true,
        callback = function()
            gutter.detach(buffer_id)
            pcall(vim.api.nvim_del_augroup_by_id, width_group)
            if session.conversation == state then
                session.conversation = nil
            end
        end,
    })
    actions.bind_keys(M, session, buffer_id)
    return state
end

local function scroll_to_target(buffer_id, layout, target)
    if not layout or #(layout.lines or {}) == 0 or not vim.api.nvim_buf_is_valid(buffer_id) then
        return
    end
    local raw_line = target == "summary" and 1 or (layout.conversation_start_line or 1)
    local target_line = math.max(1, math.min(raw_line, #layout.lines))
    for _, window_id in ipairs(vim.fn.win_findbuf(buffer_id)) do
        pcall(vim.api.nvim_win_call, window_id, function()
            vim.fn.winrestview({ lnum = target_line, col = 0, topline = target_line })
        end)
    end
end

local function fetch_and_draw(session, state)
    state.request_id = (state.request_id or 0) + 1
    local request_id = state.request_id
    local buffer_id = state.buf
    require("ava-review.session").request(session, "threads", nil, function(result)
        if session.closing or session.conversation ~= state or state.request_id ~= request_id then
            return
        end
        if not vim.api.nvim_buf_is_valid(buffer_id) then
            return
        end
        draw_threads(session, state, (result and result.threads) or {})
        if state.pending_target then
            local target = state.pending_target
            state.pending_target = nil
            scroll_to_target(buffer_id, state.layout, target)
        end
    end)
end

local function has_cached_buffer(session)
    local existing = session and session.conversation
    return existing ~= nil and existing.buf ~= nil and vim.api.nvim_buf_is_valid(existing.buf)
end

local function is_showing_stream_main(session, window_id)
    local stream_buffer = session.stream and session.stream.buffers and session.stream.buffers.main
    return stream_buffer ~= nil and vim.api.nvim_win_is_valid(window_id) and vim.api.nvim_win_get_buf(window_id) == stream_buffer
end

--- Opens or focuses the unified Diff summary + PR conversation buffer
--- (`ava-review://conversation/<buf_key>`) in `session`'s main window (or `options.win`).
--- `options.target` selects the initial scroll position: `"summary"` opens at
--- line 1 and `"conversation"` (default) opens at the Conversation heading.
--- Optional `options.initial_threads`, `options.restore_view`, and `options.focus`
--- support flicker-free tab cloning.
function M.show(session, options)
    if not session or session.closing then
        return
    end
    if session.is_read_only and not has_cached_buffer(session) then
        return require("ava-review.session").report_read_only(session)
    end
    local show_options = type(options) == "table" and options or {}
    local target = show_options.target == "summary" and "summary" or "conversation"
    local state = get_or_create_state(session)
    local has_restore_view = type(show_options.restore_view) == "table"
    state.pending_target = has_restore_view and nil or target
    local target_window = (show_options.win and vim.api.nvim_win_is_valid(show_options.win)) and show_options.win
        or main_window.find(session)
    diff_view.clear(session, target_window)
    if is_showing_stream_main(session, target_window) then
        stream_view.close_left_window(session)
    end
    if type(show_options.initial_threads) == "table" and not state.layout then
        draw_threads(session, state, show_options.initial_threads)
    end
    vim.api.nvim_win_set_buf(target_window, state.buf)
    gutter.apply_window_options(target_window)
    if show_options.focus ~= false then
        vim.api.nvim_set_current_win(target_window)
    end
    if has_restore_view then
        pcall(vim.api.nvim_win_call, target_window, function()
            vim.fn.winrestview(show_options.restore_view)
        end)
    elseif state.layout then
        scroll_to_target(state.buf, state.layout, target)
    end
    if not session.is_read_only then
        fetch_and_draw(session, state)
    else
        state.pending_target = nil
        redraw_for_rule_width(session, state)
    end
end

--- Updates the PR conversation buffer when it is currently visible.
function M.refresh(session)
    if not session or session.closing or session.is_read_only or not is_visible(session) then
        return
    end
    fetch_and_draw(session, session.conversation)
end

--- Closes and wipes `session`'s PR conversation buffer, if open.
function M.close(session)
    local state = session and session.conversation
    if not state then
        return
    end
    session.conversation = nil
    if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
        main_window.release_windows(state.buf)
        pcall(vim.api.nvim_buf_delete, state.buf, { force = true })
    end
end

return M

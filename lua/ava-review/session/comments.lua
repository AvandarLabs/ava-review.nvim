-- Comment, comment-mode, thread navigation, suggestion, conversation, and
-- review-submit commands attached onto `ava-review.session`.
local comment_mode = require("ava-review.comments.mode")
local session_core = require("ava-review.session.core")

local M = {}

local LOCKED_LOCAL_MODE_MESSAGE = "comment mode is locked to [local] in local review (no linked PR); run :AvaReview sync once a PR is open"

local function ava_review()
    return require("ava-review")
end

local function is_stream_buffer(session, buffer)
    local buffers = session.stream and session.stream.buffers
    return buffers ~= nil and (buffer == buffers.main or buffer == buffers.left)
end

local function get_line_range_from_options(window, options)
    local has_range = (options.range ~= nil and options.range > 0) or (options.range == nil and options.line1 ~= nil)
    if has_range then
        local first_input = options.line1
        local second_input = options.line2 or first_input
        return math.min(first_input, second_input), math.max(first_input, second_input)
    end
    local cursor_line = vim.api.nvim_win_get_cursor(window)[1]
    return cursor_line, cursor_line
end

local function stream_file_path(session, window)
    local layout = session.stream and session.stream.layout
    if not layout then
        return nil
    end
    local cursor_line = vim.api.nvim_win_get_cursor(window)[1]
    local file = require("ava-review.render.stream").find_file_at_line(layout, cursor_line)
    return file and file.path or nil
end

local function create_anchor_from_stream(session, window, options)
    local stream = require("ava-review.views.stream")
    if options.file then
        local file_path = stream_file_path(session, window)
        if not file_path then
            return nil, "no changed file under the cursor"
        end
        return { file = file_path, kind = "file", side = "RIGHT" }
    end
    local first_line, last_line = get_line_range_from_options(window, options)
    local anchor = stream.anchor_at_range(session, window, first_line, last_line)
    if not anchor then
        return nil, "cannot anchor a comment on this line or range"
    end
    return anchor
end

local function create_anchor_from_diff(session, window, buffer, options)
    local path = vim.b[buffer].ava_review_base_path
    local side = "LEFT"
    if type(path) ~= "string" or path == "" then
        path = require("ava-review.views.diff").buffer_to_changed_path(session, buffer)
        side = "RIGHT"
    end
    if not path then
        return nil, "move to a changed file or the review stream to comment"
    end
    if options.file then
        return { file = path, kind = "file", side = "RIGHT" }
    end
    local first_line, last_line = get_line_range_from_options(window, options)
    local kind = "line"
    if first_line ~= last_line then
        kind = "range"
    end
    return { file = path, kind = kind, side = side, start = first_line, ["end"] = last_line }
end

local function has_explicit_range(options)
    return type(options.range) == "number" and options.range > 0
end

local function comment_request(options)
    if options.suggest == true then
        return "suggest"
    end
    if options.file == true then
        return "file"
    end
    return "versatile"
end

local function diff_file_path(session, buffer)
    local path = vim.b[buffer].ava_review_base_path
    if type(path) == "string" and path ~= "" then
        return path
    end
    return require("ava-review.views.diff").buffer_to_changed_path(session, buffer)
end

--- Returns the commentable sidebar location under the cursor when the current
--- buffer is `session`'s panel, or nil otherwise.
local function describe_panel_location(session)
    local panel = session.panel
    if not panel or vim.api.nvim_get_current_buf() ~= panel.buf then
        return nil
    end
    local info = require("ava-review.views.panel").get_row_under_cursor(session)
    local row = info and info.row or nil
    if row == nil then
        return { is_on_diff_line = false, is_pr_surface = false }
    end
    return {
        is_on_diff_line = false,
        file_path = row.kind == "file" and row.path or nil,
        is_pr_surface = row.kind == "summary" or row.kind == "conversation",
    }
end

--- Where a comment can land: a diff line, a file, a PR conversation surface, or none.
local function describe_location(session, window, buffer)
    local panel_location = describe_panel_location(session)
    if panel_location then
        return panel_location
    end
    local conversation = session.conversation
    if conversation ~= nil and conversation.buf == buffer then
        return { is_on_diff_line = false, is_pr_surface = true }
    end
    if is_stream_buffer(session, buffer) then
        local cursor_line = vim.api.nvim_win_get_cursor(window)[1]
        local anchor = require("ava-review.views.stream").anchor_at_range(session, window, cursor_line, cursor_line)
        local is_on_diff_line = anchor ~= nil and (anchor.kind == "line" or anchor.kind == "range")
        return { is_on_diff_line = is_on_diff_line, file_path = stream_file_path(session, window) }
    end
    local path = diff_file_path(session, buffer)
    return { is_on_diff_line = path ~= nil, file_path = path }
end

local function create_line_anchor(session, window, buffer, options)
    if is_stream_buffer(session, buffer) then
        return create_anchor_from_stream(session, window, options)
    end
    return create_anchor_from_diff(session, window, buffer, options)
end

local function create_static_anchor(kind, file_path)
    if kind == "pr" then
        return { kind = "pr", side = "RIGHT" }
    end
    return { file = file_path, kind = "file", side = "RIGHT" }
end

--- Line, file, or standalone PR anchor for `options`, using the only available
--- comment when the cursor is not on a diff line.
local function create_comment_anchor(session, window, buffer, options)
    if comment_request(options) == "suggest" or has_explicit_range(options) then
        return create_line_anchor(session, window, buffer, options)
    end
    local location = describe_location(session, window, buffer)
    local request = comment_request(options)
    if location.is_on_diff_line == true and request == "versatile" then
        return create_line_anchor(session, window, buffer, options)
    end
    local kind, error_message = require("ava-review.comments.target").classify_comment_kind(location, request)
    if kind == "file" or kind == "pr" then
        return create_static_anchor(kind, location.file_path)
    end
    if kind == "line" then
        return create_line_anchor(session, window, buffer, options)
    end
    return nil, error_message
end

local function expand_session_threads(session)
    session.threads_expanded = not session.threads_expanded
    require("ava-review.views.threads").redraw_all(session)
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        require("ava-review.views.stream").refresh(tab_session, true)
    end
end

local function jump_session_thread(session, step)
    local buffer = vim.api.nvim_get_current_buf()
    if is_stream_buffer(session, buffer) then
        return require("ava-review.views.stream").jump(session, "threads", step)
    end
    require("ava-review.views.threads").jump(session, step)
end

local function open_session_popup(session)
    local window = vim.api.nvim_get_current_win()
    local buffer = vim.api.nvim_win_get_buf(window)
    local line = vim.api.nvim_win_get_cursor(window)[1]
    local threads = is_stream_buffer(session, buffer)
            and require("ava-review.views.stream").threads_at_cursor(session, line, window)
        or require("ava-review.views.threads").threads_at_cursor(session, buffer, line)
    require("ava-review.comments.popup").open(session, threads)
end

local function open_session_comment(session, options)
    local comment_options = options or {}
    local window = vim.api.nvim_get_current_win()
    local buffer = vim.api.nvim_win_get_buf(window)
    local anchor, error_message = create_comment_anchor(session, window, buffer, comment_options)
    if not anchor then
        return ava_review().error(error_message)
    end
    require("ava-review.comments.compose").open_new(session, anchor, { suggest = comment_options.suggest == true })
end

local function refresh_comment_mode_ui(session)
    if type(session) == "table" then
        for _, tab_session in ipairs(session_core.list_tabs(session)) do
            if tab_session.panel ~= nil then
                require("ava-review.views.panel").render(tab_session, tab_session.view or {})
            end
        end
    end
    if #vim.api.nvim_list_uis() > 0 then
        pcall(vim.cmd, "redrawstatus!")
    end
end

local function set_session_comment_mode(session_module, session, target_mode)
    if not comment_mode.is_valid_mode(target_mode) then
        ava_review().error(("invalid comment mode %q; expected github or local"):format(tostring(target_mode)))
        return false
    end
    if session.is_read_only then
        session_module.report_read_only(session)
        return false
    end
    if comment_mode.is_unlinked_local_session(session) then
        if target_mode == "github" then
            ava_review().info(LOCKED_LOCAL_MODE_MESSAGE)
            return false
        end
        refresh_comment_mode_ui(session)
        ava_review().info("comment mode: [local]")
        return true
    end
    session.compose_destination = target_mode
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        if tab_session.compose ~= nil then
            require("ava-review.comments.compose.editor").sync_destination(tab_session, target_mode)
        end
    end
    refresh_comment_mode_ui(session)
    ava_review().success(("comment mode: %s"):format(comment_mode.build_badge_from_mode(target_mode)))
    return true
end

local function toggle_session_comment_mode(session_module, session)
    if session.is_read_only then
        session_module.report_read_only(session)
        return false
    end
    if comment_mode.is_unlinked_local_session(session) then
        ava_review().info(LOCKED_LOCAL_MODE_MESSAGE)
        return false
    end
    local current_mode = comment_mode.get_active_mode_from_session(session)
    return set_session_comment_mode(session_module, session, comment_mode.toggle_mode_value(current_mode))
end

local function attach_comment_mode_commands(session_module)
    --- Re-renders `session`'s sidebar panel (when open) and redraws statuslines
    --- across all windows so comment-mode indicators stay current after toggles.
    session_module.refresh_comment_mode_ui = refresh_comment_mode_ui

    --- Sets `session`'s sticky default comment mode to `target_mode` (`"github"`
    --- or `"local"`), respecting read-only and locked-local session guards.
    session_module.set_comment_mode = function(session, target_mode)
        return set_session_comment_mode(session_module, session, target_mode)
    end

    --- Toggles `session`'s sticky default comment mode between `"github"` and
    --- `"local"`, reporting clear feedback in read-only or unlinked local sessions.
    session_module.toggle_comment_mode = function(session)
        return toggle_session_comment_mode(session_module, session)
    end

    --- `:AvaReview comment-mode <github|local>`: sets the active tab's comment mode.
    session_module.set_comment_mode_current = function(target_mode)
        return session_module.with_current(function(session)
            return set_session_comment_mode(session_module, session, target_mode)
        end)
    end

    --- `:AvaReview comment-mode` / `gm`: toggles the active tab's default comment mode.
    session_module.toggle_comment_mode_current = function()
        return session_module.with_current(function(session)
            return toggle_session_comment_mode(session_module, session)
        end)
    end
end

local function attach_thread_and_compose_commands(session_module)
    --- `:AvaReview expand`: toggles inline expansion of review threads across diff and
    --- stream views in the current review tab.
    session_module.expand_current = function()
        return session_module.with_current(expand_session_threads)
    end

    --- `]t` / `[t`: jumps to the next (`step > 0`) or previous (`step < 0`)
    --- review thread in the current review tab.
    session_module.jump_thread_current = function(step)
        return session_module.with_current(function(session)
            return jump_session_thread(session, step)
        end)
    end

    --- `gt`: opens the floating thread popup for review threads at the cursor in
    --- the current review tab.
    session_module.popup_current = function()
        return session_module.with_current(open_session_popup)
    end

    --- `:AvaReview comment` / `gc` / `gf` / `gC`: opens the comment compose float
    --- anchored to the cursor line, range, file, or PR surface in the current tab.
    session_module.comment_current = function(options)
        return session_module.with_current(function(session)
            return open_session_comment(session, options)
        end)
    end

    --- `:AvaReview pr-comment` / `gp`: opens the compose float for a standalone pull
    --- request conversation comment in the current review tab.
    session_module.pr_comment_current = function()
        return session_module.with_current(function(session)
            require("ava-review.comments.compose").open_new(session, { kind = "pr", side = "RIGHT" })
        end)
    end
end

local function attach_review_surface_commands(session_module)
    --- `:AvaReview summary`: opens the pull request summary and diff stats view in the
    --- current review tab.
    session_module.summary_current = function()
        return session_module.with_current(function(session)
            require("ava-review.views.conversation").show(session, { target = "summary" })
        end)
    end

    --- `:AvaReview conversation`: opens the pull request conversation view in the
    --- current review tab.
    session_module.conversation_current = function()
        return session_module.with_current(function(session)
            require("ava-review.views.conversation").show(session, { target = "conversation" })
        end)
    end

    --- `:AvaReview suggest`: drafts a GitHub suggestion comment from the current edited
    --- line in the current review tab.
    session_module.suggest_current = function()
        return session_module.with_current(function(session)
            require("ava-review.comments.suggest").run(session)
        end)
    end

    --- `:AvaReview submit` / `gs`: opens the review submission preview modal for the
    --- current review tab.
    session_module.submit_current = function()
        return session_module.with_current(function(session)
            require("ava-review.views.submit").open(session)
        end)
    end
end

--- Attaches thread, comment, comment-mode, conversation, suggest, and submit
--- commands onto `session_module`.
function M.attach(session_module)
    attach_comment_mode_commands(session_module)
    attach_thread_and_compose_commands(session_module)
    attach_review_surface_commands(session_module)
end

return M

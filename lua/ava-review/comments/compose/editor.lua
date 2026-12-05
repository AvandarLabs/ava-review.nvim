-- Floating markdown compose editor window, keybindings, wipeout guards,
-- suggestion fence insertion, and docked reply-history lifecycle.
local comment_mode = require("ava-review.comments.mode")
local mentions = require("ava-review.comments.mentions")
local render_threads = require("ava-review.render.threads")
local reply_history = require("ava-review.comments.reply_history")
local wizard_window = require("ava-review.tui.wizard.window")

local M = {}

--- Advances and returns `session`'s compose request token to cancel stale async prefills.
function M.next_request_id(session)
    if not session then
        return 0
    end
    session.compose_request_id = (session.compose_request_id or 0) + 1
    return session.compose_request_id
end

--- Closes the active floating compose buffer (and any docked history pane) for `session`.
function M.close(session)
    if not session then
        return
    end
    M.next_request_id(session)
    local compose = session.compose
    if not compose then
        return
    end
    session.compose = nil
    wizard_window.close_handle(compose.win, compose.buf)
    wizard_window.close_handle(compose.history_win, compose.history_buf)
end

local function buffer_body(buffer_id)
    return table.concat(vim.api.nvim_buf_get_lines(buffer_id, 0, -1, false), "\n")
end

local function insert_suggestion_fence(session, buffer_id, anchor)
    if not anchor or (anchor.kind ~= "line" and anchor.kind ~= "range") then
        return require("ava-review").info("suggestion blocks apply to line or range comments")
    end
    local compose = session and session.compose
    require("ava-review.session").request(session, "anchoredLines", { anchor = anchor }, function(result)
        if session.closing or session.compose ~= compose or not vim.api.nvim_buf_is_valid(buffer_id) then
            return
        end
        local window_id = compose and compose.win
        if not window_id or not vim.api.nvim_win_is_valid(window_id) then
            return
        end
        local fence = { "```suggestion" }
        for line in ((result and result.text or "") .. "\n"):gmatch("(.-)\n") do
            fence[#fence + 1] = line
        end
        fence[#fence + 1] = "```"
        local row = vim.api.nvim_win_get_cursor(window_id)[1]
        vim.api.nvim_buf_set_lines(buffer_id, row, row, false, fence)
    end)
end

--- Formats an anchor into a short location label for compose window titles.
function M.build_location_from_anchor(anchor)
    if not anchor or anchor.kind == "pr" then
        return "PR Conversation"
    end
    local file = type(anchor.file) == "string" and anchor.file or ""
    if anchor.kind == "file" then
        return file
    end
    local start_line = type(anchor.start) == "number" and anchor.start or nil
    local end_line = type(anchor["end"]) == "number" and anchor["end"] or nil
    if anchor.kind == "range" and start_line and end_line and start_line ~= end_line then
        return ("%s:%d-%d"):format(file, start_line, end_line)
    end
    return ("%s:%d"):format(file, end_line or start_line or 1)
end

--- Formats a compose destination `origin` (`"local"` or `"github"`) into
--- its short mode badge (`"[local]"` or `"[github]"`).
--- Used by the compose title builders so every compose float shares one
--- badge format.
function M.build_badge_from_origin(origin)
    return comment_mode.build_badge_from_mode(origin)
end

--- Formats the compose float border title for `anchor` and destination
--- `origin` as `"[<mode>] <location>"`.
--- Called by `open_new` and `update_compose_window_title` (for
--- `flip_destination` and `sync_destination`) when opening or updating a new
--- comment window.
function M.build_title_from_anchor(anchor, origin)
    return M.build_badge_from_origin(origin) .. " " .. M.build_location_from_anchor(anchor)
end

--- Formats the reply compose float border title for `origin` as
--- `"[local] Reply"` or `"[github] Reply"`.
--- Called by `open_reply`.
function M.build_reply_title_from_origin(origin)
    return M.build_badge_from_origin(origin) .. " Reply"
end

--- Formats the edit compose float border title for `origin` as
--- `"[local] Edit"` or `"[github] Edit"`.
--- Called by `open_edit`.
function M.build_edit_title_from_origin(origin)
    return M.build_badge_from_origin(origin) .. " Edit"
end

--- Formats the promote compose float border title for `anchor` as
--- `"[github] Promote · <location>"`.
--- Called by `open_promote` when promoting a local thread to GitHub.
function M.build_promote_title_from_anchor(anchor)
    return M.build_badge_from_origin("github") .. " Promote · " .. M.build_location_from_anchor(anchor)
end

local function build_footer(can_toggle_destination, is_local_only, is_unlinked_local, has_history)
    if is_unlinked_local then
        return " <C-s> save · local review (no linked PR) · q cancel "
    end
    if is_local_only then
        return " <C-s> save · local only (unpushed file) · q cancel "
    end
    if can_toggle_destination then
        return " <C-s> save · <C-g> flip dest · <M-s> other dest · <C-g>s suggest · q cancel "
    end
    if has_history then
        return " <C-s> save · <Tab> thread · <C-g>s suggest · @ mention · q cancel "
    end
    return " <C-s> save · <C-g>s suggest · @ mention · q cancel "
end

local function submit_compose(session, buffer_id, on_submit, origin)
    if not vim.api.nvim_buf_is_valid(buffer_id) then
        return
    end
    if session and session.is_read_only then
        return require("ava-review.session").report_read_only(session)
    end
    local text = buffer_body(buffer_id)
    if vim.trim(text) == "" then
        return require("ava-review").error("comment body cannot be empty")
    end
    pcall(vim.cmd, "stopinsert")
    M.close(session)
    on_submit(text, origin)
end

local function update_compose_window_title(compose)
    vim.api.nvim_win_set_config(compose.win, {
        title = " " .. M.build_title_from_anchor(compose.anchor, compose.origin) .. " ",
        title_pos = "center",
    })
end

--- Updates an open toggleable compose float's destination and border title to
--- `origin` so external mode toggles (`:AvaReview comment-mode`) stay in sync with
--- an active new-comment box. Called by `set_session_comment_mode`.
function M.sync_destination(session, origin)
    local compose = type(session) == "table" and session.compose or nil
    if not compose or not compose.allow_destination_toggle or not vim.api.nvim_win_is_valid(compose.win) then
        return
    end
    compose.origin = origin
    update_compose_window_title(compose)
end

local function flip_destination(session, compose)
    if not vim.api.nvim_win_is_valid(compose.win) then
        return
    end
    compose.origin = comment_mode.toggle_mode_value(compose.origin)
    session.compose_destination = compose.origin
    update_compose_window_title(compose)
    local session_module = require("ava-review.session")
    if type(session_module.refresh_comment_mode_ui) == "function" then
        session_module.refresh_comment_mode_ui(session)
    end
end

local function create_cancel_handler(session, buffer_id, initial_text)
    return function()
        if vim.api.nvim_buf_is_valid(buffer_id) and buffer_body(buffer_id) ~= initial_text then
            if vim.fn.confirm("Discard unsaved comment text?", "&Discard\n&Keep editing", 2) ~= 1 then
                return
            end
        end
        M.close(session)
    end
end

local function bind_compose_keys(session, compose, options, on_cancel, on_submit)
    local buffer_id = compose.buf
    vim.keymap.set({ "n", "i" }, "<C-s>", on_submit, { buffer = buffer_id, silent = true, desc = "Save comment" })
    if options.allow_destination_toggle then
        vim.keymap.set({ "n", "i" }, "<M-s>", function()
            submit_compose(session, buffer_id, options.on_submit, comment_mode.toggle_mode_value(compose.origin))
        end, { buffer = buffer_id, silent = true, desc = "Save comment to other destination" })
        vim.keymap.set("n", "<C-g>", function()
            flip_destination(session, compose)
        end, { buffer = buffer_id, nowait = true, silent = true, desc = "Flip comment destination" })
        vim.keymap.set("i", "<C-g>", function()
            flip_destination(session, compose)
        end, { buffer = buffer_id, silent = true, desc = "Flip comment destination" })
    end
    vim.keymap.set("n", "q", on_cancel, { buffer = buffer_id, nowait = true, silent = true, desc = "Cancel comment" })
    vim.keymap.set("n", "<Esc>", on_cancel, { buffer = buffer_id, nowait = true, silent = true, desc = "Cancel comment" })
    vim.keymap.set("i", "<C-g>s", function()
        insert_suggestion_fence(session, buffer_id, options.anchor)
    end, { buffer = buffer_id, nowait = true, silent = true, desc = "Insert GitHub suggestion block" })
end

local function register_wipeout_guard(session, compose, wiped_buffer_id)
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = wiped_buffer_id,
        once = true,
        callback = function()
            if session.compose ~= compose then
                return
            end
            session.compose = nil
            if wiped_buffer_id ~= compose.buf then
                wizard_window.close_handle(compose.win, compose.buf)
            end
            if wiped_buffer_id ~= compose.history_buf then
                wizard_window.close_handle(compose.history_win, compose.history_buf)
            end
        end,
    })
end

local function create_editor_geometry_from_thread(history_thread)
    local has_messages = type(history_thread) == "table"
        and type(history_thread.messages) == "table"
        and #history_thread.messages > 0
    if has_messages then
        local history_layout = render_threads.create_popup_layout_from_threads(
            { history_thread },
            { include_footer = false }
        )
        local geometry = reply_history.create_stacked_geometry(vim.o.lines, vim.o.columns, #history_layout.lines)
        return geometry, history_layout
    end
    local width = math.min(86, math.max(54, vim.o.columns - 12))
    local height = 12
    return {
        width = width,
        col = math.max(2, math.floor((vim.o.columns - width) / 2)),
        reply_row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1),
        reply_height = height,
    }, nil
end

local function attach_docked_history(session, compose, thread, history_layout, geometry, on_cancel, on_submit)
    local history = reply_history.open(thread, geometry, {
        on_focus_reply = function()
            if vim.api.nvim_win_is_valid(compose.win) then
                vim.api.nvim_set_current_win(compose.win)
            end
        end,
        on_cancel = on_cancel,
        on_submit = on_submit,
    }, history_layout)
    compose.history_buf = history.buf
    compose.history_win = history.win
    local focus_history = function()
        if vim.api.nvim_win_is_valid(history.win) then
            vim.api.nvim_set_current_win(history.win)
        end
    end
    vim.keymap.set("n", "<Tab>", focus_history, { buffer = compose.buf, nowait = true, silent = true, desc = "Focus thread history" })
    vim.keymap.set("n", "<C-w>k", focus_history, { buffer = compose.buf, nowait = true, silent = true, desc = "Focus thread history" })
    register_wipeout_guard(session, compose, history.buf)
end

local function open_compose_window(buffer_id, geometry, options, has_history)
    local window_id = vim.api.nvim_open_win(buffer_id, true, {
        relative = "editor",
        row = geometry.reply_row,
        col = geometry.col,
        width = geometry.width,
        height = geometry.reply_height,
        style = "minimal",
        border = "rounded",
        title = " " .. options.title .. " ",
        title_pos = "center",
        footer = build_footer(
            options.allow_destination_toggle,
            options.is_local_only,
            options.is_unlinked_local,
            has_history
        ),
        footer_pos = "center",
    })
    vim.api.nvim_set_option_value("wrap", true, { win = window_id, scope = "local" })
    return window_id
end

--- Opens the floating compose editor for `session`, optionally docking a
--- read-only thread history pane above it when `options.history_thread` has messages.
function M.open(session, options)
    if session and session.is_read_only then
        return require("ava-review.session").report_read_only(session)
    end
    M.close(session)
    local buffer_id = vim.api.nvim_create_buf(false, true)
    vim.bo[buffer_id].buftype = "nofile"
    vim.bo[buffer_id].bufhidden = "wipe"
    vim.bo[buffer_id].filetype = "markdown"
    local initial_text = options.initial_text or ""
    vim.api.nvim_buf_set_lines(buffer_id, 0, -1, false, vim.split(initial_text, "\n", { plain = true }))
    local geometry, history_layout = create_editor_geometry_from_thread(options.history_thread)
    local has_history = history_layout ~= nil
    local window_id = open_compose_window(buffer_id, geometry, options, has_history)
    local compose = {
        buf = buffer_id,
        win = window_id,
        origin = options.origin,
        anchor = options.anchor,
        allow_destination_toggle = options.allow_destination_toggle == true,
    }
    session.compose = compose
    local on_cancel = create_cancel_handler(session, buffer_id, initial_text)
    local on_submit = function()
        submit_compose(session, buffer_id, options.on_submit, compose.origin)
    end
    register_wipeout_guard(session, compose, buffer_id)
    mentions.attach(session, buffer_id)
    bind_compose_keys(session, compose, options, on_cancel, on_submit)
    if has_history then
        attach_docked_history(session, compose, options.history_thread, history_layout, geometry, on_cancel, on_submit)
    end
    return buffer_id
end

return M

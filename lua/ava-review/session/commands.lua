-- User-facing `:AvaReview` session actions (`sync`, `push`, `close`, `toggle`,
-- `stream`, `agent`, `send`, `prepass`) attached onto `ava-review.session`.
local session_core = require("ava-review.session.core")
local crash = require("ava-review.session.crash")
local progress = require("ava-review.session.progress")

local M = {}

local function ava_review()
    return require("ava-review")
end

local function on_sync_error(session_module, session, progress_handle, sync_error)
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        if tab_session.loading then
            require("ava-review.views.loading").close(tab_session)
        end
    end
    local auth = require("ava-review.auth")
    if auth.is_rpc_auth_error(sync_error) then
        if progress_handle then
            progress_handle:cancel()
        end
        return auth.prompt_and_resume({
            key = session_core.build_sync_auth_key(session),
            is_background = false,
            on_authenticated = function()
                local live = session_core.find_preferred_tab(session)
                if live and not live.closing and live.client then
                    session_module.sync(live)
                end
            end,
        })
    end
    local clean_message = crash.build_clean_text_from_raw(sync_error.message)
    if session.mode == "local" and clean_message:find("no open pull request found", 1, true) ~= nil then
        if progress_handle then
            progress_handle:cancel()
        end
        return ava_review().info(clean_message)
    end
    local failure_message = "sync failed: " .. clean_message
    if progress_handle then
        return progress_handle:fail(failure_message)
    end
    return ava_review().error(failure_message)
end

local function sync_session(session_module, session)
    if session.is_read_only then
        return session_module.report_read_only(session)
    end
    if not session.client then
        local reopen_hint = session.number and (":AvaReview open %d"):format(session.number) or ":AvaReview local"
        return ava_review().error(
            ("the review engine for %s is not running; run %s"):format(crash.build_session_label(session), reopen_hint)
        )
    end
    local progress_handle = not session.loading and progress.start(session, "sync", nil) or nil
    session.client:request("sync", nil, function(sync_error, view)
        if session.closing then
            if progress_handle then
                progress_handle:cancel()
            end
            return
        end
        if sync_error then
            return on_sync_error(session_module, session, progress_handle, sync_error)
        end
        if progress_handle then
            progress_handle:cancel()
        end
        session_module.show(session, view)
    end)
end

local function push_session(session_module, session)
    session_module.request(session, "push", nil, function(result)
        if type(result) == "table" and type(result.view) == "table" then
            session_module.show(session, result.view)
        end
        local sync_error = type(result) == "table" and crash.build_clean_text_from_raw(result.syncError) or ""
        if sync_error ~= "" then
            ava_review().warn("pushed, but GitHub resync failed: " .. sync_error)
        end
    end, nil, {
        success_message = function(result)
            local short_sha = crash.build_clean_text_from_raw(type(result) == "table" and result.headSha or ""):sub(1, 7)
            return ("pushed %s"):format(short_sha)
        end,
    })
end

local function refresh_worktree_session(session_module, session, renames, on_done)
    local params = (type(renames) == "table" and #renames > 0) and { renames = renames } or vim.empty_dict()
    session_module.request(session, "refreshWorktree", params, function(view)
        if type(view) == "table" then
            session_module.show(session, view)
        end
        if type(on_done) == "function" then
            on_done(view)
        end
    end, function(request_error)
        if type(on_done) == "function" then
            on_done(nil, request_error)
        end
    end)
end

local function redraw_all_session_views(session_module, mode)
    for _, session in pairs(session_module.by_tab) do
        if session.client and not session.is_read_only then
            require("ava-review.views.diff").redraw_all(session)
            require("ava-review.views.stream").refresh(session, true)
        end
    end
    ava_review().success(("%s view"):format(mode))
end

local function find_agent_session(session_module)
    local current_buffer = vim.api.nvim_get_current_buf()
    if vim.bo[current_buffer].buftype == "terminal" then
        for _, candidate in pairs(session_module.by_tab or {}) do
            if candidate.agent and candidate.agent.buf == current_buffer then
                return candidate
            end
        end
    end
    local current_session = session_module.current()
    if current_session then
        return current_session
    end
    for _, candidate in pairs(session_module.by_tab or {}) do
        if candidate.agent and candidate.agent.buf == current_buffer then
            return candidate
        end
    end
    return nil
end

local function attach_agent_commands(session_module)
    --- `:AvaReview agent [claude|codex]`: toggles the interactive agent terminal panel
    --- for the current review, optionally selecting the provider when opening.
    function session_module.agent_current(agent_kind)
        local session = find_agent_session(session_module)
        if not session then
            return ava_review().error("no pull request is open in this tab")
        end
        return require("ava-review.agent").toggle(session, agent_kind)
    end

    --- `:AvaReview send`: sends unsent local review threads to the interactive agent panel.
    function session_module.send_current()
        return session_module.with_current(function(session)
            require("ava-review.agent").send(session)
        end)
    end

    --- `:AvaReview prep` asks the agent to prepare shared review artifacts.
    function session_module.prep_current()
        return session_module.with_current(function(session)
            require("ava-review.agent").prep(session)
        end)
    end

    --- `:AvaReview retarget` resumes a review paused after checkout or base drift.
    function session_module.retarget_current()
        return session_module.with_current(function(session)
            return session_module.request(session, "retargetReview", {}, function(view)
                if type(view) == "table" then
                    session.view = view
                    local context = view.localContext
                    if type(context) == "table" then
                        session.comparison = context.comparison
                    end
                    for _, tab in ipairs(session_core.list_tabs(session)) do
                        require("ava-review.views.panel").render(tab, view)
                        require("ava-review.views.diff").redraw_all(tab)
                    end
                end
            end)
        end)
    end

    --- `:AvaReview prepass`: sends a pre-pass review prompt to the interactive agent panel.
    function session_module.prepass_current()
        return session_module.with_current(function(session)
            require("ava-review.agent").prepass(session)
        end)
    end
end

local function find_editor_window_for_viewed(session, origin_window)
    if session.diff and session.diff.splits then
        for editor_window, split_info in pairs(session.diff.splits) do
            if split_info.base_win == origin_window then
                return editor_window
            end
        end
    end
    return origin_window
end

local function toggle_viewed_in_session(session_module, session)
    local buffer = vim.api.nvim_get_current_buf()
    if session.panel and buffer == session.panel.buf then
        return require("ava-review.views.panel").toggle_viewed_under_cursor(session)
    end
    local stream_buffers = session.stream and session.stream.buffers
    if stream_buffers and (buffer == stream_buffers.main or buffer == stream_buffers.left) then
        return require("ava-review.views.stream").toggle_viewed(session)
    end
    local path = vim.b[buffer].ava_review_base_path
    if type(path) ~= "string" or path == "" then
        path = require("ava-review.views.diff").buffer_to_changed_path(session, buffer)
    end
    if not path then
        return ava_review().error("move to a changed file, directory, or the full diff view to toggle viewed")
    end
    local viewed
    for _, file in ipairs((session.view and session.view.files) or {}) do
        if file.path == path then
            viewed = file.viewed
        end
    end
    local target_window = find_editor_window_for_viewed(session, vim.api.nvim_get_current_win())
    local should_mark_viewed = viewed ~= "VIEWED"
    session_module.request(session, "setViewed", { path = path, viewed = should_mark_viewed }, function(updated_view)
        if should_mark_viewed then
            require("ava-review.views.panel").advance_after_viewed(session, updated_view, { path }, {
                focus_next = true,
                target_win = target_window,
            })
        end
    end)
end

local function close_current_session(session_module, forget)
    local current_tab = vim.api.nvim_get_current_tabpage()
    if not session_module.current() and session_module.close_pending_tab and session_module.close_pending_tab(current_tab) then
        return
    end
    return session_module.with_current(function(session)
        forget(session, true)
    end)
end

local function set_session_view_mode(session_module, mode)
    if mode ~= "unified" and mode ~= "split" then
        return ava_review().error(("invalid diff view %q; expected unified or split"):format(tostring(mode)))
    end
    require("ava-review.view_mode").set(mode)
    redraw_all_session_views(session_module, mode)
end

local function attach_mode_and_close_commands(session_module, forget)
    --- `:AvaReview close`: closes the current tab's review session, or cancels and
    --- closes a pending checkout tab.
    session_module.close_current = function()
        return close_current_session(session_module, forget)
    end

    --- `:AvaReview toggle`: flips the diff view mode between `"unified"` and `"split"`
    --- and redraws every live review session.
    session_module.toggle_view = function()
        redraw_all_session_views(session_module, require("ava-review.view_mode").toggle())
    end

    --- `:AvaReview toggle <unified|split>`: sets the diff view mode to `mode` and
    --- redraws every live review session, reporting an error for invalid values.
    session_module.set_view_mode = function(mode)
        return set_session_view_mode(session_module, mode)
    end

    --- `:AvaReview stream` / `gF`: opens and focuses the full branch diff stream for
    --- the current review tab.
    session_module.stream_current = function()
        return session_module.with_current(function(session)
            require("ava-review.views.stream").show(session, { focus = true })
        end)
    end
end

local function attach_panel_and_layout_commands(session_module)
    --- `:AvaReview panel` / `gP`: toggles the file-tree sidebar panel for the current
    --- review tab.
    session_module.panel_current = function()
        return session_module.with_current(function(session)
            require("ava-review.views.panel").toggle(session)
        end)
    end

    --- Opens the sidebar item under the cursor in `target_mode` (`"tab"`,
    --- `"vsplit"`, or `"split"`) for the current review tab.
    session_module.panel_open_current = function(target_mode)
        return session_module.with_current(function(session)
            require("ava-review.views.panel").open_under_cursor(session, target_mode)
        end)
    end

    --- `:AvaReview reset-layout` / `<C-w>=`: restores default sidebar and agent sizes
    --- and equalizes editor splits in the current review tab.
    session_module.reset_layout_current = function()
        return session_module.with_current(function(session)
            require("ava-review.views.layout").reset(session)
        end)
    end

    --- `gv`: toggles GitHub viewed status for the changed file, directory, or
    --- stream section under the cursor in the current review tab.
    session_module.toggle_viewed_current = function()
        return session_module.with_current(function(session)
            toggle_viewed_in_session(session_module, session)
        end)
    end
end

--- Attaches sync, push, close, view-toggle, stream, and coding-agent command
--- handlers onto `session_module`, delegating teardown to `forget`.
function M.attach(session_module, forget)
    --- Asks the engine to sync `session` with GitHub now; the panel, the stream
    --- and the diffs redraw from the answer, and a failure is reported to the
    --- user.
    function session_module.sync(session)
        return sync_session(session_module, session)
    end

    --- Pushes local commits on `HEAD` to `session`'s pull request branch and
    --- refreshes the session view.
    function session_module.push(session)
        return push_session(session_module, session)
    end

    --- Sends `refreshWorktree` to the engine with optional `renames` pairs,
    --- redraws the panel, diffs, and stream, and invokes `on_done(view, err)`.
    function session_module.refresh_worktree(session, renames, on_done)
        return refresh_worktree_session(session_module, session, renames, on_done)
    end

    --- `:AvaReview sync`: syncs the current tab's session now.
    function session_module.sync_current()
        return session_module.with_current(session_module.sync)
    end

    --- `:AvaReview push`: pushes local `HEAD` commits for the current tab's review session.
    function session_module.push_current()
        return session_module.with_current(session_module.push)
    end

    attach_mode_and_close_commands(session_module, forget)
    attach_panel_and_layout_commands(session_module)
    attach_agent_commands(session_module)
end

return M

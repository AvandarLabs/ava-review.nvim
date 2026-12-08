-- Handles engine JSON-RPC notifications (`event`, `protocolError`) for an
-- active pull-request review session, including worktree status and head moves.
local session_core = require("ava-review.session.core")
local crash = require("ava-review.session.crash")
local panel = require("ava-review.views.panel")

local M = {}

local function ava_review()
    return require("ava-review")
end

local function apply_session_view(session, incoming_view)
    if type(incoming_view) == "table" then
        session.view = incoming_view
    end
    if session.is_read_only == true and type(session.view) == "table" then
        session.view.isReadOnly = true
    end
end

local function has_git_segment(path)
    return path == ".git"
        or path:find("^%.git/") ~= nil
        or path:find("/%.git/") ~= nil
        or path:find("/%.git$") ~= nil
end

--- Whether `candidate` is a safe plain relative path inside `session.worktree`
--- with no control bytes and no `.git` path segment.
function M.is_safe_worktree_path(session, candidate)
    if type(candidate) ~= "string" or candidate == "" or candidate:find("%c") ~= nil or has_git_segment(candidate) then
        return false
    end
    local full_path = session.worktree .. "/" .. candidate
    return require("ava-review.views.diff").name_to_relative_path(session.worktree, full_path) == candidate
end

--- Filters `raw_paths` down to safe worktree-relative paths for `session`.
function M.collect_safe_worktree_paths(session, raw_paths)
    if type(raw_paths) ~= "table" then
        return {}
    end
    local safe_paths = {}
    for _, candidate in ipairs(raw_paths) do
        if M.is_safe_worktree_path(session, candidate) then
            safe_paths[#safe_paths + 1] = candidate
        end
    end
    return safe_paths
end

local function prompt_conflict_resolution(session, raw_paths, fallback_detail)
    local safe_paths = M.collect_safe_worktree_paths(session, raw_paths)
    if #safe_paths == 0 then
        local fallback = ("PR #%d fast-forwarded with restore conflicts"):format(session.number)
        return ava_review().warn(fallback_detail ~= "" and fallback_detail or fallback)
    end
    local choices = { "Resolve myself", "Ask agent to resolve" }
    local prompt = ("PR #%d fast-forwarded with conflicts in %d file(s):"):format(session.number, #safe_paths)
    vim.ui.select(choices, { prompt = prompt }, function(choice)
        local target_session = session_core.find_preferred_tab(session)
        if not target_session or target_session.closing or not vim.api.nvim_tabpage_is_valid(target_session.tab) then
            return
        end
        if choice == "Resolve myself" then
            local main_window = require("ava-review.views.main_window")
            main_window.edit(target_session, main_window.find(target_session), safe_paths[1])
        elseif choice == "Ask agent to resolve" then
            require("ava-review.agent").resolve_conflicts(target_session, safe_paths)
        end
    end)
end

local function refresh_worktree_views_after_head_move(session, did_commits_change, previous_stream_ids)
    if session.is_read_only or not (session.view and session.view.pr) then
        return
    end
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        if not did_commits_change then
            require("ava-review.views.diff").redraw_all(tab_session)
        end
        if (tab_session.stream and tab_session.stream.request_id) == previous_stream_ids[tab_session] then
            require("ava-review.views.stream").refresh(tab_session, true)
        end
    end
end

local function on_head_moved(session, params, show_session)
    local previous_view = session.view
    local previous_stream_ids = {}
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        previous_stream_ids[tab_session] = tab_session.stream and tab_session.stream.request_id
    end
    local did_commits_change = type(params.view) == "table"
        and require("ava-review.session").have_commits_changed(previous_view, params.view)
    pcall(vim.cmd, "silent! checktime")
    if type(params.view) == "table" then
        show_session(session, params.view)
    end
    local outcome = params.outcome
    if outcome == "fastForwarded" or outcome == "restoreConflict" then
        refresh_worktree_views_after_head_move(session, did_commits_change, previous_stream_ids)
    end
    local short_head = crash.build_clean_text_from_raw(params.headSha):sub(1, 7)
    local short_previous = crash.build_clean_text_from_raw(params.previousSha):sub(1, 7)
    local detail = crash.build_clean_text_from_raw(params.message)
    if outcome == "fastForwarded" then
        local transition = (short_previous ~= "" and short_head ~= "") and (short_previous .. " -> " .. short_head) or short_head
        local suffix = transition ~= "" and (" (" .. transition .. ")") or ""
        ava_review().info(("PR #%d fast-forwarded%s"):format(session.number, suffix))
    elseif outcome == "aheadOfTarget" and detail ~= "" then
        ava_review().info(detail)
    elseif outcome == "diverged" or outcome == "failed" then
        local target_label = short_head ~= "" and (" to " .. short_head) or ""
        local fallback = ("PR #%d head moved%s (%s)"):format(session.number, target_label, tostring(outcome))
        ava_review().warn(detail ~= "" and detail or fallback)
    elseif outcome == "restoreConflict" then
        prompt_conflict_resolution(session, params.conflictedPaths, detail)
    end
end

local function on_sync_failed(session, params)
    session.view.sync = { state = "failed", at = os.time(), message = params.message }
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        panel.render(tab_session, tab_session.view)
        if tab_session.loading then
            require("ava-review.views.loading").close(tab_session)
        end
    end
    if params.authRequired == true then
        require("ava-review.auth").prompt_and_resume({
            key = session_core.build_sync_auth_key(session),
            is_background = params.isBackground == true,
            on_authenticated = function()
                local live = session_core.find_preferred_tab(session)
                if live and not live.closing and live.client then
                    require("ava-review.session").sync(live)
                end
            end,
        })
    end
end

local function pluralize(item_count, singular, plural)
    return ("%d %s"):format(item_count, item_count == 1 and singular or plural)
end

--- Builds a concise human-readable summary for a non-empty `SyncDelta`, or nil.
function M.build_sync_delta_message(session, delta)
    if type(delta) ~= "table" then
        return nil
    end
    local parts = {}
    local files_changed = tonumber(delta.filesChanged) or 0
    local new_comments = tonumber(delta.newComments) or 0
    local updated_comments = tonumber(delta.updatedComments) or 0
    local resolved_threads = tonumber(delta.resolvedThreads) or 0
    local reopened_threads = tonumber(delta.reopenedThreads) or 0
    if files_changed > 0 then
        parts[#parts + 1] = pluralize(files_changed, "file changed", "files changed")
    end
    if new_comments > 0 then
        parts[#parts + 1] = pluralize(new_comments, "new comment", "new comments")
    end
    if updated_comments > 0 then
        parts[#parts + 1] = pluralize(updated_comments, "comment edited", "comments edited")
    end
    if resolved_threads > 0 then
        parts[#parts + 1] = pluralize(resolved_threads, "thread resolved", "threads resolved")
    end
    if reopened_threads > 0 then
        parts[#parts + 1] = pluralize(reopened_threads, "thread reopened", "threads reopened")
    end
    if #parts == 0 then
        return nil
    end
    local prefix = crash.build_session_label(session)
    return ("%s updated: %s"):format(prefix, table.concat(parts, ", "))
end

--- Builds a concise notification message for an `agentReplied` event payload.
function M.build_agent_reply_message(params)
    local author = crash.build_clean_text_from_raw(params and params.author)
    if author == "" then
        author = "agent"
    end
    local file = crash.build_clean_text_from_raw(params and params.file)
    local line = type(params) == "table" and tonumber(params.line) or nil
    if file ~= "" and line ~= nil then
        return ("%s replied on %s:%d"):format(author, file, line)
    end
    if file ~= "" then
        return ("%s replied on %s"):format(author, file)
    end
    return ("%s replied on PR conversation"):format(author)
end

local function render_panels_across_tabs(session)
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        panel.render(tab_session, tab_session.view)
    end
end

local function refresh_open_thread_views(session, target_thread_id)
    local conversation = package.loaded["ava-review.views.conversation"]
    local popup = package.loaded["ava-review.comments.popup"]
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        if conversation and conversation.refresh then
            conversation.refresh(tab_session)
        end
        if popup and popup.refresh_open then
            popup.refresh_open(tab_session, target_thread_id)
        end
    end
end

local function on_synced_notification(session, params, show_session)
    show_session(session, params.view)
    local delta = type(params.delta) == "table" and params.delta or nil
    if not delta then
        return
    end
    local has_file_changes = (tonumber(delta.filesChanged) or 0) > 0 or delta.headMoved == true
    local has_comment_changes = (tonumber(delta.newComments) or 0) > 0
        or (tonumber(delta.updatedComments) or 0) > 0
        or (tonumber(delta.resolvedThreads) or 0) > 0
        or (tonumber(delta.reopenedThreads) or 0) > 0
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        if has_file_changes then
            require("ava-review.views.diff").redraw_all(tab_session)
        end
        if has_comment_changes then
            require("ava-review.views.diff").redraw_threads(tab_session)
        end
        if has_file_changes or has_comment_changes then
            require("ava-review.views.stream").refresh(tab_session, true)
        end
    end
    if has_comment_changes then
        refresh_open_thread_views(session, nil)
    end
    local summary = M.build_sync_delta_message(session, delta)
    if summary then
        ava_review().info(summary)
    end
end

local function refresh_threads_across_tabs(session, should_refresh_open_views)
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        panel.render(tab_session, tab_session.view)
        require("ava-review.views.diff").redraw_threads(tab_session)
        require("ava-review.views.stream").refresh(tab_session, true)
    end
    if should_refresh_open_views then
        refresh_open_thread_views(session, nil)
    end
end

local function refresh_files_across_tabs(session)
    -- Guarded with pcall: Ex checktime errors inside the command-line window (`q:`).
    pcall(vim.cmd, "silent! checktime")
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        panel.render(tab_session, tab_session.view)
        require("ava-review.views.diff").redraw_all(tab_session)
        require("ava-review.views.stream").refresh(tab_session, true)
    end
end

local function on_protocol_state_changed(session, view, show_session)
    show_session(session, view)
    local core = session.core or session
    core.shown_protocol_warnings = core.shown_protocol_warnings or {}
    local protocol = type(view) == "table" and view.protocol or nil
    if type(protocol) == "table" and type(protocol.warnings) == "table" then
        for _, warning in ipairs(protocol.warnings) do
            local message = warning.message
            if type(message) == "string" and not core.shown_protocol_warnings[message] then
                core.shown_protocol_warnings[message] = true
                ava_review().warn(crash.build_clean_text_from_raw(message))
            end
        end
    end
end

local function dispatch_event_notification(session, params, show_session)
    if params.type == "synced" then
        on_synced_notification(session, params, show_session)
    elseif params.type == "protocolStateChanged" then
        on_protocol_state_changed(session, params.view, show_session)
    elseif params.type == "companionChanged" then
        apply_session_view(session, params.view)
        render_panels_across_tabs(session)
    elseif params.type == "viewedChanged" then
        show_session(session, params.view)
    elseif params.type == "threadsChanged" then
        apply_session_view(session, params.view)
        refresh_threads_across_tabs(session, true)
    elseif params.type == "filesChanged" then
        apply_session_view(session, params.view)
        refresh_files_across_tabs(session)
    elseif params.type == "agentRound" then
        apply_session_view(session, params.view)
        refresh_threads_across_tabs(session, false)
    elseif params.type == "agentReplied" then
        apply_session_view(session, params.view)
        render_panels_across_tabs(session)
        refresh_open_thread_views(session, params.threadId)
        ava_review().info(M.build_agent_reply_message(params))
    elseif params.type == "agentPrepassWritten" then
        apply_session_view(session, params.view)
        render_panels_across_tabs(session)
        local finding_count = tonumber(params.count) or 0
        if finding_count > 0 then
            ava_review().info("Agent added " .. pluralize(finding_count, "pre-pass finding", "pre-pass findings"))
        end
    elseif params.type == "worktreeStatusChanged" then
        apply_session_view(session, params.view)
        render_panels_across_tabs(session)
    elseif params.type == "headMoved" then
        on_head_moved(session, params, show_session)
    elseif params.type == "syncFailed" then
        on_sync_failed(session, params)
    end
end

local function on_stream_progress(session, params)
    if type(params) ~= "table" then
        return
    end
    local total = math.max(0, math.floor(tonumber(params.total) or 0))
    local completed = math.max(0, math.min(math.floor(tonumber(params.completed) or 0), total))
    local path = type(params.path) == "string" and params.path or ""
    if session.loading then
        require("ava-review.views.loading").update(session, {
            stage = 4,
            progress = { completed = completed, total = total, path = path },
        })
        return
    end
    if total <= 0 then
        return
    end
    if completed >= total then
        if session.stream_progress_handle then
            session.stream_progress_handle:cancel()
            session.stream_progress_handle = nil
        end
        return
    end
    local percent = math.floor((completed * 100) / total + 0.5)
    local clean_path = crash.build_clean_text_from_raw(path)
    local suffix = clean_path ~= "" and (" " .. clean_path) or ""
    local message = ("Computing diffs %d/%d (%d%%)%s"):format(completed, total, percent, suffix)
    if not session.stream_progress_handle then
        session.stream_progress_handle = ava_review().progress(message, { delay_ms = 0 })
    else
        session.stream_progress_handle:update(message)
    end
end

--- Updates `session`'s views and error reporting in response to engine notifications.
function M.on_notification(session, method, params, show_session)
    if method == "event" and params then
        dispatch_event_notification(session, params, show_session)
        if type(params.view) == "table" then
            local kinds = params.type == "companionChanged" and params.kinds or nil
            require("ava-review.companion.events").refresh(session, kinds)
        end
    elseif method == "streamProgress" then
        on_stream_progress(session, params)
    elseif method == "protocolError" then
        ava_review().error(crash.build_clean_text_from_raw(params and params.message))
    end
end

return M

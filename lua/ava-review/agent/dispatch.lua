-- Review-session coding-agent dispatch, send confirmation modal, and
-- background float completion notices.
local command = require("ava-review.agent.command")
local delivery = require("ava-review.agent.delivery")
local terminal = require("ava-review.agent.terminal")
local confirm = require("ava-review.views.confirm")

local M = {}

local function ava_review()
    return require("ava-review")
end

--- Closes any active send-confirmation modal owned by `session`.
function M.close_send_confirm(session)
    if session and session.agent_confirm then
        local active = session.agent_confirm
        session.agent_confirm = nil
        confirm.close(active)
    end
end

local function confirm_dispatch_round(session, dispatch)
    if type(dispatch.round) ~= "number" or type(dispatch.kind) ~= "string" or dispatch.kind == "" then
        return ava_review().error("invalid dispatch metadata: missing round or kind")
    end
    require("ava-review.session").request(session, "confirmSend", {
        round = dispatch.round,
        kind = dispatch.kind,
        threadIds = type(dispatch.threadIds) == "table" and dispatch.threadIds or {},
        prompt = dispatch.prompt,
    }, function() end)
end

--- Formats the info toast shown after a background float dispatch finishes,
--- naming the configured `toggle_agent` shortcut or `:AvaReview agent` when
--- disabled. Used by `maybe_notify_background_float`.
function M.build_background_float_notice_from_config(config, dispatch)
    local keys = type(config) == "table" and type(config.keys) == "table" and config.keys or {}
    local toggle_key = keys.toggle_agent
    local open_hint = (type(toggle_key) == "string" and toggle_key ~= "")
        and ("press %s to open"):format(toggle_key)
        or "run :AvaReview agent to open"
    local thread_count = type(dispatch) == "table" and type(dispatch.threadIds) == "table" and #dispatch.threadIds or 0
    if thread_count > 0 then
        return ("sent %d thread(s) to agent (%s)"):format(thread_count, open_hint)
    end
    return ("sent prompt to agent (%s)"):format(open_hint)
end

local function maybe_notify_background_float(dispatch)
    local config = ava_review().config
    if (config.agent_direction or "vertical") ~= "float" then
        return
    end
    ava_review().info(M.build_background_float_notice_from_config(config, dispatch))
end

--- Delivers a prepared `dispatch` payload to `session`'s coding-agent terminal
--- without stealing focus and confirms the dispatch round once submitted.
--- Called by `open_send_confirmation`, `send`, `prepass`, `prep`, and
--- `resolve_conflicts`.
function M.deliver_dispatch(ensure_open, session, dispatch)
    if type(dispatch) ~= "table" or type(dispatch.prompt) ~= "string" or dispatch.prompt == "" then
        return ava_review().error("nothing to send to the agent")
    end
    local target_kind = (type(dispatch.profile) == "table" and type(dispatch.profile.kind) == "string" and dispatch.profile.kind ~= "")
        and dispatch.profile.kind
        or ava_review().config.agent
        or "claude"
    local should_use_cli_cold_start = not terminal.has_live_agent(session)
        and session.agent_pending_callbacks == nil
        and command.can_use_cli_initial_prompt(target_kind, dispatch.prompt)
    local enqueue_warm = function(agent_state)
        delivery.enqueue_pty_dispatch(session, agent_state, dispatch, function(done_dispatch)
            confirm_dispatch_round(session, done_dispatch)
            maybe_notify_background_float(done_dispatch)
        end)
    end
    if should_use_cli_cold_start then
        return ensure_open(session, function(agent_state)
            if session.closing or session.agent ~= agent_state or not terminal.has_live_agent(session) then
                return
            end
            if agent_state.cli_initial_prompt ~= dispatch.prompt then
                return enqueue_warm(agent_state)
            end
            agent_state.cli_initial_prompt = nil
            confirm_dispatch_round(session, dispatch)
            maybe_notify_background_float(dispatch)
        end, { agent_kind = target_kind, focus = false, initial_prompt = dispatch.prompt })
    end
    ensure_open(session, enqueue_warm, { agent_kind = target_kind, focus = false })
end

local function open_send_confirmation(ensure_open, session, dispatch)
    M.close_send_confirm(session)
    local thread_count = type(dispatch.threadIds) == "table" and #dispatch.threadIds or 0
    local target_kind = (type(dispatch.profile) == "table" and dispatch.profile.kind) or ava_review().config.agent or "claude"
    local name = command.agent_kind_to_display_name(target_kind)
    local noun = thread_count == 1 and "thread" or "threads"
    local title_noun = thread_count == 1 and "Thread" or "Threads"
    local state
    state = confirm.open({
        title = " Send to Coding Agent ",
        headline = ("Send %d local review %s to %s?"):format(thread_count, noun, name),
        items = command.extract_prompt_preview_items(dispatch.prompt, 5),
        confirm_label = ("Send %d %s to %s"):format(thread_count, title_noun, name),
        confirm_badge = "[send]",
        confirm_help = ("Auto-submit %s to the %s terminal while keeping focus here."):format(noun, name),
        cancel_label = "Cancel",
        cancel_help = "Dismiss without sending or opening the agent.",
        on_confirm = function()
            if session.agent_confirm == state then
                session.agent_confirm = nil
            end
            if not session.closing then
                M.deliver_dispatch(ensure_open, session, dispatch)
            end
        end,
        on_cancel = function()
            if session.agent_confirm == state then
                session.agent_confirm = nil
            end
        end,
    })
    session.agent_confirm = state
end

--- Prepares unsent local threads in `session` (or only `only_thread_id`) and
--- opens a confirmation modal showing the exact count before dispatching
--- (unless `options.skip_confirm == true`).
function M.send(ensure_open, session, only_thread_id, options)
    require("ava-review.session").request(session, "prepareSend", {
        threadId = only_thread_id,
        agent = ava_review().config.agent,
    }, function(dispatch)
        if session.closing then
            return
        end
        if type(dispatch) ~= "table" or type(dispatch.prompt) ~= "string" or dispatch.prompt == "" then
            return ava_review().error("nothing to send to the agent")
        end
        if type(options) == "table" and options.skip_confirm == true then
            return M.deliver_dispatch(ensure_open, session, dispatch)
        end
        open_send_confirmation(ensure_open, session, dispatch)
    end)
end

--- Dispatches the native preparation skill to `session`'s agent terminal.
function M.prep(ensure_open, session)
    require("ava-review.session").request(session, "preparePrep", {
        agent = ava_review().config.agent,
    }, function(dispatch)
        M.deliver_dispatch(ensure_open, session, dispatch)
    end)
end

--- Requests a pre-pass review prompt for `session` and sends it to the agent
--- terminal.
function M.prepass(ensure_open, session)
    require("ava-review.session").request(session, "preparePrepass", {
        agent = ava_review().config.agent,
    }, function(dispatch)
        M.deliver_dispatch(ensure_open, session, dispatch)
    end)
end

--- Requests a conflict-resolution prompt for `paths` in `session` and delivers
--- it to the interactive agent terminal.
function M.resolve_conflicts(ensure_open, session, paths)
    local safe_paths = require("ava-review.session.events").collect_safe_worktree_paths(session, paths)
    if #safe_paths == 0 then
        return ava_review().error("no conflicted files to resolve")
    end
    require("ava-review.session").request(session, "prepareConflictResolution", {
        paths = safe_paths,
        agent = ava_review().config.agent,
    }, function(dispatch)
        M.deliver_dispatch(ensure_open, session, dispatch)
    end)
end

return M

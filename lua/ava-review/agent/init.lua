-- Interactive coding-agent terminal coordinator: cold-start CLI delivery,
-- readiness-gated warm PTY paste, focus preservation, and confirmed `:AvaReview send`.
local command = require("ava-review.agent.command")
local session_core = require("ava-review.session.core")
local delivery = require("ava-review.agent.delivery")
local agent_dispatch = require("ava-review.agent.dispatch")
local reference = require("ava-review.agent.reference")
local standalone = require("ava-review.agent.standalone")
local terminal = require("ava-review.agent.terminal")

local M = {}

M.MAX_CLI_PROMPT_BYTES = command.MAX_CLI_PROMPT_BYTES
M.parse_command_argv = command.parse_command_argv
M.build_claude_project_slug_from_worktree = command.build_claude_project_slug_from_worktree
M.has_claude_transcript = command.has_claude_transcript
M.can_use_cli_initial_prompt = command.can_use_cli_initial_prompt
M.create_launch_argv_from_plan = command.create_launch_argv_from_plan
M.is_claude_vim_mode_enabled = command.is_claude_vim_mode_enabled
M.extract_prompt_preview_items = command.extract_prompt_preview_items
M.build_bracketed_paste_from_prompt = delivery.build_bracketed_paste_from_prompt
M.profile_to_submit_bytes = delivery.profile_to_submit_bytes
M.get_submit_bytes_from_config = delivery.get_submit_bytes_from_config
M.is_open = terminal.is_open
M.has_live_agent = terminal.has_live_agent

local function ava_review()
    return require("ava-review")
end

local function normalize_open_options(options_or_kind)
    if type(options_or_kind) == "string" then
        return { agent_kind = options_or_kind, focus = true }
    end
    if type(options_or_kind) == "table" then
        return {
            agent_kind = options_or_kind.agent_kind,
            focus = options_or_kind.focus ~= false,
            initial_prompt = options_or_kind.initial_prompt,
            fresh = options_or_kind.fresh == true,
            direction = options_or_kind.direction,
            width = options_or_kind.width,
            height = options_or_kind.height,
        }
    end
    return { focus = true }
end

local function clear_pending_clone_widths(session)
    local layout = package.loaded["ava-review.views.layout"]
    if layout and layout.clear_pending_clone_widths then
        layout.clear_pending_clone_widths(session)
    end
end

local function should_request_fresh_session(session, options)
    if options.fresh == true or session.is_cloned == true then
        return true
    end
    local core = session_core.get_core(session)
    if core == nil then
        return false
    end
    if core.primary_agent_tab ~= nil and core.primary_agent_tab ~= session.tab then
        return true
    end
    core.primary_agent_tab = session.tab
    return false
end

local function find_review_session_for_current()
    local session_module = package.loaded["ava-review.session"]
    if type(session_module) ~= "table" then
        return nil
    end
    local current_buffer = vim.api.nvim_get_current_buf()
    for _, candidate in pairs(session_module.by_tab or {}) do
        if candidate.agent and candidate.agent.buf == current_buffer then
            return candidate
        end
    end
    return type(session_module.current) == "function" and session_module.current() or nil
end

--- Resolves the active review session (including its agent breakout tab) or
--- standalone tab host for the current tab, optionally creating a standalone
--- host when `should_create` is true.
function M.find_target_for_current(should_create)
    local review_session = find_review_session_for_current()
    if review_session then
        return review_session
    end
    local standalone_host = standalone.find_for_current()
    if standalone_host then
        return standalone_host
    end
    if should_create == true then
        return standalone.get_or_create_for_tab(vim.api.nvim_get_current_tabpage())
    end
    return nil
end

local function create_agent_spawn_env(session, launch_plan)
    if session.is_standalone == true then
        return standalone.create_clean_env(), true
    end
    local binary = require("ava-review.binary")
    local socket = (type(launch_plan) == "table" and type(launch_plan.socket) == "string") and launch_plan.socket or ""
    local protocol = session.view and session.view.protocol
    local env = binary.create_agent_env_from_session(
        ava_review().binary_path(), socket, session.number, vim.env.PATH, protocol and protocol.identity
    )
    return env, false
end

local function spawn_agent_terminal(session, launch_plan, options)
    local config = ava_review().config
    local argv = command.create_launch_argv_from_plan(
        config,
        session.worktree,
        launch_plan,
        nil,
        options.initial_prompt
    )
    local env, should_clear_env = create_agent_spawn_env(session, launch_plan)
    local kind = (type(launch_plan) == "table" and type(launch_plan.kind) == "string" and launch_plan.kind ~= "")
        and launch_plan.kind
        or options.agent_kind
        or config.agent
        or "claude"
    local agent_state = terminal.spawn(session, argv, env, {
        kind = kind,
        focus = options.focus,
        direction = options.direction,
        width = options.width,
        height = options.height,
        clear_env = should_clear_env,
        on_stdout = delivery.on_stdout,
        on_toggle_hide = function()
            M.toggle(session)
        end,
    })
    if agent_state then
        if command.can_use_cli_initial_prompt(kind, options.initial_prompt) then
            agent_state.cli_initial_prompt = options.initial_prompt
        end
        delivery.start_ready_fallback_timer(session, agent_state, config.agent_ready_timeout_ms)
    else
        clear_pending_clone_widths(session)
    end
    return agent_state
end

local function drain_callbacks(callbacks, agent_state)
    for _, callback in ipairs(callbacks) do
        callback(agent_state)
    end
end

local function finish_pending_launch(session, pending, launch_plan, options)
    if session.closing or session.agent_pending_callbacks ~= pending then
        return
    end
    session.agent_pending_callbacks = nil
    local agent_state
    if terminal.has_live_agent(session) then
        terminal.show(session, session.agent, {
            focus = options.focus,
            on_toggle_hide = function()
                M.toggle(session)
            end,
        })
        agent_state = session.agent
    else
        terminal.close(session, session.agent)
        agent_state = spawn_agent_terminal(session, launch_plan, options)
    end
    if agent_state then
        drain_callbacks(pending, agent_state)
    end
end

local function get_standalone_cwd_from_session(session)
    local current_tab = vim.api.nvim_get_current_tabpage()
    if session.tab and vim.api.nvim_tabpage_is_valid(session.tab) and current_tab ~= session.tab then
        return vim.fn.getcwd(-1, vim.api.nvim_tabpage_get_number(session.tab))
    end
    return vim.fn.getcwd()
end

local function ensure_standalone_open(session, selected_agent, on_ready, options)
    session.worktree = get_standalone_cwd_from_session(session)
    terminal.close(session, session.agent)
    local agent_state = spawn_agent_terminal(session, { kind = selected_agent }, options)
    if agent_state and on_ready then
        on_ready(agent_state)
    end
end

--- Ensures `session`'s interactive agent terminal is alive and shown according
--- to `options_or_kind` (`string` kind or `{ agent_kind?, focus?, initial_prompt?,
--- fresh?, direction?, width?, height? }`), invoking `on_ready(agent_state)`
--- once the terminal is live.
function M.ensure_open(session, on_ready, options_or_kind)
    local options = normalize_open_options(options_or_kind)
    if terminal.has_live_agent(session) then
        terminal.show(session, session.agent, {
            focus = options.focus,
            on_toggle_hide = function()
                M.toggle(session)
            end,
        })
        if on_ready then
            on_ready(session.agent)
        end
        return
    end
    local selected_agent = (type(options.agent_kind) == "string" and options.agent_kind ~= "")
        and options.agent_kind
        or ava_review().config.agent
    options.agent_kind = selected_agent
    if session.is_standalone == true then
        return ensure_standalone_open(session, selected_agent, on_ready, options)
    end
    if session.agent_pending_callbacks then
        if on_ready then
            session.agent_pending_callbacks[#session.agent_pending_callbacks + 1] = on_ready
        end
        return
    end
    local pending = on_ready and { on_ready } or {}
    session.agent_pending_callbacks = pending
    local request_params = { agent = selected_agent }
    if should_request_fresh_session(session, options) then
        request_params.fresh = true
    end
    require("ava-review.session").request(session, "prepareAgentLaunch", request_params, function(launch_plan)
        finish_pending_launch(session, pending, launch_plan, options)
    end, function()
        if session.agent_pending_callbacks == pending then
            session.agent_pending_callbacks = nil
        end
        clear_pending_clone_widths(session)
    end)
end

local function toggle_explicit_agent_kind(session, agent_kind)
    if not terminal.has_live_agent(session) then
        return M.ensure_open(session, nil, { agent_kind = agent_kind, focus = true })
    end
    local running_kind = session.agent.kind or ava_review().config.agent or "claude"
    if running_kind ~= agent_kind then
        ava_review().info(("agent panel is already running %s; close it before switching to %s"):format(running_kind, agent_kind))
    end
    M.ensure_open(session, nil, { focus = true })
end

--- Toggles `session`'s agent terminal window without stopping a live agent
--- process when hiding. When optional `agent_kind` (`"claude"` or `"codex"`) is
--- provided, launches or focuses the panel explicitly.
function M.toggle(session, agent_kind)
    clear_pending_clone_widths(session)
    if type(agent_kind) == "string" and agent_kind ~= "" then
        return toggle_explicit_agent_kind(session, agent_kind)
    end
    local open_window_id = terminal.find_agent_window(session and session.agent, session and session.tab)
    if open_window_id then
        local window_tab = vim.api.nvim_win_get_tabpage(open_window_id)
        local current_tab = vim.api.nvim_get_current_tabpage()
        if window_tab ~= session.tab and current_tab == session.tab then
            return terminal.show(session, session.agent, { focus = true })
        end
        return terminal.hide(session, session.agent)
    end
    M.ensure_open(session, nil, { focus = true })
end

--- Toggles the current tab's review or standalone coding-agent panel, or
--- inserts a visual/range `selection` code reference into the agent prompt
--- without submitting when `selection` is provided.
function M.toggle_or_insert(agent_kind, selection)
    if type(selection) == "table" then
        local existing_target = M.find_target_for_current(false)
        local link = reference.build_from_selection(existing_target, selection)
        if not link then
            return ava_review().warn("no file reference for this selection")
        end
        local target = existing_target or M.find_target_for_current(true)
        local should_append = terminal.has_live_agent(target)
        local insertion_text = reference.build_insertion_text(link, should_append)
        return M.ensure_open(target, function(agent_state)
            delivery.enqueue_pty_insert(target, agent_state, insertion_text)
        end, { agent_kind = agent_kind, focus = true })
    end
    local target = M.find_target_for_current(true)
    return M.toggle(target, agent_kind)
end

--- Formats the info toast shown after a background float dispatch finishes.
M.build_background_float_notice_from_config = agent_dispatch.build_background_float_notice_from_config

--- Delivers a prepared `dispatch` payload to `session`'s coding-agent terminal
--- without stealing focus and confirms the dispatch round once submitted.
function M.deliver_dispatch(session, dispatch)
    return agent_dispatch.deliver_dispatch(M.ensure_open, session, dispatch)
end

--- Prepares unsent local threads in `session` (or only `only_thread_id`) and
--- opens a confirmation modal showing the exact count before dispatching
--- (unless `options.skip_confirm == true`).
function M.send(session, only_thread_id, options)
    return agent_dispatch.send(M.ensure_open, session, only_thread_id, options)
end

--- Dispatches the native preparation skill to the agent terminal.
function M.prep(session)
    return agent_dispatch.prep(M.ensure_open, session)
end

--- Requests a pre-pass review prompt for `session` and sends it to the agent
--- terminal.
function M.prepass(session)
    return agent_dispatch.prepass(M.ensure_open, session)
end

--- Requests a conflict-resolution prompt for `paths` in `session` and delivers
--- it to the interactive agent terminal.
function M.resolve_conflicts(session, paths)
    return agent_dispatch.resolve_conflicts(M.ensure_open, session, paths)
end

--- Stops `session`'s agent job, closes its window and any pending send
--- confirmation modal, deletes its terminal buffer, and clears `session.agent`.
function M.close(session)
    session.agent_pending_callbacks = nil
    agent_dispatch.close_send_confirm(session)
    terminal.close(session, session.agent)
end

return M

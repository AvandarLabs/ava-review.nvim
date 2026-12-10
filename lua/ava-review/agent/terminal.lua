-- Built-in Neovim `:terminal` lifecycle for the coding agent, enhanced with
-- on-demand `toggleterm.nvim` loading (for `TermOpen` mappings and shading),
-- hide-without-quitting semantics, buffer-local toggle keys, and focus control.
local agent_window = require("ava-review.agent.window")
local wizard_window = require("ava-review.tui.wizard.window")

local M = {}

M.get_vertical_width = agent_window.get_vertical_width

local function ava_review()
    return require("ava-review")
end

--- Lazily loads `toggleterm.nvim` when installed under `lazy.nvim` so user
--- `TermOpen` (`pattern = "*"`) mappings and shading attach before spawning.
function M.ensure_toggleterm_hooks(config)
    local active_config = type(config) == "table" and config or ava_review().config
    if active_config.agent_load_toggleterm == false then
        return false
    end
    if package.loaded["toggleterm"] ~= nil then
        return true
    end
    local has_lazy_config, lazy_config = pcall(require, "lazy.core.config")
    if not has_lazy_config or type(lazy_config.plugins) ~= "table" or lazy_config.plugins["toggleterm.nvim"] == nil then
        return false
    end
    local has_lazy, lazy = pcall(require, "lazy")
    if not has_lazy or type(lazy.load) ~= "function" then
        return false
    end
    pcall(lazy.load, { plugins = { "toggleterm.nvim" } })
    return package.loaded["toggleterm"] ~= nil
end

local function bind_agent_buffer_keys(config, buffer_id, on_toggle_hide, should_bind_panel_key)
    if type(on_toggle_hide) ~= "function" then
        return
    end
    local keys = type(config) == "table" and type(config.keys) == "table" and config.keys or {}
    local toggle_key = keys.toggle_agent
    if type(toggle_key) == "string" and toggle_key ~= "" then
        vim.keymap.set("n", toggle_key, on_toggle_hide, {
            buffer = buffer_id,
            nowait = true,
            silent = true,
            desc = "Hide Ava Review coding agent panel",
        })
    end
    local panel_key = keys.toggle_panel
    if should_bind_panel_key ~= false and type(panel_key) == "string" and panel_key ~= "" then
        vim.keymap.set("n", panel_key, "<Plug>(ava-review-toggle-panel)", {
            buffer = buffer_id,
            remap = true,
            nowait = true,
            silent = true,
            desc = "Toggle Ava Review diff sidebar panel",
        })
    end
end

local function apply_toggleterm_window_hooks(config, buffer_id, window_id, on_toggle_hide)
    if (type(config) == "table" and config.agent_load_toggleterm == false) or package.loaded["toggleterm"] == nil then
        return
    end
    local has_toggleterm_config, toggleterm_config = pcall(require, "toggleterm.config")
    if not has_toggleterm_config or type(toggleterm_config.get) ~= "function" then
        return
    end
    if toggleterm_config.get("shade_terminals") then
        local has_toggleterm_ui, toggleterm_ui = pcall(require, "toggleterm.ui")
        if has_toggleterm_ui and type(toggleterm_ui.hl_term) == "function" then
            pcall(toggleterm_ui.hl_term, { window = window_id, id = "AvaReviewAgent" })
        end
    end
    local open_mapping = toggleterm_config.get("open_mapping")
    if type(open_mapping) == "string" and open_mapping ~= "" and type(on_toggle_hide) == "function" then
        vim.keymap.set({ "t", "n" }, open_mapping, function()
            if vim.fn.mode(1):sub(1, 1) == "t" then
                pcall(vim.cmd, "stopinsert")
            end
            on_toggle_hide()
        end, { buffer = buffer_id, nowait = true, silent = true, desc = "Hide Ava Review coding agent panel" })
    end
end

local function find_remaining_window_for_buffer(buffer_id, excluded_window_id)
    if not buffer_id or not vim.api.nvim_buf_is_valid(buffer_id) then
        return nil
    end
    for _, candidate in ipairs(vim.fn.win_findbuf(buffer_id)) do
        if candidate ~= excluded_window_id and vim.api.nvim_win_is_valid(candidate) then
            return candidate
        end
    end
    return nil
end

local function attach_window_closed_guard(agent_state, window_id)
    vim.api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(window_id),
        once = true,
        callback = function()
            if agent_state.win ~= window_id then
                return
            end
            local remaining_window_id = find_remaining_window_for_buffer(agent_state.buf, window_id)
            agent_state.win = remaining_window_id
            if remaining_window_id then
                attach_window_closed_guard(agent_state, remaining_window_id)
            end
        end,
    })
end

--- Returns the active Neovim window displaying `agent_state`'s terminal buffer
--- (preferring the current window or `target_tab`), or `nil` when hidden.
--- Called by `is_open`, `scroll_to_bottom`, `apply_focus_policy`, `show`,
--- `hide`, and `toggle` in `ava-review.agent`.
function M.find_agent_window(agent_state, target_tab)
    if not agent_state then
        return nil
    end
    local buffer_id = agent_state.buf
    if buffer_id and vim.api.nvim_buf_is_valid(buffer_id) then
        local current_window_id = vim.api.nvim_get_current_win()
        if vim.api.nvim_win_is_valid(current_window_id) and vim.api.nvim_win_get_buf(current_window_id) == buffer_id then
            return current_window_id
        end
        local preferred_tab = (target_tab and vim.api.nvim_tabpage_is_valid(target_tab)) and target_tab
            or vim.api.nvim_get_current_tabpage()
        for _, candidate in ipairs(vim.api.nvim_tabpage_list_wins(preferred_tab)) do
            if vim.api.nvim_win_is_valid(candidate) and vim.api.nvim_win_get_buf(candidate) == buffer_id then
                return candidate
            end
        end
        if
            agent_state.win
            and vim.api.nvim_win_is_valid(agent_state.win)
            and vim.api.nvim_win_get_buf(agent_state.win) == buffer_id
        then
            return agent_state.win
        end
        local remaining_window_id = find_remaining_window_for_buffer(buffer_id, nil)
        if remaining_window_id then
            agent_state.win = remaining_window_id
            return remaining_window_id
        end
    end
    if agent_state.win and vim.api.nvim_win_is_valid(agent_state.win) then
        return agent_state.win
    end
    return nil
end

--- Whether `session`'s interactive agent terminal window is currently visible.
function M.is_open(session)
    return session ~= nil and M.find_agent_window(session.agent, session.tab) ~= nil
end

--- Whether `session` has a live interactive agent process (visible or hidden).
function M.has_live_agent(session)
    local agent_state = session and session.agent
    return agent_state ~= nil
        and not agent_state.exited
        and type(agent_state.job) == "number"
        and agent_state.job > 0
        and agent_state.buf ~= nil
        and vim.api.nvim_buf_is_valid(agent_state.buf)
end

--- Scrolls `agent_state`'s visible window to the bottom of its terminal buffer.
function M.scroll_to_bottom(agent_state)
    local window_id = M.find_agent_window(agent_state)
    if not window_id or not vim.api.nvim_win_is_valid(window_id) then
        return
    end
    local line_count = vim.api.nvim_buf_line_count(agent_state.buf)
    pcall(vim.api.nvim_win_set_cursor, window_id, { math.max(1, line_count), 0 })
end

local function apply_focus_policy(agent_state, origin_window_id, should_focus)
    M.scroll_to_bottom(agent_state)
    if should_focus then
        local window_id = M.find_agent_window(agent_state)
        if window_id and vim.api.nvim_win_is_valid(window_id) then
            pcall(vim.api.nvim_set_current_win, window_id)
            vim.schedule(function()
                if vim.api.nvim_win_is_valid(window_id) and vim.api.nvim_get_current_win() == window_id then
                    pcall(vim.cmd, "startinsert")
                end
            end)
        end
        return
    end
    if origin_window_id and vim.api.nvim_win_is_valid(origin_window_id) then
        pcall(vim.api.nvim_set_current_win, origin_window_id)
    end
    pcall(vim.cmd, "stopinsert")
end

local function start_terminal_job(window_id, buffer_id, argv, cwd, env, is_background_float, options, agent_state)
    local job_options = {
        term = true,
        cwd = cwd,
        env = (type(env) == "table" and next(env) ~= nil) and env or nil,
        clear_env = options.clear_env == true or nil,
        on_stdout = function(_, data)
            if type(options.on_stdout) == "function" then
                options.on_stdout(agent_state, data)
            end
        end,
        on_exit = function(_, code)
            agent_state.exited = true
            if type(options.on_exit) == "function" then
                options.on_exit(agent_state, code)
            end
        end,
    }
    if is_background_float or not window_id or not vim.api.nvim_win_is_valid(window_id) then
        return pcall(vim.api.nvim_buf_call, buffer_id, function()
            return vim.fn.jobstart(argv, job_options)
        end)
    end
    return pcall(vim.api.nvim_win_call, window_id, function()
        return vim.fn.jobstart(argv, job_options)
    end)
end

local function create_agent_state(buffer_id, window_id, kind)
    return {
        buf = buffer_id,
        win = window_id,
        job = 0,
        exited = false,
        kind = kind,
        is_ready = false,
        is_ready_scheduled = false,
        is_delivering = false,
        stdout_tail = "",
        pending_dispatches = {},
    }
end

local function attach_window_integrations(session, config, agent_state, window_id, on_toggle_hide)
    local should_bind_panel_key = not (type(session) == "table" and session.is_standalone == true)
    bind_agent_buffer_keys(config, agent_state.buf, on_toggle_hide, should_bind_panel_key)
    if window_id and vim.api.nvim_win_is_valid(window_id) then
        apply_toggleterm_window_hooks(config, agent_state.buf, window_id, on_toggle_hide)
        attach_window_closed_guard(agent_state, window_id)
    end
end

--- Spawns a new built-in `:terminal` running `argv` in `session.worktree`.
function M.spawn(session, argv, env, options)
    local active_options = type(options) == "table" and options or {}
    local config = ava_review().config
    local direction = active_options.direction or config.agent_direction or "vertical"
    local should_focus = active_options.focus == true
    local origin_window_id = vim.api.nvim_get_current_win()
    local size_options = { width = active_options.width, height = active_options.height }

    M.ensure_toggleterm_hooks(config)
    local buffer_id = vim.api.nvim_create_buf(false, true)
    vim.bo[buffer_id].bufhidden = "hide"

    local is_background_float = direction == "float" and not should_focus
    local window_id = nil
    if not is_background_float then
        window_id = agent_window.open_for_direction(session, buffer_id, direction, active_options.kind, config, size_options)
        if not window_id then
            wizard_window.close_handle(nil, buffer_id)
            ava_review().error("could not open agent terminal window")
            return nil
        end
    end

    local agent_state = create_agent_state(buffer_id, window_id, active_options.kind or config.agent or "claude")
    local is_started, job = start_terminal_job(
        window_id, buffer_id, argv, session.worktree, env, is_background_float, active_options, agent_state
    )
    if not is_started or type(job) ~= "number" or job <= 0 then
        wizard_window.close_handle(window_id, buffer_id)
        ava_review().error("could not start agent terminal: " .. tostring(argv[1]))
        return nil
    end

    agent_state.job = job
    vim.bo[buffer_id].bufhidden = "hide"
    attach_window_integrations(session, config, agent_state, window_id, active_options.on_toggle_hide)
    session.agent = agent_state
    require("ava-review.views.layout").reconcile(session, { force = true })
    apply_focus_policy(agent_state, origin_window_id, should_focus)
    return agent_state
end

--- Shows or reattaches `agent_state`'s live terminal buffer according to
--- `config.agent_direction` and `options.focus`.
function M.show(session, agent_state, options)
    local active_options = type(options) == "table" and options or {}
    local config = ava_review().config
    local direction = active_options.direction or config.agent_direction or "vertical"
    local should_focus = active_options.focus == true
    local origin_window_id = vim.api.nvim_get_current_win()
    local size_options = { width = active_options.width, height = active_options.height }

    local existing_window_id = M.find_agent_window(agent_state, session and session.tab)
    if existing_window_id then
        if vim.api.nvim_win_get_buf(existing_window_id) ~= agent_state.buf then
            pcall(vim.api.nvim_win_set_buf, existing_window_id, agent_state.buf)
        end
        apply_focus_policy(agent_state, origin_window_id, should_focus)
        return existing_window_id
    end

    if direction == "float" and not should_focus then
        return nil
    end

    vim.bo[agent_state.buf].bufhidden = "hide"
    local window_id =
        agent_window.open_for_direction(session, agent_state.buf, direction, agent_state.kind, config, size_options)
    if not window_id then
        return nil
    end
    agent_state.win = window_id
    attach_window_integrations(session, config, agent_state, window_id, active_options.on_toggle_hide)
    require("ava-review.views.layout").reconcile(session, { force = true })
    apply_focus_policy(agent_state, origin_window_id, should_focus)
    return window_id
end

--- Hides `agent_state`'s window without stopping its live job, supporting both
--- splits in `session.tab` and dedicated breakout tabs (`agent_direction = "tab"`
--- or `:tab split`), and returns whether the window was closed. Called by
--- `toggle` in `ava-review.agent`.
function M.hide(session, agent_state)
    local window_id = M.find_agent_window(agent_state, session and session.tab)
    if not window_id then
        return false
    end
    local window_tab = vim.api.nvim_win_get_tabpage(window_id)
    local tab_windows = vim.api.nvim_tabpage_list_wins(window_tab)
    if #tab_windows <= 1 then
        local total_tabs = #vim.api.nvim_list_tabpages()
        if total_tabs <= 1 or window_tab == session.tab then
            ava_review().error("cannot close the last window in the tab")
            return false
        end
    end
    vim.bo[agent_state.buf].bufhidden = "hide"
    local is_closed = pcall(vim.api.nvim_win_close, window_id, true)
    if not is_closed then
        ava_review().error("cannot close the agent window")
        return false
    end
    agent_state.win = find_remaining_window_for_buffer(agent_state.buf, window_id)
    if agent_state.win then
        attach_window_closed_guard(agent_state, agent_state.win)
    end
    if window_tab ~= session.tab and session.tab and vim.api.nvim_tabpage_is_valid(session.tab) then
        pcall(vim.api.nvim_set_current_tabpage, session.tab)
    end
    require("ava-review.views.layout").reconcile(session, { force = true })
    return true
end

--- Stops `agent_state`'s job, closes its window(s), wipes its buffer, and clears
--- `session.agent`.
function M.close(session, agent_state)
    local target = agent_state or (session and session.agent)
    if not target then
        return
    end
    if session and session.agent == target then
        session.agent = nil
    end
    if not target.exited and type(target.job) == "number" and target.job > 0 then
        pcall(vim.fn.jobstop, target.job)
        pcall(vim.fn.jobwait, { target.job }, 200)
    end
    if target.buf and vim.api.nvim_buf_is_valid(target.buf) then
        for _, window_id in ipairs(vim.fn.win_findbuf(target.buf)) do
            if vim.api.nvim_win_is_valid(window_id) then
                pcall(vim.api.nvim_win_close, window_id, true)
            end
        end
        pcall(vim.api.nvim_buf_delete, target.buf, { force = true })
    elseif target.win and vim.api.nvim_win_is_valid(target.win) then
        pcall(vim.api.nvim_win_close, target.win, true)
    end
    target.win = nil
end

return M

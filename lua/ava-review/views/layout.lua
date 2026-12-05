-- Automatic review-tab window width manager across the diff sidebar panel,
-- main editor area, and vertical coding-agent terminal split.
local agent_window = require("ava-review.agent.window")

local M = {}

local MIN_MAIN_WIDTH = 20
local MIN_SIDE_WIDTH = 15

local function clamp_side_pair(panel_target, agent_target, total_columns)
    local available = math.max(0, total_columns - 2 - MIN_MAIN_WIDTH)
    if panel_target + agent_target <= available then
        return panel_target, agent_target
    end
    if available <= 0 then
        return MIN_SIDE_WIDTH, MIN_SIDE_WIDTH
    end
    local ratio = panel_target / math.max(1, panel_target + agent_target)
    local max_panel = math.max(MIN_SIDE_WIDTH, available - MIN_SIDE_WIDTH)
    local clamped_panel = math.max(MIN_SIDE_WIDTH, math.min(max_panel, math.floor(available * ratio + 0.5)))
    local clamped_agent = math.max(MIN_SIDE_WIDTH, available - clamped_panel)
    return clamped_panel, clamped_agent
end

local function clamp_single_side(target_width, total_columns)
    local max_side = math.max(MIN_SIDE_WIDTH, total_columns - 1 - MIN_MAIN_WIDTH)
    return math.max(MIN_SIDE_WIDTH, math.min(target_width, max_side))
end

--- Pure width calculator for a review tab's vertical layout.
--- `state`: `{ has_panel, has_editor, has_agent, total_columns, panel_width, agent_width }`.
--- Returns `{ panel_width, agent_width, should_fix_panel_width, should_fix_agent_width }`
--- where a `nil` width means that pane expands to fill the remaining main width.
function M.create_layout_widths_from_state(state)
    local total_columns = math.max(40, math.floor(tonumber(state.total_columns) or vim.o.columns))
    local panel_target = math.max(MIN_SIDE_WIDTH, math.floor(tonumber(state.panel_width) or 44))
    local agent_target = math.max(MIN_SIDE_WIDTH, math.floor(tonumber(state.agent_width) or 60))

    if state.has_panel and state.has_editor and state.has_agent then
        local panel_width, agent_width = clamp_side_pair(panel_target, agent_target, total_columns)
        return {
            panel_width = panel_width,
            agent_width = agent_width,
            should_fix_panel_width = true,
            should_fix_agent_width = true,
        }
    end
    if state.has_panel and not state.has_editor and state.has_agent then
        return {
            panel_width = clamp_single_side(panel_target, total_columns),
            agent_width = nil,
            should_fix_panel_width = true,
            should_fix_agent_width = false,
        }
    end
    if not state.has_panel and state.has_editor and state.has_agent then
        return {
            panel_width = nil,
            agent_width = clamp_single_side(agent_target, total_columns),
            should_fix_panel_width = false,
            should_fix_agent_width = true,
        }
    end
    if state.has_panel and state.has_editor and not state.has_agent then
        return {
            panel_width = clamp_single_side(panel_target, total_columns),
            agent_width = nil,
            should_fix_panel_width = true,
            should_fix_agent_width = false,
        }
    end
    return {
        panel_width = nil,
        agent_width = nil,
        should_fix_panel_width = false,
        should_fix_agent_width = false,
    }
end

local function is_floating_window(window)
    local config = vim.api.nvim_win_get_config(window)
    return type(config.relative) == "string" and config.relative ~= ""
end

local function is_panel_window(session, window)
    local panel = session.panel
    return panel ~= nil
        and window == panel.win
        and panel.buf ~= nil
        and vim.api.nvim_buf_is_valid(panel.buf)
        and vim.api.nvim_win_get_buf(window) == panel.buf
end

local function is_agent_window_with_flag(session, window, flag_name)
    local agent = session.agent
    if not agent or not agent.buf or not vim.api.nvim_buf_is_valid(agent.buf) then
        return false
    end
    if vim.api.nvim_win_get_buf(window) ~= agent.buf then
        return false
    end
    return vim.w[window][flag_name] == true
end

--- Inspects non-floating windows in `session.tab` and classifies the diff
--- sidebar, vertical and horizontal agent splits, and whether an editor window
--- is open.
function M.classify_tab_windows(session)
    local panel_window, vertical_agent_window, horizontal_agent_window = nil, nil, nil
    local has_editor = false
    if session and session.tab and vim.api.nvim_tabpage_is_valid(session.tab) then
        for _, window in ipairs(vim.api.nvim_tabpage_list_wins(session.tab)) do
            if not is_floating_window(window) then
                if not panel_window and is_panel_window(session, window) then
                    panel_window = window
                elseif not vertical_agent_window and is_agent_window_with_flag(session, window, "ava_review_agent_vertical") then
                    vertical_agent_window = window
                elseif not horizontal_agent_window and is_agent_window_with_flag(session, window, "ava_review_agent_horizontal") then
                    horizontal_agent_window = window
                else
                    has_editor = true
                end
            end
        end
    end
    local topology_key = ("%s:%s:%s:%s:%d"):format(
        tostring(panel_window or 0),
        tostring(vertical_agent_window or 0),
        tostring(horizontal_agent_window or 0),
        tostring(has_editor),
        vim.o.columns
    )
    return {
        panel_win = panel_window,
        agent_win = vertical_agent_window,
        horizontal_agent_win = horizontal_agent_window,
        has_editor = has_editor,
        topology_key = topology_key,
    }
end

local function set_local_window_option(window, option_name, is_enabled)
    if window and vim.api.nvim_win_is_valid(window) then
        pcall(vim.api.nvim_set_option_value, option_name, is_enabled, { win = window, scope = "local" })
    end
end

local function apply_layout_plan(info, plan)
    if info.panel_win and not plan.should_fix_panel_width then
        set_local_window_option(info.panel_win, "winfixwidth", false)
    end
    if info.agent_win and not plan.should_fix_agent_width then
        set_local_window_option(info.agent_win, "winfixwidth", false)
    end
    if info.panel_win and plan.panel_width then
        pcall(vim.api.nvim_win_set_width, info.panel_win, plan.panel_width)
    end
    if info.agent_win and plan.agent_width then
        pcall(vim.api.nvim_win_set_width, info.agent_win, plan.agent_width)
    end
    if info.panel_win and plan.should_fix_panel_width then
        set_local_window_option(info.panel_win, "winfixwidth", true)
    end
    if info.agent_win and plan.should_fix_agent_width then
        set_local_window_option(info.agent_win, "winfixwidth", true)
    end
end

local function apply_horizontal_agent_height(info)
    if not info.horizontal_agent_win then
        return
    end
    local has_other_windows = info.panel_win ~= nil or info.has_editor or info.agent_win ~= nil
    if has_other_windows then
        local target_height = agent_window.get_horizontal_height(vim.o.lines)
        pcall(vim.api.nvim_win_set_height, info.horizontal_agent_win, target_height)
        set_local_window_option(info.horizontal_agent_win, "winfixheight", true)
    else
        set_local_window_option(info.horizontal_agent_win, "winfixheight", false)
    end
end

local function get_target_widths_from_session(session, config)
    local pending = type(session) == "table" and session.pending_clone_widths or nil
    local panel_width = (type(pending) == "table" and type(pending.panel) == "number") and pending.panel
        or config.panel_width
    local agent_width = (type(pending) == "table" and type(pending.agent) == "number") and pending.agent
        or agent_window.get_vertical_width(config, vim.o.columns)
    return panel_width, agent_width
end

local function create_layout_plan_from_info(info, session)
    local config = require("ava-review").config
    local panel_target, agent_target = get_target_widths_from_session(session, config)
    return M.create_layout_widths_from_state({
        has_panel = info.panel_win ~= nil,
        has_editor = info.has_editor,
        has_agent = info.agent_win ~= nil,
        total_columns = vim.o.columns,
        panel_width = panel_target,
        agent_width = agent_target,
    })
end

local function run_guarded_reconcile(session, callback)
    session.layout_reconciling = true
    local is_ok, reconcile_error = pcall(callback)
    session.layout_reconciling = false
    if not is_ok then
        error(reconcile_error, 0)
    end
end

--- Clears one-shot cloned width overrides on `session` so future topology
--- changes return to configured default side widths.
function M.clear_pending_clone_widths(session)
    if type(session) == "table" then
        session.pending_clone_widths = nil
    end
end

--- Reconciles sidebar and vertical agent window widths in `session.tab` when
--- the tab's window topology or terminal width changed (or when `options.force`
--- is true). Returns whether widths were applied.
function M.reconcile(session, options)
    if not session or session.closing or session.layout_reconciling then
        return false
    end
    if not session.tab or not vim.api.nvim_tabpage_is_valid(session.tab) then
        return false
    end
    local info = M.classify_tab_windows(session)
    local is_forced = type(options) == "table" and options.force == true
    if not is_forced and session.layout_topology_key == info.topology_key then
        return false
    end
    session.layout_topology_key = info.topology_key
    local plan = create_layout_plan_from_info(info, session)
    run_guarded_reconcile(session, function()
        apply_layout_plan(info, plan)
    end)
    local pending = session.pending_clone_widths
    if type(pending) == "table" and (pending.awaiting_agent ~= true or info.agent_win ~= nil) then
        session.pending_clone_widths = nil
    end
    return true
end

--- Resets visible sidebar and coding-agent split dimensions in `session.tab`
--- to their configured targets, equalizes remaining editor splits, and
--- refreshes the sidebar header when its width changes. Invoked by
--- `:AvaReview reset-layout` and the tab-aware `<C-w>=` shortcut; returns whether a
--- reset ran.
function M.reset(session)
    if not session or session.closing or session.layout_reconciling then
        return false
    end
    if not session.tab or not vim.api.nvim_tabpage_is_valid(session.tab) then
        return false
    end
    M.clear_pending_clone_widths(session)
    local info = M.classify_tab_windows(session)
    local previous_panel_width = (info.panel_win and vim.api.nvim_win_is_valid(info.panel_win))
        and vim.api.nvim_win_get_width(info.panel_win)
        or nil
    session.layout_topology_key = info.topology_key
    local plan = create_layout_plan_from_info(info, nil)
    run_guarded_reconcile(session, function()
        apply_layout_plan(info, plan)
        apply_horizontal_agent_height(info)
        if vim.api.nvim_get_current_tabpage() == session.tab then
            pcall(vim.cmd, "wincmd =")
        end
    end)
    if info.panel_win and vim.api.nvim_win_is_valid(info.panel_win) then
        if previous_panel_width ~= vim.api.nvim_win_get_width(info.panel_win) then
            require("ava-review.views.panel").render(session, session.view or {})
        end
    end
    return true
end

--- Attaches tab-scoped autocmds to keep `session`'s sidebar and vertical agent
--- widths synchronized across window opens, closes, and terminal resizes.
function M.attach(session)
    if not session or not session.tab then
        return
    end
    local group = vim.api.nvim_create_augroup(("ava-review-layout-%d"):format(session.tab), { clear = true })
    session.layout_group = group
    vim.api.nvim_create_autocmd("WinEnter", {
        group = group,
        callback = function()
            if not session.closing and session.layout_group == group then
                if vim.api.nvim_tabpage_is_valid(session.tab) and vim.api.nvim_get_current_tabpage() == session.tab then
                    require("ava-review.views.main_window").track_last_editor_window(session, vim.api.nvim_get_current_win())
                end
            end
        end,
    })
    vim.api.nvim_create_autocmd({ "WinNew", "WinClosed", "BufWinEnter", "VimResized" }, {
        group = group,
        callback = function()
            vim.schedule(function()
                if not session.closing and session.layout_group == group then
                    if vim.api.nvim_tabpage_is_valid(session.tab) and vim.api.nvim_get_current_tabpage() == session.tab then
                        M.reconcile(session)
                    end
                end
            end)
        end,
    })
end

--- Removes `session`'s layout autocmd group.
function M.detach(session)
    if not session or not session.layout_group then
        return
    end
    pcall(vim.api.nvim_del_augroup_by_id, session.layout_group)
    session.layout_group = nil
    session.layout_topology_key = nil
end

return M

-- Intercepts `:tabnew` / `:tabedit` / `:tab split` inside a ready Ava Review
-- tab to duplicate the review layout (sidebar, editor splits, and a fresh
-- coding-agent session when open), while keeping tabs independent afterward.
local session_core = require("ava-review.session.core")
local clone_editor = require("ava-review.session.clone.editor")
local panel_view = require("ava-review.views.panel")
local clone_snapshot = require("ava-review.session.clone.snapshot")

local M = {}

local internal_tabnew_depth = 0
local last_leave_snapshot = nil
local pending_clone_by_tab = {}

--- Runs `callback` with automatic `:tabnew` cloning temporarily suppressed so
--- internal Ava Review tab creations (`:AvaReview open`, `:AvaReview local`, agent tab breakout)
--- never clone the active review tab.
function M.with_internal_tabnew(callback)
    internal_tabnew_depth = internal_tabnew_depth + 1
    local is_ok, result = pcall(callback)
    internal_tabnew_depth = math.max(0, internal_tabnew_depth - 1)
    if not is_ok then
        error(result, 0)
    end
    return result
end

--- Captures `source_session`'s visual state (sidebar, visible in-tab agent,
--- editor split tree, and focus role) before tab cloning.
function M.capture_tab_snapshot(source_session)
    return clone_snapshot.capture_tab_snapshot(source_session)
end

local function create_pending_clone_widths(snapshot)
    if not snapshot.panel_width and not snapshot.agent.width then
        return nil
    end
    return {
        panel = snapshot.panel_width,
        agent = snapshot.agent.width,
        awaiting_agent = snapshot.agent.open == true and snapshot.agent.direction == "vertical",
    }
end

local function open_cloned_agent(
    new_session,
    snapshot,
    should_focus_agent,
    should_close_placeholder,
    initial_window,
    initial_buffer
)
    if not snapshot.agent.open then
        return
    end
    require("ava-review.agent").ensure_open(new_session, function()
        if should_close_placeholder then
            clone_editor.close_unused_placeholder(initial_window, initial_buffer)
        end
    end, {
        agent_kind = snapshot.agent.kind,
        focus = should_focus_agent,
        fresh = true,
        direction = snapshot.agent.direction,
        width = snapshot.agent.width,
        height = snapshot.agent.height,
    })
end

local function open_cloned_panel(new_session, snapshot)
    if not snapshot.panel_open then
        return
    end
    local is_opened = pcall(panel_view.open, new_session, {
        width = snapshot.panel_width,
        focus = false,
        skip_reconcile = true,
    })
    if is_opened then
        clone_editor.restore_panel_cursor(new_session, snapshot)
    end
end

local function clone_into_tab(session_module, new_tab, snapshot, override_target, should_keep_initial_buffer)
    local core = session_core.get_core(snapshot.source_session)
    if not core or core.closing then
        return nil
    end
    local initial_window = vim.api.nvim_get_current_win()
    local initial_buffer = vim.api.nvim_win_get_buf(initial_window)
    if not pcall(vim.cmd.tcd, vim.fn.fnameescape(core.worktree)) then
        return nil
    end
    local placeholder_buffer = (not should_keep_initial_buffer and clone_snapshot.is_clean_empty_buffer(initial_buffer))
            and initial_buffer
        or nil
    local new_session = session_module.attach_tab_session(core, new_tab, {
        is_cloned = true,
        panel_hide_viewed = snapshot.panel_hide_viewed,
        pending_clone_widths = create_pending_clone_widths(snapshot),
        stream_opened = true,
        placeholder_buf = placeholder_buffer,
    })
    local focused_editor_window, should_close_placeholder = clone_editor.setup_cloned_editor(
        new_session, initial_window, snapshot, override_target, should_keep_initial_buffer
    )
    open_cloned_panel(new_session, snapshot)
    if should_close_placeholder and panel_view.is_open(new_session) then
        clone_editor.close_unused_placeholder(initial_window, initial_buffer)
        should_close_placeholder = false
    else
        clone_editor.close_unused_placeholder(nil, new_session.placeholder_buf)
    end
    require("ava-review.views.diff").reconcile(new_session)
    local should_focus_editor = type(override_target) == "table" or should_keep_initial_buffer == true
    clone_editor.apply_cloned_focus(new_session, snapshot, focused_editor_window, should_focus_editor)
    require("ava-review.views.layout").reconcile(new_session, { force = true })
    local should_focus_agent = (not should_focus_editor) and (snapshot.focus_role == "agent")
    open_cloned_agent(
        new_session, snapshot, should_focus_agent, should_close_placeholder, initial_window, initial_buffer
    )
    return new_session
end

--- Opens a new review tab duplicating `source_session` (including its sidebar
--- state and a fresh agent session when open), showing `override_target`
--- (`{ kind = "file" | "summary" | "conversation" | "guide", path? }`) in the main editor.
function M.open_in_new_tab(source_session, override_target)
    if not source_session or source_session.closing or not source_session.ready then
        return nil
    end
    local snapshot = clone_snapshot.capture_tab_snapshot(source_session)
    local session_module = require("ava-review.session")
    local new_tab
    M.with_internal_tabnew(function()
        vim.cmd("tabnew")
        new_tab = vim.api.nvim_get_current_tabpage()
    end)
    return clone_into_tab(session_module, new_tab, snapshot, override_target, false)
end

local function on_tab_leave(session_module)
    if internal_tabnew_depth > 0 then
        return
    end
    local leaving_tab = vim.api.nvim_get_current_tabpage()
    local source_session = session_module.by_tab[leaving_tab]
    if source_session and source_session.ready and not source_session.closing then
        last_leave_snapshot = clone_snapshot.capture_tab_snapshot(source_session)
    else
        last_leave_snapshot = nil
    end
end

local function on_tab_new()
    if internal_tabnew_depth > 0 then
        return
    end
    local new_tab = vim.api.nvim_get_current_tabpage()
    if last_leave_snapshot and vim.api.nvim_tabpage_is_valid(last_leave_snapshot.source_tab) then
        pending_clone_by_tab[new_tab] = last_leave_snapshot
    end
    last_leave_snapshot = nil
end

local function on_tab_enter()
    local entered_tab = vim.api.nvim_get_current_tabpage()
    if pending_clone_by_tab[entered_tab] == nil then
        last_leave_snapshot = nil
    end
end

local function on_tab_new_entered(session_module)
    local new_tab = vim.api.nvim_get_current_tabpage()
    local snapshot = pending_clone_by_tab[new_tab]
    pending_clone_by_tab[new_tab] = nil
    if not snapshot or internal_tabnew_depth > 0 or session_module.by_tab[new_tab] ~= nil then
        return
    end
    local source = snapshot.source_session
    if not source or source.closing or not source.ready or session_module.by_tab[snapshot.source_tab] ~= source then
        return
    end
    local initial_buffer = vim.api.nvim_get_current_buf()
    if
        clone_snapshot.is_window_moved_out(snapshot.source_tab, snapshot.agent.buf, initial_buffer)
        or clone_snapshot.is_window_moved_out(snapshot.source_tab, snapshot.source_panel_buf, initial_buffer)
    then
        return
    end
    local should_keep_initial_buffer = not clone_snapshot.is_clean_empty_buffer(initial_buffer)
        and not clone_snapshot.is_source_ui_buffer(snapshot, initial_buffer)
    clone_into_tab(session_module, new_tab, snapshot, nil, should_keep_initial_buffer)
end

--- Registers `TabLeave`, `TabNew`, `TabEnter`, and `TabNewEntered` handlers on
--- `augroup` to duplicate active review tabs on user `:tabnew` commands.
function M.attach(session_module, augroup)
    vim.api.nvim_create_autocmd("TabLeave", {
        group = augroup,
        callback = function()
            on_tab_leave(session_module)
        end,
    })
    vim.api.nvim_create_autocmd("TabNew", {
        group = augroup,
        callback = on_tab_new,
    })
    vim.api.nvim_create_autocmd("TabEnter", {
        group = augroup,
        callback = on_tab_enter,
    })
    vim.api.nvim_create_autocmd("TabNewEntered", {
        group = augroup,
        callback = function()
            on_tab_new_entered(session_module)
        end,
    })
end

return M

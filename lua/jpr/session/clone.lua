-- Intercepts `:tabnew` / `:tabedit` / `:tab split` inside a ready Jpr review
-- tab to duplicate the review layout (sidebar, editor splits, and a fresh
-- coding-agent session when open), while keeping tabs independent afterward.
local core_mod = require("jpr.session.core")
local main_window = require("jpr.views.main_window")
local panel_view = require("jpr.views.panel")

local M = {}

local internal_tabnew_depth = 0
local last_leave_snapshot = nil
local pending_clone_by_tab = {}

--- Runs `fn` with automatic `:tabnew` cloning temporarily suppressed so
--- internal Jpr tab creations (`:Jpr open`, `:Jpr local`, agent tab breakout)
--- never clone the active review tab.
function M.with_internal_tabnew(fn)
    internal_tabnew_depth = internal_tabnew_depth + 1
    local ok, result = pcall(fn)
    internal_tabnew_depth = math.max(0, internal_tabnew_depth - 1)
    if not ok then
        error(result, 0)
    end
    return result
end

local function is_floating_window(win)
    local ok, config = pcall(vim.api.nvim_win_get_config, win)
    return ok and type(config) == "table" and type(config.relative) == "string" and config.relative ~= ""
end

local function is_clean_empty_buffer(buf)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return false
    end
    if vim.api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].modified then
        return false
    end
    return vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
end

local function find_visible_in_tab_agent(source_session)
    local agent_state = source_session.agent
    if not agent_state or not agent_state.buf or not vim.api.nvim_buf_is_valid(agent_state.buf) then
        return nil
    end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(source_session.tab)) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == agent_state.buf then
            return win
        end
    end
    return nil
end

local function describe_agent_state(source_session)
    local agent_win = find_visible_in_tab_agent(source_session)
    if not agent_win then
        return { open = false, buf = source_session.agent and source_session.agent.buf or nil }
    end
    local direction = "horizontal"
    if is_floating_window(agent_win) then
        direction = "float"
    elseif vim.w[agent_win].jpr_agent_vertical == true then
        direction = "vertical"
    end
    local has_editor = main_window.find_existing(source_session) ~= nil
    return {
        open = true,
        win = agent_win,
        buf = source_session.agent.buf,
        kind = source_session.agent.kind,
        direction = direction,
        width = (direction == "vertical" and has_editor) and vim.api.nvim_win_get_width(agent_win) or nil,
        height = direction == "horizontal" and vim.api.nvim_win_get_height(agent_win) or nil,
    }
end

local function resolve_focused_editor_win(source_session, source_win)
    if source_session.diff and source_session.diff.splits then
        for editor_win, split_info in pairs(source_session.diff.splits) do
            if split_info.base_win == source_win then
                return editor_win
            end
        end
    end
    if source_session.stream and source_session.stream.left_win == source_win then
        local main_buf = source_session.stream.buffers and source_session.stream.buffers.main
        if main_buf and vim.api.nvim_buf_is_valid(main_buf) then
            for _, win in ipairs(vim.fn.win_findbuf(main_buf)) do
                if vim.api.nvim_win_get_tabpage(win) == source_session.tab then
                    return win
                end
            end
        end
    end
    return source_win
end

local function build_editor_leaf(source_session, win, focused_editor_win)
    local buf = vim.api.nvim_win_get_buf(win)
    local ok_view, saved_view = pcall(vim.api.nvim_win_call, win, vim.fn.winsaveview)
    local ok_cursor, cursor = pcall(vim.api.nvim_win_get_cursor, win)
    local leaf = {
        type = "leaf",
        kind = "file",
        buf = buf,
        view = ok_view and saved_view or nil,
        cursor = ok_cursor and cursor or nil,
        width = vim.api.nvim_win_get_width(win),
        height = vim.api.nvim_win_get_height(win),
        is_focused = win == focused_editor_win,
    }
    local stream_main = source_session.stream and source_session.stream.buffers and source_session.stream.buffers.main
    local conversation_buf = source_session.conversation and source_session.conversation.buf
    local deleted_path = vim.b[buf].jpr_deleted_path
    if stream_main and buf == stream_main then
        leaf.kind = "stream"
    elseif conversation_buf and buf == conversation_buf then
        leaf.kind = "conversation"
        leaf.threads = source_session.conversation.threads
    elseif type(deleted_path) == "string" and deleted_path ~= "" then
        leaf.kind = "deleted"
        leaf.path = deleted_path
    end
    return leaf
end

local function filter_winlayout_node(source_session, node, focused_editor_win)
    if type(node) ~= "table" then
        return nil
    end
    local node_type, payload = node[1], node[2]
    if node_type == "leaf" then
        if not vim.api.nvim_win_is_valid(payload) or main_window.is_side(source_session, payload) then
            return nil
        end
        return build_editor_leaf(source_session, payload, focused_editor_win)
    end
    if node_type ~= "row" and node_type ~= "col" then
        return nil
    end
    local children = {}
    for _, child in ipairs(payload or {}) do
        local kept = filter_winlayout_node(source_session, child, focused_editor_win)
        if kept then
            children[#children + 1] = kept
        end
    end
    if #children == 0 then
        return nil
    end
    if #children == 1 then
        return children[1]
    end
    return { type = node_type, children = children }
end

local function resolve_focus_role(source_session, source_win, agent_info, has_editor)
    if panel_view.is_open(source_session) and source_win == source_session.panel.win then
        return "panel"
    end
    if agent_info.open and source_win == agent_info.win then
        return "agent"
    end
    if has_editor then
        return "editor"
    end
    if panel_view.is_open(source_session) then
        return "panel"
    end
    return agent_info.open and "agent" or "editor"
end

--- Captures a snapshot of `source_session`'s visual state (sidebar, visible
--- in-tab agent, editor split layout, and focus role) before tab cloning.
function M.capture_tab_snapshot(source_session)
    local source_win = vim.api.nvim_get_current_win()
    local panel_open = panel_view.is_open(source_session)
    local non_float_count = 0
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(source_session.tab)) do
        if not is_floating_window(win) then
            non_float_count = non_float_count + 1
        end
    end
    local panel_win = panel_open and source_session.panel.win or nil
    local ok_pview, panel_view_state = false, nil
    if panel_win then
        ok_pview, panel_view_state = pcall(vim.api.nvim_win_call, panel_win, vim.fn.winsaveview)
    end
    local agent_info = describe_agent_state(source_session)
    local focused_editor_win = resolve_focused_editor_win(source_session, source_win)
    if is_floating_window(focused_editor_win) then
        focused_editor_win = main_window.find_existing(source_session)
    end
    local tab_nr = vim.api.nvim_tabpage_get_number(source_session.tab)
    local editor_layout = filter_winlayout_node(source_session, vim.fn.winlayout(tab_nr), focused_editor_win)
    return {
        source_session = source_session,
        source_tab = source_session.tab,
        panel_open = panel_open,
        panel_width = (panel_win and non_float_count > 1) and vim.api.nvim_win_get_width(panel_win) or nil,
        panel_cursor = panel_win and vim.api.nvim_win_get_cursor(panel_win) or nil,
        panel_view = ok_pview and panel_view_state or nil,
        panel_hide_viewed = source_session.panel_hide_viewed == true,
        source_panel_buf = source_session.panel and source_session.panel.buf or nil,
        agent = agent_info,
        editor_layout = editor_layout,
        focus_role = resolve_focus_role(source_session, source_win, agent_info, editor_layout ~= nil),
    }
end

local function is_window_moved_out(source_tab, target_buf, new_buf)
    if not target_buf or new_buf ~= target_buf or not vim.api.nvim_tabpage_is_valid(source_tab) then
        return false
    end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(source_tab)) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == target_buf then
            return false
        end
    end
    return true
end

local function is_source_ui_buffer(snapshot, buf)
    local source = snapshot.source_session
    if buf == snapshot.source_panel_buf or buf == snapshot.agent.buf then
        return true
    end
    local stream_buffers = source.stream and source.stream.buffers
    if stream_buffers and (buf == stream_buffers.main or buf == stream_buffers.left) then
        return true
    end
    if source.conversation and buf == source.conversation.buf then
        return true
    end
    return type(vim.b[buf].jpr_base_path) == "string" and vim.b[buf].jpr_base_path ~= ""
end

local function restore_window_view(win, view, cursor)
    if not win or not vim.api.nvim_win_is_valid(win) then
        return
    end
    if type(view) == "table" then
        pcall(vim.api.nvim_win_call, win, function()
            vim.fn.winrestview(view)
        end)
    elseif type(cursor) == "table" then
        local line_count = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
        pcall(vim.api.nvim_win_set_cursor, win, { math.max(1, math.min(cursor[1], line_count)), cursor[2] or 0 })
    end
end

local function populate_editor_leaf(new_session, win, leaf)
    if leaf.kind == "stream" then
        require("jpr.views.stream").clone_into_window(new_session, win, {
            focus = false,
            after_draw = function()
                restore_window_view(win, leaf.view, leaf.cursor)
            end,
        })
        return
    end
    if leaf.kind == "conversation" then
        require("jpr.views.conversation").show(new_session, {
            win = win,
            focus = false,
            initial_threads = leaf.threads,
            restore_view = leaf.view,
        })
        return
    end
    if leaf.kind == "deleted" and type(leaf.path) == "string" then
        main_window.edit(new_session, win, leaf.path)
        restore_window_view(win, leaf.view, leaf.cursor)
        return
    end
    if leaf.buf and vim.api.nvim_buf_is_valid(leaf.buf) then
        vim.api.nvim_win_set_buf(win, leaf.buf)
        require("jpr").bind_session_keys(leaf.buf)
        restore_window_view(win, leaf.view, leaf.cursor)
    end
end

local function build_editor_tree(new_session, root_win, node, created_leaves)
    if node.type == "leaf" then
        populate_editor_leaf(new_session, root_win, node)
        created_leaves[#created_leaves + 1] = { win = root_win, leaf = node }
        return root_win
    end
    local split_dir = node.type == "row" and "right" or "below"
    local current_win = root_win
    local child_wins = { root_win }
    for index = 2, #node.children do
        local scratch = vim.api.nvim_create_buf(false, true)
        vim.bo[scratch].bufhidden = "wipe"
        current_win = vim.api.nvim_open_win(scratch, false, { split = split_dir, win = current_win })
        child_wins[index] = current_win
    end
    for index, child in ipairs(node.children) do
        build_editor_tree(new_session, child_wins[index], child, created_leaves)
    end
    return child_wins[1]
end

local function apply_override_target(new_session, target_win, override_target)
    if override_target.kind == "file" and type(override_target.path) == "string" then
        main_window.edit(new_session, target_win, override_target.path)
        return target_win
    end
    if override_target.kind == "summary" or override_target.kind == "conversation" then
        require("jpr.views.conversation").show(new_session, {
            target = override_target.kind,
            win = target_win,
            focus = true,
        })
        return target_win
    end
    return target_win
end

local function setup_cloned_editor(new_session, initial_win, snapshot, override_target, keep_initial_buf)
    if type(override_target) == "table" then
        local win = apply_override_target(new_session, initial_win, override_target)
        new_session.last_editor_win = win
        return win, false
    end
    if keep_initial_buf then
        local buf = vim.api.nvim_win_get_buf(initial_win)
        require("jpr").bind_session_keys(buf)
        new_session.last_editor_win = initial_win
        return initial_win, false
    end
    if snapshot.editor_layout == nil then
        return nil, true
    end
    local created_leaves = {}
    build_editor_tree(new_session, initial_win, snapshot.editor_layout, created_leaves)
    local focused_win = created_leaves[1] and created_leaves[1].win or initial_win
    for _, entry in ipairs(created_leaves) do
        if entry.leaf.is_focused then
            focused_win = entry.win
        end
    end
    if #created_leaves > 1 then
        for _, entry in ipairs(created_leaves) do
            if vim.api.nvim_win_is_valid(entry.win) then
                pcall(vim.api.nvim_win_set_width, entry.win, entry.leaf.width)
                pcall(vim.api.nvim_win_set_height, entry.win, entry.leaf.height)
            end
        end
    end
    new_session.last_editor_win = focused_win
    return focused_win, false
end

local function restore_panel_cursor(new_session, snapshot)
    if not panel_view.is_open(new_session) then
        return
    end
    if type(snapshot.panel_view) == "table" then
        pcall(vim.api.nvim_win_call, new_session.panel.win, function()
            vim.fn.winrestview(snapshot.panel_view)
        end)
    end
    if type(snapshot.panel_cursor) == "table" then
        local line_count = vim.api.nvim_buf_line_count(new_session.panel.buf)
        local line = math.max(1, math.min(snapshot.panel_cursor[1], line_count))
        pcall(vim.api.nvim_win_set_cursor, new_session.panel.win, { line, 0 })
    end
end

local function close_unused_placeholder(placeholder_win, placeholder_buf)
    if placeholder_win and vim.api.nvim_win_is_valid(placeholder_win) then
        local tab = vim.api.nvim_win_get_tabpage(placeholder_win)
        if #vim.api.nvim_tabpage_list_wins(tab) > 1 then
            pcall(vim.api.nvim_win_close, placeholder_win, true)
        end
    end
    if placeholder_buf and is_clean_empty_buffer(placeholder_buf) and #vim.fn.win_findbuf(placeholder_buf) == 0 then
        pcall(vim.api.nvim_buf_delete, placeholder_buf, { force = true })
    end
end

local function apply_cloned_focus(new_session, snapshot, focused_editor_win, override_target)
    if type(override_target) == "table" and focused_editor_win and vim.api.nvim_win_is_valid(focused_editor_win) then
        pcall(vim.api.nvim_set_current_win, focused_editor_win)
        return
    end
    if snapshot.focus_role == "panel" and panel_view.is_open(new_session) then
        pcall(vim.api.nvim_set_current_win, new_session.panel.win)
    elseif focused_editor_win and vim.api.nvim_win_is_valid(focused_editor_win) then
        pcall(vim.api.nvim_set_current_win, focused_editor_win)
    elseif panel_view.is_open(new_session) then
        pcall(vim.api.nvim_set_current_win, new_session.panel.win)
    end
end

local function clone_into_tab(session_mod, new_tab, snapshot, override_target, keep_initial_buf)
    local source = snapshot.source_session
    local core = core_mod.get_core(source)
    if not core or core.closing then
        return nil
    end
    local initial_win = vim.api.nvim_get_current_win()
    local initial_buf = vim.api.nvim_win_get_buf(initial_win)
    local is_tcd_ok = pcall(vim.cmd.tcd, vim.fn.fnameescape(core.worktree))
    if not is_tcd_ok then
        return nil
    end
    local awaiting_vertical_agent = snapshot.agent.open == true and snapshot.agent.direction == "vertical"
    local pending_widths = (snapshot.panel_width or snapshot.agent.width)
        and {
            panel = snapshot.panel_width,
            agent = snapshot.agent.width,
            awaiting_agent = awaiting_vertical_agent,
        }
        or nil
    local new_session = session_mod.attach_tab_session(core, new_tab, {
        is_cloned = true,
        panel_hide_viewed = snapshot.panel_hide_viewed,
        pending_clone_widths = pending_widths,
        stream_opened = true,
        placeholder_buf = (not keep_initial_buf and is_clean_empty_buffer(initial_buf)) and initial_buf or nil,
    })

    local focused_editor_win, should_close_placeholder =
        setup_cloned_editor(new_session, initial_win, snapshot, override_target, keep_initial_buf)

    if snapshot.panel_open then
        local is_opened = pcall(panel_view.open, new_session, {
            width = snapshot.panel_width,
            focus = false,
            skip_reconcile = true,
        })
        if is_opened then
            restore_panel_cursor(new_session, snapshot)
        end
    end

    if should_close_placeholder and panel_view.is_open(new_session) then
        close_unused_placeholder(initial_win, initial_buf)
        should_close_placeholder = false
    else
        close_unused_placeholder(nil, new_session.placeholder_buf)
    end

    require("jpr.views.diff").reconcile(new_session)
    apply_cloned_focus(new_session, snapshot, focused_editor_win, override_target)
    require("jpr.views.layout").reconcile(new_session, { force = true })

    if snapshot.agent.open then
        local should_focus_agent = (type(override_target) ~= "table") and (snapshot.focus_role == "agent")
        require("jpr.agent").ensure_open(new_session, function()
            if should_close_placeholder then
                close_unused_placeholder(initial_win, initial_buf)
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
    return new_session
end

--- Opens a new review tab duplicating `source_session` (including its sidebar
--- state and a fresh agent session when open), showing `override_target`
--- (`{ kind = "file" | "summary" | "conversation", path? }`) in the main editor.
function M.open_in_new_tab(source_session, override_target)
    if not source_session or source_session.closing or not source_session.ready then
        return nil
    end
    local snapshot = M.capture_tab_snapshot(source_session)
    local session_mod = require("jpr.session")
    local new_tab
    M.with_internal_tabnew(function()
        vim.cmd("tabnew")
        new_tab = vim.api.nvim_get_current_tabpage()
    end)
    return clone_into_tab(session_mod, new_tab, snapshot, override_target, false)
end

local function handle_tab_leave(session_mod)
    if internal_tabnew_depth > 0 then
        return
    end
    local leaving_tab = vim.api.nvim_get_current_tabpage()
    local source_session = session_mod.by_tab[leaving_tab]
    if source_session and source_session.ready and not source_session.closing then
        last_leave_snapshot = M.capture_tab_snapshot(source_session)
    else
        last_leave_snapshot = nil
    end
end

local function handle_tab_new()
    if internal_tabnew_depth > 0 then
        return
    end
    local new_tab = vim.api.nvim_get_current_tabpage()
    if last_leave_snapshot and vim.api.nvim_tabpage_is_valid(last_leave_snapshot.source_tab) then
        pending_clone_by_tab[new_tab] = last_leave_snapshot
    end
    last_leave_snapshot = nil
end

local function handle_tab_enter()
    local entered_tab = vim.api.nvim_get_current_tabpage()
    if pending_clone_by_tab[entered_tab] == nil then
        last_leave_snapshot = nil
    end
end

local function handle_tab_new_entered(session_mod)
    local new_tab = vim.api.nvim_get_current_tabpage()
    local snapshot = pending_clone_by_tab[new_tab]
    pending_clone_by_tab[new_tab] = nil
    if not snapshot or internal_tabnew_depth > 0 or session_mod.by_tab[new_tab] ~= nil then
        return
    end
    local source = snapshot.source_session
    if not source or source.closing or not source.ready or session_mod.by_tab[snapshot.source_tab] ~= source then
        return
    end
    local initial_buf = vim.api.nvim_get_current_buf()
    if
        is_window_moved_out(snapshot.source_tab, snapshot.agent.buf, initial_buf)
        or is_window_moved_out(snapshot.source_tab, snapshot.source_panel_buf, initial_buf)
    then
        return
    end
    local keep_initial_buf = not is_clean_empty_buffer(initial_buf) and not is_source_ui_buffer(snapshot, initial_buf)
    clone_into_tab(session_mod, new_tab, snapshot, nil, keep_initial_buf)
end

--- Registers `TabLeave`, `TabNew`, `TabEnter`, and `TabNewEntered` handlers on
--- `augroup` to duplicate active review tabs on user `:tabnew` commands.
function M.attach(session_mod, augroup)
    vim.api.nvim_create_autocmd("TabLeave", {
        group = augroup,
        callback = function()
            handle_tab_leave(session_mod)
        end,
    })
    vim.api.nvim_create_autocmd("TabNew", {
        group = augroup,
        callback = handle_tab_new,
    })
    vim.api.nvim_create_autocmd("TabEnter", {
        group = augroup,
        callback = handle_tab_enter,
    })
    vim.api.nvim_create_autocmd("TabNewEntered", {
        group = augroup,
        callback = function()
            handle_tab_new_entered(session_mod)
        end,
    })
end

return M

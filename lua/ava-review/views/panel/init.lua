-- The PR panel window: draws render.panel output as a vertical-only collapsible
-- menu, opens files/conversation, toggles directories, toggles viewed on v,
-- and filters to files that still need review on u or by clicking the filter pill.
local comment_mode = require("ava-review.comments.mode")
local keymaps = require("ava-review.views.panel.keymaps")
local navigation = require("ava-review.views.panel.navigation")
local panel_cursor = require("ava-review.views.panel_cursor")
local render = require("ava-review.render.panel")

local M = {}

local namespace = vim.api.nvim_create_namespace("ava-review-panel")

local function git_stdout(worktree, git_arguments)
    local command = { "git", "-C", worktree }
    for _, argument in ipairs(git_arguments) do
        command[#command + 1] = argument
    end
    local output = vim.fn.system(command)
    if vim.v.shell_error ~= 0 then
        return nil
    end
    return vim.trim(output or "")
end

--- The branch checked out in `worktree`, or nil when git cannot answer.
--- Uses `vim.fn.system` so a panel redraw inside a job callback cannot stall
--- the libuv loop the way `vim.system(...):wait()` can.
local function read_checked_out_branch(worktree)
    if type(worktree) ~= "string" or worktree == "" or vim.fn.isdirectory(worktree) ~= 1 then
        return nil
    end
    local name = git_stdout(worktree, { "branch", "--show-current" })
    if name == nil then
        return nil
    end
    if name ~= "" then
        return name
    end
    local sha = git_stdout(worktree, { "rev-parse", "--short", "HEAD" })
    if sha == nil or sha == "" then
        return nil
    end
    return "detached-" .. sha
end

local function cached_checkout_branch(session)
    if type(session.worktree) ~= "string" or session.worktree == "" then
        return nil
    end
    if session.checkout_branch_known == true then
        return session.checkout_branch
    end
    session.checkout_branch = read_checked_out_branch(session.worktree)
    session.checkout_branch_known = true
    return session.checkout_branch
end

--- The panel's look in `window`, local to the window: `vim.wo` would also set
--- the window's global values, which a window split from the panel (the main
--- window, when there is none) would inherit for the files it opens.
local function style_window(window)
    local function set(name, value)
        vim.api.nvim_set_option_value(name, value, { win = window, scope = "local" })
    end
    set("number", false)
    set("relativenumber", false)
    set("signcolumn", "no")
    set("winfixwidth", true)
    set("cursorline", true)
    set("wrap", false)
    set("sidescrolloff", 0)
end

local function count_non_floating_windows(tab)
    if not tab or not vim.api.nvim_tabpage_is_valid(tab) then
        return 0
    end
    local window_count = 0
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        local window_config = vim.api.nvim_win_get_config(window)
        if not window_config.relative or window_config.relative == "" then
            window_count = window_count + 1
        end
    end
    return window_count
end

--- Returns whether `session`'s diff sidebar panel window is currently open.
function M.is_open(session)
    local panel = session and session.panel
    return panel ~= nil
        and panel.win ~= nil
        and panel.buf ~= nil
        and vim.api.nvim_win_is_valid(panel.win)
        and vim.api.nvim_buf_is_valid(panel.buf)
        and vim.api.nvim_win_get_buf(panel.win) == panel.buf
        and vim.api.nvim_win_get_tabpage(panel.win) == session.tab
end

--- Opens the panel on the left of `session`'s tab (or focuses it if already open).
--- Optional `open_options` accepts `{ width?: integer, focus?: boolean, skip_reconcile?: boolean }`.
function M.open(session, open_options)
    local options = type(open_options) == "table" and open_options or {}
    local should_focus = options.focus ~= false
    local origin_window = vim.api.nvim_get_current_win()
    if M.is_open(session) then
        if should_focus then
            vim.api.nvim_set_current_win(session.panel.win)
        end
        require("ava-review.views.layout").reconcile(session, { force = true })
        return
    end
    if session.tab and vim.api.nvim_tabpage_is_valid(session.tab) and vim.api.nvim_get_current_tabpage() ~= session.tab then
        vim.api.nvim_set_current_tabpage(session.tab)
    end
    local collapsed_directories = navigation.collapsed_set_from_view(session.view)
    M.close(session)
    local buffer = vim.api.nvim_create_buf(false, true)
    local buffer_key = require("ava-review.session").buf_key(session)
    local is_named, name_error = pcall(vim.api.nvim_buf_set_name, buffer, "ava-review://panel/" .. buffer_key)
    if not is_named then
        vim.api.nvim_buf_delete(buffer, { force = true })
        error(name_error, 0)
    end
    vim.bo[buffer].filetype = "ava-review-panel"
    vim.bo[buffer].bufhidden = "wipe"
    vim.bo[buffer].modifiable = false
    vim.cmd("topleft vsplit")
    local window = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(window, buffer)
    local target_width = type(options.width) == "number" and options.width > 0 and options.width
        or require("ava-review").config.panel_width
    vim.api.nvim_win_set_width(window, target_width)
    style_window(window)
    session.panel_collapsed_dirs = collapsed_directories
    session.panel = { buf = buffer, win = window, paths = {}, rows = {}, selectable_lines = {}, collapsed_dirs = collapsed_directories }
    keymaps.bind_all(M, session, buffer)
    M.render(session, session.view or {})
    if not should_focus and vim.api.nvim_win_is_valid(origin_window) then
        pcall(vim.api.nvim_set_current_win, origin_window)
    end
    if options.skip_reconcile ~= true then
        require("ava-review.views.layout").reconcile(session, { force = true })
    end
end

--- Toggles `session`'s diff sidebar panel, preserving collapsed directories and
--- refusing to close the last window in the tab.
function M.toggle(session)
    require("ava-review.views.layout").clear_pending_clone_widths(session)
    if M.is_open(session) then
        if count_non_floating_windows(session.tab) <= 1 then
            require("ava-review").error("cannot close the last window in the tab")
            return false
        end
        session.panel_collapsed_dirs = session.panel.collapsed_dirs
        M.close(session)
        session.panel = nil
        require("ava-review.views.layout").reconcile(session, { force = true })
        return true
    end
    M.open(session)
    return true
end

--- Wipes the panel buffer, which also closes its window.
function M.close(session)
    local panel = session.panel
    if panel then
        panel_cursor.clear(panel)
    end
    if panel and panel.collapsed_dirs then
        session.panel_collapsed_dirs = panel.collapsed_dirs
    end
    if panel and panel.buf and vim.api.nvim_buf_is_valid(panel.buf) then
        vim.api.nvim_buf_delete(panel.buf, { force = true })
    end
end

local function apply_panel_buffer(panel, built)
    panel.paths = built.paths
    panel.rows = built.rows
    panel.highlights = built.highlights
    panel.selectable_lines = built.selectable_lines
    panel.comment_mode_line = built.comment_mode_line
    panel.filter_line = built.filter_line
    panel.summary_line = built.summary_line
    panel.conversation_line = built.conversation_line
    panel.guide_line = built.guide_line
    vim.bo[panel.buf].modifiable = true
    vim.api.nvim_buf_set_lines(panel.buf, 0, -1, false, built.lines)
    vim.bo[panel.buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(panel.buf, namespace, 0, -1)
    for _, highlight in ipairs(built.highlights) do
        vim.api.nvim_buf_set_extmark(
            panel.buf,
            namespace,
            highlight.line,
            highlight.col_start,
            { end_col = highlight.col_end, hl_group = highlight.group }
        )
    end
end

--- Redraws the panel from `view`, preserving the cursor on the same item path.
function M.render(session, view)
    local panel = session.panel
    if not panel or not vim.api.nvim_buf_is_valid(panel.buf) then
        return
    end
    local previous_line = vim.api.nvim_win_is_valid(panel.win) and vim.api.nvim_win_get_cursor(panel.win)[1] or nil
    local previous_row = previous_line and panel.rows and panel.rows[previous_line] or nil
    local effective_view = view
    if session.is_read_only == true and (type(view) ~= "table" or view.isReadOnly ~= true) then
        effective_view = vim.tbl_extend("force", type(view) == "table" and view or {}, { isReadOnly = true })
    end
    local width = vim.api.nvim_win_is_valid(panel.win) and vim.api.nvim_win_get_width(panel.win) or nil
    local collapsed_directories = navigation.collapsed_set_from_view(effective_view)
    panel.collapsed_dirs = collapsed_directories
    session.panel_collapsed_dirs = collapsed_directories
    local configured_keys = require("ava-review").config.keys
    local comment_mode_key = (type(configured_keys) == "table" and configured_keys.comment_mode) or false
    local built = render.build(effective_view, os.time(), {
        collapsed_dirs = collapsed_directories,
        width = width,
        checkout_branch = cached_checkout_branch(session),
        hide_viewed = session.panel_hide_viewed == true,
        comment_mode = comment_mode.get_active_mode_from_session(session),
        comment_mode_key = comment_mode_key,
    })
    apply_panel_buffer(panel, built)
    local target_line = navigation.find_preserved_cursor_line(built, previous_row, previous_line)
    if target_line then
        navigation.set_cursor_line(panel, target_line)
    end
    panel_cursor.sync(panel)
end

--- Returns the 1-based cursor line and row metadata under the panel cursor, or nil.
function M.get_row_under_cursor(session)
    local panel = session and session.panel
    if not panel or not vim.api.nvim_win_is_valid(panel.win) then
        return nil
    end
    local cursor_line = vim.api.nvim_win_get_cursor(panel.win)[1]
    local row = panel.rows and panel.rows[cursor_line] or nil
    if not row then
        return nil
    end
    return { line = cursor_line, row = row }
end

local function open_conversation_target(session, target, target_mode)
    if target_mode == "tab" then
        return require("ava-review.session.clone").open_in_new_tab(session, { kind = target })
    end
    if target_mode == "vsplit" or target_mode == "split" then
        local direction = target_mode == "vsplit" and "vertical" or "horizontal"
        local split_window = require("ava-review.views.main_window").open_split(session, direction)
        return require("ava-review.views.conversation").show(session, { target = target, win = split_window })
    end
    if target == "summary" then
        return require("ava-review.session").summary_current()
    end
    return require("ava-review.session").conversation_current()
end

local function open_file_target(session, path, target_mode)
    local main_window = require("ava-review.views.main_window")
    local full_path, validation_error = main_window.validate_worktree_path(session, path)
    if not full_path then
        return require("ava-review").error(validation_error)
    end
    if target_mode == "tab" then
        return require("ava-review.session.clone").open_in_new_tab(session, { kind = "file", path = path })
    end
    if target_mode == "vsplit" or target_mode == "split" then
        local direction = target_mode == "vsplit" and "vertical" or "horizontal"
        local split_window = main_window.open_split(session, direction)
        return main_window.edit(session, split_window, path)
    end
    return main_window.edit(session, main_window.find(session), path)
end

local function open_guide_target(session, mode)
    if mode == "tab" then
        return require("ava-review.session.clone").open_in_new_tab(session, { kind = "guide" })
    end
    local window
    if mode == "vsplit" or mode == "split" then
        local direction = mode == "vsplit" and "vertical" or "horizontal"
        window = require("ava-review.views.main_window").open_split(session, direction)
    end
    return require("ava-review.views.guide").show(session, { win = window })
end

--- Opens the diff summary, conversation, or file on the cursor line according
--- to `target_mode` (`"current"`, `"tab"`, `"vsplit"`, or `"split"`). Directory
--- and non-selectable rows are no-ops.
function M.open_under_cursor(session, target_mode)
    local panel = session.panel
    if not panel or not vim.api.nvim_win_is_valid(panel.win) then
        return
    end
    local mode = target_mode or "current"
    local cursor_line = vim.api.nvim_win_get_cursor(panel.win)[1]
    if cursor_line == panel.summary_line then
        return open_conversation_target(session, "summary", mode)
    end
    if cursor_line == panel.conversation_line then
        return open_conversation_target(session, "conversation", mode)
    end
    if cursor_line == panel.guide_line then
        return open_guide_target(session, mode)
    end
    local path = panel.paths[cursor_line]
    if not path then
        return
    end
    return open_file_target(session, path, mode)
end

--- Opens the diff summary, conversation, or file on the cursor line in the main window beside the panel.
function M.open_file_under_cursor(session)
    return M.open_under_cursor(session, "current")
end

M.advance_after_viewed = navigation.advance_after_viewed

--- Marks the file or directory on the cursor line viewed, or unviewed when
--- already viewed.
function M.toggle_viewed_under_cursor(session)
    local row_info = M.get_row_under_cursor(session)
    if not row_info then
        return
    end
    local row = row_info.row
    local files = (session.view and session.view.files) or {}
    if row.kind == "dir" then
        local toggle = render.collect_directory_toggle_from_files(files, row.path)
        if not toggle then
            return
        end
        require("ava-review.session").request(session, "setViewed", { paths = toggle.paths, viewed = toggle.viewed }, function(updated_view)
            if toggle.viewed then
                M.advance_after_viewed(session, updated_view, toggle.paths, { focus_next = false })
            end
        end)
        return
    end
    if row.kind ~= "file" or not row.path then
        return
    end
    local viewed
    for _, file in ipairs(files) do
        if file.path == row.path then
            viewed = file.viewed
        end
    end
    local should_mark_viewed = viewed ~= "VIEWED"
    require("ava-review.session").request(session, "setViewed", { path = row.path, viewed = should_mark_viewed }, function(updated_view)
        if should_mark_viewed then
            M.advance_after_viewed(session, updated_view, { row.path }, { focus_next = false })
        end
    end)
end

return M

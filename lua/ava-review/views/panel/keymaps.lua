-- Keymaps, mouse click handling, and cursor autocmds for the PR sidebar panel.
local mouse = require("ava-review.mouse")
local navigation = require("ava-review.views.panel.navigation")
local panel_cursor = require("ava-review.views.panel_cursor")

local M = {}

local HORIZONTAL_NOOP_KEYS = { "0", "^", "$", "w", "W", "b", "B", "e", "E", "ge", "gE", "f", "F", "t", "T", ";", "," }

local function request_set_collapsed(session, path, is_collapsed)
    require("ava-review.session").request(session, "setCollapsed", { path = path, collapsed = is_collapsed }, function(updated_view)
        if type(updated_view) == "table" then
            require("ava-review.session").show_panel_only(session, updated_view)
        end
    end)
end

local function collapse_directory_or_jump_to_parent(panel_module, session)
    local row_info = panel_module.get_row_under_cursor(session)
    if not row_info then
        return
    end
    local panel, row = session.panel, row_info.row
    if row.kind == "dir" and not row.is_collapsed then
        return request_set_collapsed(session, row.path, true)
    end
    if row.parent_dir then
        local parent_line = navigation.find_directory_line(panel, row.parent_dir)
        if parent_line then
            navigation.set_cursor_line(panel, parent_line)
        end
    end
end

local function expand_directory_or_enter_first_child(panel_module, session)
    local row_info = panel_module.get_row_under_cursor(session)
    if not row_info then
        return
    end
    local panel, row = session.panel, row_info.row
    if row.kind ~= "dir" then
        return
    end
    if row.is_collapsed then
        return request_set_collapsed(session, row.path, false)
    end
    local current_index = navigation.find_selectable_index(panel.selectable_lines, row_info.line)
    local next_line = current_index and panel.selectable_lines[current_index + 1] or nil
    local next_row = next_line and panel.rows[next_line] or nil
    if next_row and type(next_row.depth) == "number" and next_row.depth > row.depth then
        navigation.set_cursor_line(panel, next_line)
    end
end

local function expand_directory_or_open_item(panel_module, session)
    local row_info = panel_module.get_row_under_cursor(session)
    if not row_info then
        return
    end
    local row = row_info.row
    if row.kind == "dir" then
        if row.is_collapsed then
            request_set_collapsed(session, row.path, false)
        end
        return
    end
    panel_module.open_file_under_cursor(session)
end

local function toggle_directory_or_open_item(panel_module, session)
    local row_info = panel_module.get_row_under_cursor(session)
    if not row_info then
        return
    end
    local row = row_info.row
    if row.kind == "dir" then
        return request_set_collapsed(session, row.path, not row.is_collapsed)
    end
    panel_module.open_file_under_cursor(session)
end

local function toggle_unviewed_filter(panel_module, session)
    session.panel_hide_viewed = not session.panel_hide_viewed
    panel_module.render(session, session.view or {})
end

local function on_left_click(panel_module, session)
    local panel = session.panel
    local click = mouse.get_click()
    if not panel or not click then
        return
    end
    if not mouse.is_click_in_window(click, panel.win) then
        return mouse.passthrough("<LeftMouse>")
    end
    if click.line == panel.comment_mode_line then
        return require("ava-review.session").toggle_comment_mode(session)
    end
    if click.line == panel.filter_line then
        return toggle_unviewed_filter(panel_module, session)
    end
    if panel.rows[click.line] == nil then
        return
    end
    navigation.set_cursor_line(panel, click.line)
    toggle_directory_or_open_item(panel_module, session)
end

local function bind_cursor_autocmds(session, buffer)
    vim.api.nvim_create_autocmd({ "CursorMoved", "WinEnter", "WinScrolled", "VimResized" }, {
        buffer = buffer,
        callback = function()
            if not session.panel or vim.api.nvim_get_current_win() ~= session.panel.win then
                return
            end
            navigation.clamp_cursor(session.panel)
            panel_cursor.sync(session.panel)
        end,
    })
    vim.api.nvim_create_autocmd("WinLeave", {
        buffer = buffer,
        callback = function()
            panel_cursor.clear(session.panel)
        end,
    })
    vim.api.nvim_create_autocmd("ColorScheme", {
        buffer = buffer,
        callback = function()
            panel_cursor.sync(session.panel)
        end,
    })
end

local function bind_navigation_keymaps(panel_module, session, buffer)
    local map = function(lhs, rhs, description)
        vim.keymap.set("n", lhs, rhs, { buffer = buffer, nowait = true, silent = true, desc = description })
    end
    for _, key in ipairs(HORIZONTAL_NOOP_KEYS) do
        map(key, "<Nop>", "Disabled horizontal motion in Ava Review panel")
    end
    map("j", function() navigation.move_selection(session, vim.v.count1) end, "Next item in Ava Review panel")
    map("<Down>", function() navigation.move_selection(session, vim.v.count1) end, "Next item in Ava Review panel")
    map("k", function() navigation.move_selection(session, -vim.v.count1) end, "Previous item in Ava Review panel")
    map("<Up>", function() navigation.move_selection(session, -vim.v.count1) end, "Previous item in Ava Review panel")
    map("gg", function() navigation.jump_selection(session, false) end, "First item in Ava Review panel")
    map("<Home>", function() navigation.jump_selection(session, false) end, "First item in Ava Review panel")
    map("G", function() navigation.jump_selection(session, true) end, "Last item in Ava Review panel")
    map("<End>", function() navigation.jump_selection(session, true) end, "Last item in Ava Review panel")
    map("h", function() collapse_directory_or_jump_to_parent(panel_module, session) end, "Collapse directory or jump to parent")
    map("<Left>", function() collapse_directory_or_jump_to_parent(panel_module, session) end, "Collapse directory or jump to parent")
    map("l", function() expand_directory_or_enter_first_child(panel_module, session) end, "Expand directory or step into first child")
    map("<Right>", function() expand_directory_or_enter_first_child(panel_module, session) end, "Expand directory or step into first child")
end

local function bind_action_keymaps(panel_module, session, buffer)
    local map = function(lhs, rhs, description)
        vim.keymap.set("n", lhs, rhs, { buffer = buffer, nowait = true, silent = true, desc = description })
    end
    map("<CR>", function() toggle_directory_or_open_item(panel_module, session) end, "Open the conversation or file, or toggle directory")
    map("<LeftMouse>", function() on_left_click(panel_module, session) end, "Click to open file or toggle directory")
    map("o", function() expand_directory_or_open_item(panel_module, session) end, "Open the conversation or file under the cursor")
    map("v", function() panel_module.toggle_viewed_under_cursor(session) end, "Toggle viewed for the file or directory under the cursor")
    map("u", function() toggle_unviewed_filter(panel_module, session) end, "Show only files and directories that still need review")
    map("r", function() require("ava-review.views.panel_input").start_rename(session) end, "Rename or move file or directory under cursor")
    map("a", function() require("ava-review.views.panel_input").start_create(session) end, "Create file or directory under cursor")
    map("?", function() require("ava-review.views.cheatsheet").open() end, "Show Ava Review keyboard shortcuts")
    local ava_review = require("ava-review")
    ava_review.bind_session_keys(buffer)
    local keys = ava_review.config.keys or {}
    if type(keys.panel_open_tab) == "string" and keys.panel_open_tab ~= "" then
        vim.keymap.set("n", keys.panel_open_tab, "<Plug>(ava-review-panel-open-tab)", { buffer = buffer, remap = true, silent = true, nowait = true, desc = "Open file, diff summary, or PR conversation in a new review tab" })
    end
    if type(keys.panel_open_vsplit) == "string" and keys.panel_open_vsplit ~= "" then
        vim.keymap.set("n", keys.panel_open_vsplit, "<Plug>(ava-review-panel-open-vsplit)", { buffer = buffer, remap = true, silent = true, nowait = true, desc = "Open file, diff summary, or PR conversation in a vertical split" })
    end
    if type(keys.panel_open_split) == "string" and keys.panel_open_split ~= "" then
        vim.keymap.set("n", keys.panel_open_split, "<Plug>(ava-review-panel-open-split)", { buffer = buffer, remap = true, silent = true, nowait = true, desc = "Open file, diff summary, or PR conversation in a horizontal split" })
    end
    if type(keys.full_diff) == "string" and keys.full_diff ~= "" then
        vim.keymap.set("n", keys.full_diff, "<Plug>(ava-review-full-diff)", { buffer = buffer, remap = true, silent = true, nowait = true, desc = "Switch to the full branch diff view" })
    end
    if type(keys.file_comment) == "string" and keys.file_comment ~= "" then
        vim.keymap.set("n", keys.file_comment, "<Plug>(ava-review-file-comment)", { buffer = buffer, remap = true, silent = true, nowait = true, desc = "New file-level comment on the file under the cursor" })
    end
    if type(keys.toggle_viewed) == "string" and keys.toggle_viewed ~= "" and keys.toggle_viewed ~= "v" then
        vim.keymap.set("n", keys.toggle_viewed, "<Plug>(ava-review-toggle-viewed)", { buffer = buffer, remap = true, silent = true, nowait = true, desc = "Toggle viewed for the file or directory under the cursor" })
    end
end

--- Attaches cursor autocmds, navigation keymaps, and action keymaps to `buffer`.
function M.bind_all(panel_module, session, buffer)
    bind_cursor_autocmds(session, buffer)
    bind_navigation_keymaps(panel_module, session, buffer)
    bind_action_keymaps(panel_module, session, buffer)
end

return M

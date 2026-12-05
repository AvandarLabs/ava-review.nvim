local ava_review = require("ava-review")
local session = require("ava-review.session")
local panel_view = require("ava-review.views.panel")
local layout = require("ava-review.views.layout")
local main_window = require("ava-review.views.main_window")

local function press_panel(context, lhs, line)
    panel_view.render(context.review, context.tree_view)
    vim.api.nvim_set_current_win(context.review.panel.win)
    vim.api.nvim_win_set_cursor(context.review.panel.win, { line, 0 })
    context.helpers.press_key(lhs)
end

local function submit_comment(helpers, body)
    local compose_window = helpers.find_floating_window("[github]")
    assert(compose_window ~= nil, "compose window opened")
    vim.api.nvim_set_current_win(compose_window)
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(compose_window), 0, -1, false, { body })
    helpers.press_key("<C-s>")
    return compose_window
end

local function assert_sidebar_file_comment_shortcuts(context)
    local review = context.review
    local helpers = context.helpers
    dofile(context.root .. "/plugin/ava-review.lua")
    panel_view.render(review, context.tree_view)
    local panel_lines = vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false)
    assert(panel_lines[9]:find("Diff summary", 1, true) ~= nil, panel_lines[9])
    assert(panel_lines[11]:find("src/", 1, true) ~= nil, panel_lines[11])
    assert(panel_lines[12]:find("a.rs", 1, true) ~= nil, panel_lines[12])

    local comments_before = #helpers.read_requests(context.log, "comment")
    press_panel(context, "gc", 12)
    submit_comment(helpers, "file from gc")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(context.log, "comment") == comments_before + 1
    end), "sidebar gc file comment sent")
    local gc_file = helpers.read_requests(context.log, "comment")[comments_before + 1].params
    assert(vim.deep_equal(gc_file.anchor, { file = "src/a.rs", kind = "file", side = "RIGHT" }), vim.inspect(gc_file))

    press_panel(context, "gf", 12)
    submit_comment(helpers, "file from gf")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(context.log, "comment") == comments_before + 2
    end), "sidebar gf file comment sent")
    local gf_file = helpers.read_requests(context.log, "comment")[comments_before + 2].params
    assert(vim.deep_equal(gf_file.anchor, { file = "src/a.rs", kind = "file", side = "RIGHT" }), vim.inspect(gf_file))
    return comments_before + 2
end

local function assert_sidebar_pr_comment_and_directory_error(context, comments_before)
    local helpers = context.helpers
    press_panel(context, "gc", 9)
    submit_comment(helpers, "pr from summary")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(context.log, "comment") == comments_before + 1
    end), "sidebar gc on Diff summary sent a PR comment")
    local summary_comment = helpers.read_requests(context.log, "comment")[comments_before + 1].params
    assert(vim.deep_equal(summary_comment.anchor, { kind = "pr", side = "RIGHT" }), vim.inspect(summary_comment))

    local comment_errors = {}
    local report_error = ava_review.error
    ava_review.error = function(message)
        comment_errors[#comment_errors + 1] = message
    end
    press_panel(context, "gc", 11)
    assert(#comment_errors == 1, "gc on a directory reports an error: " .. vim.inspect(comment_errors))
    assert(helpers.find_floating_window("[github]") == nil, "gc on a directory opens no compose window")
    ava_review.error = report_error

    press_panel(context, "gp", 11)
    submit_comment(helpers, "pr from gp")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(context.log, "comment") == comments_before + 2
    end), "gp sends a PR comment from a directory row")
    local gp_comment = helpers.read_requests(context.log, "comment")[comments_before + 2].params
    assert(vim.deep_equal(gp_comment.anchor, { kind = "pr", side = "RIGHT" }), vim.inspect(gp_comment))
end

local function assert_set_collapsed_error_and_sync_state(context)
    local review = context.review
    local lines_before_bad_collapse = vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false)
    local was_bad_collapse_applied = false
    session.request(review, "setCollapsed", { path = "../x", collapsed = true }, function()
        was_bad_collapse_applied = true
    end)
    assert(vim.wait(3000, function()
        return #context.find_log_lines('"path":"../x"') >= 1
    end), "unsafe setCollapsed is sent")
    assert(was_bad_collapse_applied == false, "a failed setCollapsed does not apply")
    assert(
        vim.deep_equal(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), lines_before_bad_collapse),
        "a failed setCollapsed leaves the panel lines"
    )

    local collapsed_view = vim.deepcopy(context.tree_view)
    collapsed_view.collapsedDirs = { "src" }
    session.show(review, collapsed_view)
    local collapsed_text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
    assert(collapsed_text:find("▸ src/", 1, true) ~= nil, "show renders collapsed src/: " .. collapsed_text)
    assert(
        collapsed_text:find("a.rs", 1, true) == nil and collapsed_text:find("b.rs", 1, true) == nil,
        "show hides children of collapsed src/: " .. collapsed_text
    )

    local expanded_view = vim.deepcopy(context.tree_view)
    expanded_view.collapsedDirs = nil
    session.show(review, expanded_view)
    local expanded_text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
    assert(expanded_text:find("▾ src/", 1, true) ~= nil, "synced view renders expanded src/: " .. expanded_text)
    assert(
        expanded_text:find("a.rs", 1, true) ~= nil and expanded_text:find("b.rs", 1, true) ~= nil,
        "synced view restores src/ children: " .. expanded_text
    )
end

local function count_editor_windows(review)
    local editor_window_count = 0
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(review.tab)) do
        if not main_window.is_side(review, window) then
            editor_window_count = editor_window_count + 1
        end
    end
    return editor_window_count
end

local function find_panel_line(review, kind, path)
    for line, row in pairs(review.panel.rows) do
        if row.kind == kind and row.path == path then
            return line
        end
    end
    return nil
end

local function mark_paths_viewed(context, paths, viewed_count)
    local updated = vim.deepcopy(context.tree_view)
    local marked = {}
    for _, path in ipairs(paths) do
        marked[path] = true
    end
    for _, file in ipairs(updated.files) do
        if marked[file.path] then
            file.viewed = "VIEWED"
        end
    end
    updated.viewedCount = viewed_count
    vim.fn.writefile({ vim.json.encode(updated) }, context.set_viewed_payload)
    return updated
end

local function open_agent_without_editor(context)
    local review = context.review
    local panel_window = context.panel_window
    vim.api.nvim_set_current_win(panel_window)
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(review.tab)) do
        if window ~= panel_window and vim.api.nvim_win_is_valid(window) then
            vim.api.nvim_win_close(window, true)
        end
    end
    local agent_buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[agent_buffer].bufhidden = "hide"
    local agent_window = require("ava-review.agent.window").open_for_direction(review, agent_buffer, "vertical", "claude", ava_review.config)
    review.agent = { buf = agent_buffer, win = agent_window, job = 999, exited = false, kind = "claude" }
    layout.reconcile(review, { force = true })
    panel_view.render(review, context.tree_view)
    assert(layout.classify_tab_windows(review).has_editor == false, "editor starts closed beside the agent")
    assert(count_editor_windows(review) == 0, "no editor window before marking viewed")
end

local function assert_marking_viewed_keeps_editor_closed_beside_agent(context)
    local review = context.review
    local panel_window = context.panel_window
    open_agent_without_editor(context)

    local readme_line = find_panel_line(review, "file", "README.md")
    local src_line = find_panel_line(review, "dir", "src")
    assert(readme_line ~= nil and src_line ~= nil, "README.md and src/ rows are selectable")

    mark_paths_viewed(context, { "README.md" }, 4242)
    local before_file_marks = #context.find_sent_requests('"path":"README.md"')
    context.press("v", readme_line)
    assert(vim.wait(3000, function()
        return review.view.viewedCount == 4242 and #context.find_sent_requests('"path":"README.md"') == before_file_marks + 1
    end), "v on a file still sends setViewed while the editor is closed")
    vim.wait(50, function() return false end)
    assert(count_editor_windows(review) == 0, "marking a file viewed leaves the editor closed")
    assert(vim.api.nvim_get_current_win() == panel_window, "marking a file viewed keeps the sidebar focused")

    panel_view.render(review, context.tree_view)
    src_line = find_panel_line(review, "dir", "src")
    mark_paths_viewed(context, { "src/a.rs", "src/b.rs" }, 4243)
    local before_directory_marks = #context.find_sent_requests('"paths":')
    context.press("v", src_line)
    assert(vim.wait(3000, function()
        return review.view.viewedCount == 4243 and #context.find_sent_requests('"paths":') == before_directory_marks + 1
    end), "v on a directory still sends setViewed while the editor is closed")
    vim.wait(50, function() return false end)
    assert(count_editor_windows(review) == 0, "marking a directory viewed leaves the editor closed")
    assert(vim.api.nvim_get_current_win() == panel_window, "marking a directory viewed keeps the sidebar focused")
end

-- u shows only files that still need review (with gu unbound on the panel),
-- clicking the header filter pill toggles the same filter, and the choice
-- survives closing the sidebar.
local function assert_unviewed_filter_shortcut(context)
    local review = context.review
    local filtered_view = vim.deepcopy(context.tree_view)
    filtered_view.files[1].viewed = "VIEWED"
    filtered_view.files[2].viewed = "DISMISSED"
    filtered_view.files[3].viewed = "VIEWED"
    filtered_view.viewedCount = 2
    review.view = filtered_view
    panel_view.render(review, filtered_view)
    vim.api.nvim_set_current_win(review.panel.win)
    local gu_map = vim.fn.maparg("gu", "n", false, true)
    assert(type(gu_map) ~= "table" or gu_map.callback == nil, "gu is unbound on the panel")
    local u_map = vim.fn.maparg("u", "n", false, true)
    assert(type(u_map) == "table" and type(u_map.callback) == "function", "u is mapped on the panel")

    context.press("u", find_panel_line(review, "file", "README.md"))
    local filtered_text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
    assert(filtered_text:find("filter: [u] unviewed only", 1, true) ~= nil, filtered_text)
    assert(filtered_text:find("README.md", 1, true) == nil, filtered_text)
    assert(filtered_text:find("b.rs", 1, true) == nil, filtered_text)
    assert(filtered_text:find("a.rs", 1, true) ~= nil, filtered_text)
    assert(filtered_text:find("src/", 1, true) ~= nil, filtered_text)
    assert(vim.api.nvim_get_current_win() == review.panel.win, "u keeps the sidebar focused")
    local cursor_after_filter = vim.api.nvim_win_get_cursor(review.panel.win)[1]
    assert(review.panel.rows[cursor_after_filter] ~= nil, "cursor lands on a visible row after hiding previous file")

    context.press("u", cursor_after_filter)
    local restored_text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
    assert(restored_text:find("filter: [u] all files", 1, true) ~= nil, restored_text)
    assert(restored_text:find("unviewed only", 1, true) == nil, restored_text)
    assert(restored_text:find("README.md", 1, true) ~= nil, restored_text)
    assert(restored_text:find("b.rs", 1, true) ~= nil, restored_text)
end

local function assert_unviewed_filter_click_and_panel_toggle(context)
    local review = context.review
    assert(review.panel.filter_line ~= nil, "filter_line is recorded on the panel")
    local original_filter_getmousepos = vim.fn.getmousepos
    local is_filter_click_ok, filter_click_error = pcall(function()
        vim.fn.getmousepos = function()
            return { winid = review.panel.win, line = review.panel.filter_line, column = 10 }
        end
        vim.api.nvim_set_current_win(review.panel.win)
        context.helpers.press_key("<LeftMouse>")
        assert(vim.api.nvim_get_current_win() == review.panel.win, "clicking filter pill keeps sidebar focused")
        local clicked_text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
        assert(clicked_text:find("filter: [u] unviewed only", 1, true) ~= nil, clicked_text)
        assert(clicked_text:find("README.md", 1, true) == nil, clicked_text)
        context.helpers.press_key("<LeftMouse>")
        local restored_click_text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
        assert(restored_click_text:find("filter: [u] all files", 1, true) ~= nil, restored_click_text)
        assert(restored_click_text:find("README.md", 1, true) ~= nil, restored_click_text)
    end)
    vim.fn.getmousepos = original_filter_getmousepos
    assert(is_filter_click_ok, tostring(filter_click_error))

    context.press("u", find_panel_line(review, "file", "README.md"))
    assert(panel_view.toggle(review) == true, "sidebar closes while the agent window is open")
    assert(panel_view.toggle(review) == true, "sidebar reopens")
    local reopened_text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
    assert(reopened_text:find("filter: [u] unviewed only", 1, true) ~= nil, reopened_text)
    assert(reopened_text:find("README.md", 1, true) == nil, reopened_text)
    assert(reopened_text:find("a.rs", 1, true) ~= nil, reopened_text)
end

return function(context)
    local comments_after_file = assert_sidebar_file_comment_shortcuts(context)
    assert_sidebar_pr_comment_and_directory_error(context, comments_after_file)
    assert_set_collapsed_error_and_sync_state(context)
    assert_marking_viewed_keeps_editor_closed_beside_agent(context)
    assert_unviewed_filter_shortcut(context)
    assert_unviewed_filter_click_and_panel_toggle(context)
end

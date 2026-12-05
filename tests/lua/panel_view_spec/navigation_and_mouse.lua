local session = require("ava-review.session")
local panel_view = require("ava-review.views.panel")
local stream_view = require("ava-review.views.stream")

local function run_panel_key(panel_window, lhs)
    vim.api.nvim_set_current_win(panel_window)
    local keys = vim.api.nvim_replace_termcodes(lhs, true, false, true)
    vim.api.nvim_feedkeys(keys, "xt", false)
end

local function create_tree_view(review)
    return {
        pr = review.view.pr,
        files = {
            { path = "README.md", additions = 2, deletions = 1, viewed = "UNVIEWED", threads = 1 },
            { path = "src/a.rs", additions = 3, deletions = 0, viewed = "UNVIEWED", threads = 0 },
            { path = "src/b.rs", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        },
        tree = {
            { depth = 0, name = "src" },
            { depth = 1, name = "a.rs", file = 1 },
            { depth = 1, name = "b.rs", file = 2 },
            { depth = 0, name = "README.md", file = 0 },
        },
        viewedCount = 0,
        threadCount = 1,
        draftCount = 0,
        conversationCount = 1,
        sync = { state = "synced", at = 1 },
    }
end

local function is_src_rendered_collapsed(review, expect_collapsed)
    local text = table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
    local has_children = text:find("a.rs", 1, true) ~= nil and text:find("b.rs", 1, true) ~= nil
    if expect_collapsed then
        local has_collapsed_dir = text:find("▸ src/", 1, true) ~= nil or text:find("▸ ✓ src/", 1, true) ~= nil
        return has_collapsed_dir and not has_children
    end
    local has_expanded_dir = text:find("▾ src/", 1, true) ~= nil or text:find("▾ ✓ src/", 1, true) ~= nil
    return has_expanded_dir and has_children
end

local function wait_src_collapsed(review, label, is_collapsed)
    assert(vim.wait(3000, function()
        return is_src_rendered_collapsed(review, is_collapsed)
    end), label)
end

local function assert_vertical_navigation_and_cursor_clamping(context)
    local review = context.review
    local panel_window = context.panel_window
    vim.api.nvim_set_current_win(panel_window)
    vim.api.nvim_win_set_cursor(panel_window, { 1, 3 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = review.panel.buf })
    local snapped_cursor = vim.api.nvim_win_get_cursor(panel_window)
    assert(snapped_cursor[1] == 9 and snapped_cursor[2] == 0, "header snaps to Diff summary col 0: " .. vim.inspect(snapped_cursor))
    local row_info = panel_view.get_row_under_cursor(review)
    assert(row_info and row_info.line == 9 and row_info.row.kind == "summary", vim.inspect(row_info))

    run_panel_key(panel_window, "w")
    run_panel_key(panel_window, "$")
    run_panel_key(panel_window, "0")
    assert(vim.api.nvim_win_get_cursor(panel_window)[2] == 0, "horizontal keys stay at col 0")
    assert(vim.wo[panel_window].sidescrolloff == 0, "sidescrolloff is 0 on panel window")

    run_panel_key(panel_window, "j")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 10, "j moves to Conversation")
    run_panel_key(panel_window, "j")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 11, "j moves to src/ dir")
    run_panel_key(panel_window, "G")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 14, "G jumps to last selectable item")
    run_panel_key(panel_window, "k")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 13, "k moves up to src/b.rs")
    run_panel_key(panel_window, "gg")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 9, "gg jumps to Diff summary")
end

local function assert_directory_collapse_shortcuts(context)
    local review = context.review
    local panel_window = context.panel_window
    local tree_view = context.tree_view

    tree_view.collapsedDirs = { "src" }
    panel_view.render(review, tree_view)
    assert(is_src_rendered_collapsed(review, true), "view.collapsedDirs renders src/ collapsed before a keypress")
    tree_view.collapsedDirs = nil
    panel_view.render(review, tree_view)
    assert(is_src_rendered_collapsed(review, false), "render without collapsedDirs expands src/ with children")

    vim.api.nvim_win_set_cursor(panel_window, { 13, 0 })
    local collapse_requests_before_file_h = #context.find_log_lines('"method":"setCollapsed"')
    run_panel_key(panel_window, "h")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 11, "h on child file jumps to parent src/ dir")
    assert(#context.find_log_lines('"method":"setCollapsed"') == collapse_requests_before_file_h, "h on file sends no setCollapsed")

    local stream_requests_before_collapse = #context.find_log_lines('"method":"stream"')
    local was_stream_opened = review.stream_opened
    review.stream_opened = false
    context.stage_collapsed({ "src" })
    run_panel_key(panel_window, "h")
    wait_src_collapsed(review, "h on expanded dir collapses it", true)
    assert(#context.find_log_lines('"method":"stream"') == stream_requests_before_collapse, "setCollapsed must not request stream")
    review.stream_opened = was_stream_opened
    assert(vim.api.nvim_buf_get_lines(review.panel.buf, 10, 11, false)[1] == "▸ src/ (0/2)", "collapsed src/ shows count")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 11, "cursor stays on collapsed dir")
    local collapse_requests = context.find_log_lines('"method":"setCollapsed"')
    local collapse_request = collapse_requests[#collapse_requests]
    assert(collapse_request:find('"path":"src"', 1, true) and collapse_request:find('"collapsed":true', 1, true), collapse_request)
end

local function assert_directory_o_and_enter_shortcuts(context)
    local review = context.review
    local panel_window = context.panel_window

    context.stage_collapsed({})
    run_panel_key(panel_window, "o")
    wait_src_collapsed(review, "o expands collapsed dir", false)
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 11, "cursor stays on expanded dir after o")
    local requests_before_noop_o = #context.find_log_lines('"method":"setCollapsed"')
    run_panel_key(panel_window, "o")
    assert(#context.find_log_lines('"method":"setCollapsed"') == requests_before_noop_o, "o on expanded dir is a no-op")
    assert(is_src_rendered_collapsed(review, false), "o on already-expanded dir stays expanded")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 11, "o on already-expanded dir does not move cursor")

    context.stage_collapsed({ "src" })
    run_panel_key(panel_window, "<CR>")
    wait_src_collapsed(review, "<CR> collapses expanded dir", true)
    context.stage_collapsed({})
    run_panel_key(panel_window, "<CR>")
    wait_src_collapsed(review, "<CR> expands collapsed dir", false)
end

local function assert_directory_step_shortcuts(context)
    local review = context.review
    local panel_window = context.panel_window
    local stream_window = context.stream_window

    context.stage_collapsed({ "src" })
    run_panel_key(panel_window, "h")
    wait_src_collapsed(review, "re-collapsed src/", true)
    context.stage_collapsed({})
    run_panel_key(panel_window, "l")
    wait_src_collapsed(review, "l expands collapsed dir", false)
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 11, "l expanding dir keeps cursor on dir")
    local requests_before_step_l = #context.find_log_lines('"method":"setCollapsed"')
    run_panel_key(panel_window, "l")
    assert(#context.find_log_lines('"method":"setCollapsed"') == requests_before_step_l, "l on expanded sends nothing")
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 12, "l on expanded dir steps into first child")
    local main_buffer_before_l = vim.api.nvim_win_get_buf(stream_window)
    run_panel_key(panel_window, "l")
    assert(vim.api.nvim_get_current_win() == panel_window, "l on file stays in panel window")
    assert(vim.api.nvim_win_get_buf(stream_window) == main_buffer_before_l, "l on file does not open it")
    run_panel_key(panel_window, "<Right>")
    assert(vim.api.nvim_get_current_win() == panel_window, "<Right> on file stays in panel window")
    assert(vim.api.nvim_win_get_buf(stream_window) == main_buffer_before_l, "<Right> on file does not open it")
    vim.api.nvim_win_set_cursor(panel_window, { 9, 0 })
    run_panel_key(panel_window, "l")
    assert(vim.api.nvim_get_current_win() == panel_window, "l on Diff summary row stays in panel window")
    vim.api.nvim_win_set_cursor(panel_window, { 10, 0 })
    run_panel_key(panel_window, "l")
    assert(vim.api.nvim_get_current_win() == panel_window, "l on Conversation row stays in panel window")
end

local function assert_cursor_preserved_across_renders(context)
    local review = context.review
    local panel_window = context.panel_window
    vim.api.nvim_set_current_win(panel_window)
    vim.api.nvim_win_set_cursor(panel_window, { 9, 0 })
    panel_view.render(review, context.tree_view)
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 9, "cursor stays on Diff summary across redraw")
    vim.api.nvim_win_set_cursor(panel_window, { 13, 0 })
    panel_view.render(review, context.tree_view)
    local preserved = vim.api.nvim_win_get_cursor(panel_window)
    assert(preserved[1] == 13 and preserved[2] == 0, "cursor stays on src/b.rs across redraw: " .. vim.inspect(preserved))
end

local function assert_directory_batch_mark_viewed(context)
    local all_src_viewed = vim.deepcopy(context.tree_view)
    all_src_viewed.files[2].viewed = "VIEWED"
    all_src_viewed.files[3].viewed = "VIEWED"
    all_src_viewed.viewedCount = 2
    vim.fn.writefile({ vim.json.encode(all_src_viewed) }, context.set_viewed_payload)

    context.press("<CR>", 12)
    assert(vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/src/a.rs"), "opened src/a.rs")
    local main_window_for_directory = vim.api.nvim_get_current_win()
    local before_directory_requests = #context.find_sent_requests('"paths":')
    context.press("v", 11)
    assert(vim.wait(3000, function() return #context.find_sent_requests('"paths":') == before_directory_requests + 1 end), "batched setViewed")
    local directory_request = context.find_sent_requests('"paths":')[before_directory_requests + 1]
    assert(
        directory_request:find('"src/a.rs"', 1, true) ~= nil and directory_request:find('"src/b.rs"', 1, true) ~= nil and directory_request:find('"viewed":true', 1, true) ~= nil,
        "batched dir request includes all descendants with viewed=true: " .. tostring(directory_request)
    )
    assert(vim.wait(3000, function()
        return vim.fn.resolve(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_window_for_directory))) == vim.fn.resolve(context.worktree .. "/README.md")
    end), "main window advances to next unviewed file README.md after src/ is marked viewed")
    assert(vim.api.nvim_get_current_win() == context.panel_window, "sidebar keeps cursor focus when advancing")
    return all_src_viewed, before_directory_requests
end

local function assert_collapsed_directory_batch_unmark(context, all_src_viewed, before_directory_requests)
    local review = context.review
    context.stage_collapsed({ "src" }, all_src_viewed)
    run_panel_key(context.panel_window, "h")
    wait_src_collapsed(review, "collapsed src/", true)
    vim.fn.writefile({ vim.json.encode(context.tree_view) }, context.set_viewed_payload)
    context.press("v", 11)
    assert(vim.wait(3000, function()
        return #context.find_sent_requests('"paths":') == before_directory_requests + 2 and review.view.viewedCount == 0
    end), "v on collapsed src/ dir sends batched unmark request")
    local unmark_request = context.find_sent_requests('"paths":')[before_directory_requests + 2]
    assert(
        unmark_request:find('"src/a.rs"', 1, true) ~= nil and unmark_request:find('"src/b.rs"', 1, true) ~= nil and unmark_request:find('"viewed":false', 1, true) ~= nil,
        "collapsed dir unmark includes all descendants with viewed=false: " .. tostring(unmark_request)
    )
end

local function assert_live_stream_repaint_on_directory_viewed(context, all_src_viewed)
    local review = context.review
    session.toggle_view()
    session.stream_current()
    assert(vim.wait(3000, function()
        return stream_view.is_visible(review)
    end), "full diff stream is visible beside the panel")
    local live_stream_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    local folded_directory_stream = {
        mode = "unified",
        rows = {
            { kind = "file", path = "src/a.rs", additions = 3, deletions = 0, viewed = "VIEWED", folded = true },
            { kind = "hunk", path = "src/a.rs", header = "@@ -0,0 +1,1 @@", target = 1 },
            { kind = "line", path = "src/a.rs", right = { line = 1, text = "fn a() {}", change = "added", words = {} }, target = 1 },
        },
    }
    local expanded_directory_stream = {
        mode = "unified",
        rows = {
            { kind = "file", path = "src/a.rs", additions = 3, deletions = 0, viewed = "UNVIEWED", folded = false },
            { kind = "hunk", path = "src/a.rs", header = "@@ -0,0 +1,1 @@", target = 1 },
            { kind = "line", path = "src/a.rs", right = { line = 1, text = "fn a() {}", change = "added", words = {} }, target = 1 },
        },
    }
    vim.fn.writefile({ vim.json.encode(all_src_viewed) }, context.set_viewed_payload)
    vim.fn.writefile({ vim.json.encode(folded_directory_stream) }, context.stream_payload)
    context.press("v", 11)
    assert(vim.wait(3000, function()
        return vim.api.nvim_win_call(live_stream_window, function() return vim.fn.foldclosed(1) == 1 end)
    end), "visible full diff view repaints to collapse newly viewed directory files")
    vim.fn.writefile({ vim.json.encode(context.tree_view) }, context.set_viewed_payload)
    vim.fn.writefile({ vim.json.encode(expanded_directory_stream) }, context.stream_payload)
    context.press("v", 11)
    assert(vim.wait(3000, function()
        return vim.api.nvim_win_call(live_stream_window, function() return vim.fn.foldclosed(1) == -1 end)
    end), "visible full diff view repaints to expand newly unviewed directory files")
    return live_stream_window
end

local function assert_mouse_directory_toggle(context, left_mouse_map)
    local review = context.review
    local panel_window = context.panel_window
    local collapsed_for_mouse = vim.deepcopy(context.tree_view)
    collapsed_for_mouse.collapsedDirs = { "src" }
    session.show(review, collapsed_for_mouse)
    assert(is_src_rendered_collapsed(review, true), "src/ starts collapsed for the click test")
    vim.fn.getmousepos = function() return { winid = panel_window, line = 11, column = 3 } end
    context.stage_collapsed({})
    left_mouse_map.callback()
    wait_src_collapsed(review, "single-click on collapsed dir expands it", false)
    context.stage_collapsed({ "src" })
    left_mouse_map.callback()
    wait_src_collapsed(review, "single-click on expanded dir collapses it", true)
    context.stage_collapsed({})
    left_mouse_map.callback()
    wait_src_collapsed(review, "single-click re-expands src/ so src/a.rs is visible", false)
end

local function assert_mouse_file_and_summary_clicks(context, left_mouse_map)
    local review = context.review
    local panel_window = context.panel_window
    vim.fn.getmousepos = function() return { winid = panel_window, line = 12, column = 5 } end
    left_mouse_map.callback()
    assert(
        vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/src/a.rs"),
        "single-click opens src/a.rs"
    )

    vim.api.nvim_set_current_win(panel_window)
    local summary_line = review.panel.summary_line
    assert(summary_line ~= nil, "summary_line is set")
    vim.fn.getmousepos = function() return { winid = panel_window, line = summary_line, column = 4 } end
    left_mouse_map.callback()
    assert(vim.wait(3000, function()
        local current_window = vim.api.nvim_get_current_win()
        return current_window ~= panel_window
            and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(current_window)) == "ava-review://conversation/7"
            and vim.api.nvim_win_get_cursor(current_window)[1] == 1
    end), "single-click on Diff summary opens unified view at line 1")
end

local function assert_mouse_conversation_header_and_passthrough(
    context,
    left_mouse_map,
    live_stream_window,
    passthrough_calls
)
    local review = context.review
    local panel_window = context.panel_window
    require("ava-review.views.conversation").close(review)
    vim.api.nvim_set_current_win(panel_window)
    local conversation_line = review.panel.conversation_line
    assert(conversation_line ~= nil, "conversation_line is set")
    vim.fn.getmousepos = function() return { winid = panel_window, line = conversation_line, column = 4 } end
    left_mouse_map.callback()
    assert(vim.wait(3000, function()
        local current_window = vim.api.nvim_get_current_win()
        local current_buffer = vim.api.nvim_win_get_buf(current_window)
        if current_window == panel_window or vim.api.nvim_buf_get_name(current_buffer) ~= "ava-review://conversation/7" then
            return false
        end
        local lines = vim.api.nvim_buf_get_lines(current_buffer, 0, -1, false)
        local heading_line = context.helpers.find_line_number(lines, "Conversation (")
        return table.concat(lines, "\n"):find("Overall looks clean!", 1, true) ~= nil
            and heading_line ~= nil
            and heading_line > 1
            and vim.api.nvim_win_get_cursor(current_window)[1] == heading_line
    end), "single-click on Conversation focuses ava-review://conversation/7 at the Conversation heading")

    vim.api.nvim_set_current_win(panel_window)
    vim.api.nvim_win_set_cursor(panel_window, { 12, 0 })
    vim.fn.getmousepos = function() return { winid = panel_window, line = 1, column = 2 } end
    left_mouse_map.callback()
    assert(vim.api.nvim_win_get_cursor(panel_window)[1] == 12, "click on non-selectable header preserves selection")

    vim.fn.getmousepos = function() return { winid = live_stream_window, line = 2, column = 1 } end
    left_mouse_map.callback()
    assert(#passthrough_calls == 1 and passthrough_calls[1] == "<LeftMouse>", "outside click passes through <LeftMouse>")
end

local function assert_mouse_interactions(context, live_stream_window)
    local mouse_module = require("ava-review.mouse")
    local original_getmousepos = vim.fn.getmousepos
    local original_passthrough = mouse_module.passthrough
    local passthrough_calls = {}
    mouse_module.passthrough = function(key)
        passthrough_calls[#passthrough_calls + 1] = key or "<LeftMouse>"
    end
    local is_mouse_ok, mouse_error = pcall(function()
        vim.api.nvim_set_current_win(context.panel_window)
        local left_mouse_map = vim.fn.maparg("<LeftMouse>", "n", false, true)
        assert(type(left_mouse_map) == "table" and type(left_mouse_map.callback) == "function", "<LeftMouse> mapped")
        assert_mouse_directory_toggle(context, left_mouse_map)
        assert_mouse_file_and_summary_clicks(context, left_mouse_map)
        assert_mouse_conversation_header_and_passthrough(context, left_mouse_map, live_stream_window, passthrough_calls)
    end)
    vim.fn.getmousepos = original_getmousepos
    mouse_module.passthrough = original_passthrough
    assert(is_mouse_ok, tostring(mouse_error))
end

return function(context)
    local tree_view = create_tree_view(context.review)
    vim.fn.mkdir(context.worktree .. "/src", "p")
    vim.fn.writefile({ "fn a() {}" }, context.worktree .. "/src/a.rs")
    vim.fn.writefile({ "fn b() {}" }, context.worktree .. "/src/b.rs")
    context.review.view = tree_view
    context.tree_view = tree_view
    context.stage_collapsed = function(paths, base)
        local next_view = vim.deepcopy(base or tree_view)
        next_view.collapsedDirs = paths
        vim.fn.writefile({ vim.json.encode(next_view) }, context.collapsed_payload)
    end
    panel_view.render(context.review, tree_view)

    assert_vertical_navigation_and_cursor_clamping(context)
    assert_directory_collapse_shortcuts(context)
    assert_directory_o_and_enter_shortcuts(context)
    assert_directory_step_shortcuts(context)
    assert_cursor_preserved_across_renders(context)
    local all_src_viewed, before_directory_requests = assert_directory_batch_mark_viewed(context)
    assert_collapsed_directory_batch_unmark(context, all_src_viewed, before_directory_requests)
    local live_stream_window = assert_live_stream_repaint_on_directory_viewed(context, all_src_viewed)
    assert_mouse_interactions(context, live_stream_window)
end

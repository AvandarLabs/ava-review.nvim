local ava_review = require("ava-review")
local session = require("ava-review.session")
local stream_view = require("ava-review.views.stream")

local function main_lines(review)
    local stream_buffer = review.stream and review.stream.buffers.main
    return (stream_buffer and vim.api.nvim_buf_is_valid(stream_buffer))
            and vim.api.nvim_buf_get_lines(stream_buffer, 0, -1, false)
        or {}
end

local function find_stream_buffers(number)
    return vim.tbl_filter(function(buffer)
        return vim.api.nvim_buf_get_name(buffer):find(("ava-review://stream/%d"):format(number), 1, true) ~= nil
    end, vim.api.nvim_list_bufs())
end

local function wait_for_mode(target, mode)
    assert(vim.wait(3000, function()
        local state = target.stream
        local has_left = state and state.left_win ~= nil and vim.api.nvim_win_is_valid(state.left_win)
        local columns = state and state.layout and #state.layout.columns
        if mode == "split" then
            return has_left and columns == 2
        end
        return not has_left and columns == 1
    end), "the stream turns " .. mode)
end

local function test_initial_stream_open_hunk_jump_and_target_open(context, review)
    assert(vim.wait(3000, function() return #main_lines(review) == 5 end), "stream opens: " .. vim.inspect(main_lines(review)))
    assert(vim.deep_equal(main_lines(review), {
        "▾   README.md  +2 -1",
        "@@ -1,2 +1,2 @@",
        "    1     1   hello",
        "    2       - old",
        "          2 + new",
    }), vim.inspect(main_lines(review)))
    local stream_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    assert(stream_window and stream_window ~= review.panel.win, "shows in the main window, beside the panel")

    vim.api.nvim_set_current_win(stream_window)
    vim.api.nvim_win_set_cursor(stream_window, { 1, 0 })
    stream_view.jump(review, "hunks", 1)
    assert(vim.api.nvim_win_get_cursor(stream_window)[1] == 2, "]h")
    vim.api.nvim_win_set_cursor(stream_window, { 5, 0 })
    stream_view.open_target(review)
    assert(vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/README.md"), "<CR> opens file")
    assert(vim.api.nvim_win_get_cursor(0)[1] == 2, "at its line")
end

local function test_split_toggle_viewed_and_cleanup(context, review)
    session.stream_current()
    assert(vim.wait(3000, function() return vim.api.nvim_get_current_buf() == review.stream.buffers.main end), ":AvaReview stream focuses")
    session.toggle_view()
    assert(vim.wait(3000, function() return review.stream.left_win ~= nil and vim.api.nvim_win_is_valid(review.stream.left_win) end), "left opens")
    local left_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(review.stream.left_win), 0, -1, false)
    assert(vim.deep_equal(left_lines, { "▾   README.md  +2 -1", "@@ -1,2 +1,2 @@", "    1   hello", "    2 - old" }), vim.inspect(left_lines))
    assert(vim.deep_equal(main_lines(review), { "▾   README.md  +2 -1", "@@ -1,2 +1,2 @@", "    1   hello", "    2 + new" }), vim.inspect(main_lines(review)))
    assert(vim.wo[review.stream.left_win].scrollbind, "the halves scroll together")

    vim.api.nvim_set_current_win(vim.fn.win_findbuf(review.stream.buffers.main)[1])
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    stream_view.toggle_viewed(review)
    assert(vim.wait(3000, function() return review.view.viewedCount == 1 end), "viewedChanged reaches view")
    local sent = table.concat(vim.fn.readfile(context.log), "\n")
    assert(sent:find('"method":"setViewed"', 1, true) and sent:find('"viewed":true', 1, true), sent)
    assert(sent:find('"path":"README.md"', 1, true), sent)

    for _, mode in ipairs({ "unified", "split", "unified" }) do
        session.toggle_view()
        wait_for_mode(review, mode)
        require("ava-review.notify").clear()
        local expected = mode == "split" and 2 or 1
        assert(#find_stream_buffers(7) == expected, mode .. ": " .. vim.inspect(find_stream_buffers(7)))
        assert(#vim.api.nvim_tabpage_list_wins(review.tab) == expected + 1, mode .. ": panel and halves only")
    end
    local leave_autocmds = vim.api.nvim_get_autocmds({ event = "BufWinLeave", buffer = review.stream.buffers.main })
    assert(#leave_autocmds == 1, "one BufWinLeave: " .. #leave_autocmds)
end

local function test_viewed_file_folding_and_hunk_skip(context, review, folded_stream)
    vim.fn.writefile({ "1", "2", "3", "4", "5", "6" }, context.worktree .. "/b.md")
    local stream_window = context.draw_and_focus(review, folded_stream)
    assert(vim.fn.foldclosed(4) == 4 and vim.fn.foldclosedend(4) == 8, "b.md folds from header through body")
    local row_four = context.helpers.read_screen_row(stream_window, 4)
    local row_five = context.helpers.read_screen_row(stream_window, 5)
    assert(vim.startswith(row_four, "▸ ✓ b.md  +1 -0"), "collapsed file shows header only: " .. row_four)
    assert(vim.startswith(row_five, "▾   c.md  +1 -0"), "no extra +-- fold banner below collapsed file: " .. row_five)

    vim.api.nvim_win_set_cursor(stream_window, { 2, 0 })
    stream_view.jump(review, "hunks", 1)
    assert(vim.api.nvim_win_get_cursor(stream_window)[1] == 10, "]h skips folded hunks: " .. vim.api.nvim_win_get_cursor(stream_window)[1])
    stream_view.jump(review, "hunks", -1)
    assert(vim.api.nvim_win_get_cursor(stream_window)[1] == 2, "[h skips them too")

    vim.api.nvim_win_set_cursor(stream_window, { 4, 0 })
    vim.cmd("normal! zo")
    assert(vim.fn.foldclosed(4) == -1, "zo opens the collapsed file in place")
    vim.cmd("normal! zc")
    assert(vim.fn.foldclosed(4) == 4, "zc collapses the file again")
    vim.api.nvim_win_set_cursor(stream_window, { 7, 0 })
    stream_view.open_target(review)
    assert(vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/b.md"), "<CR> opens b.md")
    assert(vim.api.nvim_win_get_cursor(0)[1] == 1, "at its top, not the hidden hunk's line")
end

local function test_unsafe_path_refusal(context, review)
    local errors = {}
    local report_error = ava_review.error
    ava_review.error = function(message) errors[#errors + 1] = message end
    local outside = vim.fn.tempname()
    vim.fn.writefile({ "secret" }, outside)
    vim.uv.fs_symlink(outside, context.worktree .. "/notes.md")
    local stream_window = context.draw_and_focus(review, {
        mode = "unified",
        rows = {
            context.create_file_row("notes.md", false), context.create_added_row("notes.md", 1, "x"),
            context.create_file_row("../escape.txt", false), context.create_added_row("../escape.txt", 1, "y"),
        },
    })
    for _, line in ipairs({ 1, 2, 3, 4 }) do
        errors = {}
        vim.api.nvim_win_set_cursor(stream_window, { line, 0 })
        local is_opened, open_error = pcall(stream_view.open_target, review)
        assert(is_opened, "line " .. line .. " threw: " .. tostring(open_error))
        assert(vim.api.nvim_get_current_buf() == review.stream.buffers.main, "line " .. line .. " opened a file")
        assert(#errors == 1 and errors[1]:find("not a plain file path inside the worktree", 1, true), vim.inspect(errors))
    end
    ava_review.error = report_error
    return report_error
end

local function test_control_character_sanitization(context, review)
    local is_drawn, draw_error = pcall(stream_view.draw, review, {
        mode = "unified",
        rows = {
            context.create_file_row("evil\27.md", false),
            context.create_hunk_row("evil\27.md", 1),
            context.create_added_row("evil\27.md", 1, "\27[2J\r\0x"),
        },
    }, {})
    assert(is_drawn, "drawing hostile text threw: " .. tostring(draw_error))
    local stream_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    for row = 1, 3 do
        assert(not context.helpers.read_screen_row(stream_window, row):find("[%z\1-\31\127]"), ("row %d holds control char"):format(row))
    end
    assert(vim.startswith(context.helpers.read_screen_row(stream_window, 1), "▾   evil^[.md"), context.helpers.read_screen_row(stream_window, 1))
    assert(vim.startswith(context.helpers.read_screen_row(stream_window, 3), "          1 + ^[[2J^M^@x"), context.helpers.read_screen_row(stream_window, 3))

    stream_window = context.draw_and_focus(review, {
        mode = "unified",
        rows = { context.create_file_row("evil\27.md", true), context.create_hunk_row("evil\27.md", 1), context.create_added_row("evil\27.md", 1, "x") },
    })
    local folded_row = context.helpers.read_screen_row(stream_window, 1)
    assert(not folded_row:find("[%z\1-\31\127]"), "folded header has no raw control character")
    assert(vim.startswith(folded_row, "▸ ✓ evil^[.md"), "folded header sanitized: " .. folded_row)
end

local function test_buffer_wipe_recovery_and_file_jumps(context, review, folded_stream)
    vim.api.nvim_buf_delete(review.stream.buffers.main, { force = true })
    local is_refreshed, refresh_error = pcall(stream_view.refresh, review, true)
    assert(is_refreshed, "refresh threw: " .. tostring(refresh_error))
    session.stream_current()
    assert(vim.wait(3000, function()
        return #main_lines(review) == 5 and vim.api.nvim_get_current_buf() == review.stream.buffers.main
    end), "the stream comes back: " .. vim.inspect(main_lines(review)))

    context.draw_and_focus(review, folded_stream)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local visited = {}
    for _, step in ipairs({ 1, 1, 1, -1 }) do
        stream_view.jump(review, "files", step)
        visited[#visited + 1] = vim.api.nvim_win_get_cursor(0)[1]
    end
    assert(vim.deep_equal(visited, { 4, 9, 9, 4 }), "]f ]f ]f [f: " .. vim.inspect(visited))
end

local function test_double_click_handling(context, review, folded_stream)
    local stream_window = context.draw_and_focus(review, folded_stream)
    local mouse_module = require("ava-review.mouse")
    local original_getmousepos = vim.fn.getmousepos
    local original_passthrough = mouse_module.passthrough
    local passthrough_keys = {}
    mouse_module.passthrough = function(key) passthrough_keys[#passthrough_keys + 1] = key end
    local is_double_click_ok, double_click_error = pcall(function()
        local double_click_map = vim.fn.maparg("<2-LeftMouse>", "n", false, true)
        assert(type(double_click_map) == "table" and type(double_click_map.callback) == "function", "<2-LeftMouse> mapped")

        assert(vim.fn.foldclosed(4) == 4, "line 4 starts folded")
        vim.fn.getmousepos = function() return { winid = stream_window, line = 4, column = 3 } end
        double_click_map.callback()
        assert(vim.fn.foldclosed(4) == -1, "<2-LeftMouse> on closed fold opens it in place")
        assert(vim.api.nvim_get_current_buf() == review.stream.buffers.main, "<2-LeftMouse> stays in stream")

        vim.fn.getmousepos = function() return { winid = review.panel.win, line = 1, column = 1 } end
        double_click_map.callback()
        assert(#passthrough_keys == 1 and passthrough_keys[1] == "<2-LeftMouse>", "outside <2-LeftMouse> passes through")

        vim.fn.writefile({ "line1", "line2" }, context.worktree .. "/a.md")
        stream_window = context.draw_and_focus(review, {
            mode = "unified",
            rows = { context.create_file_row("a.md", false), context.create_hunk_row("a.md", 1), context.create_added_row("a.md", 2, "line2") },
        })
        vim.fn.getmousepos = function() return { winid = stream_window, line = 3, column = 5 } end
        double_click_map.callback()
        assert(vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/a.md"), "opens a.md")
        assert(vim.api.nvim_win_get_cursor(0)[1] == 2, "<2-LeftMouse> jumps to line 2 in a.md")
    end)
    vim.fn.getmousepos = original_getmousepos
    mouse_module.passthrough = original_passthrough
    assert(is_double_click_ok, tostring(double_click_error))
    context.draw_and_focus(review, folded_stream)
end

return function(context)
    session.start({ worktree = context.worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    local folded_stream = {
        mode = "unified",
        rows = {
            context.create_file_row("a.md", false), context.create_hunk_row("a.md", 1), context.create_added_row("a.md", 1, "a"),
            context.create_file_row("b.md", true), context.create_hunk_row("b.md", 1), context.create_added_row("b.md", 1, "b1"),
            context.create_hunk_row("b.md", 5), context.create_added_row("b.md", 5, "b5"),
            context.create_file_row("c.md", false), context.create_hunk_row("c.md", 1), context.create_added_row("c.md", 1, "c"),
        },
    }

    test_initial_stream_open_hunk_jump_and_target_open(context, review)
    test_split_toggle_viewed_and_cleanup(context, review)
    test_viewed_file_folding_and_hunk_skip(context, review, folded_stream)
    local report_error = test_unsafe_path_refusal(context, review)
    test_control_character_sanitization(context, review)
    test_buffer_wipe_recovery_and_file_jumps(context, review, folded_stream)
    test_double_click_handling(context, review, folded_stream)

    context.review = review
    context.folded_stream = folded_stream
    context.find_stream_buffers = find_stream_buffers
    context.wait_for_mode = wait_for_mode
    context.report_error = report_error
end

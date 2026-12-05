local session = require("ava-review.session")
local stream_view = require("ava-review.views.stream")

local stream_namespace = vim.api.nvim_create_namespace("ava-review-stream")

local function get_eol_marks(buffer)
    local marks = vim.api.nvim_buf_get_extmarks(buffer, stream_namespace, 0, -1, { details = true })
    return vim.tbl_filter(function(mark)
        return mark[4] and mark[4].virt_text_pos == "eol"
    end, marks)
end

local function create_thread_fixtures()
    local file_thread = {
        threadId = "T_FILE", anchor = { file = "a.md", kind = "file", side = "RIGHT" },
        displayLine = 0, kind = "draft", state = "open", firstAuthor = "bob", snippet = "file comment",
        messages = { { id = "M1", author = "bob", body = "file comment", sync = "draft" } },
    }
    local folded_thread = {
        threadId = "T_FOLDED", anchor = { file = "b.md", kind = "line", side = "RIGHT", start = 1, ["end"] = 1 },
        displayLine = 1, kind = "published", state = "open", firstAuthor = "eve", snippet = "hidden in fold",
        messages = { { id = "M2", author = "eve", body = "hidden in fold", sync = "published" } },
    }
    local c_thread = {
        threadId = "T_C", anchor = { file = "c.md", kind = "line", side = "RIGHT", start = 1, ["end"] = 1 },
        displayLine = 1, kind = "published", state = "open", firstAuthor = "alice", snippet = "visible thread",
        messages = { { id = "M3", author = "alice", body = "visible thread", sync = "published" } },
    }
    local left_split_thread = {
        threadId = "T_SPLIT_LEFT", anchor = { file = "a.md", kind = "line", side = "LEFT", start = 2, ["end"] = 2 },
        displayLine = 2, kind = "published", state = "open", firstAuthor = "carol", snippet = "left side comment",
        messages = { { id = "M4", author = "carol", body = "left side comment", sync = "published" } },
    }
    return { file = file_thread, folded = folded_thread, c = c_thread, left_split = left_split_thread }
end

local function test_unified_thread_marks_navigation_and_cursor_lookup(context, threaded_session, fixtures)
    local main_buffer = threaded_session.stream.buffers.main
    for _, lhs in ipairs({ "]t", "[t", "gc", "gC", "gf", "gt" }) do
        assert(context.helpers.has_buffer_map(main_buffer, "n", lhs), "expected buffer key " .. lhs .. " on stream buffer")
    end
    local unified_threaded_stream = {
        mode = "unified",
        rows = {
            context.create_file_row("a.md", false),
            { kind = "thread", path = "a.md", thread = fixtures.file, target = 1 },
            context.create_hunk_row("a.md", 1),
            { kind = "line", path = "a.md", left = { line = 1, text = "keep", change = "context", words = {} }, right = { line = 1, text = "keep", change = "context", words = {} }, target = 1 },
            { kind = "line", path = "a.md", left = { line = 2, text = "old", change = "removed", words = {} }, target = 2 },
            { kind = "line", path = "a.md", right = { line = 2, text = "new", change = "added", words = {} }, target = 2 },
            context.create_file_row("b.md", true),
            context.create_hunk_row("b.md", 1),
            { kind = "line", path = "b.md", right = { line = 1, text = "b1", change = "added", words = {} }, target = 1, threads = { fixtures.folded } },
            context.create_file_row("c.md", false),
            context.create_hunk_row("c.md", 1),
            { kind = "line", path = "c.md", right = { line = 1, text = "c1", change = "added", words = {} }, target = 1, threads = { fixtures.c } },
        },
    }
    local threaded_window = context.draw_and_focus(threaded_session, unified_threaded_stream)
    assert(#get_eol_marks(main_buffer) == 2, "compact stream draws EOL extmarks on threaded lines")

    vim.api.nvim_win_set_cursor(threaded_window, { 1, 0 })
    stream_view.jump(threaded_session, "threads", 1)
    assert(vim.api.nvim_win_get_cursor(threaded_window)[1] == 2, "]t lands on file thread row 2")
    stream_view.jump(threaded_session, "threads", 1)
    assert(vim.api.nvim_win_get_cursor(threaded_window)[1] == 12, "]t skips folded b.md thread and lands on line 12")
    stream_view.jump(threaded_session, "threads", -1)
    assert(vim.api.nvim_win_get_cursor(threaded_window)[1] == 2, "[t skips folded b.md thread back to line 2")

    vim.api.nvim_win_set_cursor(threaded_window, { 2, 0 })
    local at_thread_row = stream_view.threads_at_cursor(threaded_session)
    assert(#at_thread_row == 1 and at_thread_row[1].threadId == "T_FILE", vim.inspect(at_thread_row))
    vim.api.nvim_win_set_cursor(threaded_window, { 12, 0 })
    local at_line_row = stream_view.threads_at_cursor(threaded_session)
    assert(#at_line_row == 1 and at_line_row[1].threadId == "T_C", vim.inspect(at_line_row))
    vim.api.nvim_win_set_cursor(threaded_window, { 4, 0 })
    assert(#stream_view.threads_at_cursor(threaded_session) == 0, "no threads on line 4")
    return threaded_window
end

local function test_unified_anchor_at_range_edge_cases(context, threaded_session, threaded_window)
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, threaded_window, 2, 2), { file = "a.md", kind = "file", side = "RIGHT" }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, threaded_window, 4, 4), { file = "a.md", kind = "line", side = "RIGHT", start = 1, ["end"] = 1 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, threaded_window, 5, 5), { file = "a.md", kind = "line", side = "LEFT", start = 2, ["end"] = 2 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, threaded_window, 4, 5), { file = "a.md", kind = "range", side = "LEFT", start = 1, ["end"] = 2 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, threaded_window, 5, 4), { file = "a.md", kind = "range", side = "LEFT", start = 1, ["end"] = 2 }))
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 4, 6) == nil, "mixed context+removed+added rejected")
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 5, 6) == nil, "mixed removed+added rejected")
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 1, 2) == nil, "header+thread rejected")
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 3, 4) == nil, "hunk crossing rejected")
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 2, 4) == nil, "thread+hunk crossing rejected")
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 6, 12) == nil, "cross-file range rejected")

    stream_view.draw(threaded_session, {
        mode = "unified",
        rows = {
            context.create_file_row("a.md", false),
            context.create_hunk_row("a.md", 1),
            context.create_added_row("a.md", 1, "one"),
            context.create_added_row("a.md", 2, "two"),
            { kind = "note", path = "a.md", text = "summary note" },
            context.create_added_row("b.md", 1, "other file"),
        },
    }, {})
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, threaded_window, 3, 4), { file = "a.md", kind = "range", side = "RIGHT", start = 1, ["end"] = 2 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, threaded_window, 4, 3), { file = "a.md", kind = "range", side = "RIGHT", start = 1, ["end"] = 2 }))
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 5, 5) == nil, "note row has no anchor")
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 4, 5) == nil, "note crossing rejected")
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 4, 6) == nil, "cross-file range rejected")

    stream_view.draw(threaded_session, {
        mode = "unified",
        rows = { context.create_added_row("a.md", 1, "a1"), context.create_added_row("b.md", 1, "b1") },
    }, {})
    assert(stream_view.anchor_at_range(threaded_session, threaded_window, 1, 2) == nil, "adjacent cross-file rows rejected")
end

local function test_split_thread_routing_and_anchors(context, threaded_session, fixtures)
    local split_threaded_stream = {
        mode = "split",
        rows = {
            context.create_file_row("a.md", false),
            context.create_hunk_row("a.md", 1),
            { kind = "line", path = "a.md", left = { line = 1, text = "keep", change = "context", words = {} }, right = { line = 1, text = "keep", change = "context", words = {} }, target = 1 },
            { kind = "line", path = "a.md", left = { line = 2, text = "old", change = "removed", words = {} }, right = { line = 2, text = "new", change = "added", words = {} }, target = 2, threads = { fixtures.left_split, fixtures.c } },
            { kind = "line", path = "a.md", right = { line = 3, text = "extra", change = "added", words = {} }, target = 3 },
        },
    }
    stream_view.draw(threaded_session, split_threaded_stream, {})
    local split_left_window = threaded_session.stream.left_win
    local split_main_window = vim.fn.win_findbuf(threaded_session.stream.buffers.main)[1]
    assert(split_left_window and vim.api.nvim_win_is_valid(split_left_window), "split left_win opened")
    for _, lhs in ipairs({ "]t", "[t", "gc", "gC", "gf", "gt" }) do
        assert(context.helpers.has_buffer_map(threaded_session.stream.buffers.left, "n", lhs), "expected " .. lhs .. " on split left")
    end
    assert(#get_eol_marks(threaded_session.stream.buffers.left) == 1, "split left buffer gets LEFT eol mark")
    assert(#get_eol_marks(threaded_session.stream.buffers.main) == 1, "split main buffer gets RIGHT eol mark")

    local left_window_threads = stream_view.threads_at_cursor(threaded_session, 4, split_left_window)
    assert(#left_window_threads == 1 and left_window_threads[1].threadId == "T_SPLIT_LEFT", vim.inspect(left_window_threads))
    local main_window_threads = stream_view.threads_at_cursor(threaded_session, 4, split_main_window)
    assert(#main_window_threads == 1 and main_window_threads[1].threadId == "T_C", vim.inspect(main_window_threads))
    vim.api.nvim_set_current_win(split_left_window)
    vim.api.nvim_win_set_cursor(split_left_window, { 4, 0 })
    assert(stream_view.threads_at_cursor(threaded_session)[1].threadId == "T_SPLIT_LEFT", "cursor lookup on left")
    vim.api.nvim_set_current_win(split_main_window)
    vim.api.nvim_win_set_cursor(split_main_window, { 4, 0 })
    assert(stream_view.threads_at_cursor(threaded_session)[1].threadId == "T_C", "cursor lookup on main")

    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, split_left_window, 3, 3), { file = "a.md", kind = "line", side = "LEFT", start = 1, ["end"] = 1 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, split_left_window, 3, 4), { file = "a.md", kind = "range", side = "LEFT", start = 1, ["end"] = 2 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, split_left_window, 4, 3), { file = "a.md", kind = "range", side = "LEFT", start = 1, ["end"] = 2 }))
    assert(stream_view.anchor_at_range(threaded_session, split_left_window, 5, 5) == nil, "left filler has no anchor")
    assert(stream_view.anchor_at_range(threaded_session, split_left_window, 4, 5) == nil, "left range crossing filler rejected")
    assert(stream_view.anchor_at_range(threaded_session, split_left_window, 3, 5) == nil, "left range ending on filler rejected")
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, split_main_window, 3, 3), { file = "a.md", kind = "line", side = "RIGHT", start = 1, ["end"] = 1 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, split_main_window, 4, 5), { file = "a.md", kind = "range", side = "RIGHT", start = 2, ["end"] = 3 }))
    assert(vim.deep_equal(stream_view.anchor_at_range(threaded_session, split_main_window, 5, 4), { file = "a.md", kind = "range", side = "RIGHT", start = 2, ["end"] = 3 }))
    return split_threaded_stream, split_left_window, split_main_window
end

local function test_expanded_split_and_file_threads(context, threaded_session, fixtures, split_threaded_stream, split_left_window, split_main_window)
    vim.api.nvim_set_current_win(split_main_window)
    vim.api.nvim_win_set_cursor(split_main_window, { 1, 0 })
    session.jump_thread_current(1)
    assert(vim.api.nvim_win_get_cursor(split_main_window)[1] == 4, "session.jump_thread_current jumps to thread in stream")

    threaded_session.threads_expanded = true
    stream_view.draw(threaded_session, split_threaded_stream, {})
    assert(#get_eol_marks(threaded_session.stream.buffers.main) == 0, "expanded stream clears EOL extmarks")
    local split_left_lines = vim.api.nvim_buf_get_lines(threaded_session.stream.buffers.left, 0, -1, false)
    local split_main_lines = vim.api.nvim_buf_get_lines(threaded_session.stream.buffers.main, 0, -1, false)
    assert(#split_left_lines == #split_main_lines, "expanded split buffers have identical line counts")
    assert(split_main_lines[5]:find("  │ @alice", 1, true), vim.inspect(split_main_lines))

    threaded_session.threads_expanded = false
    stream_view.draw(threaded_session, {
        mode = "split",
        rows = {
            context.create_file_row("a.md", false),
            { kind = "thread", path = "a.md", thread = fixtures.file, target = 1 },
            context.create_hunk_row("a.md", 1),
            { kind = "line", path = "a.md", left = { line = 1, text = "old", change = "removed", words = {} }, target = 1 },
        },
    }, {})
    assert(stream_view.threads_at_cursor(threaded_session, 2, split_left_window)[1].threadId == "T_FILE", "file thread on left")
    assert(stream_view.threads_at_cursor(threaded_session, 2, split_main_window)[1].threadId == "T_FILE", "file thread on main")
    assert(stream_view.anchor_at_range(threaded_session, split_main_window, 4, 4) == nil, "right filler has no RIGHT anchor")
end

return function(context)
    session.start({ worktree = context.worktree, repo = "octo/widgets", number = 10 })
    local threaded_session = session.current()
    assert(vim.wait(3000, function()
        return threaded_session.stream ~= nil and threaded_session.stream.layout ~= nil
    end), "threaded stream opens")

    local fixtures = create_thread_fixtures()
    local threaded_window = test_unified_thread_marks_navigation_and_cursor_lookup(context, threaded_session, fixtures)
    test_unified_anchor_at_range_edge_cases(context, threaded_session, threaded_window)
    local split_stream, split_left_window, split_main_window = test_split_thread_routing_and_anchors(context, threaded_session, fixtures)
    test_expanded_split_and_file_threads(context, threaded_session, fixtures, split_stream, split_left_window, split_main_window)
    session.close_current()
end

-- Compose specs: session.comment_current anchor resolution across diff, split, and stream buffers.
local function comment_and_submit(context, options)
    local helpers, log = context.helpers, context.log
    local comments_before = #helpers.read_requests(log, "comment")
    context.session.comment_current(options)
    local active_window = context.find_compose_window()
    assert(active_window ~= nil and vim.api.nvim_win_is_valid(active_window), "comment_current opened compose window")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(active_window), 0, -1, false, { "Anchor check" })
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "comment") == comments_before + 1
    end), "submitted comment RPC from comment_current")
    return helpers.read_requests(log, "comment")[comments_before + 1].params.anchor
end

local function test_unrelated_scratch_buffer_errors(context)
    local editor_window = context.main_window.find(context.review)
    vim.api.nvim_set_current_win(editor_window)
    local unrelated_buffer = vim.api.nvim_create_buf(false, true)
    local unrelated_window = vim.api.nvim_open_win(unrelated_buffer, true, { relative = "editor", row = 1, col = 1, width = 40, height = 5 })
    context.captured.errors = {}
    context.session.comment_current()
    assert(#context.captured.errors == 1, "unrelated buffer notifies error")
    vim.api.nvim_win_close(unrelated_window, true)
    vim.api.nvim_buf_delete(unrelated_buffer, { force = true })
    assert(context.find_compose_window() == nil, "unrelated buffer opens no compose window")
    return editor_window
end

local function test_diff_and_split_anchor_comments(context, editor_window)
    local session, helpers, log, review = context.session, context.helpers, context.log, context.review
    local find_compose_window = context.find_compose_window

    context.main_window.edit(review, editor_window, "README.md", 1)
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "fileDiff") >= 1
    end), "diff requested for README.md")

    vim.api.nvim_set_current_win(editor_window)
    vim.api.nvim_win_set_cursor(editor_window, { 2, 0 })
    assert(vim.deep_equal(comment_and_submit(context), { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 }))

    session.comment_current({ suggest = true })
    assert(vim.wait(3000, function()
        return find_compose_window() ~= nil
    end), "comment_current({ suggest = true }) opens compose with suggestion fence")
    local suggest_from_command_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(find_compose_window()), 0, -1, false)
    assert(suggest_from_command_lines[1] == "```suggestion", vim.inspect(suggest_from_command_lines))
    context.compose.close(review)

    assert(vim.deep_equal(comment_and_submit(context, { line1 = 1, line2 = 3, range = 2 }), { file = "README.md", kind = "range", side = "RIGHT", start = 1, ["end"] = 3 }))
    assert(vim.deep_equal(comment_and_submit(context, { line1 = 4, line2 = 2, range = 2 }), { file = "README.md", kind = "range", side = "RIGHT", start = 2, ["end"] = 4 }))
    assert(vim.deep_equal(comment_and_submit(context, { file = true }), { file = "README.md", kind = "file", side = "RIGHT" }))

    session.toggle_view()
    local base_window
    assert(vim.wait(3000, function()
        for _, candidate_window in ipairs(vim.api.nvim_tabpage_list_wins(review.tab)) do
            if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(candidate_window)):find("ava-review://base/7/README.md", 1, true) then
                base_window = candidate_window
                return true
            end
        end
        return false
    end), "split mode opens base_window")
    vim.api.nvim_set_current_win(base_window)
    vim.api.nvim_win_set_cursor(base_window, { 2, 0 })
    assert(vim.deep_equal(comment_and_submit(context), { file = "README.md", kind = "line", side = "LEFT", start = 2, ["end"] = 2 }))
end

local function test_stream_anchor_comments(context)
    local review = context.review
    context.session.toggle_view()
    context.stream_view.draw(review, {
        mode = "unified",
        rows = {
            { kind = "file", path = "README.md", additions = 1, deletions = 1, viewed = "UNVIEWED", folded = false },
            { kind = "hunk", path = "README.md", header = "@@ -1,3 +1,3 @@", target = 1 },
            {
                kind = "line",
                path = "README.md",
                left = { line = 1, text = "hello", change = "context", words = {} },
                right = { line = 1, text = "hello", change = "context", words = {} },
                target = 1,
            },
            { kind = "line", path = "README.md", left = { line = 2, text = "old", change = "removed", words = {} }, target = 2 },
            { kind = "line", path = "README.md", right = { line = 2, text = "new", change = "added", words = {} }, target = 2 },
            { kind = "line", path = "README.md", right = { line = 3, text = "tail", change = "added", words = {} }, target = 3 },
        },
    }, { focus = true })

    local stream_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    vim.api.nvim_set_current_win(stream_window)
    vim.api.nvim_win_set_cursor(stream_window, { 4, 0 })
    assert(vim.deep_equal(comment_and_submit(context), { file = "README.md", kind = "line", side = "LEFT", start = 2, ["end"] = 2 }))
    assert(vim.deep_equal(comment_and_submit(context, { line1 = 5, line2 = 6, range = 2 }), { file = "README.md", kind = "range", side = "RIGHT", start = 2, ["end"] = 3 }))
    assert(vim.deep_equal(comment_and_submit(context, { file = true }), { file = "README.md", kind = "file", side = "RIGHT" }))

    vim.api.nvim_win_set_cursor(stream_window, { 2, 0 })
    assert(vim.deep_equal(comment_and_submit(context), { file = "README.md", kind = "file", side = "RIGHT" }), "gc on a hunk header opens the only available file comment")

    context.captured.errors = {}
    context.session.comment_current({ line1 = 4, line2 = 5, range = 2 })
    assert(context.find_compose_window() == nil and #context.captured.errors == 1, "stream mixed-side range notifies error")
end

return function(context)
    local editor_window = test_unrelated_scratch_buffer_errors(context)
    test_diff_and_split_anchor_comments(context, editor_window)
    test_stream_anchor_comments(context)
end

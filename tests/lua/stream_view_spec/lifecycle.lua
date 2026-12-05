local ava_review = require("ava-review")
local session = require("ava-review.session")
local stream_view = require("ava-review.views.stream")
local main_window = require("ava-review.views.main_window")
local view_mode = require("ava-review.view_mode")

local function test_redraw_preserves_view_and_viewed_toggle_without_redraw(context)
    local review = context.review
    local long_rows = { context.create_file_row("long.md", false), context.create_hunk_row("long.md", 1) }
    for line = 1, 100 do
        long_rows[#long_rows + 1] = context.create_added_row("long.md", line, "line " .. line)
    end
    context.draw_and_focus(review, { mode = "unified", rows = long_rows })
    vim.fn.winrestview({ topline = 50, lnum = 60 })
    context.draw_and_focus(review, { mode = "unified", rows = long_rows })
    local kept_view = vim.fn.winsaveview()
    assert(kept_view.lnum == 60 and kept_view.topline == 50, "the view is kept: " .. vim.inspect(kept_view))

    context.draw_and_focus(review, context.folded_stream)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local streams_before_v = context.helpers.count_requests(context.log, '"method":"stream"')
    stream_view.toggle_viewed(review)
    assert(vim.wait(3000, function()
        return context.helpers.count_requests(context.log, '"method":"setViewed"', '"a.md"') == 1
    end), "v asks for a.md")
    vim.wait(300)
    assert(context.helpers.count_requests(context.log, '"method":"stream"') == streams_before_v, "no redraw requested")
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    context.draw_and_focus(review, context.folded_stream)
    assert(vim.api.nvim_win_get_cursor(0)[1] == 2, "unrelated draw kept cursor on line 2")
end

local function test_refused_viewed_leaves_no_pending_jump_on_refresh(context)
    local review = context.review
    local errors = {}
    local ava_review_notify = require("ava-review.notify")
    ava_review_notify.set_listener(function(kind, message)
        if kind == "error" then
            errors[#errors + 1] = message
        end
    end)
    local broken_stream = {
        mode = "unified",
        rows = {
            context.create_file_row("BROKEN.md", false),
            context.create_added_row("BROKEN.md", 1, "x"),
            context.create_file_row("c.md", false),
        },
    }
    local stream_window = context.draw_and_focus(review, broken_stream)
    vim.api.nvim_win_set_cursor(stream_window, { 1, 0 })
    stream_view.toggle_viewed(review)
    assert(vim.wait(3000, function() return #errors > 0 end), "the refusal is reported")
    ava_review_notify.set_listener(nil)
    assert(errors[1]:find("GitHub refused BROKEN.md", 1, true), vim.inspect(errors))

    vim.api.nvim_win_set_cursor(stream_window, { 2, 0 })
    local original_request = review.client.request
    local did_refresh_draw = false
    review.client.request = function(client_self, method, params, callback)
        if method == "stream" then
            vim.schedule(function()
                callback(nil, broken_stream)
                did_refresh_draw = true
            end)
            return
        end
        return original_request(client_self, method, params, callback)
    end
    stream_view.refresh(review, true)
    assert(vim.wait(3000, function() return did_refresh_draw end), "refresh after refusal completes")
    review.client.request = original_request
    assert(
        vim.api.nvim_win_get_cursor(stream_window)[1] == 2,
        "refresh after refusal keeps cursor on line 2 instead of jumping to c.md"
    )
end

local function test_inflight_refresh_and_hidden_toggle(context)
    local review = context.review
    local function wait_for_answer(message)
        assert(vim.wait(3000, function() return review.stream.layout ~= nil end), message)
    end
    local streams_before_show = context.helpers.count_requests(context.log, '"method":"stream"')
    local view_before = review.view
    review.stream.layout = nil
    stream_view.show(review, {})
    review.view = vim.tbl_extend("force", view_before, {
        files = { vim.tbl_extend("force", view_before.files[1], { additions = 9 }) },
    })
    wait_for_answer("the stream is drawn")
    review.stream.layout = nil
    stream_view.refresh(review)
    assert(vim.wait(3000, function()
        return context.helpers.count_requests(context.log, '"method":"stream"') == streams_before_show + 2
    end), "the changed view is fetched")
    wait_for_answer("the changed view is drawn")
    review.view = view_before
    review.stream.layout = nil
    stream_view.refresh(review)
    wait_for_answer("the view is drawn again")

    main_window.edit(review, vim.fn.win_findbuf(review.stream.buffers.main)[1], "README.md")
    assert(not stream_view.is_visible(review), "the stream is hidden")
    stream_view.show(review, {})
    session.toggle_view()
    context.wait_for_mode(review, "split")
end

local function test_split_refused_open_and_window_option_restoration(context)
    local review = context.review
    local split_left = review.stream.left_win
    local errors = {}
    ava_review.error = function(message) errors[#errors + 1] = message end
    context.draw_and_focus(review, {
        mode = "split",
        rows = { context.create_file_row("../escape.txt", false), context.create_added_row("../escape.txt", 1, "y") },
    })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    stream_view.open_target(review)
    ava_review.error = context.report_error
    assert(#errors == 1, vim.inspect(errors))
    assert(review.stream.left_win == split_left and vim.api.nvim_win_is_valid(split_left), "the left half stays")

    vim.fn.writefile({ "fresh" }, context.worktree .. "/fresh.md")
    context.draw_and_focus(review, {
        mode = "split",
        rows = { context.create_file_row("fresh.md", false), context.create_added_row("fresh.md", 1, "fresh") },
    })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    stream_view.open_target(review)
    assert(vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/fresh.md"), "fresh.md opens")
    local opened_window = vim.api.nvim_get_current_win()
    for _, name in ipairs({
        "wrap", "number", "signcolumn", "cursorline", "foldmethod",
        "foldtext", "fillchars", "foldminlines", "scrollbind", "cursorbind",
    }) do
        local own = vim.api.nvim_get_option_value(name, { win = opened_window, scope = "global" })
        assert(vim.wo[opened_window][name] == own, name .. " is the stream's, not the window's own")
    end
    assert(not vim.wo[opened_window].scrollbind and not vim.wo[opened_window].cursorbind, "the file is not bound")
    assert(not vim.api.nvim_win_is_valid(split_left), "the left half went with the stream")
end

local function take_left_half(review, take)
    local taken = review.stream.left_win
    vim.api.nvim_set_current_win(taken)
    take()
    local their_buffer = vim.api.nvim_win_get_buf(taken)
    stream_view.refresh(review, true)
    assert(vim.wait(3000, function()
        local left = review.stream.left_win
        return left ~= nil and left ~= taken and vim.api.nvim_win_is_valid(left)
    end), "a new left half opens")
    assert(vim.api.nvim_win_get_buf(taken) == their_buffer, "their buffer is untouched")
    assert(vim.w[taken].ava_review_side == nil, "their window is no longer a side window")
    return taken, their_buffer
end

local function test_left_half_reopen_and_user_taken_windows(context)
    local review = context.review
    session.stream_current()
    assert(vim.wait(3000, function()
        local left = review.stream.left_win
        return vim.api.nvim_get_current_buf() == review.stream.buffers.main and left ~= nil and vim.api.nvim_win_is_valid(left)
    end), "the split stream is back")
    vim.api.nvim_set_current_win(review.stream.left_win)
    vim.cmd("quit")
    stream_view.refresh(review, true)
    assert(vim.wait(3000, function()
        local left = review.stream.left_win
        return left ~= nil and vim.api.nvim_win_is_valid(left)
    end), "a new left half opens")
    require("ava-review.notify").clear()
    assert(#vim.api.nvim_tabpage_list_wins(review.tab) == 3, "the panel and the halves only")

    vim.fn.writefile({ "other" }, context.worktree .. "/OTHER.md")
    local saved_window = take_left_half(review, function()
        vim.cmd.edit(vim.fn.fnameescape(context.worktree .. "/OTHER.md"))
    end)
    local draft_window, draft_buffer = take_left_half(review, function()
        vim.cmd("enew")
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "draft" })
    end)
    assert(vim.bo[draft_buffer].modified and vim.api.nvim_buf_get_lines(draft_buffer, 0, -1, false)[1] == "draft", "draft kept")
    session.toggle_view()
    context.wait_for_mode(review, "unified")
    assert(vim.api.nvim_win_is_valid(saved_window) and vim.api.nvim_win_is_valid(draft_window), "unified keeps their windows")
    assert(vim.api.nvim_win_get_buf(draft_window) == draft_buffer, "and their buffers")
    vim.api.nvim_win_close(saved_window, true)
    vim.api.nvim_win_close(draft_window, true)
    vim.api.nvim_buf_delete(draft_buffer, { force = true })
end

local function test_close_cleanup_late_draw_and_initial_hidden_stream(context)
    local review = context.review
    session.close_current()
    assert(review.stream == nil, "the session lets go of its stream")
    assert(#context.find_stream_buffers(7) == 0, "its buffers are wiped")
    local is_late_draw_ok, late_error = pcall(stream_view.draw, review, context.folded_stream, {})
    assert(is_late_draw_ok, "a late answer threw: " .. tostring(late_error))
    assert(review.stream == nil and #context.find_stream_buffers(7) == 0, "a late answer draws nothing")

    session.start({ worktree = context.worktree, repo = "octo/widgets", number = 9 })
    local third = session.current()
    local third_main = main_window.find(third)
    main_window.edit(third, third_main, "README.md", 1)
    assert(vim.wait(3000, function() return third.stream ~= nil and third.stream.layout ~= nil end), "stream fetched")
    assert(
        vim.fn.resolve(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(third_main)))
            == vim.fn.resolve(context.worktree .. "/README.md"),
        "README.md stays"
    )
    assert(not stream_view.is_visible(third), "the stream stays hidden")
    session.close_current()
end

local function test_engine_restart_and_read_only_fallback(context)
    session.start({ worktree = context.worktree, repo = "octo/widgets", number = 8 })
    local second = session.current()
    assert(vim.wait(3000, function() return second.stream ~= nil and second.stream.layout ~= nil end), "second stream opens")
    session.toggle_view()
    context.wait_for_mode(second, "split")
    local left_window = second.stream.left_win
    local report_warn = ava_review.warn
    ava_review.error = function() end
    ava_review.warn = function() end
    local first_client = second.client
    first_client:stop()
    assert(vim.wait(3000, function()
        return second.has_restarted == true and second.client ~= nil and second.client ~= first_client
    end), "first stop restarts the engine")
    second.client:stop()
    assert(vim.wait(3000, function() return second.is_read_only == true and second.client == nil end), "read-only mode")
    ava_review.error = context.report_error
    ava_review.warn = report_warn
    assert(vim.api.nvim_tabpage_is_valid(second.tab) and vim.api.nvim_win_is_valid(left_window), "keeps split stream")
    vim.cmd.tabclose()
    assert(second.stream == nil, "closing the tab lets go of its stream")
    assert(not vim.api.nvim_win_is_valid(left_window), "the left half closed")
    assert(#context.find_stream_buffers(8) == 0, "its buffers are wiped")
    session.toggle_view()
    assert(view_mode.get() == "unified", "toggled back")
end

return function(context)
    test_redraw_preserves_view_and_viewed_toggle_without_redraw(context)
    test_refused_viewed_leaves_no_pending_jump_on_refresh(context)
    test_inflight_refresh_and_hidden_toggle(context)
    test_split_refused_open_and_window_option_restoration(context)
    test_left_half_reopen_and_user_taken_windows(context)
    test_close_cleanup_late_draw_and_initial_hidden_stream(context)
    test_engine_restart_and_read_only_fallback(context)
end

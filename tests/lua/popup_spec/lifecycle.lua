local stream_view = require("ava-review.views.stream")
local popup_module = require("ava-review.comments.popup")

local function create_stale_test_threads()
    return {
        {
            threadId = "T_STALE",
            displayLine = 2,
            kind = "published",
            state = "open",
            outdated = true,
            messageCount = 1,
            firstAuthor = "pablo",
            snippet = "hello",
            messages = {
                {
                    id = "M_STALE",
                    author = "pablo",
                    body = "hello",
                    created = "2026-11-20T00:00:00Z",
                    updated = "2026-11-20T00:00:00Z",
                    sync = "published",
                    viewerDidAuthor = true,
                    reactions = {},
                },
            },
        },
    }
end

local function assert_popup_opens_from_stream_buffer(context)
    local review = context.review
    local helpers = context.helpers
    local stream_thread = {
        threadId = "T_STREAM",
        anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
        displayLine = 2,
        kind = "published",
        state = "open",
        firstAuthor = "carol",
        snippet = "stream comment body",
        messages = {
            {
                id = "M_STR",
                author = "carol",
                body = "stream comment body",
                created = "2026-11-20T03:00:00Z",
                updated = "2026-11-20T03:00:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    }
    stream_view.draw(review, {
        mode = "unified",
        rows = {
            { kind = "file", path = "README.md", additions = 1, deletions = 0, viewed = "UNVIEWED", folded = false },
            { kind = "hunk", path = "README.md", header = "@@ -1,1 +1,1 @@", target = 1 },
            { kind = "line", path = "README.md", right = { line = 2, text = "new", change = "added", words = {} }, target = 2, threads = { stream_thread } },
        },
    }, { focus = true })
    local stream_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    vim.api.nvim_set_current_win(stream_window)
    vim.api.nvim_win_set_cursor(stream_window, { 3, 0 })
    helpers.press_key("gt")
    local stream_popup_window = helpers.find_floating_window()
    assert(stream_popup_window ~= nil and vim.api.nvim_win_is_valid(stream_popup_window), "gt opens popup from stream buffer")
    local stream_popup_text = table.concat(context.get_window_lines(stream_popup_window), "\n")
    assert(stream_popup_text:find("stream comment body", 1, true) ~= nil, stream_popup_text)
    helpers.press_key("q")
    assert(not vim.api.nvim_win_is_valid(stream_popup_window), "q closes stream popup")
end

local function assert_direct_window_close_wipes_buffer(context, stale_test_threads)
    popup_module.open(context.review, vim.deepcopy(stale_test_threads))
    local direct_window = context.helpers.find_floating_window()
    assert(direct_window ~= nil and vim.api.nvim_win_is_valid(direct_window), "popup opens for direct close test")
    local direct_buffer = vim.api.nvim_win_get_buf(direct_window)
    vim.api.nvim_win_close(direct_window, true)
    assert(not vim.api.nvim_win_is_valid(direct_window), "direct close invalidates window")
    assert(not vim.api.nvim_buf_is_valid(direct_buffer), "direct close wipes buffer")
end

local function assert_refresh_from_thread_clears_outdated_and_ignores_unrelated(context, stale_test_threads)
    local review = context.review
    popup_module.open(review, vim.deepcopy(stale_test_threads))
    local refresh_window = context.helpers.find_floating_window()
    local refresh_buffer = vim.api.nvim_win_get_buf(refresh_window)
    assert(table.concat(context.get_window_lines(refresh_window), "\n"):find("Outdated", 1, true) ~= nil, "shows Outdated")
    local tick_before_unrelated = vim.api.nvim_buf_get_changedtick(refresh_buffer)
    vim.api.nvim_win_set_cursor(refresh_window, { 2, 1 })
    popup_module.refresh_from_thread(review, {
        id = "T_UNRELATED",
        state = "resolved",
        outdated = false,
        messages = {},
    })
    assert(vim.api.nvim_buf_get_changedtick(refresh_buffer) == tick_before_unrelated, "unrelated thread leaves popup untouched")
    assert(vim.deep_equal(vim.api.nvim_win_get_cursor(refresh_window), { 2, 1 }), "unrelated thread preserves cursor")

    popup_module.refresh_from_thread(review, {
        id = "T_STALE",
        state = "open",
        outdated = false,
        messages = vim.deepcopy(stale_test_threads[1].messages),
    })
    assert(
        table.concat(context.get_window_lines(refresh_window), "\n"):find("Outdated", 1, true) == nil,
        "Outdated tag removed when outdated becomes false: " .. table.concat(context.get_window_lines(refresh_window), "\n")
    )
    popup_module.close(review)
end

local function assert_stale_select_and_reaction_callbacks_ignored(context, stale_test_threads, sent_methods, pending_callbacks)
    local review = context.review
    local helpers = context.helpers
    local original_select = vim.ui.select

    popup_module.open(review, vim.deepcopy(stale_test_threads))
    local captured_select_callback
    vim.ui.select = function(_, _, on_choice) captured_select_callback = on_choice end
    helpers.press_key("+")
    vim.ui.select = original_select
    assert(captured_select_callback ~= nil, "vim.ui.select callback captured")
    popup_module.close(review)
    popup_module.open(review, vim.deepcopy(stale_test_threads))
    local reopened_select_window = helpers.find_floating_window()
    local select_calls_before = #sent_methods
    captured_select_callback("THUMBS_UP")
    assert(#sent_methods == select_calls_before, "stale vim.ui.select callback does not send toggleReaction")
    assert(vim.api.nvim_win_is_valid(reopened_select_window), "new popup stays open after stale vim.ui.select")
    popup_module.close(review)

    popup_module.open(review, vim.deepcopy(stale_test_threads))
    vim.ui.select = function(_, _, on_choice) on_choice("THUMBS_UP") end
    pending_callbacks.toggleReaction = nil
    helpers.press_key("+")
    vim.ui.select = original_select
    assert(pending_callbacks.toggleReaction ~= nil, "toggleReaction RPC in flight")
    popup_module.close(review)
    popup_module.open(review, vim.deepcopy(stale_test_threads))
    local reopened_react_window = helpers.find_floating_window()
    local reopened_react_buffer = vim.api.nvim_win_get_buf(reopened_react_window)
    local tick_react_reopen = vim.api.nvim_buf_get_changedtick(reopened_react_buffer)
    pending_callbacks.toggleReaction(nil, {
        thread = { id = "T_STALE", state = "resolved", outdated = false, messages = vim.deepcopy(stale_test_threads[1].messages) },
    })
    assert(vim.api.nvim_win_is_valid(reopened_react_window), "new popup stays active after stale toggleReaction")
    assert(vim.api.nvim_buf_get_changedtick(reopened_react_buffer) == tick_react_reopen, "stale toggleReaction ignored")
    popup_module.close(review)
end

local function assert_stale_resolve_and_delete_callbacks_ignored(context, stale_test_threads, pending_callbacks)
    local review = context.review
    local helpers = context.helpers
    local original_confirm = vim.fn.confirm

    popup_module.open(review, vim.deepcopy(stale_test_threads))
    pending_callbacks.setResolved = nil
    helpers.press_key("R")
    assert(pending_callbacks.setResolved ~= nil, "setResolved RPC in flight")
    popup_module.close(review)
    popup_module.open(review, vim.deepcopy(stale_test_threads))
    local reopened_resolve_window = helpers.find_floating_window()
    local reopened_resolve_buffer = vim.api.nvim_win_get_buf(reopened_resolve_window)
    local tick_resolve_reopen = vim.api.nvim_buf_get_changedtick(reopened_resolve_buffer)
    pending_callbacks.setResolved(nil, {
        thread = { id = "T_STALE", state = "resolved", outdated = false, messages = vim.deepcopy(stale_test_threads[1].messages) },
    })
    assert(vim.api.nvim_win_is_valid(reopened_resolve_window), "new popup stays active after stale setResolved")
    assert(vim.api.nvim_buf_get_changedtick(reopened_resolve_buffer) == tick_resolve_reopen, "stale setResolved ignored")
    popup_module.close(review)

    popup_module.open(review, vim.deepcopy(stale_test_threads))
    vim.fn.confirm = function() return 1 end
    pending_callbacks.deleteMessage = nil
    helpers.press_key("d")
    vim.fn.confirm = original_confirm
    assert(pending_callbacks.deleteMessage ~= nil, "deleteMessage RPC in flight")
    popup_module.close(review)
    popup_module.open(review, vim.deepcopy(stale_test_threads))
    local reopened_delete_window = helpers.find_floating_window()
    pending_callbacks.deleteMessage(nil, {})
    assert(vim.api.nvim_win_is_valid(reopened_delete_window), "stale deleteMessage does not close newly opened popup")
    popup_module.close(review)
end

return function(context)
    local review = context.review
    local stale_test_threads = create_stale_test_threads()
    assert_popup_opens_from_stream_buffer(context)
    assert_direct_window_close_wipes_buffer(context, stale_test_threads)
    assert_refresh_from_thread_clears_outdated_and_ignores_unrelated(context, stale_test_threads)

    local original_request = review.client.request
    local pending_callbacks = {}
    local sent_methods = {}
    review.client.request = function(_, method, _, callback)
        sent_methods[#sent_methods + 1] = method
        pending_callbacks[method] = callback
    end
    assert_stale_select_and_reaction_callbacks_ignored(context, stale_test_threads, sent_methods, pending_callbacks)
    assert_stale_resolve_and_delete_callbacks_ignored(context, stale_test_threads, pending_callbacks)
    review.client.request = original_request
end

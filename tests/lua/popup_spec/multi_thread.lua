local session = require("ava-review.session")
local main_window = require("ava-review.views.main_window")
local threads_view = require("ava-review.views.threads")
local popup_module = require("ava-review.comments.popup")

local function create_multi_thread_fixtures()
    local long_body = table.concat({
        "line 1", "line 2", "line 3", "line 4", "line 5", "line 6",
        "line 7", "line 8", "line 9", "line 10", "line 11", "line 12",
    }, "\n")
    return {
        {
            threadId = "T_ONE", displayLine = 3, kind = "published", state = "open", outdated = false,
            messageCount = 2, firstAuthor = "alice", snippet = "first message",
            messages = {
                {
                    id = "M_1A", author = "alice", body = "first message",
                    created = "2026-11-20T00:00:00Z", updated = "2026-11-20T00:00:00Z",
                    sync = "published", viewerDidAuthor = false, reactions = {},
                },
                {
                    id = "M_1B", author = "pablo", body = "second message",
                    created = "2026-11-20T00:01:00Z", updated = "2026-11-20T00:01:00Z",
                    sync = "published", viewerDidAuthor = true, reactions = {},
                },
            },
        },
        {
            threadId = "T_TWO", displayLine = 3, kind = "failed", state = "open", outdated = false,
            messageCount = 1, firstAuthor = "pablo", snippet = "line 1",
            messages = {
                {
                    id = "M_2A", author = "pablo", body = long_body,
                    created = "2026-11-20T00:02:00Z", updated = "2026-11-20T00:02:00Z",
                    sync = "failed", syncError = "network glitch", viewerDidAuthor = true, reactions = {},
                },
            },
        },
    }
end

local function assert_multi_thread_targeting_and_shrink(context, window, buffer, multi_threads)
    local helpers = context.helpers
    local original_select = vim.ui.select
    threads_view.draw_on_buffer(context.review, buffer, multi_threads)
    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_cursor(window, { 3, 0 })
    session.popup_current()
    local multi_window = helpers.find_floating_window()
    assert(multi_window ~= nil and vim.api.nvim_win_is_valid(multi_window), "multi-thread popup opens")

    local line_1b = helpers.find_line_number(context.get_window_lines(multi_window), "second message")
    vim.api.nvim_win_set_cursor(multi_window, { line_1b, 0 })
    vim.ui.select = function(_, _, on_choice) on_choice("HEART") end
    local react_1b_before = helpers.count_requests(context.log, '"method":"toggleReaction"', '"messageId":"M_1B"')
    helpers.press_key("+")
    vim.ui.select = original_select
    assert(vim.wait(3000, function()
        return helpers.count_requests(context.log, '"method":"toggleReaction"', '"messageId":"M_1B"', '"content":"HEART"') == react_1b_before + 1
    end), "+ targets M_1B under popup cursor")

    local lines_before_shrink = #context.get_window_lines(multi_window)
    vim.api.nvim_win_set_cursor(multi_window, { lines_before_shrink, 0 })
    popup_module.refresh_from_thread(context.review, {
        id = "T_TWO",
        state = "open",
        messages = {
            {
                id = "M_2A", author = "pablo", body = "short failed body",
                created = "2026-11-20T00:02:00Z", updated = "2026-11-20T00:02:00Z",
                sync = "failed", viewerDidAuthor = true, reactions = {},
            },
        },
    })
    assert(vim.api.nvim_win_is_valid(multi_window), "popup window stays valid after shrink")
    local lines_after_shrink = #context.get_window_lines(multi_window)
    assert(lines_after_shrink < lines_before_shrink, "popup line count shrank")
    assert(vim.api.nvim_win_get_height(multi_window) == math.min(22, math.max(6, lines_after_shrink)), "height clamped")
    assert(vim.api.nvim_win_get_cursor(multi_window)[1] <= lines_after_shrink, "popup cursor clamped on shrink")
    return multi_window
end

local function assert_multi_thread_resolve_and_retry(context, window, multi_window)
    local helpers = context.helpers
    local log = context.log
    local line_2a = helpers.find_line_number(context.get_window_lines(multi_window), "short failed body")
    vim.api.nvim_win_set_cursor(multi_window, { line_2a, 0 })
    local resolve_t2_before = helpers.count_requests(log, '"method":"setResolved"', '"threadId":"T_TWO"')
    helpers.press_key("R")
    assert(vim.wait(3000, function()
        return helpers.count_requests(log, '"method":"setResolved"', '"threadId":"T_TWO"', '"resolved":true') == resolve_t2_before + 1
            and not vim.api.nvim_win_is_valid(multi_window)
    end), "R targets T_TWO under popup cursor and closes popup")

    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_cursor(window, { 3, 0 })
    session.popup_current()
    local retry_window = helpers.find_floating_window()
    local failed_line = helpers.find_line_number(context.get_window_lines(retry_window), "line 1")
    vim.api.nvim_win_set_cursor(retry_window, { failed_line, 0 })
    local retry_m2a_before = helpers.count_requests(log, '"method":"retryMessage"', '"messageId":"M_2A"')
    helpers.press_key("X")
    assert(vim.wait(3000, function()
        return helpers.count_requests(log, '"method":"retryMessage"', '"messageId":"M_2A"') == retry_m2a_before + 1
            and not vim.api.nvim_win_is_valid(retry_window)
    end), "X on failed message sends retryMessage and closes popup")
end

local function assert_delete_confirmation_behavior(context, window)
    local helpers = context.helpers
    local log = context.log
    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_cursor(window, { 3, 0 })
    session.popup_current()
    local delete_popup_window = helpers.find_floating_window()
    vim.api.nvim_win_set_cursor(delete_popup_window, { helpers.find_line_number(context.get_window_lines(delete_popup_window), "second message"), 0 })
    local original_confirm = vim.fn.confirm
    local confirm_prompt
    vim.fn.confirm = function(prompt)
        confirm_prompt = prompt
        return 2
    end
    local deletes_before_confirm = helpers.count_requests(log, '"method":"deleteMessage"')
    helpers.press_key("d")
    assert(confirm_prompt and confirm_prompt:find("Delete", 1, true) ~= nil, "confirm prompt shown")
    assert(helpers.count_requests(log, '"method":"deleteMessage"') == deletes_before_confirm, "cancelled confirm sends nothing")
    assert(vim.api.nvim_win_is_valid(delete_popup_window), "cancelled confirm keeps popup open")

    vim.fn.confirm = function() return 1 end
    helpers.press_key("d")
    vim.fn.confirm = original_confirm
    assert(vim.wait(3000, function()
        return helpers.count_requests(log, '"method":"deleteMessage"', '"messageId":"M_1B"') == 1
            and not vim.api.nvim_win_is_valid(delete_popup_window)
    end), "confirmed d sends deleteMessage for M_1B and closes popup")
end

local function assert_reply_and_edit_compose_from_popup(context, window)
    local helpers = context.helpers
    local log = context.log
    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_cursor(window, { 3, 0 })
    session.popup_current()
    local reply_popup_window = helpers.find_floating_window()
    vim.api.nvim_win_set_cursor(reply_popup_window, { helpers.find_line_number(context.get_window_lines(reply_popup_window), "first message"), 0 })
    local replies_before = #helpers.read_requests(log, "reply")
    helpers.press_key("r")
    assert(not vim.api.nvim_win_is_valid(reply_popup_window), "r closes popup window")
    local compose_reply_window = helpers.find_floating_window("[github] Reply")
    assert(compose_reply_window ~= nil and helpers.window_title(compose_reply_window) == " [github] Reply ", "r opens reply")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(compose_reply_window), 0, -1, false, { "Reply from popup" })
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function() return #helpers.read_requests(log, "reply") == replies_before + 1 end), "reply sent")
    assert(helpers.read_requests(log, "reply")[replies_before + 1].params.threadId == "T_ONE")

    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_cursor(window, { 3, 0 })
    session.popup_current()
    local edit_popup_window = helpers.find_floating_window()
    vim.api.nvim_win_set_cursor(edit_popup_window, { helpers.find_line_number(context.get_window_lines(edit_popup_window), "second message"), 0 })
    local edits_before = #helpers.read_requests(log, "editMessage")
    helpers.press_key("e")
    assert(not vim.api.nvim_win_is_valid(edit_popup_window), "e closes popup window")
    local compose_edit_window = helpers.find_floating_window("[github] Edit")
    assert(compose_edit_window ~= nil and helpers.window_title(compose_edit_window) == " [github] Edit ", "e opens edit")
    assert(table.concat(context.get_window_lines(compose_edit_window), "\n") == "second message", "edit compose pre-filled")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(compose_edit_window), 0, -1, false, { "Edited from popup" })
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function() return #helpers.read_requests(log, "editMessage") == edits_before + 1 end), "edit sent")
    assert(helpers.read_requests(log, "editMessage")[edits_before + 1].params.messageId == "M_1B")
end

local function assert_popup_mouse_clicks(context, window)
    local helpers = context.helpers
    local log = context.log
    local original_getmousepos = vim.fn.getmousepos
    local is_popup_mouse_ok, popup_mouse_error = pcall(function()
        vim.api.nvim_set_current_win(window)
        vim.api.nvim_win_set_cursor(window, { 3, 0 })
        session.popup_current()
        local popup_window = helpers.find_floating_window()
        assert(popup_window ~= nil and vim.api.nvim_win_is_valid(popup_window), "popup opens for mouse test")
        local popup_lines = context.get_window_lines(popup_window)
        local line_t2 = helpers.find_line_number(popup_lines, "line 1")
        assert(line_t2 ~= nil, "found T_TWO message line")

        vim.fn.getmousepos = function() return { winid = popup_window, line = line_t2, column = 4 } end
        helpers.press_key("<LeftMouse>")
        assert(vim.api.nvim_win_get_cursor(popup_window)[1] == line_t2, "clicking message line moves cursor to T_TWO")

        local footer_line = #popup_lines
        local resolve_column = popup_lines[footer_line]:find("[R]esolve", 1, true)
        assert(resolve_column ~= nil, "found [R]esolve token in popup footer")
        local resolve_before = helpers.count_requests(log, '"method":"setResolved"', '"threadId":"T_TWO"')
        vim.fn.getmousepos = function() return { winid = popup_window, line = footer_line, column = resolve_column + 2 } end
        helpers.press_key("<LeftMouse>")
        assert(vim.wait(3000, function()
            return helpers.count_requests(log, '"method":"setResolved"', '"threadId":"T_TWO"') == resolve_before + 1
        end), "clicking [R]esolve in popup footer targets previously selected T_TWO")

        popup_lines = context.get_window_lines(popup_window)
        local quit_column = popup_lines[#popup_lines]:find("[q]uit", 1, true)
        vim.fn.getmousepos = function() return { winid = popup_window, line = #popup_lines, column = quit_column + 1 } end
        helpers.press_key("<LeftMouse>")
        assert(not vim.api.nvim_win_is_valid(popup_window), "clicking [q]uit in popup footer closes popup")

        vim.api.nvim_set_current_win(window)
        vim.api.nvim_win_set_cursor(window, { 3, 0 })
        session.popup_current()
        local outside_popup_window = helpers.find_floating_window()
        vim.fn.getmousepos = function() return { winid = window, line = 1, column = 1 } end
        helpers.press_key("<LeftMouse>")
        assert(not vim.api.nvim_win_is_valid(outside_popup_window), "clicking outside popup closes it")
    end)
    vim.fn.getmousepos = original_getmousepos
    assert(is_popup_mouse_ok, tostring(popup_mouse_error))
end

return function(context)
    local review = context.review
    local window = main_window.find(review)
    local buffer = vim.api.nvim_win_get_buf(window)
    local multi_threads = create_multi_thread_fixtures()
    local original_request = review.client.request
    review.client.request = function(client_self, method, params, callback)
        if method == "fileDiff" then
            local response_threads = vim.deepcopy(multi_threads)
            vim.schedule(function()
                callback(nil, {
                    path = "README.md", binary = false, baseText = "hello\nold\n",
                    added = {}, removed = {}, threads = response_threads,
                })
            end)
            return
        end
        return original_request(client_self, method, params, callback)
    end

    local multi_window = assert_multi_thread_targeting_and_shrink(context, window, buffer, multi_threads)
    assert_multi_thread_resolve_and_retry(context, window, multi_window)
    assert_delete_confirmation_behavior(context, window)
    assert_reply_and_edit_compose_from_popup(context, window)
    assert_popup_mouse_clicks(context, window)
    review.client.request = original_request
end

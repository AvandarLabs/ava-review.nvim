local session = require("ava-review.session")
local main_window = require("ava-review.views.main_window")
local threads_view = require("ava-review.views.threads")
local render_threads = require("ava-review.render.threads")
local popup_module = require("ava-review.comments.popup")

local function create_resolved_thread_fixture()
    return {
        threadId = "T1",
        displayLine = 2,
        kind = "published",
        state = "resolved",
        outdated = false,
        messageCount = 1,
        firstAuthor = "alice",
        snippet = "nit: rename this",
        messages = {
            {
                id = "M1",
                author = "alice",
                body = "nit: rename this",
                created = "2026-11-20T00:00:00Z",
                updated = "2026-11-20T00:00:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    }
end

local function assert_popup_opens_and_renders_thread(context)
    local helpers = context.helpers
    local review = context.review
    local window = main_window.find(review)
    main_window.edit(review, window, "README.md", 1)
    local buffer = vim.api.nvim_win_get_buf(window)
    assert(vim.wait(3000, function()
        return #threads_view.threads_at_cursor(review, buffer, 2) > 0
    end), "diff buffer loads thread on line 2")

    vim.api.nvim_set_current_win(window)
    vim.api.nvim_win_set_cursor(window, { 1, 0 })
    context.clear_messages()
    session.popup_current()
    assert(helpers.find_floating_window() == nil, "no popup opens on a threadless line")
    assert(#context.infos == 1 and context.infos[1]:find("no review thread", 1, true), vim.inspect(context.infos))

    vim.api.nvim_win_set_cursor(window, { 2, 0 })
    helpers.press_key("gt")
    local popup_window = helpers.find_floating_window()
    assert(popup_window ~= nil and vim.api.nvim_win_is_valid(popup_window), "gt opens floating popup")
    local popup_buffer = vim.api.nvim_win_get_buf(popup_window)
    local window_config = vim.api.nvim_win_get_config(popup_window)
    assert(window_config.relative ~= "", "popup window must be floating: " .. vim.inspect(window_config))
    assert(vim.bo[popup_buffer].buftype == "nofile", "popup buftype is nofile")
    assert(vim.bo[popup_buffer].bufhidden == "wipe", "popup bufhidden is wipe")
    assert(vim.bo[popup_buffer].filetype == "markdown", "popup filetype is markdown")
    local initial_text = table.concat(context.get_window_lines(popup_window), "\n")
    assert(initial_text:find("Thread (Open)", 1, true) ~= nil, initial_text)
    assert(initial_text:find("@alice", 1, true) ~= nil, initial_text)
    assert(initial_text:find("nit: rename this", 1, true) ~= nil, initial_text)
    assert(initial_text:find("[r]eply  [e]dit  [d]elete  [R]esolve  [+]react  [X]retry  [q]uit", 1, true) ~= nil, initial_text)
    return popup_window
end

local function assert_resolve_and_unresolve_behavior(context, popup_window)
    local helpers = context.helpers
    local log = context.log
    local resolve_before = helpers.count_requests(log, '"method":"setResolved"')
    helpers.press_key("R")
    assert(vim.wait(3000, function()
        return helpers.count_requests(log, '"method":"setResolved"', '"resolved":true') == resolve_before + 1
            and not vim.api.nvim_win_is_valid(popup_window)
    end), "R sends setResolved(true) and auto-closes popup")

    popup_module.open(context.review, { create_resolved_thread_fixture() })
    local reopened_window = helpers.find_floating_window()
    local reopened_buffer = vim.api.nvim_win_get_buf(reopened_window)
    assert(table.concat(context.get_window_lines(reopened_window), "\n"):find("Thread (Resolved)", 1, true) ~= nil, "resolved popup")

    helpers.press_key("R")
    assert(vim.wait(3000, function()
        return helpers.count_requests(log, '"method":"setResolved"', '"resolved":false') >= 1
            and vim.api.nvim_win_is_valid(reopened_window)
            and table.concat(context.get_window_lines(reopened_window), "\n"):find("Thread (Open)", 1, true) ~= nil
    end), "R on resolved thread sends setResolved(false), keeps popup open, and refreshes")
    return reopened_window, reopened_buffer
end

local function assert_reaction_picker_sends_toggle_reaction(context, popup_window)
    local helpers = context.helpers
    local log = context.log
    local original_select = vim.ui.select
    local select_items, select_options
    vim.ui.select = function(items, options, on_choice)
        select_items = items
        select_options = options
        on_choice("THUMBS_UP")
    end
    local react_before = helpers.count_requests(log, '"method":"toggleReaction"')
    helpers.press_key("+")
    vim.ui.select = original_select
    assert(vim.deep_equal(select_items, render_threads.REACTION_ORDER), "select uses REACTION_ORDER")
    assert(select_options and select_options.format_item("THUMBS_UP"):find("THUMBS_UP", 1, true) ~= nil, "format_item includes name")
    assert(vim.wait(3000, function()
        return helpers.count_requests(log, '"method":"toggleReaction"', '"messageId":"M1"', '"content":"THUMBS_UP"') == react_before + 1
            and table.concat(context.get_window_lines(popup_window), "\n"):find(render_threads.REACTION_EMOJI.THUMBS_UP .. " 1*", 1, true) ~= nil
    end), "toggleReaction refreshes reaction pill")
end

local function assert_forbidden_actions_and_close_keys(context, popup_window, popup_buffer)
    local helpers = context.helpers
    local log = context.log
    context.clear_messages()
    local delete_before = helpers.count_requests(log, '"method":"deleteMessage"')
    helpers.press_key("d")
    assert(#context.errors == 1 and context.errors[1]:find("own comments", 1, true), vim.inspect(context.errors))
    assert(vim.api.nvim_win_is_valid(popup_window), "popup stays open on forbidden delete")
    assert(helpers.count_requests(log, '"method":"deleteMessage"') == delete_before, "no deleteMessage RPC on forbidden delete")

    context.clear_messages()
    helpers.press_key("e")
    assert(#context.errors == 1 and context.errors[1]:find("own comments", 1, true), vim.inspect(context.errors))
    assert(vim.api.nvim_win_is_valid(popup_window), "popup stays open on forbidden edit")

    context.clear_messages()
    local retry_before = helpers.count_requests(log, '"method":"retryMessage"')
    helpers.press_key("X")
    assert(#context.infos == 1 and context.infos[1]:find("not in a failed state", 1, true), vim.inspect(context.infos))
    assert(helpers.count_requests(log, '"method":"retryMessage"') == retry_before, "no retryMessage RPC for non-failed message")
    assert(vim.api.nvim_win_is_valid(popup_window), "popup stays open on non-failed X")

    helpers.press_key("q")
    assert(not vim.api.nvim_win_is_valid(popup_window), "q closes floating window")
    assert(not vim.api.nvim_buf_is_valid(popup_buffer), "q wipes popup buffer")

    session.popup_current()
    local second_popup_window = helpers.find_floating_window()
    assert(second_popup_window ~= nil and vim.api.nvim_win_is_valid(second_popup_window), "popup reopens")
    helpers.press_key("<Esc>")
    assert(not vim.api.nvim_win_is_valid(second_popup_window), "<Esc> closes floating window")
end

return function(context)
    local popup_window = assert_popup_opens_and_renders_thread(context)
    local reopened_window, reopened_buffer = assert_resolve_and_unresolve_behavior(context, popup_window)
    assert_reaction_picker_sends_toggle_reaction(context, reopened_window)
    assert_forbidden_actions_and_close_keys(context, reopened_window, reopened_buffer)
end

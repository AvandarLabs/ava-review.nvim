local function clear_list(items)
    while #items > 0 do
        table.remove(items)
    end
end

local function create_message(id, author, body, created, extra)
    return vim.tbl_extend("force", {
        id = id,
        author = author,
        body = body,
        created = created,
        updated = created,
        sync = "published",
        viewerDidAuthor = false,
        reactions = {},
    }, extra or {})
end

local function create_thread(id, origin, anchor, messages, extra)
    return vim.tbl_extend("force", {
        id = id,
        origin = origin,
        anchor = anchor,
        state = "open",
        outdated = false,
        messages = messages,
    }, extra or {})
end

local function create_pr_threads_fixture()
    local pr_anchor = { kind = "pr", side = "RIGHT" }
    local line_anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 }
    return {
        create_thread("T_CODE", "github", line_anchor, {
            create_message("M_CODE", "bob", "should not appear in conversation", "2026-11-20T00:00:00Z"),
        }),
        create_thread("T_PR_1", "github", pr_anchor, {
            create_message("M_PR_OTHER", "alice", "Thanks for the fix", "2026-11-20T00:00:00Z", {
                reactions = { { content = "THUMBS_UP", count = 2, viewerHasReacted = true } },
            }),
            create_message(
                "M_PR_REPLY",
                "bob",
                "Agreed, and one more thought that runs long on purpose so the reply soft-wraps at any normal window width.",
                "2026-11-20T00:30:00Z"
            ),
        }),
        create_thread("T_PR_2", "github", pr_anchor, {
            create_message("M_PR_OWN", "pablo", "Offline follow-up", "2026-11-20T01:00:00Z", {
                sync = "failed",
                syncError = "rate limited",
                recoverableBody = "Recovered body",
                viewerDidAuthor = true,
            }),
        }),
        create_thread("T_PR_LOCAL", "local", pr_anchor, {
            create_message("M_PR_LOCAL", "claude", "Local PR note", "2026-11-20T02:00:00Z", { sync = nil }),
        }, { agent = { state = "unsent" } }),
    }
end

local function stub_threads_request(review, pr_threads_fixture)
    local original_request = review.client.request
    local threads_calls = 0
    local pending_threads_callbacks = {}
    local is_holding_threads = false
    review.client.request = function(client_self, method, params, callback)
        if method == "threads" then
            threads_calls = threads_calls + 1
            if is_holding_threads then
                pending_threads_callbacks[#pending_threads_callbacks + 1] = callback
                return
            end
            local copy = vim.deepcopy(pr_threads_fixture)
            vim.schedule(function()
                callback(nil, { threads = copy })
            end)
            return
        end
        return original_request(client_self, method, params, callback)
    end
    return {
        pending_callbacks = pending_threads_callbacks,
        set_holding = function(is_holding)
            is_holding_threads = is_holding
        end,
        read_calls = function()
            return threads_calls
        end,
        restore = function()
            review.client.request = original_request
        end,
    }
end

local function assert_conversation_renders_threads_and_badges(context, conversation_buffer)
    local helpers, review = context.helpers, context.review
    local render_threads, conversation = require("ava-review.render.threads"), require("ava-review.views.conversation")
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return table.concat(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "\n"):find("Offline follow-up", 1, true) ~= nil
    end), "refresh redraws visible conversation")

    local rendered_lines = vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false)
    local rendered_text = table.concat(rendered_lines, "\n")
    local rendered_virtual_text = helpers.collect_virtual_text(conversation_buffer)
    assert(rendered_text:find("should not appear in conversation", 1, true) == nil, rendered_text)
    assert(rendered_virtual_text:find(render_threads.REACTION_EMOJI.THUMBS_UP .. " 2*", 1, true) ~= nil, rendered_virtual_text)
    assert(rendered_text:find("@pablo · 2026-11-20T01:00:00Z · failed", 1, true) ~= nil, rendered_text)
    assert(rendered_virtual_text:find("error: rate limited", 1, true) ~= nil, rendered_virtual_text)
    assert(rendered_virtual_text:find("press e to recover your offline text", 1, true) ~= nil, rendered_virtual_text)
    assert(rendered_text:find("@claude · 2026-11-20T02:00:00Z · local · unsent", 1, true) ~= nil, rendered_text)
    assert(rendered_text:find("[local", 1, true) == nil and rendered_text:find("[failed]", 1, true) == nil, rendered_text)
    assert(rendered_text:find("[p]romote", 1, true) ~= nil, rendered_text)
    return rendered_lines
end

local function assert_non_own_github_message_actions(context, conversation_window, other_message_line, sent_agent_threads)
    local helpers, log, errors, infos = context.helpers, context.log, context.errors, context.infos
    local render_threads = require("ava-review.render.threads")

    vim.api.nvim_win_set_cursor(conversation_window, { other_message_line, 0 })
    clear_list(errors)
    helpers.press_key("e")
    assert(#errors == 1 and errors[1]:find("own comments", 1, true), vim.inspect(errors))

    clear_list(errors)
    local delete_before = #helpers.read_requests(log, "deleteMessage")
    helpers.press_key("d")
    assert(#errors == 1 and errors[1]:find("own comments", 1, true) and #helpers.read_requests(log, "deleteMessage") == delete_before)

    clear_list(infos)
    local retry_before = #helpers.read_requests(log, "retryMessage")
    helpers.press_key("X")
    assert(#infos == 1 and infos[1]:find("not in a failed state", 1, true) and #helpers.read_requests(log, "retryMessage") == retry_before)

    clear_list(infos)
    helpers.press_key("r")
    assert(#infos == 1 and infos[1]:find("only local threads support replies", 1, true) and helpers.find_floating_window("Reply") == nil)

    clear_list(infos)
    helpers.press_key("p")
    assert(#infos == 1 and infos[1]:find("only local threads can be promoted", 1, true) and helpers.find_floating_window("Promote") == nil)

    clear_list(infos)
    helpers.press_key("s")
    assert(#infos == 1 and infos[1]:find("only local threads can be sent", 1, true) and #sent_agent_threads == 0)

    local original_select = vim.ui.select
    vim.ui.select = function(items, _, on_choice)
        assert(vim.deep_equal(items, render_threads.REACTION_ORDER), "reaction picker uses REACTION_ORDER")
        on_choice("ROCKET")
    end
    local react_before = #helpers.read_requests(log, "toggleReaction")
    helpers.press_key("+")
    vim.ui.select = original_select
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "toggleReaction") == react_before + 1
    end), "+ sends toggleReaction")
    local sent_react = helpers.read_requests(log, "toggleReaction")[react_before + 1].params
    assert(sent_react.messageId == "M_PR_OTHER" and sent_react.content == "ROCKET", vim.inspect(sent_react))
end

local function assert_own_failed_github_message_actions(context, conversation_window, own_message_line)
    local helpers, log = context.helpers, context.log
    vim.api.nvim_win_set_cursor(conversation_window, { own_message_line, 0 })
    local edit_before = #helpers.read_requests(log, "editMessage")
    helpers.press_key("e")
    local edit_window = helpers.find_floating_window("[github] Edit")
    assert(edit_window ~= nil and helpers.window_title(edit_window) == " [github] Edit ")
    assert(table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(edit_window), 0, -1, false), "\n") == "Recovered body")
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "editMessage") == edit_before + 1
    end), "e -> <C-s> sends editMessage")
    local sent_edit = helpers.read_requests(log, "editMessage")[edit_before + 1].params
    assert(sent_edit.messageId == "M_PR_OWN" and sent_edit.body == "Recovered body", vim.inspect(sent_edit))

    vim.api.nvim_set_current_win(conversation_window)
    vim.api.nvim_win_set_cursor(conversation_window, { own_message_line, 0 })
    local delete_before = #helpers.read_requests(log, "deleteMessage")
    local original_confirm = vim.fn.confirm
    vim.fn.confirm = function()
        return 2
    end
    helpers.press_key("d")
    assert(#helpers.read_requests(log, "deleteMessage") == delete_before, "cancelled confirm sends no deleteMessage")

    vim.fn.confirm = function()
        return 1
    end
    helpers.press_key("d")
    vim.fn.confirm = original_confirm
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "deleteMessage") == delete_before + 1
    end), "confirmed d sends deleteMessage")
    assert(helpers.read_requests(log, "deleteMessage")[delete_before + 1].params.messageId == "M_PR_OWN")

    local retry_before = #helpers.read_requests(log, "retryMessage")
    helpers.press_key("X")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "retryMessage") == retry_before + 1
    end), "X on failed message sends retryMessage")
    assert(helpers.read_requests(log, "retryMessage")[retry_before + 1].params.messageId == "M_PR_OWN")
end

local function assert_local_reply_and_promote_actions(context, conversation_window, local_message_line)
    local helpers, log = context.helpers, context.log

    vim.api.nvim_set_current_win(conversation_window)
    vim.api.nvim_win_set_cursor(conversation_window, { local_message_line, 0 })
    local replies_before = #helpers.read_requests(log, "reply")
    helpers.press_key("r")
    local local_reply_window = helpers.find_floating_window("[local] Reply")
    assert(local_reply_window ~= nil and helpers.window_title(local_reply_window) == " [local] Reply ")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(local_reply_window), 0, -1, false, { "Follow up locally" })
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "reply") == replies_before + 1
    end), "r -> <C-s> sends reply for local PR thread")
    assert(helpers.read_requests(log, "reply")[replies_before + 1].params.threadId == "T_PR_LOCAL")

    vim.api.nvim_set_current_win(conversation_window)
    vim.api.nvim_win_set_cursor(conversation_window, { local_message_line, 0 })
    local promotes_before = #helpers.read_requests(log, "promoteThread")
    helpers.press_key("p")
    local promote_window = helpers.find_floating_window("Promote")
    assert(promote_window ~= nil and helpers.window_title(promote_window) == " [github] Promote · PR Conversation ")
    assert(table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(promote_window), 0, -1, false), "\n") == "Local PR note")
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "promoteThread") == promotes_before + 1
    end), "p -> <C-s> sends promoteThread")
    local sent_promote = helpers.read_requests(log, "promoteThread")[promotes_before + 1].params
    assert(sent_promote.threadId == "T_PR_LOCAL" and sent_promote.body == "Local PR note")
end

local function assert_local_send_react_and_delete_actions(context, conversation_window, local_message_line, sent_agent_threads)
    local helpers, log, review, infos = context.helpers, context.log, context.review, context.infos

    vim.api.nvim_set_current_win(conversation_window)
    vim.api.nvim_win_set_cursor(conversation_window, { local_message_line, 0 })
    helpers.press_key("s")
    assert(#sent_agent_threads == 1 and sent_agent_threads[1].session == review and sent_agent_threads[1].thread_id == "T_PR_LOCAL")

    clear_list(infos)
    local react_local_before = #helpers.read_requests(log, "toggleReaction")
    helpers.press_key("+")
    assert(#infos == 1 and infos[1]:find("reactions apply only to GitHub comments", 1, true) and #helpers.read_requests(log, "toggleReaction") == react_local_before)

    local delete_local_before = #helpers.read_requests(log, "deleteMessage")
    local original_confirm = vim.fn.confirm
    vim.fn.confirm = function()
        return 1
    end
    helpers.press_key("d")
    vim.fn.confirm = original_confirm
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "deleteMessage") == delete_local_before + 1
    end), "d deletes local thread message even when not viewerDidAuthor")
    assert(helpers.read_requests(log, "deleteMessage")[delete_local_before + 1].params.messageId == "M_PR_LOCAL")
end

local function assert_local_badge_and_promoted_guard(context, conversation_buffer, conversation_window, rendered_lines, pr_threads_fixture)
    local helpers, review, infos = context.helpers, context.review, context.infos
    local conversation = require("ava-review.views.conversation")

    local badge_line = helpers.find_line_number(rendered_lines, "· local · unsent")
    assert(badge_line ~= nil, "local badge line present")
    local extmarks = vim.api.nvim_buf_get_extmarks(conversation_buffer, -1, { badge_line - 1, 0 }, { badge_line - 1, -1 }, { details = true })
    local has_local_highlight = false
    for _, mark in ipairs(extmarks) do
        if mark[4] and mark[4].hl_group == "AvaReviewThreadLocal" then
            has_local_highlight = true
        end
    end
    assert(has_local_highlight, "local badge uses AvaReviewThreadLocal highlight")

    pr_threads_fixture[4].promotedTo = "PRRT_77"
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return table.concat(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "\n"):find("· promoted", 1, true) ~= nil
    end), "promoted badge rendered")
    local promoted_line = helpers.find_line_number(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "Local PR note")
    vim.api.nvim_win_set_cursor(conversation_window, { promoted_line, 0 })
    clear_list(infos)
    helpers.press_key("p")
    assert(#infos == 1 and infos[1]:find("already promoted", 1, true) ~= nil and helpers.find_floating_window("Promote") == nil)
    pr_threads_fixture[4].promotedTo = nil
end

local function assert_stale_threads_guard(review, conversation_buffer, pr_threads_fixture, stub)
    local conversation = require("ava-review.views.conversation")
    stub.set_holding(true)
    conversation.refresh(review)
    conversation.refresh(review)
    assert(#stub.pending_callbacks == 2, "two in-flight threads requests captured")
    stub.set_holding(false)
    stub.pending_callbacks[1](nil, {
        threads = {
            create_thread("T_STALE", "github", { kind = "pr", side = "RIGHT" }, {
                create_message("M_STALE", "ghost", "STALE_TEXT", "2026-11-20T00:00:00Z"),
            }),
        },
    })
    assert(not table.concat(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "\n"):find("STALE_TEXT", 1, true))
    stub.pending_callbacks[2](nil, { threads = pr_threads_fixture })
end

local function assert_submodules_and_teardown(context, conversation_buffer, conversation_window, pr_threads_fixture, stub)
    local root, helpers, review = context.root, context.helpers, context.review
    local session, main_window, conversation = require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.views.conversation")

    dofile(root .. "/tests/lua/conversation_view_spec/cursor_and_rules.lua")({
        helpers = helpers,
        review = review,
        conversation_buffer = conversation_buffer,
        conversation_window = conversation_window,
        pr_threads_fixture = pr_threads_fixture,
        pending_threads_callbacks = stub.pending_callbacks,
        set_hold_threads = stub.set_holding,
        read_threads_calls = stub.read_calls,
    })

    dofile(root .. "/tests/lua/conversation_view_spec/mouse.lua")({
        helpers = helpers,
        main_window = main_window,
        review = review,
        session = session,
    })

    session.conversation_current()
    local quit_buffer = vim.api.nvim_win_get_buf(main_window.find(review))
    assert(vim.api.nvim_buf_is_valid(quit_buffer), "conversation reopened for q")
    vim.api.nvim_set_current_win(main_window.find(review))
    helpers.press_key("q")
    assert(not vim.api.nvim_buf_is_valid(quit_buffer) and vim.api.nvim_win_is_valid(review.panel.win))

    session.conversation_current()
    local close_buffer = vim.api.nvim_win_get_buf(main_window.find(review))
    conversation.close(review)
    assert(not vim.api.nvim_buf_is_valid(close_buffer), "close wipes conversation buffer")
end

return function(context)
    local helpers, review, conversation_buffer = context.helpers, context.review, context.conversation_buffer
    local pr_threads_fixture = create_pr_threads_fixture()
    local stub = stub_threads_request(review, pr_threads_fixture)
    local rendered_lines = assert_conversation_renders_threads_and_badges(context, conversation_buffer)

    local conversation_window = require("ava-review.views.main_window").find(review)
    vim.api.nvim_set_current_win(conversation_window)
    local other_message_line = helpers.find_line_number(rendered_lines, "Thanks for the fix")
    local own_message_line = helpers.find_line_number(rendered_lines, "Offline follow-up")
    local local_message_line = helpers.find_line_number(rendered_lines, "Local PR note")
    assert(other_message_line ~= nil and own_message_line ~= nil and local_message_line ~= nil)

    local sent_agent_threads = {}
    local original_agent_module = package.loaded["ava-review.agent"]
    package.loaded["ava-review.agent"] = {
        send = function(target_session, thread_id)
            sent_agent_threads[#sent_agent_threads + 1] = { session = target_session, thread_id = thread_id }
        end,
    }
    assert_non_own_github_message_actions(context, conversation_window, other_message_line, sent_agent_threads)
    assert_own_failed_github_message_actions(context, conversation_window, own_message_line)
    assert_local_reply_and_promote_actions(context, conversation_window, local_message_line)
    assert_local_send_react_and_delete_actions(context, conversation_window, local_message_line, sent_agent_threads)
    package.loaded["ava-review.agent"] = original_agent_module

    assert_local_badge_and_promoted_guard(context, conversation_buffer, conversation_window, rendered_lines, pr_threads_fixture)
    assert_stale_threads_guard(review, conversation_buffer, pr_threads_fixture, stub)
    assert_submodules_and_teardown(context, conversation_buffer, conversation_window, pr_threads_fixture, stub)
    stub.restore()
end

-- Cursor anchoring and rule width tests for the PR conversation view: the
-- cursor keeps its place when a refresh changes how many lines the cards above
-- it have, and a terminal that grows past the rules redraws them at the new
-- width (also when the buffer is shown again after growing while hidden),
-- while a shrink keeps them, since the window clips them anyway.
local function find_message_range(review, message_id)
    for _, message_range in ipairs(review.conversation.layout.message_ranges) do
        if message_range.message_id == message_id then
            return message_range
        end
    end
    return nil
end

local function find_fixture_message(pr_threads_fixture, message_id)
    for _, thread in ipairs(pr_threads_fixture) do
        for _, message in ipairs(thread.messages) do
            if message.id == message_id then
                return message
            end
        end
    end
    return nil
end

-- Refreshes with `message_id`'s body set to `body` and waits until the
-- painted card holds exactly that body: the header, a spacer, the body
-- lines, a trailing blank, and the bottom edge (no notes or reactions).
local function refresh_with_body(context, message_id, body)
    local conversation = require("ava-review.views.conversation")
    find_fixture_message(context.pr_threads_fixture, message_id).body = body
    conversation.refresh(context.review)
    local body_lines = vim.split(body, "\n", { plain = true })
    assert(vim.wait(3000, function()
        local message_range = find_message_range(context.review, message_id)
        local painted = vim.api.nvim_buf_get_lines(context.conversation_buffer, message_range.first + 1, message_range.last - 2, false)
        return vim.deep_equal(painted, body_lines)
    end), "the refreshed body is drawn: " .. message_id)
end

local function read_rule_extmark_width(conversation_buffer)
    local conversation_namespace = vim.api.nvim_get_namespaces()["ava-review-conversation"]
    assert(conversation_namespace ~= nil, "ava-review-conversation namespace exists")
    local extmarks = vim.api.nvim_buf_get_extmarks(conversation_buffer, conversation_namespace, 0, -1, { details = true })
    local detected_width = nil
    for _, extmark in ipairs(extmarks) do
        local details = extmark[4]
        local virtual_text = details and details.virt_text
        if (details.virt_text_pos == "eol" or details.virt_text_pos == "overlay") and virtual_text and virtual_text[1] then
            local rule_text = virtual_text[1][1]
            if type(rule_text) == "string" and rule_text:find("─", 1, true) ~= nil then
                local width = vim.fn.strchars(rule_text)
                if detected_width == nil then
                    detected_width = width
                else
                    assert(width == detected_width, ("inconsistent rule widths: %d vs %d"):format(width, detected_width))
                end
            end
        end
    end
    return detected_width
end

local function assert_cursor_anchoring_on_message_and_footer(context)
    local review, conversation_buffer, conversation_window = context.review, context.conversation_buffer, context.conversation_window
    local render_threads = require("ava-review.render.threads")
    local function read_cursor_line()
        return vim.api.nvim_win_get_cursor(conversation_window)[1]
    end

    local reply_body = find_fixture_message(context.pr_threads_fixture, "M_PR_REPLY").body
    local own_line = context.helpers.find_line_number(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "Offline follow-up")
    vim.api.nvim_win_set_cursor(conversation_window, { own_line, 0 })
    refresh_with_body(context, "M_PR_REPLY", reply_body .. "\n\nA second paragraph.\n\nA third paragraph.")
    assert(read_cursor_line() > own_line, "the cursor moved down with its message")
    assert(vim.api.nvim_buf_get_lines(conversation_buffer, read_cursor_line() - 1, read_cursor_line(), false)[1] == "Offline follow-up")
    assert(render_threads.find_message_at_line(review.conversation.layout, read_cursor_line()).message_id == "M_PR_OWN")

    vim.api.nvim_win_set_cursor(conversation_window, { find_message_range(review, "M_PR_REPLY").last + 1, 0 })
    refresh_with_body(context, "M_PR_REPLY", reply_body)
    assert(read_cursor_line() == find_message_range(review, "M_PR_REPLY").last + 1, "cursor stays on blank line after reply")

    vim.api.nvim_win_set_cursor(conversation_window, { vim.api.nvim_buf_line_count(conversation_buffer), 0 })
    refresh_with_body(context, "M_PR_REPLY", reply_body .. "\n\nOne more paragraph.")
    assert(read_cursor_line() == vim.api.nvim_buf_line_count(conversation_buffer), "cursor stays on footer")
    refresh_with_body(context, "M_PR_REPLY", reply_body)
end

local function assert_cursor_anchoring_on_appended_card(context)
    local review, conversation_window, pr_threads_fixture = context.review, context.conversation_window, context.pr_threads_fixture
    local conversation = require("ava-review.views.conversation")
    vim.api.nvim_win_set_cursor(conversation_window, { find_message_range(review, "M_PR_LOCAL").last + 1, 0 })
    pr_threads_fixture[#pr_threads_fixture + 1] = {
        id = "T_PR_NEW",
        origin = "github",
        anchor = { kind = "pr", side = "RIGHT" },
        state = "open",
        outdated = false,
        messages = {
            { id = "M_PR_NEW", author = "dana", body = "Appended card", created = "2026-11-20T03:00:00Z", updated = "2026-11-20T03:00:00Z", reactions = {} },
        },
    }
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return find_message_range(review, "M_PR_NEW") ~= nil
    end), "the appended card is drawn")
    assert(vim.api.nvim_win_get_cursor(conversation_window)[1] == find_message_range(review, "M_PR_LOCAL").last + 1)

    table.remove(pr_threads_fixture)
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return find_message_range(review, "M_PR_NEW") == nil
    end), "the appended card is gone again")
end

local function assert_rule_width_resize_and_hidden_refresh(context)
    local review, conversation_buffer, conversation_window = context.review, context.conversation_buffer, context.conversation_window
    local main_window, view_mode, conversation = require("ava-review.views.main_window"), require("ava-review.view_mode"), require("ava-review.views.conversation")

    -- Card text does not depend on the window width, so a window resize
    -- keeps the painted layout.
    local tick_before_win_resize = vim.api.nvim_buf_get_changedtick(conversation_buffer)
    vim.api.nvim_win_set_width(conversation_window, vim.api.nvim_win_get_width(conversation_window) - 4)
    vim.api.nvim_exec_autocmds("WinResized", {})
    assert(vim.api.nvim_buf_get_changedtick(conversation_buffer) == tick_before_win_resize, "a window resize does not repaint the cards")

    assert(read_rule_extmark_width(conversation_buffer) == vim.o.columns, "rendered rule extmarks match terminal width")
    local narrow_columns = vim.o.columns
    vim.o.columns = narrow_columns + 20
    vim.api.nvim_exec_autocmds("VimResized", {})
    assert(read_rule_extmark_width(conversation_buffer) == narrow_columns + 20, "VimResized redraws rendered rules at the new width")
    local tick_after_grow = vim.api.nvim_buf_get_changedtick(conversation_buffer)
    vim.o.columns = narrow_columns
    vim.api.nvim_exec_autocmds("VimResized", {})
    assert(vim.api.nvim_buf_get_changedtick(conversation_buffer) == tick_after_grow, "a terminal shrink does not repaint the buffer")
    assert(read_rule_extmark_width(conversation_buffer) == narrow_columns + 20, "a terminal shrink keeps the wider rendered rules")

    view_mode.set("unified")
    main_window.edit(review, conversation_window, "README.md", 1)
    local calls_while_hidden = context.read_threads_calls()
    conversation.refresh(review)
    assert(context.read_threads_calls() == calls_while_hidden, "refresh does nothing while conversation is hidden")

    vim.o.columns = narrow_columns + 40
    vim.api.nvim_exec_autocmds("VimResized", {})
    assert(read_rule_extmark_width(conversation_buffer) == narrow_columns + 20, "VimResized leaves a hidden buffer's rules alone")
    local first_held_index = #context.pending_threads_callbacks + 1
    context.set_hold_threads(true)
    vim.api.nvim_win_call(conversation_window, function()
        vim.cmd("buffer " .. conversation_buffer)
    end)
    assert(vim.wait(3000, function()
        return read_rule_extmark_width(conversation_buffer) == narrow_columns + 40
    end), "BufWinEnter redraws rendered rules at the new width")
    context.set_hold_threads(false)
    for held_index = first_held_index, #context.pending_threads_callbacks do
        context.pending_threads_callbacks[held_index](nil, { threads = vim.deepcopy(context.pr_threads_fixture) })
    end
    vim.o.columns = narrow_columns
end

return function(context)
    assert_cursor_anchoring_on_message_and_footer(context)
    assert_cursor_anchoring_on_appended_card(context)
    assert_rule_width_resize_and_hidden_refresh(context)
end

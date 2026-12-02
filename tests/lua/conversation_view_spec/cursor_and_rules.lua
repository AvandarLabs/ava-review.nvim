-- Cursor anchoring and rule width tests for the PR conversation view: the
-- cursor keeps its place when a refresh changes how many lines the cards above
-- it have, and a terminal that grows past the rules redraws them at the new
-- width (also when the buffer is shown again after growing while hidden),
-- while a shrink keeps them, since the window clips them anyway.
return function(context)
    local helpers = context.helpers
    local review = context.review
    local conversation_buf = context.conversation_buf
    local conversation_win = context.conversation_win
    local pr_threads_fixture = context.pr_threads_fixture
    local pending_threads_callbacks = context.pending_threads_callbacks
    local set_hold_threads = context.set_hold_threads
    local read_threads_calls = context.read_threads_calls
    local main_window = require("jpr.views.main_window")
    local view_mode = require("jpr.view_mode")
    local render_threads = require("jpr.render.threads")
    local conversation = require("jpr.views.conversation")

    local function find_message_range(message_id)
        for _, message_range in ipairs(review.conversation.layout.message_ranges) do
            if message_range.message_id == message_id then
                return message_range
            end
        end
        return nil
    end
    local function read_cursor_line()
        return vim.api.nvim_win_get_cursor(conversation_win)[1]
    end
    local function find_fixture_message(message_id)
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
    local function refresh_with_body(message_id, body)
        find_fixture_message(message_id).body = body
        conversation.refresh(review)
        local body_lines = vim.split(body, "\n", { plain = true })
        assert(vim.wait(3000, function()
            local message_range = find_message_range(message_id)
            local painted = vim.api.nvim_buf_get_lines(conversation_buf, message_range.first + 1, message_range.last - 2, false)
            return vim.deep_equal(painted, body_lines)
        end), "the refreshed body is drawn: " .. message_id)
    end

    -- A refresh that gives an earlier card more lines keeps the cursor on its
    -- message, so actions still resolve to the message under it.
    local reply_body = find_fixture_message("M_PR_REPLY").body
    local own_line = helpers.find_line_number(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "Offline follow-up")
    vim.api.nvim_win_set_cursor(conversation_win, { own_line, 0 })
    refresh_with_body("M_PR_REPLY", reply_body .. "\n\nA second paragraph.\n\nA third paragraph.")
    assert(read_cursor_line() > own_line, "the cursor moved down with its message")
    assert(
        vim.api.nvim_buf_get_lines(conversation_buf, read_cursor_line() - 1, read_cursor_line(), false)[1] == "Offline follow-up",
        "the cursor stays on its message across the relayout"
    )
    assert(
        render_threads.find_message_at_line(review.conversation.layout, read_cursor_line()).message_id == "M_PR_OWN",
        "the message under the cursor is still its message after the refresh"
    )

    -- Outside every message the cursor keeps its place: the blank line after a
    -- card follows that card, and the footer stays on the footer.
    vim.api.nvim_win_set_cursor(conversation_win, { find_message_range("M_PR_REPLY").last + 1, 0 })
    refresh_with_body("M_PR_REPLY", reply_body)
    assert(
        read_cursor_line() == find_message_range("M_PR_REPLY").last + 1,
        "the cursor stays on the blank line after the reply: " .. read_cursor_line()
    )
    vim.api.nvim_win_set_cursor(conversation_win, { vim.api.nvim_buf_line_count(conversation_buf), 0 })
    refresh_with_body("M_PR_REPLY", reply_body .. "\n\nOne more paragraph.")
    assert(read_cursor_line() == vim.api.nvim_buf_line_count(conversation_buf), "the cursor stays on the footer: " .. read_cursor_line())
    refresh_with_body("M_PR_REPLY", reply_body)

    -- The blank line under the last card follows that card when a new card is
    -- appended below it, rather than keeping its distance from the buffer end.
    vim.api.nvim_win_set_cursor(conversation_win, { find_message_range("M_PR_LOCAL").last + 1, 0 })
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
        return find_message_range("M_PR_NEW") ~= nil
    end), "the appended card is drawn")
    assert(
        read_cursor_line() == find_message_range("M_PR_LOCAL").last + 1,
        "the cursor stays on the blank line under its card: " .. read_cursor_line()
    )
    table.remove(pr_threads_fixture)
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return find_message_range("M_PR_NEW") == nil
    end), "the appended card is gone again")

    -- Card text no longer depends on the window width, so a window resize
    -- keeps the painted layout.
    local painted_layout = review.conversation.layout
    vim.api.nvim_win_set_width(conversation_win, vim.api.nvim_win_get_width(conversation_win) - 4)
    vim.api.nvim_exec_autocmds("WinResized", {})
    assert(review.conversation.layout == painted_layout, "a window resize does not relayout the cards")

    -- The rules run the terminal width, so a terminal that grows redraws them,
    -- and one that shrinks keeps them: the window clips the longer rules.
    assert(review.conversation.layout.rule_width == vim.o.columns, "the layout records the rule width")
    local narrow_columns = vim.o.columns
    vim.o.columns = narrow_columns + 20
    vim.api.nvim_exec_autocmds("VimResized", {})
    assert(review.conversation.layout.rule_width == narrow_columns + 20, "VimResized redraws the rules at the new width")
    local wide_layout = review.conversation.layout
    vim.o.columns = narrow_columns
    vim.api.nvim_exec_autocmds("VimResized", {})
    assert(review.conversation.layout == wide_layout, "a terminal shrink does not redraw the rules")

    -- M.refresh does NOT fetch or redraw when conversation buffer is hidden.
    view_mode.set("unified")
    main_window.edit(review, conversation_win, "README.md", 1)
    local calls_while_hidden = read_threads_calls()
    conversation.refresh(review)
    assert(read_threads_calls() == calls_while_hidden, "refresh does nothing while conversation is hidden")

    -- A terminal that grows while the buffer is hidden redraws nothing until
    -- the buffer is shown again outside show() (`:b`, `<C-^>`, `<C-o>`), which
    -- redraws the rules at the new width. Threads responses are held so a
    -- stray threadsChanged refresh cannot redraw instead.
    vim.o.columns = narrow_columns + 40
    vim.api.nvim_exec_autocmds("VimResized", {})
    assert(
        review.conversation.layout.rule_width == narrow_columns + 20,
        "VimResized leaves a hidden buffer's rules alone: " .. tostring(review.conversation.layout.rule_width)
    )
    local first_held_index = #pending_threads_callbacks + 1
    set_hold_threads(true)
    vim.api.nvim_win_call(conversation_win, function()
        vim.cmd("buffer " .. conversation_buf)
    end)
    assert(vim.wait(3000, function()
        return review.conversation.layout.rule_width == narrow_columns + 40
    end), "BufWinEnter redraws the rules at the new width: " .. tostring(review.conversation.layout.rule_width))
    set_hold_threads(false)
    for held_index = first_held_index, #pending_threads_callbacks do
        pending_threads_callbacks[held_index](nil, { threads = vim.deepcopy(pr_threads_fixture) })
    end
    vim.o.columns = narrow_columns
end

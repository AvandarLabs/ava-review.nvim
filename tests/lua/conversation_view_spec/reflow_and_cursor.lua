-- Reply reflow and cursor anchoring tests for the PR conversation view: a
-- resize reflows reply text, the cursor keeps its place across relayouts and
-- appended cards, and re-showing the buffer after a resize while hidden
-- reflows at the new width.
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
    local card_gutter = require("jpr.render.threads.card_gutter")

    local function find_message_range(message_id)
        for _, message_range in ipairs(review.conversation.layout.message_ranges) do
            if message_range.message_id == message_id then
                return message_range
            end
        end
        return nil
    end
    local function resize_text_width(text_width)
        vim.api.nvim_win_set_width(conversation_win, text_width + card_gutter.GUTTER_WIDTH)
        vim.api.nvim_exec_autocmds("WinResized", {})
    end
    local function read_cursor_line()
        return vim.api.nvim_win_get_cursor(conversation_win)[1]
    end
    local function assert_reply_fits(text_width)
        local reply_range = find_message_range("M_PR_REPLY")
        for _, line in ipairs(vim.api.nvim_buf_get_lines(conversation_buf, reply_range.first, reply_range.last, false)) do
            assert(not line:match("^%s"), "reply body lines carry no leading spaces: [" .. line .. "]")
            assert(
                vim.fn.strdisplaywidth(line) <= text_width - card_gutter.REPLY_INDENT,
                "reply body lines fit beside the reply indent: " .. line
            )
        end
    end

    -- Reply text is reflowed to the window width, a resize reflows it again,
    -- and the cursor stays on its message across the relayout.
    local narrow_width = review.conversation.layout.text_width
    assert(
        narrow_width == vim.api.nvim_win_get_width(conversation_win) - card_gutter.GUTTER_WIDTH,
        "the layout records the window text width: " .. tostring(narrow_width)
    )
    local narrow_range = find_message_range("M_PR_REPLY")
    assert_reply_fits(narrow_width)
    local own_line = helpers.find_line_number(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "Offline follow-up")
    vim.api.nvim_win_set_cursor(conversation_win, { own_line, 0 })
    resize_text_width(narrow_width + 10)
    local wide_width = vim.api.nvim_win_get_width(conversation_win) - card_gutter.GUTTER_WIDTH
    assert(wide_width > narrow_width, "the conversation window widened")
    assert(review.conversation.layout.text_width == wide_width, "WinResized reflows at the new width")
    local wide_range = find_message_range("M_PR_REPLY")
    assert(wide_range.last - wide_range.first < narrow_range.last - narrow_range.first, "a wider window gives the reply fewer lines")
    assert(
        vim.api.nvim_buf_get_lines(conversation_buf, read_cursor_line() - 1, read_cursor_line(), false)[1] == "Offline follow-up",
        "the cursor stays on its message across the relayout"
    )
    assert(
        render_threads.find_message_at_line(review.conversation.layout, read_cursor_line()).message_id == "M_PR_OWN",
        "the message under the cursor is still its message after the resize"
    )

    -- Outside every message the cursor keeps its place: the blank line after a
    -- card follows that card, and the footer stays on the footer.
    vim.api.nvim_win_set_cursor(conversation_win, { wide_range.last + 1, 0 })
    resize_text_width(narrow_width)
    assert(review.conversation.layout.text_width == narrow_width, "narrowing reflows back")
    assert(
        read_cursor_line() == find_message_range("M_PR_REPLY").last + 1,
        "the cursor stays on the blank line after the reply: " .. read_cursor_line()
    )
    resize_text_width(wide_width)
    vim.api.nvim_win_set_cursor(conversation_win, { vim.api.nvim_buf_line_count(conversation_buf), 0 })
    resize_text_width(narrow_width)
    assert(read_cursor_line() == vim.api.nvim_buf_line_count(conversation_buf), "the cursor stays on the footer: " .. read_cursor_line())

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

    -- M.refresh does NOT fetch or redraw when conversation buffer is hidden.
    local hidden_text_width = review.conversation.layout.text_width
    local hidden_reply_range = find_message_range("M_PR_REPLY")
    view_mode.set("unified")
    main_window.edit(review, conversation_win, "README.md", 1)
    local calls_while_hidden = read_threads_calls()
    conversation.refresh(review)
    assert(read_threads_calls() == calls_while_hidden, "refresh does nothing while conversation is hidden")

    -- Re-showing the buffer outside show() (`:b`, `<C-^>`, `<C-o>`) after a
    -- resize while hidden reflows the cached threads at the window's current
    -- width. Threads responses are held so a stray threadsChanged refresh cannot
    -- do the reflow instead. The resize matches the one above that is known to
    -- change the reply's line count.
    vim.api.nvim_win_set_width(conversation_win, hidden_text_width + card_gutter.GUTTER_WIDTH + 10)
    local reshown_width = vim.api.nvim_win_get_width(conversation_win) - card_gutter.GUTTER_WIDTH
    assert(reshown_width ~= hidden_text_width, "the hidden conversation's window was resized")
    local first_held_index = #pending_threads_callbacks + 1
    set_hold_threads(true)
    vim.api.nvim_win_call(conversation_win, function()
        vim.cmd("buffer " .. conversation_buf)
    end)
    assert(vim.wait(3000, function()
        return review.conversation.layout.text_width == reshown_width
    end), "BufWinEnter reflows at the new width: " .. tostring(review.conversation.layout.text_width))
    local reshown_reply_range = find_message_range("M_PR_REPLY")
    assert(
        reshown_reply_range.last - reshown_reply_range.first ~= hidden_reply_range.last - hidden_reply_range.first,
        "BufWinEnter changes the reply's line count"
    )
    assert_reply_fits(reshown_width)
    set_hold_threads(false)
    for held_index = first_held_index, #pending_threads_callbacks do
        pending_threads_callbacks[held_index](nil, { threads = vim.deepcopy(pr_threads_fixture) })
    end
end

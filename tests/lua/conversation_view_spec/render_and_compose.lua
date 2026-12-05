local function assert_no_session_errors_and_start_review(context)
    local session = require("ava-review.session")
    local errors = context.errors
    session.summary_current()
    assert(#errors == 1 and errors[1]:find("no pull request", 1, true), vim.inspect(errors))
    while #errors > 0 do
        table.remove(errors)
    end
    session.conversation_current()
    assert(#errors == 1 and errors[1]:find("no pull request", 1, true), vim.inspect(errors))
    while #errors > 0 do
        table.remove(errors)
    end

    session.start({ worktree = context.worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review.view.pr ~= nil
    end), "the review syncs")
    return review
end

local function assert_conversation_opens_and_renders_summary(context, review)
    local helpers, find_window = context.helpers, context.find_tab_window_by_buffer_name
    local session, main_window, view_mode = require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.view_mode")

    local editor_window = main_window.find(review)
    view_mode.set("split")
    main_window.edit(review, editor_window, "README.md", 1)
    assert(vim.wait(3000, function()
        return find_window(review.tab, "ava-review://base/7/README.md") ~= nil
    end), "split diff opens base_window before conversation")
    local base_window = find_window(review.tab, "ava-review://base/7/README.md")

    session.conversation_current()
    assert(not vim.api.nvim_win_is_valid(base_window), "conversation closes diff base_window")

    local conversation_buffer = vim.api.nvim_win_get_buf(editor_window)
    assert(vim.api.nvim_buf_get_name(conversation_buffer) == "ava-review://conversation/7")
    assert(vim.bo[conversation_buffer].buftype == "nofile" and vim.bo[conversation_buffer].filetype == "markdown" and vim.bo[conversation_buffer].modifiable == false)

    assert(vim.wait(3000, function()
        return table.concat(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "\n"):find("Overall looks clean!", 1, true) ~= nil
    end), "conversation loads PR comment")

    local conversation_lines = vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false)
    local conversation_text = table.concat(conversation_lines, "\n")
    for _, expected in ipairs({ "#7 Fix the widget", "@alice · fix/widget -> main", "1 file changed · +2 -1 · 0/1 viewed", "Fixes widget crash.", "Includes regression test." }) do
        assert(conversation_text:find(expected, 1, true) ~= nil, conversation_text)
    end
    assert(conversation_text:find("\r", 1, true) == nil and conversation_text:find("nit: rename this", 1, true) == nil and conversation_text:find("____", 1, true) == nil)
    assert(conversation_lines[helpers.find_line_number(conversation_lines, "Overall looks clean!")] == "Overall looks clean!")
    assert(helpers.find_line_number(conversation_lines, "@alice · 2026-11-20T00:00:00Z") ~= nil)
    assert(vim.wo[editor_window].statuscolumn == require("ava-review.views.conversation.gutter").STATUSCOLUMN)

    local conversation_start = helpers.find_line_number(conversation_lines, "Conversation (1 comments)")
    assert(type(conversation_start) == "number" and conversation_start > 1 and vim.api.nvim_win_get_cursor(editor_window)[1] == conversation_start)
    local conversation_topline = vim.api.nvim_win_call(editor_window, function()
        return vim.fn.winsaveview().topline
    end)
    assert(conversation_topline <= conversation_start and conversation_topline >= 1)
    return editor_window, conversation_buffer, conversation_start
end

local function assert_summary_navigation_and_readonly_refresh(context, review, editor_window, conversation_buffer, conversation_start)
    local helpers, errors = context.helpers, context.errors
    local session, conversation = require("ava-review.session"), require("ava-review.views.conversation")

    session.summary_current()
    assert(vim.api.nvim_win_get_buf(editor_window) == conversation_buffer, "summary_current reuses the same buffer")
    assert(vim.wait(3000, function()
        return vim.api.nvim_win_get_cursor(editor_window)[1] == 1
    end), "summary_current moves cursor to line 1")
    local summary_topline = vim.api.nvim_win_call(editor_window, function()
        return vim.fn.winsaveview().topline
    end)
    assert(summary_topline == 1, "summary_current scrolls topline to 1: " .. tostring(summary_topline))

    local errors_before_summary_keys = #errors
    for _, key in ipairs({ "e", "d", "r", "p", "s", "+" }) do
        helpers.press_key(key)
    end
    assert(#errors == errors_before_summary_keys, "message actions on summary line do not error: " .. vim.inspect(errors))

    review.is_read_only = true
    session.conversation_current()
    assert(vim.api.nvim_win_get_cursor(editor_window)[1] == conversation_start, "read-only cached conversation_current jumps to conversation_start")
    session.summary_current()
    assert(vim.api.nvim_win_get_cursor(editor_window)[1] == 1, "read-only cached summary_current jumps to line 1")
    review.is_read_only = false

    vim.api.nvim_win_set_cursor(editor_window, { 3, 0 })
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return vim.api.nvim_win_get_cursor(editor_window)[1] == 3
    end), "refresh preserves cursor line")
end

local function assert_blank_body_local_mode_and_window_options(context, review, conversation_buffer)
    local find_window = context.find_tab_window_by_buffer_name
    local session, main_window, conversation = require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.views.conversation")

    local saved_pr = review.view.pr
    review.view.pr = vim.tbl_extend("force", vim.deepcopy(saved_pr), { body = "   \r\n  " })
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return table.concat(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "\n"):find("(no PR description)", 1, true) ~= nil
    end), "blank PR body renders fallback hint")

    review.mode, review.branch, review.view.pr = "local", "feat/local-x", nil
    review.view.localContext = { branch = "feat/local-x", baseRef = "main" }
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        local text = table.concat(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "\n")
        return text:find("LOCAL feat/local-x vs main", 1, true) ~= nil and text:find("run :AvaReview sync once a PR is open", 1, true) ~= nil and text:find("Local Notes", 1, true) ~= nil
    end), "unlinked local mode renders local diff summary and Local Notes")

    review.mode, review.branch, review.view.pr, review.view.localContext = "pr", nil, saved_pr, nil
    conversation.refresh(review)
    assert(vim.wait(3000, function()
        return table.concat(vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false), "\n"):find("Fixes widget crash.", 1, true) ~= nil
    end), "restored PR summary")

    require("ava-review.views.stream").show(review, { focus = true })
    assert(vim.wait(3000, function()
        return find_window(review.tab, "ava-review://stream/7/base") ~= nil
    end), "split stream opens left_window")
    local stream_left_window = find_window(review.tab, "ava-review://stream/7/base")
    session.conversation_current()
    assert(not vim.api.nvim_win_is_valid(stream_left_window) and vim.api.nvim_win_get_buf(main_window.find(review)) == conversation_buffer)

    local conversation_gutter, card_window = require("ava-review.views.conversation.gutter"), main_window.find(review)
    assert(vim.wo[card_window].statuscolumn == conversation_gutter.STATUSCOLUMN)
    main_window.edit(review, card_window, "README.md", 1)
    assert(vim.wait(3000, function()
        return find_window(review.tab, "ava-review://base/7/README.md") ~= nil
    end), "README.md reopens with its split diff")
    assert(vim.wo[card_window].statuscolumn == "" and vim.wo[card_window].showbreak ~= "NONE" and not vim.wo[card_window].linebreak)
    session.conversation_current()
    assert(vim.wo[main_window.find(review)].statuscolumn == conversation_gutter.STATUSCOLUMN)
end

local function submit_conversation_compose(context, review, trigger_key, body, should_toggle_local)
    local helpers, log, main_window = context.helpers, context.log, require("ava-review.views.main_window")
    local comments_before = #helpers.read_requests(log, "comment")
    vim.api.nvim_set_current_win(main_window.find(review))
    helpers.press_key(trigger_key)
    local compose_window = helpers.find_floating_window("PR Conversation")
    assert(compose_window ~= nil and vim.api.nvim_win_is_valid(compose_window), "compose opens on " .. trigger_key)
    if should_toggle_local then
        helpers.press_key("<C-g>")
        assert(helpers.window_title(compose_window) == " [local] PR Conversation ")
    end
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(compose_window), 0, -1, false, { body })
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "comment") == comments_before + 1
    end), "PR comment RPC sent for " .. trigger_key)
    return helpers.read_requests(log, "comment")[comments_before + 1].params
end

local function assert_conversation_compose_and_toggle(context, review)
    local sent_pr_comment = submit_conversation_compose(context, review, "c", "Ship it!", false)
    assert(vim.deep_equal(sent_pr_comment.anchor, { kind = "pr", side = "RIGHT" }) and sent_pr_comment.body == "Ship it!")

    local sent_gc_comment = submit_conversation_compose(context, review, "gc", "From gc", false)
    assert(vim.deep_equal(sent_gc_comment.anchor, { kind = "pr", side = "RIGHT" }) and sent_gc_comment.body == "From gc")

    review.compose_destination = nil
    local sent_local_pr_comment = submit_conversation_compose(context, review, "c", "Local PR thought", true)
    assert(
        vim.deep_equal(sent_local_pr_comment.anchor, { kind = "pr", side = "RIGHT" })
            and sent_local_pr_comment.body == "Local PR thought"
            and sent_local_pr_comment.origin == "local"
    )
    review.compose_destination = nil
end

return function(context)
    local review = assert_no_session_errors_and_start_review(context)
    local editor_window, conversation_buffer, conversation_start = assert_conversation_opens_and_renders_summary(context, review)
    assert_summary_navigation_and_readonly_refresh(context, review, editor_window, conversation_buffer, conversation_start)
    assert_blank_body_local_mode_and_window_options(context, review, conversation_buffer)
    assert_conversation_compose_and_toggle(context, review)

    context.review = review
    context.conversation_buffer = conversation_buffer
end

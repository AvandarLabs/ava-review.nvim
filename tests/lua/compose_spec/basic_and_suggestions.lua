-- Compose specs: open_new, empty/valid submit, cancel/confirm/wipe, and suggestion fences.
local function test_compose_title_builders_emit_short_mode_badges(line_anchor)
    local editor = require("ava-review.comments.compose.editor")
    local file_anchor = { file = "README.md", kind = "file", side = "RIGHT" }
    local range_anchor = { file = "README.md", kind = "range", side = "RIGHT", start = 1, ["end"] = 3 }
    local pr_anchor = { kind = "pr", side = "RIGHT" }
    local cases = {
        { editor.build_badge_from_origin("github"), "[github]", "github origin formats as [github]" },
        { editor.build_badge_from_origin("local"), "[local]", "local origin formats as [local]" },
        { editor.build_badge_from_origin(nil), "[github]", "nil origin defaults to [github]" },
        { editor.build_title_from_anchor(line_anchor, "github"), "[github] README.md:2", "line github title" },
        { editor.build_title_from_anchor(line_anchor, "local"), "[local] README.md:2", "line local title" },
        { editor.build_title_from_anchor(file_anchor, "github"), "[github] README.md", "file github title" },
        { editor.build_title_from_anchor(range_anchor, "local"), "[local] README.md:1-3", "range local title" },
        { editor.build_title_from_anchor(pr_anchor, "github"), "[github] PR Conversation", "PR github title" },
        { editor.build_title_from_anchor(pr_anchor, "local"), "[local] PR Conversation", "PR local title" },
        { editor.build_reply_title_from_origin("github"), "[github] Reply", "github reply title" },
        { editor.build_reply_title_from_origin("local"), "[local] Reply", "local reply title" },
        { editor.build_edit_title_from_origin("github"), "[github] Edit", "github edit title" },
        { editor.build_edit_title_from_origin("local"), "[local] Edit", "local edit title" },
        { editor.build_promote_title_from_anchor(line_anchor), "[github] Promote · README.md:2", "line promote title" },
        { editor.build_promote_title_from_anchor(pr_anchor), "[github] Promote · PR Conversation", "PR promote title" },
    }
    for _, case in ipairs(cases) do
        local actual, expected, claim = case[1], case[2], case[3]
        assert(actual == expected, ("%s: expected %q, got %q"):format(claim, expected, tostring(actual)))
    end
end

local function test_open_new_and_submit_behavior(context)
    local compose, helpers, review = context.compose, context.helpers, context.review
    local log, line_anchor, find_compose_window = context.log, context.line_anchor, context.find_compose_window

    compose.open_new(review, line_anchor, { suggest = false })
    local compose_window = find_compose_window()
    assert(compose_window ~= nil and vim.api.nvim_win_is_valid(compose_window), "compose window opened")
    local compose_buffer = vim.api.nvim_win_get_buf(compose_window)
    local code_window_config = vim.api.nvim_win_get_config(compose_window)
    assert(code_window_config.relative == "editor", "compose window is floating over editor")
    assert(
        vim.deep_equal(code_window_config.border, { "╭", "─", "╮", "│", "╯", "─", "╰", "│" }),
        "compose window has rounded border: " .. vim.inspect(code_window_config.border)
    )
    assert(helpers.window_title(compose_window) == " [github] README.md:2 ", helpers.window_title(compose_window))
    assert(vim.bo[compose_buffer].buftype == "nofile", "compose buftype is nofile")
    assert(vim.bo[compose_buffer].filetype == "markdown", "compose filetype is markdown")
    assert(vim.bo[compose_buffer].omnifunc == "v:lua.require'ava-review.comments.mentions'.omnifunc", "compose sets omnifunc")

    context.captured.errors = {}
    local comments_before = #helpers.read_requests(log, "comment")
    vim.api.nvim_buf_set_lines(compose_buffer, 0, -1, false, { "   ", "\t" })
    helpers.press_key("<C-s>")
    assert(#context.captured.errors == 1 and context.captured.errors[1]:find("empty", 1, true) ~= nil, vim.inspect(context.captured.errors))
    assert(vim.api.nvim_win_is_valid(compose_window), "empty submit keeps compose window open")
    assert(#helpers.read_requests(log, "comment") == comments_before, "empty submit sends no RPC")

    vim.api.nvim_buf_set_lines(compose_buffer, 0, -1, false, { "Looks good", "Second line" })
    helpers.press_key("<C-s>")
    assert(not vim.api.nvim_win_is_valid(compose_window), "<C-s> closes compose window")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "comment") == comments_before + 1
    end), "comment RPC sent")
    local sent_comment = helpers.read_requests(log, "comment")[comments_before + 1].params
    assert(vim.deep_equal(sent_comment.anchor, line_anchor), vim.inspect(sent_comment))
    assert(sent_comment.body == "Looks good\nSecond line", vim.inspect(sent_comment))
    assert(sent_comment.origin == "github", vim.inspect(sent_comment))
end

local function test_cancel_confirm_and_wipeout(context)
    local compose, helpers, review = context.compose, context.helpers, context.review
    local line_anchor, find_compose_window = context.line_anchor, context.find_compose_window

    compose.open_new(review, { kind = "pr", side = "RIGHT" }, { suggest = false })
    local pr_compose_window = find_compose_window()
    assert(pr_compose_window ~= nil, "PR compose window opened")
    assert(helpers.window_title(pr_compose_window) == " [github] PR Conversation ", helpers.window_title(pr_compose_window))

    local original_confirm = vim.fn.confirm
    local confirm_call_count = 0
    vim.fn.confirm = function()
        confirm_call_count = confirm_call_count + 1
        return 2
    end
    helpers.press_key("q")
    assert(confirm_call_count == 0 and not vim.api.nvim_win_is_valid(pr_compose_window), "unmodified q closes without confirm")

    compose.open_new(review, line_anchor, { suggest = false })
    local escape_compose_window = find_compose_window()
    helpers.press_key("<Esc>")
    assert(confirm_call_count == 0 and not vim.api.nvim_win_is_valid(escape_compose_window), "unmodified <Esc> closes without confirm")

    compose.open_new(review, line_anchor, { suggest = false })
    local modified_window = find_compose_window()
    local modified_buffer = vim.api.nvim_win_get_buf(modified_window)
    vim.api.nvim_buf_set_lines(modified_buffer, 0, -1, false, { "unsaved edit" })
    helpers.press_key("q")
    assert(confirm_call_count == 1 and vim.api.nvim_win_is_valid(modified_window), "modified q calls confirm and cancel keeps open")

    vim.fn.confirm = function()
        confirm_call_count = confirm_call_count + 1
        return 1
    end
    helpers.press_key("q")
    assert(confirm_call_count == 2 and not vim.api.nvim_win_is_valid(modified_window), "discard confirm closes compose window")
    vim.fn.confirm = original_confirm

    compose.open_new(review, line_anchor, { suggest = false })
    local wipe_window = find_compose_window()
    local wipe_buffer = vim.api.nvim_win_get_buf(wipe_window)
    vim.api.nvim_win_close(wipe_window, true)
    assert(not vim.api.nvim_win_is_valid(wipe_window), "direct close closes compose window")
    assert(not vim.api.nvim_buf_is_valid(wipe_buffer), "closed compose buffer wiped")
end

local function test_suggestion_fence_and_stale_callback(context)
    local compose, helpers, review = context.compose, context.helpers, context.review
    local log, line_anchor, find_compose_window = context.log, context.line_anchor, context.find_compose_window

    compose.open_new(review, line_anchor, { suggest = true })
    assert(vim.wait(3000, function()
        return find_compose_window() ~= nil
    end), "suggest compose opens after anchoredLines")
    local suggest_window = find_compose_window()
    local suggest_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(suggest_window), 0, -1, false)
    assert(table.concat(suggest_lines, "\n") == "```suggestion\nnew\n```", vim.inspect(suggest_lines))
    compose.close(review)

    compose.open_new(review, line_anchor, { suggest = false })
    local fence_window = find_compose_window()
    local fence_buffer = vim.api.nvim_win_get_buf(fence_window)
    vim.api.nvim_buf_set_lines(fence_buffer, 0, -1, false, { "Try this:" })
    vim.api.nvim_win_set_cursor(fence_window, { 1, 9 })
    local anchored_before = #helpers.read_requests(log, "anchoredLines")
    helpers.press_key("A<C-g>s<Esc>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "anchoredLines") == anchored_before + 1
            and #vim.api.nvim_buf_get_lines(fence_buffer, 0, -1, false) >= 4
    end), "<C-g>s inserts suggestion fence at cursor")
    assert(table.concat(vim.api.nvim_buf_get_lines(fence_buffer, 0, -1, false), "\n") == "Try this:\n```suggestion\nnew\n```")
    compose.close(review)

    local pending_anchored_callback
    review.client.request = function(client_self, method, params, callback)
        if method == "anchoredLines" then
            pending_anchored_callback = callback
            return
        end
        return context.original_client_request(client_self, method, params, callback)
    end
    compose.open_new(review, line_anchor, { suggest = true })
    assert(pending_anchored_callback ~= nil, "anchoredLines callback captured")
    compose.close(review)
    pending_anchored_callback(nil, { text = "stale" })
    assert(find_compose_window() == nil, "stale anchoredLines does not open compose window after close")
    review.client.request = context.original_client_request
end

return function(context)
    test_compose_title_builders_emit_short_mode_badges(context.line_anchor)
    test_open_new_and_submit_behavior(context)
    test_cancel_confirm_and_wipeout(context)
    test_suggestion_fence_and_stale_callback(context)
end

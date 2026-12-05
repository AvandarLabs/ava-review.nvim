local session = require("ava-review.session")
local main_window = require("ava-review.views.main_window")
local submit_view = require("ava-review.views.submit")

local PREVIEW_OWN_EMPTY = {
    draftCount = 0,
    drafts = {},
    canApproveOrRequestChanges = false,
    blockedReason = nil,
}

local function install_mock_client(review, mock_state, original_request)
    review.client.request = function(client_self, method, params, callback)
        if method == "submitPreview" then
            if mock_state.hold_preview_callback == true then
                mock_state.hold_preview_callback = callback
                return
            end
            local preview_copy = vim.deepcopy(mock_state.preview)
            vim.schedule(function() callback(nil, preview_copy) end)
            return
        elseif method == "submitReview" then
            mock_state.submit_calls = mock_state.submit_calls + 1
            if mock_state.hold_submit_callback == true then
                mock_state.hold_submit_callback = callback
                return
            end
            if mock_state.submit_error then
                local submit_error = mock_state.submit_error
                vim.schedule(function() callback(submit_error, nil) end)
                return
            end
        end
        return original_request(client_self, method, params, callback)
    end
end

local function clear_table(items)
    while #items > 0 do
        table.remove(items)
    end
end

local function test_stale_preview_and_blocked_own_pr_restrictions(context, mock_state)
    local review = context.review
    local helpers = context.helpers
    mock_state.hold_preview_callback = true
    submit_view.open(review)
    local stale_callback = mock_state.hold_preview_callback
    assert(type(stale_callback) == "function", "captured first submitPreview callback")
    submit_view.close(review)
    stale_callback(nil, PREVIEW_OWN_EMPTY)
    assert(context.find_submit_window() == nil, "stale submitPreview callback after close does not open modal")
    mock_state.hold_preview_callback = nil

    mock_state.preview = {
        draftCount = 1,
        drafts = { { threadId = "T1", messageId = "M1", anchor = { file = "README.md", kind = "line", start = 1, ["end"] = 1 }, snippet = "hi" } },
        canApproveOrRequestChanges = false,
        blockedReason = "1 comment is still sending",
    }
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "blocked modal opens")
    local blocked_window = context.find_submit_window()

    clear_table(context.infos)
    helpers.press_key("2")
    assert(helpers.find_line_number(context.get_window_lines(blocked_window), "  [x] 1. Comment") ~= nil, "2 ignored")
    assert(#context.infos == 1 and context.infos[1]:find("own PR", 1, true) ~= nil, vim.inspect(context.infos))
    clear_table(context.infos)
    helpers.press_key("3")
    assert(helpers.find_line_number(context.get_window_lines(blocked_window), "  [x] 1. Comment") ~= nil, "3 ignored")
    assert(#context.infos == 1 and context.infos[1]:find("own PR", 1, true) ~= nil, vim.inspect(context.infos))

    clear_table(context.errors)
    local calls_before_blocked = mock_state.submit_calls
    helpers.press_key("<C-s>")
    assert(#context.errors == 1 and context.errors[1] == "1 comment is still sending", vim.inspect(context.errors))
    assert(mock_state.submit_calls == calls_before_blocked, "blocked <C-s> sends no RPC")

    clear_table(context.errors)
    vim.api.nvim_win_set_cursor(blocked_window, { 1, 0 })
    helpers.press_key("<CR>")
    assert(#context.errors == 1 and context.errors[1] == "1 comment is still sending", vim.inspect(context.errors))
    assert(mock_state.submit_calls == calls_before_blocked, "blocked non-draft <CR> sends no RPC")
    submit_view.close(review)
end

local function test_empty_comment_rejection_and_pr_draft_navigation(context, mock_state)
    local review = context.review
    local helpers = context.helpers
    mock_state.preview = PREVIEW_OWN_EMPTY
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "empty own-PR modal opens")
    helpers.press_key("e")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(context.find_summary_editor_window()), 0, -1, false, { "   ", "\t" })
    helpers.press_key("<C-s>")
    clear_table(context.errors)
    local calls_before_empty = mock_state.submit_calls
    helpers.press_key("<C-s>")
    assert(#context.errors == 1 and context.errors[1]:find("summary body", 1, true) ~= nil, vim.inspect(context.errors))
    assert(mock_state.submit_calls == calls_before_empty, "empty COMMENT review sends no RPC")
    submit_view.close(review)

    mock_state.preview = {
        draftCount = 1,
        drafts = { { threadId = "T_PR", messageId = "M_PR", anchor = { kind = "pr", side = "RIGHT" }, snippet = "overall" } },
        canApproveOrRequestChanges = true,
        blockedReason = nil,
    }
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "PR-draft modal opens")
    local pr_modal_window = context.find_submit_window()
    local pr_row = helpers.find_line_number(context.get_window_lines(pr_modal_window), "PR: overall")
    vim.api.nvim_win_set_cursor(pr_modal_window, { pr_row, 0 })
    helpers.press_key("<CR>")
    assert(not vim.api.nvim_win_is_valid(pr_modal_window), "PR-draft <CR> closes modal")
    local conversation_buffer = vim.api.nvim_win_get_buf(main_window.find(review))
    assert(vim.api.nvim_buf_get_name(conversation_buffer) == "ava-review://conversation/7", vim.api.nvim_buf_get_name(conversation_buffer))
    return calls_before_empty
end

local function open_approve_modal_with_summary(context, mock_state)
    local helpers = context.helpers
    mock_state.preview = {
        draftCount = 1,
        drafts = { { threadId = "T1", messageId = "M1", anchor = { file = "README.md", kind = "line", start = 2, ["end"] = 2 }, snippet = "nit" } },
        canApproveOrRequestChanges = true,
        blockedReason = nil,
    }
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "modal opens for retry test")
    local retry_modal_window = context.find_submit_window()
    helpers.press_key("2")
    helpers.press_key("e")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(context.find_summary_editor_window()), 0, -1, false, { "Ship it!" })
    helpers.press_key("<C-s>")
    return retry_modal_window
end

local function test_submit_confirmation_error_and_retry(context, mock_state, original_request, calls_before_empty)
    local review = context.review
    local helpers = context.helpers
    local retry_modal_window = open_approve_modal_with_summary(context, mock_state)

    mock_state.submit_error = { code = -32000, message = "GitHub rejected submit" }
    clear_table(context.errors)
    helpers.press_key("<C-s>")
    local confirm_window = context.find_submit_confirm_window()
    assert(confirm_window ~= nil and vim.api.nvim_win_is_valid(confirm_window), "<C-s> opens confirmation modal")
    local confirm_text = table.concat(context.get_window_lines(confirm_window), "\n")
    assert(confirm_text:find("Submit Approve review with 1 draft comment and a summary to GitHub?", 1, true) ~= nil, confirm_text)
    assert(mock_state.submit_calls == calls_before_empty, "opening confirmation sends no submitReview RPC yet")

    helpers.press_key("q")
    assert(context.find_submit_confirm_window() == nil and vim.api.nvim_get_current_win() == retry_modal_window, "q cancels confirm")
    assert(helpers.find_line_number(context.get_window_lines(retry_modal_window), "  Ship it!") ~= nil, "summary preserved")
    assert(mock_state.submit_calls == calls_before_empty, "canceled confirmation sends no submitReview RPC")

    helpers.press_key("<C-s>")
    assert(context.find_submit_confirm_window() ~= nil, "reopened submit confirmation modal")
    helpers.press_key("<CR>")
    assert(vim.wait(3000, function() return #context.errors == 1 end), "submitReview error reported")
    assert(context.errors[1]:find("GitHub rejected submit", 1, true) ~= nil, vim.inspect(context.errors))
    assert(vim.api.nvim_win_is_valid(retry_modal_window), "modal stays open after submitReview error")
    assert(helpers.find_line_number(context.get_window_lines(retry_modal_window), "  Ship it!") ~= nil, "summary preserved")

    mock_state.submit_error = nil
    review.client.request = original_request
    local real_submits_before = #helpers.read_requests(context.log, "submitReview")
    helpers.press_key("<C-s>")
    assert(context.find_submit_confirm_window() ~= nil, "retry opens submit confirmation modal")
    helpers.press_key("<CR>")
    assert(vim.wait(3000, function()
        return not vim.api.nvim_win_is_valid(retry_modal_window) and #helpers.read_requests(context.log, "submitReview") == real_submits_before + 1
    end), "retry submitReview succeeds and closes modal")
    local sent_submit = helpers.read_requests(context.log, "submitReview")[real_submits_before + 1].params
    assert(sent_submit.event == "APPROVE" and sent_submit.body == "Ship it!", vim.inspect(sent_submit))
end

local function test_close_with_confirmation_and_inflight_guards(context, mock_state, original_request)
    local review = context.review
    local helpers = context.helpers
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "modal opens for close-with-confirm")
    local close_confirm_modal_window = context.find_submit_window()
    local submits_before_close = #helpers.read_requests(context.log, "submitReview")
    helpers.press_key("<C-s>")
    assert(context.find_submit_confirm_window() ~= nil, "confirmation open before M.close")
    vim.api.nvim_set_current_win(close_confirm_modal_window)
    helpers.press_key("2")
    helpers.press_key("e")
    assert(
        helpers.find_line_number(context.get_window_lines(close_confirm_modal_window), "  [x] 1. Comment") ~= nil,
        "cannot mutate review event while confirmation is open"
    )
    assert(context.find_summary_editor_window() == nil, "cannot open summary editor while confirmation is open")
    submit_view.close(review)
    assert(not vim.api.nvim_win_is_valid(close_confirm_modal_window), "M.close closes Submit Review")
    assert(context.find_submit_confirm_window() == nil, "M.close also closes open confirmation modal")
    assert(#helpers.read_requests(context.log, "submitReview") == submits_before_close, "M.close never triggers submitReview")

    install_mock_client(review, mock_state, original_request)
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "modal opens for in-flight guard")
    local inflight_modal_window = context.find_submit_window()
    mock_state.hold_submit_callback = true
    local calls_before_inflight = mock_state.submit_calls
    vim.api.nvim_win_set_cursor(inflight_modal_window, { 1, 0 })
    helpers.press_key("<CR>")
    assert(context.find_submit_confirm_window() ~= nil, "non-draft <CR> opens confirmation modal")
    helpers.press_key("<CR>")
    helpers.press_key("<C-s>")
    helpers.press_key("e")
    assert(mock_state.submit_calls == calls_before_inflight + 1, "in-flight guard suppresses duplicate submitReview")
    assert(context.find_summary_editor_window() == nil, "in-flight guard suppresses summary editor while submitting")
    mock_state.hold_submit_callback(nil, review.view)
    assert(not vim.api.nvim_win_is_valid(inflight_modal_window), "completing pending submitReview closes modal")
    mock_state.hold_submit_callback = nil
    review.client.request = original_request
end

local function test_mouse_event_summary_footer_and_draft_clicks(context)
    local helpers = context.helpers
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "modal opens for mouse test")
    local submit_modal_window = context.find_submit_window()
    local lines = context.get_window_lines(submit_modal_window)

    local approve_line = helpers.find_line_number(lines, "  [ ] 2. Approve")
    assert(approve_line ~= nil, "found Approve line")
    vim.fn.getmousepos = function() return { winid = submit_modal_window, line = approve_line, column = 5 } end
    helpers.press_key("<LeftMouse>")
    assert(helpers.find_line_number(context.get_window_lines(submit_modal_window), "  [x] 2. Approve") ~= nil, "click Approve")

    local summary_line = helpers.find_line_number(context.get_window_lines(submit_modal_window), "Summary Body")
    assert(summary_line ~= nil, "found Summary Body line")
    vim.fn.getmousepos = function() return { winid = submit_modal_window, line = summary_line, column = 4 } end
    helpers.press_key("<LeftMouse>")
    assert(context.find_summary_editor_window() ~= nil, "clicking Summary Body opens summary editor")
    helpers.press_key("q")
    assert(context.find_summary_editor_window() == nil and vim.api.nvim_get_current_win() == submit_modal_window, "editor closed")

    lines = context.get_window_lines(submit_modal_window)
    local submit_column = lines[#lines]:find("[<C-s>] submit", 1, true)
    assert(submit_column ~= nil, "found [<C-s>] submit footer token")
    vim.fn.getmousepos = function() return { winid = submit_modal_window, line = #lines, column = submit_column + 2 } end
    helpers.press_key("<LeftMouse>")
    assert(context.find_submit_confirm_window() ~= nil, "clicking [<C-s>] submit opens confirmation dialog")
    helpers.press_key("q")
    assert(context.find_submit_confirm_window() == nil and vim.api.nvim_get_current_win() == submit_modal_window, "confirm closed")

    local draft_line = helpers.find_line_number(context.get_window_lines(submit_modal_window), "README.md:2:")
    assert(draft_line ~= nil, "found draft row")
    vim.fn.getmousepos = function() return { winid = submit_modal_window, line = draft_line, column = 6 } end
    helpers.press_key("<LeftMouse>")
    assert(not vim.api.nvim_win_is_valid(submit_modal_window), "clicking draft row closes submit modal")
    assert(vim.api.nvim_buf_get_name(0):sub(-9) == "README.md", "clicking draft row opens draft file")
end

local function test_mouse_own_pr_cancel_and_outside_close(context, original_request)
    local review = context.review
    local helpers = context.helpers
    review.client.request = function(client_self, method, params, callback)
        if method == "submitPreview" then
            vim.schedule(function()
                callback(nil, { draftCount = 0, drafts = {}, canApproveOrRequestChanges = false })
            end)
            return
        end
        return original_request(client_self, method, params, callback)
    end
    clear_table(context.infos)
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "own-PR modal opens")
    local own_window = context.find_submit_window()
    local own_approve_line = helpers.find_line_number(context.get_window_lines(own_window), "2. Approve")
    vim.fn.getmousepos = function() return { winid = own_window, line = own_approve_line, column = 5 } end
    helpers.press_key("<LeftMouse>")
    assert(helpers.find_line_number(context.get_window_lines(own_window), "  [x] 1. Comment") ~= nil, "own-PR keeps COMMENT")
    assert(#context.infos >= 1 and context.infos[#context.infos]:find("own PR", 1, true) ~= nil, "own-PR emits notice")

    local own_lines = context.get_window_lines(own_window)
    local cancel_column = own_lines[#own_lines]:find("[q] cancel", 1, true)
    vim.fn.getmousepos = function() return { winid = own_window, line = #own_lines, column = cancel_column + 1 } end
    helpers.press_key("<LeftMouse>")
    assert(not vim.api.nvim_win_is_valid(own_window), "clicking [q] cancel closes modal")

    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "modal opens for outside-click close")
    local outside_modal_window = context.find_submit_window()
    vim.fn.getmousepos = function() return { winid = 999999, line = 1, column = 1 } end
    helpers.press_key("<LeftMouse>")
    assert(not vim.api.nvim_win_is_valid(outside_modal_window), "clicking outside submit modal closes it")
end

return function(context)
    local review = context.review
    local original_request = review.client.request
    local mock_state = { submit_calls = 0 }
    install_mock_client(review, mock_state, original_request)

    test_stale_preview_and_blocked_own_pr_restrictions(context, mock_state)
    local calls_before_empty = test_empty_comment_rejection_and_pr_draft_navigation(context, mock_state)
    test_submit_confirmation_error_and_retry(context, mock_state, original_request, calls_before_empty)
    test_close_with_confirmation_and_inflight_guards(context, mock_state, original_request)

    local original_getmousepos = vim.fn.getmousepos
    local is_submit_mouse_ok, submit_mouse_error = pcall(function()
        test_mouse_event_summary_footer_and_draft_clicks(context)
        test_mouse_own_pr_cancel_and_outside_close(context, original_request)
    end)
    vim.fn.getmousepos = original_getmousepos
    review.client.request = original_request
    assert(is_submit_mouse_ok, tostring(submit_mouse_error))
end

-- Compose specs: open_reply, open_edit, destination toggles, open_promote, and local-only lock.
local function count_open_floating_windows()
    local floating_count = 0
    for _, window_id in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_config(window_id).relative ~= "" then
            floating_count = floating_count + 1
        end
    end
    return floating_count
end

local function test_open_reply_flows(context)
    local compose, helpers, log, review = context.compose, context.helpers, context.log, context.review
    local line_anchor, find_compose_window = context.line_anchor, context.find_compose_window

    review.view.draftCount = 0
    compose.open_reply(review, { threadId = "T1", anchor = line_anchor })
    local reply_window_immediate = find_compose_window()
    assert(helpers.window_title(reply_window_immediate) == " [github] Reply ", helpers.window_title(reply_window_immediate))
    assert(count_open_floating_windows() == 1, "empty thread opens a single reply floating window")
    compose.close(review)

    review.view.draftCount = 2
    compose.open_reply(review, { threadId = "T1", anchor = line_anchor })
    local reply_window = find_compose_window()
    assert(helpers.window_title(reply_window) == " [github] Reply ", helpers.window_title(reply_window))
    local replies_before = #helpers.read_requests(log, "reply")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(reply_window), 0, -1, false, { "Reply text" })
    helpers.press_key("<C-s>")
    assert(not vim.api.nvim_win_is_valid(reply_window), "<C-s> closes reply compose window")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "reply") == replies_before + 1
    end), "reply RPC sent")
    local sent_reply = helpers.read_requests(log, "reply")[replies_before + 1].params
    assert(sent_reply.threadId == "T1" and sent_reply.body == "Reply text", vim.inspect(sent_reply))
end

local function test_open_edit_flows(context)
    local compose, helpers, log, review = context.compose, context.helpers, context.log, context.review
    local line_anchor, find_compose_window = context.line_anchor, context.find_compose_window

    compose.open_edit(review, { id = "M1", sync = "failed", body = "remote body", recoverableBody = "local recovered" })
    local edit_window = find_compose_window()
    assert(helpers.window_title(edit_window) == " [github] Edit ", helpers.window_title(edit_window))
    local edit_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(edit_window), 0, -1, false)
    assert(table.concat(edit_lines, "\n") == "local recovered", vim.inspect(edit_lines))
    local edits_before = #helpers.read_requests(log, "editMessage")
    helpers.press_key("<C-s>")
    assert(not vim.api.nvim_win_is_valid(edit_window), "<C-s> closes edit compose window")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "editMessage") == edits_before + 1
    end), "editMessage RPC sent")
    local sent_edit = helpers.read_requests(log, "editMessage")[edits_before + 1].params
    assert(sent_edit.messageId == "M1" and sent_edit.body == "local recovered", vim.inspect(sent_edit))

    compose.open_edit(review, { id = "M2", sync = "published", body = "original body" })
    local plain_edit_window = find_compose_window()
    assert(table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(plain_edit_window), 0, -1, false), "\n") == "original body")
    compose.close(review)

    compose.open_edit(review, { id = "M2", sync = "published", body = "original body" }, { id = "T1", anchor = line_anchor })
    local suggest_edit_window = find_compose_window()
    local suggest_edit_buffer = vim.api.nvim_win_get_buf(suggest_edit_window)
    vim.api.nvim_win_set_cursor(suggest_edit_window, { 1, 13 })
    local anchored_edit_before = #helpers.read_requests(log, "anchoredLines")
    helpers.press_key("A<C-g>s<Esc>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "anchoredLines") == anchored_edit_before + 1
            and #vim.api.nvim_buf_get_lines(suggest_edit_buffer, 0, -1, false) >= 4
    end), "<C-g>s inside open_edit inserts suggestion fence")
    assert(table.concat(vim.api.nvim_buf_get_lines(suggest_edit_buffer, 0, -1, false), "\n") == "original body\n```suggestion\nnew\n```")
    compose.close(review)
end

local function test_destination_toggle_and_sticky_origin(context)
    local compose, helpers, log, review = context.compose, context.helpers, context.log, context.review
    local line_anchor, find_compose_window = context.line_anchor, context.find_compose_window

    review.compose_destination = nil
    compose.open_new(review, line_anchor, { suggest = false })
    local toggle_window = find_compose_window()
    assert(helpers.window_title(toggle_window) == " [github] README.md:2 ", helpers.window_title(toggle_window))
    helpers.press_key("<C-g>")
    assert(helpers.window_title(toggle_window) == " [local] README.md:2 " and review.compose_destination == "local")
    local local_comments_before = #helpers.read_requests(log, "comment")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(toggle_window), 0, -1, false, { "Ask agent to check" })
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "comment") == local_comments_before + 1
    end), "local comment RPC sent")
    assert(helpers.read_requests(log, "comment")[local_comments_before + 1].params.origin == "local")

    compose.open_new(review, line_anchor, { suggest = false })
    local sticky_window = helpers.find_floating_window("[local]")
    assert(sticky_window ~= nil and helpers.window_title(sticky_window) == " [local] README.md:2 ")
    local sticky_buffer = vim.api.nvim_win_get_buf(sticky_window)
    vim.api.nvim_buf_set_lines(sticky_buffer, 0, -1, false, { "Keep sticky" })
    local anchored_sticky_before = #helpers.read_requests(log, "anchoredLines")
    helpers.press_key("A<C-g>s<Esc>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "anchoredLines") == anchored_sticky_before + 1
            and #vim.api.nvim_buf_get_lines(sticky_buffer, 0, -1, false) >= 4
    end), "<C-g>s still inserts suggestion fence when destination toggle is enabled")
    assert(review.compose_destination == "local", "<C-g>s does not flip compose_destination")
    vim.api.nvim_buf_set_lines(sticky_buffer, 0, -1, false, { "Send to alternate destination" })
    helpers.press_key("<M-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "comment") == local_comments_before + 2
    end), "<M-s> sends comment to alternate destination")
    assert(helpers.read_requests(log, "comment")[local_comments_before + 2].params.origin == "github")
    assert(review.compose_destination == "local", "<M-s> keeps session.compose_destination unchanged")
end

local function test_insert_toggle_and_local_anchor_titles(context)
    local compose, helpers, review, line_anchor = context.compose, context.helpers, context.review, context.line_anchor

    compose.open_new(review, line_anchor, { suggest = false })
    local insert_toggle_window = helpers.find_floating_window("[local]")
    assert(insert_toggle_window ~= nil, "sticky local compose opened for insert-mode toggle")
    helpers.press_key("i<C-g><Esc>")
    assert(helpers.window_title(insert_toggle_window) == " [github] README.md:2 ", helpers.window_title(insert_toggle_window))
    assert(review.compose_destination == "github", "insert-mode <C-g> flips compose_destination back to github")
    compose.close(review)

    compose.open_new(review, { file = "README.md", kind = "file", side = "RIGHT" }, { initial_origin = "local" })
    local local_file_window = helpers.find_floating_window("[local]")
    assert(helpers.window_title(local_file_window) == " [local] README.md ", helpers.window_title(local_file_window))
    compose.close(review)

    compose.open_new(review, { file = "README.md", kind = "range", side = "RIGHT", start = 1, ["end"] = 3 }, { initial_origin = "local" })
    local local_range_window = helpers.find_floating_window("[local]")
    assert(helpers.window_title(local_range_window) == " [local] README.md:1-3 ", helpers.window_title(local_range_window))
    compose.close(review)
    review.compose_destination = nil
end

local function test_open_promote_and_local_titles(context)
    local compose, helpers, log, review, line_anchor = context.compose, context.helpers, context.log, context.review, context.line_anchor

    compose.open_promote(review, { id = "loc-1", origin = "local", anchor = line_anchor, messages = { { id = "loc-m-1", body = "Promote me" } } })
    local promote_window = helpers.find_floating_window("Promote")
    assert(promote_window ~= nil and helpers.window_title(promote_window) == " [github] Promote · README.md:2 ")
    local promote_buffer = vim.api.nvim_win_get_buf(promote_window)
    assert(table.concat(vim.api.nvim_buf_get_lines(promote_buffer, 0, -1, false), "\n") == "Promote me")
    local promotes_before = #helpers.read_requests(log, "promoteThread")
    helpers.press_key("<C-s>")
    assert(not vim.api.nvim_win_is_valid(promote_window), "<C-s> closes promote compose window")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "promoteThread") == promotes_before + 1
    end), "promoteThread RPC sent")
    local sent_promote = helpers.read_requests(log, "promoteThread")[promotes_before + 1].params
    assert(sent_promote.threadId == "loc-1" and sent_promote.body == "Promote me", vim.inspect(sent_promote))

    compose.open_promote(review, {
        id = "loc-empty",
        origin = "local",
        promotedTo = vim.NIL,
        anchor = { kind = "pr", side = "RIGHT", file = vim.NIL, start = vim.NIL, ["end"] = vim.NIL },
        messages = {},
    })
    local promote_pr_window = helpers.find_floating_window("Promote")
    assert(helpers.window_title(promote_pr_window) == " [github] Promote · PR Conversation ", helpers.window_title(promote_pr_window))
    assert(table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(promote_pr_window), 0, -1, false), "\n") == "")
    compose.close(review)

    context.captured.infos = {}
    compose.open_promote(review, {
        id = "loc-done",
        origin = "local",
        promotedTo = "PRRT_99",
        anchor = line_anchor,
        messages = { { id = "loc-m-done", body = "Already promoted" } },
    })
    assert(helpers.find_floating_window("Promote") == nil, "open_promote does not open window for already-promoted thread")
    assert(#context.captured.infos == 1 and context.captured.infos[1]:find("already promoted", 1, true) ~= nil, vim.inspect(context.captured.infos))
end

local function test_local_reply_and_edit_titles(context)
    local compose, helpers, review, line_anchor = context.compose, context.helpers, context.review, context.line_anchor

    review.view.draftCount = 2
    compose.open_reply(review, { threadId = "loc-1", origin = "local", anchor = line_anchor })
    local local_reply_window = helpers.find_floating_window("[local] Reply")
    assert(local_reply_window ~= nil and helpers.window_title(local_reply_window) == " [local] Reply ")
    compose.close(review)

    compose.open_edit(review, { id = "loc-m-1", body = "local edit" })
    local local_edit_window = helpers.find_floating_window("[local] Edit")
    assert(local_edit_window ~= nil and helpers.window_title(local_edit_window) == " [local] Edit ")
    compose.close(review)

    compose.open_edit(review, { id = "loc-m-2", sync = vim.NIL, body = "nil sync edit" })
    local local_nil_edit_window = helpers.find_floating_window("[local] Edit")
    assert(local_nil_edit_window ~= nil and helpers.window_title(local_nil_edit_window) == " [local] Edit ")
    compose.close(review)

    compose.open_edit(review, { id = "loc-m-3", sync = "published", body = "local thread edit" }, { id = "loc-1", kind = "local" })
    local local_thread_edit_window = helpers.find_floating_window("[local] Edit")
    assert(local_thread_edit_window ~= nil and helpers.window_title(local_thread_edit_window) == " [local] Edit ")
    compose.close(review)
end

local function test_local_only_file_lock(context)
    local compose, helpers, log, review = context.compose, context.helpers, context.log, context.review
    local saved_files = review.view.files
    review.view.files = {
        { path = "README.md", additions = 2, deletions = 1, viewed = "UNVIEWED", threads = 1 },
        { path = "unpushed.lua", additions = 3, deletions = 0, viewed = "UNVIEWED", threads = 0, isLocalOnly = true },
    }
    review.compose_destination = "github"
    compose.open_new(review, { file = "unpushed.lua", kind = "line", side = "RIGHT", start = 1, ["end"] = 1 }, { suggest = false })
    local locked_window = helpers.find_floating_window("[local]")
    assert(locked_window ~= nil and helpers.window_title(locked_window) == " [local] unpushed.lua:1 ")
    local locked_config = vim.api.nvim_win_get_config(locked_window)
    local footer_text = type(locked_config.footer) == "string" and locked_config.footer
        or table.concat(vim.tbl_map(function(chunk)
            return type(chunk) == "table" and chunk[1] or tostring(chunk)
        end, locked_config.footer or {}), "")
    assert(footer_text:find("local only (unpushed file)", 1, true) ~= nil, "footer notes local only: " .. footer_text)
    helpers.press_key("<C-g>")
    assert(helpers.window_title(locked_window) == " [local] unpushed.lua:1 ", "<C-g> cannot flip local-only compose")
    local locked_before = #helpers.read_requests(log, "comment")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(locked_window), 0, -1, false, { "Local note on unpushed file" })
    helpers.press_key("<M-s>")
    assert(vim.api.nvim_win_is_valid(locked_window) and #helpers.read_requests(log, "comment") == locked_before, "<M-s> sends no RPC for local-only file")
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "comment") == locked_before + 1
    end), "<C-s> submits local comment on local-only file")
    assert(helpers.read_requests(log, "comment")[locked_before + 1].params.origin == "local", "submitted origin is local")
    review.view.files = saved_files
    review.compose_destination = nil
end

local function create_thread_with_history(line_anchor)
    local long_tail_lines = {}
    for line_index = 1, 24 do
        long_tail_lines[line_index] = ("tail detail %d"):format(line_index)
    end
    return {
        threadId = "T_HIST",
        state = "open",
        anchor = line_anchor,
        messages = {
            {
                id = "M_H1",
                author = "alice",
                body = "Original question",
                created = "2026-11-20T00:00:00Z",
                updated = "2026-11-20T00:00:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
            {
                id = "M_H2",
                author = "bob",
                body = table.concat(long_tail_lines, "\n"),
                created = "2026-11-20T00:01:00Z",
                updated = "2026-11-20T00:01:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    }
end

local function test_docked_reply_history_layout_and_navigation(context, thread_with_history)
    local compose, helpers, review = context.compose, context.helpers, context.review
    local reply_history = require("ava-review.comments.reply_history")
    local small_geometry = reply_history.create_stacked_geometry(20, 80, 30)
    assert(small_geometry.history_height >= 4 and small_geometry.reply_height >= 4 and small_geometry.history_row >= 1, vim.inspect(small_geometry))
    assert(small_geometry.reply_row == small_geometry.history_row + small_geometry.history_height + 2, vim.inspect(small_geometry))
    assert(small_geometry.reply_row + small_geometry.reply_height + 2 <= 20, vim.inspect(small_geometry))

    compose.open_reply(review, { threadId = "T_NIL_MSGS", anchor = context.line_anchor, messages = vim.NIL })
    assert(count_open_floating_windows() == 1, "vim.NIL messages falls back to a single reply floating window")
    compose.close(review)

    review.view.draftCount = 0
    compose.open_reply(review, thread_with_history)
    local docked_reply_window, docked_reply_buffer = review.compose.win, review.compose.buf
    local history_window, history_buffer = review.compose.history_win, review.compose.history_buf
    assert(docked_reply_window and vim.api.nvim_win_is_valid(docked_reply_window) and history_window and vim.api.nvim_win_is_valid(history_window))
    assert(vim.api.nvim_get_current_win() == docked_reply_window and vim.bo[history_buffer].modifiable == false)

    local history_lines = vim.api.nvim_buf_get_lines(history_buffer, 0, -1, false)
    local history_text = table.concat(history_lines, "\n")
    assert(history_text:find("Original question", 1, true) ~= nil and history_text:find("tail detail 1", 1, true) ~= nil, history_text)
    assert(history_text:find("[r]eply", 1, true) == nil, "history pane omits popup action footer")

    local history_config = vim.api.nvim_win_get_config(history_window)
    local reply_config = vim.api.nvim_win_get_config(docked_reply_window)
    assert(history_config.width == reply_config.width and history_config.col == reply_config.col, "panes share width and column")
    assert(history_config.row + history_config.height + 2 == reply_config.row, "reply pane docks directly below history pane")

    local bob_header_line = helpers.find_line_number(history_lines, "@bob")
    local history_topline = vim.api.nvim_win_call(history_window, function()
        return vim.fn.winsaveview().topline
    end)
    assert(vim.api.nvim_win_get_cursor(history_window)[1] == bob_header_line and history_topline == bob_header_line)

    helpers.press_key("<Tab>")
    assert(vim.api.nvim_get_current_win() == history_window, "<Tab> from reply focuses history pane")
    helpers.press_key("<Tab>")
    assert(vim.api.nvim_get_current_win() == docked_reply_window, "<Tab> from history focuses reply pane")
    helpers.press_key("<C-w>k")
    assert(vim.api.nvim_get_current_win() == history_window, "<C-w>k from reply focuses history pane")
    helpers.press_key("<C-w>j")
    assert(vim.api.nvim_get_current_win() == docked_reply_window, "<C-w>j from history focuses reply pane")
    return docked_reply_window, docked_reply_buffer, history_window
end

local function test_docked_reply_cancel_submit_and_wipeout(context, thread_with_history, docked_reply_window, docked_reply_buffer, history_window)
    local compose, helpers, log, review = context.compose, context.helpers, context.log, context.review
    vim.api.nvim_buf_set_lines(docked_reply_buffer, 0, -1, false, { "Draft in progress" })
    helpers.press_key("<Tab>")
    assert(vim.api.nvim_get_current_win() == history_window)
    local original_confirm = vim.fn.confirm
    local confirm_call_count = 0
    vim.fn.confirm = function()
        confirm_call_count = confirm_call_count + 1
        return 2
    end
    helpers.press_key("q")
    assert(confirm_call_count == 1 and vim.api.nvim_win_is_valid(docked_reply_window) and vim.api.nvim_win_is_valid(history_window))
    vim.fn.confirm = function()
        confirm_call_count = confirm_call_count + 1
        return 1
    end
    helpers.press_key("<Esc>")
    vim.fn.confirm = original_confirm
    assert(confirm_call_count == 2 and not vim.api.nvim_win_is_valid(docked_reply_window) and not vim.api.nvim_win_is_valid(history_window))

    compose.open_reply(review, thread_with_history)
    local submit_reply_window, submit_reply_buffer, submit_history_window = review.compose.win, review.compose.buf, review.compose.history_win
    local replies_before_docked = #helpers.read_requests(log, "reply")
    vim.api.nvim_buf_set_lines(submit_reply_buffer, 0, -1, false, { "My reply" })
    helpers.press_key("<Tab>")
    assert(vim.api.nvim_get_current_win() == submit_history_window, "switched to history pane before <C-s>")
    helpers.press_key("<C-s>")
    assert(not vim.api.nvim_win_is_valid(submit_reply_window) and not vim.api.nvim_win_is_valid(submit_history_window))
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "reply") == replies_before_docked + 1
    end), "docked reply RPC sent")
    local docked_sent = helpers.read_requests(log, "reply")[replies_before_docked + 1].params
    assert(docked_sent.threadId == "T_HIST" and docked_sent.body == "My reply", vim.inspect(docked_sent))

    compose.open_reply(review, thread_with_history)
    local wipe_reply_window, wipe_history_buffer = review.compose.win, review.compose.history_buf
    vim.api.nvim_buf_delete(wipe_history_buffer, { force = true })
    assert(not vim.api.nvim_win_is_valid(wipe_reply_window), "deleting history buffer closes reply pane")

    compose.open_reply(review, thread_with_history)
    local wipe_reply_buffer, wipe_history_window = review.compose.buf, review.compose.history_win
    vim.api.nvim_buf_delete(wipe_reply_buffer, { force = true })
    assert(not vim.api.nvim_win_is_valid(wipe_history_window), "deleting reply buffer closes history pane")
end

return function(context)
    test_open_reply_flows(context)
    test_open_edit_flows(context)
    test_destination_toggle_and_sticky_origin(context)
    test_insert_toggle_and_local_anchor_titles(context)
    test_open_promote_and_local_titles(context)
    test_local_reply_and_edit_titles(context)
    test_local_only_file_lock(context)
    local thread_with_history = create_thread_with_history(context.line_anchor)
    local docked_reply_window, docked_reply_buffer, history_window = test_docked_reply_history_layout_and_navigation(context, thread_with_history)
    test_docked_reply_cancel_submit_and_wipeout(context, thread_with_history, docked_reply_window, docked_reply_buffer, history_window)
end

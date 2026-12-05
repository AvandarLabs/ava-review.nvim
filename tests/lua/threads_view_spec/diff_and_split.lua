-- Unified thread signs, navigation, expand, split routing, and cleanup specs.
local function test_unified_mode_places_compact_thread_sign_and_maps_keys(context)
    local file_buffer, file_window = context.file_buffer, context.file_window
    assert(vim.wait(3000, function()
        return #context.get_thread_marks(file_buffer) > 0
    end), "thread extmark is drawn on README.md")

    local marks = context.get_thread_marks(file_buffer)
    assert(#marks == 1, "expected 1 compact thread mark, got " .. #marks)
    assert(marks[1][2] == 1, "thread mark is on 0-based row 1 (displayLine 2): " .. marks[1][2])
    assert(marks[1][4].sign_text == "💬", "expected published sign: " .. vim.inspect(marks[1][4]))
    assert(marks[1][4].sign_hl_group == "AvaReviewThreadPublished", vim.inspect(marks[1][4]))
    assert(marks[1][4].virt_text_pos == "eol", vim.inspect(marks[1][4]))
    assert(marks[1][4].virt_lines == nil, "threads start collapsed without virt_lines")
    assert(marks[1][4].virt_text[1][1]:find("@alice: nit: rename this", 1, true), vim.inspect(marks[1][4]))
    assert(vim.wo[file_window].signcolumn == "yes", "signcolumn is enabled on diff window with threads")

    for _, lhs in ipairs({ "]t", "[t", "gc", "gC", "gf", "gt" }) do
        assert(context.helpers.has_buffer_map(file_buffer, "n", lhs), "expected buffer key " .. lhs .. " on diff buffer")
    end
end

local function test_unified_mode_jumps_to_thread_from_above_and_below(context)
    local file_window = context.file_window
    vim.api.nvim_set_current_win(file_window)
    vim.api.nvim_win_set_cursor(file_window, { 1, 0 })
    context.session.jump_thread_current(1)
    assert(vim.api.nvim_win_get_cursor(file_window)[1] == 2, "jump_thread_current(1) moves to line 2")

    vim.api.nvim_win_set_cursor(file_window, { 3, 0 })
    context.session.jump_thread_current(-1)
    assert(vim.api.nvim_win_get_cursor(file_window)[1] == 2, "jump_thread_current(-1) moves to line 2")

    vim.api.nvim_win_set_cursor(file_window, { 1, 0 })
    context.helpers.press_key("]t")
    assert(vim.api.nvim_win_get_cursor(file_window)[1] == 2, "]t keymap moves to line 2")

    vim.api.nvim_win_set_cursor(file_window, { 3, 0 })
    context.helpers.press_key("[t")
    assert(vim.api.nvim_win_get_cursor(file_window)[1] == 2, "[t keymap moves to line 2")
end

local function test_unified_mode_expands_and_collapses_inline_thread_lines(context)
    local file_buffer = context.file_buffer
    context.session.expand_current()
    assert(vim.wait(3000, function()
        local current_marks = context.get_thread_marks(file_buffer)
        return #current_marks == 2 and (current_marks[1][4].virt_lines ~= nil or current_marks[2][4].virt_lines ~= nil)
    end), "expanded thread draws virt_lines: " .. vim.inspect(context.get_thread_marks(file_buffer)))

    local expanded_marks = context.get_thread_marks(file_buffer)
    local virt_mark, sign_mark
    for _, mark in ipairs(expanded_marks) do
        if mark[4].virt_lines then
            virt_mark = mark
        else
            sign_mark = mark
        end
    end
    assert(virt_mark and sign_mark, vim.inspect(expanded_marks))
    assert(sign_mark[4].virt_text == nil, "expanded mode hides compact EOL virt_text")
    local expanded_text = virt_mark[4].virt_lines[1][1][1] .. "\n" .. virt_mark[4].virt_lines[2][1][1]
    assert(expanded_text:find("@alice", 1, true) and expanded_text:find("nit: rename this", 1, true), expanded_text)

    context.session.expand_current()
    assert(vim.wait(3000, function()
        local current_marks = context.get_thread_marks(file_buffer)
        return #current_marks == 1 and current_marks[1][4].virt_text ~= nil and current_marks[1][4].virt_lines == nil
    end), "collapsing restores compact EOL virt_text")
end

local function open_split_base_window(context)
    context.session.toggle_view()
    assert(context.view_mode.get() == "split", "toggled to split")
    assert(vim.wait(3000, function()
        return context.find_base_window(context.review.tab) ~= nil
    end), "base window opens in split mode")

    local base_window = context.find_base_window(context.review.tab)
    local base_buffer = vim.api.nvim_win_get_buf(base_window)
    local initial_base_signcolumn = vim.api.nvim_get_option_value("signcolumn", { win = base_window, scope = "local" })
    assert(vim.b[base_buffer].ava_review_base_path == "README.md", "base buffer records ava_review_base_path")
    for _, lhs in ipairs({ "]t", "[t", "gc", "gC", "gf", "gt" }) do
        assert(context.helpers.has_buffer_map(base_buffer, "n", lhs), "expected buffer key " .. lhs .. " on base buffer")
    end
    assert(#context.get_thread_marks(context.file_buffer) == 1 and context.get_thread_marks(context.file_buffer)[1][2] == 1, "RIGHT thread stays")
    assert(#context.get_thread_marks(base_buffer) == 0, "no LEFT threads on base buffer for RIGHT-only fixture")
    return base_window, base_buffer, initial_base_signcolumn
end

local function test_split_mode_routes_threads_changed_to_matching_side_buffers(context, base_window, base_buffer)
    context.mock_state.install_file_diff_mock()

    vim.api.nvim_set_current_win(base_window)
    vim.api.nvim_win_set_cursor(base_window, { 2, 0 })

    local calls_before = context.mock_state.file_diff_calls
    context.session.on_notification(context.review, "event", { type = "threadsChanged", view = context.review.view })
    assert(vim.wait(3000, function()
        return context.mock_state.file_diff_calls > calls_before and #context.get_thread_marks(base_buffer) == 1
    end), "threadsChanged redraws split diff and places LEFT thread on base buffer")

    assert(context.find_base_window(context.review.tab) == base_window, "threadsChanged preserves split base_window handle")
    assert(vim.api.nvim_get_current_win() == base_window, "threadsChanged preserves focus on base_window")
    assert(vim.api.nvim_win_get_cursor(base_window)[1] == 2, "threadsChanged preserves cursor on base_window")

    local base_marks = context.get_thread_marks(base_buffer)
    local file_marks = context.get_thread_marks(context.file_buffer)
    assert(#base_marks == 1 and base_marks[1][2] == 0, "LEFT thread drawn on base line 1 (row 0): " .. vim.inspect(base_marks))
    assert(vim.trim(base_marks[1][4].sign_text) == "✎", "LEFT draft thread has draft sign: " .. vim.inspect(base_marks[1][4].sign_text))
    assert(vim.wo[base_window].signcolumn == "yes", "base window enables signcolumn when LEFT threads exist")
    assert(#file_marks == 1 and file_marks[1][2] == 1, "RIGHT thread drawn on head line 2 (row 1)")
    assert(vim.wo[context.file_window].signcolumn == "yes", "file window enables signcolumn when RIGHT threads exist")
end

local function test_split_mode_expands_inline_threads_and_navigates_per_pane(context, base_window, base_buffer)
    context.session.expand_current()
    assert(context.find_base_window(context.review.tab) == base_window, "expand preserves split base_window handle")
    assert(vim.api.nvim_get_current_win() == base_window, "expand preserves focus on base_window")
    assert(vim.api.nvim_win_get_cursor(base_window)[1] == 2, "expand preserves cursor on base_window")
    assert(vim.wait(3000, function()
        local current_marks = context.get_thread_marks(base_buffer)
        return #current_marks == 2 and (current_marks[1][4].virt_lines ~= nil or current_marks[2][4].virt_lines ~= nil)
    end), "expand draws virt_lines on split base_buffer")
    context.session.expand_current()
    assert(vim.wait(3000, function()
        local current_marks = context.get_thread_marks(base_buffer)
        return #current_marks == 1 and current_marks[1][4].virt_text ~= nil and current_marks[1][4].virt_lines == nil
    end), "second expand_current collapses virt_lines in split mode")
    assert(vim.api.nvim_get_current_win() == base_window, "collapse preserves focus on base_window")
    assert(vim.api.nvim_win_get_cursor(base_window)[1] == 2, "collapse preserves cursor on base_window")

    assert(#context.threads_view.threads_at_cursor(context.review, base_buffer, 1) == 1, "finds LEFT thread on base line 1")
    assert(context.threads_view.threads_at_cursor(context.review, base_buffer, 1)[1].threadId == "T_LEFT")
    assert(#context.threads_view.threads_at_cursor(context.review, context.file_buffer, 2) == 1, "finds RIGHT thread on line 2")
    assert(context.threads_view.threads_at_cursor(context.review, context.file_buffer, 2)[1].threadId == "T_RIGHT")

    vim.api.nvim_win_set_cursor(base_window, { 2, 0 })
    context.session.jump_thread_current(-1)
    assert(vim.api.nvim_win_get_cursor(base_window)[1] == 1, "[t in base window jumps to LEFT thread on line 1")
end

local function test_empty_threads_restores_signcolumn(context, base_window, base_buffer, initial_base_signcolumn)
    context.mock_state.threads = {}
    local calls_before = context.mock_state.file_diff_calls
    context.session.on_notification(context.review, "event", { type = "threadsChanged", view = context.review.view })
    assert(vim.wait(3000, function()
        return context.mock_state.file_diff_calls > calls_before
            and #context.get_thread_marks(context.file_buffer) == 0
            and #context.get_thread_marks(base_buffer) == 0
    end), "threadsChanged clears thread marks when diff.threads is empty")
    assert(
        vim.api.nvim_get_option_value("signcolumn", { win = context.file_window, scope = "local" }) == "no",
        "file window restores signcolumn when threads become empty"
    )
    assert(
        vim.api.nvim_get_option_value("signcolumn", { win = base_window, scope = "local" }) == initial_base_signcolumn,
        "base window restores signcolumn when threads become empty"
    )
end

local function test_diff_clear_after_manual_base_close_removes_file_extmarks_and_state(context, base_window, base_buffer)
    context.mock_state.threads = { context.mock_state.left_thread, context.mock_state.right_thread }
    local calls_before = context.mock_state.file_diff_calls
    context.session.on_notification(context.review, "event", { type = "threadsChanged", view = context.review.view })
    assert(vim.wait(3000, function()
        return context.mock_state.file_diff_calls > calls_before and #context.get_thread_marks(base_buffer) == 1
    end), "threads restored before manual base_window close")
    assert(vim.api.nvim_get_option_value("signcolumn", { win = context.file_window, scope = "local" }) == "yes")

    vim.api.nvim_win_close(base_window, true)
    assert(not vim.api.nvim_buf_is_valid(base_buffer), "base_buffer is wiped when base_window closes")
    context.diff_view.clear(context.review, context.file_window)
    assert(#context.get_thread_marks(context.file_buffer) == 0, "M.clear removes thread extmarks from file buffer")
    assert(
        vim.api.nvim_get_option_value("signcolumn", { win = context.file_window, scope = "local" }) == "no",
        "M.clear restores file window signcolumn"
    )
    assert(#context.threads_view.threads_at_cursor(context.review, context.file_buffer, 2) == 0, "M.clear clears file buffer threads")
    assert(#context.threads_view.threads_at_cursor(context.review, base_buffer, 1) == 0, "M.clear clears wiped base buffer threads")
end

local function test_reconcile_reopens_closed_split_base_window_and_redraws_threads(context)
    context.diff_view.reconcile(context.review)
    assert(vim.wait(3000, function()
        return context.find_base_window(context.review.tab) ~= nil
    end), "reconcile re-opens split base window")
    local reopened_base_window = context.find_base_window(context.review.tab)
    local reopened_base_buffer = vim.api.nvim_win_get_buf(reopened_base_window)
    assert(vim.wait(3000, function()
        return #context.get_thread_marks(reopened_base_buffer) == 1
    end), "reopened base buffer draws thread")
    vim.api.nvim_win_close(reopened_base_window, true)
end

return function(context)
    test_unified_mode_places_compact_thread_sign_and_maps_keys(context)
    test_unified_mode_jumps_to_thread_from_above_and_below(context)
    test_unified_mode_expands_and_collapses_inline_thread_lines(context)
    local base_window, base_buffer, initial_base_signcolumn = open_split_base_window(context)
    test_split_mode_routes_threads_changed_to_matching_side_buffers(context, base_window, base_buffer)
    test_split_mode_expands_inline_threads_and_navigates_per_pane(context, base_window, base_buffer)
    test_empty_threads_restores_signcolumn(context, base_window, base_buffer, initial_base_signcolumn)
    test_diff_clear_after_manual_base_close_removes_file_extmarks_and_state(context, base_window, base_buffer)
    test_reconcile_reopens_closed_split_base_window_and_redraws_threads(context)
end

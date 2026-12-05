local ava_review = require("ava-review")
local session = require("ava-review.session")
local panel_view = require("ava-review.views.panel")
local stream_view = require("ava-review.views.stream")

local function create_hostile_file(path)
    return { path = path, additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 }
end

local function assert_panel_window_options_stay_local(context)
    local panel_window = context.review.panel.win
    assert(
        not vim.wo[panel_window].wrap and vim.wo[panel_window].cursorline and vim.wo[panel_window].winfixwidth,
        "the panel's look"
    )
    vim.api.nvim_set_current_win(panel_window)
    local panel_guicursor = vim.api.nvim_get_option_value("guicursor", {})
    assert(
        panel_guicursor:find("AvaReviewPanelHiddenCursor", 1, true),
        "sidebar focus hides the cursor block: " .. panel_guicursor
    )
    local panel_winhighlight = vim.api.nvim_get_option_value("winhighlight", { win = panel_window, scope = "local" })
    assert(
        panel_winhighlight:find("CursorLine:AvaReviewPanelCursorLine", 1, true),
        "sidebar row uses the bright cursorline: " .. panel_winhighlight
    )
    for _, name in ipairs(context.PANEL_OPTIONS) do
        local global = vim.api.nvim_get_option_value(name, { win = panel_window, scope = "global" })
        assert(
            global == context.globals_before[name],
            ("the panel set the global %s to %s"):format(name, vim.inspect(global))
        )
    end
    return panel_window
end

local function assert_enter_and_o_open_file_beside_panel(context, panel_window)
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(context.review.tab)) do
        if window ~= panel_window then
            vim.api.nvim_win_close(window, true)
        end
    end
    context.press("<CR>", 11)
    local file_window = vim.api.nvim_get_current_win()
    assert(file_window ~= panel_window, "the file opens beside the panel")
    assert(
        vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/README.md"),
        "<CR> opens README.md"
    )
    local file_guicursor = vim.api.nvim_get_option_value("guicursor", {})
    assert(
        not file_guicursor:find("AvaReviewPanelHiddenCursor", 1, true),
        "leaving the sidebar restores the cursor: " .. file_guicursor
    )
    for _, name in ipairs(context.PANEL_OPTIONS) do
        assert(vim.wo[file_window][name] == context.globals_before[name], ("the file has the panel's %s"):format(name))
    end

    vim.api.nvim_set_current_win(panel_window)
    local o_keymap = vim.fn.maparg("o", "n", false, true)
    assert(
        type(o_keymap) == "table" and type(o_keymap.callback) == "function",
        "o keymap is registered on the panel buffer"
    )
    assert(
        o_keymap.desc == "Open the conversation or file under the cursor",
        "o keymap has expected desc: " .. tostring(o_keymap.desc)
    )
    vim.api.nvim_win_close(file_window, true)
    context.press("o", 11)
    file_window = vim.api.nvim_get_current_win()
    assert(file_window ~= panel_window, "o opens the file beside the panel")
    assert(
        vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/README.md"),
        "o opens README.md"
    )
    return file_window
end

local function assert_hostile_tree_paths_refuse_to_open(context, panel_window, file_window)
    local errors = {}
    local report_error = ava_review.error
    ava_review.error = function(message)
        errors[#errors + 1] = message
    end
    local outside = vim.fn.tempname()
    vim.fn.writefile({ "secret" }, outside)
    vim.uv.fs_symlink(outside, context.worktree .. "/notes.md")
    vim.fn.writefile({ "outside" }, context.worktree .. "/../x")
    panel_view.render(context.review, {
        pr = context.review.view.pr,
        files = { create_hostile_file("notes.md"), create_hostile_file("../x") },
        tree = { { depth = 0, name = "notes.md", file = 0 }, { depth = 0, name = "../x", file = 1 } },
    })
    local buffer_before = vim.api.nvim_win_get_buf(file_window)
    for _, line in ipairs({ 11, 12 }) do
        errors = {}
        local is_pressed, press_error = pcall(context.press, "<CR>", line)
        assert(is_pressed, "line " .. line .. " threw: " .. tostring(press_error))
        assert(vim.api.nvim_win_get_buf(file_window) == buffer_before, "line " .. line .. " opened a file")
        assert(vim.api.nvim_get_current_win() == panel_window, "line " .. line .. " left the panel")
        assert(
            #errors == 1 and errors[1]:find("not a plain file path inside the worktree", 1, true),
            vim.inspect(errors)
        )
    end
    ava_review.error = report_error
    panel_view.render(context.review, context.review.view)
end

local function assert_v_toggles_viewed_on_file_rows(context)
    context.press("v", 11)
    assert(vim.wait(3000, function()
        return context.review.view.viewedCount == 1
    end), "the engine's viewedChanged reaches the view")
    assert(
        #context.find_sent_requests('"viewed":true') == 1 and #context.find_sent_requests('"path":"README.md"') == 1,
        vim.inspect(vim.fn.readfile(context.log))
    )
    context.press("v", 11)
    assert(vim.wait(3000, function()
        return #context.find_sent_requests('"viewed":false') == 1
    end), "v on a viewed file unmarks it")
    context.press("v", 1)
    context.press("v", 9)
    vim.wait(200)
    assert(#context.find_sent_requests("setViewed") == 2, "v on a header or Diff summary row sends nothing")
end

local function assert_summary_row_opens_unified_view(context, panel_window)
    local conversation_view = require("ava-review.views.conversation")
    context.press("<CR>", 9)
    local summary_window = vim.api.nvim_get_current_win()
    assert(summary_window ~= panel_window, "<CR> on Diff summary focuses the main window beside the panel")
    local summary_buffer = vim.api.nvim_win_get_buf(summary_window)
    assert(
        vim.api.nvim_buf_get_name(summary_buffer) == "ava-review://conversation/7",
        "<CR> on Diff summary opens ava-review://conversation/7"
    )
    assert(vim.wait(3000, function()
        local text = table.concat(vim.api.nvim_buf_get_lines(summary_buffer, 0, -1, false), "\n")
        return text:find("Fixes widget crash.", 1, true) ~= nil and vim.api.nvim_win_get_cursor(summary_window)[1] == 1
    end), "summary row opens unified buffer at line 1")
    conversation_view.close(context.review)
end

local function assert_conversation_row_opens_unified_view(context, panel_window)
    local conversation_view = require("ava-review.views.conversation")
    context.press("<CR>", 10)
    local conversation_window = vim.api.nvim_get_current_win()
    assert(conversation_window ~= panel_window, "<CR> on Conversation focuses the main window beside the panel")
    local conversation_buffer = vim.api.nvim_win_get_buf(conversation_window)
    assert(
        vim.api.nvim_buf_get_name(conversation_buffer) == "ava-review://conversation/7",
        "<CR> on Conversation opens ava-review://conversation/7"
    )
    assert(vim.wait(3000, function()
        local lines = vim.api.nvim_buf_get_lines(conversation_buffer, 0, -1, false)
        local text = table.concat(lines, "\n")
        local heading_line = context.helpers.find_line_number(lines, "Conversation (")
        return text:find("Overall looks clean!", 1, true) ~= nil
            and heading_line ~= nil
            and heading_line > 1
            and vim.api.nvim_win_get_cursor(conversation_window)[1] == heading_line
    end), "conversation buffer renders PR comments and scrolls to the rendered Conversation heading")
    conversation_view.close(context.review)

    context.press("o", 10)
    local conversation_window_from_o = vim.api.nvim_get_current_win()
    assert(conversation_window_from_o ~= panel_window, "o on Conversation focuses the main window beside the panel")
    local conversation_buffer_from_o = vim.api.nvim_win_get_buf(conversation_window_from_o)
    assert(
        vim.api.nvim_buf_get_name(conversation_buffer_from_o) == "ava-review://conversation/7",
        "o on Conversation opens ava-review://conversation/7"
    )
    assert(vim.wait(3000, function()
        local text = table.concat(vim.api.nvim_buf_get_lines(conversation_buffer_from_o, 0, -1, false), "\n")
        return text:find("Overall looks clean!", 1, true) ~= nil
    end), "o opens conversation buffer with PR comments")
    conversation_view.close(context.review)
end

local function assert_enter_in_split_stream_reuses_main_window(context)
    local review = context.review
    session.toggle_view()
    session.stream_current()
    assert(vim.wait(3000, function()
        local state = review.stream
        local left = state and state.left_win
        return left ~= nil
            and vim.api.nvim_win_is_valid(left)
            and #state.layout.columns == 2
            and stream_view.is_visible(review)
    end), "the stream is split")
    local left_window = review.stream.left_win
    local stream_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    require("ava-review.notify").clear()
    assert(#vim.api.nvim_tabpage_list_wins(review.tab) == 3, "the panel and the halves")
    context.press("<CR>", 11)
    assert(vim.api.nvim_get_current_win() == stream_window, "README.md opens in the main window")
    assert(
        vim.fn.resolve(vim.api.nvim_buf_get_name(0)) == vim.fn.resolve(context.worktree .. "/README.md"),
        "<CR> opens README.md"
    )
    assert(
        not vim.api.nvim_win_is_valid(left_window)
            or vim.api.nvim_win_get_buf(left_window) ~= vim.api.nvim_get_current_buf(),
        "not in the left half"
    )
    vim.wait(300)
    assert(
        #vim.api.nvim_tabpage_list_wins(review.tab) <= 3,
        "no window was added: " .. #vim.api.nvim_tabpage_list_wins(review.tab)
    )
    return stream_window
end

return function(context)
    local panel_window = assert_panel_window_options_stay_local(context)
    local file_window = assert_enter_and_o_open_file_beside_panel(context, panel_window)
    assert_hostile_tree_paths_refuse_to_open(context, panel_window, file_window)
    assert_v_toggles_viewed_on_file_rows(context)
    assert_summary_row_opens_unified_view(context, panel_window)
    assert_conversation_row_opens_unified_view(context, panel_window)
    local stream_window = assert_enter_in_split_stream_reuses_main_window(context)
    context.panel_window = panel_window
    context.stream_window = stream_window
end

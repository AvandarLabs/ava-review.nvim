-- Specs for `:AvaReview keys`, `ava-review.views.cheatsheet`, and buffer-local `?` bindings.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local cheatsheet = require("ava-review.views.cheatsheet")
local session = require("ava-review.session")
local stream_view = require("ava-review.views.stream")
local conversation_view = require("ava-review.views.conversation")
local view_mode = require("ava-review.view_mode")

local function join_layout_lines(layout)
    return table.concat(layout.lines, "\n")
end

local function has_highlight(layout, line_index, needle, expected_group)
    local line = layout.lines[line_index + 1] or ""
    local match_start = line:find(needle, 1, true)
    if not match_start then
        return false
    end
    local col_start = match_start - 1
    local col_end = col_start + #needle
    for _, highlight in ipairs(layout.highlights) do
        if
            highlight.line == line_index
            and highlight.col_start == col_start
            and highlight.col_end == col_end
            and highlight.group == expected_group
        then
            return true
        end
    end
    return false
end

local function find_line_index(lines, needle)
    for index, line in ipairs(lines) do
        if line:find(needle, 1, true) ~= nil then
            return index - 1
        end
    end
    return nil
end

local function count_cheatsheet_windows()
    local window_count = 0
    for _, window in ipairs(vim.api.nvim_list_wins()) do
        local buffer = vim.api.nvim_win_get_buf(window)
        if vim.bo[buffer].filetype == "ava-review-cheatsheet" then
            window_count = window_count + 1
        end
    end
    return window_count
end

local EXPECTED_DEFAULT_ITEMS = {
    "PR Sidebar Panel",
    "j / k",
    "h / <Left>",
    "l / <Right>",
    "<CR> / o",
    "<C-t>",
    "<C-v>",
    "<C-x>",
    "Rename or move file / directory",
    "Create file or directory",
    "Toggle file or directory viewed",
    "Show only files and directories that still need review",
    "Show keyboard shortcuts",
    "Diff & Stream Views",
    "gc",
    "gC",
    "gf",
    "gF",
    "gv",
    "gt",
    "]t",
    "[t",
    "]f / [f",
    "]h / [h",
    "Collapse file diff on file header (stream)",
    "Expand collapsed file diff (stream)",
    "zo / zc / za",
    "Comments, Threads & Submit",
    "<C-s>",
    "<C-g>",
    "<M-s>",
    "<C-g>s",
    "@ / <C-x><C-o>",
    "Resolve or unresolve thread",
    "1 / 2 / 3",
    "Review Session & Agent",
    "gS",
    "gs",
    "<leader>A",
    "Toggle coding agent panel anywhere, or insert visual code reference (Normal / Visual)",
    "gp",
    "gm",
    "Toggle default comment mode",
    "gP",
    "<C-w>=",
    "Reset review layout (sidebar, agent, and editor splits)",
    "New standalone PR comment",
    "Hide agent terminal window without quitting",
    "Command Palette & Steppers",
    "<C-j> / <C-k>",
    "<C-u>",
    "<C-c>",
    "Close command palette immediately (Insert or Normal)",
    "<leader>a",
    ":AvaReview / :AvaRev",
    ":AvaReview keys",
    "j/k/<Down>/<Up>",
    "l/<Right>/<Tab>/<CR>",
    "h/<Left>/<S-Tab>",
    "gg / G",
    "<LeftMouse>",
    "<2-LeftMouse>",
}

local function test_default_layout_contains_all_sections_and_real_keybindings()
    local layout = cheatsheet.create_layout_from_config(ava_review.defaults)
    assert(type(layout) == "table" and type(layout.lines) == "table" and type(layout.highlights) == "table", "returns layout table")
    assert(type(layout.width) == "number" and layout.width > 0, "returns positive width")

    local text = join_layout_lines(layout)
    assert(not text:find("\226\128\148", 1, true), "cheatsheet must not contain em dashes")
    assert(text:find("<leader>J", 1, true) == nil, "default layout omits <leader>J")
    assert(text:find("\n  ga ", 1, true) == nil, "default layout omits ga")
    for _, expected in ipairs(EXPECTED_DEFAULT_ITEMS) do
        assert(text:find(expected, 1, true) ~= nil, "default layout missing: " .. expected)
    end

    local panel_header_line = find_line_index(layout.lines, "PR Sidebar Panel")
    assert(panel_header_line ~= nil and has_highlight(layout, panel_header_line, "PR Sidebar Panel", "AvaReviewTitle"), "section header uses AvaReviewTitle")

    local comment_line = find_line_index(layout.lines, "New draft comment")
    assert(comment_line ~= nil and has_highlight(layout, comment_line, "gc", "AvaReviewHunk"), "active key uses AvaReviewHunk")

    local stream_collapse_line = find_line_index(layout.lines, "Collapse file diff on file header (stream)")
    assert(
        stream_collapse_line ~= nil and has_highlight(layout, stream_collapse_line, "h / <Left>", "AvaReviewHunk"),
        "stream collapse row renders h / <Left> in AvaReviewHunk"
    )
    local stream_expand_line = find_line_index(layout.lines, "Expand collapsed file diff (stream)")
    assert(
        stream_expand_line ~= nil and has_highlight(layout, stream_expand_line, "l / <Right>", "AvaReviewHunk"),
        "stream expand row renders l / <Right> in AvaReviewHunk"
    )
    local stream_fold_line = find_line_index(layout.lines, "Open / close / toggle file diff fold (stream)")
    assert(
        stream_fold_line ~= nil and has_highlight(layout, stream_fold_line, "zo / zc / za", "AvaReviewHunk"),
        "stream fold row renders zo / zc / za in AvaReviewHunk"
    )
end

local function assert_key_highlight(layout, description_substring, expected_key, expected_group)
    local row_line = find_line_index(layout.lines, description_substring)
    assert(row_line ~= nil, "missing cheatsheet row for: " .. description_substring)
    assert(layout.lines[row_line + 1]:find(expected_key, 1, true) ~= nil, "row renders " .. expected_key)
    assert(has_highlight(layout, row_line, expected_key, expected_group), expected_key .. " uses " .. expected_group)
end

local function test_custom_keys_render_in_ava_review_hunk_and_disabled_keys_render_muted_disabled()
    local custom_config = {
        keys = {
            comment = "<leader>c",
            suggest_comment = "gS",
            file_comment = false,
            thread_popup = nil,
            next_thread = "]n",
            prev_thread = "[n",
            send_agent = "<leader>s",
            submit_review = false,
            toggle_agent = "gA",
            panel_open_tab = "T",
            panel_open_vsplit = "V",
            panel_open_split = false,
            comment_mode = false,
            reset_layout = false,
        },
    }
    local layout = cheatsheet.create_layout_from_config(custom_config)
    local text = join_layout_lines(layout)

    for _, expected in ipairs({ "<leader>c", "gS", "]n", "[n", "<leader>s", "gA" }) do
        assert(text:find(expected, 1, true) ~= nil, "custom key rendered: " .. expected)
    end
    assert_key_highlight(layout, "in a new review tab", "T", "AvaReviewHunk")
    assert_key_highlight(layout, "in a vertical split", "V", "AvaReviewHunk")
    assert_key_highlight(layout, "in a horizontal split", "(disabled)", "AvaReviewMuted")
    assert_key_highlight(layout, "Submit GitHub review", "(disabled)", "AvaReviewMuted")
    assert_key_highlight(layout, "New draft comment", "<leader>c", "AvaReviewHunk")
    assert_key_highlight(layout, "New file-level comment", "(disabled)", "AvaReviewMuted")
    assert_key_highlight(layout, "Open review thread popup", "(disabled)", "AvaReviewMuted")
    assert_key_highlight(layout, "Reset review layout (sidebar, agent, and editor splits)", "(disabled)", "AvaReviewMuted")
    assert_key_highlight(layout, "Toggle default comment mode", "(disabled)", "AvaReviewMuted")
end

local function test_open_creates_readonly_editor_float_with_title_and_footer()
    ava_review.setup({})
    assert(cheatsheet.is_open() == false, "closed initially")

    cheatsheet.open()
    assert(cheatsheet.is_open() == true, "open() sets is_open() to true")
    assert(count_cheatsheet_windows() == 1, "opens exactly one cheatsheet window")

    local first_window = vim.api.nvim_get_current_win()
    local first_buffer = vim.api.nvim_win_get_buf(first_window)
    local window_config = vim.api.nvim_win_get_config(first_window)
    assert(window_config.relative == "editor", "cheatsheet floats relative to editor")
    assert(vim.bo[first_buffer].filetype == "ava-review-cheatsheet", "filetype is ava-review-cheatsheet")
    assert(vim.bo[first_buffer].modifiable == false, "buffer is non-modifiable")
    assert(vim.bo[first_buffer].bufhidden == "wipe", "bufhidden is wipe")

    local title_text = type(window_config.title) == "table" and window_config.title[1][1] or tostring(window_config.title or "")
    assert(title_text:find("Ava Review · Keyboard Shortcuts", 1, true) ~= nil, "window title set: " .. title_text)
    if vim.fn.has("nvim-0.10") == 1 then
        local footer_text = type(window_config.footer) == "table" and window_config.footer[1][1] or tostring(window_config.footer or "")
        assert(footer_text:find("[j/k] scroll", 1, true) ~= nil, "window footer set: " .. footer_text)
    end
    cheatsheet.close()
end

local function test_repeated_open_refreshes_existing_window_without_duplicating()
    ava_review.setup({})
    cheatsheet.open()
    local first_window = vim.api.nvim_get_current_win()
    local first_buffer = vim.api.nvim_win_get_buf(first_window)

    ava_review.setup({ keys = { comment = "<leader>k" } })
    cheatsheet.open()
    assert(cheatsheet.is_open() == true, "second open() keeps modal open")
    assert(count_cheatsheet_windows() == 1, "second open() does not create duplicate window")
    assert(vim.api.nvim_get_current_win() == first_window, "second open() focuses existing window")
    local refreshed_text = table.concat(vim.api.nvim_buf_get_lines(first_buffer, 0, -1, false), "\n")
    assert(refreshed_text:find("<leader>k", 1, true) ~= nil, "second open() refreshes buffer with updated config")
    cheatsheet.close()
    ava_review.setup({})
end

local function test_q_esc_and_question_mark_close_cheatsheet()
    for _, close_key in ipairs({ "q", "<Esc>", "?" }) do
        cheatsheet.open()
        assert(cheatsheet.is_open() == true, "opened before closing with " .. close_key)
        helpers.press_key(close_key)
        assert(cheatsheet.is_open() == false, close_key .. " closes cheatsheet")
        assert(count_cheatsheet_windows() == 0, "no cheatsheet windows remain after " .. close_key)
    end
end

local function test_palette_launches_keyboard_shortcuts_command()
    local wizard = require("ava-review.tui.wizard")
    ava_review.command({})
    assert(wizard.is_open() == true, "empty command dispatch opens palette")
    helpers.press_key("G")
    local palette_text = helpers.palette_results_text()
    assert(palette_text:find("▸ Keyboard Shortcuts  [keys]", 1, true) ~= nil, "keys command highlighted in palette: " .. palette_text)
    assert(palette_text:find("Show all keyboard shortcuts", 1, true) ~= nil, "keys hover help visible")
    helpers.press_key("<CR>")
    assert(wizard.is_open() == false, "palette closes on confirm")
    assert(cheatsheet.is_open() == true, "confirming keys in palette opens cheatsheet")
    cheatsheet.close()
end

local function test_ava_review_keys_command_opens_cheatsheet_without_session_and_rejects_extra_args()
    assert(session.current() == nil, "no active session before :AvaReview keys")
    ava_review.command({ "keys" })
    assert(cheatsheet.is_open() == true, ":AvaReview keys opens cheatsheet without an active session")
    cheatsheet.close()
    assert(cheatsheet.is_open() == false, "cheatsheet closes after :AvaReview keys")

    local recorded_errors = {}
    local original_error = ava_review.error
    ava_review.error = function(message)
        recorded_errors[#recorded_errors + 1] = message
    end
    ava_review.command({ "keys", "extra" })
    ava_review.error = original_error
    assert(cheatsheet.is_open() == false, ":AvaReview keys extra does not open cheatsheet")
    assert(
        #recorded_errors == 1 and recorded_errors[1] == ":AvaReview keys does not accept arguments",
        "expected exact error message, got: " .. vim.inspect(recorded_errors)
    )
end

local function assert_buffer_question_mark_opens_cheatsheet(buffer, window, label)
    local mapping = helpers.find_buffer_map(buffer, "n", "?")
    assert(mapping ~= nil and mapping.desc == "Show Ava Review keyboard shortcuts", label .. " maps ?")
    vim.api.nvim_set_current_win(window)
    helpers.press_key("?")
    assert(cheatsheet.is_open() == true, "? in " .. label .. " opens cheatsheet")
    helpers.press_key("?")
    assert(cheatsheet.is_open() == false, "? in cheatsheet closes it after " .. label)
end

local function test_question_mark_opens_cheatsheet_in_ui_buffers_only()
    local source_buffer = vim.api.nvim_create_buf(false, true)
    ava_review.bind_buffer_keys(source_buffer)
    assert(helpers.find_buffer_map(source_buffer, "n", "?") == nil, "editable source buffers must not override ?")
    vim.api.nvim_buf_delete(source_buffer, { force = true })

    view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    ava_review.setup({ binary = root .. "/tests/lua/fixtures/fake_engine.sh" })
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree, "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review.panel ~= nil and review.stream ~= nil and review.stream.layout ~= nil and stream_view.is_visible(review)
    end), "review session starts with panel and stream")

    assert_buffer_question_mark_opens_cheatsheet(review.panel.buf, review.panel.win, "panel")

    local stream_buffer = review.stream.buffers.main
    assert_buffer_question_mark_opens_cheatsheet(stream_buffer, vim.fn.win_findbuf(stream_buffer)[1], "stream")

    conversation_view.show(review)
    local conversation_buffer = review.conversation.buf
    assert_buffer_question_mark_opens_cheatsheet(conversation_buffer, vim.fn.win_findbuf(conversation_buffer)[1], "conversation")

    session.close_current()
    ava_review.setup({})
end

local function test_cheatsheet_mouse_outside_click_closes_and_inside_stays_open()
    local original_getmousepos = vim.fn.getmousepos
    local is_ok, test_error = pcall(function()
        cheatsheet.open()
        assert(cheatsheet.is_open() == true, "cheatsheet opens for mouse test")
        local cheatsheet_window = vim.api.nvim_get_current_win()
        vim.fn.getmousepos = function() return { winid = cheatsheet_window, line = 2, column = 3 } end
        helpers.press_key("<LeftMouse>")
        assert(cheatsheet.is_open() == true, "clicking inside cheatsheet keeps it open")

        vim.fn.getmousepos = function() return { winid = 999999, line = 1, column = 1 } end
        helpers.press_key("<LeftMouse>")
        assert(cheatsheet.is_open() == false, "clicking outside cheatsheet closes it")
    end)
    vim.fn.getmousepos = original_getmousepos
    cheatsheet.close()
    assert(is_ok, tostring(test_error))
end

test_default_layout_contains_all_sections_and_real_keybindings()
test_custom_keys_render_in_ava_review_hunk_and_disabled_keys_render_muted_disabled()
test_open_creates_readonly_editor_float_with_title_and_footer()
test_repeated_open_refreshes_existing_window_without_duplicating()
test_q_esc_and_question_mark_close_cheatsheet()
test_palette_launches_keyboard_shortcuts_command()
test_ava_review_keys_command_opens_cheatsheet_without_session_and_rejects_extra_args()
test_question_mark_opens_cheatsheet_in_ui_buffers_only()
test_cheatsheet_mouse_outside_click_closes_and_inside_stays_open()

print("cheatsheet_spec: ok")

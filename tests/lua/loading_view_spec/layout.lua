local function assert_stage_1_layout_renders_fallback_header_advancing_spinner_detail_and_pending_stages(context)
    local loading = require("ava-review.views.loading")
    local find_line, has_highlight = context.find_line, context.has_highlight

    local stage_one_layout = loading.create_layout_from_state({
        number = 42,
        stage = 1,
        detail = "Looking up pull request #42...",
        spinner_index = 0,
    })
    local header_line_index = assert(find_line(stage_one_layout.lines, "Pull Request #42"))
    assert(has_highlight(stage_one_layout.highlights, header_line_index - 1, "AvaReviewTitle"), "header uses AvaReviewTitle")
    local stage_one_line_index, stage_one_line = assert(find_line(stage_one_layout.lines, "1/4  Checking out worktree..."))
    assert(not stage_one_line:find("✓", 1, true) and not stage_one_line:find("○", 1, true), "stage 1 uses spinner frame")
    assert(has_highlight(stage_one_layout.highlights, stage_one_line_index - 1, "AvaReviewTitle"), "active stage uses AvaReviewTitle")
    local detail_line_index = assert(find_line(stage_one_layout.lines, "Looking up pull request #42..."))
    assert(has_highlight(stage_one_layout.highlights, detail_line_index - 1, "AvaReviewMuted"), "detail uses AvaReviewMuted")
    local stage_two_line_index = assert(find_line(stage_one_layout.lines, "○  2/4  Starting review engine"))
    assert(has_highlight(stage_one_layout.highlights, stage_two_line_index - 1, "AvaReviewMuted"), "pending stage uses AvaReviewMuted")
    local footer_line_index = assert(find_line(stage_one_layout.lines, "Close this tab or run :AvaReview close to cancel."))
    assert(has_highlight(stage_one_layout.highlights, footer_line_index - 1, "AvaReviewMuted"), "footer uses AvaReviewMuted")

    local next_spinner_layout = loading.create_layout_from_state({
        number = 42,
        stage = 1,
        detail = "Looking up pull request #42...",
        spinner_index = 1,
    })
    assert(
        next_spinner_layout.lines[stage_one_line_index] ~= stage_one_layout.lines[stage_one_line_index],
        "spinner_index advances spinner frame"
    )
end

local function assert_stage_2_layout_shows_pr_title_checked_stage_1_and_hides_checkout_detail(context)
    local loading = require("ava-review.views.loading")
    local find_line, has_highlight = context.find_line, context.has_highlight

    local stage_two_layout = loading.create_layout_from_state({
        number = 42,
        title = "Fix the widget",
        stage = 2,
        detail = "old detail should hide",
        spinner_index = 2,
    })
    assert(find_line(stage_two_layout.lines, "#42 Fix the widget"), "stage 2 header uses title")
    local completed_stage_one_index = assert(find_line(stage_two_layout.lines, "✓  1/4  Checking out worktree"))
    assert(has_highlight(stage_two_layout.highlights, completed_stage_one_index - 1, "AvaReviewViewed"), "check icon uses AvaReviewViewed")
    assert(has_highlight(stage_two_layout.highlights, completed_stage_one_index - 1, "AvaReviewMuted"), "completed label uses AvaReviewMuted")
    assert(find_line(stage_two_layout.lines, "old detail should hide") == nil, "checkout detail hidden after stage 1")
    assert(find_line(stage_two_layout.lines, "2/4  Starting review engine..."), "stage 2 active")
end

local function assert_stage_3_layout_checks_stage_2_and_activates_github_sync(context)
    local loading = require("ava-review.views.loading")
    local stage_three_layout = loading.create_layout_from_state({
        number = 42,
        title = "Fix the widget",
        stage = 3,
        spinner_index = 3,
    })
    assert(context.find_line(stage_three_layout.lines, "✓  2/4  Starting review engine"), "stage 2 completed")
    assert(context.find_line(stage_three_layout.lines, "3/4  Syncing with GitHub..."), "stage 3 active")
end

local function assert_stage_4_layout_renders_progress_bar_percent_and_current_file_path(context)
    local loading = require("ava-review.views.loading")
    local find_line, has_highlight = context.find_line, context.has_highlight

    local stage_four_layout = loading.create_layout_from_state({
        number = 42,
        title = "Fix the widget",
        stage = 4,
        progress = { completed = 8, total = 20, path = "src/a.rs" },
        spinner_index = 4,
    })
    assert(find_line(stage_four_layout.lines, "✓  3/4  Syncing with GitHub"), "stage 3 completed")
    assert(find_line(stage_four_layout.lines, "4/4  Computing diffs..."), "stage 4 active")
    local bar_line_index = assert(find_line(stage_four_layout.lines, "████████░░░░░░░░░░░░  8/20 files (40%)"))
    assert(has_highlight(stage_four_layout.highlights, bar_line_index - 1, "AvaReviewViewed"), "filled progress bar uses AvaReviewViewed")
    assert(has_highlight(stage_four_layout.highlights, bar_line_index - 1, "AvaReviewMuted"), "unfilled progress bar uses AvaReviewMuted")
    assert(has_highlight(stage_four_layout.highlights, bar_line_index - 1, "AvaReviewTitle"), "counter uses AvaReviewTitle")
    local path_line_index = assert(find_line(stage_four_layout.lines, "src/a.rs"), "stage 4 renders current file path")
    assert(has_highlight(stage_four_layout.highlights, path_line_index - 1, "AvaReviewMuted"), "current file path uses AvaReviewMuted")
end

local function assert_loading_open_update_and_close_manage_buffer_options_and_spinner_timer(context)
    local loading, find_line = require("ava-review.views.loading"), context.find_line
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    local test_session = { number = 55, tab = tab }
    local loading_buffer = loading.open(test_session, { number = 55, stage = 1, detail = "Starting..." })
    assert(loading_buffer and vim.api.nvim_buf_is_valid(loading_buffer), "loading buffer created")
    assert(vim.api.nvim_buf_get_name(loading_buffer) == "ava-review://loading/55", "loading buffer name")
    assert(vim.bo[loading_buffer].filetype == "ava-review-loading" and vim.bo[loading_buffer].bufhidden == "wipe" and vim.bo[loading_buffer].modifiable == false)
    assert(loading.is_loading_buffer(test_session, loading_buffer), "is_loading_buffer true for loading buffer")
    local other_buffer = vim.api.nvim_create_buf(false, true)
    assert(not loading.is_loading_buffer(test_session, other_buffer), "is_loading_buffer false for other buffer")
    vim.api.nvim_buf_delete(other_buffer, { force = true })

    local loading_window = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_get_option_value("number", { win = loading_window, scope = "local" }) == false)
    assert(vim.api.nvim_get_option_value("relativenumber", { win = loading_window, scope = "local" }) == false)
    assert(vim.api.nvim_get_option_value("signcolumn", { win = loading_window, scope = "local" }) == "no")
    assert(vim.api.nvim_get_option_value("cursorline", { win = loading_window, scope = "local" }) == false)
    assert(vim.api.nvim_get_option_value("wrap", { win = loading_window, scope = "local" }) == false)

    local initial_stage_index, initial_stage_line = assert(find_line(vim.api.nvim_buf_get_lines(loading_buffer, 0, -1, false), "1/4  Checking out worktree..."))
    assert(vim.wait(1000, function()
        return vim.api.nvim_buf_get_lines(loading_buffer, initial_stage_index - 1, initial_stage_index, false)[1] ~= initial_stage_line
    end), "spinner timer advances rendered spinner frame while loading buffer is open")

    loading.update(test_session, { stage = 2, title = "Updated PR" })
    local updated_lines = vim.api.nvim_buf_get_lines(loading_buffer, 0, -1, false)
    assert(find_line(updated_lines, "#55 Updated PR") and find_line(updated_lines, "2/4  Starting review engine..."))

    loading.close(test_session)
    assert(not vim.api.nvim_buf_is_valid(loading_buffer), "close wipes loading buffer")
    assert(not loading.is_loading_buffer(test_session, loading_buffer), "is_loading_buffer false after close")
    vim.wait(150, function()
        return false
    end)
    assert(not vim.api.nvim_buf_is_valid(loading_buffer), "spinner timer stays stopped after close")
    if #vim.api.nvim_list_tabpages() > 1 then
        vim.cmd("tabclose")
    end
end

return function(context)
    assert_stage_1_layout_renders_fallback_header_advancing_spinner_detail_and_pending_stages(context)
    assert_stage_2_layout_shows_pr_title_checked_stage_1_and_hides_checkout_detail(context)
    assert_stage_3_layout_checks_stage_2_and_activates_github_sync(context)
    assert_stage_4_layout_renders_progress_bar_percent_and_current_file_path(context)
    assert_loading_open_update_and_close_manage_buffer_options_and_spinner_timer(context)
end

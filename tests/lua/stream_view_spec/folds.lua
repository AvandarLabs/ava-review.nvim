-- Headless Neovim specs for stream file header fold collapse (`h` / `<Left>`)
-- and synchronized expansion (`l` / `<Right>`) across unified and split modes.
local function get_fold_closed_start(target_window, line_number)
    return vim.api.nvim_win_call(target_window, function()
        return vim.fn.foldclosed(line_number)
    end)
end

local function get_fold_closed_end(target_window, line_number)
    return vim.api.nvim_win_call(target_window, function()
        return vim.fn.foldclosedend(line_number)
    end)
end

local function create_split_fold_stream(context)
    return {
        mode = "split",
        rows = {
            context.create_file_row("a.md", false),
            context.create_hunk_row("a.md", 1),
            {
                kind = "line",
                path = "a.md",
                left = { line = 1, text = "old line content", change = "removed", words = {} },
                right = { line = 1, text = "new line content", change = "added", words = {} },
                target = 1,
            },
            context.create_file_row("b.md", true),
            context.create_hunk_row("b.md", 1),
            {
                kind = "line",
                path = "b.md",
                left = { line = 1, text = "b old", change = "removed", words = {} },
                right = { line = 1, text = "b new", change = "added", words = {} },
                target = 1,
            },
        },
    }
end

local function test_unified_viewed_file_expands_and_collapses_on_header(context)
    local press_key = context.helpers.press_key
    local stream_window = context.draw_and_focus(context.review, context.folded_stream)
    assert(get_fold_closed_start(stream_window, 1) == -1, "unviewed a.md starts expanded")
    assert(
        get_fold_closed_start(stream_window, 4) == 4 and get_fold_closed_end(stream_window, 4) == 8,
        "viewed b.md starts collapsed"
    )

    vim.api.nvim_win_set_cursor(stream_window, { 4, 0 })
    press_key("l")
    assert(get_fold_closed_start(stream_window, 4) == -1, "l expands collapsed viewed file")
    assert(vim.api.nvim_win_get_cursor(stream_window)[1] == 4, "cursor stays on b.md header after l")
    press_key("h")
    assert(
        get_fold_closed_start(stream_window, 4) == 4 and get_fold_closed_end(stream_window, 4) == 8,
        "h on header collapses expanded viewed file"
    )

    press_key("<Right>")
    assert(get_fold_closed_start(stream_window, 4) == -1, "<Right> expands collapsed viewed file")
    vim.api.nvim_win_set_cursor(stream_window, { 4, 8 })
    press_key("<Left>")
    assert(get_fold_closed_start(stream_window, 4) == 4, "<Left> from mid-header collapses viewed file")
    press_key("h")
    assert(get_fold_closed_start(stream_window, 4) == 4, "h on already-collapsed file keeps it collapsed")
    press_key("<Left>")
    assert(get_fold_closed_start(stream_window, 4) == 4, "<Left> on already-collapsed file keeps it collapsed")
end

local function test_closed_fold_expand_ignores_foldopen_and_lands_on_header(context)
    local press_key = context.helpers.press_key
    local stream_window = context.draw_and_focus(context.review, context.folded_stream)
    local original_foldopen = vim.o.foldopen
    local is_ok, foldopen_error = pcall(function()
        vim.o.foldopen = ""
        vim.api.nvim_win_set_cursor(stream_window, { 7, 0 })
        press_key("l")
        assert(get_fold_closed_start(stream_window, 4) == -1, "l expands closed fold even when foldopen is empty")
        assert(vim.api.nvim_win_get_cursor(stream_window)[1] == 4, "l lands on file header line when expanding closed fold")
        press_key("h")
        assert(get_fold_closed_start(stream_window, 4) == 4, "immediate h after l collapses file back")
    end)
    vim.o.foldopen = original_foldopen
    assert(is_ok, tostring(foldopen_error))
end

local function test_unviewed_and_dismissed_files_collapse_with_collapsed_glyph(context)
    local press_key = context.helpers.press_key
    local read_screen_row = context.helpers.read_screen_row
    local mixed_stream = {
        mode = "unified",
        rows = {
            context.create_file_row("a.md", false),
            context.create_hunk_row("a.md", 1),
            context.create_added_row("a.md", 1, "a"),
            { kind = "file", path = "d.md", additions = 1, deletions = 0, viewed = "DISMISSED", folded = false },
            context.create_hunk_row("d.md", 1),
            context.create_added_row("d.md", 1, "d"),
        },
    }
    local stream_window = context.draw_and_focus(context.review, mixed_stream)

    vim.api.nvim_win_set_cursor(stream_window, { 1, 0 })
    press_key("h")
    assert(get_fold_closed_start(stream_window, 1) == 1 and get_fold_closed_end(stream_window, 1) == 3, "h collapses a.md")
    local collapsed_unviewed = read_screen_row(stream_window, 1)
    assert(vim.startswith(collapsed_unviewed, "▸   a.md  +1 -0"), "collapsed unviewed shows ▸: " .. collapsed_unviewed)
    press_key("l")
    assert(get_fold_closed_start(stream_window, 1) == -1, "l re-expands collapsed unviewed file")
    local expanded_unviewed = read_screen_row(stream_window, 1)
    assert(vim.startswith(expanded_unviewed, "▾   a.md  +1 -0"), "re-expanded unviewed restores ▾: " .. expanded_unviewed)
    vim.api.nvim_win_set_cursor(stream_window, { 1, 0 })
    press_key("l")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] > 0, "l on already-expanded header moves cursor right")

    vim.api.nvim_win_set_cursor(stream_window, { 4, 0 })
    press_key("<Left>")
    assert(get_fold_closed_start(stream_window, 4) == 4, "<Left> collapses dismissed file on header")
    local collapsed_dismissed = read_screen_row(stream_window, 4)
    assert(vim.startswith(collapsed_dismissed, "▸ ● d.md  +1 -0"), "collapsed dismissed keeps ● with ▸: " .. collapsed_dismissed)
end

local function test_body_hunk_and_header_only_lines_preserve_horizontal_movement(context)
    local press_key = context.helpers.press_key
    local content_stream = {
        mode = "unified",
        rows = {
            context.create_file_row("a.md", false),
            context.create_hunk_row("a.md", 1),
            context.create_added_row("a.md", 1, "hello world from diff"),
            context.create_file_row("empty.md", false),
        },
    }
    local stream_window = context.draw_and_focus(context.review, content_stream)
    vim.api.nvim_win_set_cursor(stream_window, { 3, 18 })
    press_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 17 and get_fold_closed_start(stream_window, 1) == -1, "h moves left")
    press_key("3h")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 14 and get_fold_closed_start(stream_window, 1) == -1, "3h moves left")
    press_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 13 and get_fold_closed_start(stream_window, 1) == -1, "<Left> moves left")
    press_key("2<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 11 and get_fold_closed_start(stream_window, 1) == -1, "2<Left> moves left")
    press_key("l")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 12 and get_fold_closed_start(stream_window, 1) == -1, "l moves right")
    press_key("2<Right>")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 14 and get_fold_closed_start(stream_window, 1) == -1, "2<Right> moves right")

    vim.api.nvim_win_set_cursor(stream_window, { 2, 6 })
    press_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 5 and get_fold_closed_start(stream_window, 1) == -1, "h on hunk")
    press_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 4 and get_fold_closed_start(stream_window, 1) == -1, "<Left> on hunk")

    vim.api.nvim_win_set_cursor(stream_window, { 4, 8 })
    press_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 7 and get_fold_closed_start(stream_window, 4) == -1, "h on header-only")
    press_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 6 and get_fold_closed_start(stream_window, 4) == -1, "<Left> on header-only")
end

local function test_split_mode_synchronizes_folds_from_both_panes(context)
    local press_key = context.helpers.press_key
    local main_window = context.draw_and_focus(context.review, create_split_fold_stream(context))
    local left_window = context.review.stream.left_win
    assert(left_window and vim.api.nvim_win_is_valid(left_window), "split left_win is open")
    assert(get_fold_closed_start(main_window, 1) == -1 and get_fold_closed_start(left_window, 1) == -1, "split a.md open")
    assert(get_fold_closed_start(main_window, 4) == 4 and get_fold_closed_start(left_window, 4) == 4, "split b.md closed")

    vim.api.nvim_set_current_win(main_window)
    vim.api.nvim_win_set_cursor(main_window, { 4, 0 })
    press_key("l")
    assert(get_fold_closed_start(main_window, 4) == -1 and get_fold_closed_start(left_window, 4) == -1, "split l expands")
    press_key("h")
    assert(get_fold_closed_start(main_window, 4) == 4 and get_fold_closed_start(left_window, 4) == 4, "split h collapses")
    press_key("<Right>")
    assert(get_fold_closed_start(main_window, 4) == -1 and get_fold_closed_start(left_window, 4) == -1, "split <Right> expands")
    press_key("<Left>")
    assert(get_fold_closed_start(main_window, 4) == 4 and get_fold_closed_start(left_window, 4) == 4, "split <Left> collapses")

    vim.api.nvim_set_current_win(left_window)
    vim.api.nvim_win_set_cursor(left_window, { 1, 0 })
    press_key("h")
    assert(get_fold_closed_start(left_window, 1) == 1 and get_fold_closed_start(main_window, 1) == 1, "split left h collapses")
    press_key("<Right>")
    assert(get_fold_closed_start(left_window, 1) == -1 and get_fold_closed_start(main_window, 1) == -1, "split left <Right> expands")
end

local function test_split_mode_body_lines_preserve_horizontal_movement(context)
    local press_key = context.helpers.press_key
    local main_window = context.draw_and_focus(context.review, create_split_fold_stream(context))
    local left_window = context.review.stream.left_win

    vim.api.nvim_set_current_win(main_window)
    vim.api.nvim_win_set_cursor(main_window, { 3, 12 })
    press_key("h")
    assert(vim.api.nvim_win_get_cursor(main_window)[2] == 11, "split main_win h moves left on content line")
    assert(get_fold_closed_start(main_window, 1) == -1 and get_fold_closed_start(left_window, 1) == -1, "does not collapse")

    vim.api.nvim_set_current_win(left_window)
    vim.api.nvim_win_set_cursor(left_window, { 3, 12 })
    press_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(left_window)[2] == 11, "split left_win <Left> moves left on content line")
    assert(get_fold_closed_start(left_window, 1) == -1 and get_fold_closed_start(main_window, 1) == -1, "does not collapse")
end

return function(context)
    test_unified_viewed_file_expands_and_collapses_on_header(context)
    test_closed_fold_expand_ignores_foldopen_and_lands_on_header(context)
    test_unviewed_and_dismissed_files_collapse_with_collapsed_glyph(context)
    test_body_hunk_and_header_only_lines_preserve_horizontal_movement(context)
    test_split_mode_synchronizes_folds_from_both_panes(context)
    test_split_mode_body_lines_preserve_horizontal_movement(context)
    context.draw_and_focus(context.review, context.folded_stream)
end

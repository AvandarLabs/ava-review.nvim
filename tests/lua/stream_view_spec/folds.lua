-- Headless Neovim specs for stream file header fold collapse (`h` / `<Left>`)
-- and synchronized expansion (`l` / `<Right>`) across unified and split modes.
return function(context)
    local create_file_row = context.create_file_row
    local create_hunk_row = context.create_hunk_row
    local create_added_row = context.create_added_row
    local review = context.review
    local folded_stream = context.folded_stream

    local stream_view = require("jpr.views.stream")

    local function press_normal_key(key_sequence)
        local keys = vim.api.nvim_replace_termcodes(key_sequence, true, false, true)
        vim.api.nvim_feedkeys(keys, "xt", false)
    end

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

    local function read_screen_row(target_window, row_number)
        vim.cmd("redraw")
        local top_row, left_column = unpack(vim.fn.win_screenpos(target_window))
        local cells = {}
        for column = left_column, left_column + vim.api.nvim_win_get_width(target_window) - 1 do
            cells[#cells + 1] = vim.fn.screenstring(top_row + row_number - 1, column)
        end
        return table.concat(cells)
    end

    local function draw_and_focus(stream)
        stream_view.draw(review, stream, {})
        local main_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
        vim.api.nvim_set_current_win(main_window)
        return main_window
    end

    local function test_unified_viewed_file_expands_and_collapses_on_header()
        local stream_window = draw_and_focus(folded_stream)
        assert(get_fold_closed_start(stream_window, 1) == -1, "unviewed a.md starts expanded")
        assert(
            get_fold_closed_start(stream_window, 4) == 4 and get_fold_closed_end(stream_window, 4) == 8,
            "viewed b.md starts collapsed"
        )

        vim.api.nvim_win_set_cursor(stream_window, { 4, 0 })
        press_normal_key("l")
        assert(get_fold_closed_start(stream_window, 4) == -1, "l expands collapsed viewed file")
        assert(vim.api.nvim_win_get_cursor(stream_window)[1] == 4, "cursor stays on b.md header after l")
        press_normal_key("h")
        assert(
            get_fold_closed_start(stream_window, 4) == 4 and get_fold_closed_end(stream_window, 4) == 8,
            "h on header collapses expanded viewed file"
        )

        press_normal_key("<Right>")
        assert(get_fold_closed_start(stream_window, 4) == -1, "<Right> expands collapsed viewed file")
        vim.api.nvim_win_set_cursor(stream_window, { 4, 8 })
        press_normal_key("<Left>")
        assert(get_fold_closed_start(stream_window, 4) == 4, "<Left> from mid-header collapses viewed file")
        press_normal_key("h")
        assert(get_fold_closed_start(stream_window, 4) == 4, "h on already-collapsed file keeps it collapsed")
        press_normal_key("<Left>")
        assert(get_fold_closed_start(stream_window, 4) == 4, "<Left> on already-collapsed file keeps it collapsed")
    end

    local function test_closed_fold_expand_ignores_foldopen_and_lands_on_header()
        local stream_window = draw_and_focus(folded_stream)
        local original_foldopen = vim.o.foldopen
        local is_ok, foldopen_error = pcall(function()
            vim.o.foldopen = ""
            vim.api.nvim_win_set_cursor(stream_window, { 7, 0 })
            press_normal_key("l")
            assert(get_fold_closed_start(stream_window, 4) == -1, "l expands closed fold even when foldopen is empty")
            assert(vim.api.nvim_win_get_cursor(stream_window)[1] == 4, "l lands on file header line when expanding closed fold")
            press_normal_key("h")
            assert(get_fold_closed_start(stream_window, 4) == 4, "immediate h after l collapses file back")
        end)
        vim.o.foldopen = original_foldopen
        assert(is_ok, tostring(foldopen_error))
    end

    local function test_unviewed_and_dismissed_files_collapse_with_collapsed_glyph()
        local mixed_stream = {
            mode = "unified",
            rows = {
                create_file_row("a.md", false),
                create_hunk_row("a.md", 1),
                create_added_row("a.md", 1, "a"),
                { kind = "file", path = "d.md", additions = 1, deletions = 0, viewed = "DISMISSED", folded = false },
                create_hunk_row("d.md", 1),
                create_added_row("d.md", 1, "d"),
            },
        }
        local stream_window = draw_and_focus(mixed_stream)

        vim.api.nvim_win_set_cursor(stream_window, { 1, 0 })
        press_normal_key("h")
        assert(
            get_fold_closed_start(stream_window, 1) == 1 and get_fold_closed_end(stream_window, 1) == 3,
            "h on unviewed header collapses a.md"
        )
        local collapsed_unviewed = read_screen_row(stream_window, 1)
        assert(vim.startswith(collapsed_unviewed, "▸   a.md  +1 -0"), "collapsed unviewed shows ▸: " .. collapsed_unviewed)
        press_normal_key("l")
        assert(get_fold_closed_start(stream_window, 1) == -1, "l re-expands collapsed unviewed file")
        local expanded_unviewed = read_screen_row(stream_window, 1)
        assert(vim.startswith(expanded_unviewed, "▾   a.md  +1 -0"), "re-expanded unviewed restores ▾: " .. expanded_unviewed)
        vim.api.nvim_win_set_cursor(stream_window, { 1, 0 })
        press_normal_key("l")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] > 0, "l on already-expanded header moves cursor right")

        vim.api.nvim_win_set_cursor(stream_window, { 4, 0 })
        press_normal_key("<Left>")
        assert(get_fold_closed_start(stream_window, 4) == 4, "<Left> collapses dismissed file on header")
        local collapsed_dismissed = read_screen_row(stream_window, 4)
        assert(vim.startswith(collapsed_dismissed, "▸ ● d.md  +1 -0"), "collapsed dismissed keeps ● with ▸: " .. collapsed_dismissed)
    end

    local function test_body_hunk_and_header_only_lines_preserve_horizontal_movement()
        local content_stream = {
            mode = "unified",
            rows = {
                create_file_row("a.md", false),
                create_hunk_row("a.md", 1),
                create_added_row("a.md", 1, "hello world from diff"),
                create_file_row("empty.md", false),
            },
        }
        local stream_window = draw_and_focus(content_stream)
        vim.api.nvim_win_set_cursor(stream_window, { 3, 18 })
        press_normal_key("h")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 17 and get_fold_closed_start(stream_window, 1) == -1, "h moves left on diff line")
        press_normal_key("3h")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 14 and get_fold_closed_start(stream_window, 1) == -1, "3h moves left by count on diff line")
        press_normal_key("<Left>")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 13 and get_fold_closed_start(stream_window, 1) == -1, "<Left> moves left on diff line")
        press_normal_key("2<Left>")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 11 and get_fold_closed_start(stream_window, 1) == -1, "2<Left> moves left by count on diff line")
        press_normal_key("l")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 12 and get_fold_closed_start(stream_window, 1) == -1, "l moves right on diff line")
        press_normal_key("2<Right>")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 14 and get_fold_closed_start(stream_window, 1) == -1, "2<Right> moves right by count on diff line")

        vim.api.nvim_win_set_cursor(stream_window, { 2, 6 })
        press_normal_key("h")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 5 and get_fold_closed_start(stream_window, 1) == -1, "h moves left on hunk line")
        press_normal_key("<Left>")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 4 and get_fold_closed_start(stream_window, 1) == -1, "<Left> moves left on hunk line")

        vim.api.nvim_win_set_cursor(stream_window, { 4, 8 })
        press_normal_key("h")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 7 and get_fold_closed_start(stream_window, 4) == -1, "h moves left on header-only file")
        press_normal_key("<Left>")
        assert(vim.api.nvim_win_get_cursor(stream_window)[2] == 6 and get_fold_closed_start(stream_window, 4) == -1, "<Left> moves left on header-only file")
    end

    local function create_split_fold_stream()
        return {
            mode = "split",
            rows = {
                create_file_row("a.md", false),
                create_hunk_row("a.md", 1),
                {
                    kind = "line",
                    path = "a.md",
                    left = { line = 1, text = "old line content", change = "removed", words = {} },
                    right = { line = 1, text = "new line content", change = "added", words = {} },
                    target = 1,
                },
                create_file_row("b.md", true),
                create_hunk_row("b.md", 1),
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

    local function test_split_mode_synchronizes_folds_from_both_panes()
        local main_window = draw_and_focus(create_split_fold_stream())
        local left_window = review.stream.left_win
        assert(left_window and vim.api.nvim_win_is_valid(left_window), "split left_win is open")
        assert(get_fold_closed_start(main_window, 1) == -1 and get_fold_closed_start(left_window, 1) == -1, "split a.md starts open in both panes")
        assert(get_fold_closed_start(main_window, 4) == 4 and get_fold_closed_start(left_window, 4) == 4, "split b.md starts closed in both panes")

        vim.api.nvim_set_current_win(main_window)
        vim.api.nvim_win_set_cursor(main_window, { 4, 0 })
        press_normal_key("l")
        assert(get_fold_closed_start(main_window, 4) == -1 and get_fold_closed_start(left_window, 4) == -1, "split l expands b.md in both panes")
        press_normal_key("h")
        assert(get_fold_closed_start(main_window, 4) == 4 and get_fold_closed_start(left_window, 4) == 4, "split h collapses b.md in both panes")
        press_normal_key("<Right>")
        assert(get_fold_closed_start(main_window, 4) == -1 and get_fold_closed_start(left_window, 4) == -1, "split <Right> expands b.md in both panes")
        press_normal_key("<Left>")
        assert(get_fold_closed_start(main_window, 4) == 4 and get_fold_closed_start(left_window, 4) == 4, "split <Left> collapses b.md in both panes")

        vim.api.nvim_set_current_win(left_window)
        vim.api.nvim_win_set_cursor(left_window, { 1, 0 })
        press_normal_key("h")
        assert(get_fold_closed_start(left_window, 1) == 1 and get_fold_closed_start(main_window, 1) == 1, "split h from left_win collapses a.md in both panes")
        press_normal_key("<Right>")
        assert(get_fold_closed_start(left_window, 1) == -1 and get_fold_closed_start(main_window, 1) == -1, "split <Right> from left_win expands a.md in both panes")
    end

    local function test_split_mode_body_lines_preserve_horizontal_movement()
        local main_window = draw_and_focus(create_split_fold_stream())
        local left_window = review.stream.left_win

        vim.api.nvim_set_current_win(main_window)
        vim.api.nvim_win_set_cursor(main_window, { 3, 12 })
        press_normal_key("h")
        assert(vim.api.nvim_win_get_cursor(main_window)[2] == 11, "split main_win h moves left on content line")
        assert(get_fold_closed_start(main_window, 1) == -1 and get_fold_closed_start(left_window, 1) == -1, "split main_win h on content line does not collapse")

        vim.api.nvim_set_current_win(left_window)
        vim.api.nvim_win_set_cursor(left_window, { 3, 12 })
        press_normal_key("<Left>")
        assert(vim.api.nvim_win_get_cursor(left_window)[2] == 11, "split left_win <Left> moves left on content line")
        assert(get_fold_closed_start(left_window, 1) == -1 and get_fold_closed_start(main_window, 1) == -1, "split left_win <Left> on content line does not collapse")
    end

    test_unified_viewed_file_expands_and_collapses_on_header()
    test_closed_fold_expand_ignores_foldopen_and_lands_on_header()
    test_unviewed_and_dismissed_files_collapse_with_collapsed_glyph()
    test_body_hunk_and_header_only_lines_preserve_horizontal_movement()
    test_split_mode_synchronizes_folds_from_both_panes()
    test_split_mode_body_lines_preserve_horizontal_movement()

    -- Restore unified folded_stream state for downstream spec modules.
    draw_and_focus(folded_stream)
end

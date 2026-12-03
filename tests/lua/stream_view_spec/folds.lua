return function(context)
    local create_file_row = context.create_file_row
    local create_hunk_row = context.create_hunk_row
    local create_added_row = context.create_added_row
    local review = context.review
    local folded_stream = context.folded_stream

    local stream_view = require("jpr.views.stream")

    local function press_normal_key(lhs)
        local keys = vim.api.nvim_replace_termcodes(lhs, true, false, true)
        vim.api.nvim_feedkeys(keys, "xt", false)
    end

    local function foldclosed_in(win, line)
        return vim.api.nvim_win_call(win, function()
            return vim.fn.foldclosed(line)
        end)
    end

    local function foldclosedend_in(win, line)
        return vim.api.nvim_win_call(win, function()
            return vim.fn.foldclosedend(line)
        end)
    end

    local function read_screen_row(win, row)
        vim.cmd("redraw")
        local top_row, left_col = unpack(vim.fn.win_screenpos(win))
        local cells = {}
        for column = left_col, left_col + vim.api.nvim_win_get_width(win) - 1 do
            cells[#cells + 1] = vim.fn.screenstring(top_row + row - 1, column)
        end
        return table.concat(cells)
    end

    local function draw_and_focus(stream)
        stream_view.draw(review, stream, {})
        local main_win = vim.fn.win_findbuf(review.stream.buffers.main)[1]
        vim.api.nvim_set_current_win(main_win)
        return main_win
    end

    -- Unified mode: l/<Right> expand and h/<Left> collapse viewed and unviewed files on their headers.
    local stream_win = draw_and_focus(folded_stream)
    assert(foldclosed_in(stream_win, 1) == -1, "unviewed a.md starts expanded")
    assert(foldclosed_in(stream_win, 4) == 4 and foldclosedend_in(stream_win, 4) == 8, "viewed b.md starts collapsed")

    -- Expand collapsed viewed file with l, then collapse back with h.
    vim.api.nvim_win_set_cursor(stream_win, { 4, 0 })
    press_normal_key("l")
    assert(foldclosed_in(stream_win, 4) == -1, "l expands collapsed viewed file")
    assert(vim.api.nvim_win_get_cursor(stream_win)[1] == 4, "cursor stays on b.md header after l")
    press_normal_key("h")
    assert(foldclosed_in(stream_win, 4) == 4 and foldclosedend_in(stream_win, 4) == 8, "h on header collapses expanded viewed file")

    -- Expand with <Right>, collapse from mid-header column with <Left>, and confirm h/<Left> on closed fold stays closed.
    press_normal_key("<Right>")
    assert(foldclosed_in(stream_win, 4) == -1, "<Right> expands collapsed viewed file")
    vim.api.nvim_win_set_cursor(stream_win, { 4, 8 })
    press_normal_key("<Left>")
    assert(foldclosed_in(stream_win, 4) == 4, "<Left> from mid-header collapses viewed file")
    press_normal_key("h")
    assert(foldclosed_in(stream_win, 4) == 4, "h on already-collapsed file keeps it collapsed")
    press_normal_key("<Left>")
    assert(foldclosed_in(stream_win, 4) == 4, "<Left> on already-collapsed file keeps it collapsed")

    -- Expanding a closed fold works even when foldopen does not include hor, and normalizes logical inner cursor line to header.
    local original_foldopen = vim.o.foldopen
    local is_foldopen_ok, foldopen_err = pcall(function()
        vim.o.foldopen = ""
        vim.api.nvim_win_set_cursor(stream_win, { 7, 0 })
        press_normal_key("l")
        assert(foldclosed_in(stream_win, 4) == -1, "l expands closed fold even when foldopen is empty")
        assert(vim.api.nvim_win_get_cursor(stream_win)[1] == 4, "l lands on file header line when expanding closed fold")
        press_normal_key("h")
        assert(foldclosed_in(stream_win, 4) == 4, "immediate h after l collapses file back")
    end)
    vim.o.foldopen = original_foldopen
    assert(is_foldopen_ok, tostring(foldopen_err))

    -- Unviewed file collapses via h on its header, shows collapsed ▸ icon, and re-expands via l; l on expanded header moves right.
    vim.api.nvim_win_set_cursor(stream_win, { 1, 0 })
    press_normal_key("h")
    assert(foldclosed_in(stream_win, 1) == 1 and foldclosedend_in(stream_win, 1) == 3, "h on unviewed header collapses a.md")
    local collapsed_a = read_screen_row(stream_win, 1)
    assert(vim.startswith(collapsed_a, "▸   a.md  +1 -0"), "collapsed unviewed file renders with ▸ glyph: " .. collapsed_a)
    press_normal_key("l")
    assert(foldclosed_in(stream_win, 1) == -1, "l re-expands collapsed unviewed file")
    local expanded_a = read_screen_row(stream_win, 1)
    assert(vim.startswith(expanded_a, "▾   a.md  +1 -0"), "re-expanded unviewed file restores ▾ glyph: " .. expanded_a)
    vim.api.nvim_win_set_cursor(stream_win, { 1, 0 })
    press_normal_key("l")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] > 0, "l on already-expanded header moves cursor right")

    -- Inside file contents (diff line and hunk header), h/<Left>/l/<Right> perform normal horizontal movement and do not collapse.
    local content_stream = {
        mode = "unified",
        rows = {
            create_file_row("a.md", false),
            create_hunk_row("a.md", 1),
            create_added_row("a.md", 1, "hello world from diff"),
            create_file_row("empty.md", false),
        },
    }
    stream_win = draw_and_focus(content_stream)
    vim.api.nvim_win_set_cursor(stream_win, { 3, 18 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 17 and foldclosed_in(stream_win, 1) == -1, "h moves left on diff line")
    press_normal_key("3h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 14 and foldclosed_in(stream_win, 1) == -1, "3h moves left by count on diff line")
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 13 and foldclosed_in(stream_win, 1) == -1, "<Left> moves left on diff line")
    press_normal_key("2<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 11 and foldclosed_in(stream_win, 1) == -1, "2<Left> moves left by count on diff line")
    press_normal_key("l")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 12 and foldclosed_in(stream_win, 1) == -1, "l moves right on diff line")
    press_normal_key("2<Right>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 14 and foldclosed_in(stream_win, 1) == -1, "2<Right> moves right by count on diff line")

    vim.api.nvim_win_set_cursor(stream_win, { 2, 6 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 5 and foldclosed_in(stream_win, 1) == -1, "h moves left on hunk line")
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 4 and foldclosed_in(stream_win, 1) == -1, "<Left> moves left on hunk line")

    -- Header-only file (no body lines) falls back safely to horizontal movement.
    vim.api.nvim_win_set_cursor(stream_win, { 4, 8 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 7 and foldclosed_in(stream_win, 4) == -1, "h moves left on header-only file")
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(stream_win)[2] == 6 and foldclosed_in(stream_win, 4) == -1, "<Left> moves left on header-only file")

    -- Split mode: h/<Left> and l/<Right> keep main_win and left_win folds synchronized from either pane.
    local split_stream = {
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
    local main_win = draw_and_focus(split_stream)
    local left_win = review.stream.left_win
    assert(left_win and vim.api.nvim_win_is_valid(left_win), "split left_win is open")
    assert(foldclosed_in(main_win, 1) == -1 and foldclosed_in(left_win, 1) == -1, "split unviewed a.md starts open in both panes")
    assert(foldclosed_in(main_win, 4) == 4 and foldclosed_in(left_win, 4) == 4, "split viewed b.md starts closed in both panes")

    -- Expand and collapse b.md from main_win with l/h and <Right>/<Left>.
    vim.api.nvim_set_current_win(main_win)
    vim.api.nvim_win_set_cursor(main_win, { 4, 0 })
    press_normal_key("l")
    assert(foldclosed_in(main_win, 4) == -1 and foldclosed_in(left_win, 4) == -1, "split l expands b.md in both panes")
    press_normal_key("h")
    assert(foldclosed_in(main_win, 4) == 4 and foldclosed_in(left_win, 4) == 4, "split h collapses b.md in both panes")
    press_normal_key("<Right>")
    assert(foldclosed_in(main_win, 4) == -1 and foldclosed_in(left_win, 4) == -1, "split <Right> expands b.md in both panes")
    press_normal_key("<Left>")
    assert(foldclosed_in(main_win, 4) == 4 and foldclosed_in(left_win, 4) == 4, "split <Left> collapses b.md in both panes")

    -- Collapse and expand a.md from left_win.
    vim.api.nvim_set_current_win(left_win)
    vim.api.nvim_win_set_cursor(left_win, { 1, 0 })
    press_normal_key("h")
    assert(foldclosed_in(left_win, 1) == 1 and foldclosed_in(main_win, 1) == 1, "split h from left_win collapses a.md in both panes")
    press_normal_key("<Right>")
    assert(foldclosed_in(left_win, 1) == -1 and foldclosed_in(main_win, 1) == -1, "split <Right> from left_win expands a.md in both panes")

    -- Content lines in both split panes retain normal horizontal movement without collapsing.
    vim.api.nvim_set_current_win(main_win)
    vim.api.nvim_win_set_cursor(main_win, { 3, 12 })
    press_normal_key("h")
    assert(vim.api.nvim_win_get_cursor(main_win)[2] == 11, "split main_win h moves left on content line")
    assert(foldclosed_in(main_win, 1) == -1 and foldclosed_in(left_win, 1) == -1, "split main_win h on content line does not collapse")

    vim.api.nvim_set_current_win(left_win)
    vim.api.nvim_win_set_cursor(left_win, { 3, 12 })
    press_normal_key("<Left>")
    assert(vim.api.nvim_win_get_cursor(left_win)[2] == 11, "split left_win <Left> moves left on content line")
    assert(foldclosed_in(left_win, 1) == -1 and foldclosed_in(main_win, 1) == -1, "split left_win <Left> on content line does not collapse")

    -- Restore unified folded_stream state for downstream spec modules.
    draw_and_focus(folded_stream)
end

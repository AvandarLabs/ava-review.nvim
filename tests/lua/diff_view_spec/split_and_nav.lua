local function find_base_window(tab)
    for _, candidate_window in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(candidate_window)):find("ava-review://base/7/README.md", 1, true) then
            return candidate_window
        end
    end
    return nil
end

local function assert_split_diff_and_winhighlight_restore(context)
    local session, main_window, view_mode = require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.view_mode")
    local review, editor_window, readme_buffer = context.review, context.editor_window, context.readme_buffer

    main_window.edit(review, editor_window, "README.md", 1)
    assert(vim.wait(3000, function()
        return context.count_overlay_marks(readme_buffer) > 0
    end), "the overlay is back")
    vim.api.nvim_set_current_win(editor_window)
    vim.api.nvim_set_option_value("winhighlight", "Normal:NormalFloat", { win = editor_window, scope = "local" })
    session.toggle_view()
    assert(view_mode.get() == "split", "the view is split now")
    assert(vim.wait(3000, function()
        return find_base_window(review.tab) ~= nil
    end), "a base window opens")
    local base_window = find_base_window(review.tab)
    assert(vim.deep_equal(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(base_window), 0, -1, false), { "hello", "old" }))
    assert(vim.wo[base_window].diff and vim.wo[editor_window].diff, "both windows are in diff mode")
    local expected_diff_winhighlight = "DiffAdd:AvaReviewDiffAdd,DiffChange:AvaReviewDiffAdd,DiffDelete:AvaReviewDiffDelete,DiffText:AvaReviewDiffAddText"
    assert(vim.wo[base_window].winhighlight:find(expected_diff_winhighlight, 1, true) ~= nil, vim.wo[base_window].winhighlight)
    assert(vim.wo[editor_window].winhighlight:find("Normal:NormalFloat", 1, true) ~= nil, vim.wo[editor_window].winhighlight)
    assert(vim.wo[editor_window].winhighlight:find(expected_diff_winhighlight, 1, true) ~= nil, vim.wo[editor_window].winhighlight)
    assert(context.count_overlay_marks(readme_buffer) == 0 and main_window.find(review) == editor_window)

    vim.cmd.edit(vim.fn.fnameescape(context.worktree .. "/OTHER.md"))
    assert(vim.wait(3000, function()
        return not vim.api.nvim_win_is_valid(base_window)
    end), "the base window closes")
    assert(not vim.wo[editor_window].diff and vim.wo[editor_window].winhighlight == "Normal:NormalFloat")
    vim.api.nvim_set_option_value("winhighlight", "", { win = editor_window, scope = "local" })
end

local function assert_engine_restart_readonly_and_tabclose(context)
    local ava_review, session, main_window, view_mode = require("ava-review"), require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.view_mode")
    local review, editor_window = context.review, context.editor_window

    main_window.edit(review, editor_window, "README.md", 1)
    assert(vim.wait(3000, function()
        return find_base_window(review.tab) ~= nil
    end), "the base window opens again")
    local base_window = find_base_window(review.tab)
    local group_name = ("ava-review-diff-%d"):format(review.tab)
    local report_warn = ava_review.warn
    ava_review.error = function() end
    ava_review.warn = function() end
    local first_client = review.client
    first_client:stop()
    assert(vim.wait(3000, function()
        return review.has_restarted == true and review.client ~= nil and review.client ~= first_client
    end), "first stop restarts the engine")
    review.client:stop()
    assert(vim.wait(3000, function()
        return review.is_read_only == true and review.client == nil
    end), "second stop switches the session to read-only")
    ava_review.error = context.report_error
    ava_review.warn = report_warn
    assert(vim.api.nvim_tabpage_is_valid(review.tab) and vim.api.nvim_win_is_valid(base_window), "read-only keeps the tab and base window")
    vim.cmd.tabclose()
    assert(review.diff == nil and not vim.api.nvim_win_is_valid(base_window))
    assert(not pcall(vim.api.nvim_get_autocmds, { group = group_name }), "the autocommands are gone")

    session.toggle_view()
    assert(view_mode.get() == "unified", "toggled back")
end

local function assert_close_overlay_and_hostile_removed_lines(context)
    local session, main_window, diff_view = require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.views.diff")
    local helpers = context.helpers

    session.start({ worktree = context.worktree, repo = "octo/widgets", number = 8 })
    local second_review = session.current()
    assert(vim.wait(3000, function()
        return second_review.view.pr ~= nil
    end), "the second review syncs")
    main_window.edit(second_review, main_window.find(second_review), "README.md", 1)
    assert(vim.wait(3000, function()
        return context.count_overlay_marks(context.readme_buffer) > 0
    end), "its overlay is drawn")
    session.close_current()
    assert(context.count_overlay_marks(context.readme_buffer) == 0, "closing clears the overlay")

    vim.cmd("tabnew")
    local scratch_window = vim.api.nvim_get_current_win()
    local scratch_buffer = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(scratch_buffer, 0, -1, false, { "first", "second", "third" })
    local hostile = "\27]52;c;cHduZWQ=\7\27[2J\r\0" .. ("x"):rep(100000)
    diff_view.draw_overlay(scratch_buffer, {
        added = { { line = 1, words = {} }, { line = 9, words = {} } },
        removed = { { above = 1, lines = { { text = hostile, words = {} }, { text = "gone", words = {} } } } },
    }, scratch_window)
    assert(vim.fn.winsaveview().topfill == 2, "the removed header shows: topfill " .. vim.fn.winsaveview().topfill)
    vim.cmd("redraw")
    for row = 1, 3 do
        assert(not helpers.read_screen_row(scratch_window, row):find("[%z\1-\31\127]"), ("row %d holds a raw control character"):format(row))
    end
    assert(vim.startswith(helpers.read_screen_row(scratch_window, 1), "^[]52;c;cHduZWQ=^G^[[2J^M^@xxx"))
    assert(vim.startswith(helpers.read_screen_row(scratch_window, 2), "gone"))
    assert(vim.startswith(helpers.read_screen_row(scratch_window, 3), "first"))

    local added_lines = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(scratch_buffer, context.namespace, 0, -1, { details = true })) do
        if mark[4].line_hl_group == "AvaReviewDiffAdd" then
            added_lines[#added_lines + 1] = mark[2]
        end
    end
    assert(vim.deep_equal(added_lines, { 0 }), "only line 1 is added: " .. vim.inspect(added_lines))
end

local function create_two_file_navigation_review(context)
    local session = require("ava-review.session")
    local worktree = context.worktree
    dofile(context.root .. "/plugin/ava-review.lua")
    local navigation_set_viewed_file = vim.fn.tempname()
    vim.env.FAKE_ENGINE_SET_VIEWED_FILE = navigation_set_viewed_file
    vim.fn.writefile({ "second file" }, worktree .. "/OTHER.md")
    vim.fn.writefile({ "helper" }, worktree .. "/helper.txt")
    session.start({ worktree = worktree, repo = "octo/widgets", number = 9 })
    local navigation_review = session.current()
    assert(vim.wait(3000, function()
        return navigation_review.stream ~= nil and navigation_review.stream.layout ~= nil
    end), "navigation review syncs and opens stream")
    local two_file_view = {
        pr = navigation_review.view.pr,
        files = {
            { path = "README.md", additions = 2, deletions = 1, viewed = "UNVIEWED", threads = 0 },
            { path = "OTHER.md", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        },
        tree = { { depth = 0, name = "OTHER.md", file = 1 }, { depth = 0, name = "README.md", file = 0 } },
        viewedCount = 0,
        threadCount = 0,
        draftCount = 0,
        conversationCount = 0,
        sync = { state = "synced", at = 1 },
    }
    navigation_review.view = two_file_view
    return navigation_review, two_file_view, navigation_set_viewed_file
end

local function assert_single_file_gv_and_gf_navigation(context)
    local ava_review, session, main_window, diff_view = require("ava-review"), require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.views.diff")
    local worktree, helpers = context.worktree, context.helpers
    local navigation_review, two_file_view, navigation_set_viewed_file = create_two_file_navigation_review(context)

    local navigation_main_window = main_window.find(navigation_review)
    main_window.edit(navigation_review, navigation_main_window, "OTHER.md", 1)
    assert(vim.wait(3000, function()
        return helpers.has_buffer_map(vim.api.nvim_win_get_buf(navigation_main_window), "n", "gv")
    end), "gv and gF are bound on changed file buffers")

    local other_viewed = vim.deepcopy(two_file_view)
    other_viewed.files[2].viewed, other_viewed.viewedCount = "VIEWED", 1
    vim.fn.writefile({ vim.json.encode(other_viewed) }, navigation_set_viewed_file)
    vim.api.nvim_set_current_win(navigation_main_window)
    ava_review.action("toggle_viewed")
    assert(vim.wait(3000, function()
        return vim.fn.resolve(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(navigation_main_window))) == vim.fn.resolve(worktree .. "/README.md")
    end), "gv on OTHER.md advances to next unviewed file README.md")

    main_window.edit(navigation_review, navigation_main_window, "OTHER.md", 1)
    vim.fn.writefile({ vim.json.encode(two_file_view) }, navigation_set_viewed_file)
    ava_review.action("toggle_viewed")
    assert(vim.wait(3000, function()
        return navigation_review.view.viewedCount == 0
    end), "gv on viewed OTHER.md unmarks it")
    assert(vim.fn.resolve(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(navigation_main_window))) == vim.fn.resolve(worktree .. "/OTHER.md"))

    vim.cmd.edit(vim.fn.fnameescape(worktree .. "/helper.txt"))
    diff_view.reconcile(navigation_review)
    local has_helper_gf = helpers.has_buffer_map(vim.api.nvim_win_get_buf(navigation_main_window), "n", "gF")
    assert(has_helper_gf, "unchanged worktree file in review tab gets tab-aware gF")

    ava_review.action("full_diff")
    assert(vim.wait(3000, function()
        return require("ava-review.views.stream").is_visible(navigation_review) and vim.api.nvim_get_current_buf() == navigation_review.stream.buffers.main
    end), "gF returns to and focuses the full branch diff stream")

    os.remove(navigation_set_viewed_file)
    vim.env.FAKE_ENGINE_SET_VIEWED_FILE = nil
    session.close_current()
end

return function(context)
    assert_split_diff_and_winhighlight_restore(context)
    assert_engine_restart_readonly_and_tabclose(context)
    assert_close_overlay_and_hostile_removed_lines(context)
    assert_single_file_gv_and_gf_navigation(context)
end

local function assert_relative_path_resolution()
    local diff_view = require("ava-review.views.diff")
    local real_worktree = vim.fn.tempname()
    vim.fn.mkdir(real_worktree .. "/docs", "p")
    local linked_worktree = vim.fn.tempname()
    vim.uv.fs_symlink(real_worktree, linked_worktree)
    assert(diff_view.name_to_relative_path(linked_worktree, real_worktree .. "/docs") == "docs")
    assert(diff_view.name_to_relative_path(real_worktree, linked_worktree .. "/gone.md") == "gone.md")
    assert(diff_view.name_to_relative_path(real_worktree, "/etc/hosts") == nil)
    assert(diff_view.name_to_relative_path(real_worktree, real_worktree .. "/docs/../../out.md") == nil)
    assert(diff_view.name_to_relative_path(real_worktree, real_worktree .. "/no/../../out.md") == nil)
    assert(diff_view.name_to_relative_path(real_worktree, real_worktree .. "/no/../in.md") == "in.md")
end

local function assert_worktree_path_safety(context)
    local ava_review, session, main_window = require("ava-review"), require("ava-review.session"), require("ava-review.views.main_window")
    local worktree = context.worktree

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review.view.pr ~= nil
    end), "the review syncs")

    local errors, report_error = {}, ava_review.error
    ava_review.error = function(message)
        errors[#errors + 1] = message
    end
    local outside, not_yet = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.writefile({ "secret" }, outside)
    vim.uv.fs_symlink(outside, worktree .. "/notes.md")
    vim.uv.fs_symlink(not_yet .. ".lua", worktree .. "/dangling.lua")
    vim.uv.fs_symlink(not_yet, worktree .. "/dangling_dir")
    vim.uv.fs_symlink(worktree .. "/loop.md", worktree .. "/loop.md")
    local editor_window = main_window.find(review)
    local start_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(editor_window))
    for _, path in ipairs({ "notes.md", "dangling.lua", "dangling_dir/new.txt", "loop.md", "../escape.txt", "no/../../escape.txt", "./README.md", outside }) do
        errors = {}
        main_window.edit(review, editor_window, path)
        assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(editor_window)) == start_name, path .. " opened")
        assert(#errors == 1 and errors[1]:find("not a plain file path inside the worktree", 1, true), vim.inspect(errors))
    end
    assert(vim.fn.filereadable(not_yet .. ".lua") == 0 and vim.fn.isdirectory(not_yet) == 0, "nothing was created outside")
    for _, path in ipairs({ "deleted.md", "gone/deeper/deleted.md" }) do
        main_window.edit(review, editor_window, path)
        local deleted_buffer = vim.api.nvim_win_get_buf(editor_window)
        assert(vim.b[deleted_buffer].ava_review_deleted_path == path and vim.bo[deleted_buffer].modifiable == false and vim.bo[deleted_buffer].readonly == true)
        assert(vim.deep_equal(vim.api.nvim_buf_get_lines(deleted_buffer, 0, -1, false), { "" }), "deleted file is empty")
    end
    ava_review.error = report_error
    return review, editor_window, report_error
end

local function assert_unified_overlay_and_twin_window(context, review, editor_window, namespace, count_overlay_marks)
    local main_window, diff_view = require("ava-review.views.main_window"), require("ava-review.views.diff")
    main_window.edit(review, editor_window, "README.md", 1)
    local readme_buffer = vim.api.nvim_win_get_buf(editor_window)
    assert(vim.wait(3000, function()
        return count_overlay_marks(readme_buffer) > 0
    end), "the overlay is drawn")
    local has_added_line, removed_text = false, nil
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(readme_buffer, namespace, 0, -1, { details = true })) do
        local details = mark[4]
        if mark[2] == 1 and details.line_hl_group == "AvaReviewDiffAdd" then
            has_added_line = true
        end
        if details.virt_lines then
            removed_text = details.virt_lines[1][1][1]
        end
    end
    assert(has_added_line and removed_text == "old", "added and removed lines drawn: " .. vim.inspect(removed_text))

    vim.api.nvim_set_current_win(editor_window)
    vim.cmd("vsplit")
    local twin_window = vim.api.nvim_get_current_win()
    diff_view.reconcile(review)
    assert(count_overlay_marks(readme_buffer) > 0, "twin window shows README overlay")
    vim.cmd.edit(vim.fn.fnameescape(context.worktree .. "/OTHER.md"))
    local other_buffer = vim.api.nvim_win_get_buf(twin_window)
    vim.wait(100)
    assert(count_overlay_marks(other_buffer) == 0 and count_overlay_marks(readme_buffer) > 0)
    vim.api.nvim_win_close(twin_window, true)
    return readme_buffer
end

local function assert_save_and_cross_tab_close_refresh(context, review, editor_window, readme_buffer, count_overlay_marks)
    local diff_view, worktree, count_requests = require("ava-review.views.diff"), context.worktree, context.count_requests
    vim.api.nvim_set_current_win(editor_window)
    local diffs_before_save = count_requests('"method":"fileDiff"', "README.md")
    vim.cmd("silent write")
    assert(vim.wait(3000, function()
        return count_requests('"method":"fileDiff"', "README.md") > diffs_before_save and count_overlay_marks(readme_buffer) > 0
    end), "the save asks for diff again and redraws")

    vim.cmd("vsplit")
    local closed_window = vim.api.nvim_get_current_win()
    diff_view.reconcile(review)
    vim.cmd("tabnew")
    vim.api.nvim_win_close(closed_window, true)
    vim.cmd.edit(vim.fn.fnameescape(worktree .. "/README.md"))
    local diffs_before_cross_tab_save = count_requests('"method":"fileDiff"', "README.md")
    local is_saved, save_error = pcall(vim.cmd, "silent write")
    assert(is_saved, "cross-tab save succeeds after closing sibling window: " .. tostring(save_error))
    assert(vim.wait(3000, function()
        return count_requests('"method":"fileDiff"', "README.md") > diffs_before_cross_tab_save and count_overlay_marks(readme_buffer) > 0
    end), "remaining valid review window still refreshes overlay on save")
    vim.cmd.tabclose()
    vim.api.nvim_set_current_tabpage(review.tab)
    vim.api.nvim_set_current_win(editor_window)
end

local function has_base_split_window(tab)
    for _, window_id in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(window_id)):find("ava-review://base/", 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function assert_viewed_event_and_failed_diff_retry(context, review, editor_window, count_overlay_marks, report_error)
    local ava_review, session, main_window, diff_view = require("ava-review"), require("ava-review.session"), require("ava-review.views.main_window"), require("ava-review.views.diff")
    local worktree, count_requests = context.worktree, context.count_requests

    session.request(review, "setViewed", { path = "README.md", viewed = true }, function() end)
    assert(vim.wait(3000, function() return review.view.files[1].viewed == "VIEWED" end), "the viewedChanged view is shown")

    local errors = {}
    ava_review.error = function(message) errors[#errors + 1] = message end
    require("ava-review.notify").set_listener(function(kind, message)
        if kind == "error" then errors[#errors + 1] = message end
    end)
    local files = vim.deepcopy(review.view.files)
    for _, path in ipairs({ "BROKEN.md", "NULL.md" }) do
        vim.fn.writefile({ "x" }, worktree .. "/" .. path)
        files[#files + 1] = { path = path, additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 }
    end
    session.show(review, vim.tbl_extend("force", review.view, { files = files }))

    main_window.edit(review, editor_window, "BROKEN.md")
    assert(vim.wait(3000, function() return #errors > 0 and errors[#errors]:find("BROKEN.md is not at the base", 1, true) ~= nil end), vim.inspect(errors))
    local broken_buffer = vim.api.nvim_win_get_buf(editor_window)
    assert(count_overlay_marks(broken_buffer) == 0 and not vim.wo[editor_window].diff and not has_base_split_window(review.tab))

    main_window.edit(review, editor_window, "OTHER.md")
    main_window.edit(review, editor_window, "BROKEN.md")
    diff_view.reconcile(review)
    vim.wait(200)
    assert(count_requests('"method":"fileDiff"', "BROKEN.md") == 1)
    session.toggle_view()
    assert(vim.wait(3000, function() return count_requests('"method":"fileDiff"', "BROKEN.md") == 2 end))
    session.toggle_view()
    assert(vim.wait(3000, function() return count_requests('"method":"fileDiff"', "BROKEN.md") == 3 end))
    assert(count_overlay_marks(broken_buffer) == 0 and not vim.wo[editor_window].diff and not has_base_split_window(review.tab))

    main_window.edit(review, editor_window, "NULL.md")
    assert(vim.wait(3000, function() return #errors > 0 and errors[#errors]:find("no diff for NULL.md", 1, true) ~= nil end), vim.inspect(errors))
    local null_buffer = vim.api.nvim_win_get_buf(editor_window)
    assert(count_overlay_marks(null_buffer) == 0 and not vim.wo[editor_window].diff and not has_base_split_window(review.tab))
    ava_review.error = report_error
end

return function(context)
    local namespace = vim.api.nvim_create_namespace("ava-review-diff")
    local function count_overlay_marks(target)
        return #vim.api.nvim_buf_get_extmarks(target, namespace, 0, -1, {})
    end

    assert_relative_path_resolution()
    local review, editor_window, report_error = assert_worktree_path_safety(context)
    local readme_buffer = assert_unified_overlay_and_twin_window(context, review, editor_window, namespace, count_overlay_marks)
    assert_save_and_cross_tab_close_refresh(context, review, editor_window, readme_buffer, count_overlay_marks)
    assert_viewed_event_and_failed_diff_retry(context, review, editor_window, count_overlay_marks, report_error)

    context.review = review
    context.editor_window = editor_window
    context.readme_buffer = readme_buffer
    context.namespace = namespace
    context.count_overlay_marks = count_overlay_marks
    context.report_error = report_error
end

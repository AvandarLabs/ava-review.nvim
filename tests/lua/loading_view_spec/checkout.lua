local function stub_system_and_notify()
    local original_system = vim.system
    local ava_review_notify = require("ava-review.notify")
    local calls, notifications = {}, {}
    ava_review_notify.set_listener(function(_, message, level)
        notifications[#notifications + 1] = { message = "ava-review: " .. message, level = level }
    end)
    vim.system = function(command, options, on_exit)
        local entry = { command = command, options = options, on_exit = on_exit }
        calls[#calls + 1] = entry
        return {
            kill = function() end,
        }
    end
    local function restore()
        vim.system = original_system
        ava_review_notify.set_listener(nil)
    end
    return calls, notifications, restore
end

local function open_synced_pr_review(context, pr_number)
    local ava_review, session = require("ava-review"), require("ava-review.session")
    ava_review.setup({ binary = context.fake_engine })
    local calls, _, restore = stub_system_and_notify()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree, "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")

    session.open(pr_number)
    assert(#calls == 1, "open starts checkout")
    local pr_tab = vim.api.nvim_get_current_tabpage()
    local checkout_json = vim.json.encode({ worktree = worktree, repo = "octo/widgets", number = pr_number, title = "Fix the widget" })
    calls[1].on_exit({ code = 0, stdout = checkout_json .. "\n", stderr = "" })
    assert(vim.wait(3000, function()
        local active = session.by_tab[pr_tab]
        return active ~= nil and active.stream ~= nil and active.stream.layout ~= nil
    end), "checkout success starts engine, syncs, and renders stream")
    return session.by_tab[pr_tab], worktree, restore
end

local function assert_checkout_stderr_updates_loading_detail_dedupes_reopen_and_closes_tab_on_failure(context)
    local ava_review, session, find_line = require("ava-review"), require("ava-review.session"), context.find_line
    ava_review.setup({ binary = context.fake_engine })
    local calls, notifications, restore = stub_system_and_notify()

    local initial_tab = vim.api.nvim_get_current_tabpage()
    local tabs_before = #vim.api.nvim_list_tabpages()
    session.open(77)
    assert(#calls == 1 and #vim.api.nvim_list_tabpages() == tabs_before + 1, "open invokes vim.system and creates a new tab")
    local loading_tab = vim.api.nvim_get_current_tabpage()
    local loading_buffer = vim.api.nvim_get_current_buf()
    assert(vim.bo[loading_buffer].filetype == "ava-review-loading", "loading tab shows loading buffer")
    assert(find_line(vim.api.nvim_buf_get_lines(loading_buffer, 0, -1, false), "Looking up pull request #77..."))

    assert(type(calls[1].options.stderr) == "function", "passes stderr streaming callback")
    calls[1].options.stderr(nil, "Fetching branch pr-77...\n")
    assert(vim.wait(1000, function()
        return find_line(vim.api.nvim_buf_get_lines(loading_buffer, 0, -1, false), "Fetching branch pr-77...") ~= nil
    end), "stderr updates stage 1 detail live")

    vim.api.nvim_set_current_tabpage(initial_tab)
    session.open(77)
    assert(#calls == 1 and vim.api.nvim_get_current_tabpage() == loading_tab, "duplicate open focuses pending tab")

    calls[1].on_exit({ code = 1, stdout = "", stderr = nil })
    assert(vim.wait(1000, function()
        return #notifications == 1
    end), "checkout failure notifies error")
    assert(notifications[1].level == vim.log.levels.ERROR and notifications[1].message:find("Fetching branch pr-77...", 1, true) ~= nil)
    assert(not vim.api.nvim_tabpage_is_valid(loading_tab) and #vim.api.nvim_list_tabpages() == tabs_before)
    restore()
end

local function assert_checkout_success_renders_stream_and_wipes_loading_buffer(context)
    local review, _, restore = open_synced_pr_review(context, 7)
    assert(review.loading == nil, "stream.draw closes loading state")
    assert(vim.fn.bufnr("ava-review://loading/7") == -1, "loading buffer is wiped after stream.draw")
    restore()
    require("ava-review.session").close_current()
end

local function assert_stream_progress_updates_toast_or_loading_bar_without_echo(context)
    local loading, session, events, notify = require("ava-review.views.loading"), require("ava-review.session"), require("ava-review.session.events"), require("ava-review.notify")
    local review, _, restore = open_synced_pr_review(context, 7)
    notify.clear()
    local echoed, original_echo = {}, vim.api.nvim_echo
    vim.api.nvim_echo = function(chunks)
        echoed[#echoed + 1] = chunks
    end

    events.on_notification(review, "streamProgress", { completed = 8, total = 20, path = "src/a.rs" }, session.show)
    assert(#echoed == 0, "streamProgress uses top-right progress toast instead of nvim_echo")
    local progress_toasts = notify.get_toasts()
    assert(#progress_toasts == 1, "streamProgress opens a progress toast when loading view is closed")
    local toast_text = table.concat(vim.api.nvim_buf_get_lines(progress_toasts[1].buf, 0, -1, false), "\n")
    assert(toast_text:find("8/20 (40%)", 1, true) ~= nil and toast_text:find("src/a.rs", 1, true) ~= nil, toast_text)
    events.on_notification(review, "streamProgress", { completed = 20, total = 20, path = "src/z.rs" }, session.show)
    assert(#notify.get_toasts() == 0, "streamProgress toast closes on completion")

    local editor_window = require("ava-review.views.main_window").find(review)
    vim.api.nvim_set_current_win(editor_window)
    local loading_buffer = loading.open(review, { number = 7, title = "Fix the widget", stage = 3 })
    events.on_notification(review, "streamProgress", { completed = 8, total = 20, path = "src/a.rs" }, session.show)
    local progress_lines = vim.api.nvim_buf_get_lines(loading_buffer, 0, -1, false)
    assert(context.find_line(progress_lines, "████████░░░░░░░░░░░░  8/20 files (40%)"), "streamProgress updates loading bar")
    assert(context.find_line(progress_lines, "src/a.rs"), "streamProgress updates loading path")

    vim.api.nvim_echo = original_echo
    restore()
    session.close_current()
end

local function assert_only_if_free_stream_draw_preserves_user_file_and_diff_apply_avoids_echo(context)
    local session, stream_view, diff_view = require("ava-review.session"), require("ava-review.views.stream"), require("ava-review.views.diff")
    local review, worktree, restore = open_synced_pr_review(context, 7)
    local editor_window = require("ava-review.views.main_window").find(review)
    vim.api.nvim_set_current_win(editor_window)
    vim.cmd.edit(vim.fn.fnameescape(worktree .. "/README.md"))
    local user_buffer = vim.api.nvim_win_get_buf(editor_window)
    stream_view.draw(review, { mode = "unified", rows = {} }, { only_if_free = true })
    assert(vim.api.nvim_win_get_buf(editor_window) == user_buffer, "only_if_free does not replace user-opened file")

    local echoed, original_echo = {}, vim.api.nvim_echo
    vim.api.nvim_echo = function(chunks)
        echoed[#echoed + 1] = chunks
    end
    local diff_namespace = vim.api.nvim_create_namespace("ava-review-diff")
    diff_view.clear(review, editor_window)
    diff_view.apply(review, editor_window)
    assert(vim.wait(3000, function()
        return #vim.api.nvim_buf_get_extmarks(user_buffer, diff_namespace, 0, -1, {}) > 0
    end), "diff.apply draws observable ava-review-diff extmarks")
    assert(#echoed == 0, "diff.apply uses progress toast rather than nvim_echo")

    vim.api.nvim_echo = original_echo
    restore()
    session.close_current()
end

local function assert_spawn_failure_cleans_up_loading_tab_and_allows_retry(context)
    local ava_review, session, ava_review_notify = require("ava-review"), require("ava-review.session"), require("ava-review.notify")
    ava_review.setup({ binary = context.fake_engine })
    local original_system, notifications, spawn_attempts = vim.system, {}, 0
    ava_review_notify.set_listener(function(_, message, level)
        notifications[#notifications + 1] = { message = "ava-review: " .. message, level = level }
    end)
    vim.system = function()
        spawn_attempts = spawn_attempts + 1
        if spawn_attempts == 1 then
            error("ENOENT: failed to spawn")
        end
        return { kill = function() end }
    end

    local tabs_before = #vim.api.nvim_list_tabpages()
    assert(pcall(session.open, 88), "vim.system throw must be caught by session.open")
    assert(#vim.api.nvim_list_tabpages() == tabs_before and vim.fn.bufnr("ava-review://loading/88") == -1)
    assert(#notifications == 1 and notifications[1].level == vim.log.levels.ERROR)
    assert(notifications[1].message:find("ENOENT: failed to spawn", 1, true) ~= nil, notifications[1].message)

    session.open(88)
    assert(spawn_attempts == 2, "pending state cleared so retry launches a new checkout")
    session.close_current()
    vim.system = original_system
    ava_review_notify.set_listener(nil)
end

local function assert_manual_tabclose_kills_pending_checkout_process(context)
    local ava_review, session = require("ava-review"), require("ava-review.session")
    ava_review.setup({ binary = context.fake_engine })
    local original_system, original_notify = vim.system, vim.notify
    local killed_signals, spawn_count = {}, 0
    vim.notify = function() end
    vim.system = function()
        spawn_count = spawn_count + 1
        return {
            kill = function(_, signal)
                killed_signals[#killed_signals + 1] = signal
            end,
        }
    end

    session.open(89)
    assert(spawn_count == 1, "initial checkout spawned")
    vim.cmd("tabclose")
    assert(#killed_signals == 1 and vim.fn.bufnr("ava-review://loading/89") == -1)

    session.open(89)
    assert(spawn_count == 2, "manual :tabclose cleared pending state so reopen launches checkout")
    session.close_current()
    vim.system, vim.notify = original_system, original_notify
    require("ava-review.notify").set_listener(nil)
end

local function assert_tcd_failure_cleans_up_loading_tab(context)
    local ava_review, session = require("ava-review"), require("ava-review.session")
    ava_review.setup({ binary = context.fake_engine })
    local calls, notifications, restore = stub_system_and_notify()
    local tabs_before = #vim.api.nvim_list_tabpages()
    session.open(90)
    local missing_worktree_json = vim.json.encode({
        worktree = vim.fn.tempname() .. "/missing-worktree-dir",
        repo = "octo/widgets",
        number = 90,
        title = "Broken worktree",
    })
    calls[1].on_exit({ code = 0, stdout = missing_worktree_json .. "\n", stderr = "" })
    assert(vim.wait(1000, function()
        return #notifications >= 1
    end), "tcd failure notifies error")
    assert(notifications[1].level == vim.log.levels.ERROR and #vim.api.nvim_list_tabpages() == tabs_before)
    assert(vim.fn.bufnr("ava-review://loading/90") == -1 and next(session.by_tab) == nil)
    restore()
end

local function assert_user_file_in_pending_tab_is_preserved(context)
    local ava_review, session = require("ava-review"), require("ava-review.session")
    ava_review.setup({ binary = context.fake_engine })
    local calls, _, restore = stub_system_and_notify()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree, "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    vim.fn.writefile({ "keep my notes" }, worktree .. "/notes.txt")

    session.open(91)
    local pr_tab = vim.api.nvim_get_current_tabpage()
    vim.cmd.edit(vim.fn.fnameescape(worktree .. "/notes.txt"))
    local user_buffer = vim.api.nvim_get_current_buf()
    local checkout_json = vim.json.encode({ worktree = worktree, repo = "octo/widgets", number = 91, title = "User file test" })
    calls[1].on_exit({ code = 0, stdout = checkout_json .. "\n", stderr = "" })
    assert(vim.wait(3000, function()
        local active = session.by_tab[pr_tab]
        return active ~= nil and active.stream ~= nil and active.stream.layout ~= nil
    end), "session started and synced after user opened file in pending tab")

    local editor_window = require("ava-review.views.main_window").find(session.by_tab[pr_tab])
    assert(vim.api.nvim_win_get_buf(editor_window) == user_buffer and vim.fn.bufnr("ava-review://loading/91") == -1)
    restore()
    session.close_current()
end

return function(context)
    assert_checkout_stderr_updates_loading_detail_dedupes_reopen_and_closes_tab_on_failure(context)
    assert_checkout_success_renders_stream_and_wipes_loading_buffer(context)
    assert_stream_progress_updates_toast_or_loading_bar_without_echo(context)
    assert_only_if_free_stream_draw_preserves_user_file_and_diff_apply_avoids_echo(context)
    assert_spawn_failure_cleans_up_loading_tab_and_allows_retry(context)
    assert_manual_tabclose_kills_pending_checkout_process(context)
    assert_tcd_failure_cleans_up_loading_tab(context)
    assert_user_file_in_pending_tab_is_preserved(context)
end

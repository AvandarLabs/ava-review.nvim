-- Unit and integration specs for active comment mode resolution, UI indicators
-- (statusline + diff sidebar header), `gm` / `:AvaReview comment-mode`, and `<C-g>` sync.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local comment_mode = require("ava-review.comments.mode")
local compose = require("ava-review.comments.compose")
local diff_view = require("ava-review.views.diff")
local ava_review = require("ava-review")
local notify = require("ava-review.notify")
local panel_view = require("ava-review.views.panel")
local session = require("ava-review.session")
local view_mode = require("ava-review.view_mode")

local notifications = {}
notify.set_listener(function(_, message, level)
    notifications[#notifications + 1] = { text = message, level = level }
end)

local function clear_notifications()
    for index = #notifications, 1, -1 do
        notifications[index] = nil
    end
end

local function has_notification(needle, level)
    for _, entry in ipairs(notifications) do
        if entry.text:find(needle, 1, true) ~= nil and (level == nil or entry.level == level) then
            return true
        end
    end
    return false
end

local function read_panel_comment_line(review)
    local line_number = review.panel and review.panel.comment_mode_line
    assert(type(line_number) == "number", "panel.comment_mode_line is recorded")
    return vim.api.nvim_buf_get_lines(review.panel.buf, line_number - 1, line_number, false)[1]
end

local function test_is_valid_mode_accepts_only_github_and_local()
    assert(comment_mode.is_valid_mode("github") == true, "github is valid")
    assert(comment_mode.is_valid_mode("local") == true, "local is valid")
    assert(comment_mode.is_valid_mode("other") == false, "other is invalid")
    assert(comment_mode.is_valid_mode(nil) == false, "nil is invalid")
end

local function test_build_badge_from_mode_wraps_mode_and_defaults_nil_to_github()
    assert(comment_mode.build_badge_from_mode("github") == "[github]", "github badge")
    assert(comment_mode.build_badge_from_mode("local") == "[local]", "local badge")
    assert(comment_mode.build_badge_from_mode(nil) == "[github]", "nil defaults to [github]")
end

local function test_toggle_mode_value_flips_between_github_and_local()
    assert(comment_mode.toggle_mode_value("github") == "local", "github toggles to local")
    assert(comment_mode.toggle_mode_value("local") == "github", "local toggles to github")
    assert(comment_mode.toggle_mode_value(nil) == "local", "nil toggles from default github to local")
end

local function test_active_mode_resolution_defaults_to_github_and_locks_unlinked_local_sessions()
    assert(comment_mode.is_unlinked_local_session(nil) == false, "nil is not unlinked local")
    assert(comment_mode.is_unlinked_local_session({}) == false, "empty table is not unlinked local")
    assert(
        comment_mode.is_unlinked_local_session({ number = 7, mode = "pr", view = { pr = { number = 7 } } }) == false,
        "linked PR is not unlinked local"
    )
    assert(
        comment_mode.is_unlinked_local_session({ mode = "local", view = { localContext = { branch = "feat/x" } } }) == true,
        "local mode without pr is unlinked local"
    )
    assert(
        comment_mode.is_unlinked_local_session({ mode = "local", view = { pr = { number = 7 } } }) == false,
        "session with view.pr is linked even if mode field has not updated yet"
    )
    assert(
        comment_mode.is_unlinked_local_session({ view = { localContext = { branch = "feat/x" } } }) == true,
        "session without number and with localContext is unlinked local"
    )

    assert(comment_mode.get_active_mode_from_session(nil) == "github", "nil defaults to github")
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", view = { pr = { number = 7 } } }) == "github",
        "linked PR defaults to github"
    )
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", compose_destination = "local", view = { pr = { number = 7 } } }) == "local",
        "linked PR respects sticky local compose_destination"
    )
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", compose_destination = "github", view = { pr = { number = 7 } } }) == "github",
        "linked PR respects sticky github compose_destination"
    )
    assert(
        comment_mode.get_active_mode_from_session({ mode = "local", compose_destination = "github", view = { localContext = { branch = "feat/x" } } }) == "local",
        "unlinked local session always resolves to local"
    )
end

local function setup_pr_review(setup_options)
    view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree, "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    vim.fn.writefile({ "unchanged file" }, worktree .. "/unchanged.txt")

    local options = vim.tbl_deep_extend("force", {
        binary = root .. "/tests/lua/fixtures/fake_engine.sh",
    }, setup_options or {})
    ava_review.setup(options)

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review.view.pr ~= nil and review.panel ~= nil and review.stream ~= nil and review.stream.layout ~= nil
    end), "PR review session initialized")
    return review, worktree
end

local function assert_gm_toggles_and_persists_for_new_comments(review)
    assert(ava_review.statusline():find("PR #7 · [github]", 1, true) ~= nil, "initial statusline shows [github]: " .. ava_review.statusline())
    assert(read_panel_comment_line(review) == "comments: [github] (gm)", "initial sidebar pill: " .. tostring(read_panel_comment_line(review)))

    clear_notifications()
    vim.api.nvim_set_current_win(review.panel.win)
    helpers.press_key("gm")
    assert(review.compose_destination == "local", "gm sets sticky compose_destination to local")
    assert(ava_review.statusline():find("PR #7 · [local]", 1, true) ~= nil, "statusline updated to [local]: " .. ava_review.statusline())
    assert(read_panel_comment_line(review) == "comments: [local] (gm)", "sidebar updated to [local]: " .. tostring(read_panel_comment_line(review)))
    assert(has_notification("comment mode: [local]", vim.log.levels.INFO), "gm notifies new mode")

    helpers.press_key("gp")
    local local_compose_window = helpers.find_floating_window("[local]")
    assert(local_compose_window ~= nil, "gp opens [local] compose after gm")
    assert(helpers.window_title(local_compose_window) == " [local] PR Conversation ", helpers.window_title(local_compose_window))
    return local_compose_window
end

local function assert_compose_ctrl_g_and_command_sync_update_all_ui(review, compose_window)
    helpers.press_key("<C-g>")
    assert(helpers.window_title(compose_window) == " [github] PR Conversation ", helpers.window_title(compose_window))
    assert(review.compose_destination == "github", "<C-g> in Normal mode persists github")
    assert(read_panel_comment_line(review) == "comments: [github] (gm)", "sidebar updates live during Normal <C-g>")
    assert(ava_review.statusline():find("PR #7 · [github]", 1, true) ~= nil, "statusline updates live during Normal <C-g>")

    helpers.press_key("i<C-g><Esc>")
    assert(helpers.window_title(compose_window) == " [local] PR Conversation ", helpers.window_title(compose_window))
    assert(review.compose_destination == "local", "<C-g> in Insert mode persists local")
    assert(read_panel_comment_line(review) == "comments: [local] (gm)", "sidebar updates live during Insert <C-g>")
    assert(ava_review.statusline():find("PR #7 · [local]", 1, true) ~= nil, "statusline updates live during Insert <C-g>")

    clear_notifications()
    ava_review.command({ "comment-mode", "github" })
    assert(review.compose_destination == "github", ":AvaReview comment-mode github sets github")
    assert(helpers.window_title(compose_window) == " [github] PR Conversation ", "open compose title synced by :AvaReview comment-mode")
    assert(read_panel_comment_line(review) == "comments: [github] (gm)", "sidebar synced by :AvaReview comment-mode")
    assert(ava_review.statusline():find("PR #7 · [github]", 1, true) ~= nil, "statusline synced by :AvaReview comment-mode")
    assert(has_notification("comment mode: [github]", vim.log.levels.INFO), ":AvaReview comment-mode notifies")
    compose.close(review)
end

local function assert_pill_click_toggles_comment_mode(review)
    ava_review.command({ "comment-mode" })
    assert(review.compose_destination == "local", "bare :AvaReview / :AvaRev comment-mode toggles to local")
    assert(read_panel_comment_line(review) == "comments: [local] (gm)", "sidebar reflects bare toggle")

    local original_getmousepos = vim.fn.getmousepos
    local is_click_ok, click_error = pcall(function()
        vim.fn.getmousepos = function()
            return { winid = review.panel.win, line = review.panel.comment_mode_line, column = 12 }
        end
        vim.api.nvim_set_current_win(review.panel.win)
        helpers.press_key("<LeftMouse>")
        assert(review.compose_destination == "github", "clicking comment_mode_line toggles back to github")
        assert(read_panel_comment_line(review) == "comments: [github] (gm)", "sidebar updates after pill click")
        assert(ava_review.statusline():find("PR #7 · [github]", 1, true) ~= nil, "statusline updates after pill click")
    end)
    vim.fn.getmousepos = original_getmousepos
    assert(is_click_ok, tostring(click_error))
end

local function assert_tab_aware_gm_and_key_overrides(review, worktree)
    local main_window = require("ava-review.views.main_window").find(review)
    vim.api.nvim_set_current_win(main_window)
    vim.cmd.edit(vim.fn.fnameescape(worktree .. "/unchanged.txt"))
    diff_view.reconcile(review)
    local unchanged_buffer = vim.api.nvim_win_get_buf(main_window)
    local unchanged_map = helpers.find_buffer_map(unchanged_buffer, "n", "gm")
    assert(unchanged_map ~= nil and unchanged_map.expr == 1, "unchanged worktree buffer binds tab-aware gm")
    assert(unchanged_map.callback() == "<Plug>(ava-review-comment-mode)", "tab-aware gm returns <Plug>(ava-review-comment-mode) inside review tab")
    helpers.press_key("gm")
    assert(review.compose_destination == "local", "tab-aware gm toggles mode in unchanged worktree buffer")

    local review_tab = review.tab
    require("ava-review.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    assert(session.current() == nil, "fresh non-review tab has no active review session")
    assert(unchanged_map.callback() == "gm", "tab-aware gm falls through to native gm outside review tabs")
    vim.cmd("tabclose")
    vim.api.nvim_set_current_tabpage(review_tab)

    ava_review.setup({ binary = root .. "/tests/lua/fixtures/fake_engine.sh", keys = { comment_mode = "gM" } })
    panel_view.render(review, review.view)
    assert(read_panel_comment_line(review) == "comments: [local] (gM)", "custom key hint rendered in sidebar")

    ava_review.setup({ binary = root .. "/tests/lua/fixtures/fake_engine.sh", keys = { comment_mode = false } })
    panel_view.render(review, review.view)
    assert(read_panel_comment_line(review) == "comments: [local]", "disabled key omits hint in sidebar")
    assert(vim.fn.maparg("<Plug>(ava-review-comment-mode)", "n") ~= "", "<Plug>(ava-review-comment-mode) stays defined when key disabled")
end

local function test_linked_pr_mode_toggles_update_indicators_and_compose_floats()
    local review, worktree = setup_pr_review()
    local compose_window = assert_gm_toggles_and_persists_for_new_comments(review)
    assert_compose_ctrl_g_and_command_sync_update_all_ui(review, compose_window)
    assert_pill_click_toggles_comment_mode(review)
    assert_tab_aware_gm_and_key_overrides(review, worktree)
    session.close_current()
    ava_review.setup({})
end

local function create_unlinked_local_session_fixture()
    ava_review.setup({})
    local tab = vim.api.nvim_get_current_tabpage()
    local panel_buffer = vim.api.nvim_create_buf(false, true)
    vim.cmd("vsplit")
    local panel_window = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(panel_window, panel_buffer)
    local local_view = {
        localContext = { branch = "feat/local", baseRef = "main", baseSha = "base1" },
        files = { { path = "a.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0, isLocalOnly = true } },
        viewedCount = 0,
        threadCount = 0,
        sync = { state = "never" },
    }
    local local_session = {
        mode = "local",
        tab = tab,
        branch = "feat/local",
        base_ref = "main",
        view = local_view,
        panel = { buf = panel_buffer, win = panel_window, paths = {}, rows = {}, selectable_lines = {}, collapsed_dirs = {} },
    }
    session.by_tab[tab] = local_session
    panel_view.render(local_session, local_view)
    return local_session, tab, panel_window, panel_buffer
end

local function test_unlinked_local_session_locks_mode_with_feedback_and_unlocks_on_upgrade()
    local local_session, tab, panel_window, panel_buffer = create_unlinked_local_session_fixture()
    assert(read_panel_comment_line(local_session) == "comments: [local]", "unlinked local sidebar omits (gm)")
    assert(ava_review.statusline():find("LOCAL feat/local · [local]", 1, true) ~= nil, "unlinked local statusline shows [local]")

    clear_notifications()
    assert(session.toggle_comment_mode(local_session) == false, "toggle refuses in unlinked local session")
    assert(local_session.compose_destination == nil, "compose_destination stays untouched")
    assert(has_notification("locked to [local] in local review", vim.log.levels.INFO), "locked-local feedback emitted")

    clear_notifications()
    assert(session.set_comment_mode(local_session, "github") == false, "set github refuses in unlinked local session")
    assert(has_notification("locked to [local] in local review", vim.log.levels.INFO), "set github emits locked-local feedback")

    clear_notifications()
    assert(session.set_comment_mode(local_session, "local") == true, "set local succeeds without error")
    assert(local_session.compose_destination == nil, "set local keeps compose_destination nil for future PR upgrade")
    assert(has_notification("comment mode: [local]", vim.log.levels.INFO), "set local confirms [local]")

    local linked_view = {
        pr = { number = 7, owner = "octo", repo = "widgets", title = "Upgraded", headSha = "h1", baseSha = "b1" },
        files = { { path = "a.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 } },
        viewedCount = 0,
        threadCount = 0,
        sync = { state = "synced", at = 100 },
    }
    local_session.is_read_only = true -- skip stream/diff RPCs during pure upgrade test
    session.show(local_session, linked_view)
    assert(read_panel_comment_line(local_session) == "comments: [github] (gm)", "PR upgrade switches sidebar to [github] (gm)")
    assert(ava_review.statusline():find("PR #7 · [read-only] · [github]", 1, true) ~= nil, "PR upgrade switches statusline to [github]")

    session.by_tab[tab] = nil
    pcall(vim.api.nvim_win_close, panel_window, true)
    pcall(vim.api.nvim_buf_delete, panel_buffer, { force = true })
end

local function test_read_only_session_blocks_comment_mode_toggles_and_sets()
    local read_only_session = {
        mode = "pr",
        number = 7,
        is_read_only = true,
        view = { pr = { number = 7, title = "Read-only" } },
    }

    clear_notifications()
    assert(session.toggle_comment_mode(read_only_session) == false, "read-only session blocks toggle")
    assert(read_only_session.compose_destination == nil, "read-only toggle does not mutate compose_destination")
    assert(has_notification("read-only", vim.log.levels.ERROR), "read-only error emitted")

    clear_notifications()
    assert(session.set_comment_mode(read_only_session, "local") == false, "read-only session blocks set_comment_mode")
    assert(read_only_session.compose_destination == nil, "read-only set does not mutate compose_destination")
    assert(has_notification("read-only", vim.log.levels.ERROR), "read-only error emitted on set_comment_mode")
end

test_is_valid_mode_accepts_only_github_and_local()
test_build_badge_from_mode_wraps_mode_and_defaults_nil_to_github()
test_toggle_mode_value_flips_between_github_and_local()
test_active_mode_resolution_defaults_to_github_and_locks_unlinked_local_sessions()
test_linked_pr_mode_toggles_update_indicators_and_compose_floats()
test_unlinked_local_session_locks_mode_with_feedback_and_unlocks_on_upgrade()
test_read_only_session_blocks_comment_mode_toggles_and_sets()

print("comment_mode_spec: ok")

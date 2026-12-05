-- Multi-tab shared ReviewCore, state fan-out, deduplicated toasts, crash
-- propagation, refcounted engine shutdown, and :AvaReview open tab reuse specs.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local main_window = require("ava-review.views.main_window")
local notify = require("ava-review.notify")
local panel_view = require("ava-review.views.panel")
local session = require("ava-review.session")
local stream_view = require("ava-review.views.stream")
local view_mode = require("ava-review.view_mode")

local fake_engine = root .. "/tests/lua/fixtures/fake_engine.sh"

local function panel_text(tab_session)
    return table.concat(vim.api.nvim_buf_get_lines(tab_session.panel.buf, 0, -1, false), "\n")
end

local function has_virtual_line_text(buffer_id, needle)
    for _, extmark in ipairs(vim.api.nvim_buf_get_extmarks(buffer_id, -1, 0, -1, { details = true })) do
        for _, virtual_line in ipairs(extmark[4].virt_lines or {}) do
            for _, chunk in ipairs(virtual_line) do
                if type(chunk[1]) == "string" and chunk[1]:find(needle, 1, true) ~= nil then
                    return true
                end
            end
        end
    end
    return false
end

local function create_two_tab_review()
    vim.o.columns = 180
    view_mode.path = vim.fn.tempname()
    local engine_log = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = engine_log
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    vim.fn.writefile({ "local x = 1" }, worktree .. "/src/main.lua")

    ava_review.setup({ binary = fake_engine, agent_load_toggleterm = false, view = "unified" })
    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local tab1 = session.current()
    assert(vim.wait(3000, function()
        return tab1.ready == true and tab1.view.pr ~= nil and tab1.panel ~= nil and tab1.stream ~= nil and tab1.stream.layout ~= nil
    end), "tab1 initialized and synced")

    require("ava-review.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    local tab2_handle = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(worktree))
    local tab2 = session.attach_tab_session(tab1.core, tab2_handle, { is_cloned = true, stream_opened = true })
    panel_view.open(tab2)
    main_window.edit(tab2, main_window.find(tab2), "src/main.lua")
    return tab1, tab2, engine_log
end

local function test_sibling_tabs_share_engine_client_and_use_distinct_buf_keys()
    local tab1, tab2 = create_two_tab_review()
    assert(tab1.client == tab2.client, "sibling tabs share one engine client")
    assert(session.buf_key(tab1) == "7", "first tab uses PR number as buf_key")
    assert(session.buf_key(tab2) == "7-tab" .. tostring(tab2.tab), "second tab uses -tab<id> buf_key")
    helpers.close_all_review_tabs(session)
end

local function test_viewed_and_collapsed_dirs_sync_without_auto_advancing_sibling_tab()
    local tab1, tab2, engine_log = create_two_tab_review()
    vim.api.nvim_set_current_tabpage(tab1.tab)
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local tab2_buffer_before = vim.api.nvim_win_get_buf(main_window.find_existing(tab2))
    session.request(tab1, "setViewed", { path = "README.md", viewed = true }, function(updated_view)
        panel_view.advance_after_viewed(tab1, updated_view, { "README.md" }, { focus_next = false })
    end)
    assert(vim.wait(2000, function()
        return panel_text(tab1):find("1/1", 1, true) ~= nil and panel_text(tab2):find("1/1", 1, true) ~= nil
    end), "viewed status synced to both panels")
    assert(vim.api.nvim_win_get_buf(main_window.find_existing(tab2)) == tab2_buffer_before, "Tab 2 open file does not auto-advance")

    local stream_before = #helpers.read_requests(engine_log, "stream")
    local tree_view = vim.deepcopy(tab1.view)
    tree_view.files = {
        { path = "src/main.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        { path = "README.md", additions = 2, deletions = 1, viewed = "VIEWED", threads = 1 },
    }
    tree_view.tree = { { depth = 0, name = "src/" }, { depth = 1, name = "main.lua", file = 0 }, { depth = 0, name = "README.md", file = 1 } }
    tree_view.collapsedDirs = { "src" }
    session.show_panel_only(tab1, tree_view)
    assert(panel_text(tab1):find("main.lua", 1, true) == nil and panel_text(tab2):find("main.lua", 1, true) == nil)
    assert(#helpers.read_requests(engine_log, "stream") == stream_before, "setCollapsed did not refresh stream")
    helpers.close_all_review_tabs(session)
end

local function test_local_comments_and_comment_mode_sync_across_sibling_tabs()
    local tab1, tab2 = create_two_tab_review()
    session.request(tab1, "comment", {
        anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
        body = "check this",
        origin = "local",
    }, function() end)
    assert(vim.wait(2000, function()
        return panel_text(tab1):find("local unsent 1", 1, true) ~= nil and panel_text(tab2):find("local unsent 1", 1, true) ~= nil
    end), "threadsChanged synced localUnsentCount to both panels")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    assert(session.toggle_comment_mode(tab1) == true, "toggle comment mode succeeds on Tab 1")
    assert(panel_text(tab1):find("comments: [local] (gm)", 1, true) ~= nil and panel_text(tab2):find("comments: [local] (gm)", 1, true) ~= nil)
    assert(session.set_comment_mode(tab2, "github") == true, "set comment mode succeeds on Tab 2")
    assert(panel_text(tab1):find("comments: [github] (gm)", 1, true) ~= nil)
    helpers.close_all_review_tabs(session)
end

local function test_panel_hide_viewed_filter_stays_tab_local()
    local tab1, tab2 = create_two_tab_review()
    local mixed_view = vim.deepcopy(tab1.view)
    mixed_view.files = {
        { path = "README.md", additions = 2, deletions = 1, viewed = "VIEWED", threads = 1 },
        { path = "src/main.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
    }
    mixed_view.tree = { { depth = 0, name = "README.md", file = 0 }, { depth = 0, name = "src/main.lua", file = 1 } }
    session.show_panel_only(tab1, mixed_view)
    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(tab1.panel.win)
    helpers.press_key("u")
    assert(panel_text(tab1):find("filter: [u] unviewed only", 1, true) ~= nil and panel_text(tab2):find("filter: [u] all files", 1, true) ~= nil)
    assert(panel_text(tab1):find("README.md", 1, true) == nil and panel_text(tab2):find("README.md", 1, true) ~= nil)
    helpers.close_all_review_tabs(session)
end

local function test_expand_threads_expands_diff_extmarks_and_refreshes_sibling_stream()
    local tab1, tab2, engine_log = create_two_tab_review()
    vim.api.nvim_set_current_tabpage(tab1.tab)
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local readme_buffer = vim.api.nvim_get_current_buf()
    local thread_namespace = vim.api.nvim_get_namespaces()["ava-review-threads"]
    assert(vim.wait(2000, function()
        return #vim.api.nvim_buf_get_extmarks(readme_buffer, thread_namespace, 0, -1, {}) > 0
    end), "collapsed thread marker drawn on README.md")
    assert(not has_virtual_line_text(readme_buffer, "nit: rename this"), "thread starts collapsed")

    vim.api.nvim_set_current_tabpage(tab2.tab)
    stream_view.show(tab2, { focus = false })
    assert(vim.wait(2000, function()
        return stream_view.is_visible(tab2) and tab2.stream.layout ~= nil
    end), "Tab 2 stream visible")
    local stream_requests_before = #helpers.read_requests(engine_log, "stream")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.expand_current()
    assert(vim.wait(2000, function()
        return has_virtual_line_text(readme_buffer, "nit: rename this")
            and #helpers.read_requests(engine_log, "stream") > stream_requests_before
    end), "expand_current expands inline thread virtual lines and refreshes sibling Tab 2 stream")
    helpers.close_all_review_tabs(session)
end

local function test_agent_replied_event_emits_single_toast_across_sibling_tabs()
    local tab1 = create_two_tab_review()
    local toasts = {}
    notify.set_listener(function(kind, message)
        toasts[#toasts + 1] = { kind = kind, message = message }
    end)
    session.on_notification(tab1, "event", {
        type = "agentReplied",
        author = "claude",
        file = "README.md",
        line = 2,
        threadId = "loc-1",
        view = tab1.view,
    })
    notify.set_listener(nil)
    local reply_toasts = vim.tbl_filter(function(entry)
        return entry.message:find("claude replied on README.md:2", 1, true) ~= nil
    end, toasts)
    assert(#reply_toasts == 1, "agentReplied emits exactly one toast across sibling tabs")
    helpers.close_all_review_tabs(session)
end

local function test_ava_review_open_reuses_existing_pr_tab()
    local tab1, tab2 = create_two_tab_review()
    vim.api.nvim_set_current_tabpage(tab2.tab)
    session.open(7, "octo/widgets")
    assert(vim.api.nvim_get_current_tabpage() == tab2.tab, ":AvaReview open stays on current tab of PR #7")
    require("ava-review.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    local non_review_tab = vim.api.nvim_get_current_tabpage()
    session.open(7, "octo/widgets")
    local jumped_tab = vim.api.nvim_get_current_tabpage()
    assert(jumped_tab == tab1.tab or jumped_tab == tab2.tab, ":AvaReview open jumps to an existing PR #7 tab")
    vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(non_review_tab))
    helpers.close_all_review_tabs(session)
end

local function test_shared_engine_stays_alive_until_last_review_tab_closes()
    local tab1, tab2, engine_log = create_two_tab_review()
    local shared_client = tab2.client
    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.close_current()
    assert(not vim.api.nvim_tabpage_is_valid(tab1.tab) and vim.api.nvim_tabpage_is_valid(tab2.tab))
    assert(#helpers.read_requests(engine_log, "shutdown") == 0 and not shared_client.is_exited)

    local sync_before = #helpers.read_requests(engine_log, "sync")
    vim.api.nvim_set_current_tabpage(tab2.tab)
    session.sync_current()
    assert(vim.wait(2000, function()
        return #helpers.read_requests(engine_log, "sync") == sync_before + 1
    end), "Tab 2 still syncs with shared engine after Tab 1 closes")

    session.close_current()
    assert(vim.wait(2000, function()
        return shared_client.is_exited == true and tab2.core.closing == true
    end), "engine shuts down once the last review tab closes")
    assert(next(session.by_tab) == nil, "no sessions remain registered")
end

local function test_crash_propagates_read_only_to_all_tabs_with_single_toast()
    local tab1, tab2 = create_two_tab_review()
    local errors = {}
    notify.set_listener(function(kind, message)
        if kind == "error" then
            errors[#errors + 1] = message
        end
    end)

    tab1.has_restarted = true
    session.on_exit(tab1, 1, "boom", tab1.client)
    notify.set_listener(nil)

    assert(tab1.is_read_only == true and tab2.is_read_only == true, "both tabs enter read-only mode")
    assert(panel_text(tab1):find("[read-only]", 1, true) ~= nil and panel_text(tab2):find("[read-only]", 1, true) ~= nil)
    assert(#errors == 1, "read-only crash emits exactly one error toast")
    helpers.close_all_review_tabs(session)
end

test_sibling_tabs_share_engine_client_and_use_distinct_buf_keys()
test_viewed_and_collapsed_dirs_sync_without_auto_advancing_sibling_tab()
test_local_comments_and_comment_mode_sync_across_sibling_tabs()
test_panel_hide_viewed_filter_stays_tab_local()
test_expand_threads_expands_diff_extmarks_and_refreshes_sibling_stream()
test_agent_replied_event_emits_single_toast_across_sibling_tabs()
test_ava_review_open_reuses_existing_pr_tab()
test_shared_engine_stays_alive_until_last_review_tab_closes()
test_crash_propagates_read_only_to_all_tabs_with_single_toast()

print("multi_tab_sync_spec: ok")

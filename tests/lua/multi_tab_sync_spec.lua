-- Multi-tab shared ReviewCore, state fan-out, deduplicated toasts, crash
-- propagation, refcounted engine shutdown, and :Jpr open tab reuse specs.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local jpr = require("jpr")
local main_window = require("jpr.views.main_window")
local notify = require("jpr.notify")
local panel_view = require("jpr.views.panel")
local session = require("jpr.session")
local view_mode = require("jpr.view_mode")

local fake_engine = root .. "/tests/lua/fixtures/fake_engine.sh"

local function panel_text(tab_session)
    return table.concat(vim.api.nvim_buf_get_lines(tab_session.panel.buf, 0, -1, false), "\n")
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

    jpr.setup({
        binary = fake_engine,
        agent_load_toggleterm = false,
        view = "unified",
    })

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local tab1 = session.current()
    assert(vim.wait(3000, function()
        return tab1.ready == true and tab1.view.pr ~= nil and tab1.panel ~= nil and tab1.stream ~= nil and tab1.stream.layout ~= nil
    end), "tab1 initialized and synced")

    local core_mod = require("jpr.session.core")
    local clone_mod = require("jpr.session.clone")
    assert(tab1.core ~= nil, "tab1 owns a shared ReviewCore")
    clone_mod.with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    local tab2_handle = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(worktree))
    local tab2 = session.attach_tab_session(tab1.core, tab2_handle, { is_cloned = true, stream_opened = true })
    panel_view.open(tab2)
    main_window.edit(tab2, main_window.find(tab2), "src/main.lua")
    assert(#core_mod.list_tabs(tab1) == 2, "two live sibling tabs share core")
    return tab1, tab2, engine_log, worktree
end

local function test_shared_engine_sync_and_independent_tab_state()
    local tab1, tab2, engine_log = create_two_tab_review()

    -- 1. Single engine process and unique sibling buf_key.
    assert(tab1.client == tab2.client, "sibling tabs share one engine client")
    assert(session.buf_key(tab1) == "7", "first tab uses PR number as buf_key")
    assert(session.buf_key(tab2) == "7-tab" .. tostring(tab2.tab), "second tab uses -tab<id> buf_key, got " .. tostring(session.buf_key(tab2)))

    -- 2. setViewed in Tab 1 syncs Tab 2's panel without changing Tab 2's open file.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local tab2_buf_before = vim.api.nvim_win_get_buf(main_window.find_existing(tab2))
    session.request(tab1, "setViewed", { path = "README.md", viewed = true }, function(updated_view)
        panel_view.advance_after_viewed(tab1, updated_view, { "README.md" }, { focus_next = false })
    end)
    assert(vim.wait(2000, function()
        return panel_text(tab1):find("1/1", 1, true) ~= nil and panel_text(tab2):find("1/1", 1, true) ~= nil
    end), "viewed status synced to both panels")
    assert(vim.api.nvim_win_get_buf(main_window.find_existing(tab2)) == tab2_buf_before, "Tab 2 open file does not auto-advance")

    -- 3. setCollapsed via show_panel_only updates BOTH panels without refreshing streams.
    local stream_before = #helpers.read_requests(engine_log, "stream")
    local tree_view = vim.deepcopy(tab1.view)
    tree_view.files = {
        { path = "src/main.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        { path = "README.md", additions = 2, deletions = 1, viewed = "VIEWED", threads = 1 },
    }
    tree_view.tree = {
        { depth = 0, name = "src", dir = "src" },
        { depth = 1, name = "main.lua", file = 0 },
        { depth = 0, name = "README.md", file = 1 },
    }
    tree_view.collapsedDirs = { "src" }
    session.show_panel_only(tab1, tree_view)
    assert(tab1.panel.collapsed_dirs["src"] == true and tab2.panel.collapsed_dirs["src"] == true, "collapsedDirs synced to both tabs")
    assert(panel_text(tab1):find("main.lua", 1, true) == nil and panel_text(tab2):find("main.lua", 1, true) == nil, "collapsed directory hidden in both panels")
    assert(#helpers.read_requests(engine_log, "stream") == stream_before, "setCollapsed did not trigger stream requests")

    -- 4. Local comment (threadsChanged) syncs localUnsentCount to both panels.
    session.request(tab1, "comment", {
        anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
        body = "check this",
        origin = "local",
    }, function() end)
    assert(vim.wait(2000, function()
        return panel_text(tab1):find("local unsent 1", 1, true) ~= nil and panel_text(tab2):find("local unsent 1", 1, true) ~= nil
    end), "threadsChanged synced localUnsentCount to both panels")

    -- 5. Sidebar `u` unviewed filter stays tab-specific.
    local mixed_view = vim.deepcopy(tab1.view)
    mixed_view.files = {
        { path = "README.md", additions = 2, deletions = 1, viewed = "VIEWED", threads = 1 },
        { path = "src/main.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
    }
    mixed_view.tree = {
        { depth = 0, name = "README.md", file = 0 },
        { depth = 0, name = "src/main.lua", file = 1 },
    }
    session.show_panel_only(tab1, mixed_view)
    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(tab1.panel.win)
    helpers.press_key("u")
    assert(tab1.panel_hide_viewed == true and tab2.panel_hide_viewed ~= true, "u filter is tab-specific")
    assert(panel_text(tab1):find("README.md", 1, true) == nil, "Tab 1 hides viewed file")
    assert(panel_text(tab2):find("README.md", 1, true) ~= nil, "Tab 2 keeps showing viewed file")

    -- 6. :Jpr expand syncs threads_expanded across sibling tabs.
    session.expand_current()
    assert(tab1.threads_expanded == true and tab2.threads_expanded == true, "threads_expanded synced across tabs")

    -- 7. agentReplied notification updates both panels and fires exactly one toast.
    local toasts = {}
    notify.set_listener(function(kind, msg)
        toasts[#toasts + 1] = { kind = kind, msg = msg }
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
        return entry.msg:find("claude replied on README.md:2", 1, true) ~= nil
    end, toasts)
    assert(#reply_toasts == 1, "agentReplied emits exactly 1 toast across sibling tabs, got " .. tostring(#reply_toasts))

    -- 8. :Jpr open reuse stays in current tab when already on PR #7, jumps when outside.
    vim.api.nvim_set_current_tabpage(tab2.tab)
    session.open(7, "octo/widgets")
    assert(vim.api.nvim_get_current_tabpage() == tab2.tab, ":Jpr open stays on current tab of PR #7")
    require("jpr.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    local non_review_tab = vim.api.nvim_get_current_tabpage()
    session.open(7, "octo/widgets")
    local jumped_tab = vim.api.nvim_get_current_tabpage()
    assert(jumped_tab == tab1.tab or jumped_tab == tab2.tab, ":Jpr open jumps to an existing PR #7 tab")
    vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(non_review_tab))

    -- 9. Closing Tab 1 keeps the shared engine alive and Tab 2 keeps receiving notifications.
    local shared_client = tab2.client
    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.close_current()
    assert(not vim.api.nvim_tabpage_is_valid(tab1.tab), "Tab 1 closed by :Jpr close")
    assert(vim.api.nvim_tabpage_is_valid(tab2.tab), "Tab 2 stays open when Tab 1 closes")
    assert(#helpers.read_requests(engine_log, "shutdown") == 0, "engine does not shut down while Tab 2 remains")
    assert(tab2.client == shared_client and not shared_client.exited, "Tab 2 engine client remains alive")

    local sync_before = #helpers.read_requests(engine_log, "sync")
    vim.api.nvim_set_current_tabpage(tab2.tab)
    session.sync_current()
    assert(vim.wait(2000, function()
        return #helpers.read_requests(engine_log, "sync") == sync_before + 1
    end), "Tab 2 still syncs with shared engine after Tab 1 closed")

    -- 10. Closing Tab 2 (the last tab) shuts down the shared engine.
    session.close_current()
    assert(vim.wait(2000, function()
        return shared_client.exited == true and tab2.core.closing == true
    end), "engine shuts down once the last review tab closes")
    assert(next(session.by_tab) == nil, "no sessions remain registered")
end

local function test_crash_propagates_read_only_to_all_tabs_with_single_toast()
    local tab1, tab2 = create_two_tab_review()
    local errors = {}
    notify.set_listener(function(kind, msg)
        if kind == "error" then
            errors[#errors + 1] = msg
        end
    end)

    -- Simulate a second crash transition directly through crash handler.
    tab1.has_restarted = true
    local active_client = tab1.client
    session.on_exit(tab1, 1, "boom", active_client)
    notify.set_listener(nil)

    assert(tab1.is_read_only == true and tab2.is_read_only == true, "both tabs enter read-only mode on second crash")
    assert(panel_text(tab1):find("[read-only]", 1, true) ~= nil, "Tab 1 panel shows [read-only]")
    assert(panel_text(tab2):find("[read-only]", 1, true) ~= nil, "Tab 2 panel shows [read-only]")
    assert(#errors == 1, "read-only crash emits exactly 1 error toast, got " .. tostring(#errors))

    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.close_current()
    vim.api.nvim_set_current_tabpage(tab2.tab)
    session.close_current()
end

test_shared_engine_sync_and_independent_tab_state()
test_crash_propagates_read_only_to_all_tabs_with_single_toast()

print("multi_tab_sync_spec: ok")

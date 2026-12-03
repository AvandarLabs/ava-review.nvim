-- Specs for automatic review-tab layout width reconciliation across panel,
-- editor, and vertical AI agent windows, plus `:Jpr panel` / `gP` toggle.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local jpr = require("jpr")
local layout = require("jpr.views.layout")
local panel_view = require("jpr.views.panel")
local session = require("jpr.session")
local view_mode = require("jpr.view_mode")

local function test_compute_layout_widths_respects_panel_main_and_agent_bounds()
    -- 1. Sidebar + Editor + AI -> both side widths locked, editor fills middle.
    local all_three = layout.compute_layout_widths({
        has_panel = true,
        has_editor = true,
        has_agent = true,
        total_columns = 180,
        panel_width = 44,
        agent_width = 60,
    })
    assert(all_three.panel_width == 44 and all_three.panel_fixwidth == true, "all three: panel fixed at 44")
    assert(all_three.agent_width == 60 and all_three.agent_fixwidth == true, "all three: agent fixed at 60")

    -- 2. Sidebar + AI (no Editor) -> sidebar fixed, AI takes remaining main width.
    local panel_and_agent = layout.compute_layout_widths({
        has_panel = true,
        has_editor = false,
        has_agent = true,
        total_columns = 180,
        panel_width = 44,
        agent_width = 60,
    })
    assert(panel_and_agent.panel_width == 44 and panel_and_agent.panel_fixwidth == true, "panel+agent: panel fixed at 44")
    assert(panel_and_agent.agent_width == nil and panel_and_agent.agent_fixwidth == false, "panel+agent: agent expands to main width")

    -- 3. Editor + AI (no Sidebar) -> editor takes main width, AI at side width.
    local editor_and_agent = layout.compute_layout_widths({
        has_panel = false,
        has_editor = true,
        has_agent = true,
        total_columns = 180,
        panel_width = 44,
        agent_width = 60,
    })
    assert(editor_and_agent.panel_width == nil and editor_and_agent.panel_fixwidth == false, "editor+agent: no panel")
    assert(editor_and_agent.agent_width == 60 and editor_and_agent.agent_fixwidth == true, "editor+agent: agent fixed at 60")

    -- 4. Sidebar + Editor (no AI) -> sidebar at side width, editor takes main width.
    local panel_and_editor = layout.compute_layout_widths({
        has_panel = true,
        has_editor = true,
        has_agent = false,
        total_columns = 180,
        panel_width = 44,
        agent_width = 60,
    })
    assert(panel_and_editor.panel_width == 44 and panel_and_editor.panel_fixwidth == true, "panel+editor: panel fixed at 44")
    assert(panel_and_editor.agent_width == nil and panel_and_editor.agent_fixwidth == false, "panel+editor: no agent")

    -- 5. Single window -> no fixed width constraints.
    local panel_only = layout.compute_layout_widths({
        has_panel = true,
        has_editor = false,
        has_agent = false,
        total_columns = 180,
        panel_width = 44,
        agent_width = 60,
    })
    assert(panel_only.panel_width == nil and panel_only.panel_fixwidth == false, "panel only: unfixed")

    -- 6. Narrow terminal (75 cols) clamps side widths so editor keeps >= 20 cols.
    local narrow = layout.compute_layout_widths({
        has_panel = true,
        has_editor = true,
        has_agent = true,
        total_columns = 75,
        panel_width = 44,
        agent_width = 40,
    })
    assert(narrow.panel_width >= 15 and narrow.agent_width >= 15, "narrow: side widths stay usable")
    assert(75 - narrow.panel_width - narrow.agent_width - 2 >= 20, "narrow: editor keeps >= 20 cols")
end

local function setup_session()
    vim.o.columns = 180
    view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    vim.fn.writefile({ "hello", "world" }, worktree .. "/README.md")
    vim.fn.writefile({ "local x = 1" }, worktree .. "/src/main.lua")

    jpr.setup({
        binary = root .. "/tests/lua/fixtures/fake_engine.sh",
        panel_width = 40,
        agent_width = 50,
        agent_load_toggleterm = false,
        view = "unified",
    })

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review.view.pr ~= nil and review.panel ~= nil and review.stream ~= nil and review.stream.layout ~= nil
    end), "review session initialized")
    return review
end

local function attach_fake_agent(review, direction)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "hide"
    local agent_window = require("jpr.agent.window")
    local win = agent_window.open_for_direction(review, buf, direction, "claude", jpr.config)
    review.agent = { buf = buf, win = win, job = 999, exited = false, kind = "claude" }
    layout.reconcile(review, { force = true })
    return win, buf
end

local function attach_fake_vertical_agent(review)
    return attach_fake_agent(review, "vertical")
end

local function close_fake_agent(review, agent_win, agent_buf)
    if agent_win and vim.api.nvim_win_is_valid(agent_win) then
        pcall(vim.api.nvim_win_close, agent_win, true)
    end
    if agent_buf and vim.api.nvim_buf_is_valid(agent_buf) then
        pcall(vim.api.nvim_buf_delete, agent_buf, { force = true })
    end
    review.agent = nil
end

local function test_layout_transitions_resize_windows_and_toggle_panel_cleanly()
    local review = setup_session()
    local main_window = require("jpr.views.main_window")

    -- 1. Close main window -> panel expands; reopen file from panel -> panel snaps back to 40.
    local main_win = main_window.find(review)
    vim.api.nvim_win_close(main_win, true)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) > 100
    end), "panel expands when main window closes")

    local file_line = nil
    for line, path in pairs(review.panel.paths) do
        if path == "README.md" then
            file_line = line
            break
        end
    end
    assert(file_line ~= nil, "README.md found in panel")
    vim.api.nvim_set_current_win(review.panel.win)
    vim.api.nvim_win_set_cursor(review.panel.win, { file_line, 0 })
    panel_view.open_file_under_cursor(review)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) == 40
    end), "panel snaps back to 40 when file opens, got " .. tostring(vim.api.nvim_win_get_width(review.panel.win)))

    -- 2. Open vertical AI agent alongside sidebar + editor -> both at side widths.
    local agent_win, agent_buf = attach_fake_vertical_agent(review)
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "sidebar width 40 with all 3 open")
    assert(vim.api.nvim_win_get_width(agent_win) == 50, "agent width 50 with all 3 open")
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true, "agent winfixwidth true with editor open")

    -- 3. Close editor while sidebar + AI are open -> sidebar stays 40, AI takes main width (~139).
    local editor_win = main_window.find(review)
    vim.api.nvim_win_close(editor_win, true)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) == 40
            and vim.api.nvim_win_get_width(agent_win) >= 120
            and vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == false
    end), "closing editor lets AI take main width while sidebar stays 40")

    -- 4. Reopen file from panel -> editor returns in middle, sidebar=40, AI=50.
    vim.api.nvim_set_current_win(review.panel.win)
    vim.api.nvim_win_set_cursor(review.panel.win, { file_line, 0 })
    panel_view.open_file_under_cursor(review)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) == 40
            and vim.api.nvim_win_get_width(agent_win) == 50
            and vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true
    end), "reopening file restores sidebar=40 and agent=50")

    -- 5. Manual resize is preserved while topology stays unchanged.
    vim.api.nvim_win_set_width(review.panel.win, 54)
    layout.reconcile(review)
    assert(vim.api.nvim_win_get_width(review.panel.win) == 54, "manual resize preserved when topology unchanged")

    -- 6. Toggle sidebar closed with `:Jpr panel` -> editor takes main width, AI stays 50.
    review.view.collapsedDirs = { "src" }
    panel_view.render(review, review.view)
    session.panel_current()
    assert(not panel_view.is_open(review), "panel closed by :Jpr panel")
    assert(vim.wait(1000, function()
        local active_editor = main_window.find(review)
        return vim.api.nvim_win_get_width(agent_win) == 50 and vim.api.nvim_win_get_width(active_editor) >= 120
    end), "editor takes main width and AI stays 50 when sidebar closed")

    -- 7. Reopen sidebar via `gP` -> returns on far left at 40, preserving collapsed_dirs.
    local active_editor = main_window.find(review)
    vim.api.nvim_set_current_win(active_editor)
    helpers.press_key("gP")
    assert(vim.wait(1000, function()
        return panel_view.is_open(review) and vim.api.nvim_win_get_width(review.panel.win) == 40
    end), "gP reopens sidebar at width 40")
    assert(review.panel.collapsed_dirs["src"] == true, "collapsed_dirs preserved across close/reopen")
    assert(vim.api.nvim_win_get_width(agent_win) == 50, "agent stays 50 after sidebar reopens")

    session.panel_current()
    assert(not panel_view.is_open(review), "sidebar closed before a sync")
    local expanded = vim.deepcopy(review.view)
    expanded.collapsedDirs = nil
    require("jpr.session").show(review, expanded)
    helpers.press_key("gP")
    assert(vim.wait(1000, function()
        return panel_view.is_open(review) and review.panel.collapsed_dirs["src"] == nil
    end), "a sync while the sidebar is closed expands src on reopen")

    -- 8. Cannot close sidebar when it is the only window in the tab.
    vim.api.nvim_win_close(agent_win, true)
    vim.api.nvim_win_close(active_editor, true)
    if vim.api.nvim_buf_is_valid(agent_buf) then
        vim.api.nvim_buf_delete(agent_buf, { force = true })
    end
    review.agent = nil
    local errors = {}
    local jpr_notify = require("jpr.notify")
    jpr_notify.set_listener(function(kind, msg)
        if kind == "error" then
            errors[#errors + 1] = msg
        end
    end)
    session.panel_current()
    jpr_notify.set_listener(nil)
    assert(panel_view.is_open(review), "panel stays open when it is the last window")
    assert(#errors >= 1, "closing last window reports an error")

    session.close_current()
    jpr.setup({})
end

local function test_get_horizontal_height_scales_and_clamps_on_short_terminals()
    local agent_window = require("jpr.agent.window")
    assert(agent_window.get_horizontal_height(50) == 15, "50 lines -> minimum 15")
    assert(agent_window.get_horizontal_height(80) == 24, "80 lines -> 30% = 24")
    assert(agent_window.get_horizontal_height(18) == 12, "18 lines -> clamped to lines - 6 = 12")
    assert(agent_window.get_horizontal_height(9) == 5, "very short terminal clamps to floor 5")
end

local function assert_reset_with_all_three_and_header_refit(review, agent_win)
    local main_window = require("jpr.views.main_window")
    local ed1 = main_window.find(review)
    vim.api.nvim_set_current_win(ed1)
    vim.cmd("vsplit")
    local ed2 = vim.api.nvim_get_current_win()
    layout.reconcile(review, { force = true })

    review.view.pr.title = string.rep("VeryLongPullRequestTitle ", 4)
    vim.api.nvim_win_set_width(review.panel.win, 70)
    panel_view.render(review, review.view)
    local wide_title = vim.api.nvim_buf_get_lines(review.panel.buf, 0, 1, false)[1]
    assert(vim.fn.strdisplaywidth(wide_title) > 45, "wide panel renders longer header title")

    vim.api.nvim_win_set_width(ed1, 15)
    vim.api.nvim_win_set_width(agent_win, 80)
    assert(layout.reset(review) == true, "layout.reset returns true")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "all three: sidebar resets to 40")
    assert(vim.api.nvim_win_get_width(agent_win) == 50, "all three: agent resets to 50")
    assert(
        math.abs(vim.api.nvim_win_get_width(ed1) - vim.api.nvim_win_get_width(ed2)) <= 1,
        "all three: middle editor splits equalize"
    )
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = review.panel.win, scope = "local" }) == true, "panel winfixwidth stays true")
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true, "agent winfixwidth stays true")
    local reset_title = vim.api.nvim_buf_get_lines(review.panel.buf, 0, 1, false)[1]
    assert(vim.fn.strdisplaywidth(reset_title) <= 40, "panel header re-renders for restored width 40: " .. reset_title)
    vim.api.nvim_win_close(ed2, true)
end

local function assert_reset_with_split_diff_and_float_focus(review, agent_win)
    local main_window = require("jpr.views.main_window")
    local ed_win = main_window.find(review)
    local base_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[base_buf].bufhidden = "wipe"
    local base_win = vim.api.nvim_open_win(base_buf, false, { split = "left", win = ed_win })
    vim.w[base_win].jpr_side = true

    vim.api.nvim_win_set_width(review.panel.win, 65)
    vim.api.nvim_win_set_width(base_win, 15)
    assert(layout.reset(review) == true, "split diff reset succeeds")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "split diff: sidebar resets to 40")
    assert(vim.api.nvim_win_get_width(agent_win) == 50, "split diff: agent resets to 50")
    assert(
        math.abs(vim.api.nvim_win_get_width(base_win) - vim.api.nvim_win_get_width(ed_win)) <= 1,
        "split diff: base and head windows equalize"
    )

    local float_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[float_buf].bufhidden = "wipe"
    local float_win = vim.api.nvim_open_win(float_buf, true, { relative = "editor", row = 2, col = 4, width = 30, height = 5 })
    vim.api.nvim_win_set_width(review.panel.win, 65)
    assert(layout.reset(review) == true, "reset succeeds while floating window is focused")
    assert(vim.api.nvim_win_is_valid(float_win), "floating window remains open")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "float focus: sidebar resets to 40")
    vim.api.nvim_win_close(float_win, true)
    vim.api.nvim_win_close(base_win, true)
end

local function assert_reset_across_partial_vertical_topologies(review, agent_win, agent_buf)
    local main_window = require("jpr.views.main_window")

    -- Sidebar + Vertical Agent (no Editor): agent expands to full editor width.
    vim.api.nvim_win_close(main_window.find(review), true)
    vim.api.nvim_win_set_width(review.panel.win, 100)
    assert(layout.reset(review) == true, "panel+agent reset succeeds")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "panel+agent: sidebar resets to 40")
    assert(vim.api.nvim_win_get_width(agent_win) >= 135, "panel+agent: agent expands to full editor width")
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == false, "panel+agent: agent unfixed")

    -- Editor(s) + Vertical Agent (no Sidebar): agent resets to 50, editors equalize.
    local ed1 = main_window.find(review)
    session.panel_current()
    assert(not panel_view.is_open(review), "sidebar closed for editor+agent check")
    vim.api.nvim_set_current_win(ed1)
    vim.cmd("vsplit")
    local ed2 = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_width(agent_win, 90)
    vim.api.nvim_win_set_width(ed1, 20)
    assert(layout.reset(review) == true, "editor+agent reset succeeds")
    assert(vim.api.nvim_win_get_width(agent_win) == 50, "editor+agent: agent resets to 50")
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true, "editor+agent: agent fixed")
    assert(math.abs(vim.api.nvim_win_get_width(ed1) - vim.api.nvim_win_get_width(ed2)) <= 1, "editor+agent: editors equalize")

    -- Sidebar + Editor(s) (no Agent): sidebar resets to 40, editors equalize.
    close_fake_agent(review, agent_win, agent_buf)
    session.panel_current()
    assert(panel_view.is_open(review), "sidebar reopened for panel+editor check")
    vim.api.nvim_win_set_width(review.panel.win, 80)
    vim.api.nvim_win_set_width(ed1, 20)
    assert(layout.reset(review) == true, "panel+editor reset succeeds")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "panel+editor: sidebar resets to 40")
    assert(math.abs(vim.api.nvim_win_get_width(ed1) - vim.api.nvim_win_get_width(ed2)) <= 1, "panel+editor: editors equalize")

    -- Editor(s) only (no Sidebar, no Agent): editors equalize.
    session.panel_current()
    vim.api.nvim_win_set_width(ed1, 20)
    assert(layout.reset(review) == true, "editors-only reset succeeds")
    assert(math.abs(vim.api.nvim_win_get_width(ed1) - vim.api.nvim_win_get_width(ed2)) <= 1, "editors-only: editors equalize")
    session.panel_current()
    vim.api.nvim_win_close(ed2, true)
end

local function assert_reset_with_horizontal_agent(review)
    local main_window = require("jpr.views.main_window")
    vim.o.lines = 50
    local ed1 = main_window.find(review)
    vim.api.nvim_set_current_win(ed1)
    vim.cmd("vsplit")
    local ed2 = vim.api.nvim_get_current_win()
    local h_win, h_buf = attach_fake_agent(review, "horizontal")
    assert(vim.w[h_win].jpr_agent_horizontal == true, "horizontal agent tagged with jpr_agent_horizontal")

    vim.api.nvim_win_set_height(h_win, 30)
    vim.api.nvim_win_set_width(review.panel.win, 70)
    vim.api.nvim_win_set_width(ed1, 20)
    assert(layout.reset(review) == true, "horizontal agent reset succeeds")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "horizontal agent: sidebar resets to 40")
    assert(vim.api.nvim_win_get_height(h_win) == 15, "horizontal agent: height resets to 15")
    assert(vim.api.nvim_get_option_value("winfixheight", { win = h_win, scope = "local" }) == true, "horizontal agent: winfixheight true when paired")
    assert(math.abs(vim.api.nvim_win_get_width(ed1) - vim.api.nvim_win_get_width(ed2)) <= 1, "horizontal agent: editors equalize")

    -- Sole horizontal agent window unfixes height.
    vim.api.nvim_win_close(review.panel.win, true)
    vim.api.nvim_win_close(ed1, true)
    vim.api.nvim_win_close(ed2, true)
    assert(layout.reset(review) == true, "sole horizontal agent reset succeeds")
    assert(vim.api.nvim_get_option_value("winfixheight", { win = h_win, scope = "local" }) == false, "sole horizontal agent unfixes height")
    review.agent = nil
    if vim.api.nvim_buf_is_valid(h_buf) then
        pcall(vim.api.nvim_buf_delete, h_buf, { force = true })
    end
end

local function test_layout_reset_restores_side_widths_and_equalizes_middle_splits_across_topologies()
    assert(layout.reset(nil) == false, "layout.reset(nil) returns false")
    local review = setup_session()
    local agent_win, agent_buf = attach_fake_vertical_agent(review)

    assert_reset_with_all_three_and_header_refit(review, agent_win)
    assert_reset_with_split_diff_and_float_focus(review, agent_win)
    assert_reset_across_partial_vertical_topologies(review, agent_win, agent_buf)
    assert_reset_with_horizontal_agent(review)
    assert(review.layout_reconciling == false, "layout_reconciling cleared after resets")

    session.close_current()
    jpr.setup({})
end

local function press_ctrl_w_equals()
    local keys = vim.api.nvim_replace_termcodes("<C-w>=", true, false, true)
    vim.api.nvim_feedkeys(keys, "mx", false)
end

local function test_ctrl_w_equals_resets_review_tab_from_any_window_and_passes_through_outside_session()
    local review = setup_session()
    local agent_win, agent_buf = attach_fake_vertical_agent(review)
    local main_window = require("jpr.views.main_window")
    local ed1 = main_window.find(review)
    local scratch_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(ed1, scratch_buf)
    vim.api.nvim_set_current_win(ed1)
    vim.cmd("vsplit")
    local ed2 = vim.api.nvim_get_current_win()

    -- Focus an unchanged scratch buffer inside the review tab and press <C-w>=.
    vim.api.nvim_set_current_win(ed1)
    vim.api.nvim_win_set_width(review.panel.win, 75)
    vim.api.nvim_win_set_width(agent_win, 80)
    press_ctrl_w_equals()
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "<C-w>= from scratch buffer resets sidebar to 40")
    assert(vim.api.nvim_win_get_width(agent_win) == 50, "<C-w>= from scratch buffer resets agent to 50")
    assert(math.abs(vim.api.nvim_win_get_width(ed1) - vim.api.nvim_win_get_width(ed2)) <= 1, "<C-w>= equalizes middle splits")

    -- Focus a floating window inside the review tab and press <C-w>=.
    local float_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[float_buf].bufhidden = "wipe"
    local float_win = vim.api.nvim_open_win(float_buf, true, { relative = "editor", row = 2, col = 4, width = 30, height = 5 })
    vim.api.nvim_win_set_width(review.panel.win, 70)
    press_ctrl_w_equals()
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "<C-w>= from floating window resets sidebar to 40")
    vim.api.nvim_win_close(float_win, true)

    -- `:Jpr reset-layout` works even in read-only mode.
    review.is_read_only = true
    vim.api.nvim_win_set_width(review.panel.win, 70)
    jpr.command({ "reset-layout" })
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, ":Jpr reset-layout works in read-only session")
    review.is_read_only = false

    -- Outside a review tab, <C-w>= falls straight through to native equalization.
    vim.cmd("tabnew")
    vim.cmd("vsplit")
    local non_review_wins = vim.api.nvim_tabpage_list_wins(0)
    vim.api.nvim_win_set_width(non_review_wins[1], 20)
    press_ctrl_w_equals()
    assert(
        math.abs(vim.api.nvim_win_get_width(non_review_wins[1]) - vim.api.nvim_win_get_width(non_review_wins[2])) <= 1,
        "<C-w>= in non-review tab runs native equalization"
    )
    vim.cmd("tabclose")

    close_fake_agent(review, agent_win, agent_buf)
    pcall(vim.api.nvim_win_close, ed2, true)
    pcall(vim.api.nvim_buf_delete, scratch_buf, { force = true })
    session.close_current()
    jpr.setup({})
end

test_compute_layout_widths_respects_panel_main_and_agent_bounds()
test_get_horizontal_height_scales_and_clamps_on_short_terminals()
test_layout_transitions_resize_windows_and_toggle_panel_cleanly()
test_layout_reset_restores_side_widths_and_equalizes_middle_splits_across_topologies()
test_ctrl_w_equals_resets_review_tab_from_any_window_and_passes_through_outside_session()

print("layout_and_panel_toggle_spec: ok")

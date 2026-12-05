-- Topology-aware `layout.reset(session)`, horizontal agent height clamping,
-- global tab-aware `<C-w>=`, and `:AvaReview reset-layout` specs.
local function press_ctrl_w_equals()
    local keys = vim.api.nvim_replace_termcodes("<C-w>=", true, false, true)
    vim.api.nvim_feedkeys(keys, "mx", false)
end

local function test_get_horizontal_height_scales_and_clamps_on_short_terminals()
    local agent_window = require("ava-review.agent.window")
    assert(agent_window.get_horizontal_height(50) == 15, "50 lines -> minimum 15")
    assert(agent_window.get_horizontal_height(80) == 24, "80 lines -> 30% = 24")
    assert(agent_window.get_horizontal_height(18) == 12, "18 lines -> clamped to lines - 6 = 12")
    assert(agent_window.get_horizontal_height(9) == 5, "very short terminal clamps to floor 5")
end

local function assert_reset_with_all_three_and_header_refit(context, review, agent_window)
    local layout, panel_view = context.layout, context.panel_view
    local first_editor_window = require("ava-review.views.main_window").find(review)
    vim.api.nvim_set_current_win(first_editor_window)
    vim.cmd("vsplit")
    local second_editor_window = vim.api.nvim_get_current_win()
    layout.reconcile(review, { force = true })

    review.view.pr.title = string.rep("VeryLongPullRequestTitle ", 4)
    vim.api.nvim_win_set_width(review.panel.win, 70)
    panel_view.render(review, review.view)
    local wide_title = vim.api.nvim_buf_get_lines(review.panel.buf, 0, 1, false)[1]
    assert(vim.fn.strdisplaywidth(wide_title) > 45, "wide panel renders longer header title")

    vim.api.nvim_win_set_width(first_editor_window, 15)
    vim.api.nvim_win_set_width(agent_window, 80)
    assert(layout.reset(review) == true, "layout.reset returns true")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "all three: sidebar resets to 40")
    assert(vim.api.nvim_win_get_width(agent_window) == 50, "all three: agent resets to 50")
    assert(math.abs(vim.api.nvim_win_get_width(first_editor_window) - vim.api.nvim_win_get_width(second_editor_window)) <= 1)
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = review.panel.win, scope = "local" }) == true)
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_window, scope = "local" }) == true)
    local reset_title = vim.api.nvim_buf_get_lines(review.panel.buf, 0, 1, false)[1]
    assert(vim.fn.strdisplaywidth(reset_title) <= 40, "panel header re-renders for restored width 40: " .. reset_title)
    vim.api.nvim_win_close(second_editor_window, true)
end

local function assert_reset_with_split_diff_and_float_focus(context, review, agent_window)
    local layout = context.layout
    local editor_window = require("ava-review.views.main_window").find(review)
    local base_buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[base_buffer].bufhidden = "wipe"
    local base_window = vim.api.nvim_open_win(base_buffer, false, { split = "left", win = editor_window })
    vim.w[base_window].ava_review_side = true

    vim.api.nvim_win_set_width(review.panel.win, 65)
    vim.api.nvim_win_set_width(base_window, 15)
    assert(layout.reset(review) == true, "split diff reset succeeds")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40 and vim.api.nvim_win_get_width(agent_window) == 50)
    assert(math.abs(vim.api.nvim_win_get_width(base_window) - vim.api.nvim_win_get_width(editor_window)) <= 1)

    local float_buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[float_buffer].bufhidden = "wipe"
    local float_window = vim.api.nvim_open_win(float_buffer, true, { relative = "editor", row = 2, col = 4, width = 30, height = 5 })
    vim.api.nvim_win_set_width(review.panel.win, 65)
    vim.api.nvim_win_set_width(base_window, 15)
    assert(layout.reset(review) == true and vim.api.nvim_win_is_valid(float_window))
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40)
    assert(math.abs(vim.api.nvim_win_get_width(base_window) - vim.api.nvim_win_get_width(editor_window)) <= 1)
    vim.api.nvim_win_close(float_window, true)
    vim.api.nvim_win_close(base_window, true)
end

local function assert_reset_with_panel_agent_and_editor_agent(context, review, agent_window)
    local layout, panel_view, session = context.layout, context.panel_view, context.session
    local main_window = require("ava-review.views.main_window")
    vim.api.nvim_win_close(main_window.find(review), true)
    vim.api.nvim_win_set_width(review.panel.win, 100)
    assert(layout.reset(review) == true, "panel+agent reset succeeds")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40 and vim.api.nvim_win_get_width(agent_window) >= 135)
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_window, scope = "local" }) == false)

    local first_editor_window = main_window.find(review)
    session.panel_current()
    assert(not panel_view.is_open(review), "sidebar closed for editor+agent check")
    vim.api.nvim_set_current_win(first_editor_window)
    vim.cmd("vsplit")
    local second_editor_window = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_width(agent_window, 90)
    vim.api.nvim_win_set_width(first_editor_window, 20)
    assert(layout.reset(review) == true and vim.api.nvim_win_get_width(agent_window) == 50)
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_window, scope = "local" }) == true)
    assert(math.abs(vim.api.nvim_win_get_width(first_editor_window) - vim.api.nvim_win_get_width(second_editor_window)) <= 1)
    return first_editor_window, second_editor_window
end

local function assert_reset_without_agent_topologies(context, review, agent_window, agent_buffer, first_editor_window, second_editor_window)
    local layout, panel_view, session = context.layout, context.panel_view, context.session
    context.close_fake_agent(review, agent_window, agent_buffer)
    session.panel_current()
    assert(panel_view.is_open(review), "sidebar reopened for panel+editor check")
    vim.api.nvim_win_set_width(review.panel.win, 80)
    vim.api.nvim_win_set_width(first_editor_window, 20)
    assert(layout.reset(review) == true and vim.api.nvim_win_get_width(review.panel.win) == 40)
    assert(math.abs(vim.api.nvim_win_get_width(first_editor_window) - vim.api.nvim_win_get_width(second_editor_window)) <= 1)

    session.panel_current()
    vim.api.nvim_win_set_width(first_editor_window, 20)
    assert(layout.reset(review) == true)
    assert(math.abs(vim.api.nvim_win_get_width(first_editor_window) - vim.api.nvim_win_get_width(second_editor_window)) <= 1)
    session.panel_current()
    vim.api.nvim_win_close(second_editor_window, true)
end

local function assert_reset_with_horizontal_agent(context, review)
    local layout = context.layout
    local main_window = require("ava-review.views.main_window")
    vim.o.lines = 50
    local first_editor_window = main_window.find(review)
    vim.api.nvim_set_current_win(first_editor_window)
    vim.cmd("vsplit")
    local second_editor_window = vim.api.nvim_get_current_win()
    local horizontal_agent_window, horizontal_agent_buffer = context.attach_fake_agent(review, "horizontal")

    vim.api.nvim_win_set_height(horizontal_agent_window, 30)
    vim.api.nvim_win_set_width(review.panel.win, 70)
    vim.api.nvim_win_set_width(first_editor_window, 20)
    assert(layout.reset(review) == true and vim.api.nvim_win_get_width(review.panel.win) == 40)
    assert(vim.api.nvim_win_get_height(horizontal_agent_window) == 15)
    assert(vim.api.nvim_get_option_value("winfixheight", { win = horizontal_agent_window, scope = "local" }) == true)
    assert(math.abs(vim.api.nvim_win_get_width(first_editor_window) - vim.api.nvim_win_get_width(second_editor_window)) <= 1)

    vim.o.lines = 18
    assert(layout.reset(review) == true and vim.api.nvim_win_get_height(horizontal_agent_window) <= 12)
    vim.o.lines = 50

    -- A subsequent reset after manual resize runs and restores target dimensions.
    vim.api.nvim_win_set_width(review.panel.win, 65)
    assert(layout.reset(review) == true and vim.api.nvim_win_get_width(review.panel.win) == 40, "subsequent reset succeeds")

    vim.api.nvim_win_close(review.panel.win, true)
    vim.api.nvim_win_close(first_editor_window, true)
    vim.api.nvim_win_close(second_editor_window, true)
    assert(layout.reset(review) == true, "sole horizontal agent reset succeeds")
    assert(vim.api.nvim_get_option_value("winfixheight", { win = horizontal_agent_window, scope = "local" }) == false)
    review.agent = nil
    if vim.api.nvim_buf_is_valid(horizontal_agent_buffer) then
        pcall(vim.api.nvim_buf_delete, horizontal_agent_buffer, { force = true })
    end
end

local function test_layout_reset_restores_side_widths_and_equalizes_middle_splits_across_topologies(context)
    assert(context.layout.reset(nil) == false, "layout.reset(nil) returns false")
    local review = context.setup_session()
    local agent_window, agent_buffer = context.attach_fake_agent(review, "vertical")

    assert_reset_with_all_three_and_header_refit(context, review, agent_window)
    assert_reset_with_split_diff_and_float_focus(context, review, agent_window)
    local first_editor_window, second_editor_window = assert_reset_with_panel_agent_and_editor_agent(context, review, agent_window)
    assert_reset_without_agent_topologies(context, review, agent_window, agent_buffer, first_editor_window, second_editor_window)
    assert_reset_with_horizontal_agent(context, review)

    context.session.close_current()
    context.ava_review.setup({})
end

local function test_ctrl_w_equals_resets_review_tab_from_scratch_and_floating_windows(context)
    local review = context.setup_session()
    local agent_window, agent_buffer = context.attach_fake_agent(review, "vertical")
    local first_editor_window = require("ava-review.views.main_window").find(review)
    local scratch_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(first_editor_window, scratch_buffer)
    vim.api.nvim_set_current_win(first_editor_window)
    vim.cmd("vsplit")
    local second_editor_window = vim.api.nvim_get_current_win()

    vim.api.nvim_set_current_win(first_editor_window)
    vim.api.nvim_win_set_width(review.panel.win, 75)
    vim.api.nvim_win_set_width(agent_window, 80)
    press_ctrl_w_equals()
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40 and vim.api.nvim_win_get_width(agent_window) == 50)
    assert(math.abs(vim.api.nvim_win_get_width(first_editor_window) - vim.api.nvim_win_get_width(second_editor_window)) <= 1)

    local float_buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[float_buffer].bufhidden = "wipe"
    local float_window = vim.api.nvim_open_win(float_buffer, true, { relative = "editor", row = 2, col = 4, width = 30, height = 5 })
    vim.api.nvim_win_set_width(review.panel.win, 70)
    vim.api.nvim_win_set_width(first_editor_window, 15)
    press_ctrl_w_equals()
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40)
    assert(math.abs(vim.api.nvim_win_get_width(first_editor_window) - vim.api.nvim_win_get_width(second_editor_window)) <= 1)
    vim.api.nvim_win_close(float_window, true)

    context.close_fake_agent(review, agent_window, agent_buffer)
    pcall(vim.api.nvim_win_close, second_editor_window, true)
    pcall(vim.api.nvim_buf_delete, scratch_buffer, { force = true })
    context.session.close_current()
    context.ava_review.setup({})
end

local function test_reset_layout_command_and_ctrl_w_equals_restore_panel_width_in_readonly_session(context)
    local review = context.setup_session()
    review.is_read_only = true

    vim.api.nvim_win_set_width(review.panel.win, 70)
    context.ava_review.command({ "reset-layout" })
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, ":AvaReview reset-layout works in read-only session")

    vim.api.nvim_win_set_width(review.panel.win, 68)
    press_ctrl_w_equals()
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "<C-w>= works in read-only session")

    review.is_read_only = false
    context.session.close_current()
    context.ava_review.setup({})
end

local function test_ctrl_w_equals_runs_native_equalization_outside_review_tab()
    require("ava-review.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    vim.cmd("vsplit")
    local non_review_windows = vim.api.nvim_tabpage_list_wins(0)
    vim.api.nvim_win_set_width(non_review_windows[1], 20)
    press_ctrl_w_equals()
    assert(
        math.abs(vim.api.nvim_win_get_width(non_review_windows[1]) - vim.api.nvim_win_get_width(non_review_windows[2])) <= 1,
        "<C-w>= in non-review tab runs native equalization"
    )
    vim.cmd("tabclose")
end

return function(context)
    test_get_horizontal_height_scales_and_clamps_on_short_terminals()
    test_layout_reset_restores_side_widths_and_equalizes_middle_splits_across_topologies(context)
    test_ctrl_w_equals_resets_review_tab_from_scratch_and_floating_windows(context)
    test_reset_layout_command_and_ctrl_w_equals_restore_panel_width_in_readonly_session(context)
    test_ctrl_w_equals_runs_native_equalization_outside_review_tab()
end

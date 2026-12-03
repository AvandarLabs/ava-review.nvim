-- Topology-aware `layout.reset(session)`, horizontal agent height clamping,
-- global tab-aware `<C-w>=`, and `:Jpr reset-layout` specs.
return function(context)
    local jpr = context.jpr
    local layout = context.layout
    local panel_view = context.panel_view
    local session = context.session

    local function press_ctrl_w_equals()
        local keys = vim.api.nvim_replace_termcodes("<C-w>=", true, false, true)
        vim.api.nvim_feedkeys(keys, "mx", false)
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
        local first_editor_win = main_window.find(review)
        vim.api.nvim_set_current_win(first_editor_win)
        vim.cmd("vsplit")
        local second_editor_win = vim.api.nvim_get_current_win()
        layout.reconcile(review, { force = true })

        review.view.pr.title = string.rep("VeryLongPullRequestTitle ", 4)
        vim.api.nvim_win_set_width(review.panel.win, 70)
        panel_view.render(review, review.view)
        local wide_title = vim.api.nvim_buf_get_lines(review.panel.buf, 0, 1, false)[1]
        assert(vim.fn.strdisplaywidth(wide_title) > 45, "wide panel renders longer header title")

        vim.api.nvim_win_set_width(first_editor_win, 15)
        vim.api.nvim_win_set_width(agent_win, 80)
        assert(layout.reset(review) == true, "layout.reset returns true")
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "all three: sidebar resets to 40")
        assert(vim.api.nvim_win_get_width(agent_win) == 50, "all three: agent resets to 50")
        assert(
            math.abs(vim.api.nvim_win_get_width(first_editor_win) - vim.api.nvim_win_get_width(second_editor_win)) <= 1,
            "all three: middle editor splits equalize"
        )
        assert(vim.api.nvim_get_option_value("winfixwidth", { win = review.panel.win, scope = "local" }) == true, "panel winfixwidth stays true")
        assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true, "agent winfixwidth stays true")
        local reset_title = vim.api.nvim_buf_get_lines(review.panel.buf, 0, 1, false)[1]
        assert(vim.fn.strdisplaywidth(reset_title) <= 40, "panel header re-renders for restored width 40: " .. reset_title)
        vim.api.nvim_win_close(second_editor_win, true)
    end

    local function assert_reset_with_split_diff_and_float_focus(review, agent_win)
        local main_window = require("jpr.views.main_window")
        local editor_win = main_window.find(review)
        local base_buf = vim.api.nvim_create_buf(false, true)
        vim.bo[base_buf].bufhidden = "wipe"
        local base_win = vim.api.nvim_open_win(base_buf, false, { split = "left", win = editor_win })
        vim.w[base_win].jpr_side = true

        vim.api.nvim_win_set_width(review.panel.win, 65)
        vim.api.nvim_win_set_width(base_win, 15)
        assert(layout.reset(review) == true, "split diff reset succeeds")
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "split diff: sidebar resets to 40")
        assert(vim.api.nvim_win_get_width(agent_win) == 50, "split diff: agent resets to 50")
        assert(
            math.abs(vim.api.nvim_win_get_width(base_win) - vim.api.nvim_win_get_width(editor_win)) <= 1,
            "split diff: base and head windows equalize"
        )

        local float_buf = vim.api.nvim_create_buf(false, true)
        vim.bo[float_buf].bufhidden = "wipe"
        local float_win = vim.api.nvim_open_win(float_buf, true, { relative = "editor", row = 2, col = 4, width = 30, height = 5 })
        vim.api.nvim_win_set_width(review.panel.win, 65)
        vim.api.nvim_win_set_width(base_win, 15)
        assert(layout.reset(review) == true, "reset succeeds while floating window is focused")
        assert(vim.api.nvim_win_is_valid(float_win), "floating window remains open")
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "float focus: sidebar resets to 40")
        assert(
            math.abs(vim.api.nvim_win_get_width(base_win) - vim.api.nvim_win_get_width(editor_win)) <= 1,
            "float focus: underlying editor splits equalize"
        )
        vim.api.nvim_win_close(float_win, true)
        vim.api.nvim_win_close(base_win, true)
    end

    local function assert_reset_with_panel_agent_and_editor_agent(review, agent_win)
        local main_window = require("jpr.views.main_window")
        vim.api.nvim_win_close(main_window.find(review), true)
        vim.api.nvim_win_set_width(review.panel.win, 100)
        assert(layout.reset(review) == true, "panel+agent reset succeeds")
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "panel+agent: sidebar resets to 40")
        assert(vim.api.nvim_win_get_width(agent_win) >= 135, "panel+agent: agent expands to full editor width")
        assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == false, "panel+agent: agent unfixed")

        local first_editor_win = main_window.find(review)
        session.panel_current()
        assert(not panel_view.is_open(review), "sidebar closed for editor+agent check")
        vim.api.nvim_set_current_win(first_editor_win)
        vim.cmd("vsplit")
        local second_editor_win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_width(agent_win, 90)
        vim.api.nvim_win_set_width(first_editor_win, 20)
        assert(layout.reset(review) == true, "editor+agent reset succeeds")
        assert(vim.api.nvim_win_get_width(agent_win) == 50, "editor+agent: agent resets to 50")
        assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true, "editor+agent: agent fixed")
        assert(
            math.abs(vim.api.nvim_win_get_width(first_editor_win) - vim.api.nvim_win_get_width(second_editor_win)) <= 1,
            "editor+agent: editors equalize"
        )
        return first_editor_win, second_editor_win
    end

    local function assert_reset_without_agent_topologies(review, agent_win, agent_buf, first_editor_win, second_editor_win)
        context.close_fake_agent(review, agent_win, agent_buf)
        session.panel_current()
        assert(panel_view.is_open(review), "sidebar reopened for panel+editor check")
        vim.api.nvim_win_set_width(review.panel.win, 80)
        vim.api.nvim_win_set_width(first_editor_win, 20)
        assert(layout.reset(review) == true, "panel+editor reset succeeds")
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "panel+editor: sidebar resets to 40")
        assert(
            math.abs(vim.api.nvim_win_get_width(first_editor_win) - vim.api.nvim_win_get_width(second_editor_win)) <= 1,
            "panel+editor: editors equalize"
        )

        session.panel_current()
        vim.api.nvim_win_set_width(first_editor_win, 20)
        assert(layout.reset(review) == true, "editors-only reset succeeds")
        assert(
            math.abs(vim.api.nvim_win_get_width(first_editor_win) - vim.api.nvim_win_get_width(second_editor_win)) <= 1,
            "editors-only: editors equalize"
        )
        session.panel_current()
        vim.api.nvim_win_close(second_editor_win, true)
    end

    local function assert_reset_with_horizontal_agent(review)
        local main_window = require("jpr.views.main_window")
        vim.o.lines = 50
        local first_editor_win = main_window.find(review)
        vim.api.nvim_set_current_win(first_editor_win)
        vim.cmd("vsplit")
        local second_editor_win = vim.api.nvim_get_current_win()
        local horizontal_agent_win, horizontal_agent_buf = context.attach_fake_agent(review, "horizontal")
        assert(vim.w[horizontal_agent_win].jpr_agent_horizontal == true, "horizontal agent tagged with jpr_agent_horizontal")

        vim.api.nvim_win_set_height(horizontal_agent_win, 30)
        vim.api.nvim_win_set_width(review.panel.win, 70)
        vim.api.nvim_win_set_width(first_editor_win, 20)
        assert(layout.reset(review) == true, "horizontal agent reset succeeds")
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "horizontal agent: sidebar resets to 40")
        assert(vim.api.nvim_win_get_height(horizontal_agent_win) == 15, "horizontal agent: height resets to 15")
        assert(
            vim.api.nvim_get_option_value("winfixheight", { win = horizontal_agent_win, scope = "local" }) == true,
            "horizontal agent: winfixheight true when paired"
        )
        assert(
            math.abs(vim.api.nvim_win_get_width(first_editor_win) - vim.api.nvim_win_get_width(second_editor_win)) <= 1,
            "horizontal agent: editors equalize"
        )

        vim.o.lines = 18
        assert(layout.reset(review) == true, "short terminal horizontal agent reset succeeds")
        assert(vim.api.nvim_win_get_height(horizontal_agent_win) <= 12, "short terminal clamps horizontal agent height")
        vim.o.lines = 50

        vim.api.nvim_win_close(review.panel.win, true)
        vim.api.nvim_win_close(first_editor_win, true)
        vim.api.nvim_win_close(second_editor_win, true)
        assert(layout.reset(review) == true, "sole horizontal agent reset succeeds")
        assert(
            vim.api.nvim_get_option_value("winfixheight", { win = horizontal_agent_win, scope = "local" }) == false,
            "sole horizontal agent unfixes height"
        )
        review.agent = nil
        if vim.api.nvim_buf_is_valid(horizontal_agent_buf) then
            pcall(vim.api.nvim_buf_delete, horizontal_agent_buf, { force = true })
        end
    end

    local function test_layout_reset_restores_side_widths_and_equalizes_middle_splits_across_topologies()
        assert(layout.reset(nil) == false, "layout.reset(nil) returns false")
        local review = context.setup_session()
        local agent_win, agent_buf = context.attach_fake_agent(review, "vertical")

        assert_reset_with_all_three_and_header_refit(review, agent_win)
        assert_reset_with_split_diff_and_float_focus(review, agent_win)
        local first_editor_win, second_editor_win = assert_reset_with_panel_agent_and_editor_agent(review, agent_win)
        assert_reset_without_agent_topologies(review, agent_win, agent_buf, first_editor_win, second_editor_win)
        assert_reset_with_horizontal_agent(review)
        assert(review.layout_reconciling == false, "layout_reconciling cleared after resets")

        session.close_current()
        jpr.setup({})
    end

    local function assert_ctrl_w_equals_resets_from_scratch_float_and_readonly(review, agent_win, first_editor_win, second_editor_win)
        vim.api.nvim_set_current_win(first_editor_win)
        vim.api.nvim_win_set_width(review.panel.win, 75)
        vim.api.nvim_win_set_width(agent_win, 80)
        press_ctrl_w_equals()
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "<C-w>= from scratch buffer resets sidebar to 40")
        assert(vim.api.nvim_win_get_width(agent_win) == 50, "<C-w>= from scratch buffer resets agent to 50")
        assert(
            math.abs(vim.api.nvim_win_get_width(first_editor_win) - vim.api.nvim_win_get_width(second_editor_win)) <= 1,
            "<C-w>= equalizes middle splits"
        )

        local float_buf = vim.api.nvim_create_buf(false, true)
        vim.bo[float_buf].bufhidden = "wipe"
        local float_win = vim.api.nvim_open_win(float_buf, true, { relative = "editor", row = 2, col = 4, width = 30, height = 5 })
        vim.api.nvim_win_set_width(review.panel.win, 70)
        vim.api.nvim_win_set_width(first_editor_win, 15)
        press_ctrl_w_equals()
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "<C-w>= from floating window resets sidebar to 40")
        assert(
            math.abs(vim.api.nvim_win_get_width(first_editor_win) - vim.api.nvim_win_get_width(second_editor_win)) <= 1,
            "<C-w>= from floating window equalizes middle splits"
        )
        vim.api.nvim_win_close(float_win, true)

        review.is_read_only = true
        vim.api.nvim_win_set_width(review.panel.win, 70)
        jpr.command({ "reset-layout" })
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, ":Jpr reset-layout works in read-only session")
        review.is_read_only = false
    end

    local function assert_ctrl_w_equals_equalizes_non_review_tab()
        require("jpr.session.clone").with_internal_tabnew(function()
            vim.cmd("tabnew")
        end)
        vim.cmd("vsplit")
        local non_review_wins = vim.api.nvim_tabpage_list_wins(0)
        vim.api.nvim_win_set_width(non_review_wins[1], 20)
        press_ctrl_w_equals()
        assert(
            math.abs(vim.api.nvim_win_get_width(non_review_wins[1]) - vim.api.nvim_win_get_width(non_review_wins[2])) <= 1,
            "<C-w>= in non-review tab runs native equalization"
        )
        vim.cmd("tabclose")
    end

    local function test_ctrl_w_equals_resets_review_tab_from_any_window_and_passes_through_outside_session()
        local review = context.setup_session()
        local agent_win, agent_buf = context.attach_fake_agent(review, "vertical")
        local main_window = require("jpr.views.main_window")
        local first_editor_win = main_window.find(review)
        local scratch_buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_win_set_buf(first_editor_win, scratch_buf)
        vim.api.nvim_set_current_win(first_editor_win)
        vim.cmd("vsplit")
        local second_editor_win = vim.api.nvim_get_current_win()

        assert_ctrl_w_equals_resets_from_scratch_float_and_readonly(review, agent_win, first_editor_win, second_editor_win)
        assert_ctrl_w_equals_equalizes_non_review_tab()

        context.close_fake_agent(review, agent_win, agent_buf)
        pcall(vim.api.nvim_win_close, second_editor_win, true)
        pcall(vim.api.nvim_buf_delete, scratch_buf, { force = true })
        session.close_current()
        jpr.setup({})
    end

    test_get_horizontal_height_scales_and_clamps_on_short_terminals()
    test_layout_reset_restores_side_widths_and_equalizes_middle_splits_across_topologies()
    test_ctrl_w_equals_resets_review_tab_from_any_window_and_passes_through_outside_session()
end

-- Specs for built-in :terminal lifecycle, on-demand toggleterm hooks, hide-without-quitting,
-- proportional sizing, focus preservation, float background launch, and tab breakout toggling.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local terminal = require("ava-review.agent.terminal")

local function create_mock_session()
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    local origin_window = vim.api.nvim_get_current_win()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree, "p")
    return { tab = tab, worktree = worktree, panel = nil, agent = nil }, origin_window
end

local function with_fake_toggleterm_modules(callback)
    local lazy_loads, highlight_calls = {}, {}
    local saved = {
        ["lazy.core.config"] = package.loaded["lazy.core.config"],
        ["lazy"] = package.loaded["lazy"],
        ["toggleterm"] = package.loaded["toggleterm"],
        ["toggleterm.ui"] = package.loaded["toggleterm.ui"],
        ["toggleterm.config"] = package.loaded["toggleterm.config"],
    }
    package.loaded["lazy.core.config"] = { plugins = { ["toggleterm.nvim"] = {} } }
    package.loaded["lazy"] = {
        load = function(load_options)
            lazy_loads[#lazy_loads + 1] = load_options
            package.loaded["toggleterm"] = {}
            package.loaded["toggleterm.config"] = {
                get = function(key)
                    if key == "shade_terminals" then return true end
                    if key == "open_mapping" then return "<C-\\>" end
                    return nil
                end,
            }
            package.loaded["toggleterm.ui"] = {
                hl_term = function(term_like) highlight_calls[#highlight_calls + 1] = term_like end,
            }
        end,
    }
    package.loaded["toggleterm"], package.loaded["toggleterm.ui"], package.loaded["toggleterm.config"] = nil, nil, nil
    local is_ok, callback_error = pcall(callback, lazy_loads, highlight_calls)
    package.preload["toggleterm.config"] = nil
    for name, value in pairs(saved) do
        package.loaded[name] = value
    end
    ava_review.setup({})
    if not is_ok then
        error(callback_error, 0)
    end
end

local function test_get_vertical_width_clamps_default_and_explicit_column_widths()
    assert(terminal.get_vertical_width({ agent_width = nil }, 160) == 64, "40% of 160 cols is 64")
    assert(terminal.get_vertical_width({ agent_width = nil }, 120) == 60, "clamps up to 60 on 120 cols")
    assert(terminal.get_vertical_width({ agent_width = nil }, 70) == 50, "respects columns - 20 on narrow screen")
    assert(terminal.get_vertical_width({ agent_width = 72 }, 160) == 72, "honors explicit agent_width")
    assert(terminal.get_vertical_width({ agent_width = 120 }, 100) == 90, "clamps explicit width to columns - 10")
end

local function test_terminal_loads_toggleterm_on_demand_and_attaches_shading_and_mappings()
    with_fake_toggleterm_modules(function(lazy_loads, highlight_calls)
        assert(terminal.ensure_toggleterm_hooks({ agent_load_toggleterm = false }) == false, "disabled skips lazy load")
        assert(#lazy_loads == 0, "no lazy load when disabled")

        ava_review.setup({ agent_load_toggleterm = true, agent_direction = "vertical", agent_width = nil })
        local session = create_mock_session()
        local toggle_count = 0
        local state = terminal.spawn(session, { "/bin/sh", "-c", "sleep 30" }, {}, {
            kind = "claude",
            focus = true,
            on_toggle_hide = function() toggle_count = toggle_count + 1 end,
        })
        assert(state ~= nil, "spawned terminal")
        assert(#lazy_loads == 1, "lazy-loaded toggleterm.nvim once on demand")
        assert(#highlight_calls == 1 and highlight_calls[1].window == state.win, "applied toggleterm hl_term shading")
        assert(vim.bo[state.buf].filetype ~= "toggleterm", "does not set toggleterm filetype")
        assert(vim.b[state.buf].toggle_number == nil, "does not set toggle_number")
        assert(helpers.has_buffer_map(state.buf, "t", "<C-Bslash>"), "maps open_mapping in terminal mode")
        assert(helpers.has_buffer_map(state.buf, "n", "<C-Bslash>"), "maps open_mapping in normal mode")
        assert(helpers.has_buffer_map(state.buf, "n", "<leader>A"), "maps default <leader>A toggle_agent key in normal mode on agent buffer")
        assert(not helpers.has_buffer_map(state.buf, "n", "ga"), "ga is not mapped on agent buffer")
        vim.cmd("stopinsert")
        helpers.press_key("<C-\\>")
        assert(toggle_count == 1, "buffer-local open_mapping calls on_toggle_hide")
        helpers.press_key("<leader>A")
        assert(toggle_count == 2, "buffer-local toggle_agent calls on_toggle_hide")
        terminal.close(session, state)
        pcall(vim.cmd, "tabclose!")
    end)
end

local function test_terminal_skips_toggleterm_when_disabled_and_maps_custom_toggle_key()
    with_fake_toggleterm_modules(function()
        local preloaded_config_hit = 0
        package.preload["toggleterm.config"] = function()
            preloaded_config_hit = preloaded_config_hit + 1
            return { get = function() return true end }
        end
        ava_review.setup({ agent_load_toggleterm = false, agent_direction = "vertical", keys = { toggle_agent = "gA" } })
        local disabled_session = create_mock_session()
        local disabled_state = terminal.spawn(disabled_session, { "/bin/sh", "-c", "sleep 30" }, {}, {
            kind = "claude",
            focus = false,
            on_toggle_hide = function() end,
        })
        assert(preloaded_config_hit == 0, "agent_load_toggleterm = false must not load toggleterm.config")
        assert(helpers.has_buffer_map(disabled_state.buf, "n", "gA"), "uses custom toggle_agent key on agent buffer")
        terminal.close(disabled_session, disabled_state)
        pcall(vim.cmd, "tabclose!")
    end)
end

local function test_hide_keeps_terminal_job_alive_and_preserves_editor_focus()
    ava_review.setup({ agent_load_toggleterm = false, agent_direction = "vertical", agent_width = nil })
    local session, origin_window = create_mock_session()
    local state = terminal.spawn(session, { "/bin/sh", "-c", "sleep 30" }, {}, { kind = "claude", focus = false })
    assert(state ~= nil and terminal.has_live_agent(session), "agent job is live")
    assert(vim.api.nvim_get_current_win() == origin_window, "focus = false keeps cursor in origin window")
    assert(vim.fn.mode(1):sub(1, 1) == "n", "focus = false stays in Normal mode")
    assert(vim.bo[state.buf].bufhidden == "hide", "bufhidden is hide")
    assert(vim.w[state.win].ava_review_side == true, "vertical split marked ava_review_side")

    local first_buffer, first_job, first_window = state.buf, state.job, state.win
    vim.api.nvim_win_close(first_window, true)
    assert(vim.wait(1000, function() return state.win == nil end), "WinClosed clears state.win")
    assert(terminal.is_open(session) == false, "is_open is false after close")
    assert(terminal.has_live_agent(session) == true, "job stays live after window close")
    assert(vim.api.nvim_buf_is_valid(first_buffer), "buffer survives window close")

    local reopened_window = terminal.show(session, state, { focus = true })
    assert(reopened_window ~= nil and vim.api.nvim_win_is_valid(reopened_window), "show reopens window")
    assert(state.buf == first_buffer and state.job == first_job, "reuses existing buffer and job")
    assert(vim.api.nvim_get_current_win() == reopened_window, "focus = true focuses agent window")
    vim.cmd("stopinsert")

    terminal.close(session, state)
    assert(not vim.api.nvim_buf_is_valid(first_buffer), "close deletes buffer")
    assert(vim.fn.jobwait({ first_job }, 2000)[1] ~= -1, "close stops job")
    pcall(vim.cmd, "tabclose!")
end

local function test_float_direction_spawns_hidden_in_background_when_unfocused()
    ava_review.setup({ agent_load_toggleterm = false, agent_direction = "float" })
    local float_session, float_origin = create_mock_session()
    local float_state = terminal.spawn(float_session, { "/bin/sh", "-c", "sleep 30" }, {}, { kind = "claude", focus = false })
    assert(float_state ~= nil and terminal.has_live_agent(float_session), "float background spawn is live")
    assert(float_state.win == nil and terminal.is_open(float_session) == false, "float stays hidden on focus = false")
    assert(vim.api.nvim_get_current_win() == float_origin, "focus remains in origin window")

    local float_window = terminal.show(float_session, float_state, { focus = true })
    assert(float_window ~= nil and vim.api.nvim_win_get_config(float_window).relative == "editor", "interactive show opens float")
    vim.cmd("stopinsert")
    assert(terminal.hide(float_session, float_state) == true, "hide closes float")
    assert(terminal.has_live_agent(float_session) == true, "float job stays alive after hide")
    terminal.close(float_session, float_state)
    pcall(vim.cmd, "tabclose!")
end

local function test_dedicated_agent_tab_hide_closes_tab_and_returns_to_review_tab()
    ava_review.setup({ agent_load_toggleterm = false, agent_direction = "tab" })
    local tab_session = create_mock_session()
    local tab_state = terminal.spawn(tab_session, { "/bin/sh", "-c", "sleep 30" }, {}, { kind = "claude", focus = true })
    assert(tab_state ~= nil and tab_state.win ~= nil, "tab agent opened")
    vim.cmd("stopinsert")
    local agent_tab = vim.api.nvim_win_get_tabpage(tab_state.win)
    assert(agent_tab ~= tab_session.tab, "agent opened in dedicated tabpage")

    vim.api.nvim_set_current_tabpage(tab_session.tab)
    terminal.show(tab_session, tab_state, { focus = true })
    vim.cmd("stopinsert")
    assert(vim.api.nvim_get_current_tabpage() == agent_tab, "show from review tab switches to existing agent tab")

    assert(terminal.hide(tab_session, tab_state) == true, "hide closes dedicated agent tab")
    assert(vim.api.nvim_get_current_tabpage() == tab_session.tab, "returns focus to session.tab")
    assert(terminal.has_live_agent(tab_session) == true, "agent job stays alive after closing its tab")
    terminal.close(tab_session, tab_state)
    pcall(vim.cmd, "tabclose!")
end

local function test_tab_split_breakout_hide_closes_only_breakout_tab_and_preserves_split()
    ava_review.setup({ agent_load_toggleterm = false, agent_direction = "vertical", keys = { toggle_agent = "gA" } })
    local split_session = create_mock_session()
    local split_state = terminal.spawn(split_session, { "/bin/sh", "-c", "sleep 30" }, {}, { kind = "claude", focus = true })
    assert(split_state ~= nil and split_state.win ~= nil, "vertical split agent opened")
    vim.cmd("stopinsert")
    local original_split_window = split_state.win
    vim.cmd("tab split")
    local breakout_tab = vim.api.nvim_get_current_tabpage()
    local breakout_window = vim.api.nvim_get_current_win()
    assert(breakout_tab ~= split_session.tab, "tab split created breakout tab")
    assert(terminal.find_agent_window(split_state) == breakout_window, "find_agent_window prefers current breakout window")
    assert(terminal.hide(split_session, split_state) == true, "hide closes breakout tab window")
    assert(not vim.api.nvim_win_is_valid(breakout_window), "breakout window closed")
    assert(vim.api.nvim_win_is_valid(original_split_window), "original split in session.tab preserved")
    assert(vim.api.nvim_get_current_tabpage() == split_session.tab, "returned focus to session.tab")
    assert(terminal.has_live_agent(split_session) == true, "agent job stays alive")
    terminal.close(split_session, split_state)
    pcall(vim.cmd, "tabclose!")
    ava_review.setup({})
end

local function assert_float_footer(setup_options, expected_key, unexpected_key)
    ava_review.setup(setup_options)
    local float_session = create_mock_session()
    local float_state = terminal.spawn(float_session, { "/bin/sh", "-c", "sleep 30" }, {}, { kind = "claude", focus = true })
    vim.cmd("stopinsert")
    local raw_footer = vim.api.nvim_win_get_config(float_state.win).footer
    local footer_text = type(raw_footer) == "table" and raw_footer[1][1] or tostring(raw_footer or "")
    assert(footer_text:find(expected_key, 1, true) ~= nil, "float footer missing " .. expected_key .. ": " .. footer_text)
    if unexpected_key then
        assert(footer_text:find(unexpected_key, 1, true) == nil, "float footer contains stale " .. unexpected_key .. ": " .. footer_text)
    end
    terminal.close(float_session, float_state)
    pcall(vim.cmd, "tabclose!")
end

local function test_float_footer_reflects_default_and_custom_toggle_agent_key()
    assert_float_footer({ agent_load_toggleterm = false, agent_direction = "float" }, "<leader>A", "ga")
    assert_float_footer({ agent_load_toggleterm = false, agent_direction = "float", keys = { toggle_agent = "gA" } }, "gA", nil)
    ava_review.setup({})
end

local function test_standalone_terminal_binds_toggle_agent_without_toggle_panel()
    ava_review.setup({ agent_load_toggleterm = false, agent_direction = "vertical" })
    local standalone_session = create_mock_session()
    standalone_session.is_standalone = true
    local state = terminal.spawn(standalone_session, { "/bin/sh", "-c", "sleep 30" }, {}, {
        kind = "claude",
        focus = false,
        on_toggle_hide = function() end,
    })
    assert(state ~= nil, "spawned standalone terminal")
    assert(helpers.has_buffer_map(state.buf, "n", "<leader>A"), "standalone terminal maps <leader>A")
    assert(not helpers.has_buffer_map(state.buf, "n", "gP"), "standalone terminal skips gP toggle_panel")
    terminal.close(standalone_session, state)
    pcall(vim.cmd, "tabclose!")
    ava_review.setup({})
end

test_get_vertical_width_clamps_default_and_explicit_column_widths()
test_terminal_loads_toggleterm_on_demand_and_attaches_shading_and_mappings()
test_terminal_skips_toggleterm_when_disabled_and_maps_custom_toggle_key()
test_standalone_terminal_binds_toggle_agent_without_toggle_panel()
test_hide_keeps_terminal_job_alive_and_preserves_editor_focus()
test_float_direction_spawns_hidden_in_background_when_unfocused()
test_dedicated_agent_tab_hide_closes_tab_and_returns_to_review_tab()
test_tab_split_breakout_hide_closes_only_breakout_tab_and_preserves_split()
test_float_footer_reflects_default_and_custom_toggle_agent_key()

print("agent_terminal_spec: ok")

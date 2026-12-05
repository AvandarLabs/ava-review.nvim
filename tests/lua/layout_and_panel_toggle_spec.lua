-- Specs for automatic review-tab layout width reconciliation, topology-aware
-- layout resets (`<C-w>=` and `:AvaReview reset-layout`), and `:AvaReview panel` / `gP`.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local layout = require("ava-review.views.layout")
local panel_view = require("ava-review.views.panel")
local session = require("ava-review.session")
local view_mode = require("ava-review.view_mode")

local function setup_session()
    vim.o.columns = 180
    view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    vim.fn.writefile({ "hello", "world" }, worktree .. "/README.md")
    vim.fn.writefile({ "local x = 1" }, worktree .. "/src/main.lua")

    ava_review.setup({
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
    local agent_buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[agent_buffer].bufhidden = "hide"
    local agent_window_module = require("ava-review.agent.window")
    local agent_window = agent_window_module.open_for_direction(review, agent_buffer, direction, "claude", ava_review.config)
    review.agent = { buf = agent_buffer, win = agent_window, job = 999, exited = false, kind = "claude" }
    layout.reconcile(review, { force = true })
    return agent_window, agent_buffer
end

local function close_fake_agent(review, agent_window, agent_buffer)
    if agent_window and vim.api.nvim_win_is_valid(agent_window) then
        pcall(vim.api.nvim_win_close, agent_window, true)
    end
    if agent_buffer and vim.api.nvim_buf_is_valid(agent_buffer) then
        pcall(vim.api.nvim_buf_delete, agent_buffer, { force = true })
    end
    review.agent = nil
end

local context = {
    helpers = helpers,
    ava_review = ava_review,
    layout = layout,
    panel_view = panel_view,
    session = session,
    setup_session = setup_session,
    attach_fake_agent = attach_fake_agent,
    close_fake_agent = close_fake_agent,
}

dofile(root .. "/tests/lua/layout_and_panel_toggle_spec/transitions.lua")(context)
dofile(root .. "/tests/lua/layout_and_panel_toggle_spec/reset.lua")(context)

print("layout_and_panel_toggle_spec: ok")

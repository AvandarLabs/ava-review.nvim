-- Specs for automatic review-tab layout width reconciliation, topology-aware
-- layout resets (`<C-w>=` and `:Jpr reset-layout`), and `:Jpr panel` / `gP`.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local jpr = require("jpr")
local layout = require("jpr.views.layout")
local panel_view = require("jpr.views.panel")
local session = require("jpr.session")
local view_mode = require("jpr.view_mode")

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

local function close_fake_agent(review, agent_win, agent_buf)
    if agent_win and vim.api.nvim_win_is_valid(agent_win) then
        pcall(vim.api.nvim_win_close, agent_win, true)
    end
    if agent_buf and vim.api.nvim_buf_is_valid(agent_buf) then
        pcall(vim.api.nvim_buf_delete, agent_buf, { force = true })
    end
    review.agent = nil
end

local context = {
    helpers = helpers,
    jpr = jpr,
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

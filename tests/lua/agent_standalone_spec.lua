-- Specs for per-tab standalone coding-agent panels outside review sessions and
-- native visual code-range insertion in standalone and review tabs.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")

local ava_review = require("ava-review")
local harness = dofile(root .. "/tests/lua/agent_standalone_spec/harness.lua")
local state = harness.setup_harness(root, ava_review)
local context = {
    ava_review = ava_review,
    session = require("ava-review.session"),
    agent = require("ava-review.agent"),
    standalone = require("ava-review.agent.standalone"),
    view_mode = require("ava-review.view_mode"),
    harness = harness,
    state = state,
}

dofile(root .. "/tests/lua/agent_standalone_spec/lifecycle.lua")(context)
dofile(root .. "/tests/lua/agent_standalone_spec/visual.lua")(context)

vim.fn.delete(state.scratch_directory, "rf")
print("agent_standalone_spec: ok")

local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local helpers = dofile(root .. "/tests/lua/support/helpers.lua")
local ava_review = require("ava-review")
local view_mode = require("ava-review.view_mode")

view_mode.path = vim.fn.tempname()
ava_review.setup({ binary = root .. "/tests/lua/fixtures/fake_engine.sh" })
local request_log = vim.fn.tempname()
vim.env.FAKE_ENGINE_LOG = request_log
local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree, "p")
vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
vim.fn.writefile({ "untouched" }, worktree .. "/OTHER.md")

local context = {
    root = root,
    helpers = helpers,
    worktree = worktree,
    count_requests = function(...)
        return helpers.count_requests(request_log, ...)
    end,
}

dofile(root .. "/tests/lua/diff_view_spec/unified.lua")(context)
dofile(root .. "/tests/lua/diff_view_spec/split_and_nav.lua")(context)

print("diff_view_spec: ok")

local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local session = require("ava-review.session")
local view_mode = require("ava-review.view_mode")

view_mode.path = vim.fn.tempname()
local log = vim.fn.tempname()
vim.env.FAKE_ENGINE_LOG = log
ava_review.setup({ binary = root .. "/tests/lua/fixtures/fake_engine.sh" })

local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree, "p")
vim.fn.writefile({ "hello", "new", "line three", "line four", "line five" }, worktree .. "/README.md")

local function find_submit_window()
    return helpers.find_floating_window("Submit Review")
end

local function find_summary_editor_window()
    return helpers.find_floating_window("Review Summary")
end

local function find_submit_confirm_window()
    return helpers.find_floating_window("Confirm GitHub Review Submission")
end

local function get_window_lines(window)
    return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(window), 0, -1, false)
end

-- 1. session.submit_current() without open session errors via ava_review.error.
local errors, infos = {}, {}
require("ava-review.notify").set_listener(function(kind, message)
    if kind == "error" then
        errors[#errors + 1] = message
    elseif kind == "info" or kind == "success" then
        infos[#infos + 1] = message
    end
end)

local context = {
    helpers = helpers,
    log = log,
    worktree = worktree,
    errors = errors,
    infos = infos,
    find_submit_window = find_submit_window,
    find_summary_editor_window = find_summary_editor_window,
    find_submit_confirm_window = find_submit_confirm_window,
    get_window_lines = get_window_lines,
}

dofile(root .. "/tests/lua/submit_view_spec/modal_and_editor.lua")(context)
dofile(root .. "/tests/lua/submit_view_spec/scenarios_and_mouse.lua")(context)

require("ava-review.notify").set_listener(nil)
session.close_current()

print("submit_view_spec: ok")

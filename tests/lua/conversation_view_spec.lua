local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local session = require("ava-review.session")
local main_window = require("ava-review.views.main_window")
local view_mode = require("ava-review.view_mode")
local render_threads = require("ava-review.render.threads")
local conversation = require("ava-review.views.conversation")

view_mode.path = vim.fn.tempname()
local log = vim.fn.tempname()
vim.env.FAKE_ENGINE_LOG = log
ava_review.setup({ binary = root .. "/tests/lua/fixtures/fake_engine.sh" })

local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree, "p")
vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")

local errors, infos = {}, {}
local original_error, original_info = ava_review.error, ava_review.info
ava_review.error = function(message)
    errors[#errors + 1] = message
end
ava_review.info = function(message)
    infos[#infos + 1] = message
end

local function find_tab_window_by_buffer_name(tab, substring)
    for _, candidate_window in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(candidate_window))
        if name:find(substring, 1, true) ~= nil then
            return candidate_window
        end
    end
    return nil
end


local context = {
    root = root,
    helpers = helpers,
    log = log,
    worktree = worktree,
    errors = errors,
    infos = infos,
    find_tab_window_by_buffer_name = find_tab_window_by_buffer_name,
}

dofile(root .. "/tests/lua/conversation_view_spec/render_and_compose.lua")(context)
dofile(root .. "/tests/lua/conversation_view_spec/actions.lua")(context)

ava_review.error = original_error
ava_review.info = original_info
session.close_current()

print("conversation_view_spec: ok")

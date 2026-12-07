local root = vim.fn.getcwd()
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local index = require("ava-review.views.diff.index_buffer")
local main_window = require("ava-review.views.main_window")
local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree, "p")
vim.fn.writefile({ "on disk" }, worktree .. "/sample.md")
local session = {
    worktree = worktree,
    tab = vim.api.nvim_get_current_tabpage(),
    view = {
        localContext = { comparison = "staged", scopeKind = "staged" },
        files = { { path = "sample.md" } },
    },
}
local window = vim.api.nvim_get_current_win()
local buffer = index.open(session, window, "sample.md", 2)
index.apply_text(buffer, window, { isIndexSide = true, currentText = "one\ntwo\n" })
assert(vim.api.nvim_buf_get_name(buffer) == "ava-review://index/sample.md")
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buffer, 0, -1, false), { "one", "two" }))
assert(not vim.bo[buffer].modifiable and vim.bo[buffer].readonly)
assert(vim.api.nvim_win_get_cursor(window)[1] == 2)
index.bind_open_worktree(session, buffer)
local open_worktree = vim.iter(vim.api.nvim_buf_get_keymap(buffer, "n")):find(function(mapping)
    return mapping.lhs == "gf"
end)
assert(open_worktree and open_worktree.callback)
open_worktree.callback()
local opened = vim.api.nvim_win_get_buf(window)
assert(vim.uv.fs_realpath(vim.api.nvim_buf_get_name(opened)) == vim.uv.fs_realpath(main_window.validate_worktree_path(session, "sample.md")))
assert(require("ava-review.views.diff").buffer_to_changed_path(session, opened) == nil)
vim.fn.delete(worktree, "rf")
print("staged_index_spec: ok")

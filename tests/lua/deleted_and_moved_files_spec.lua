local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local diff_view = require("jpr.views.diff")
local main_window = require("jpr.views.main_window")
local session_mod = require("jpr.session")

local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree .. "/src", "p")
vim.fn.writefile({ "fn moved() {}", "let x = 1;" }, worktree .. "/src/new.rs")

local tab = vim.api.nvim_get_current_tabpage()
local win = vim.api.nvim_get_current_win()
local fake_diffs = {
    ["src/gone.rs"] = {
        path = "src/gone.rs",
        binary = false,
        baseText = "old line 1\nold line 2\n",
        added = {},
        removed = {
            { above = 1, lines = { { text = "old line 1", words = {} }, { text = "old line 2", words = {} } } },
        },
        threads = {},
        isDeleted = true,
    },
    ["src/old.rs"] = {
        path = "src/old.rs",
        binary = false,
        baseText = "fn moved() {}\n",
        added = {},
        removed = {
            { above = 1, lines = { { text = "fn moved() {}", words = {} } } },
        },
        threads = {},
        isDeleted = true,
    },
    ["src/new.rs"] = {
        path = "src/new.rs",
        binary = false,
        baseText = "fn moved() {}\n",
        added = { { line = 2, words = {} } },
        removed = {},
        threads = {},
        isDeleted = false,
    },
}

local review = {
    tab = tab,
    worktree = worktree,
    number = 7,
    repo = "octo/widgets",
    client = {},
    view = {
        files = {
            { path = "src/gone.rs", additions = 0, deletions = 2, viewed = "UNVIEWED", status = "deleted" },
            { path = "src/old.rs", additions = 0, deletions = 1, viewed = "UNVIEWED", status = "deleted" },
            { path = "src/new.rs", additions = 1, deletions = 0, viewed = "UNVIEWED", status = "renamed", previousPath = "src/old.rs" },
        },
    },
}

local original_request = session_mod.request
session_mod.request = function(_, method, params, on_ok)
    if method == "fileDiff" then
        vim.schedule(function()
            on_ok(fake_diffs[params.path])
        end)
    end
end

diff_view.attach(review)

-- Opening a deleted file opens a non-modifiable read-only scratch buffer with the red overlay intact.
main_window.edit(review, win, "src/gone.rs")
local deleted_buf = vim.api.nvim_win_get_buf(win)
assert(vim.bo[deleted_buf].buftype == "nofile", "deleted buffer must be nofile: " .. vim.bo[deleted_buf].buftype)
assert(vim.bo[deleted_buf].modifiable == false, "deleted buffer must not be modifiable")
assert(vim.bo[deleted_buf].readonly == true, "deleted buffer must be readonly")
assert(vim.b[deleted_buf].jpr_deleted_path == "src/gone.rs", "deleted buffer tracks its PR path")
assert(diff_view.buffer_to_changed_path(review, deleted_buf) == "src/gone.rs", "diff view recognizes deleted buffer path")

local diff_ns = vim.api.nvim_get_namespaces()["jpr-diff"]
assert(vim.wait(2000, function()
    return #vim.api.nvim_buf_get_extmarks(deleted_buf, diff_ns, 0, -1, {}) > 0
end), "deleted buffer still renders red removed virtual lines")

-- Opening the moved file's NEW path opens an editable real file buffer on disk.
main_window.edit(review, win, "src/new.rs")
local moved_buf = vim.api.nvim_win_get_buf(win)
assert(vim.bo[moved_buf].buftype == "", "new path of moved file must be a real editable buffer")
assert(vim.bo[moved_buf].modifiable == true, "new path of moved file must be modifiable")
assert(vim.bo[moved_buf].readonly == false, "new path of moved file must not be readonly")

-- Opening the original (now missing) path manually via :edit is still locked read-only once fileDiff reports isDeleted.
vim.cmd.edit(vim.fn.fnameescape(worktree .. "/src/old.rs"))
local manual_old_buf = vim.api.nvim_win_get_buf(win)
diff_view.apply(review, win)
assert(vim.wait(2000, function()
    return vim.bo[manual_old_buf].modifiable == false and vim.bo[manual_old_buf].readonly == true
end), "manually opened missing original path must be locked non-modifiable")

diff_view.detach(review)
session_mod.request = original_request
vim.fn.delete(worktree, "rf")

print("deleted_and_moved_files_spec: ok")

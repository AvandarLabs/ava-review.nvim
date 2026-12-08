local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local guide = require("ava-review.views.guide")
local session_module = require("ava-review.session")
local main_window = require("ava-review.views.main_window")
local review = {
    buf_key_value = "guide-test", tab = vim.api.nvim_get_current_tabpage(),
    view = {
        protocol = { identity = { branch = "branch", comparison = "." } },
        files = { { path = "a.rs", viewed = "UNVIEWED" }, { path = "b.rs", viewed = "VIEWED" } },
        companion = {
            reviewDir = "/review", artifacts = { guideJson = { status = "ready" } },
            guide = { generatedAt = "2026-12-07T00:00:00Z", progress = { viewed = 1, total = 2 }, groups = {
                { n = 1, name = "Files", kind = "feature", viewedCount = 1, reviewableCount = 2,
                    files = { { path = "a.rs", isChanged = true }, { path = "b.rs", isChanged = true } } },
            } },
        },
    },
}
local opened
main_window.edit = function(_, _, path) opened = path end
guide.show(review)
local buffer = vim.api.nvim_get_current_buf()
assert(vim.api.nvim_buf_get_name(buffer):find("ava-review://guide/", 1, true))
local snapshot = require("ava-review.session.clone.snapshot")
review.agent = {}
assert(snapshot.is_source_ui_buffer({ source_session = review, agent = {} }, buffer))
local function line_of(path)
    for line, row in pairs(review.guide.rows) do
        if row.path == path then return line end
    end
    error("no row for " .. path)
end
local maps = vim.api.nvim_buf_get_keymap(buffer, "n")
assert(#maps == 4)
vim.api.nvim_win_set_cursor(0, { line_of("b.rs"), 0 })
vim.cmd.normal({ args = { "o" } })
assert(opened == "b.rs")
local serde_group = review.view.companion.guide.groups[1]
serde_group.orient = "New orientation line"
serde_group.files[2].openLocalThreads = 2
guide.refresh(review)
assert(vim.api.nvim_win_get_cursor(0)[1] == line_of("b.rs"))
assert(vim.api.nvim_get_current_line():find("[2L]", 1, true))

local responses, failures = {}, {}
session_module.request = function(_, method, params, on_result, on_error)
    assert(method == "companionDocument" and params.kind == "guideMarkdown")
    responses[#responses + 1] = on_result
    failures[#failures + 1] = on_error
end
review.view.companion.guide = nil
review.view.companion.artifacts = {
    guideJson = { status = "invalid", message = "broken guide" },
    guideMarkdown = { status = "ready", path = "/review/guide.md" },
}
guide.refresh(review, { "guideJson", "guideMarkdown" })
guide.refresh(review)
assert(#responses == 1)
responses[1]({ path = "/review/guide.md", text = "Fallback" })
local lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
assert(vim.tbl_contains(lines, "guide.json invalid: broken guide") and vim.tbl_contains(lines, "Fallback"))

vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(false, true))
review.view.protocol.identity.branch = "retargeted"
review.view.companion.reviewDir = "/other"
review.view.companion.artifacts.guideMarkdown.path = "/other/guide.md"
guide.refresh(review)
vim.api.nvim_win_set_buf(0, buffer)
assert(vim.api.nvim_buf_get_lines(buffer, 0, 1, false)[1] == "Diff guide: retargeted vs .",
    "a hidden guide cannot display the previous review on native buffer navigation")
assert(#responses == 2, "returning to a visible guide requests its current fallback")
failures[2]({ message = "temporarily unavailable" })
guide.refresh(review)
assert(#responses == 2, "unrelated updates do not retry failed requests")
guide.show(review)
guide.show(review)
assert(#responses == 3, "explicit reopening retries once and coalesces the new request")
responses[3]({ path = "/other/guide.md", text = "New fallback" })
assert(vim.tbl_contains(vim.api.nvim_buf_get_lines(buffer, 0, -1, false), "New fallback"))
guide.close(review)
assert(not vim.api.nvim_buf_is_valid(buffer))
print("guide_view_spec: ok")

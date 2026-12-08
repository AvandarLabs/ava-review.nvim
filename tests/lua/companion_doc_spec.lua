local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local documents = require("ava-review.views.companion_doc")
local session_module = require("ava-review.session")
local path = "/review-a/walkthrough.md"
local session = {
    buf_key_value = "companion-test",
    tab = vim.api.nvim_get_current_tabpage(),
    view = { companion = { reviewDir = "/review-a", artifacts = {
        walkthrough = { status = "ready", path = path },
    } } },
}
local sent = {}
local warnings = {}
require("ava-review").warn = function(message) warnings[#warnings + 1] = message end
session_module.request = function(_, method, params, accept)
    assert(method == "companionDocument" and params.kind == "walkthrough")
    sent[#sent + 1] = accept
end

local text = "# Walkthrough\r\n\n![flow](walkthrough-assets/flow.png)\n\n```mermaid\ngraph TD; A-->B\n```\n"
documents.show(session, "walkthrough")
local buffer = vim.api.nvim_get_current_buf()
assert(vim.api.nvim_buf_get_name(buffer):find("ava-review://companion/walkthrough/", 1, true))
for name, expected in pairs({
    buftype = "nofile", bufhidden = "hide", swapfile = false, modifiable = false,
    readonly = true, modeline = false, filetype = "markdown",
}) do
    assert(vim.bo[buffer][name] == expected, name)
end

documents.refresh(session, { "walkthrough" })
assert(#sent == 2)
sent[2]({ path = path, text = text })
sent[1]({ path = path, text = "stale" })
local lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
assert(table.concat(lines, "\n") .. "\n" == text, vim.inspect(lines))
assert(not pcall(vim.cmd, "write"))
local marks = vim.api.nvim_buf_get_extmarks(buffer, -1, 0, 0, { details = true })
assert(marks[1][4].virt_lines_above)

session.view.companion.artifacts.walkthrough.status = "missing"
documents.refresh(session, { "walkthrough" })
assert(#sent == 2 and vim.deep_equal(vim.api.nvim_buf_get_lines(buffer, 0, -1, false), lines))

local next_path = "/review-b/walkthrough.md"
session.view.companion = { reviewDir = "/review-b", artifacts = {
    walkthrough = { status = "ready", path = next_path },
} }
documents.refresh(session, {})
assert(#sent == 3)
assert(vim.api.nvim_buf_get_lines(buffer, 0, -1, false)[1] == "")
sent[3]({ text = "new review", path = next_path })
assert(vim.api.nvim_buf_get_lines(buffer, 0, -1, false)[1] == "new review")

session.is_read_only = true
documents.refresh(session, { "walkthrough" })
documents.refresh(session, { "walkthrough" })
assert(#warnings == 1 and warnings[1]:find("cannot refresh", 1, true))

local snapshot = require("ava-review.session.clone.snapshot")
session.agent = {}
assert(snapshot.is_source_ui_buffer({ source_session = session, agent = {} }, buffer))
documents.close(session)
assert(not vim.api.nvim_buf_is_valid(buffer))

print("companion_doc_spec: ok")

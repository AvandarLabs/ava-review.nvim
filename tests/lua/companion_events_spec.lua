local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local core_module = require("ava-review.session.core")
local events = require("ava-review.session.events")
local documents = require("ava-review.views.companion_doc")
local session_module = require("ava-review.session")

local function view_for(directory)
    return { companion = { reviewDir = directory, artifacts = {
        summary = { status = "ready", path = directory .. "/summary.md" },
        testPlan = { status = "ready", path = directory .. "/test-plan.md" },
    } } }
end

local core = core_module.create_core({ view = view_for("/review-a") })
local first = core_module.create_tab_session(core, vim.api.nvim_get_current_tabpage())
first.buf_key_value = "first"
vim.cmd.tabnew()
local second = core_module.create_tab_session(core, vim.api.nvim_get_current_tabpage())
second.buf_key_value = "second"

local requests = {}
session_module.request = function(session, method, params, receive)
    assert(method == "companionDocument")
    requests[#requests + 1] = { session = session, kind = params.kind, path = session.view.companion.artifacts[params.kind].path, receive = receive }
end

documents.show(first, "summary", { win = vim.api.nvim_tabpage_get_win(first.tab), focus = false })
documents.show(second, "testPlan")
documents.show(second, "summary")
assert(#requests == 3)
local function deliver(view, kinds)
    events.on_notification(first, "event", { type = "companionChanged", view = view, kinds = kinds }, function()
        error("companion events should not redraw code")
    end)
end

deliver(view_for("/review-a"), { "summary" })
assert(#requests == 5)
assert(requests[4].session == first and requests[4].kind == "summary")
assert(requests[5].session == second and requests[5].kind == "summary")
requests[4].receive({ path = requests[4].path, text = "ready" })
requests[5].receive({ path = requests[5].path, text = "ready" })
assert(first.companion_docs.summary.text == "ready" and second.companion_docs.summary.text == "ready")

deliver(view_for("/review-b"), { "summary", "testPlan" })
assert(#requests == 8 and first.companion_docs.summary.text == nil)
requests[1].receive({ path = "/review-a/summary.md", text = "stale" })
assert(first.companion_docs.summary.text == nil)
requests[6].receive({ path = "/review-b/summary.md", text = "new review" })
assert(first.companion_docs.summary.text == "new review")
documents.close(first)
documents.close(second)
print("companion_events_spec: ok")

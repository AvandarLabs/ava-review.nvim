local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local pdf = require("ava-review.companion.pdf")
local path = "/review with spaces/pdfs/feature-x--dot-walkthrough.pdf"
local artifact = { status = "ready", path = path }
local review = { is_read_only = true, view = { companion = { artifacts = { walkthroughPdf = artifact } } } }
local messages = {}
require("ava-review").error = function(message) messages[#messages + 1] = message end
local opened = 0
vim.ui.open = function(...)
    assert(select("#", ...) == 1 and (...) == path)
    opened = opened + 1
end
pdf.open(review)
assert(opened == 1 and #messages == 0)
artifact.status = "missing"
pdf.open(review)
assert(opened == 1 and messages[1]:find(path, 1, true))
artifact.status = "ready"
vim.ui.open = function() return nil, "no opener" end
pdf.open(review)
assert(messages[2]:find("no opener", 1, true))
vim.ui.open = function() error("could not start") end
pdf.open(review)
assert(messages[3]:find("could not start", 1, true) and messages[3]:find(path, 1, true))
print("companion_pdf_spec: ok")

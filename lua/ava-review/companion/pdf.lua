-- Opens the engine's exact walkthrough PDF path through Neovim.
local companion = require("ava-review.companion")
local header = require("ava-review.render.panel.header")

local M = {}

--- Opens the available PDF without searching the review directory.
function M.open(session)
    local report = require("ava-review").error
    local artifact = session and companion.get_artifact(session.view, "walkthroughPdf")
    if not artifact then
        return report("The walkthrough PDF path is unavailable until the review directory is pinned.")
    end
    local label = header.one_line(artifact.path)
    if artifact.status ~= "ready" then
        return report(("No walkthrough PDF at %s (%s). review-prep writes it with the walkthrough."):format(label, artifact.status))
    end
    local is_ok, command_or_error, open_error = pcall(vim.ui.open, artifact.path)
    local problem = is_ok and open_error or (not is_ok and command_or_error)
    if problem then
        return report(("Could not open %s. %s"):format(label, header.one_line(problem)))
    end
end

return M

-- Neovim-only actions for documents prepared for the active review.
local companion = require("ava-review.companion")
local M = {}

local ACTIONS = {
    { id = "diff-guide", kind = "guideJson", label = "Open Diff Guide", help = "Show the prepared diff guide and live review badges." },
    { id = "guide-markdown", kind = "guideMarkdown", label = "Open Diff Guide Markdown", help = "Read the rendered Markdown guide." },
    { id = "prep-summary", kind = "summary", label = "Open Prepared Summary", help = "Read the prepared summary for this comparison." },
    { id = "test-plan", kind = "testPlan", label = "Open Manual Test Plan", help = "Read the prepared manual verification steps." },
    { id = "walkthrough", kind = "walkthrough", label = "Open Walkthrough Markdown", help = "Read the walkthrough as Markdown." },
    { id = "walkthrough-pdf", kind = "walkthroughPdf", label = "Open Walkthrough PDF", help = "Open the PDF for this exact comparison in the system viewer." },
}

--- Finds the companion action described by a typed command id.
function M.find_action(id)
    for _, action in ipairs(ACTIONS) do
        if action.id == id then
            return action
        end
    end
end

--- Dispatches a companion action in the current review tab.
function M.open(action)
    local session = require("ava-review.session").current()
    if action.kind == "guideJson" then
        return require("ava-review.views.guide").show(session)
    end
    if action.kind == "walkthroughPdf" then
        return require("ava-review.companion.pdf").open(session)
    end
    return companion.open_document(session, action.kind)
end

local function is_executable(context, kind)
    if not context or context.has_session ~= true then
        return false
    end
    local metadata = context.companion
    if kind == "guideJson" then
        return metadata ~= nil
    end
    local artifact = metadata and metadata.artifacts and metadata.artifacts[kind]
    if kind == "walkthroughPdf" then
        return artifact ~= nil and artifact.status == "ready"
    end
    return artifact ~= nil and artifact.status ~= "missing"
end

--- Builds palette entries from the same definitions used by typed commands.
function M.create_specs()
    local specs = {}
    for _, action in ipairs(ACTIONS) do
        specs[#specs + 1] = {
            id = action.id, label = action.label, help = action.help, requires_session = true,
            when = function(context) return is_executable(context, action.kind) end,
            execute = function() return M.open(action) end,
        }
    end
    return specs
end

return M

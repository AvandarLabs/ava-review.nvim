-- Shared metadata and request helpers for the prepared review views.
local header = require("ava-review.render.panel.header")
local M = {}

M.LABELS = {
    guideMarkdown = "Diff guide Markdown",
    summary = "Prepared summary",
    testPlan = "Manual test plan",
    walkthrough = "Walkthrough Markdown",
    walkthroughPdf = "Walkthrough PDF",
}

--- Returns metadata for a pinned review, or nil while it is loading.
function M.get_companion(view)
    return type(view) == "table" and type(view.companion) == "table" and view.companion or nil
end

--- Gets one artifact entry from a session view.
function M.get_artifact(view, kind)
    local companion = M.get_companion(view)
    return companion and companion.artifacts and companion.artifacts[kind] or nil
end

--- Splits literal Markdown into buffer lines.
function M.split_document_text(text)
    local lines = vim.split(text, "\n", { plain = true })
    if text:sub(-1) == "\n" then
        table.remove(lines)
    end
    return lines
end

--- Describes the current status of an unavailable artifact.
function M.build_diagnostic_text(artifact)
    return ("%s [%s] %s"):format(
        header.one_line(artifact.path), artifact.status, header.one_line(artifact.message or "")
    )
end

--- Warns once per review core when cached notes cannot refresh after a crash.
function M.warn_read_only_refresh(session)
    local owner = session.core or session
    if owner.companion_read_only_warning_shown then
        return
    end
    owner.companion_read_only_warning_shown = true
    require("ava-review").warn("Review notes cannot refresh while the review is read-only; showing the last text.")
end

--- Opens a prepared document, or explains how to locate or prepare it.
function M.open_document(session, kind)
    local artifact = session and M.get_artifact(session.view, kind)
    local label = M.LABELS[kind]
    if not artifact then
        return require("ava-review").error(("The %s path is unavailable until the review directory is pinned."):format(label))
    end
    if artifact.status == "missing" then
        return require("ava-review").error(("No %s at %s. Run :AvaReview prep to prepare review notes."):format(
            label, header.one_line(artifact.path)
        ))
    end
    return require("ava-review.views.companion_doc").show(session, kind)
end

--- Requests fresh Markdown and suppresses duplicate RPC error toasts.
function M.request_document(session, kind, on_result, on_error)
    return require("ava-review.session").request(
        session, "companionDocument", { kind = kind }, on_result, on_error, { quiet_error = true }
    )
end

return M

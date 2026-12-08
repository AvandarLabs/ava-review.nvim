-- Pure renderer for the optional prepared diff guide.
local header = require("ava-review.render.panel.header")
local file_row = require("ava-review.render.panel.file_row")

local M = {}

local NOTES = {
    { "summary", "Prepared summary [prep-summary]" },
    { "testPlan", "Manual test plan [test-plan]" },
    { "walkthrough", "Walkthrough [walkthrough]" },
    { "walkthroughPdf", "PDF [walkthrough-pdf]" },
}

local function add_line(content, text, group, row)
    local index = #content.lines + 1
    content.lines[index] = text
    content.rows[index] = row
    if group and #text > 0 then
        content.highlights[#content.highlights + 1] = {
            line = index - 1, col_start = 0, col_end = #text, group = group,
        }
    end
end

local function add_file(content, view, file, guide_file, muted)
    local mark = file_row.build_viewed_mark(file.viewed)
    local modification = file.isModified and "✎ " or ""
    local mark_group = file.viewed == "VIEWED" and "AvaReviewViewed"
        or file.viewed == "DISMISSED" and "AvaReviewDismissed" or nil
    local parts = { "  " .. mark .. " " .. modification .. header.one_line(file.path) }
    if guide_file then
        local badge = header.build_threads_badge_from_counts(guide_file.openPrThreads or 0, guide_file.openLocalThreads or 0)
        if badge then
            parts[#parts + 1] = badge
        end
    end
    if view.pr and file.isLocalOnly then
        parts[#parts + 1] = "[local]"
    end
    local tag = guide_file and header.one_line(guide_file.tag or "") or ""
    if tag ~= "" then
        parts[#parts + 1] = tag
    end
    add_line(content, table.concat(parts, "  "), muted and "AvaReviewMuted" or nil, { kind = "file", path = file.path })
    if mark_group and not muted then
        content.highlights[#content.highlights + 1] = {
            line = #content.lines - 1, col_start = 2, col_end = 2 + #mark, group = mark_group,
        }
    end
end

local function add_group(content, view, group, files)
    local muted = group.isGenerated == true
    local label = header.one_line(group.kind)
    if type(group.ticket) == "string" and group.ticket ~= "" then
        label = label .. " · " .. header.one_line(group.ticket)
    end
    local progress = ""
    if not muted and (group.reviewableCount or 0) > 0 then
        progress = ("  %d/%d viewed"):format(group.viewedCount or 0, group.reviewableCount)
    end
    add_line(content, "")
    add_line(content, ("## %d. %s  (%s)%s"):format(group.n, header.one_line(group.name), label, progress),
        muted and "AvaReviewMuted" or "AvaReviewTitle", { kind = "group", n = group.n })
    local orient = header.one_line(group.orient or "")
    if orient ~= "" then
        add_line(content, orient, "AvaReviewMuted")
    end
    for _, guide_file in ipairs(group.files or {}) do
        local file = files[guide_file.path]
        if guide_file.isChanged and file then
            add_file(content, view, file, guide_file, muted)
        end
    end
end

local function add_notes(content, artifacts)
    local available = {}
    for _, note in ipairs(NOTES) do
        local artifact = artifacts[note[1]]
        if artifact and artifact.status ~= "missing" then
            available[#available + 1] = note[2]
        end
    end
    if #available > 0 then
        add_line(content, "Notes: " .. table.concat(available, " · "), "AvaReviewMuted")
    end
end

local function add_structured(content, view, guide, artifacts)
    local progress = guide.progress or {}
    local groups = guide.groups or {}
    local files = {}
    for _, file in ipairs(view.files or {}) do
        files[file.path] = file
    end
    add_line(content, ("%d files · %d groups · generated %s · %d/%d reviewable viewed"):format(
        #(view.files or {}), #groups, header.one_line(guide.generatedAt or ""), progress.viewed or 0, progress.total or 0
    ), "AvaReviewMuted")
    add_notes(content, artifacts)
    for _, group in ipairs(groups) do
        add_group(content, view, group, files)
    end
    local outside = guide.notInGuide or {}
    if #outside > 0 then
        add_line(content, "")
        add_line(content, ("## Not in guide (%d)"):format(#outside), "AvaReviewTitle")
        for _, path in ipairs(outside) do
            if files[path] then
                add_file(content, view, files[path])
            end
        end
    end
    local stale = guide.noLongerChanged or 0
    if stale > 0 then
        local subject = stale == 1 and "1 guide file is" or ("%d guide files are"):format(stale)
        add_line(content, subject .. " no longer changed. Run :AvaReview prep to regenerate the guide.", "AvaReviewMuted")
    end
end

--- Explains why the structured guide is unavailable.
function M.build_guide_diagnostic(artifact)
    if not artifact or artifact.status == "missing" then
        return "no guide.json"
    end
    return ("guide.json %s: %s"):format(artifact.status, header.one_line(artifact.message or "unavailable"))
end

local function add_fallback(content, artifacts, comparison, options)
    local markdown = artifacts.guideMarkdown
    local guide_json = artifacts.guideJson
    local has_diagnostic = guide_json and guide_json.status ~= "missing"
    if markdown and markdown.status == "ready" then
        add_line(content, M.build_guide_diagnostic(guide_json), "AvaReviewThreadFailed")
        add_line(content, "")
        local text = options.fallback_text
        if text == nil then
            add_line(content, options.fallback_error or "Loading guide.md…", "AvaReviewMuted")
            return
        end
        local lines = vim.split(text, "\n", { plain = true })
        if text:sub(-1) == "\n" then
            table.remove(lines)
        end
        for _, line in ipairs(lines) do
            add_line(content, line)
        end
    else
        add_line(content, ("No diff guide for %s yet."):format(comparison), "AvaReviewMuted")
        if has_diagnostic then
            add_line(content, M.build_guide_diagnostic(guide_json), "AvaReviewThreadFailed")
        end
        if options.can_prep then
            add_line(content, "Run :AvaReview prep to prepare one.", "AvaReviewMuted")
        end
    end
end

--- Builds display lines, highlights, and navigation rows from the session view.
function M.build(view, options)
    local content = { lines = {}, highlights = {}, rows = {} }
    local protocol = view.protocol or {}
    local identity = protocol.identity or {}
    local companion = view.companion or {}
    local guide = companion.guide
    local comparison = header.one_line(identity.comparison or (guide and guide.comparison) or "this review")
    add_line(content, ("Diff guide: %s vs %s"):format(header.one_line(identity.branch or "?"), comparison), "AvaReviewTitle")
    if protocol.drift then
        add_line(content, header.build_paused_text(protocol.drift), "AvaReviewThreadFailed")
    end
    if guide then
        add_structured(content, view, guide, companion.artifacts or {})
    else
        add_fallback(content, companion.artifacts or {}, comparison, options or {})
    end
    return content
end

return M

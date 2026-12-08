-- Pure: turns the engine's SessionView into panel lines, highlights and a
-- line-to-path map. No windows or buffers here.
local header = require("ava-review.render.panel.header")
local progress = require("ava-review.render.panel.progress")
local tree = require("ava-review.render.panel.tree")

local M = {}

M.age = header.age
M.one_line = header.one_line
M.build_branch_detail_lines = header.build_branch_detail_lines
M.sync_text = header.sync_text
M.build_worktree_badge_from_view = header.build_worktree_badge_from_view
M.build_counts_text = header.build_counts_text
M.build_threads_badge_from_file = header.build_threads_badge_from_file
M.create_flat_tree_from_files = tree.create_flat_tree_from_files
M.collect_directory_toggle_from_files = tree.collect_directory_toggle_from_files
M.find_next_unviewed_path = tree.find_next_unviewed_path
M.create_progress_bar_from_counts = progress.create_progress_bar_from_counts
M.append_progress_bar_highlights = progress.append_progress_bar_highlights

local function create_panel_content()
    local content = { lines = {}, highlights = {}, paths = {}, rows = {}, selectable_lines = {} }
    function content.add_line(text, group)
        content.lines[#content.lines + 1] = text
        if group then
            content.highlights[#content.highlights + 1] = {
                line = #content.lines - 1,
                col_start = 0,
                col_end = #text,
                group = group,
            }
        end
    end
    return content
end

local function render_protocol_state(content, view, width)
    local protocol = type(view.protocol) == "table" and view.protocol or {}
    local drift = type(protocol.drift) == "table" and protocol.drift or nil
    if drift then
        content.add_line(header.build_paused_text(drift), "AvaReviewThreadFailed")
    end
    for _, warning in ipairs(type(protocol.warnings) == "table" and protocol.warnings or {}) do
        local file = type(warning.file) == "string" and (warning.file .. ": ") or ""
        header.add_fitted_line(content, "! " .. header.one_line(file .. tostring(warning.message or "")), "AvaReviewMuted", width)
    end
end

local function render_panel_header(content, view, now, options)
    local pr = view.pr
    local local_context = type(view.localContext) == "table" and view.localContext or nil
    local is_unlinked_local = pr == nil and local_context ~= nil
    if pr then
        header.add_fitted_line(content, ("#%d %s"):format(pr.number, pr.title or ""), "AvaReviewTitle", options.width)
    elseif local_context then
        header.add_fitted_line(
            content,
            ("LOCAL %s vs %s"):format(local_context.branch or "", local_context.comparison or local_context.baseRef or ""),
            "AvaReviewTitle",
            options.width
        )
    else
        header.add_fitted_line(content, "Loading pull request…", "AvaReviewTitle", options.width)
    end
    render_protocol_state(content, view, options.width)
    for _, branch_line in ipairs(header.build_branch_detail_lines(pr, local_context, options.checkout_branch)) do
        header.add_fitted_line(content, branch_line, "AvaReviewMuted", options.width)
    end
    progress.add_progress_bar_line(content, view)
    content.add_line(header.build_counts_text(view), "AvaReviewMuted")
    if is_unlinked_local then
        local hint = local_context.scopeKind and local_context.scopeKind ~= "baseRef" and "local only"
            or "local only · :AvaReview sync to link PR"
        content.add_line(hint, "AvaReviewMuted")
    else
        content.add_line(header.sync_text(view.sync, now))
    end
    local comment_mode_line = progress.add_comment_mode_pill_line(
        content,
        options.comment_mode,
        options.comment_mode_key,
        is_unlinked_local
    )
    local filter_line = progress.add_filter_pill_line(content, options.hide_viewed)
    return is_unlinked_local, comment_mode_line, filter_line
end

local function add_navigation_entries(content, view, is_unlinked_local)
    content.add_line("")
    content.add_line("  📄 Diff summary", "AvaReviewTitle")
    local summary_line = #content.lines
    content.rows[summary_line] = { kind = "summary" }
    content.selectable_lines[#content.selectable_lines + 1] = summary_line
    local conversation_count = view.conversationCount or 0
    local conversation_suffix = conversation_count > 0 and (" [%d]"):format(conversation_count) or ""
    local conversation_title = is_unlinked_local and "  💬 Local Notes" or "  💬 Conversation"
    content.add_line(conversation_title .. conversation_suffix, "AvaReviewTitle")
    local conversation_line = #content.lines
    content.rows[conversation_line] = { kind = "conversation" }
    content.selectable_lines[#content.selectable_lines + 1] = conversation_line
    return summary_line, conversation_line
end

local function add_guide_entry(content, companion)
    if type(companion) ~= "table" or not companion.hasAny then
        return
    end
    local progress = companion.guide and companion.guide.progress
    local artifact = companion.artifacts and companion.artifacts.guideJson
    local suffix = ""
    if progress then
        suffix = (" [%d/%d]"):format(progress.viewed, progress.total)
    elseif artifact and artifact.status ~= "ready" and artifact.status ~= "missing" then
        suffix = " !"
    end
    local title = "  🧭 Diff guide"
    content.add_line(title .. suffix, "AvaReviewTitle")
    local line = #content.lines
    if suffix ~= "" then
        content.highlights[#content.highlights].col_end = #title
        content.highlights[#content.highlights + 1] = {
            line = line - 1, col_start = #title, col_end = #title + #suffix, group = "AvaReviewMuted",
        }
    end
    content.rows[line] = { kind = "guide" }
    content.selectable_lines[#content.selectable_lines + 1] = line
    return line
end

--- The panel's contents for `view` at time `now` (Unix seconds): its lines,
--- their highlights, row metadata, selectable lines, and which file each line
--- shows, for the panel window to draw and navigate. `options.hide_viewed`
--- omits `VIEWED` files and directories whose files are all `VIEWED`.
--- @return table { lines: string[], highlights: table[], paths: table<integer, string>, rows: table<integer, table>, selectable_lines: integer[], comment_mode_line: integer, filter_line: integer, summary_line: integer, conversation_line: integer }
--- `line` is 0-based and columns are byte offsets; `paths` and `rows` are keyed by 1-based line number.
function M.build(view, now, options)
    local has_options = type(options) == "table"
    local collapsed_directories = has_options and type(options.collapsed_dirs) == "table" and options.collapsed_dirs
        or {}
    local comment_mode_key = "gm"
    if has_options and options.comment_mode_key ~= nil then
        comment_mode_key = options.comment_mode_key
    end
    local header_options = {
        width = has_options and tonumber(options.width) or nil,
        checkout_branch = has_options and options.checkout_branch or nil,
        hide_viewed = has_options and options.hide_viewed == true,
        comment_mode = has_options and options.comment_mode or nil,
        comment_mode_key = comment_mode_key,
    }
    local content = create_panel_content()
    local is_unlinked_local, comment_mode_line, filter_line =
        render_panel_header(content, view, now, header_options)
    local summary_line, conversation_line = add_navigation_entries(content, view, is_unlinked_local)
    local guide_line = add_guide_entry(content, view.companion)
    tree.render_tree_rows(content, view, collapsed_directories, is_unlinked_local, header_options.hide_viewed)
    if header_options.hide_viewed and tree.are_all_files_viewed(view.files) then
        content.add_line("  all files viewed", "AvaReviewMuted")
    end
    return {
        lines = content.lines,
        highlights = content.highlights,
        paths = content.paths,
        rows = content.rows,
        selectable_lines = content.selectable_lines,
        comment_mode_line = comment_mode_line,
        filter_line = filter_line,
        summary_line = summary_line,
        conversation_line = conversation_line,
        guide_line = guide_line,
    }
end

return M

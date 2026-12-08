-- Pure file-row formatting and highlight computation for the PR sidebar panel.
local header = require("ava-review.render.panel.header")

local M = {}

local VIEWED_MARK = { VIEWED = "✓", DISMISSED = "●", UNVIEWED = " " }

--- Returns the indicator for a canonical viewed state.
function M.build_viewed_mark(viewed)
    return VIEWED_MARK[viewed] or " "
end

local function split_directory_and_name(path)
    if type(path) ~= "string" then
        return nil, nil
    end
    local directory, name = path:match("^(.*)/([^/]+)$")
    if directory then
        return directory, name
    end
    return "", path
end

local function create_renamed_label(file, shown_name)
    local previous_path = type(file.previousPath) == "string" and file.previousPath ~= "" and header.one_line(file.previousPath) or nil
    if not previous_path then
        return { prefix_icon = "↪", name_text = shown_name }
    end
    local previous_directory, previous_name = split_directory_and_name(previous_path)
    local current_directory = split_directory_and_name(file.path)
    if previous_directory == current_directory and previous_name then
        local clean_previous_name = header.one_line(previous_name)
        return {
            name_text = clean_previous_name .. " → " .. shown_name,
            previous_name_bytes = #clean_previous_name,
            arrow_bytes = #"→",
        }
    end
    return {
        prefix_icon = "↪",
        name_text = shown_name,
        hint_text = "← " .. previous_path,
        hint_arrow_bytes = #"←",
    }
end

local function create_file_stats_info(file)
    if file.status == "deleted" then
        return { kind = "deleted", text = "✕ deleted" }
    end
    local additions = tonumber(file.additions) or 0
    local deletions = tonumber(file.deletions) or 0
    if file.status == "renamed" and additions == 0 and deletions == 0 then
        if type(file.previousPath) == "string" and file.previousPath ~= "" then
            return { kind = "none", text = "" }
        end
        return { kind = "moved", text = "moved" }
    end
    local plus = ("+%d"):format(additions)
    return { kind = "counts", plus = plus, text = ("%s -%d"):format(plus, deletions) }
end

local function append_file_status_highlights(content, line, stats_start, stats_info)
    if stats_info.kind == "deleted" then
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = stats_start, col_end = stats_start + #stats_info.text, group = "AvaReviewRemoved" }
    elseif stats_info.kind == "counts" then
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = stats_start, col_end = stats_start + #stats_info.plus, group = "AvaReviewAdded" }
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = stats_start + #stats_info.plus + 1, col_end = stats_start + #stats_info.text, group = "AvaReviewRemoved" }
    elseif stats_info.kind == "moved" then
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = stats_start, col_end = stats_start + #stats_info.text, group = "AvaReviewHunk" }
    end
end

local function append_renamed_highlights(content, line, cursor, parts)
    local renamed_label = parts.renamed_label
    if parts.move_prefix ~= "" then
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = cursor, col_end = cursor + #renamed_label.prefix_icon, group = "AvaReviewHunk" }
        cursor = cursor + #parts.move_prefix
    end
    if renamed_label and renamed_label.previous_name_bytes then
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = cursor, col_end = cursor + renamed_label.previous_name_bytes, group = "AvaReviewMuted" }
        local arrow_start = cursor + renamed_label.previous_name_bytes + 1
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = arrow_start, col_end = arrow_start + renamed_label.arrow_bytes, group = "AvaReviewHunk" }
    end
    cursor = cursor + #parts.display_name
    if parts.hint_suffix ~= "" then
        local hint_start = cursor + 2
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = hint_start, col_end = hint_start + renamed_label.hint_arrow_bytes, group = "AvaReviewHunk" }
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = hint_start + renamed_label.hint_arrow_bytes + 1, col_end = cursor + #parts.hint_suffix, group = "AvaReviewMuted" }
        cursor = cursor + #parts.hint_suffix
    end
    return cursor
end

local function append_file_line_highlights(content, line, parts)
    local mark_group = (parts.viewed == "VIEWED" and "AvaReviewViewed") or (parts.viewed == "DISMISSED" and "AvaReviewDismissed") or nil
    if mark_group then
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = #parts.indent, col_end = #parts.indent + #parts.mark, group = mark_group }
    end
    local cursor = #parts.indent + #parts.mark + 1
    if parts.modified_icon then
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = cursor, col_end = cursor + #parts.modified_icon, group = "AvaReviewModified" }
        cursor = cursor + #parts.modified_prefix
    end
    cursor = append_renamed_highlights(content, line, cursor, parts)
    if parts.stats_suffix ~= "" then
        append_file_status_highlights(content, line, cursor + 2, parts.stats_info)
        cursor = cursor + #parts.stats_suffix
    end
    if parts.local_badge then
        local local_start = cursor + #parts.threads_suffix + 1
        content.highlights[#content.highlights + 1] =
            { line = line, col_start = local_start, col_end = local_start + #parts.local_badge, group = "AvaReviewThreadLocal" }
    end
end

--- Appends one file row and its highlights onto `content`.
function M.add_file_line(content, file, name, indent, depth, parent_directory, is_unlinked_local)
    local mark = M.build_viewed_mark(file.viewed)
    local modified_icon = file.isModified == true and "✎" or nil
    local modified_prefix = modified_icon and (modified_icon .. " ") or ""
    local shown_name = header.one_line(name)
    local renamed_label = file.status == "renamed" and create_renamed_label(file, shown_name) or nil
    local move_prefix = (renamed_label and renamed_label.prefix_icon) and (renamed_label.prefix_icon .. " ") or ""
    local display_name = renamed_label and renamed_label.name_text or shown_name
    local hint_suffix = (renamed_label and renamed_label.hint_text) and ("  " .. renamed_label.hint_text) or ""
    local stats_info = create_file_stats_info(file)
    local stats_suffix = stats_info.text ~= "" and ("  " .. stats_info.text) or ""
    local threads_badge = header.build_threads_badge_from_file(file)
    local threads_suffix = threads_badge and (" " .. threads_badge) or ""
    local local_badge = (not is_unlinked_local and file.isLocalOnly == true) and "[local]" or nil
    local local_suffix = local_badge and (" " .. local_badge) or ""
    content.add_line(("%s%s %s%s%s%s%s%s%s"):format(indent, mark, modified_prefix, move_prefix, display_name, hint_suffix, stats_suffix, threads_suffix, local_suffix))
    local line_1based = #content.lines
    content.paths[line_1based] = file.path
    content.rows[line_1based] = { kind = "file", path = file.path, depth = depth, parent_dir = parent_directory }
    content.selectable_lines[#content.selectable_lines + 1] = line_1based
    append_file_line_highlights(content, line_1based - 1, {
        indent = indent,
        mark = mark,
        viewed = file.viewed,
        modified_icon = modified_icon,
        modified_prefix = modified_prefix,
        renamed_label = renamed_label,
        move_prefix = move_prefix,
        display_name = display_name,
        hint_suffix = hint_suffix,
        stats_info = stats_info,
        stats_suffix = stats_suffix,
        threads_suffix = threads_suffix,
        local_badge = local_badge,
    })
end

return M

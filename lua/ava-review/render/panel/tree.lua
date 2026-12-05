-- Pure tree building, directory filtering, viewed-state helpers, and tree row
-- rendering for the PR sidebar panel.
local file_row = require("ava-review.render.panel.file_row")
local header = require("ava-review.render.panel.header")

local M = {}

local DIRECTORY_CHECK = "✓"

--- Tree rows for `files` when a view carries no tree: every file at the top
--- level, under its full path.
function M.create_flat_tree_from_files(files)
    local rows = {}
    for index, file in ipairs(files) do
        rows[index] = { depth = 0, name = file.path, file = index - 1 }
    end
    return rows
end

--- Collects all descendant changed file paths under `directory_path` together with
--- the target viewed flag (`true` if any descendant is not `VIEWED`, `false` if
--- all descendants are already `VIEWED`), or `nil` when zero files match.
function M.collect_directory_toggle_from_files(files, directory_path)
    if type(directory_path) ~= "string" then
        return nil
    end
    local normalized = directory_path:gsub("/+$", "")
    if normalized == "" then
        return nil
    end
    local prefix = normalized .. "/"
    local paths = {}
    local has_unviewed = false
    for _, file in ipairs(files or {}) do
        if type(file) == "table" and type(file.path) == "string" and vim.startswith(file.path, prefix) then
            paths[#paths + 1] = file.path
            if file.viewed ~= "VIEWED" then
                has_unviewed = true
            end
        end
    end
    if #paths == 0 then
        return nil
    end
    return { paths = paths, viewed = has_unviewed }
end

local function list_ordered_files_from_view(view)
    local files = type(view) == "table" and view.files or {}
    local tree = type(view) == "table" and view.tree or nil
    if type(tree) ~= "table" or #tree == 0 then
        return files
    end
    local ordered = {}
    for _, row in ipairs(tree) do
        local file = row.file ~= nil and files[row.file + 1] or nil
        if file then
            ordered[#ordered + 1] = file
        end
    end
    return #ordered > 0 and ordered or files
end

--- Finds the next unviewed file path after `current_path` in tree display
--- order, wrapping around to earlier files when none follow, or `nil` when
--- every file is `VIEWED`.
function M.find_next_unviewed_path(view, current_path)
    local ordered = list_ordered_files_from_view(view)
    local total = #ordered
    if total == 0 then
        return nil
    end
    local start_index = 0
    for index, file in ipairs(ordered) do
        if file.path == current_path then
            start_index = index
            break
        end
    end
    for offset = 1, total do
        local candidate = ordered[((start_index + offset - 1) % total) + 1]
        if candidate.path ~= current_path and candidate.viewed ~= "VIEWED" then
            return candidate.path
        end
    end
    return nil
end

--- A changed file still needs review unless it is marked `VIEWED`.
--- `DISMISSED` stays visible: the diff moved after the last review.
local function is_file_unviewed(file)
    return type(file) == "table" and file.viewed ~= "VIEWED"
end

--- Returns true when `files` is non-empty and every entry is marked `VIEWED`.
function M.are_all_files_viewed(files)
    if type(files) ~= "table" or #files == 0 then
        return false
    end
    for _, file in ipairs(files) do
        if is_file_unviewed(file) then
            return false
        end
    end
    return true
end

local function has_unviewed_descendant_file(tree, directory_index, directory_depth, files)
    for index = directory_index + 1, #tree do
        local descendant = tree[index]
        if descendant.depth <= directory_depth then
            break
        end
        local file = descendant.file ~= nil and files[descendant.file + 1] or nil
        if is_file_unviewed(file) then
            return true
        end
    end
    return false
end

local function is_row_hidden_as_viewed(row, index, tree, files)
    if row.file ~= nil then
        return not is_file_unviewed(files[row.file + 1])
    end
    return not has_unviewed_descendant_file(tree, index, row.depth, files)
end

local function count_descendant_viewed_files(tree, directory_index, directory_depth, files)
    local viewed_count = 0
    local total_count = 0
    for index = directory_index + 1, #tree do
        local descendant = tree[index]
        if descendant.depth <= directory_depth then
            break
        end
        local file = descendant.file ~= nil and files[descendant.file + 1] or nil
        if file then
            total_count = total_count + 1
            if file.viewed == "VIEWED" then
                viewed_count = viewed_count + 1
            end
        end
    end
    return viewed_count, total_count
end

local function build_directory_label(name, is_collapsed, viewed_count, total_count)
    local indicator = is_collapsed and "▸ " or "▾ "
    local is_complete = total_count > 0 and viewed_count == total_count
    local mark = is_complete and (DIRECTORY_CHECK .. " ") or ""
    local suffix = ""
    if is_collapsed and not is_complete then
        suffix = (" (%d/%d)"):format(viewed_count, total_count)
    end
    return indicator .. mark .. name .. "/" .. suffix, is_complete, #indicator
end

local function add_muted_span(content, line, col_start, col_end)
    if col_end > col_start then
        content.highlights[#content.highlights + 1] = {
            line = line,
            col_start = col_start,
            col_end = col_end,
            group = "AvaReviewMuted",
        }
    end
end

local function add_directory_highlights(content, line, indent_bytes, text_bytes, is_complete, indicator_bytes)
    if not is_complete then
        add_muted_span(content, line, 0, text_bytes)
        return
    end
    local mark_start = indent_bytes + indicator_bytes
    local mark_end = mark_start + #DIRECTORY_CHECK
    add_muted_span(content, line, 0, mark_start)
    content.highlights[#content.highlights + 1] = {
        line = line,
        col_start = mark_start,
        col_end = mark_end,
        group = "AvaReviewViewed",
    }
    add_muted_span(content, line, mark_end, text_bytes)
end

local function add_directory_line(
    content,
    row,
    directory_path,
    parent_directory,
    is_collapsed,
    viewed_count,
    total_count
)
    local indent = ("  "):rep(row.depth)
    local label, is_complete, indicator_bytes =
        build_directory_label(header.one_line(row.name), is_collapsed, viewed_count, total_count)
    local text = indent .. label
    content.add_line(text)
    local line_1based = #content.lines
    add_directory_highlights(content, line_1based - 1, #indent, #text, is_complete, indicator_bytes)
    content.rows[line_1based] = {
        kind = "dir",
        path = directory_path,
        depth = row.depth,
        parent_dir = parent_directory,
        is_collapsed = is_collapsed,
    }
    content.selectable_lines[#content.selectable_lines + 1] = line_1based
end

local function is_directory_collapsed(collapsed_directories, parent_directory, segment, directory_path)
    if collapsed_directories[directory_path] == true then
        return true
    end
    if segment:find("/", 1, true) == nil then
        return false
    end
    local current_path = parent_directory
    for part in segment:gmatch("[^/]+") do
        current_path = current_path and (current_path .. "/" .. part) or part
        if collapsed_directories[current_path] == true then
            return true
        end
    end
    return false
end

--- Appends all visible directory and file rows from `view` onto `content`.
function M.render_tree_rows(content, view, collapsed_directories, is_unlinked_local, should_hide_viewed)
    local files = view.files or {}
    local tree = view.tree or M.create_flat_tree_from_files(files)
    local directory_stack = {}
    local skip_depth = nil
    for index, row in ipairs(tree) do
        if skip_depth ~= nil then
            if row.depth > skip_depth then
                goto continue
            end
            skip_depth = nil
        end
        while #directory_stack > 0 and directory_stack[#directory_stack].depth >= row.depth do
            directory_stack[#directory_stack] = nil
        end
        if should_hide_viewed and is_row_hidden_as_viewed(row, index, tree, files) then
            if row.file == nil then
                skip_depth = row.depth
            end
            goto continue
        end
        local parent_directory = #directory_stack > 0 and directory_stack[#directory_stack].path or nil
        local file = row.file and files[row.file + 1]
        if file then
            file_row.add_file_line(content, file, row.name, ("  "):rep(row.depth), row.depth, parent_directory, is_unlinked_local)
        else
            local segment = tostring(row.name):gsub("/+$", "")
            local directory_path = parent_directory and (parent_directory .. "/" .. segment) or segment
            local is_collapsed = is_directory_collapsed(collapsed_directories, parent_directory, segment, directory_path)
            local viewed_count, total_count = count_descendant_viewed_files(tree, index, row.depth, files)
            add_directory_line(content, row, directory_path, parent_directory, is_collapsed, viewed_count, total_count)
            if is_collapsed then
                skip_depth = row.depth
            else
                directory_stack[#directory_stack + 1] = { depth = row.depth, path = directory_path }
            end
        end
        ::continue::
    end
end

return M

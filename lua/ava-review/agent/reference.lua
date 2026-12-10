-- Pure visual/range Markdown code-reference formatting and editor selection
-- capture for inserting `file:line` links into the coding-agent prompt.
local M = {}

local function normalize_line_span(first_line, last_line)
    local start_line = first_line
    local finish_line = last_line or first_line
    if finish_line < start_line then
        return finish_line, start_line
    end
    return start_line, finish_line
end

local function escape_markdown_label(label)
    return (label:gsub("([%[%]])", "\\%1"))
end

local function escape_markdown_target(target)
    return (target:gsub("([ \t%(%)])", function(character)
        return string.format("%%%02X", string.byte(character))
    end))
end

local function build_absolute_path_from_worktree(worktree, path)
    if type(path) ~= "string" or path == "" then
        return nil
    end
    if path:sub(1, 1) == "/" or type(worktree) ~= "string" or worktree == "" then
        return vim.fs.normalize(path)
    end
    return vim.fs.normalize(vim.fs.joinpath(worktree, path))
end

local function read_stream_target(targets, line)
    local target = targets[line]
    if type(target) ~= "table" or type(target.path) ~= "string" or target.path == "" then
        return nil
    end
    if type(target.line) ~= "number" then
        return nil
    end
    return target
end

local function push_stream_group(groups, current_group, target)
    if current_group and current_group.path == target.path then
        current_group.first = math.min(current_group.first, target.line)
        current_group.last = math.max(current_group.last, target.line)
        return current_group
    end
    if current_group then
        groups[#groups + 1] = current_group
    end
    return { path = target.path, first = target.line, last = target.line }
end

local function is_real_file_selection(selection)
    return selection.buftype == ""
        and type(selection.bufname) == "string"
        and selection.bufname ~= ""
        and not vim.startswith(selection.bufname, "ava-review://")
end

local function is_stream_buffer_selection(target, selection)
    local buffers = type(target) == "table" and target.stream and target.stream.buffers or nil
    return buffers ~= nil and (selection.buf == buffers.main or selection.buf == buffers.left)
end

local function create_selection_from_buffer(buffer_id, first_line, last_line)
    if type(first_line) ~= "number" or type(last_line) ~= "number" then
        return nil
    end
    local start_line, finish_line = normalize_line_span(first_line, last_line)
    return {
        buf = buffer_id,
        line1 = start_line,
        line2 = finish_line,
        bufname = vim.api.nvim_buf_get_name(buffer_id),
        buftype = vim.bo[buffer_id].buftype,
        base_path = vim.b[buffer_id].ava_review_base_path,
    }
end

--- Builds a Markdown link `[basename:L1](/abs/path:L1)` or `[basename:L1-L2]`
--- with reversed line bounds sorted and special characters escaped, for
--- pasting code-range citations into the coding-agent prompt.
function M.build_reference_link(absolute_path, first_line, last_line)
    if type(absolute_path) ~= "string" or absolute_path == "" or type(first_line) ~= "number" then
        return nil
    end
    local start_line, finish_line = normalize_line_span(first_line, last_line)
    local line_suffix = start_line == finish_line
        and tostring(start_line)
        or string.format("%d-%d", start_line, finish_line)
    local label = vim.fs.basename(absolute_path) .. ":" .. line_suffix
    local target = absolute_path .. ":" .. line_suffix
    return string.format("[%s](%s)", escape_markdown_label(label), escape_markdown_target(target))
end

--- Formats `reference` for PTY insertion, prepending one space when appending
--- to an already-live agent prompt.
function M.build_insertion_text(reference, should_append)
    if should_append then
        return " " .. reference
    end
    return reference
end

--- Builds space-joined Markdown links for every file touched across diff stream
--- rows `line1`..`line2` in `targets`, resolved against `worktree`.
function M.build_stream_references(worktree, targets, line1, line2)
    if type(targets) ~= "table" or type(line1) ~= "number" or type(line2) ~= "number" then
        return nil
    end
    local start_line, finish_line = normalize_line_span(line1, line2)
    local groups = {}
    local current_group = nil
    for line = start_line, finish_line do
        local row_target = read_stream_target(targets, line)
        if row_target then
            current_group = push_stream_group(groups, current_group, row_target)
        end
    end
    if current_group then
        groups[#groups + 1] = current_group
    end
    if #groups == 0 then
        return nil
    end
    local links = {}
    for _, group in ipairs(groups) do
        local path = build_absolute_path_from_worktree(worktree, group.path)
        links[#links + 1] = M.build_reference_link(path, group.first, group.last)
    end
    return table.concat(links, " ")
end

--- Resolves `selection` (from a real file, split base diff buffer, or diff
--- stream buffer) into its Markdown code-reference text, or `nil` when none.
function M.build_from_selection(target, selection)
    if type(selection) ~= "table" or type(selection.line1) ~= "number" then
        return nil
    end
    if is_real_file_selection(selection) then
        local path = vim.fs.normalize(vim.fn.fnamemodify(selection.bufname, ":p"))
        return M.build_reference_link(path, selection.line1, selection.line2)
    end
    if type(selection.base_path) == "string" and selection.base_path ~= "" then
        local worktree = type(target) == "table" and target.worktree or nil
        local path = build_absolute_path_from_worktree(worktree, selection.base_path)
        return M.build_reference_link(path, selection.line1, selection.line2)
    end
    if is_stream_buffer_selection(target, selection) then
        local layout = target.stream.layout
        local targets = layout and layout.targets or nil
        return M.build_stream_references(target.worktree, targets, selection.line1, selection.line2)
    end
    return nil
end

--- Captures the active Visual-mode line range and buffer metadata, exits Visual
--- mode back to Normal mode, and returns the selection table (or `nil` outside
--- Visual mode).
function M.capture_visual_selection()
    local mode = vim.fn.mode(1):sub(1, 1)
    if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
        return nil
    end
    local buffer_id = vim.api.nvim_get_current_buf()
    local selection = create_selection_from_buffer(buffer_id, vim.fn.line("v"), vim.fn.line("."))
    local escape = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.api.nvim_feedkeys(escape, "nx", false)
    return selection
end

--- Captures an explicit 1-based line range (`line1`..`line2`) for the current
--- buffer, used by ranged Ex invocations such as `:'<,'>AvaReview agent`.
function M.capture_range_selection(line1, line2)
    local buffer_id = vim.api.nvim_get_current_buf()
    return create_selection_from_buffer(buffer_id, line1, line2 or line1)
end

return M

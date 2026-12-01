-- Pure layout builder and buffer painter for the unified Diff summary and PR
-- conversation buffer. Comments are cards: Markdown lines, extmark chrome,
-- and a per-line card map that the conversation gutter draws.
local comment_text = require("jpr.render.comment_text")
local gutter = require("jpr.views.conversation.gutter")
local render = require("jpr.render.threads")

local M = {}

local namespace = vim.api.nvim_create_namespace("jpr-conversation")

local function filter_pr_threads(threads)
    return vim.tbl_filter(function(thread)
        return thread.anchor ~= nil and thread.anchor.kind == "pr"
    end, threads or {})
end

local function count_messages(threads)
    local num_messages = 0
    for _, thread in ipairs(threads) do
        num_messages = num_messages + #(thread.messages or {})
    end
    return num_messages
end

local function has_local_thread(threads)
    for _, thread in ipairs(threads or {}) do
        if render.is_local_thread(thread) then
            return true
        end
    end
    return false
end

local function append_thread(layout, thread, widths)
    local local_tags = render.create_local_tags_from_thread(thread)
    for index, message in ipairs(thread.messages or {}) do
        render.append_card_message(layout, thread, message, {
            is_reply = index > 1,
            local_tags = index == 1 and local_tags or nil,
            rule_width = widths.rule_width,
            text_width = widths.text_width,
        })
    end
    layout.add("")
end

local function build_diffstat_line_from_view(view)
    local files = (type(view) == "table" and type(view.files) == "table") and view.files or {}
    local total_additions = 0
    local total_deletions = 0
    for _, file in ipairs(files) do
        total_additions = total_additions + (tonumber(file.additions) or 0)
        total_deletions = total_deletions + (tonumber(file.deletions) or 0)
    end
    local file_word = #files == 1 and "file" or "files"
    local viewed_count = (type(view) == "table" and tonumber(view.viewedCount)) or 0
    return ("%d %s changed · +%d -%d · %d/%d viewed"):format(
        #files,
        file_word,
        total_additions,
        total_deletions,
        viewed_count,
        #files
    )
end

local function build_pr_metadata_line_from_pr(pr)
    local parts = {}
    if type(pr.author) == "string" and pr.author ~= "" then
        parts[#parts + 1] = "@" .. pr.author
    end
    local has_head = type(pr.headRef) == "string" and pr.headRef ~= ""
    local has_base = type(pr.baseRef) == "string" and pr.baseRef ~= ""
    if has_head and has_base then
        parts[#parts + 1] = ("%s -> %s"):format(pr.headRef, pr.baseRef)
    elseif has_head then
        parts[#parts + 1] = pr.headRef
    elseif has_base then
        parts[#parts + 1] = pr.baseRef
    end
    return #parts > 0 and table.concat(parts, " · ") or nil
end

local function append_pr_body_lines(layout, body)
    local normalized = tostring(body or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    if vim.trim(normalized) == "" then
        layout.add("  (no PR description)", "JprMuted")
        return
    end
    local body_lines = comment_text.close_unterminated_blocks(vim.split(normalized, "\n", { plain = true }))
    for _, body_line in ipairs(body_lines) do
        layout.add(body_line)
    end
end

local function append_diff_summary(layout, session, is_local)
    local view = type(session.view) == "table" and session.view or {}
    local pr = type(view.pr) == "table" and view.pr or nil
    local local_context = type(view.localContext) == "table" and view.localContext or nil
    if is_local then
        local branch = tostring((local_context and local_context.branch) or session.branch or "worktree")
        local base_ref = tostring((local_context and local_context.baseRef) or session.base_ref or "")
        local local_title = base_ref ~= "" and ("LOCAL %s vs %s"):format(branch, base_ref) or ("LOCAL %s"):format(branch)
        layout.add(local_title, "JprTitle")
        layout.add(build_diffstat_line_from_view(view), "JprMuted")
        layout.add("")
        layout.add("  (local worktree review; run :Jpr sync once a PR is open to load its description)", "JprMuted")
    else
        local pr_number = (pr and pr.number) or session.number or 0
        local pr_title = (pr and type(pr.title) == "string" and pr.title ~= "") and pr.title or "Diff summary"
        layout.add(("#%d %s"):format(pr_number, pr_title), "JprTitle")
        local metadata_line = pr and build_pr_metadata_line_from_pr(pr) or nil
        if metadata_line then
            layout.add(metadata_line, "JprMuted")
        end
        layout.add(build_diffstat_line_from_view(view), "JprMuted")
        layout.add("")
        append_pr_body_lines(layout, pr and pr.body or "")
    end
    layout.add("")
    layout.add("────────────────────────────────────────", "JprMuted")
    layout.add("")
end

--- Builds the lines, highlights, card chrome, and message ranges for
--- `session`'s PR conversation. `widths.rule_width` is how many cells each
--- card's rules run before the window clips them, and `widths.text_width`
--- (the window width minus the gutter, nil when hidden) is what reply text is
--- reflowed to; the layout records it as `text_width`.
function M.create_layout_from_threads(session, threads, widths)
    local card_widths = widths or {}
    local pr_threads = filter_pr_threads(threads)
    local layout = render.create_message_layout()
    layout.text_width = card_widths.text_width
    local is_local = session.mode == "local" and not (session.view and session.view.pr)
    append_diff_summary(layout, session, is_local)
    layout.conversation_start_line = #layout.lines + 1
    local title = is_local
            and ("Local Notes (%d comments)"):format(count_messages(pr_threads))
        or ("Conversation (%d comments)"):format(count_messages(pr_threads))
    layout.add(title, "JprTitle")
    layout.add("")
    if #pr_threads == 0 then
        local empty_hint = is_local and "  (no local notes yet; press c to add one)"
            or "  (no PR conversation comments yet; press c to post one)"
        layout.add(empty_hint, "JprMuted")
        layout.add("")
    else
        for _, thread in ipairs(pr_threads) do
            append_thread(layout, thread, card_widths)
        end
    end
    local footer
    if is_local then
        footer = "[c]omment  [r]eply  [e]dit  [d]elete  [s]end  [q]uit"
    elseif has_local_thread(pr_threads) then
        footer = "[c]omment  [r]eply  [e]dit  [d]elete  [p]romote  [s]end  [+]react  [X]retry  [q]uit"
    else
        footer = "[c]omment  [e]dit  [d]elete  [+]react  [X]retry  [q]uit"
    end
    layout.add(footer, "JprMuted")
    return layout
end

local function apply_extmarks(buf, layout)
    for _, highlight in ipairs(layout.highlights) do
        vim.api.nvim_buf_set_extmark(buf, namespace, highlight.line, highlight.col_start, {
            end_col = highlight.col_end,
            hl_group = highlight.group,
            strict = false,
        })
    end
    for _, spec in ipairs(layout.extmarks or {}) do
        vim.api.nvim_buf_set_extmark(buf, namespace, spec.line, spec.col, vim.tbl_extend("force", { strict = false }, spec.opts))
    end
end

-- Where the cursor on `line_number` sits in `layout`: inside a message (that
-- message and the offset from its first line), after a message (the nearest
-- preceding message and the offset from its last line), after the last message
-- (the distance from the buffer end, which keeps the footer on the footer), or
-- nil above every message.
local function find_cursor_anchor(layout, line_number)
    local ranges = (layout and layout.message_ranges) or {}
    local preceding = nil
    for _, entry in ipairs(ranges) do
        if line_number >= entry.first and line_number <= entry.last then
            return { kind = "message", message_id = entry.message_id, offset = line_number - entry.first }
        end
        if entry.last < line_number then
            preceding = entry
        end
    end
    if preceding == nil then
        return nil
    end
    if preceding == ranges[#ranges] then
        return { kind = "end", distance = #layout.lines - line_number }
    end
    return { kind = "after", message_id = preceding.message_id, offset = line_number - preceding.last }
end

local function clamp_line(layout, line_number)
    return math.max(1, math.min(line_number, #layout.lines))
end

local function find_anchored_line(layout, anchor, fallback_line)
    if anchor == nil then
        return clamp_line(layout, fallback_line)
    end
    if anchor.kind == "end" then
        return clamp_line(layout, #layout.lines - anchor.distance)
    end
    for _, entry in ipairs(layout.message_ranges or {}) do
        if entry.message_id == anchor.message_id then
            local line_number = anchor.kind == "message" and math.min(entry.first + anchor.offset, entry.last)
                or entry.last + anchor.offset
            return clamp_line(layout, line_number)
        end
    end
    return clamp_line(layout, fallback_line)
end

--- Paints `layout` (lines, highlights, and card extmarks) into `buf`, hands its
--- card lines to the conversation gutter, and keeps each window's cursor on the
--- message it was on in `previous_layout` (same offset, clamped). Outside every
--- message the cursor keeps its offset from the nearest preceding message's
--- last line, or its distance from the buffer end after the last message, or
--- its line number, clamped, above every message.
function M.paint_buffer(buf, layout, previous_layout)
    local saved_cursors = {}
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        local cursor = vim.api.nvim_win_get_cursor(win)
        saved_cursors[win] = { cursor = cursor, anchor = find_cursor_anchor(previous_layout, cursor[1]) }
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, layout.lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    apply_extmarks(buf, layout)
    gutter.attach(buf, layout.card_lines or {})
    for win, saved in pairs(saved_cursors) do
        local line_number = find_anchored_line(layout, saved.anchor, saved.cursor[1])
        pcall(vim.api.nvim_win_set_cursor, win, { line_number, saved.cursor[2] })
    end
end

return M

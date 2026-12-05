-- Pure plain message layouts for thread popups, plus the shared message
-- layout buffer and the message ranges both popups and conversation cards use.
local card_header = require("ava-review.render.threads.card_header")
local comment_text = require("ava-review.render.comment_text")
local one_line = require("ava-review.render.panel").one_line

local M = {}

--- Creates an empty `{ lines, highlights, message_ranges, extmarks,
--- card_lines, add }` layout buffer.
function M.create_message_layout()
    local layout = { lines = {}, highlights = {}, message_ranges = {}, extmarks = {}, card_lines = {} }
    function layout.add(text, group)
        layout.lines[#layout.lines + 1] = text
        if group then
            layout.highlights[#layout.highlights + 1] = {
                line = #layout.lines - 1,
                col_start = 0,
                col_end = #text,
                group = group,
            }
        end
    end
    return layout
end

local function build_sync_badge_from_message(message)
    local sync_tag = card_header.SYNC_TAGS[message.sync]
    return sync_tag and (" [" .. sync_tag.text .. "]") or ""
end

local function build_author_line(message)
    local badge = build_sync_badge_from_message(message)
    local edited_tag = card_header.is_edited_message(message) and " (edited)" or ""
    return ("@%s · %s%s%s"):format(one_line(message.author or ""), one_line(message.created or ""), edited_tag, badge)
end

local function append_plain_message(threads_module, layout, message)
    layout.add(build_author_line(message), "AvaReviewAuthor")
    if message.syncError then
        layout.add("  error: " .. one_line(message.syncError), "AvaReviewError")
    end
    if message.recoverableBody then
        layout.add("  [concurrent edit on GitHub won; press e to recover your offline text]", "AvaReviewThreadDraft")
    end
    local body = comment_text.render_body(message.body)
    if body == "" then
        layout.add("  ")
    else
        for body_line in (body .. "\n"):gmatch("(.-)\n") do
            layout.add("  " .. body_line)
        end
    end
    local reaction_text = threads_module.build_reactions_line(message.reactions)
    if reaction_text ~= "" then
        layout.add("  " .. reaction_text, "AvaReviewReactionActive")
    end
end

--- Records that lines `first_line` through the current last line of `layout`
--- show `message` from `thread`, for cursor-to-message lookups.
function M.add_message_range(layout, thread, message, first_line)
    layout.message_ranges[#layout.message_ranges + 1] = {
        first = first_line,
        last = #layout.lines,
        thread_id = thread.threadId or thread.id,
        message_id = message.id,
        message = message,
        thread = thread,
    }
end

--- Appends one formatted `message` from `thread` into `layout` as plain popup lines.
function M.append_formatted_message(threads_module, layout, thread, message)
    local first_line = #layout.lines + 1
    append_plain_message(threads_module, layout, message)
    M.add_message_range(layout, thread, message, first_line)
end

local function append_popup_thread_title(threads_module, layout, thread)
    local status = thread.state == "resolved" and "Resolved" or "Open"
    local outdated_tag = thread.outdated and " · Outdated" or ""
    local title_prefix = ("Thread (%s%s)"):format(status, outdated_tag)
    local local_badge = threads_module.build_local_badge_from_thread(thread)
    if local_badge == "" then
        return layout.add(title_prefix, "AvaReviewTitle")
    end
    local line = #layout.lines
    layout.add(title_prefix .. " " .. local_badge)
    layout.highlights[#layout.highlights + 1] = {
        line = line,
        col_start = 0,
        col_end = #title_prefix,
        group = "AvaReviewTitle",
    }
    layout.highlights[#layout.highlights + 1] = {
        line = line,
        col_start = #title_prefix + 1,
        col_end = #title_prefix + 1 + #local_badge,
        group = "AvaReviewThreadLocal",
    }
end

local function has_any_local_thread(threads_module, threads)
    for _, thread in ipairs(threads or {}) do
        if threads_module.is_local_thread(thread) then
            return true
        end
    end
    return false
end

--- Creates the lines, highlights, and cursor-to-message ranges for the thread popup.
function M.create_popup_layout_from_threads(threads_module, threads, options)
    local layout = M.create_message_layout()
    for index, thread in ipairs(threads or {}) do
        if index > 1 then
            layout.add(string.rep("─", 48), "AvaReviewMuted")
        end
        append_popup_thread_title(threads_module, layout, thread)
        for _, message in ipairs(thread.messages or {}) do
            M.append_formatted_message(threads_module, layout, thread, message)
            layout.add("")
        end
    end
    local should_include_footer = not options or options.include_footer ~= false
    if should_include_footer then
        local footer = has_any_local_thread(threads_module, threads)
                and "[r]eply  [e]dit  [d]elete  [R]esolve  [+]react  [X]retry  [p]romote  [s]end  [q]uit"
            or "[r]eply  [e]dit  [d]elete  [R]esolve  [+]react  [X]retry  [q]uit"
        layout.add(footer, "AvaReviewMuted")
    end
    return layout
end

--- Finds the message range containing 1-based `cursor_line`, or the nearest preceding range.
function M.find_message_at_line(popup_layout, cursor_line)
    local ranges = (popup_layout and popup_layout.message_ranges) or {}
    if #ranges == 0 then
        return nil
    end
    if not cursor_line or cursor_line < ranges[1].first then
        return ranges[1]
    end
    local matched = ranges[1]
    for _, entry in ipairs(ranges) do
        if cursor_line < entry.first then
            return matched
        end
        if cursor_line <= entry.last then
            return entry
        end
        matched = entry
    end
    return matched
end

return M

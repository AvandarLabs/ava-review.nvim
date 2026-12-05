-- Pure header line for one PR conversation comment card: the author, time,
-- edit mark, and sync and local tags as Markdown-safe text (never `[...]`,
-- which Markdown renderers conceal) plus the highlight spans over it.
local one_line = require("ava-review.render.panel").one_line

local M = {}

--- The marker that starts a reply card's header line.
M.REPLY_MARKER = "↳ "

--- The label and highlight group for each unpublished sync state, the one
--- source for card tags and popup and inline `[label]` badges.
M.SYNC_TAGS = {
    draft = { text = "draft", group = "AvaReviewThreadDraft" },
    queued = { text = "queued", group = "AvaReviewThreadDraft" },
    pending = { text = "sending", group = "AvaReviewThreadDraft" },
    failed = { text = "failed", group = "AvaReviewThreadFailed" },
}

--- Converts a GitHub login to header text on one line, showing a bot's
--- `name[bot]` as `name (bot)` because Markdown hides shortcut-link brackets.
function M.login_to_display_text(author)
    local login = one_line(author or "")
    local bot_name = login:match("^(.+)%[bot%]$")
    if bot_name then
        return bot_name .. " (bot)"
    end
    return login
end

local function append_span(header, text, group)
    local col_start = #header.text
    header.text = header.text .. text
    header.spans[#header.spans + 1] = { col_start = col_start, col_end = #header.text, group = group }
end

local function append_tag(header, tag_text, group)
    append_span(header, " · ", "AvaReviewMuted")
    append_span(header, tag_text, group)
end

--- Whether `message` was edited after it was created.
function M.is_edited_message(message)
    return message.updated ~= nil and message.updated ~= message.created
end

--- Creates `{ text, spans }` for `message`'s card header, where each span is
--- `{ col_start, col_end, group }` in 0-based bytes. `options.is_reply` adds the
--- reply marker and `options.local_tags` (a local thread's root card) appends
--- tags such as `local · unsent` and `promoted`.
function M.create_card_header_from_message(message, options)
    options = options or {}
    local header = { text = "", spans = {} }
    if options.is_reply then
        append_span(header, M.REPLY_MARKER, "AvaReviewCommentReplyRail")
    end
    append_span(header, "@" .. M.login_to_display_text(message.author), "AvaReviewAuthor")
    local edited_mark = M.is_edited_message(message) and " (edited)" or ""
    append_span(header, " · " .. one_line(message.created or "") .. edited_mark, "AvaReviewMuted")
    local sync_tag = M.SYNC_TAGS[message.sync]
    if sync_tag then
        append_tag(header, sync_tag.text, sync_tag.group)
    end
    for _, local_tag in ipairs(options.local_tags or {}) do
        append_tag(header, local_tag, "AvaReviewThreadLocal")
    end
    return header
end

return M

-- Pure comment card layout for the PR conversation buffer. Buffer lines stay
-- Markdown (a header line, blank spacer lines, and the comment body, reflowed
-- for replies) while the card chrome is described as extmark specs and
-- per-line card parts that the conversation view paints and its gutter draws.
local card_gutter = require("jpr.render.threads.card_gutter")
local card_header = require("jpr.render.threads.card_header")
local comment_text = require("jpr.render.comment_text")
local one_line = require("jpr.render.panel").one_line
local popup_layout = require("jpr.render.threads.popup_layout")

local M = {}

local CARD_PRIORITY = 10
local INLINE_PRIORITY = 0
local RECOVER_NOTE = "concurrent edit on GitHub won; press e to recover your offline text"

local function add_extmark(layout, line_number, opts)
    layout.extmarks[#layout.extmarks + 1] = { line = line_number - 1, col = 0, opts = opts }
end

local function add_inline_chunks(layout, card, line_number, part, note_chunk)
    local chunks = {}
    if card.is_reply then
        chunks[#chunks + 1] = card_gutter.create_reply_indent_chunk(part)
    end
    if note_chunk then
        chunks[#chunks + 1] = note_chunk
    end
    if #chunks > 0 then
        add_extmark(layout, line_number, { virt_text = chunks, virt_text_pos = "inline", priority = INLINE_PRIORITY })
    end
end

local function add_card_line(layout, card, text, part, note_chunk)
    layout.add(text)
    local line_number = #layout.lines
    layout.card_lines[line_number] = { part = part, is_reply = card.is_reply }
    if part ~= "bottom" then
        add_extmark(layout, line_number, { line_hl_group = card.groups.card, priority = CARD_PRIORITY })
    end
    add_inline_chunks(layout, card, line_number, part, note_chunk)
    return line_number
end

local function append_header(layout, card, message)
    local header_options = { is_reply = card.is_reply, local_tags = card.local_tags }
    local header = card_header.create_card_header_from_message(message, header_options)
    local line_number = add_card_line(layout, card, header.text, "top")
    for _, span in ipairs(header.spans) do
        layout.highlights[#layout.highlights + 1] = {
            line = line_number - 1,
            col_start = span.col_start,
            col_end = span.col_end,
            group = span.group,
        }
    end
    add_extmark(layout, line_number, { virt_text = { { card.rule, card.groups.gutter } }, virt_text_pos = "eol" })
end

local function append_notes(layout, card, message)
    if message.syncError then
        add_card_line(layout, card, "", "inner", { "error: " .. one_line(message.syncError), "JprError" })
    end
    if message.recoverableBody then
        add_card_line(layout, card, "", "inner", { RECOVER_NOTE, "JprThreadDraft" })
    end
end

local function create_body_lines_from_message(card, message)
    local body = comment_text.render_body(message.body)
    if body == "" then
        return {}
    end
    local body_lines = comment_text.close_unterminated_blocks(vim.split(body, "\n", { plain = true }))
    if not card.is_reply then
        return body_lines
    end
    -- A reply's inline padding never shifts virtual lines, so each table's top
    -- border must overwrite a real blank line to sit inside the reply.
    local separated_lines = comment_text.separate_tables(body_lines)
    if card.text_width then
        return comment_text.reflow_markdown_lines(separated_lines, card.text_width - card_gutter.REPLY_INDENT)
    end
    return separated_lines
end

local function append_body(layout, card, message)
    local body_lines = create_body_lines_from_message(card, message)
    if #body_lines == 0 then
        return
    end
    add_card_line(layout, card, "", "inner")
    for _, body_line in ipairs(body_lines) do
        add_card_line(layout, card, body_line, "inner")
    end
end

local function append_closing_lines(threads_mod, layout, card, message)
    add_card_line(layout, card, "", "inner")
    local reaction_text = threads_mod.build_reactions_line(message.reactions)
    if reaction_text ~= "" then
        add_card_line(layout, card, "", "inner", { reaction_text, "JprReactionActive" })
    end
    local bottom_line = add_card_line(layout, card, "", "bottom")
    add_extmark(layout, bottom_line, { virt_text = { { card.rule, card.groups.rail } }, virt_text_pos = "overlay" })
end

--- Appends `message` from `thread` to `layout` as one comment card and records
--- its message range from the header line through the bottom edge.
--- `opts.is_reply` makes it a reply card (indented, body reflowed to
--- `opts.text_width` minus the reply indent), `opts.local_tags` adds header
--- tags, and `opts.rule_width` is how many cells the top and bottom rules run
--- before the window clips them.
function M.append_card(threads_mod, layout, thread, message, opts)
    local options = opts or {}
    local is_reply = options.is_reply == true
    local card = {
        is_reply = is_reply,
        local_tags = options.local_tags,
        text_width = tonumber(options.text_width),
        groups = card_gutter.pick_card_groups(is_reply),
        rule = string.rep("─", math.max(1, math.floor(tonumber(options.rule_width) or 80))),
    }
    local first_line = #layout.lines + 1
    append_header(layout, card, message)
    append_notes(layout, card, message)
    append_body(layout, card, message)
    append_closing_lines(threads_mod, layout, card, message)
    popup_layout.add_message_range(layout, thread, message, first_line)
end

return M

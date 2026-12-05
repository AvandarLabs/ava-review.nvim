-- Pure HTML-to-text rendering of GitHub comment bodies: entities are decoded,
-- anchors become Markdown links, images become italic bracket labels, and
-- the HTML shapes seen on review comments are flattened. Fenced and inline
-- code is protected so it is never rewritten.

local link_definitions = require("ava-review.render.comment_text.link_definitions")

local M = {}

local NAMED_ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " " }
local VOID_TAGS = { img = true, source = true, br = true, hr = true }
local BLOCK_TAGS = {
    p = true,
    div = true,
    tr = true,
    li = true,
    summary = true,
    h1 = true,
    h2 = true,
    h3 = true,
    h4 = true,
    h5 = true,
    h6 = true,
    blockquote = true,
    figcaption = true,
    section = true,
    article = true,
    header = true,
    footer = true,
    table = true,
    thead = true,
    tbody = true,
    ul = true,
    ol = true,
    details = true,
    figure = true,
    center = true,
}

local function code_point_to_character(code, fallback)
    if not code or code < 0 or code > 0x10FFFF then
        return fallback
    end
    local is_valid, character = pcall(utf8.char, code)
    return is_valid and character or fallback
end

--- Decodes the named and numeric entities GitHub leaves in comment text.
function M.decode_entities(text)
    local decoded = tostring(text or ""):gsub("&#x(%x+);", function(hex)
        return code_point_to_character(tonumber(hex, 16), "&#x" .. hex .. ";")
    end)
    decoded = decoded:gsub("&#(%d+);", function(digits)
        return code_point_to_character(tonumber(digits), "&#" .. digits .. ";")
    end)
    return (decoded:gsub("&(%a+);", function(name)
        return NAMED_ENTITIES[name] or ("&" .. name .. ";")
    end))
end

local function read_attribute_value(source, index)
    local quote = source:sub(index, index)
    if quote == '"' or quote == "'" then
        local close_at = source:find(quote, index + 1, true)
        if not close_at then
            return source:sub(index + 1), #source + 1
        end
        return source:sub(index + 1, close_at - 1), close_at + 1
    end
    local value = source:match("^[^%s/]+", index) or ""
    return value, index + #value
end

local function attribute_value(attributes, wanted)
    local index = 1
    local source = attributes or ""
    while index <= #source do
        local start_name, end_name, name = source:find("([%a_:][%w%-%.:]*)", index)
        if not start_name then
            return nil
        end
        index = end_name + 1
        local separator = source:match("^%s*=%s*", index)
        if not separator then
            if name:lower() == wanted then
                return ""
            end
        else
            index = index + #separator
            local value, next_index = read_attribute_value(source, index)
            if name:lower() == wanted then
                return M.decode_entities(value)
            end
            index = next_index
        end
    end
    return nil
end

local function clean_label(text)
    return (tostring(text or ""):gsub("[%[%]\r\n]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function filename_from_url(url)
    local path = tostring(url or ""):gsub("%?.*", ""):gsub("#.*", "")
    local name = path:match("([^/]+)$") or ""
    if name == "" or name == "." then
        return ""
    end
    return name
end

local function build_image_placeholder(alt_text, image_url)
    if alt_text and alt_text ~= "" then
        return "*[" .. clean_label(alt_text) .. "]*"
    end
    local filename = filename_from_url(image_url or "")
    if filename == "" then
        return "*[image]*"
    end
    return "*[image: " .. filename .. "]*"
end

local function image_placeholder(attributes)
    return build_image_placeholder(attribute_value(attributes, "alt"), attribute_value(attributes, "src"))
end

local function render_anchor(attributes, inner)
    local href = attribute_value(attributes, "href") or ""
    local compact = vim.trim(tostring(inner or "")):gsub("%s+", " ")
    local image_label = compact:match("^%*%[(.*)%]%*$")
    local text = image_label and clean_label(image_label) or clean_label(inner)
    if href == "" then
        return text
    end
    if text == "" then
        text = href
    end
    return "[" .. text .. "](" .. href:gsub("[%s\r\n]", "") .. ")"
end

local function wrap_marker(inner, marker)
    if vim.trim(inner) == "" then
        return ""
    end
    return marker .. inner .. marker
end

local function render_code(inner)
    if inner:find("\n", 1, true) or inner:find("`", 1, true) then
        return inner
    end
    return "`" .. inner .. "`"
end

local function render_void(name, attributes)
    if name == "img" then
        return image_placeholder(attributes)
    end
    if name == "br" then
        return "\n"
    end
    if name == "hr" then
        return "\n---\n"
    end
    return ""
end

local function render_media(name, inner)
    local label = vim.trim(inner)
    if label ~= "" then
        return label
    end
    return "*[" .. name .. "]*"
end

local function render_paired(name, attributes, inner)
    if name == "a" then
        return render_anchor(attributes, inner)
    end
    if name == "strong" or name == "b" then
        return wrap_marker(inner, "**")
    end
    if name == "em" or name == "i" then
        return wrap_marker(inner, "*")
    end
    if name == "code" or name == "kbd" then
        return render_code(inner)
    end
    if name == "pre" then
        return "\n" .. inner .. "\n"
    end
    if name == "del" or name == "s" then
        return wrap_marker(inner, "~~")
    end
    if name == "td" or name == "th" then
        return inner .. " "
    end
    if name == "video" or name == "audio" or name == "iframe" or name == "svg" then
        return render_media(name, inner)
    end
    if BLOCK_TAGS[name] then
        return "\n" .. inner .. "\n"
    end
    return inner
end

local function replace_void_tags(text)
    local has_changed = false
    local updated = text:gsub("(<([%a][%w-]*)([^<>]-)%s*/?>)", function(full, name, attributes)
        if not VOID_TAGS[name:lower()] then
            return full
        end
        has_changed = true
        return render_void(name:lower(), attributes)
    end)
    return updated, has_changed
end

local function replace_paired_tags(text)
    local has_changed = false
    local updated = text:gsub("<([%a][%w-]*)([^<>]-)%s*>([^<]-)</%1>", function(name, attributes, inner)
        has_changed = true
        return render_paired(name:lower(), attributes, inner)
    end)
    return updated, has_changed
end

local function stash_region(slots, chunk)
    slots[#slots + 1] = chunk
    return "\1" .. tostring(#slots) .. "\1"
end

local function next_code_span(text, index)
    local fence = text:find("```", index, true)
    local tick = text:find("`", index, true)
    if fence and (not tick or fence <= tick) then
        return fence, "fence"
    end
    if tick then
        return tick, "tick"
    end
    return nil, nil
end

local function consume_code_span(text, kind, start_at, slots)
    if kind == "fence" then
        local close_at = text:find("```", start_at + 3, true)
        if not close_at then
            return stash_region(slots, text:sub(start_at)), nil
        end
        return stash_region(slots, text:sub(start_at, close_at + 2)), close_at + 3
    end
    local close_at = text:find("`", start_at + 1, true)
    local newline = text:find("\n", start_at + 1, true)
    if close_at and (not newline or close_at < newline) then
        return stash_region(slots, text:sub(start_at, close_at)), close_at + 1
    end
    return "`", start_at + 1
end

local function protect_regions(text)
    local slots = {}
    local parts = {}
    local index = 1
    while index <= #text do
        local next_at, kind = next_code_span(text, index)
        if not next_at then
            parts[#parts + 1] = text:sub(index)
            break
        end
        if next_at > index then
            parts[#parts + 1] = text:sub(index, next_at - 1)
        end
        local piece, next_index = consume_code_span(text, kind, next_at, slots)
        parts[#parts + 1] = piece
        if not next_index then
            break
        end
        index = next_index
    end
    return table.concat(parts), slots
end

local function restore_regions(text, slots)
    return (text:gsub("\1(%d+)\1", function(number)
        return slots[tonumber(number)] or ""
    end))
end

local function strip_comments(text)
    local parts = {}
    local index = 1
    while true do
        local start_at = text:find("<!--", index, true)
        if not start_at then
            parts[#parts + 1] = text:sub(index)
            break
        end
        if start_at > index then
            parts[#parts + 1] = text:sub(index, start_at - 1)
        end
        local close_at = text:find("-->", start_at + 4, true)
        if not close_at then
            break
        end
        index = close_at + 3
    end
    return table.concat(parts)
end

local function convert_markup(text)
    local current = strip_comments(text)
    for _ = 1, 40 do
        local without_void, has_void_changed = replace_void_tags(current)
        local without_paired, has_paired_changed = replace_paired_tags(without_void)
        current = without_paired
        if not has_void_changed and not has_paired_changed then
            break
        end
    end
    return (current:gsub("!%[(.-)%]%(([^%)]+)%)", function(alt_text, image_url)
        return build_image_placeholder(alt_text, image_url)
    end))
end

--- Turns `body` into plain text with Markdown links and italic image labels,
--- without the link reference definitions no link in it uses.
function M.render_body(body)
    local normalized = tostring(body or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local source_lines = vim.split(normalized, "\n", { plain = true })
    local source = table.concat(link_definitions.strip_unused_link_definitions(source_lines), "\n")
    local protected, slots = protect_regions(source)
    local converted = M.decode_entities(convert_markup(protected))
    converted = converted:gsub("[ \t]+\n", "\n"):gsub("\n\n\n+", "\n\n")
    converted = converted:gsub("^%s+", ""):gsub("%s+$", "")
    return restore_regions(converted, slots)
end

return M

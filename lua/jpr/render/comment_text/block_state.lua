-- Pure line-by-line state for fenced code and raw HTML or `$$` math blocks,
-- shared by block closing and link definition stripping, plus the closer that
-- keeps one comment's unclosed block from swallowing the Markdown after it.

local M = {}

local RAW_HTML_TAGS = { pre = true, textarea = true, script = true, style = true }
local RAW_HTML_CLOSERS = { "</pre>", "</textarea>", "</script>", "</style>" }

--- Whether `line` matches any Lua pattern in `patterns`.
function M.matches_any(line, patterns)
    for _, pattern in ipairs(patterns) do
        if line:match(pattern) then
            return true
        end
    end
    return false
end

local function read_fence(line)
    local indent, run = line:match("^( *)(```+)")
    if not run then
        indent, run = line:match("^( *)(~~~+)")
    end
    if not run or #indent > 3 then
        return nil
    end
    return { indent = indent, character = run:sub(1, 1), length = #run, rest = line:sub(#indent + #run + 1) }
end

local function can_open_fence(fence)
    return fence.character ~= "`" or not fence.rest:find("`", 1, true)
end

local function is_closing_fence(fence, open_fence)
    return fence.character == open_fence.character and fence.length >= open_fence.length and vim.trim(fence.rest) == ""
end

-- Advances the open fence `open_fence` (nil outside code) past `line`, and
-- says whether `line` is part of fenced code (an opener, code, or closer).
local function advance_fence_state(open_fence, line)
    local fence = read_fence(line)
    if open_fence == nil then
        if fence and can_open_fence(fence) then
            return fence, true
        end
        return nil, false
    end
    if fence and is_closing_fence(fence, open_fence) then
        return nil, true
    end
    return open_fence, true
end

--- Whether `line` closes `block` from byte `search_from` on: `$$` closes math,
--- and any of the four raw closing tags (in any case) closes a raw HTML block,
--- as in CommonMark.
function M.has_block_closer(block, line, search_from)
    if block.kind == "math" then
        return line:find("$$", search_from, true) ~= nil
    end
    local lowered = line:lower()
    for _, closer in ipairs(RAW_HTML_CLOSERS) do
        if lowered:find(closer, search_from, true) ~= nil then
            return true
        end
    end
    return false
end

--- Opens the raw `<pre>`, `<textarea>`, `<script>`, or `<style>` block (up to
--- 3 spaces of indent, the tag name followed by whitespace, `>`, or the line's
--- end, as in CommonMark) or `$$` math block `line` starts, with the byte index
--- its closer search starts from (`closer_search_from`, past the opener so `$$`
--- cannot close itself).
function M.open_raw_block(line)
    local indent, tag, after_tag = line:match("^( *)<(%a+)(.?)")
    local name = tag and tag:lower()
    local is_tag_end = after_tag == "" or (after_tag ~= nil and after_tag:match("[%s>]") ~= nil)
    if name ~= nil and #indent <= 3 and is_tag_end and RAW_HTML_TAGS[name] then
        return { kind = "html", tag = name, indent = indent }, #indent + #name + 2
    end
    if line:match("^%$%$") then
        return { kind = "math" }, 3
    end
    return nil, nil
end

--- Advances the fenced code and raw HTML block state past `line`. A fence
--- inside a raw block is text and a raw tag inside a fence is code.
function M.advance_close_state(state, line)
    if state.raw ~= nil then
        return M.has_block_closer(state.raw, line, 1) and {} or state
    end
    local open_fence, is_code_line = advance_fence_state(state.fence, line)
    if is_code_line then
        return { fence = open_fence }
    end
    local opened, closer_search_from = M.open_raw_block(line)
    if opened ~= nil and opened.kind == "html" and not M.has_block_closer(opened, line, closer_search_from) then
        return { raw = opened }
    end
    return {}
end

--- Returns a copy of `lines` with a closer appended when the last fenced code
--- block (up to 3 spaces of indent, then 3 or more backticks or tildes) or raw
--- `<pre>`, `<textarea>`, `<script>`, or `<style>` block never closes, so one
--- comment's block cannot swallow the Markdown that follows it in the same
--- buffer. A fence closer keeps the opener's indent so a fence inside a list
--- item stays in that item, and a raw block gets its closing tag at the
--- opener's indent for the same reason.
function M.close_unterminated_blocks(lines)
    local state = {}
    for _, line in ipairs(lines or {}) do
        state = M.advance_close_state(state, line)
    end
    local closed = vim.list_extend({}, lines or {})
    if state.fence ~= nil then
        closed[#closed + 1] = state.fence.indent .. string.rep(state.fence.character, state.fence.length)
    elseif state.raw ~= nil then
        closed[#closed + 1] = state.raw.indent .. "</" .. state.raw.tag .. ">"
    end
    return closed
end

return M

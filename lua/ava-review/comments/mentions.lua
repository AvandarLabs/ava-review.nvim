-- `@mention` completion backed by the engine's `mentions` list: works via
-- `<C-x><C-o>` (`omnifunc`) everywhere and registers an optional `nvim-cmp`
-- source (`ava_review_mentions`) when `cmp` is loaded.
local M = {}

local active_candidates = {}
local candidates_by_buffer = {}

--- Finds the 0-based byte index of `@` before the cursor on `line_to_cursor`,
--- or -1 when the cursor is not completing a mention.
function M.find_start(line_to_cursor)
    local text = line_to_cursor or ""
    local start_idx = text:find("@[%w_%-]*$")
    if not start_idx then
        return -1
    end
    return start_idx - 1
end

local function create_completion_item_from_candidate(candidate)
    local menu = "[repo]"
    if candidate.isParticipant then
        menu = "[PR]"
    end
    return {
        word = "@" .. candidate.login,
        abbr = "@" .. candidate.login,
        menu = menu,
        icase = 1,
    }
end

--- Creates completion items matching `base` (such as `"@pa"` or `"@"`),
--- keeping PR participants ahead of other assignable repository users.
function M.create_items_from_candidates(candidates, base)
    local query = (base or ""):gsub("^@", ""):lower()
    local participants, others = {}, {}
    for _, candidate in ipairs(candidates or {}) do
        if type(candidate.login) == "string" and candidate.login:lower():find(query, 1, true) == 1 then
            local entry = create_completion_item_from_candidate(candidate)
            if candidate.isParticipant then
                participants[#participants + 1] = entry
            else
                others[#others + 1] = entry
            end
        end
    end
    vim.list_extend(participants, others)
    return participants
end

--- Global omnifunc entry point (`v:lua.require'ava-review.comments.mentions'.omnifunc`).
function M.omnifunc(findstart, base)
    if findstart == 1 then
        local cursor_column = vim.api.nvim_win_get_cursor(0)[2]
        local line = vim.api.nvim_get_current_line():sub(1, cursor_column)
        return M.find_start(line)
    end
    local buffer = vim.api.nvim_get_current_buf()
    local candidates = candidates_by_buffer[buffer] or active_candidates
    return M.create_items_from_candidates(candidates, base)
end

local did_register_cmp = false

local function create_cmp_items_from_line(line_before_cursor)
    local start_column = M.find_start(line_before_cursor)
    if start_column < 0 then
        return {}
    end
    local prefix = line_before_cursor:sub(start_column + 1)
    local buffer = vim.api.nvim_get_current_buf()
    local candidates = candidates_by_buffer[buffer] or active_candidates
    local cmp_items = {}
    for index, item in ipairs(M.create_items_from_candidates(candidates, prefix)) do
        cmp_items[#cmp_items + 1] = {
            label = item.word,
            sortText = ("%04d"):format(index),
            detail = item.menu,
        }
    end
    return cmp_items
end

local function maybe_register_cmp()
    if did_register_cmp then
        return
    end
    local is_loaded, cmp = pcall(require, "cmp")
    if not is_loaded or type(cmp.register_source) ~= "function" then
        return
    end
    did_register_cmp = true
    cmp.register_source("ava_review_mentions", {
        is_available = function()
            return vim.b.ava_review_compose == true
        end,
        get_trigger_characters = function()
            return { "@" }
        end,
        complete = function(_, params, callback)
            local line_before_cursor = params.context.cursor_before_line or ""
            callback({ items = create_cmp_items_from_line(line_before_cursor), isIncomplete = false })
        end,
    })
end

--- Attaches `@mention` completion to compose `buffer` for `session`.
function M.attach(session, buffer)
    if not vim.api.nvim_buf_is_valid(buffer) then
        return
    end
    vim.b[buffer].ava_review_compose = true
    vim.bo[buffer].omnifunc = "v:lua.require'ava-review.comments.mentions'.omnifunc"
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = buffer,
        once = true,
        callback = function()
            candidates_by_buffer[buffer] = nil
        end,
    })
    maybe_register_cmp()
    if not session or session.closing or not session.client then
        return
    end
    require("ava-review.session").request(session, "mentions", nil, function(result)
        if session.closing or not vim.api.nvim_buf_is_valid(buffer) then
            return
        end
        local candidates = (result and result.candidates) or {}
        candidates_by_buffer[buffer] = candidates
        active_candidates = candidates
    end, function() end)
end

return M

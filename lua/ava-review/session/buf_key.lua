-- Unique Neovim buffer-name suffixes for review tabs, disambiguating both
-- sibling tabs of the same review (`<pr>-tab<tab>`) and cross-repo PR number
-- collisions (`<repo>-<pr>`).
local session_core = require("ava-review.session.core")

local M = {}

local function sanitize_repo_for_buf_key(repo)
    if type(repo) ~= "string" or repo == "" then
        return nil
    end
    local cleaned = repo:lower():gsub("[^%w%-%._]+", "-")
    return cleaned ~= "" and cleaned or nil
end

local function find_buf_key_owner(session_module, session, candidate)
    for tab, existing in pairs(session_module.by_tab) do
        if existing ~= session and vim.api.nvim_tabpage_is_valid(tab) then
            local existing_key = existing.buf_key_value
                or (type(existing.number) == "number" and tostring(existing.number) or nil)
            if existing_key == candidate then
                return existing
            end
        end
    end
    return nil
end

local function is_buf_key_taken(session_module, session, candidate)
    if find_buf_key_owner(session_module, session, candidate) ~= nil then
        return true
    end
    return type(session_module.is_pending_buf_key_taken) == "function"
        and session_module.is_pending_buf_key_taken(session, candidate)
end

--- Builds and caches a unique buffer-name suffix for `session`: numeric PR
--- number (`7`), `<number>-tab<tab>` for sibling tabs of the same review,
--- `<repo>-<number>` for cross-repo collisions, or `local-<tab>`.
function M.build_buf_key_from_session(session_module, session)
    if type(session) ~= "table" then
        return "local-0"
    end
    if type(session.buf_key_value) == "string" and session.buf_key_value ~= "" then
        return session.buf_key_value
    end
    if type(session.number) ~= "number" then
        local local_key = "local-" .. tostring(session.tab or 0)
        session.buf_key_value = local_key
        return local_key
    end
    local base_key = tostring(session.number)
    local owner = find_buf_key_owner(session_module, session, base_key)
    if owner == nil and not is_buf_key_taken(session_module, session, base_key) then
        session.buf_key_value = base_key
        return base_key
    end
    if owner == nil or not session_core.is_same_review(session, owner) then
        local repo_slug = sanitize_repo_for_buf_key(session.repo)
        local repo_key = repo_slug and (repo_slug .. "-" .. base_key) or nil
        if repo_key and not is_buf_key_taken(session_module, session, repo_key) then
            session.buf_key_value = repo_key
            return repo_key
        end
    end
    local tab_key = base_key .. "-tab" .. tostring(session.tab or 0)
    session.buf_key_value = tab_key
    return tab_key
end

return M

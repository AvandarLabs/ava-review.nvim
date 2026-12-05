-- Shared per-ReviewCore `BufWritePost` anchor syncing and cross-tab unified
-- diff overlay refresh after saving a changed file.
local session_core = require("ava-review.session.core")

local M = {}

--- Redraws `buffer`'s unified diff overlays across every sibling tab of
--- `session_or_core` after a save changed it on disk. Called by
--- `diff.refresh_buffer` and `M.on_buffer_write`.
function M.refresh_buffer_across_tabs(diff_module, session_or_core, buffer)
    local targets = {}
    for _, tab_session in ipairs(session_core.list_tabs(session_or_core)) do
        if tab_session.diff then
            for window, applied in pairs(tab_session.diff.applied) do
                if applied.buf == buffer and applied.mode == "unified" then
                    targets[#targets + 1] = { tab_session = tab_session, win = window }
                end
            end
        end
    end
    -- Clear all matching windows before re-applying so shared buffer extmarks
    -- are dropped once and refreshed cleanly.
    for _, target in ipairs(targets) do
        diff_module.clear(target.tab_session, target.win)
    end
    for _, target in ipairs(targets) do
        if vim.api.nvim_win_is_valid(target.win) then
            diff_module.apply(target.tab_session, target.win)
        end
    end
end

--- Handles `BufWritePost` for `buffer` on `session_or_core`: flushes shifted
--- local thread anchors once per save, then refreshes unified overlays and
--- visible diff streams across all sibling tabs.
function M.on_buffer_write(diff_module, session_or_core, buffer)
    local live = session_core.find_preferred_tab(session_or_core) or session_or_core
    local path = live and live.diff and diff_module.buffer_to_changed_path(live, buffer)
    if not path then
        return
    end
    local function refresh_after_write()
        local active = session_core.find_preferred_tab(session_or_core)
        if not active or active.closing or not active.diff then
            return
        end
        if vim.api.nvim_buf_is_valid(buffer) then
            M.refresh_buffer_across_tabs(diff_module, active, buffer)
        end
        local stream = require("ava-review.views.stream")
        for _, tab_session in ipairs(session_core.list_tabs(active)) do
            stream.refresh(tab_session, true)
        end
    end
    local updates = require("ava-review.views.threads").collect_shifted_local_anchors(live, buffer)
    if #updates > 0 and live.client then
        require("ava-review.session").request(live, "updateLocalAnchors", {
            path = path,
            updates = updates,
        }, refresh_after_write, refresh_after_write)
        return
    end
    refresh_after_write()
end

--- Registers a single `BufWritePost` augroup on `core` so saving a changed
--- file fires anchor updates once across all sibling tabs.
function M.attach_core(diff_module, core)
    if not core or core.buf_write_group ~= nil then
        return
    end
    local write_group = vim.api.nvim_create_augroup(("ava-review-diff-write-%d"):format(core.id), { clear = true })
    core.buf_write_group = write_group
    vim.api.nvim_create_autocmd("BufWritePost", {
        group = write_group,
        callback = function(event)
            M.on_buffer_write(diff_module, core, event.buf)
        end,
    })
end

--- Removes the shared `BufWritePost` augroup owned by `core` when the last
--- sibling tab closes.
function M.detach_core(core)
    if not core or not core.buf_write_group then
        return
    end
    pcall(vim.api.nvim_del_augroup_by_id, core.buf_write_group)
    core.buf_write_group = nil
end

return M

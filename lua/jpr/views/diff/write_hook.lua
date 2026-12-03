-- Shared per-ReviewCore `BufWritePost` anchor syncing and cross-tab unified
-- diff overlay refresh after saving a changed file.
local core_mod = require("jpr.session.core")

local M = {}

--- Redraws `buf`'s unified overlays across every sibling tab of
--- `session_or_core`, clearing all matching windows first so shared buffer
--- extmarks refresh cleanly.
function M.refresh_buffer_across_tabs(diff_mod, session_or_core, buf)
    local targets = {}
    for _, tab_session in ipairs(core_mod.list_tabs(session_or_core)) do
        if tab_session.diff then
            for win, applied in pairs(tab_session.diff.applied) do
                if applied.buf == buf and applied.mode == "unified" then
                    targets[#targets + 1] = { tab_session = tab_session, win = win }
                end
            end
        end
    end
    for _, target in ipairs(targets) do
        diff_mod.clear(target.tab_session, target.win)
    end
    for _, target in ipairs(targets) do
        if vim.api.nvim_win_is_valid(target.win) then
            diff_mod.apply(target.tab_session, target.win)
        end
    end
end

--- Handles `BufWritePost` for `buf` on `session_or_core`: flushes shifted
--- local thread anchors once per save, then refreshes unified overlays and
--- visible diff streams across all sibling tabs.
function M.handle_buf_write(diff_mod, session_or_core, buf)
    local live = core_mod.find_preferred_tab(session_or_core) or session_or_core
    local path = live and live.diff and diff_mod.buffer_to_changed_path(live, buf)
    if not path then
        return
    end
    local function refresh_after_write()
        local active = core_mod.find_preferred_tab(session_or_core)
        if not active or active.closing or not active.diff then
            return
        end
        if vim.api.nvim_buf_is_valid(buf) then
            M.refresh_buffer_across_tabs(diff_mod, active, buf)
        end
        local stream = require("jpr.views.stream")
        for _, tab_session in ipairs(core_mod.list_tabs(active)) do
            stream.refresh(tab_session, true)
        end
    end
    local updates = require("jpr.views.threads").collect_shifted_local_anchors(live, buf)
    if #updates > 0 and live.client then
        require("jpr.session").request(live, "updateLocalAnchors", {
            path = path,
            updates = updates,
        }, refresh_after_write, refresh_after_write)
        return
    end
    refresh_after_write()
end

--- Registers a single `BufWritePost` augroup on `core` so saving a changed
--- file fires anchor updates once across all sibling tabs.
function M.attach_core(diff_mod, core)
    if not core or core.buf_write_group ~= nil then
        return
    end
    local write_group = vim.api.nvim_create_augroup(("jpr-diff-write-%d"):format(core.id), { clear = true })
    core.buf_write_group = write_group
    vim.api.nvim_create_autocmd("BufWritePost", {
        group = write_group,
        callback = function(event)
            M.handle_buf_write(diff_mod, core, event.buf)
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

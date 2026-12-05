-- Pure comment-mode resolution, badge formatting, toggling, and validation.
-- Dependency-free so `ava-review.render.statusline` stays O(1) without loading
-- session or compose modules.
local M = {}

--- Returns whether `mode` is a supported comment destination (`"github"` or
--- `"local"`), used to validate user-supplied arguments such as `:AvaReview comment-mode`.
function M.is_valid_mode(mode)
    return mode == "github" or mode == "local"
end

--- Formats comment mode `mode` (`"local"` or `"github"`) as its concise badge
--- (`"[local]"` or `"[github]"`), for shared UI surfaces such as the statusline,
--- diff sidebar header, compose titles, and mode-change toasts.
function M.build_badge_from_mode(mode)
    return mode == "local" and "[local]" or "[github]"
end

--- Returns the opposite comment mode (`"local"` <-> `"github"`), used when
--- flipping destinations via `gm`, `<C-g>`, or `<M-s>`.
function M.toggle_mode_value(mode)
    return mode == "local" and "github" or "local"
end

--- Returns whether `session` is an unlinked local worktree review (no linked PR),
--- used to lock comment destinations to `"local"` and disable GitHub mode toggles.
function M.is_unlinked_local_session(session)
    if type(session) ~= "table" then
        return false
    end
    local view = type(session.view) == "table" and session.view or nil
    if view ~= nil and type(view.pr) == "table" then
        return false
    end
    if session.mode == "local" then
        return true
    end
    return type(session.number) ~= "number" and view ~= nil and type(view.localContext) == "table"
end

--- Returns the effective active default comment mode (`"local"` or `"github"`)
--- for `session`, used by statusline/panel indicators, Command Palette defaults,
--- and new compose floats. Unlinked local sessions always resolve to `"local"`.
function M.get_active_mode_from_session(session)
    if M.is_unlinked_local_session(session) then
        return "local"
    end
    if type(session) == "table" and session.compose_destination == "local" then
        return "local"
    end
    return "github"
end

return M

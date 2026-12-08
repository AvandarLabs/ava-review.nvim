-- Refresh companion surfaces in every tab sharing a review.
local core = require("ava-review.session.core")

local M = {}

--- Updates only the companion surfaces already opened in the review.
function M.refresh(session, kinds)
    local guide = package.loaded["ava-review.views.guide"]
    local documents = package.loaded["ava-review.views.companion_doc"]
    if not guide and not documents then
        return
    end
    for _, tab in ipairs(core.list_tabs(session)) do
        if guide then
            guide.refresh(tab, kinds)
        end
        if documents then
            documents.refresh(tab, kinds)
        end
    end
end

return M

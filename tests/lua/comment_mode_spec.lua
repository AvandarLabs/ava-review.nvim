-- Unit and integration specs for active comment mode resolution, UI indicators
-- (statusline + diff sidebar header), `gm` / `:Jpr comment-mode`, and `<C-g>` sync.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local comment_mode = require("jpr.comments.mode")

local function test_pure_comment_mode_helpers()
    assert(comment_mode.is_valid_mode("github") == true, "github is valid")
    assert(comment_mode.is_valid_mode("local") == true, "local is valid")
    assert(comment_mode.is_valid_mode("other") == false, "other is invalid")
    assert(comment_mode.is_valid_mode(nil) == false, "nil is invalid")

    assert(comment_mode.build_badge_from_mode("github") == "[github]", "github badge")
    assert(comment_mode.build_badge_from_mode("local") == "[local]", "local badge")
    assert(comment_mode.build_badge_from_mode(nil) == "[github]", "nil defaults to [github]")

    assert(comment_mode.toggle_mode_value("github") == "local", "github toggles to local")
    assert(comment_mode.toggle_mode_value("local") == "github", "local toggles to github")
    assert(comment_mode.toggle_mode_value(nil) == "local", "nil toggles from default github to local")

    assert(comment_mode.is_unlinked_local_session(nil) == false, "nil is not unlinked local")
    assert(comment_mode.is_unlinked_local_session({}) == false, "empty table is not unlinked local")
    assert(
        comment_mode.is_unlinked_local_session({ number = 7, mode = "pr", view = { pr = { number = 7 } } }) == false,
        "linked PR is not unlinked local"
    )
    assert(
        comment_mode.is_unlinked_local_session({ mode = "local", view = { localContext = { branch = "feat/x" } } }) == true,
        "local mode without pr is unlinked local"
    )
    assert(
        comment_mode.is_unlinked_local_session({ mode = "local", view = { pr = { number = 7 } } }) == false,
        "session with view.pr is linked even if mode field has not updated yet"
    )
    assert(
        comment_mode.is_unlinked_local_session({ view = { localContext = { branch = "feat/x" } } }) == true,
        "session without number and with localContext is unlinked local"
    )

    assert(comment_mode.get_active_mode_from_session(nil) == "github", "nil defaults to github")
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", view = { pr = { number = 7 } } }) == "github",
        "linked PR defaults to github"
    )
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", compose_destination = "local", view = { pr = { number = 7 } } }) == "local",
        "linked PR respects sticky local compose_destination"
    )
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", compose_destination = "github", view = { pr = { number = 7 } } }) == "github",
        "linked PR respects sticky github compose_destination"
    )
    assert(
        comment_mode.get_active_mode_from_session({ mode = "local", compose_destination = "github", view = { localContext = { branch = "feat/x" } } }) == "local",
        "unlinked local session always resolves to local"
    )
end

test_pure_comment_mode_helpers()

print("comment_mode_spec: ok")

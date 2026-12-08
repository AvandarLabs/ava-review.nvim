local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local renderer = require("ava-review.render.guide")

local view = {
    protocol = { identity = { branch = "feature/notes", comparison = "develop" } },
    pr = { number = 7 },
    files = {
        { path = "src/a.rs", viewed = "VIEWED", threads = 20, isModified = true },
        { path = "Cargo.lock", viewed = "VIEWED" },
        { path = "src/new.rs", viewed = "DISMISSED" },
    },
    companion = {
        hasAny = true,
        artifacts = { summary = { status = "ready" }, guideJson = { status = "ready" } },
        guide = {
            comparison = "develop", generatedAt = "2026-12-07T00:00:00Z", progress = { viewed = 1, total = 1 },
            groups = {
                { n = 2, name = "Protocol\ncore", orient = "Read first", kind = "feature", viewedCount = 1, reviewableCount = 1,
                    files = {
                        { path = "src/a.rs", tag = "entry", isChanged = true, openLocalThreads = 1, openPrThreads = 2 },
                        { path = "old.rs", isChanged = false },
                    },
                },
                { n = 1, name = "Generated", kind = "generated", isGenerated = true,
                    files = { { path = "Cargo.lock", isChanged = true } },
                },
            },
            notInGuide = { "src/new.rs" }, noLongerChanged = 1,
        },
    },
}

local built = renderer.build(view)
assert(built.lines[1] == "Diff guide: feature/notes vs develop", vim.inspect(built.lines))
assert(vim.tbl_contains(built.lines, "## 2. Protocol core  (feature)  1/1 viewed"))
assert(vim.tbl_contains(built.lines, "  ✓ ✎ src/a.rs  [2 · 1L]  entry"))
assert(vim.tbl_contains(built.lines, "  ● src/new.rs"))
assert(vim.tbl_contains(built.lines, "Notes: Prepared summary [prep-summary]"))
assert(not table.concat(built.lines, "\n"):find("old.rs", 1, true))

view.companion.guide = nil
view.companion.artifacts.guideJson = { status = "newer", message = "version 2" }
view.companion.artifacts.guideMarkdown = { status = "ready" }
built = renderer.build(view, { fallback_text = "# Notes\n- one\n" })
assert(vim.tbl_contains(built.lines, "guide.json newer: version 2"))
assert(vim.tbl_contains(built.lines, "# Notes"))

view.companion.artifacts = {}
built = renderer.build(view, { can_prep = true })
assert(vim.tbl_contains(built.lines, "No diff guide for develop yet."))
assert(vim.tbl_contains(built.lines, "Run :AvaReview prep to prepare one."))

print("guide_render_spec: ok")

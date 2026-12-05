local function create_nested_view(lib_b_viewed)
    return {
        pr = { number = 1, title = "Nested" },
        files = {
            { path = "src/a.rs", additions = 1, deletions = 0, viewed = "VIEWED" },
            { path = "src/lib/b.rs", additions = 1, deletions = 0, viewed = lib_b_viewed },
            { path = "src/lib/c.rs", additions = 1, deletions = 0, viewed = "VIEWED" },
        },
        tree = {
            { depth = 0, name = "src" },
            { depth = 1, name = "a.rs", file = 0 },
            { depth = 1, name = "lib" },
            { depth = 2, name = "b.rs", file = 1 },
            { depth = 2, name = "c.rs", file = 2 },
        },
        viewedCount = lib_b_viewed == "VIEWED" and 3 or 2,
        sync = { state = "synced", at = 100 },
    }
end

local function viewed_marks_on_line(result, line_number)
    local marks = {}
    for _, highlight in ipairs(result.highlights) do
        if highlight.group == "AvaReviewViewed" and highlight.line == line_number - 1 then
            marks[#marks + 1] = result.lines[line_number]:sub(highlight.col_start + 1, highlight.col_end)
        end
    end
    return marks
end

local function test_collapsed_and_joined_directories(context)
    local panel, highlighted = require("ava-review.render.panel"), context.highlighted
    local collapsed = panel.build(context.view, 112, { collapsed_dirs = { src = true } })
    assert(vim.deep_equal(collapsed.lines, {
        "#7 Fix the widget", "█████░░░░░░░░░░░  1/3 (33%)", "viewed 1/3 · threads 2 · drafts 1", "synced 12s ago",
        "comments: [github] (gm)", "filter: [u] all files", "", "  📄 Diff summary", "  💬 Conversation [2]",
        "▾ docs/", "    x.md  +4 -4", "▸ src/ (1/2)",
    }), vim.inspect(collapsed.lines))
    assert(collapsed.paths[12] == nil and collapsed.paths[13] == nil and collapsed.rows[13] == nil and collapsed.rows[14] == nil)
    assert(vim.deep_equal(collapsed.rows[12], { kind = "dir", path = "src", depth = 0, parent_dir = nil, is_collapsed = true }))
    assert(vim.deep_equal(collapsed.selectable_lines, { 8, 9, 10, 11, 12 }))

    local joined_and_local = panel.build({
        pr = { number = 7, title = "Fix the widget" },
        files = {
            { path = "docs/x/a.md", additions = 2, deletions = 0, viewed = "UNVIEWED", threads = 0, isLocalOnly = true },
            { path = "docs/x/sub/b.md", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 1, localThreads = 1, isLocalOnly = true },
        },
        tree = { { depth = 0, name = "docs/x" }, { depth = 1, name = "a.md", file = 0 }, { depth = 1, name = "sub" }, { depth = 2, name = "b.md", file = 1 } },
        sync = { state = "synced", at = 100 },
    }, 110)
    assert(joined_and_local.lines[10] == "▾ docs/x/" and joined_and_local.lines[11] == "    a.md  +2 -0 [local]")
    assert(joined_and_local.lines[12] == "  ▾ sub/" and joined_and_local.lines[13] == "      b.md  +1 -0 [1L] [local]")
    assert(vim.deep_equal(joined_and_local.rows[10], { kind = "dir", path = "docs/x", depth = 0, parent_dir = nil, is_collapsed = false }))
    assert(vim.deep_equal(joined_and_local.rows[12], { kind = "dir", path = "docs/x/sub", depth = 1, parent_dir = "docs/x", is_collapsed = false }))
    assert(vim.deep_equal(joined_and_local.rows[13], { kind = "file", path = "docs/x/sub/b.md", depth = 2, parent_dir = "docs/x/sub" }))
    assert(vim.deep_equal(highlighted(joined_and_local, "AvaReviewThreadLocal"), { "[local]", "[local]" }))
end

local function test_directory_toggle_and_next_unviewed()
    local panel = require("ava-review.render.panel")
    local directory_files = {
        { path = "src/a.rs", additions = 1, deletions = 0, viewed = "VIEWED" },
        { path = "src/sub/b.rs", additions = 2, deletions = 1, viewed = "UNVIEWED" },
        { path = "src/sub/deep/c.rs", additions = 1, deletions = 0, viewed = "DISMISSED" },
        { path = "src_other/d.rs", additions = 1, deletions = 0, viewed = "UNVIEWED" },
        { path = "docs/x/y.md", additions = 1, deletions = 0, viewed = "VIEWED" },
    }
    local src_toggle = panel.collect_directory_toggle_from_files(directory_files, "src")
    assert(src_toggle ~= nil and src_toggle.viewed == true and vim.deep_equal(src_toggle.paths, { "src/a.rs", "src/sub/b.rs", "src/sub/deep/c.rs" }))
    local docs_toggle = panel.collect_directory_toggle_from_files(directory_files, "docs/x")
    assert(docs_toggle ~= nil and docs_toggle.viewed == false and vim.deep_equal(docs_toggle.paths, { "docs/x/y.md" }))
    assert(panel.collect_directory_toggle_from_files(directory_files, "missing") == nil)

    local navigation_view = {
        files = {
            { path = "README.md", additions = 1, deletions = 0, viewed = "UNVIEWED" },
            { path = "src/a.rs", additions = 1, deletions = 0, viewed = "VIEWED" },
            { path = "src/b.rs", additions = 1, deletions = 0, viewed = "DISMISSED" },
        },
        tree = { { depth = 0, name = "src" }, { depth = 1, name = "a.rs", file = 1 }, { depth = 1, name = "b.rs", file = 2 }, { depth = 0, name = "README.md", file = 0 } },
    }
    assert(panel.find_next_unviewed_path(navigation_view, "src/a.rs") == "src/b.rs")
    assert(panel.find_next_unviewed_path(navigation_view, "README.md") == "src/b.rs")
    local all_viewed_view = {
        files = { { path = "README.md", viewed = "VIEWED" }, { path = "src/a.rs", viewed = "VIEWED" } },
        tree = { { depth = 0, name = "src" }, { depth = 1, name = "a.rs", file = 1 }, { depth = 0, name = "README.md", file = 0 } },
    }
    assert(panel.find_next_unviewed_path(all_viewed_view, "src/a.rs") == nil)
end

local function test_recursive_directory_checkmarks()
    local panel = require("ava-review.render.panel")
    local nested_partial = panel.build(create_nested_view("UNVIEWED"), 100, { collapsed_dirs = { ["src/lib"] = true } })
    assert(nested_partial.lines[10] == "▾ src/" and nested_partial.lines[12] == "  ▸ lib/ (1/2)" and nested_partial.lines[13] == nil)

    local nested_dismissed = panel.build(create_nested_view("DISMISSED"), 100, { collapsed_dirs = { src = true } })
    assert(nested_dismissed.lines[10] == "▸ src/ (2/3)")

    local nested_complete = panel.build(create_nested_view("VIEWED"), 100)
    assert(nested_complete.lines[10] == "▾ ✓ src/" and nested_complete.lines[12] == "  ▾ ✓ lib/")
    assert(vim.deep_equal(viewed_marks_on_line(nested_complete, 10), { "✓" }))
    assert(vim.deep_equal(viewed_marks_on_line(nested_complete, 12), { "✓" }))

    local nested_collapsed = panel.build(create_nested_view("VIEWED"), 100, { collapsed_dirs = { src = true } })
    assert(nested_collapsed.lines[10] == "▸ ✓ src/" and nested_collapsed.lines[11] == nil)
    assert(vim.deep_equal(viewed_marks_on_line(nested_collapsed, 10), { "✓" }))
end

local function test_header_wrapping_and_branch_display()
    local panel = require("ava-review.render.panel")
    local long_title = "Added deterministic linting for several rules and removed them from non-deterministic reviews"
    local wrapped = panel.build({
        pr = { number = 330, title = long_title, headRef = "feat/oxlint-phase3", baseRef = "develop" },
        files = {},
        sync = { state = "never" },
    }, 0, { width = 44, checkout_branch = "pr-330" })
    for index, line in ipairs(wrapped.lines) do
        assert(vim.fn.strdisplaywidth(line) <= 44, ("line %d wider than the sidebar: %s"):format(index, line))
    end
    assert(wrapped.lines[1] ~= "#330 " .. long_title)
    local wrapped_text = table.concat(wrapped.lines, "\n")
    assert(wrapped_text:find("#330", 1, true) and wrapped_text:find("non-deterministic reviews", 1, true))
    assert(wrapped_text:find("feat/oxlint-phase3 -> develop", 1, true) and wrapped_text:find("checkout pr-330", 1, true) and wrapped.summary_line > 6)

    local reused = panel.build({
        pr = { number = 330, title = "Short", headRef = "feat/oxlint-phase3", baseRef = "develop" },
        files = {},
        sync = { state = "never" },
    }, 0, { width = 44, checkout_branch = "feat/oxlint-phase3" })
    local reused_text = table.concat(reused.lines, "\n")
    assert(reused_text:find("feat/oxlint-phase3 -> develop", 1, true) and reused_text:find("checkout ", 1, true) == nil)
    assert(vim.fn.strdisplaywidth(reused.lines[1]) <= 44)
    assert(panel.build({ pr = { number = 7, title = long_title }, files = {} }, 0).lines[1] == "#7 " .. long_title)
end

local function test_hide_viewed_filtering_and_all_viewed_state(context)
    local panel, view, highlighted = require("ava-review.render.panel"), context.view, context.highlighted
    local unviewed_only = panel.build(view, 112, { hide_viewed = true })
    assert(vim.deep_equal(unviewed_only.lines, {
        "#7 Fix the widget", "█████░░░░░░░░░░░  1/3 (33%)", "viewed 1/3 · threads 2 · drafts 1", "synced 12s ago",
        "comments: [github] (gm)", "filter: [u] unviewed only", "", "  📄 Diff summary", "  💬 Conversation [2]",
        "▾ docs/", "    x.md  +4 -4", "▾ src/", "  ● b.rs  +1 -0",
    }), vim.inspect(unviewed_only.lines))
    assert(unviewed_only.filter_line == 6 and vim.deep_equal(highlighted(unviewed_only, "AvaReviewHunk"), { "[u] unviewed only" }))
    assert(unviewed_only.paths[11] == "docs/x.md" and unviewed_only.paths[13] == "src/b.rs" and unviewed_only.paths[12] == nil)
    local unviewed_paths = vim.tbl_values(unviewed_only.paths)
    table.sort(unviewed_paths)
    assert(vim.deep_equal(unviewed_paths, { "docs/x.md", "src/b.rs" }))

    local all_viewed = vim.deepcopy(view)
    for _, file in ipairs(all_viewed.files) do
        file.viewed = "VIEWED"
    end
    all_viewed.viewedCount = #all_viewed.files
    local reviewed = panel.build(all_viewed, 112, { hide_viewed = true })
    assert(reviewed.lines[#reviewed.lines] == "  all files viewed" and #vim.tbl_values(reviewed.paths) == 0)
    assert(reviewed.summary_line ~= nil and reviewed.conversation_line ~= nil)
end

local function test_nested_hide_viewed_and_collapsed_filter(context)
    local panel = require("ava-review.render.panel")
    local nested = {
        pr = { number = 7, title = "Fix the widget" },
        files = {
            { path = "lib/done.rs", additions = 1, deletions = 0, viewed = "VIEWED", threads = 0 },
            { path = "src/core/a.rs", additions = 2, deletions = 0, viewed = "UNVIEWED", threads = 0 },
            { path = "src/old/b.rs", additions = 1, deletions = 0, viewed = "VIEWED", threads = 0 },
        },
        tree = {
            { depth = 0, name = "lib" }, { depth = 1, name = "done.rs", file = 0 },
            { depth = 0, name = "src" }, { depth = 1, name = "core" }, { depth = 2, name = "a.rs", file = 1 },
            { depth = 1, name = "old" }, { depth = 2, name = "b.rs", file = 2 },
        },
        viewedCount = 2,
        threadCount = 0,
        sync = { state = "synced", at = 112 },
    }
    local nested_text = table.concat(panel.build(nested, 112, { hide_viewed = true }).lines, "\n")
    assert(nested_text:find("lib/", 1, true) == nil and nested_text:find("done.rs", 1, true) == nil and nested_text:find("old/", 1, true) == nil and nested_text:find("b.rs", 1, true) == nil)
    assert(nested_text:find("▾ src/", 1, true) and nested_text:find("▾ core/", 1, true) and nested_text:find("a.rs", 1, true))

    local collapsed_unviewed = panel.build(context.view, 112, { hide_viewed = true, collapsed_dirs = { src = true, docs = true } })
    assert(collapsed_unviewed.lines[10] == "▸ docs/ (0/1)" and collapsed_unviewed.lines[11] == "▸ src/ (1/2)" and collapsed_unviewed.lines[12] == nil)
end

local function test_independent_and_joined_prefix_collapse()
    local panel = require("ava-review.render.panel")
    local independent_view = {
        pr = { number = 7, title = "Subdirs" },
        files = {
            { path = "apps/cli/a.rs", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
            { path = "apps/other/b.rs", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        },
        tree = { { depth = 0, name = "apps" }, { depth = 1, name = "cli" }, { depth = 2, name = "a.rs", file = 0 }, { depth = 1, name = "other" }, { depth = 2, name = "b.rs", file = 1 } },
        viewedCount = 0,
        threadCount = 0,
        sync = { state = "synced", at = 112 },
    }
    local parent_collapsed = panel.build(independent_view, 112, { collapsed_dirs = { apps = true, ["apps/other"] = true } })
    assert(parent_collapsed.lines[10] == "▸ apps/ (0/2)" and parent_collapsed.lines[11] == nil)
    local parent_expanded = panel.build(independent_view, 112, { collapsed_dirs = { ["apps/other"] = true } })
    assert(parent_expanded.lines[10] == "▾ apps/" and parent_expanded.lines[11] == "  ▾ cli/" and parent_expanded.lines[12] == "      a.rs  +1 -0")
    assert(parent_expanded.lines[13] == "  ▸ other/ (0/1)" and parent_expanded.lines[14] == nil)

    local joined_collapsed = panel.build({
        pr = { number = 7, title = "Joined" },
        files = { { path = "docs/x/y.md", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 } },
        tree = { { depth = 0, name = "docs/x" }, { depth = 1, name = "y.md", file = 0 } },
        viewedCount = 0,
        threadCount = 0,
        sync = { state = "synced", at = 112 },
    }, 112, { collapsed_dirs = { docs = true } })
    assert(joined_collapsed.lines[10] == "▸ docs/x/ (0/1)" and joined_collapsed.lines[11] == nil and joined_collapsed.rows[10].is_collapsed == true)
end

local function test_deleted_and_renamed_file_indicators()
    local panel = require("ava-review.render.panel")
    local status_view = panel.build({
        pr = { number = 7, title = "Deleted and moved" },
        files = {
            { path = "src/gone.rs", additions = 0, deletions = 42, viewed = "UNVIEWED", threads = 1, status = "deleted" },
            { path = "src/new_name.rs", additions = 0, deletions = 0, viewed = "UNVIEWED", threads = 0, status = "renamed", previousPath = "src/old_name.rs" },
            { path = "src/edited_move.rs", additions = 3, deletions = 1, viewed = "UNVIEWED", threads = 0, status = "renamed", previousPath = "old/dir/origin.rs" },
            { path = "src/unknown_origin.rs", additions = 0, deletions = 0, viewed = "UNVIEWED", threads = 0, status = "renamed" },
        },
        tree = {
            { depth = 0, name = "src" },
            { depth = 1, name = "gone.rs", file = 0 },
            { depth = 1, name = "new_name.rs", file = 1 },
            { depth = 1, name = "edited_move.rs", file = 2 },
            { depth = 1, name = "unknown_origin.rs", file = 3 },
        },
        viewedCount = 0,
        threadCount = 1,
        sync = { state = "synced", at = 112 },
    }, 112)
    assert(status_view.lines[11] == "    gone.rs  ✕ deleted [1]" and not status_view.lines[11]:find("-42", 1, true))
    assert(status_view.lines[12] == "    old_name.rs → new_name.rs")
    assert(status_view.lines[13] == "    ↪ edited_move.rs  ← old/dir/origin.rs  +3 -1")
    assert(status_view.lines[14] == "    ↪ unknown_origin.rs  moved")

    local has_deleted_highlight = false
    for _, highlight in ipairs(status_view.highlights) do
        if highlight.line == 10 and highlight.group == "AvaReviewRemoved" and status_view.lines[11]:sub(highlight.col_start + 1, highlight.col_end) == "✕ deleted" then
            has_deleted_highlight = true
        end
    end
    assert(has_deleted_highlight, "deleted badge must be highlighted with AvaReviewRemoved")
end

return function(context)
    test_collapsed_and_joined_directories(context)
    test_directory_toggle_and_next_unviewed()
    test_recursive_directory_checkmarks()
    test_header_wrapping_and_branch_display()
    test_hide_viewed_filtering_and_all_viewed_state(context)
    test_nested_hide_viewed_and_collapsed_filter(context)
    test_independent_and_joined_prefix_collapse()
    test_deleted_and_renamed_file_indicators()
end

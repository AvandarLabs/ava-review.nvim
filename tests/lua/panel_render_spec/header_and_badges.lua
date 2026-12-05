local function test_age_and_default_panel_build(context)
    local panel = require("ava-review.render.panel")
    assert(panel.age(5) == "5s ago" and panel.age(125) == "2m ago" and panel.age(7300) == "2h ago", "ages")

    local built = panel.build(context.view, 112)
    assert(vim.deep_equal(built.lines, {
        "#7 Fix the widget",
        "█████░░░░░░░░░░░  1/3 (33%)",
        "viewed 1/3 · threads 2 · drafts 1",
        "synced 12s ago",
        "comments: [github] (gm)",
        "filter: [u] all files",
        "",
        "  📄 Diff summary",
        "  💬 Conversation [2]",
        "▾ docs/",
        "    x.md  +4 -4",
        "▾ src/",
        "  ✓ a.rs  +12 -3 [2]",
        "  ● b.rs  +1 -0",
    }), vim.inspect(built.lines))
    assert(built.comment_mode_line == 5 and built.filter_line == 6 and built.summary_line == 8 and built.conversation_line == 9)
    assert(built.paths[11] == "docs/x.md" and built.paths[13] == "src/a.rs" and built.paths[14] == "src/b.rs")
    assert(built.paths[5] == nil and built.paths[6] == nil and built.paths[8] == nil and built.paths[9] == nil and built.paths[10] == nil and built.paths[12] == nil)
    assert(vim.deep_equal(built.selectable_lines, { 8, 9, 10, 11, 12, 13, 14 }))
    assert(built.rows[5] == nil and built.rows[6] == nil and vim.deep_equal(built.rows[8], { kind = "summary" }) and vim.deep_equal(built.rows[9], { kind = "conversation" }))
    assert(vim.deep_equal(built.rows[12], { kind = "dir", path = "src", depth = 0, parent_dir = nil, is_collapsed = false }))
    assert(vim.deep_equal(built.rows[13], { kind = "file", path = "src/a.rs", depth = 1, parent_dir = "src" }))
    return built
end

local function test_default_highlights_and_comment_mode_pills(context, built)
    local panel, highlighted = require("ava-review.render.panel"), context.highlighted
    assert(vim.deep_equal(highlighted(built, "AvaReviewAdded"), { "+4", "+12", "+1" }))
    assert(vim.deep_equal(highlighted(built, "AvaReviewRemoved"), { "-4", "-3", "-0" }))
    assert(vim.deep_equal(highlighted(built, "AvaReviewViewed"), { "█████", "✓" }))
    assert(vim.deep_equal(highlighted(built, "AvaReviewDismissed"), { "●" }))
    assert(vim.deep_equal(highlighted(built, "AvaReviewThreadPublished"), { "[github]" }))
    assert(vim.deep_equal(highlighted(built, "AvaReviewTitle"), { "#7 Fix the widget", "1/3 (33%)", "  📄 Diff summary", "  💬 Conversation [2]" }))
    assert(vim.deep_equal(
        highlighted(built, "AvaReviewMuted"),
        { "░░░░░░░░░░░", "viewed 1/3 · threads 2 · drafts 1", "synced 12s ago", "comments: ", " (gm)", "filter: [u] all files", "▾ docs/", "▾ src/" }
    ))

    local local_mode_built = panel.build(context.view, 112, { comment_mode = "local" })
    assert(local_mode_built.lines[5] == "comments: [local] (gm)" and local_mode_built.comment_mode_line == 5)
    assert(vim.deep_equal(highlighted(local_mode_built, "AvaReviewThreadLocal"), { "[local]" }))
    assert(vim.deep_equal(highlighted(local_mode_built, "AvaReviewThreadPublished"), {}))
    assert(panel.build(context.view, 112, { comment_mode = "github", comment_mode_key = "gM" }).lines[5] == "comments: [github] (gM)")
    assert(panel.build(context.view, 112, { comment_mode = "local", comment_mode_key = false }).lines[5] == "comments: [local]")
end

local function test_progress_bar_counts_and_clamping(context)
    local panel, highlighted = require("ava-review.render.panel"), context.highlighted
    local bar_zero_files = panel.create_progress_bar_from_counts(0, 0)
    assert(bar_zero_files.text == "░░░░░░░░░░░░░░░░  0/0 (0%)" and bar_zero_files.filled_bytes == 0 and bar_zero_files.unfilled_bytes == 48 and bar_zero_files.counter_start == 50 and bar_zero_files.is_complete == false)

    local bar_zero_viewed = panel.create_progress_bar_from_counts(0, 5)
    assert(bar_zero_viewed.text == "░░░░░░░░░░░░░░░░  0/5 (0%)" and bar_zero_viewed.filled_bytes == 0 and bar_zero_viewed.unfilled_bytes == 48 and bar_zero_viewed.is_complete == false)

    local bar_partial = panel.create_progress_bar_from_counts(8, 20)
    assert(bar_partial.text == "██████░░░░░░░░░░  8/20 (40%)" and bar_partial.filled_bytes == 18 and bar_partial.unfilled_bytes == 30 and bar_partial.counter_start == 50 and bar_partial.is_complete == false)

    local bar_complete = panel.create_progress_bar_from_counts(4, 4)
    assert(bar_complete.text == "████████████████  4/4 (100%)" and bar_complete.filled_bytes == 48 and bar_complete.unfilled_bytes == 0 and bar_complete.counter_start == 50 and bar_complete.is_complete == true)

    local bar_clamped_high = panel.create_progress_bar_from_counts(9, 4)
    assert(bar_clamped_high.text == "████████████████  4/4 (100%)" and bar_clamped_high.is_complete == true)
    local bar_clamped_low = panel.create_progress_bar_from_counts(-3, 4)
    assert(bar_clamped_low.text == "░░░░░░░░░░░░░░░░  0/4 (0%)" and bar_clamped_low.is_complete == false)

    local bar_custom_width = panel.create_progress_bar_from_counts(2, 4, 8)
    assert(bar_custom_width.text == "████░░░░  2/4 (50%)" and bar_custom_width.filled_bytes == 12 and bar_custom_width.unfilled_bytes == 12 and bar_custom_width.counter_start == 26)
    local bar_with_unit = panel.create_progress_bar_from_counts(8, 20, 20, "files")
    assert(bar_with_unit.text == "████████░░░░░░░░░░░░  8/20 files (40%)" and bar_with_unit.counter_start == 62 and bar_with_unit.is_complete == false)

    local complete_view = vim.tbl_deep_extend("force", vim.deepcopy(context.view), { viewedCount = 3 })
    local complete_built = panel.build(complete_view, 112)
    assert(complete_built.lines[2] == "████████████████  3/3 (100%)")
    local complete_viewed_highlights = highlighted(complete_built, "AvaReviewViewed")
    assert(vim.tbl_contains(complete_viewed_highlights, "████████████████") and vim.tbl_contains(complete_viewed_highlights, "3/3 (100%)"))
    assert(not vim.tbl_contains(highlighted(complete_built, "AvaReviewTitle"), "3/3 (100%)"))
end

local function test_counts_text_and_sync_errors(context)
    local panel, highlighted = require("ava-review.render.panel"), context.highlighted
    assert(panel.build({ files = {}, queuedCount = 2 }, 0).lines[3] == "viewed 0/0 · threads 0 · 2 waiting for GitHub")
    local zero_counts = panel.build({ files = {}, draftCount = 0, conversationCount = 0 }, 0)
    assert(zero_counts.lines[2] == "░░░░░░░░░░░░░░░░  0/0 (0%)" and zero_counts.lines[3] == "viewed 0/0 · threads 0")
    assert(zero_counts.lines[5] == "comments: [github] (gm)" and zero_counts.lines[6] == "filter: [u] all files")
    assert(zero_counts.lines[8] == "  📄 Diff summary" and zero_counts.summary_line == 8 and zero_counts.lines[9] == "  💬 Conversation" and zero_counts.conversation_line == 9)

    assert(panel.build_counts_text({ viewedCount = 1, files = { {}, {} }, threadCount = 3, draftCount = 1, localUnsentCount = 2, queuedCount = 0 }) == "viewed 1/2 · threads 3 · drafts 1 · local unsent 2")
    assert(panel.build_counts_text({ viewedCount = 1, files = { {}, {} }, threadCount = 3, draftCount = 1, localUnsentCount = 0, queuedCount = 0 }) == "viewed 1/2 · threads 3 · drafts 1")
    assert(panel.build_counts_text({ viewedCount = 1, files = { {}, {} }, threadCount = 3, draftCount = 1, localUnsentCount = vim.NIL, queuedCount = 0 }) == "viewed 1/2 · threads 3 · drafts 1")

    local failed = panel.build({ files = {}, sync = { state = "failed", at = 1, message = "offline" } }, 2)
    assert(failed.lines[1] == "Loading pull request…" and failed.lines[4] == "sync failed: offline")
    assert(vim.deep_equal(highlighted(failed, "AvaReviewError"), { "sync failed: offline" }))
    assert(panel.build({}, 0).lines[4] == "not synced yet")

    local multi_line = panel.build({
        pr = { number = 7, title = "Two\nlines" },
        files = { { path = "new\nline.md", additions = 3, deletions = 1, viewed = "UNVIEWED", threads = 0 } },
        sync = { state = "failed", at = 1, message = "error connecting\r\n  check your connection\n" },
    }, 2)
    assert(multi_line.lines[1] == "#7 Two lines" and multi_line.lines[4] == "sync failed: error connecting check your connection")
    assert(multi_line.lines[10] == "  new line.md  +3 -1" and multi_line.paths[10] == "new\nline.md")
    assert(vim.deep_equal(highlighted(multi_line, "AvaReviewAdded"), { "+3" }))
end

local function test_worktree_and_readonly_badges(context)
    local panel, view = require("ava-review.render.panel"), context.view
    local clean_status_view = vim.tbl_deep_extend("force", vim.deepcopy(view), { worktreeStatus = { isDirty = false, ahead = 0, behind = 0 } })
    local clean_built = panel.build(clean_status_view, 112)
    assert(panel.build_worktree_badge_from_view(view) == nil and panel.build_worktree_badge_from_view(clean_status_view) == nil)
    assert(clean_built.lines[3] == "viewed 1/3 · threads 2 · drafts 1" and clean_built.summary_line == 8 and clean_built.conversation_line == 9)

    local dirty_view = vim.tbl_deep_extend("force", vim.deepcopy(view), { worktreeStatus = { isDirty = true, ahead = 2, behind = 0 } })
    local dirty_built = panel.build(dirty_view, 112)
    assert(dirty_built.lines[3] == "dirty · ↑2 ↓0 · viewed 1/3 · threads 2 · drafts 1" and dirty_built.summary_line == 8 and dirty_built.conversation_line == 9)

    local diverged_view = vim.tbl_deep_extend("force", vim.deepcopy(view), { worktreeStatus = { isDirty = false, ahead = 1, behind = 2 } })
    assert(panel.build_counts_text(diverged_view) == "↑1 ↓2 · viewed 1/3 · threads 2 · drafts 1")

    local readonly_only_view = vim.tbl_deep_extend("force", vim.deepcopy(view), { isReadOnly = true })
    assert(panel.build_counts_text(readonly_only_view) == "[read-only] · viewed 1/3 · threads 2 · drafts 1")

    local readonly_dirty_view = vim.tbl_deep_extend("force", vim.deepcopy(view), { isReadOnly = true, worktreeStatus = { isDirty = true, ahead = 1, behind = 0 } })
    assert(panel.build_counts_text(readonly_dirty_view) == "[read-only] · dirty · ↑1 ↓0 · viewed 1/3 · threads 2 · drafts 1")
end

local function test_file_modified_and_thread_badges(context)
    local panel, highlighted = require("ava-review.render.panel"), context.highlighted
    assert(panel.build_threads_badge_from_file({ threads = 2, localThreads = 0 }) == "[2]")
    assert(panel.build_threads_badge_from_file({ threads = 3, localThreads = 1 }) == "[2 · 1L]")
    assert(panel.build_threads_badge_from_file({ threads = 1, localThreads = 1 }) == "[1L]")
    assert(panel.build_threads_badge_from_file({ threads = 0, localThreads = 0 }) == nil)

    local badges_built = panel.build({
        pr = { number = 7, title = "Fix the widget" },
        files = {
            { path = "src/a.rs", additions = 12, deletions = 3, viewed = "VIEWED", isModified = true, threads = 3, localThreads = 1 },
            { path = "src/b.rs", additions = 1, deletions = 0, viewed = "UNVIEWED", isModified = false, threads = 1, localThreads = 1 },
            { path = "src/c.rs", additions = 4, deletions = 4, viewed = "UNVIEWED", isModified = false, threads = 2, localThreads = 0 },
            { path = "src/d.rs", additions = 0, deletions = 1, viewed = "UNVIEWED", isModified = false, threads = 0, localThreads = 0 },
        },
        tree = {
            { depth = 0, name = "src" },
            { depth = 1, name = "a.rs", file = 0 },
            { depth = 1, name = "b.rs", file = 1 },
            { depth = 1, name = "c.rs", file = 2 },
            { depth = 1, name = "d.rs", file = 3 },
        },
        sync = { state = "synced", at = 100 },
    }, 110)

    assert(badges_built.lines[11] == "  ✓ ✎ a.rs  +12 -3 [2 · 1L]" and badges_built.lines[12] == "    b.rs  +1 -0 [1L]")
    assert(badges_built.lines[13] == "    c.rs  +4 -4 [2]" and badges_built.lines[14] == "    d.rs  +0 -1")
    assert(vim.deep_equal(highlighted(badges_built, "AvaReviewModified"), { "✎" }))
    assert(vim.deep_equal(highlighted(badges_built, "AvaReviewAdded"), { "+12", "+1", "+4", "+0" }))
    assert(vim.deep_equal(highlighted(badges_built, "AvaReviewRemoved"), { "-3", "-0", "-4", "-1" }))

    local modified_spans = vim.tbl_filter(function(highlight) return highlight.group == "AvaReviewModified" end, badges_built.highlights)
    assert(#modified_spans == 1 and modified_spans[1].line == 10 and modified_spans[1].col_start == 6 and modified_spans[1].col_end == 9)
end

return function(context)
    local built = test_age_and_default_panel_build(context)
    test_default_highlights_and_comment_mode_pills(context, built)
    test_progress_bar_counts_and_clamping(context)
    test_counts_text_and_sync_errors(context)
    test_worktree_and_readonly_badges(context)
    test_file_modified_and_thread_badges(context)
end

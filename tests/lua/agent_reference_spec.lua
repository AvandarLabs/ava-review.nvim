-- Specs for pure visual/range Markdown code-reference formatting and capture.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local reference = require("ava-review.agent.reference")

local function test_build_reference_link_formats_sorts_escapes_and_validates()
    assert(
        reference.build_reference_link("/tmp/a.lua", 10, 10) == "[a.lua:10](/tmp/a.lua:10)",
        "single line omits range suffix"
    )
    assert(
        reference.build_reference_link("/tmp/a.lua", 10) == "[a.lua:10](/tmp/a.lua:10)",
        "nil last_line defaults to first_line"
    )
    assert(
        reference.build_reference_link("/tmp/a.lua", 10, 20) == "[a.lua:10-20](/tmp/a.lua:10-20)",
        "multi-line uses hyphen span"
    )
    assert(
        reference.build_reference_link("/tmp/a.lua", 20, 10) == "[a.lua:10-20](/tmp/a.lua:10-20)",
        "reversed range sorts ascending"
    )
    assert(
        reference.build_reference_link("/tmp/foo[1].lua", 3, 3) == "[foo\\[1\\].lua:3](/tmp/foo[1].lua:3)",
        "escapes square brackets in label"
    )
    assert(
        reference.build_reference_link("/tmp/my dir/a (1).lua", 2, 2)
            == "[a (1).lua:2](/tmp/my%20dir/a%20%281%29.lua:2)",
        "percent-encodes spaces and parentheses in target"
    )
    assert(
        reference.build_reference_link("/tmp/tab\tfile.lua", 5, 6)
            == "[tab\tfile.lua:5-6](/tmp/tab%09file.lua:5-6)",
        "percent-encodes tab in target"
    )
    assert(reference.build_reference_link("", 1, 2) == nil, "empty path returns nil")
    assert(reference.build_reference_link(nil, 1, 2) == nil, "nil path returns nil")
    assert(reference.build_reference_link("/tmp/a.lua", nil, 2) == nil, "nil first_line returns nil")
end

local function test_build_insertion_text_prepends_space_only_when_appending()
    local link = "[a.lua:10](/tmp/a.lua:10)"
    assert(reference.build_insertion_text(link, false) == link, "fresh agent receives bare link")
    assert(reference.build_insertion_text(link, true) == " " .. link, "live agent receives leading space")
end

local function test_build_stream_references_groups_contiguous_files_and_skips_headers()
    local targets = {
        [1] = { path = "src/a.lua" },
        [2] = { path = "src/a.lua", line = 5 },
        [3] = { path = "src/a.lua", line = 6 },
        [4] = { path = "src/a.lua", line = 8 },
        [5] = nil,
        [6] = { path = "src/b.lua", line = 12 },
        [7] = { path = "src/b.lua", line = 14 },
    }
    local multi_file = reference.build_stream_references("/repo", targets, 1, 7)
    assert(
        multi_file == "[a.lua:5-8](/repo/src/a.lua:5-8) [b.lua:12-14](/repo/src/b.lua:12-14)",
        "groups contiguous file rows across stream selection: " .. tostring(multi_file)
    )
    local reversed = reference.build_stream_references("/repo", targets, 7, 2)
    assert(
        reversed == "[a.lua:5-8](/repo/src/a.lua:5-8) [b.lua:12-14](/repo/src/b.lua:12-14)",
        "reversed stream bounds produce same links: " .. tostring(reversed)
    )
    assert(reference.build_stream_references("/repo", targets, 1, 1) == nil, "header-only row returns nil")
    assert(reference.build_stream_references("/repo", targets, 5, 5) == nil, "gap row returns nil")
    assert(reference.build_stream_references("/repo", nil, 1, 3) == nil, "nil targets returns nil")
end

local function create_stream_target_fixture(worktree)
    return {
        worktree = worktree,
        stream = {
            buffers = { main = 10, left = 11 },
            layout = {
                targets = {
                    [2] = { path = "src/app.lua", line = 7 },
                    [3] = { path = "src/app.lua", line = 9 },
                },
            },
        },
    }
end

local function test_build_from_selection_formats_real_file_base_and_stream_buffers()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    local real_file = vim.fs.normalize(worktree .. "/src/app.lua")
    vim.fn.writefile({ "one", "two", "three" }, real_file)

    local real_link = reference.build_from_selection(nil, { buf = 1, line1 = 2, line2 = 3, bufname = real_file, buftype = "" })
    assert(real_link == ("[app.lua:2-3](%s:2-3)"):format(real_file), "real file link: " .. tostring(real_link))

    local base_link = reference.build_from_selection({ worktree = worktree }, {
        buf = 2,
        line1 = 4,
        line2 = 4,
        bufname = "ava-review://base/7/src/app.lua",
        buftype = "nofile",
        base_path = "src/app.lua",
    })
    assert(base_link == ("[app.lua:4](%s:4)"):format(real_file), "base diff link: " .. tostring(base_link))

    local stream_target = create_stream_target_fixture(worktree)
    local main_stream_link = reference.build_from_selection(
        stream_target,
        { buf = 10, line1 = 2, line2 = 3, bufname = "ava-review://stream/7", buftype = "nofile" }
    )
    assert(main_stream_link == ("[app.lua:7-9](%s:7-9)"):format(real_file), "stream main link: " .. tostring(main_stream_link))

    local left_stream_link = reference.build_from_selection(
        stream_target,
        { buf = 11, line1 = 2, line2 = 2, bufname = "ava-review://stream/7/base", buftype = "nofile" }
    )
    assert(left_stream_link == ("[app.lua:7](%s:7)"):format(real_file), "stream left link: " .. tostring(left_stream_link))
    vim.fn.delete(worktree, "rf")
end

local function test_build_from_selection_returns_nil_for_scratch_terminal_and_panel_buffers()
    local stream_target = create_stream_target_fixture("/repo")
    assert(reference.build_from_selection(nil, { buf = 3, line1 = 1, line2 = 1, bufname = "", buftype = "" }) == nil, "unnamed buffer rejected")
    assert(reference.build_from_selection(nil, { buf = 4, line1 = 1, line2 = 1, bufname = "/tmp/x", buftype = "nofile" }) == nil, "nofile buffer rejected")
    assert(reference.build_from_selection(nil, { buf = 5, line1 = 1, line2 = 1, bufname = "term://sh", buftype = "terminal" }) == nil, "terminal buffer rejected")
    assert(reference.build_from_selection(stream_target, { buf = 6, line1 = 1, line2 = 1, bufname = "ava-review://panel/7", buftype = "" }) == nil, "non-stream ava-review URI rejected")
end

local function test_capture_visual_and_range_selection_reads_bounds_and_exits_visual_mode()
    local file_path = vim.fn.tempname() .. ".lua"
    vim.fn.writefile({ "l1", "l2", "l3", "l4", "l5" }, file_path)
    vim.cmd("edit " .. vim.fn.fnameescape(file_path))
    local buffer_id = vim.api.nvim_get_current_buf()

    assert(reference.capture_visual_selection() == nil, "normal mode returns nil")

    local captured = nil
    vim.keymap.set("x", "<F9>", function()
        captured = reference.capture_visual_selection()
    end, { buffer = buffer_id })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("Vjj<F9>", true, false, true), "xt", false)
    assert(captured ~= nil, "visual mode captured selection")
    assert(captured.buf == buffer_id and captured.line1 == 2 and captured.line2 == 4, "captured sorted visual lines: " .. vim.inspect(captured))
    assert(
        captured.buftype == ""
            and (vim.uv.fs_realpath(captured.bufname) or vim.fs.normalize(captured.bufname))
                == (vim.uv.fs_realpath(file_path) or vim.fs.normalize(file_path)),
        "captured buffer metadata: " .. tostring(captured.bufname) .. " vs " .. tostring(file_path)
    )
    assert(vim.fn.mode(1) == "n", "exited visual mode back to Normal: " .. vim.fn.mode(1))

    local ranged = reference.capture_range_selection(5, 3)
    assert(ranged ~= nil and ranged.buf == buffer_id and ranged.line1 == 3 and ranged.line2 == 5, "capture_range_selection sorts lines")
    assert(reference.capture_range_selection(nil, 3) == nil, "capture_range_selection rejects nil bounds")

    vim.fn.delete(file_path)
end

test_build_reference_link_formats_sorts_escapes_and_validates()
test_build_insertion_text_prepends_space_only_when_appending()
test_build_stream_references_groups_contiguous_files_and_skips_headers()
test_build_from_selection_formats_real_file_base_and_stream_buffers()
test_build_from_selection_returns_nil_for_scratch_terminal_and_panel_buffers()
test_capture_visual_and_range_selection_reads_bounds_and_exits_visual_mode()

print("agent_reference_spec: ok")

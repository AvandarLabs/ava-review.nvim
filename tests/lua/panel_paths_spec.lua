local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local panel_paths = require("ava-review.views.panel_paths")

local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree .. "/src/api", "p")
vim.fn.mkdir(worktree .. "/docs/x", "p")

local outside_directory = vim.fn.tempname()
vim.fn.mkdir(outside_directory, "p")
vim.uv.fs_symlink(outside_directory, worktree .. "/escape_link")

-- create_rename_context_from_row
local file_context = panel_paths.create_rename_context_from_row(worktree, { kind = "file", path = "src/api/foo.ts" })
assert(file_context.mode == "rename", "rename mode expected")
assert(file_context.worktree == worktree, "worktree preserved")
assert(file_context.current_dir == "src/api", "file parent dir")
assert(file_context.target_path == "src/api/foo.ts", "file target path")
assert(file_context.initial_text == "foo.ts", "file initial text is basename")
assert(file_context.is_directory == false, "file is not directory")

local root_file_context = panel_paths.create_rename_context_from_row(worktree, { kind = "file", path = "README.md" })
assert(root_file_context.current_dir == "", "root file has empty current_dir")
assert(root_file_context.initial_text == "README.md", "root file initial text")

local joined_directory_context = panel_paths.create_rename_context_from_row(worktree, { kind = "dir", path = "docs/x" })
assert(joined_directory_context.current_dir == "docs", "joined lone-child dir parent is docs")
assert(joined_directory_context.target_path == "docs/x", "joined lone-child target is docs/x")
assert(joined_directory_context.initial_text == "x", "joined lone-child initial text is x")
assert(joined_directory_context.is_directory == true, "joined dir is_directory")

local top_directory_context = panel_paths.create_rename_context_from_row(worktree, { kind = "dir", path = "src" })
assert(top_directory_context.current_dir == "", "top-level dir has empty current_dir")
assert(top_directory_context.initial_text == "src", "top-level dir initial text")
assert(top_directory_context.is_directory == true, "top-level dir is_directory")

-- create_create_context_from_row
local create_from_directory = panel_paths.create_create_context_from_row(worktree, { kind = "dir", path = "src/api" })
assert(create_from_directory.mode == "create", "create mode expected")
assert(create_from_directory.current_dir == "src/api", "create under dir uses dir path")

local create_from_file = panel_paths.create_create_context_from_row(worktree, { kind = "file", path = "src/api/foo.ts" })
assert(create_from_file.current_dir == "src/api", "create under file uses parent dir")

local create_from_root_file = panel_paths.create_create_context_from_row(worktree, { kind = "file", path = "README.md" })
assert(create_from_root_file.current_dir == "", "create under root file uses empty current_dir")

local create_from_conversation = panel_paths.create_create_context_from_row(worktree, { kind = "conversation" })
assert(create_from_conversation.current_dir == "", "create under conversation uses worktree root")

-- parse_input_from_context: plain filename in current_dir
local plain_result = panel_paths.parse_input_from_context("helper.ts", {
    mode = "create",
    worktree = worktree,
    current_dir = "src/api",
})
assert(plain_result.ok == true, "plain filename should succeed")
assert(plain_result.mode == "same_dir", "plain filename mode is same_dir")
assert(plain_result.relative_path == "src/api/helper.ts", "plain filename resolves in current_dir")
assert(plain_result.absolute_path == worktree .. "/src/api/helper.ts", "plain filename absolute_path")
assert(plain_result.is_directory == false, "plain filename is not directory")
assert(plain_result.hint:find("src/api/helper.ts", 1, true) ~= nil, "plain filename hint previews target")

-- parse_input_from_context: path with slash -> project_root
local root_relative_result = panel_paths.parse_input_from_context("some/new/path/module.ts", {
    mode = "rename",
    worktree = worktree,
    current_dir = "src/api",
    target_path = "src/api/foo.ts",
    is_directory = false,
})
assert(root_relative_result.ok == true, "slash path should succeed")
assert(root_relative_result.mode == "project_root", "slash path mode is project_root")
assert(root_relative_result.relative_path == "some/new/path/module.ts", "slash path resolves from project root")
assert(root_relative_result.hint:find("Path is relative to project root", 1, true) ~= nil, "project_root hint mentions project root")

-- parse_input_from_context: ../ relative to current_dir
local parent_relative_result = panel_paths.parse_input_from_context("../shared/util.ts", {
    mode = "rename",
    worktree = worktree,
    current_dir = "src/api",
    target_path = "src/api/foo.ts",
    is_directory = false,
})
assert(parent_relative_result.ok == true, "../ path should succeed")
assert(parent_relative_result.mode == "current_dir", "../ path mode is current_dir")
assert(parent_relative_result.relative_path == "src/shared/util.ts", "../ path resolves from current_dir")
assert(parent_relative_result.hint:find("Path is relative to current directory", 1, true) ~= nil, "current_dir hint mentions current directory")

-- parse_input_from_context: ./ relative to current_dir
local dot_relative_result = panel_paths.parse_input_from_context("./local.ts", {
    mode = "create",
    worktree = worktree,
    current_dir = "src/api",
})
assert(dot_relative_result.ok == true, "./ path should succeed")
assert(dot_relative_result.mode == "current_dir", "./ path mode is current_dir")
assert(dot_relative_result.relative_path == "src/api/local.ts", "./ path resolves from current_dir")

-- parse_input_from_context: create trailing slash -> directory
local directory_create_result = panel_paths.parse_input_from_context("src/newdir/", {
    mode = "create",
    worktree = worktree,
    current_dir = "src/api",
})
assert(directory_create_result.ok == true, "trailing slash dir create should succeed")
assert(directory_create_result.is_directory == true, "trailing slash marks is_directory")
assert(directory_create_result.relative_path == "src/newdir", "trailing slash stripped from relative_path")
assert(directory_create_result.mode == "project_root", "src/newdir/ uses project_root mode")

local child_directory_result = panel_paths.parse_input_from_context("sub/", {
    mode = "create",
    worktree = worktree,
    current_dir = "src/api",
})
assert(child_directory_result.ok == true, "plain trailing slash dir create should succeed")
assert(child_directory_result.is_directory == true, "plain trailing slash marks is_directory")
assert(child_directory_result.mode == "same_dir", "plain trailing slash uses same_dir mode")
assert(child_directory_result.relative_path == "src/api/sub", "plain trailing slash creates child dir")

-- parse_input_from_context: rename trailing slash on directory vs file
local directory_rename_slash_result = panel_paths.parse_input_from_context("src/v2/api/", {
    mode = "rename",
    worktree = worktree,
    current_dir = "src",
    target_path = "src/api",
    is_directory = true,
})
assert(directory_rename_slash_result.ok == true, "trailing slash allowed when renaming a directory")
assert(directory_rename_slash_result.relative_path == "src/v2/api", "trailing slash stripped on dir rename")
assert(directory_rename_slash_result.is_directory == true, "dir rename keeps is_directory = true")

local file_rename_slash = panel_paths.parse_input_from_context("bar.ts/", {
    mode = "rename",
    worktree = worktree,
    current_dir = "src/api",
    target_path = "src/api/foo.ts",
    is_directory = false,
})
assert(file_rename_slash.ok == false, "trailing slash rejected when renaming a file")

-- Rejections: escaping worktree, leading /, .git, empty, ".", "..", control chars
local escape_result = panel_paths.parse_input_from_context("../../../etc/passwd", {
    mode = "create",
    worktree = worktree,
    current_dir = "src/api",
})
assert(escape_result.ok == false, "escaping worktree via .. must fail")
assert(escape_result.error:find("escapes", 1, true) ~= nil, "escape error mentions escaping worktree")

local leading_slash_result = panel_paths.parse_input_from_context("/etc/passwd", {
    mode = "create",
    worktree = worktree,
    current_dir = "src/api",
})
assert(leading_slash_result.ok == false, "leading slash must fail")

local git_result = panel_paths.parse_input_from_context(".git/config", {
    mode = "create",
    worktree = worktree,
    current_dir = "",
})
assert(git_result.ok == false, ".git/config must fail")

local nested_git_result = panel_paths.parse_input_from_context("src/.git/hooks", {
    mode = "create",
    worktree = worktree,
    current_dir = "",
})
assert(nested_git_result.ok == false, "nested .git component must fail")

local empty_result = panel_paths.parse_input_from_context("   ", {
    mode = "create",
    worktree = worktree,
    current_dir = "src",
})
assert(empty_result.ok == false, "empty input must fail")

local dot_result = panel_paths.parse_input_from_context(".", {
    mode = "create",
    worktree = worktree,
    current_dir = "src",
})
assert(dot_result.ok == false, "dot input must fail")

local dotdot_result = panel_paths.parse_input_from_context("..", {
    mode = "create",
    worktree = worktree,
    current_dir = "src",
})
assert(dotdot_result.ok == false, "dotdot input must fail")

local newline_result = panel_paths.parse_input_from_context("foo\nbar.ts", {
    mode = "create",
    worktree = worktree,
    current_dir = "src",
})
assert(newline_result.ok == false, "newline in path must fail")

-- Rejection: renaming a directory into itself
local into_self_result = panel_paths.parse_input_from_context("src/api/sub", {
    mode = "rename",
    worktree = worktree,
    current_dir = "src",
    target_path = "src/api",
    is_directory = true,
})
assert(into_self_result.ok == false, "renaming directory into itself must fail")

local into_self_relative_result = panel_paths.parse_input_from_context("./api/sub", {
    mode = "rename",
    worktree = worktree,
    current_dir = "src",
    target_path = "src/api",
    is_directory = true,
})
assert(into_self_relative_result.ok == false, "renaming directory into itself via ./ must fail")

-- Rejection: no-op same path
local noop_result = panel_paths.parse_input_from_context("foo.ts", {
    mode = "rename",
    worktree = worktree,
    current_dir = "src/api",
    target_path = "src/api/foo.ts",
    is_directory = false,
})
assert(noop_result.ok == false, "no-op same path must fail")

-- Rejection: symlink escaping worktree
local symlink_escape_result = panel_paths.parse_input_from_context("escape_link/evil.ts", {
    mode = "create",
    worktree = worktree,
    current_dir = "",
})
assert(symlink_escape_result.ok == false, "symlink escaping worktree must fail")

vim.fn.delete(worktree, "rf")
vim.fn.delete(outside_directory, "rf")

print("panel_paths_spec: ok")

-- Pure rendering of GitHub comment bodies, re-exported from its parts:
--
-- - `decode_entities(text)` and `render_body(body)` (`body.lua`): HTML and
--   Markdown images become readable text.
-- - `close_unterminated_blocks(lines)` (`block_state.lua`): a body's unclosed
--   code fence or raw HTML block is closed so it never swallows the Markdown
--   after it.
-- - `strip_unused_link_definitions(lines)` (`link_definitions.lua`): link
--   reference definitions no link in the body uses are dropped (`render_body`
--   applies it).
-- - `separate_tables(lines)` (`tables.lua`): a blank line before a table that
--   follows a non-blank line.
-- - `reflow_markdown_lines(lines, width)` (`reflow.lua`): long lines become
--   soft line breaks.
local block_state = require("jpr.render.comment_text.block_state")
local body = require("jpr.render.comment_text.body")
local link_definitions = require("jpr.render.comment_text.link_definitions")
local reflow = require("jpr.render.comment_text.reflow")
local tables = require("jpr.render.comment_text.tables")

local M = {}

M.decode_entities = body.decode_entities
M.render_body = body.render_body
M.close_unterminated_blocks = block_state.close_unterminated_blocks
M.strip_unused_link_definitions = link_definitions.strip_unused_link_definitions
M.separate_tables = tables.separate_tables
M.reflow_markdown_lines = reflow.reflow_markdown_lines

return M

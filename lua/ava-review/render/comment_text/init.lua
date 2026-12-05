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
local block_state = require("ava-review.render.comment_text.block_state")
local body = require("ava-review.render.comment_text.body")
local link_definitions = require("ava-review.render.comment_text.link_definitions")

local M = {}

M.decode_entities = body.decode_entities
M.render_body = body.render_body
M.close_unterminated_blocks = block_state.close_unterminated_blocks
M.strip_unused_link_definitions = link_definitions.strip_unused_link_definitions

return M

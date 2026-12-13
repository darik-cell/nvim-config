-- No plugin setup or terminal state is required to edit Markdown.
local root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
vim.opt.runtimepath:prepend(root .. "/.config/nvim")
local markdown = require("config.markdown")
for _, name in ipairs({ "prompts", "scratch", "terminals", "workspace", "live_preview" }) do
  assert(not package.loaded["config." .. name], "Markdown loaded " .. name)
end
vim.bo.filetype = "markdown"
vim.api.nvim_buf_set_lines(0, 0, -1, false, {
  "# Hello", "# Hello", "```lua", "# Not a heading", "```", "[ref](#he)", "```",
})
vim.api.nvim_win_set_cursor(0, { 6, 9 })
assert(markdown.complete_anchor(1, "") == 7)
local items = markdown.complete_anchor(0, "he")
assert(#items == 2 and items[1].word == "hello" and items[2].word == "hello-1")
vim.api.nvim_win_set_cursor(0, { 7, 0 })
markdown.maybe_expand_current_fenced_block(vim.api.nvim_get_current_buf())
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(0, 6, -1, false), { "```", "", "```" }))
assert(markdown.handle_backtick() == "`")
print("PASS: standalone Markdown anchors and fenced blocks")

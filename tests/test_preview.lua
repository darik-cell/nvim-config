-- Run: nvim --headless -u NONE -i NONE -l tests/test_preview.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local lazy = vim.fs.dirname(vim.env.LIVE_PREVIEW_TEST_PLUGIN or (vim.fn.stdpath("data") .. "/lazy/live-preview.nvim"))
vim.opt.runtimepath:prepend(root .. "/.config/nvim")
for _, plugin in ipairs({ "neo-tree.nvim", "nui.nvim", "plenary.nvim", "nvim-web-devicons" }) do
  vim.opt.runtimepath:append(lazy .. "/" .. plugin)
end
vim.g.mapleader = " "
require("config.options") -- include the Russian keyboard layout
vim.opt.swapfile = false
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
vim.api.nvim_set_current_dir(dir)
local md, long, html, txt, folder = "note.md", "target Заметка.markdown", "Страница 1.html", "other.txt", "folder.md"
local pdf, doc, jpg, zip = "Отчёт $HOME (1).PDF", "report.docx", "photo.jpg", "archive.zip"
for _, name in ipairs({ md, long, html, txt, pdf, doc, jpg, zip }) do
  vim.fn.writefile({ name }, name)
end
vim.fn.mkdir(folder)
vim.fn.mkdir(".hidden-dir")
vim.fn.writefile({}, ".hidden.md")

vim.cmd("runtime plugin/neo-tree.lua")
for _, spec in ipairs(require("plugins")) do
  if spec[1] == "nvim-neo-tree/neo-tree.nvim" then spec.config() end
end
require("config.keymaps")
require("config.autocmds")

local calls, warnings = {}, {}
local function unexpected_viewer() error("unexpected external viewer") end
vim.fn.jobstart = unexpected_viewer
vim.ui.open = unexpected_viewer
vim.api.nvim_create_user_command("LivePreview", function(opts)
  calls[#calls + 1] = opts.fargs
end, { nargs = "*" })
local notify = vim.notify
vim.notify = function(msg, level, opts)
  if level == vim.log.levels.WARN then table.insert(warnings, msg) else notify(msg, level, opts) end
end
local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end
local editor = vim.api.nvim_get_current_win()
local function preview(name, tree)
  local buf = vim.api.nvim_win_get_buf(editor)
  local scope = tree and 1 or 0
  assert(vim.fn.maparg(" m", "n", false, true).buffer == scope, "wrong m scope")
  assert(vim.tbl_isempty(vim.fn.maparg(" M", "n", false, true)), "unexpected <Space>M binding")
  calls, warnings = {}, {}
  vim.v.errmsg = ""
  press(" m")
  assert(vim.v.errmsg == "", vim.v.errmsg)
  if name then
    assert(vim.deep_equal(calls, { { "start", dir .. "/" .. name } }), vim.inspect(calls))
  else
    assert(#calls == 0 and #warnings == 1, "expected rejection")
  end
  assert(vim.api.nvim_win_get_buf(editor) == buf, "preview replaced editor buffer")
end
for _, name in ipairs({ txt, long, html, md }) do
  vim.cmd.edit(vim.fn.fnameescape(name))
  preview(name ~= txt and name)
end

local manager = require("neo-tree.sources.manager")
local renderer = require("neo-tree.ui.renderer")
local function open_tree()
  press(" j")
  local state = manager.get_state("filesystem")
  assert(vim.wait(3000, function()
    return vim.bo.filetype == "neo-tree" and state.tree and state.tree.bufnr == vim.api.nvim_get_current_buf()
      and state.tree:get_node(dir .. "/" .. long) ~= nil
  end), "tree did not open")
  return state
end
local state = open_tree()
local function check_hidden(visible)
  assert(vim.wait(2000, function()
    local text = table.concat(vim.api.nvim_buf_get_lines(state.tree.bufnr, 0, -1, false), "\n")
    return text:find(txt, 1, true) and (text:find(".hidden.md", 1, true) ~= nil) == visible
      and (text:find(".hidden-dir", 1, true) ~= nil) == visible
  end), "expected dotfile and directory visible: " .. tostring(visible))
end
check_hidden(true)
press("H")
check_hidden(false)
vim.api.nvim_feedkeys("Р", "mxt", false) -- typed Shift+H in the Russian layout
check_hidden(true)
for _, name in ipairs({ folder, txt, md, long, html }) do
  renderer.focus_node(state, dir .. "/" .. name)
  assert(state.tree:get_node().path == dir .. "/" .. name, "could not focus " .. name)
  preview(name ~= folder and name ~= txt and name, true)
end
press("g/")
assert(vim.wait(2000, function() return vim.bo.buftype == "prompt" end), "no fuzzy finder")
vim.api.nvim_set_current_line(vim.api.nvim_get_current_line() .. "target")
assert(vim.wait(3000, function()
  return state.search_pattern == "target" and state.tree:get_node(dir .. "/" .. long)
    and not state.tree:get_node(dir .. "/" .. md)
end), "search did not narrow the tree")
press("<S-CR>") -- Return to the filtered tree without opening a file.
preview(long, true)
press("<C-x>")
assert(vim.wait(3000, function()
  return not state.search_pattern and state.tree:get_node(dir .. "/" .. html)
end), "filter was not cleared")
renderer.focus_node(state, dir .. "/" .. html)
preview(html, true)
press("q")
assert(vim.api.nvim_get_current_win() == editor)
preview(md)
state = open_tree()
renderer.focus_node(state, dir .. "/" .. long)
preview(long, true)
print("Preview mappings: buffer, Neo-tree, fuzzy search and re-entry OK")

-- Intercept the desktop launcher, not the tree's key handlers.
local launches, exit = {}, nil
vim.fn.jobstart = function(argv, opts)
  launches[#launches + 1] = argv
  exit = opts.on_exit
  return 42
end
local original = vim.api.nvim_win_get_buf(editor)
local function check_launch(name)
  assert(vim.deep_equal(launches, { { "xdg-open", dir .. "/" .. name } }), name .. ": " .. vim.inspect(launches) .. " " .. vim.v.errmsg)
  assert(vim.api.nvim_win_get_buf(editor) == original and vim.bo.filetype == "neo-tree")
  launches = {}
end
for _, name in ipairs({ pdf, doc, zip }) do
  assert(renderer.focus_node(state, dir .. "/" .. name), "cannot focus " .. name)
  assert(state.tree:get_node().path == dir .. "/" .. name, "wrong focus: " .. name)
  press(name == doc and "o" or "<CR>")
  check_launch(name)
end
exit(42, 1)
assert(#warnings == 1 and warnings[1]:find(zip, 1, true), "missing launcher failure warning")
press("g/")
assert(vim.wait(2000, function() return vim.bo.buftype == "prompt" end))
vim.api.nvim_set_current_line(vim.api.nvim_get_current_line() .. "photo")
assert(vim.wait(3000, function()
  return state.search_pattern == "photo" and state.tree:get_node(dir .. "/" .. jpg)
    and not state.tree:get_node(dir .. "/" .. md)
end))
press("<CR>")
assert(vim.wait(3000, function() return #launches > 0 and vim.bo.filetype == "neo-tree" end))
check_launch(jpg)
assert(vim.wait(3000, function() return state.tree:get_node(dir .. "/" .. txt) ~= nil end))
renderer.focus_node(state, dir .. "/" .. txt)
press("<CR>")
assert(#launches == 0 and vim.api.nvim_buf_get_name(0) == dir .. "/" .. txt, "text should open in Neovim")
print("Desktop opener: Enter, o, fuzzy search, failed launcher and plain text OK")

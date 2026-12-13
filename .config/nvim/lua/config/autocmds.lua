local markdown = require("config.markdown")
local workspace = require("config.workspace")

local group = vim.api.nvim_create_augroup("nvim-alt", { clear = true })

local function refresh_markdown_link_style()
  for _, capture in ipairs({ "@markup.link", "@markup.link.label", "@markup.link.url" }) do
    vim.api.nvim_set_hl(0, capture .. ".markdown_inline", { fg = "#51afef", underline = true })
  end
end

refresh_markdown_link_style()

-- Run before recovery queues its snapshot. Resolve attention at call time so
-- reloading the notification module does not change the order of cleanup.
vim.api.nvim_create_autocmd("TabClosed", {
  group = group,
  callback = function()
    for _, tab in ipairs(workspace.closed_tabs()) do
      require("config.attention").cleanup_tab(tab)
      require("config.terminals").cleanup_tab(tab)
      require("config.scratch").release(workspace.find_state(tab))
      workspace.forget_tab(tab)
    end
  end,
})

local function restore_regular_window_state()
  if vim.bo.buftype ~= "" then
    return
  end

  if vim.bo.filetype == "neo-tree" or vim.bo.filetype == "neo-tree-popup" then
    return
  end

  vim.wo.number = true
  vim.wo.relativenumber = true
  vim.wo.signcolumn = "yes"
  vim.wo.winfixheight = false
end

local function restore_markdown_window_state(win)
  win = win or vim.api.nvim_get_current_win()
  if vim.bo[vim.api.nvim_win_get_buf(win)].filetype ~= "markdown" then
    return
  end

  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].spell = false
  vim.wo[win].conceallevel = 2
end

local function remember_regular_file_window()
  if vim.api.nvim_win_get_config(0).relative ~= "" then
    return
  end

  if vim.bo.buftype ~= "" then
    return
  end

  if vim.bo.filetype == "neo-tree" or vim.bo.filetype == "neo-tree-popup" then
    return
  end

  workspace.state().last_file_win = vim.api.nvim_get_current_win()
end

local function autosave_buffer(bufnr)
  if vim.g.nvim_session_restoring then
    return
  end

  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  if vim.bo[bufnr].buftype ~= "" then
    return
  end

  if not vim.bo[bufnr].modifiable or vim.bo[bufnr].readonly then
    return
  end

  if vim.api.nvim_buf_get_name(bufnr) == "" or not vim.bo[bufnr].modified then
    return
  end

  vim.api.nvim_buf_call(bufnr, function()
    pcall(vim.cmd, "silent update")
  end)
end

vim.api.nvim_create_autocmd({ "TabEnter", "DirChanged" }, {
  group = group,
  callback = function()
    vim.cmd.redrawtabline()
  end,
})

vim.api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = function()
    require("config.terminals").refresh_panel_style()
    refresh_markdown_link_style()
  end,
})

vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
  group = group,
  callback = function()
    restore_regular_window_state()
    restore_markdown_window_state()
    remember_regular_file_window()
  end,
})

vim.api.nvim_create_autocmd("WinLeave", {
  group = group,
  callback = require("config.prompts").remember_terminal_mode,
})

vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged", "FocusLost", "BufLeave" }, {
  group = group,
  callback = function(args)
    autosave_buffer(args.buf)
  end,
})

vim.api.nvim_create_autocmd("TextChangedI", {
  group = group,
  callback = function(args)
    if vim.bo[args.buf].filetype ~= "markdown" then
      return
    end

    markdown.maybe_expand_current_fenced_block(args.buf)
  end,
})

vim.api.nvim_create_autocmd("TextYankPost", {
  group = group,
  callback = function()
    vim.highlight.on_yank({
      higroup = "IncSearch",
      timeout = 150,
    })
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "markdown",
  callback = function(args)
    vim.bo[args.buf].textwidth = 0
    for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
      restore_markdown_window_state(win)
    end
    vim.bo[args.buf].omnifunc = "v:lua.require'config.markdown'.complete_anchor"
    vim.opt_local.formatoptions:append({ "n" })
    vim.keymap.set("i", "#", markdown.handle_heading_anchor_trigger, {
      buffer = args.buf,
      expr = true,
      replace_keycodes = false,
      silent = true,
      desc = "Trigger markdown heading anchor completion",
    })
    vim.keymap.set("i", "`", markdown.handle_backtick, {
      buffer = args.buf,
      expr = true,
      replace_keycodes = false,
      silent = true,
      desc = "Insert markdown backticks or fenced block",
    })
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  callback = function()
    pcall(vim.treesitter.start)
    pcall(function()
      vim.bo.indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
    end)
  end,
})

vim.api.nvim_create_autocmd("TermOpen", {
  group = group,
  pattern = "term://*",
  callback = function()
    require("config.terminals").on_term_open()
  end,
})

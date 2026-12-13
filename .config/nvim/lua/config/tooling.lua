local M = {}

M.treesitter = {
  "bash",
  "css",
  "diff",
  "html",
  "javascript",
  "json",
  "json5",
  "lua",
  "markdown",
  "markdown_inline",
  "query",
  "toml",
  "typescript",
  "vim",
  "vimdoc",
  "yaml",
}

function M.install_treesitter(opts)
  if vim.g.configs_verify == true then
    return
  end
  opts = opts or {}

  local install_opts = vim.deepcopy(opts.install_opts or {})
  local task = require("nvim-treesitter").install(M.treesitter, install_opts)
  if opts.wait then
    return task:wait(opts.timeout or 600000)
  end

  return task
end

return M

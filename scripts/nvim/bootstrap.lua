local function main()
  local tooling = require("config.tooling")
  local installed = tooling.install_treesitter({
    wait = true,
    install_opts = { max_jobs = 4, summary = true },
  })
  if installed ~= true then
    error("Tree-sitter did not install every requested parser")
  end

  local present = {}
  for _, language in ipairs(require("nvim-treesitter").get_installed("parsers")) do
    present[language] = true
  end
  for _, language in ipairs(tooling.treesitter) do
    if not present[language] then
      error("Tree-sitter parser is missing: " .. language)
    end
  end

  print(("NVIM_BOOTSTRAP_OK parsers=%d"):format(#tooling.treesitter))
end

local ok, err = xpcall(main, debug.traceback)
if not ok then
  vim.api.nvim_err_writeln("NVIM_BOOTSTRAP_FAILED\n" .. tostring(err))
  vim.cmd("cquit 1")
end

vim.cmd("quitall!")

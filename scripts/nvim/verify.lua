local function check(condition, message)
  if not condition then
    error(message, 0)
  end
end

local function verify_plugin_lock()
  local lock_path = vim.fs.joinpath(vim.fn.stdpath("config"), "lazy-lock.json")
  local decoded_ok, lock = pcall(vim.json.decode, table.concat(vim.fn.readfile(lock_path), "\n"))
  check(decoded_ok and type(lock) == "table", "lazy-lock.json is not valid JSON")

  local lazy_root = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy")
  local verified = {}
  check(lock["lazy.nvim"], "lazy.nvim is missing from lazy-lock.json")
  for name, entry in pairs(lock) do
    local expected = type(entry) == "table" and entry.commit or nil
    check(type(expected) == "string" and #expected == 40 and expected:match("^%x+$"), "Invalid locked commit: " .. name)
    local plugin = vim.fs.joinpath(lazy_root, name)
    local result = vim.system({ "git", "-C", plugin, "rev-parse", "HEAD" }, { text = true }):wait()
    check(result.code == 0, "Lazy plugin is missing: " .. name)
    check(vim.trim(result.stdout or "") == expected, "Lazy plugin commit mismatch: " .. name)
    verified[name] = assert(vim.uv.fs_realpath(plugin))
  end
  return verified
end

local function verify_active_plugins(verified)
  -- Lazy's spec includes deferred plugins, but not leftovers from older configs.
  local active = require("lazy.core.config").plugins
  for name, plugin in pairs(active) do
    check(verified[name], "Lazy plugin is not locked: " .. name)
    check(vim.uv.fs_realpath(plugin.dir) == verified[name], "Unexpected Lazy plugin path: " .. name)
  end
  for name in pairs(verified) do
    check(active[name], "Locked Lazy plugin is not configured: " .. name)
  end
  return vim.tbl_count(active)
end

local function verify_startup(verified)
  check(vim.g.configs_init_complete == true, "Neovim config did not finish loading: " .. vim.v.errmsg)
  check(vim.v.errmsg == "", "Neovim startup error: " .. vim.v.errmsg)
  check(vim.g.colors_name == "darcula-dark", "darcula-dark colorscheme is not active")

  local plugin_count = verify_active_plugins(verified)
  local tooling = require("config.tooling")
  local treesitter = require("nvim-treesitter")
  -- get_installed would create the parser directory if it were missing.
  local parser_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "site", "parser")
  check(vim.fn.isdirectory(parser_dir) == 1, "Tree-sitter parser directory is missing: " .. parser_dir)
  local parsers = treesitter.get_installed("parsers")
  local parser_set = {}
  for _, language in ipairs(parsers) do
    parser_set[language] = true
  end
  for _, language in ipairs(tooling.treesitter) do
    check(parser_set[language], "Tree-sitter parser is missing: " .. language)
    local ok, loaded = pcall(vim.treesitter.language.add, language)
    check(ok and loaded == true, "Tree-sitter parser cannot be loaded: " .. language)
  end

  check(type(require("config.markdown")) == "table", "config.markdown failed to load")
  check(type(require("config.live_preview")) == "table", "config.live_preview failed to load")
  check(vim.fn.exists(":LivePreview") == 2, ":LivePreview is not available")

  io.stdout:write(("NVIM_VERIFY_OK plugins=%d parsers=%d\n"):format(plugin_count, #tooling.treesitter))
end

local function run_check(fn, ...)
  local ok, result = xpcall(fn, debug.traceback, ...)
  if not ok then
    vim.api.nvim_err_writeln("NVIM_VERIFY_FAILED\n" .. tostring(result))
    vim.cmd("cquit 1")
  end
  return result
end

-- --cmd runs before init.lua: reject wrong revisions before loading their code.
local verified = run_check(verify_plugin_lock)
vim.api.nvim_create_user_command("ConfigsVerify", function()
  run_check(verify_startup, verified)
  vim.cmd("quitall!")
end, {})

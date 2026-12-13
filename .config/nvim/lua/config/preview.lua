local workspace = require("config.workspace")
local M = {}

local function open(path)
  path = path and vim.fn.fnamemodify(path, ":p") or ""
  if not workspace.is_markdown(path) and not path:match("%.html$") then
    vim.notify("Предпросмотр поддерживает файлы .md, .markdown и .html", vim.log.levels.WARN)
    return
  end

  vim.api.nvim_cmd({ cmd = "LivePreview", args = { "start", path } }, {})
end

function M.open_current_buffer()
  open(vim.api.nvim_buf_get_name(0))
end

function M.open_tree_node(state)
  local node = state and state.tree and state.tree:get_node()
  open(node and node.type == "file" and node.path or nil)
end

return M

-- One unnamed Markdown note per tab. Only recovery persists its contents.
local workspace = require("config.workspace")
local api = vim.api
local M = {}

function M.create()
  local buf = api.nvim_create_buf(false, true)
  vim.b[buf].nvim_tab_scratch = true
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  return buf
end

local function editor_window()
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    local opts = vim.bo[api.nvim_win_get_buf(win)]
    if api.nvim_win_get_config(win).relative == "" and opts.buftype ~= "terminal"
      and opts.filetype ~= "neo-tree" and opts.filetype ~= "neo-tree-popup" then
      return win
    end
  end
end

function M.open()
  local st = workspace.state()
  if not st.scratch_bufnr or not api.nvim_buf_is_valid(st.scratch_bufnr) then
    st.scratch_bufnr = M.create()
  end
  if api.nvim_get_mode().mode:sub(1, 1) == "t" then vim.cmd.stopinsert() end
  local win = editor_window()
  if win then api.nvim_set_current_win(win) else vim.cmd("rightbelow vsplit") end
  vim.cmd("hide buffer " .. st.scratch_bufnr)
  st.last_file_win = api.nvim_get_current_win()
  return st.scratch_bufnr
end

function M.release(st)
  local buf = st.scratch_bufnr
  st.scratch_bufnr = nil
  if buf and api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
end

return M

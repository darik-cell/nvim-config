local workspace = require("config.workspace")

local M = {}
local focused = true
local pid = vim.fn.getpid()
local labels = { ready = "Ответ готов", question = "Pi ждёт ввода", error = "Ошибка Pi" }
local kinds = { done = "ready", blocked = "question", error = "error" }

-- Pi's OSC 7501 reports state explicitly. Never decode or display the msg field.
local function pi_status(sequence)
  local payload = sequence:match("^\27%]7501;([^\7\27]+)")
  if payload == "state=clear" then return "clear" end
  if not payload then return end
  local fields = ":" .. payload .. ":"
  if fields:find(":app=pi:", 1, true) then
    return fields:match(":state=(%a+):")
  end
end

local function owner(bufnr)
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    local state = workspace.find_state(tab)
    if state and state.agent_term and state.agent_term.bufnr == bufnr then
      return tab, state
    end
  end
end

local function identifier(tab)
  return ("nvim-attention-%d-%d"):format(pid, tab)
end

local function kitty(sequence)
  if vim.env.KITTY_WINDOW_ID and #vim.api.nvim_list_uis() > 0 then
    vim.api.nvim_ui_send(sequence)
    return true
  end
  return false
end

local function dismiss(tab)
  kitty("\27]99;i=" .. identifier(tab) .. ":p=close;\27\\")
end

local function notify(tab, state, kind)
  local icon = kind == "ready" and "info" or kind
  local sequence = ("\27]99;i=%s:a=focus,report:s=c2lsZW50:n=%s;%s\27\\")
    :format(identifier(tab), vim.base64.encode(icon), labels[kind])
  if kitty(sequence) then
    return
  end

  if vim.fn.executable("notify-send") == 1 then
    local args = { "notify-send", "--app-name=Terminal", "--icon=utilities-terminal", "--print-id" }
    if state.notification_id then
      args[#args + 1] = "--replace-id=" .. state.notification_id
    end
    args[#args + 1] = labels[kind]
    vim.system(args, { text = true }, function(result)
      if result.code == 0 then
        vim.schedule(function()
          if workspace.find_state(tab) == state then state.notification_id = tonumber(result.stdout) end
        end)
      end
    end)
  end
end

function M.status(tab)
  local state = workspace.find_state(tab)
  return state and state.attention
end

function M.cleanup_tab(tab)
  local state = workspace.find_state(tab)
  if state then
    state.attention, state.notification_id = nil, nil
    dismiss(tab)
  end
end

function M.receive(bufnr, sequence)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.b[bufnr].nvim_alt_agent_terminal then
    return
  end
  local status = pi_status(sequence)
  if not status then return end
  local kind = kinds[status]
  if not kind and status ~= "working" and status ~= "idle" and status ~= "clear" then return end
  local tab, state = owner(bufnr)
  if not tab or state.attention == kind then return end
  state.attention = kind
  vim.cmd.redrawtabline()
  if kind then
    notify(tab, state, kind)
  else
    dismiss(tab)
  end
end

function M.acknowledge(bufnr)
  if not focused then
    return
  end
  local tab, state = owner(bufnr)
  if tab and tab == vim.api.nvim_get_current_tabpage() and state.attention then
    state.attention = nil
    dismiss(tab)
    vim.cmd.redrawtabline()
  end
end

function M.activate(sequence)
  local response_pid, tab = sequence:match("^\27%]99;i=nvim%-attention%-(%d+)%-(%d+);")
  tab = tonumber(tab)
  if tonumber(response_pid) ~= pid or not tab or not vim.api.nvim_tabpage_is_valid(tab) then
    return
  end
  local state = workspace.find_state(tab)
  if not state or not state.agent_term or not vim.api.nvim_buf_is_valid(state.agent_term.bufnr) then
    return
  end
  focused = true
  vim.api.nvim_set_current_tabpage(tab)
  require("config.terminals").open_agent()
  M.acknowledge(state.agent_term.bufnr)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("nvim-attention", { clear = true })
  local function highlights()
    vim.api.nvim_set_hl(0, "TabLineReady", { fg = "#a8cc8c", bg = "#3a3a3a", bold = true })
    vim.api.nvim_set_hl(0, "TabLineQuestion", { fg = "#ffc66d", bg = "#3a3a3a", bold = true })
  end
  highlights()
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = highlights })
  vim.api.nvim_create_autocmd("TermRequest", {
    group = group,
    callback = function(ev)
      local sequence = ev.data.sequence
      vim.schedule(function() M.receive(ev.buf, sequence) end)
    end,
  })
  vim.api.nvim_create_autocmd("TermResponse", {
    group = group,
    callback = function(ev)
      local sequence = ev.data.sequence
      vim.schedule(function() M.activate(sequence) end)
    end,
  })
  vim.api.nvim_create_autocmd("FocusLost", { group = group, callback = function() focused = false end })
  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      focused = true
      M.acknowledge(vim.api.nvim_get_current_buf())
    end,
  })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TermEnter" }, {
    group = group,
    callback = function() M.acknowledge(vim.api.nvim_get_current_buf()) end,
  })
  vim.api.nvim_create_autocmd({ "TermClose", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      local tab, state = owner(ev.buf)
      if tab then
        state.attention = nil
        dismiss(tab)
        vim.cmd.redrawtabline()
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        if M.status(tab) then
          dismiss(tab)
        end
      end
    end,
  })
  vim.on_key(function()
    if vim.api.nvim_get_mode().mode == "t" then
      local bufnr = vim.api.nvim_get_current_buf()
      if M.status(vim.api.nvim_get_current_tabpage()) then
        vim.schedule(function() M.acknowledge(bufnr) end)
      end
    end
  end, vim.api.nvim_create_namespace("nvim-attention-keys"))
end

return M

-- Run with: nvim --headless -u NONE -l tests/test_attention.lua
local root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
package.path = root .. "/.config/nvim/lua/?.lua;" .. package.path

local workspace = require("config.workspace")
local attention = require("config.attention")
vim.o.shell = "/bin/sh"
local terminals = require("config.terminals")
vim.env.PI_PROGRAM_STATUS = nil
local tabline = require("config.tabline")
local output, jobs = {}, {}
local real_uis, real_send = vim.api.nvim_list_uis, vim.api.nvim_ui_send
vim.env.KITTY_WINDOW_ID = "test"
vim.api.nvim_list_uis = function() return { {} } end
vim.api.nvim_ui_send = function(sequence) output[#output + 1] = sequence end
attention.setup()
require("config.autocmds")

local checks = 0
local function check(condition, message)
  assert(condition, message)
  checks = checks + 1
end

local child = [[
import json, os, sys, termios
assert os.environ['PI_PROGRAM_STATUS'] == '1'
attrs = termios.tcgetattr(sys.stdin.fileno())
attrs[3] &= ~termios.ECHO
termios.tcsetattr(sys.stdin.fileno(), termios.TCSANOW, attrs)
print('notification-test-ready', flush=True)
for line in sys.stdin:
    message, terminator = json.loads(line)
    sys.stdout.write(chr(27) + ']7501;' + message + (chr(7) if terminator == 'BEL' else chr(27) + chr(92)))
    sys.stdout.flush()
]]

local function terminal()
  vim.cmd.tabnew()
  local tab, buf = vim.api.nvim_get_current_tabpage(), vim.api.nvim_get_current_buf()
  local job = terminals.restore_job(buf, tab, { role = "agent" }, { "/usr/bin/python3", "-u", "-c", child }, vim.fn.getcwd())
  jobs[#jobs + 1] = job
  check(vim.wait(2000, function()
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false)):find("notification%-test%-ready") ~= nil
  end), "terminal child did not become ready")
  return { tab = tab, buf = buf, job = job }
end

local function send(term, message, expected, terminator)
  local before = #output
  vim.fn.chansend(term.job, vim.json.encode({ message, terminator or "BEL" }) .. "\n")
  check(vim.wait(2000, function() return #output > before end), "missing OSC 7501: " .. message)
  check(attention.status(term.tab) == expected, "wrong status for " .. message)
  if not expected then
    check(output[#output]:find(":p=close;", 1, true), "notification was not dismissed")
    return
  end
  local titles = { ready = "Ответ готов", question = "Pi ждёт ввода", error = "Ошибка Pi" }
  check(output[#output]:find(";" .. titles[expected] .. "\27\\", 1, true) ~= nil, "wrong desktop title")
  check(not output[#output]:find("private") and not output[#output]:find("cHJpdmF0ZQ==", 1, true), "message leaked")
end

local function run()
  local tab = workspace.current_tab()
  check(not attention.status(tab) and not workspace.last_prompt_context(tab) and not workspace.find_state(tab),
    "reading a fresh tab created state")
  for _, expected in ipairs({ "1", "0" }) do
    if expected == "0" then vim.env.PI_PROGRAM_STATUS = "0" end
    vim.cmd.tabnew()
    local agent = terminals.open_agent({ normal_mode = true })
    jobs[#jobs + 1] = agent.job_id
    vim.fn.chansend(agent.job_id, 'echo "pi-status=$PI_PROGRAM_STATUS"\r')
    check(vim.wait(2000, function()
      local lines = vim.api.nvim_buf_get_lines(agent.bufnr, 0, -1, false)
      return table.concat(lines, "\n"):find("pi-status=" .. expected, 1, true) ~= nil
    end), "wrong status environment on new agent")
    vim.cmd("tabclose!")
  end
  vim.env.PI_PROGRAM_STATUS = nil
  local first, second = terminal(), terminal()
  vim.cmd.tabnew() -- Keep both agent buffers in the background.

  send(first, "state=done:app=pi:msg=cHJpdmF0ZQ==", "ready")
  send(second, "state=blocked:app=pi:kind=question:msg=cHJpdmF0ZQ==", "question", "ST")
  check(attention.status(first.tab) == "ready", "second tab changed first tab's status")
  check(tabline.render():find("✓", 1, true) ~= nil, "ready mark is absent")
  check(tabline.render():find("?", 1, true) ~= nil, "question mark is absent")

  send(first, "state=working:app=pi", nil)
  send(first, "state=error:app=pi:msg=cHJpdmF0ZQ==", "error", "ST")
  check(tabline.render():find("!", 1, true), "error mark is absent")
  send(first, "state=idle:app=pi", nil)
  send(first, "state=blocked:app=pi:kind=permission", "question")
  send(first, "state=clear", nil, "ST")
  send(first, "state=done:app=pi", "ready", "ST")

  local before = #output
  for _, sequence in ipairs({ "7;file:///unrelated", "9;4;3", "7501;?", "7501;state=done:app=pi",
      "7501;state=working:app=pip", "7501;state=other:app=pi", "7501;state=blocked" }) do
    attention.receive(first.buf, "\27]" .. sequence)
  end
  check(#output == before and attention.status(first.tab) == "ready", "unrelated or duplicate event changed state")
  vim.b[first.buf].nvim_alt_agent_terminal = false
  attention.receive(first.buf, "\27]7501;state=blocked:app=pi")
  check(#output == before, "unmarked terminal produced a desktop notification")
  vim.b[first.buf].nvim_alt_agent_terminal = true

  vim.api.nvim_set_current_tabpage(first.tab)
  check(attention.status(first.tab) == nil, "viewed terminal was not acknowledged")
  check(attention.status(second.tab) == "question", "another tab was acknowledged")

  local response = ("\27]99;i=nvim-attention-%d-%d;\27\\"):format(vim.fn.getpid(), second.tab)
  vim.api.nvim_exec_autocmds("TermResponse", { data = { sequence = response } })
  check(vim.wait(1000, function() return vim.api.nvim_get_current_buf() == second.buf end), "click did not open agent")
  check(not attention.status(second.tab), "click did not acknowledge notification")
  send(first, "state=done:app=pi", "ready")

  -- Reloading attention must not reorder cleanup and recovery.
  require("config.recovery").setup({ headless = true, prompt = false, dir = vim.fn.tempname() })
  package.loaded["config.attention"] = nil
  attention = require("config.attention")
  attention.setup()
  local groups = {}
  for _, autocmd in ipairs(vim.api.nvim_get_autocmds({ event = "TabClosed" })) do
    groups[#groups + 1] = autocmd.group_name
  end
  check(vim.deep_equal(groups, { "nvim-alt", "nvim-crash-recovery" }), "snapshot must be queued after cleanup")

  local scratch = vim.api.nvim_create_buf(false, true)
  vim.b[scratch].nvim_tab_scratch = true
  workspace.state(first.tab).scratch_bufnr = scratch
  local events = {}
  local delete, forget = vim.api.nvim_buf_delete, workspace.forget_tab
  local cleanup = attention.cleanup_tab
  attention.cleanup_tab = function(tab)
    cleanup(tab)
    check(not attention.status(tab), "closed tab still marked")
    check(output[#output]:find(":p=close;", 1, true), "close did not dismiss notification")
    events[#events + 1] = "dismiss"
  end
  vim.api.nvim_buf_delete = function(buf, opts)
    if buf == first.buf then events[#events + 1] = "terminal" end
    if buf == scratch then events[#events + 1] = "scratch" end
    return delete(buf, opts)
  end
  workspace.forget_tab = function(tab)
    events[#events + 1] = "forget"
    forget(tab)
  end
  vim.cmd("tabclose! " .. vim.api.nvim_tabpage_get_number(first.tab))
  attention.cleanup_tab = cleanup
  vim.api.nvim_buf_delete, workspace.forget_tab = delete, forget
  check(vim.deep_equal(events, { "dismiss", "terminal", "scratch", "forget" }), "wrong cleanup order: " .. vim.inspect(events))
  attention.receive(first.buf, "\27]7501;state=done:app=pi")
  check(not attention.status(first.tab) and not workspace.find_state(first.tab), "late notification recreated closed tab")
end

local ok, err = xpcall(run, debug.traceback)
for _, job in ipairs(jobs) do pcall(vim.fn.jobstop, job) end
vim.api.nvim_list_uis, vim.api.nvim_ui_send = real_uis, real_send
if not ok then error(err) end
print(("PASS: %d assertions with real OSC 7501 terminal output"):format(checks))

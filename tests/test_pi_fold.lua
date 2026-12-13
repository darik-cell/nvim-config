-- Run: nvim --headless -u NONE -i NONE -l tests/test_pi_fold.lua
local root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
package.path = root .. "/.config/nvim/lua/?.lua;" .. package.path
local api = vim.api
local function eq(got, expected)
  assert(vim.deep_equal(got, expected), vim.inspect(got) .. " ~= " .. vim.inspect(expected))
end

-- Synthetic scrollback: truncated first turn, folded and open groups, nested
-- output, pinned tools, a model reply and another turn. No Pi process needed.
local history = {
  "│ ├─bash ✓ missing turn",
  "│ │   partial output",
  "▸ took 12s",
  "\r▾ running 2s",
  "│ ▶ 2 calls",
  "│ ▾ 3 calls",
  "│ │ 󰆍 bash ✓ first",
  "│ ├─agent ⋯ second",
  "│ │   ▾ 1 call",
  "│ │   │ read ✓ nested",
  "│ │ thinking ✓ ...",
  "│ │ write ✗ third",
  "│ ├──── edit ───",
  "│ ├─ model 09:00 ──",
  "│ response",
  "│ ╰───────────────",
  "│▸ 1 call",
  "▾ took 3s",
  " ▾ 1 call",
  " │ read ⊘ skipped",
}

local parser = require("pi-fold-parser")
local meta = parser.analyze(history)
eq(meta[1].turn, 0)
eq(meta[8], { turn = 2, kind = "member", member = 4, open = true })
eq(meta[10], { turn = 2, kind = "body", member = 4 })
eq(meta[17], { turn = 2, kind = "group", before = 5, marker = "▸" })
eq(meta[20].member, 1)
eq({ parser.command(meta, 3, "open") }, { "/zturn 1 open", { kind = "turn", turn = 1, marker = "▾" } })
eq({ parser.command(meta, 10, "close") },
  { "/zbox 2 4 close", { kind = "member", turn = 2, member = 4, open = false } })
eq({ parser.command(meta, 12, "close") },
  { "/zgroup 2 5 close", { kind = "group", turn = 2, member = 3, marker = "▸" } })
eq({ parser.command(meta, 17, "open") },
  { "/zgroup 2 6 open", { kind = "group", turn = 2, member = 6, marker = "▾" } })
eq({ parser.command({}, 1, "close") }, {})
assert(not package.loaded["pi-fold"])

-- Intercept *before* attaching. Only normal scratch buffers with made-up
-- terminal IDs are used. No job, shell or terminal channel is opened.
local sent, replayed = {}, {}
vim.fn.chansend = function(chan, text) sent[#sent + 1] = { chan, text } end
vim.fn.job_info = function(chan) return { cmd = { chan == 701 and "/bin/pi" or "/bin/bash" } } end
api.nvim_feedkeys = function(keys) replayed[#replayed + 1] = keys end
local on_key, register = nil, vim.on_key
vim.on_key = function(callback, ns, ...)
  if ns == api.nvim_create_namespace("pi-fold-keeper") then on_key = callback end
  return register(callback, ns, ...)
end
local fold = require("pi-fold")

-- Recognition for passive reading is independent of dispatch. The keeper
-- verifies the box text in addition to the ordinal when the history moves.
eq(fold._keeper_is_pi({ "$ echo hello", "hello" }), false)
eq(fold._keeper_is_pi({ "\r▾ running 2s" }), true)
eq(fold._keeper_is_pi({ "│ ▶ 2 calls" }), true)
eq(fold._keeper_is_pi({ "╭─ model 09:00 ──", "│ partial" }), true)
local snap = { turn = 2, kind = "body", member = 4, unit_text = history[8], off = 2, text = history[10] }
local shifted = vim.list_extend({ "earlier output" }, history)
eq(fold._keeper_resolve(shifted, snap), 11)
shifted[9] = "│ ├─agent ⋯ other task"
eq(fold._keeper_resolve(shifted, snap), nil)

local function mapped(key) return vim.fn.maparg(key, "n", false, true).callback end
local function open(buf, chan)
  api.nvim_set_current_buf(buf)
  vim.b.terminal_job_id = chan
  api.nvim_exec_autocmds("TermOpen", { buffer = buf, group = "pi-fold" })
  local done = false
  vim.schedule(function() done = true end) -- after scheduled TermOpen attachment
  assert(vim.wait(500, function() return done end))
end
local function load(lines) api.nvim_buf_set_lines(0, 0, -1, false, lines) end
local function press(row, key, command)
  api.nvim_win_set_cursor(0, { row, 0 })
  sent = {}
  mapped(key)()
  eq(sent, command and { { vim.b.terminal_job_id, command .. "\r" } } or {})
end

local function copy_or_path() end -- stand in for the global mapping without loading config.pi_copy
vim.keymap.set("n", "<leader>cp", copy_or_path)
fold.setup({ only_pi = true })
local direct, shell = api.nvim_get_current_buf(), api.nvim_create_buf(false, true)
open(direct, 701)
eq(mapped("<leader>cp"), copy_or_path)
load(history)
press(3, "zo", "/zturn 1 open")
open(shell, 702)
eq(mapped("zo"), nil)
-- Reattaching existing terminals must honor the same opt-in restriction.
fold.setup({ only_pi = true })
eq(mapped("zo"), nil)
fold.setup()
api.nvim_buf_call(direct, function() eq(mapped("<leader>cp"), copy_or_path) end)
eq(mapped("<leader>cp"), copy_or_path)
assert(mapped("zo")) -- default still supports Pi launched from a shell
open(api.nvim_create_buf(false, true), 703)
load(history)
for _, case in ipairs({
  { 1 }, { 2 }, { 3, "/zturn 1 open" }, { 4, nil, "/zturn 2 close" },
  { 5, "/zgroup 2 1 open", "/zturn 2 close" }, { 6, nil, "/zgroup 2 3 close" },
  { 7, "/zbox 2 3 open", "/zgroup 2 3 close" }, { 8, nil, "/zbox 2 4 close" },
  { 9, nil, "/zbox 2 4 close" }, { 10, nil, "/zbox 2 4 close" },
  { 12, "/zbox 2 5 open", "/zgroup 2 5 close" }, { 15, nil, "/zturn 2 close" },
  { 17, "/zgroup 2 6 open", "/zturn 2 close" }, { 20, "/zbox 3 1 open", "/zgroup 3 1 close" },
}) do
  press(case[1], "zo", case[2])
  press(case[1], "zc", case[3])
end
-- These are observations, not safety guarantees: the mapping cannot see
-- that the user left Pi, or that the prompt already contains input.
load({ "$ echo hello", "hello", "$ " })
press(3, "zo")
press(3, "zc")
load({ "$ pi", "▸ took 1s", "$ " })
press(3, "zc", "/zturn 1 close")
load({ "▸ took 1s", "> unfinished draft" })
press(1, "zo", "/zturn 1 open")
load({ "▾ took 1s" })
press(1, "zc", "/zturn 1 close")
press(1, "zc", "/zturn 1 close") -- stale redraw: repeat close, not toggle
load({ "▸ took 1s" })
press(1, "zc")

-- -l starts in Normal mode. Simulate terminal-NORMAL for the frame only;
-- Neovim still owns the real windows, float, autocmds and libuv timers.
api.nvim_get_mode = function() return { mode = "nt" } end
local function closing()
  load(history)
  press(12, "zc", "/zgroup 2 5 close")
  local frame = assert(fold._frame_active())
  eq(frame.ref.row, 6) -- reference first member (3), not command member (5)
  eq(on_key("j", "j"), "")
  return frame
end
local function dropped(frame)
  assert(vim.wait(2000, function() return frame.dead end))
  assert(not api.nvim_win_is_valid(frame.fw) and not fold._frame_active())
end
local frame = closing()
load({ "▸ took 12s", "▾ running 3s", "│ ▸ 2 calls", "│ ▸ 3 calls", "│ ▸ 1 call" })
dropped(frame)
eq(api.nvim_win_get_cursor(0)[1], 4)
assert(vim.wait(500, function() return #replayed > 0 end))
eq(replayed, { "j" })
replayed = {}
frame = closing()
eq(on_key("\27", "\27"), "")
dropped(frame)
frame = closing()
local owner = api.nvim_get_current_win()
vim.cmd("vsplit")
dropped(frame)
assert(api.nvim_get_current_win() ~= owner)
vim.cmd("close")
frame = closing()
api.nvim_exec_autocmds("VimResized", {})
dropped(frame)
frame = closing()
package.loaded["pi-fold"] = nil -- Neovim module reload, not Pi's /reload
fold = require("pi-fold")
fold.setup()
dropped(frame)
eq(replayed, {})
frame = closing() -- no reprint: one-second deadline releases queued keys
dropped(frame)
assert(vim.wait(500, function() return #replayed > 0 end))
eq(replayed, { "j" })
_G.__pifold_keeper_shutdown()
assert(not package.loaded["config.pi_copy"] and not package.loaded["config.pi_text"])
print("PASS: pi-fold parsing, intercepted zo/zc, frame and reading anchors")

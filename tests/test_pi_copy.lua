-- Run: nvim --headless -u NONE -i NONE -l tests/test_pi_copy.lua
local root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
package.path = root .. "/.config/nvim/lua/?.lua;" .. package.path
local copy = require("config.pi_copy")
local function eq(got, expected)
  assert(vim.deep_equal(got, expected), vim.inspect(got) .. " ~= " .. vim.inspect(expected))
end

local transcript = {
  "▸ took 12s",
  "──  gpt-6.3-astra 13:51 󰆒 ─────────",
  "  Ответ:    ",
  " 󰆒│ Первая строка",
  "  │ вторая",
  "  │",
  "  │ ещё абзац",
  "  ",
  "  ─ lua 󰆒 ───────── ",
  "    if ok then",
  "      print('да')   ",
  "    end",
  "  ───────────────── ",
  "  Конец.",
  "─────────────────────────────────────",
  "",
  "──  12-10 13:52  ───────────────",
  "  Мой запрос",
  "",
  "    с отступом",
  "─────────────────────────────────",
  "── Working ─────────",
  "──  model 09:00 󰆒 ────────",
  "  Первый текст     ",
  "  снова здесь    ",
  "  - пункт",
  "    продолжение",
  "  - дальше",
  "  ## Новый раздел",
  "  Текст",
  "───────────────────────────",
}
local reply = "Ответ:\n> Первая строка\n> вторая\n> \n> ещё абзац\n\n```lua\nif ok then\n  print('да')\nend\n```\nКонец."
local code = "if ok then\n  print('да')\nend"
local quote = "Первая строка вторая\n\nещё абзац"
local prompt = "Мой запрос\n\n  с отступом"
for row = 1, 22 do
  local expected = {}
  if row >= 4 and row <= 7 then expected = { quote, "quote" }
  elseif row >= 9 and row <= 13 then expected = { code, "code" }
  elseif row >= 2 and row <= 15 then expected = { reply, "reply" }
  elseif row >= 17 and row <= 21 then expected = { prompt, "prompt" } end
  eq({ copy.extract(transcript, row) }, expected)
end
local rail = {
  "├─  model 09:00 󰆒 ──", "│ text", "│     code 󰆒 ─────", "│      one", "│    ───────────",
  "│ ─ bash  ────", "│   two", "│ ────────────", "╰─────────────────",
}
eq(copy.extract(rail, 4), "one")
eq(copy.extract(rail, 7), "two")
eq(copy.extract({ transcript[2], "  partial" }, 2), nil)
eq(copy.extract({ "── file.txt 󰆒 ────", "  text", transcript[15] }, 2), nil)

local letter = {
  transcript[2], " 󰆒│ Здравствуйте!", "  │", "  │ 1. Вопрос.", "  │", "  │ Уточните возможность",
  "  │ согласования.", "  │", "  │ — первый пункт;", "  │ — второй", "  │ пункт.", "  │", "  │ Спасибо!", transcript[15],
}
local letter_text = "Здравствуйте!\n\n1. Вопрос.\n\nУточните возможность согласования.\n\n— первый пункт;\n— второй пункт.\n\nСпасибо!"
for row = 2, 13 do eq(copy.extract(letter, row), letter_text) end

local clean = copy.clean
local function clean_body(header, body)
  local lines = vim.list_extend({ header }, body)
  lines[#lines + 1] = transcript[15]
  return clean(lines, 2, body)
end
eq(clean_body(transcript[17], {
  "  ", "  Начало   ", "  абзаца", "", "  ", "  ```lua", "  if ok then", "", "", "    run()", "  end", "  ```", "",
}), { "Начало абзаца", "", "```lua", "if ok then", "", "", "  run()", "end", "```" })
eq(clean_body(transcript[2], { "  1. Первый", "     пункт", "  2. Второй" }), { "1. Первый пункт", "2. Второй" })
eq(clean(transcript, 24, { "  ", "  снова" }), { "снова" })
eq(clean(transcript, 22, { "── Working ─────────" }), nil)
eq(clean(transcript, 15, { transcript[15], "", transcript[17] }), nil)

-- Exercise the real keymap and terminal buffer without touching the desktop clipboard.
local clipboard, fallback = nil, 0
vim.g.clipboard = {
  name = "test",
  copy = { ["+"] = function(lines) clipboard = lines end, ["*"] = function() end },
  paste = { ["+"] = function() return clipboard end, ["*"] = function() return {} end },
}
vim.g.mapleader = " "
vim.opt.clipboard = "unnamedplus"
package.loaded["mini.pairs"] = {}
package.loaded["config.tree"] = {
  open_tree = function() end,
  copy_cursor_path = function() fallback = fallback + 1 end,
}
require("config.keymaps")
local function press()
  vim.api.nvim_feedkeys(" cp", "mx", false)
end
press()
eq(fallback, 1)
vim.o.lines = 50
local chan = vim.api.nvim_open_term(0, {})
vim.api.nvim_chan_send(chan, table.concat(transcript, "\r\n"))
assert(vim.wait(1000, function() return vim.fn.getline(14):find("Конец") ~= nil end))
for _, case in ipairs({ { 3, reply }, { 5, quote }, { 11, code }, { 19, prompt } }) do
  vim.api.nvim_win_set_cursor(0, { case[1], 0 })
  press()
  eq(table.concat(clipboard, "\n"), case[2])
  eq(vim.api.nvim_win_get_cursor(0)[1], case[1])
end
vim.api.nvim_win_set_cursor(0, { 16, 0 })
press()
eq(fallback, 2)
eq(table.concat(clipboard, "\n"), prompt)
local function keys(row, col, keys)
  vim.api.nvim_win_set_cursor(0, { row, col })
  vim.api.nvim_feedkeys(keys, "mx", false)
  eq(vim.fn.mode(), "n")
end
local function yank(row, col, keys_, expected)
  clipboard = nil
  keys(row, col, keys_)
  eq(clipboard, vim.split(expected, "\n", { plain = true }))
  eq(vim.fn.getreg("0"), expected)
  eq(vim.fn.getregtype("0"), "v")
end
yank(24, 0, "V6jy", "Первый текст снова здесь\n- пункт продолжение\n- дальше\n## Новый раздел\nТекст")
yank(24, #"  Первый ", "vj0fаy", "текст снова")
vim.o.selection = "exclusive"
yank(24, #"  Первый ", "vj06ly", "текст снов")
vim.o.selection = "inclusive"
yank(25, #"  снов", "vk0fтy", "текст снова")
yank(4, 0, "V4jy", "󰆒│ Первая строка вторая\n │\n │ ещё абзац")
yank(4, #" 󰆒│ Первая ", "vj$y", "строка вторая")
yank(10, 0, "V2jy", code)
yank(9, 0, "V4jy", "─ lua 󰆒 ─────────\n  if ok then\n    print('да')\n  end\n─────────────────")
yank(18, 0, "V2jy", prompt)
yank(2, 0, "Vjy", transcript[2] .. "\n  Ответ:")
-- Blockwise selections, named registers and crossing a message boundary
-- must use native yank semantics, including the linewise register type.
keys(24, 0, "\22jly")
eq(vim.fn.getregtype("0"):sub(1, 1), "\22")
keys(24, 0, 'Vj"ay')
eq(vim.fn.getregtype("a"), "V")
yank(24, 0, "Vjy", "Первый текст снова здесь")
eq(vim.fn.getregtype("a"), "V")
keys(14, 0, "V4jy")
eq(vim.fn.getregtype("0"), "V")
keys(22, 0, "Vy")
eq(vim.fn.getregtype("0"), "V")
print("PASS: pi-copy and visual yank")

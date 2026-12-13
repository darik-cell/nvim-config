-- Copy from pi-tidy's rendered transcript, including terminal scrollback.
-- Never send keys to the job: it may be a shell or have an unfinished prompt.
local M = {}
local reflow = require("config.pi_text").reflow

local chips = { ["󰆒"] = true, [""] = true, copy = true, copied = true }

local function rule(s)
  return vim.startswith(s, "──") and s:gsub("─", ""):match("^%s*$") ~= nil
end

local function footer(s)
  return rule(s) or (vim.startswith(s, "╰") and rule(s:gsub("^╰", ""):gsub("╯%s*$", "")))
end

local function header(s)
  if not (vim.startswith(s, "── ") or vim.startswith(s, "├─ ") or vim.startswith(s, "╭─ ")) then
    return
  end
  local label, chip = s:match("^%S+ (.-) (%S+) ──")
  if not chips[chip] then return end
  if vim.startswith(label, "") then return "prompt" end
  -- A tool's path can have a copy chip too, but no message timestamp.
  if label:match("%d%d:%d%d") then return "reply" end
end

local function message(lines, row)
  for first = row, 1, -1 do
    if first < row and footer(lines[first]) then return end
    local kind = header(lines[first])
    if kind then
      for last = math.max(row, first + 1), #lines do
        if header(lines[last]) then return end
        if footer(lines[last]) then return first, last, kind end
      end
      return
    end
  end
end

local function body_line(s, framed)
  s = s:gsub("%s+$", "")
  if framed then s = s:gsub("│$", ""):gsub("┤$", ""):gsub("%s+$", "") end
  -- An expanded turn has a rail in column one. In a closed frame a
  -- code rule meets the left edge at a joint instead of the usual inset.
  if s == "│" then return "" end -- empty row in an expanded turn
  s = s:gsub("^│", " "):gsub("^├─", "  ─")
  -- On a quote's first row the chip occupies the last cell of padding.
  if chips[s:match("^ *(%S+)│")] then s = " " .. s end
  return (s:gsub("^  ", ""))
end

local function code_start(s)
  local indent, lang, chip = s:match("^( *)─ (%S+) (%S+) ──")
  if not lang then
    -- Inside a list the rule has a blank in place of its leading dash.
    indent, lang, chip = s:match("^( *) (%S+) (%S+) ──")
  end
  if chips[chip] then return indent, lang end
end

local function quote_start(s)
  local indent, chip = s:match("^( *)(%S+)│")
  if chips[chip] then return indent end
end

-- Both <leader>cp and Visual y need the enclosing block even when the
-- cursor/selection starts in its middle. Keep indices in buffer coordinates.
local function parse(lines, row, through)
  local first, last, kind = message(lines, row)
  if not first or (through and through > last) then return end
  local blocks = {}
  local framed = lines[first]:match("╮%s*$") ~= nil
  local body = {}
  for i = first + 1, last - 1 do
    body[i] = body_line(lines[i], framed)
  end

  local i = first + 1
  while kind == "reply" and i < last do
    local indent, lang = code_start(body[i])
    local quote = quote_start(body[i])
    if indent then
      local stop = i + 1
      while stop < last and not rule(body[stop]:sub(#indent + 1)) do stop = stop + 1 end
      if stop == last then return end -- don't copy a truncated block as complete
      blocks[#blocks + 1] = { kind = "code", first = i, last = stop, indent = indent, lang = lang }
      i = stop + 1
    elseif quote then
      local start = i
      local prefix = quote .. "│"
      i = i + 1
      while i < last and vim.startswith(body[i], prefix) do i = i + 1 end
      blocks[#blocks + 1] = { kind = "quote", first = start, last = i - 1, indent = quote }
    else
      i = i + 1
    end
  end
  return { first = first, last = last, kind = kind, body = body, blocks = blocks }
end

function M.extract(lines, row)
  local msg = parse(lines, row)
  if not msg then return end
  local first, last, body = msg.first, msg.last, msg.body
  for _, block in ipairs(msg.blocks) do
    local i, stop, indent = block.first, block.last, block.indent
    local selected = row >= i and row <= stop
    if block.kind == "code" then
      for j = i + 1, stop - 1 do
        body[j] = body[j]:gsub("^" .. indent .. "  ", selected and "" or indent)
      end
      if selected then return table.concat(body, "\n", i + 1, stop - 1), "code" end
      body[i] = indent .. "```" .. (block.lang == "code" and "" or block.lang)
      body[stop] = indent .. "```"
    else
      local quote = {}
      for j = i, stop do
        local prefix = j == i and "^ *%S-│ ?" or "^" .. indent .. "│ ?"
        quote[#quote + 1] = body[j]:gsub(prefix, "")
        if not selected then body[j] = "> " .. quote[#quote] end
      end
      if selected then return table.concat(reflow(msg, i, quote) or {}, "\n"), "quote" end
    end
  end
  while first + 1 < last and body[first + 1] == "" do first = first + 1 end
  while last - 1 > first and body[last - 1] == "" do last = last - 1 end
  return table.concat(body, "\n", first + 1, last - 1), msg.kind
end

function M.clean(lines, start, selected)
  local msg = parse(lines, start, start + #selected - 1)
  if msg then return reflow(msg, start, selected, lines) end
end

local function yank()
  local mode, reg = vim.fn.mode(), vim.v.register
  if (mode ~= "v" and mode ~= "V") or (reg ~= '"' and reg ~= "+") then return "y" end
  local a, b = vim.fn.getpos("v"), vim.fn.getpos(".")
  local selected = vim.fn.getregion(a, b, { type = mode })
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local cleaned = M.clean(lines, math.min(a[2], b[2]), selected)
  if not cleaned then return "y" end

  -- A TextYankPost rewrite would send the uncleaned version to clipboard
  -- history first. A black-hole yank exits Visual mode like y, but doesn't
  -- set the yank marks or trigger the usual highlight. Supply those here.
  vim.fn.setreg('"', cleaned, "v")
  vim.fn.setreg("+", cleaned, "v")
  local region = vim.fn.getregionpos(a, b, { type = mode })
  vim.fn.setpos("'[", region[1][1])
  vim.fn.setpos("']", region[#region][2])
  vim.hl.on_yank({ event = { operator = "y", visual = true, regtype = mode } })
  return '"_y'
end

local function attach(buf)
  -- Force pending motions to finish before the expression reads the cursor
  -- (see :help map-expression). Native y remains the fallback, registers intact.
  vim.keymap.set("x", "<Plug>(PiYank)", yank, { buffer = buf, expr = true })
  vim.keymap.set("x", "y", "<Ignore><Plug>(PiYank)", { buffer = buf, desc = "Yank selection, clean Pi text" })
end

function M.setup()
  vim.keymap.set("n", "<leader>cp", M.copy_or_path, { desc = "Copy Pi text or absolute path" })
  vim.api.nvim_create_autocmd("TermOpen", {
    group = vim.api.nvim_create_augroup("pi-yank", { clear = true }),
    callback = function(args) attach(args.buf) end,
  })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "terminal" then attach(buf) end
  end
end

function M.copy_or_path()
  if vim.bo.buftype == "terminal" then
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local text, kind = M.extract(vim.api.nvim_buf_get_lines(0, 0, -1, false), row)
    if text and text:find("%S") then
      vim.fn.setreg('"', text, "v")
      vim.fn.setreg("+", text, "v")
      vim.notify("Pi: copied " .. kind)
      return
    end
  end
  require("config.tree").copy_cursor_path()
end

return M

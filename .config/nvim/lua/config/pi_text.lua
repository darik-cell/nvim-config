-- Reflow wrapped Pi prose. Use the complete message for context, but take
-- output only from the selection (which can start/end mid-word in Visual).
local M = {}

local function block_rows(msg)
  local rows = {}
  for _, block in ipairs(msg.blocks) do
    for row = block.first, block.last do rows[row] = block end
  end
  -- A prompt can contain literal Markdown fences, not pi-tidy's code rules.
  if msg.kind == "prompt" then
    local fence
    for row = msg.first + 1, msg.last - 1 do
      local marker = msg.body[row]:match("^%s*(```+)") or msg.body[row]:match("^%s*(~~~+)")
      if fence or marker then rows[row] = { kind = "code" } end
      if not fence then fence = marker
      elseif marker and vim.startswith(marker, fence) then fence = nil end
    end
  end
  return rows
end

local function classify(msg, row, block)
  if row == msg.first or row == msg.last then return "edge" end
  if block and block.kind == "code" then return "code" end
  local text = msg.body[row]
  if block then text = text:gsub("^ *%S-│ ?", "") end
  text = vim.trim(text)
  if text == "" then return "blank" end
  if text:match("^#+%s") or text:match("^───") or text:match("^|.*|$") then return "edge" end
  if text:match("^[-*+]%s") or text:match("^%d+[.)]%s")
    or text:match("^•%s") or text:match("^–%s") or text:match("^—%s") then return "item" end
  return "text"
end

-- Pass the original terminal lines for visual y (keep selected decoration).
-- For a whole quote, <leader>cp has already removed all the gutters.
function M.reflow(msg, start, selected, lines)
  local blocks = block_rows(msg)
  local out, previous, prev_block = {}, nil, nil
  for n, part in ipairs(selected) do
    local row = start + n - 1
    local block = blocks[row]
    local kind = classify(msg, row, block)
    local text = part:gsub("%s+$", "")
    local join = #out > 0 and kind == "text" and (previous == "text" or previous == "item")
      and prev_block == block and not out[#out]:match(":$")
    if join then
      -- Drop only repeated gutters on the continuation. Never restore a
      -- chip or a prefix from a partially selected first line.
      if lines and vim.startswith(lines[row], "│") then text = text:gsub("^│", "") end
      if lines and block then text = text:gsub("^ *│", "") end
      text = vim.trim(text)
      if text ~= "" then out[#out] = out[#out] .. " " .. text end
    elseif text ~= "" or (#out > 0 and (kind == "code" or out[#out] ~= "")) then
      out[#out + 1] = text
    end
    previous, prev_block = kind, block
  end
  while out[#out] == "" do table.remove(out) end
  if #out == 0 then return end

  local indent = math.huge
  for _, line in ipairs(out) do
    if line ~= "" then indent = math.min(indent, #line:match("^ *")) end
  end
  for i, line in ipairs(out) do out[i] = line:sub(indent + 1) end
  return out
end

return M

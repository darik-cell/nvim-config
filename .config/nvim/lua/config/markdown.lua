local M = {}
local in_fenced_block

local function current_buf()
  return vim.api.nvim_get_current_buf()
end

local function current_cursor()
  return unpack(vim.api.nvim_win_get_cursor(0))
end

local function current_line()
  return vim.api.nvim_get_current_line()
end

local function anchor_context(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end

  if vim.bo[bufnr].filetype ~= "markdown" then
    return nil
  end

  local row, col = current_cursor()
  if in_fenced_block(bufnr, row) then
    return nil
  end

  local line = current_line()
  local before = line:sub(1, col)
  local hash_col = before:match(".*()#[-_%wа-яА-ЯёЁ]*$")
  if not hash_col then
    return nil
  end

  local prefix = before:sub(1, hash_col - 1)
  if not prefix:match("%S") then
    return nil
  end

  return {
    row = row,
    col = col,
    line = line,
    hash_col = hash_col,
    base = before:sub(hash_col + 1),
  }
end

local function fence_marker(line)
  if line:match("^%s*```+") then
    return "`"
  end

  if line:match("^%s*~~~+") then
    return "~"
  end
end

in_fenced_block = function(bufnr, row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row, false)
  local active

  for _, line in ipairs(lines) do
    local marker = fence_marker(line)
    if marker then
      if active == marker then
        active = nil
      elseif not active then
        active = marker
      end
    end
  end

  return active ~= nil
end

local function slugify_heading(text)
  local slug = vim.trim(vim.fn.tolower(text or ""))
  slug = slug:gsub("[%[%]%(%)%{%}%,%.%!%?%:;\"'`~@#$%%^&*+=|<>/\\]", "")
  slug = slug:gsub("%s+", "-")
  slug = slug:gsub("%-+", "-")
  slug = slug:gsub("^%-+", "")
  slug = slug:gsub("%-+$", "")
  return slug
end

local function add_heading_item(items, seen, heading)
  local base = slugify_heading(heading)
  if base == "" then
    return
  end

  local count = seen[base] or 0
  seen[base] = count + 1

  local slug = count == 0 and base or ("%s-%d"):format(base, count)
  items[#items + 1] = {
    word = slug,
    abbr = slug,
    menu = heading,
  }
end

local function heading_items(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local items = {}
  local seen = {}
  local active_fence

  for index, line in ipairs(lines) do
    local marker = fence_marker(line)
    if marker then
      if active_fence == marker then
        active_fence = nil
      elseif not active_fence then
        active_fence = marker
      end
    elseif not active_fence then
      local hashes, atx = line:match("^%s*(#+)%s+(.-)%s*$")
      if hashes and atx then
        add_heading_item(items, seen, atx:gsub("%s*#+%s*$", ""))
      else
        local next_line = lines[index + 1]
        if next_line and line:match("%S") then
          if next_line:match("^%s*=+%s*$") or next_line:match("^%s%-+%s*$") then
            add_heading_item(items, seen, vim.trim(line))
          end
        end
      end
    end
  end

  return items
end

local function maybe_expand_fenced_block(bufnr, row)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_get_current_buf() ~= bufnr then
    return
  end

  local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1]
  if not line then
    return
  end

  local indent = line:match("^(%s*)```$")
  if not indent then
    return
  end

  if in_fenced_block(bufnr, row - 1) then
    return
  end

  vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, {
    indent .. "```",
    indent,
    indent .. "```",
  })
  vim.api.nvim_win_set_cursor(0, { row + 1, #indent })
end

local function anchor_completion_items(bufnr, base)
  local lowered = vim.fn.tolower(base or "")
  local items = {}

  for _, item in ipairs(heading_items(bufnr)) do
    if lowered == "" or vim.startswith(item.word, lowered) then
      items[#items + 1] = item
    end
  end

  return items
end

local function show_heading_anchor_completion(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_get_current_buf() ~= bufnr then
    return
  end

  if vim.fn.pumvisible() == 1 then
    return
  end

  local context = anchor_context(bufnr)
  if not context then
    return
  end

  if #anchor_completion_items(bufnr, context.base) == 0 then
    return
  end

  local ok, blink = pcall(require, "blink.cmp")
  if not ok then
    return
  end

  blink.show({
    providers = { "omni" },
  })
end

function M.handle_heading_anchor_trigger()
  local bufnr = current_buf()

  vim.schedule(function()
    show_heading_anchor_completion(bufnr)
  end)

  return "#"
end

function M.complete_anchor(findstart, base)
  local bufnr = current_buf()
  local context = anchor_context(bufnr)

  if findstart == 1 then
    if not context then
      return -2
    end

    return context.hash_col
  end

  if not context then
    return {}
  end

  return anchor_completion_items(bufnr, base)
end

function M.handle_backtick()
  local bufnr = current_buf()
  local row, col = current_cursor()
  local line = current_line()
  local before = line:sub(1, col)
  local after = line:sub(col + 1)

  if in_fenced_block(bufnr, row) then
    return "`"
  end

  if before:match("^%s*`*$") and after == "" then
    return "`"
  end

  return require("mini.pairs").closeopen("``", "^[^\\]")
end

function M.maybe_expand_current_fenced_block(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_get_current_buf() ~= bufnr then
    return
  end

  if vim.bo[bufnr].filetype ~= "markdown" then
    return
  end

  local row = current_cursor()
  maybe_expand_fenced_block(bufnr, row)
end

return M

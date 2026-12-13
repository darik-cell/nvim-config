-- pi-tidy transcript → fold command and semantic target. No Neovim state.
-- Marker grammar after stripping the turn rail `│`:
--   ▸ took … / ▾ took … / ▸ running …    turn summary (column 0, no rail)
--   ▸ N calls … / ▾ N calls …            tool group header (member summary)
--    ├─󰆍 bash ✓ …                        member row of an OPEN box (its top)
--    │ 󰆍 bash ✓ ls …                     member row of a collapsed box
--    │   … (2+ spaces)                   body of the box opened above it
--    ├───…                               an always-shown box (edit/write)
--    ├─ 󰚩 model HH:MM …                  assistant reply frame (not a member)
local M = {}

local function startswith(s, p)
  return s:sub(1, #p) == p
end

-- Drop stray control bytes (OSC/CSI leftovers), keep everything else.
function M.clean(line)
  return (line:gsub("^%c+", ""))
end

-- The turn rail is a single `│` glued to the row (pi-tidy's railRows).
local RAIL = "│"

local function strip_rail(s)
  if startswith(s, RAIL) then
    return s:sub(#RAIL + 1)
  end
  return s
end

local TURN_FOLDED = { "▸ took", "▸ running" }
local TURN_OPEN = { "▾ took", "▾ running" }

local function turn_marker(line)
  for _, p in ipairs(TURN_FOLDED) do
    if startswith(line, p) then
      return "▸"
    end
  end
  for _, p in ipairs(TURN_OPEN) do
    if startswith(line, p) then
      return "▾"
    end
  end
  return nil
end

-- NOTE: Lua patterns are byte-based and have NO alternation — `|` is a
-- literal char there, and multibyte glyphs must never go inside a `[...]`
-- class (it would match single bytes of them). Whole-glyph literals only.

-- `▸ 3 calls` / `▾ 3 calls` (a leading space is tolerated: the rail is glued
-- to the glyph; a hovered closed header widens ▸ to ▶).
local function group_header(rest)
  local n = rest:match("^▸ (%d+) calls?") or rest:match("^ ▸ (%d+) calls?")
  if n then
    return "▸", tonumber(n)
  end
  n = rest:match("^▾ (%d+) calls?") or rest:match("^ ▾ (%d+) calls?")
  if n then
    return "▾", tonumber(n)
  end
  n = rest:match("^▶ (%d+) calls?") or rest:match("^ ▶ (%d+) calls?")
  if n then
    return "▸", tonumber(n)
  end
  return nil
end

-- Cheap recognition for passive reading, not a guard for sending commands.
function M.has_marker(line)
  return turn_marker(line) ~= nil or group_header(strip_rail(line)) ~= nil
end

local STATUS = { ["✓"] = true, ["✗"] = true, ["⋯"] = true, ["⊘"] = true }

-- The first tokens of a member row: `[icon] name status`. Returns the tool
-- name, or nil when the row is something else (a `thinking` row, a nested
-- job row with its own ▸/▾ lead, a wrapped second row without a status …).
local function member_row_name(row)
  local t = {}
  for tok in row:gmatch("%S+") do
    t[#t + 1] = tok
    if #t == 3 then
      break
    end
  end
  local name
  if t[2] and STATUS[t[2]] then
    name = t[1] -- `bash ✓ …` (icons off)
  elseif t[3] and STATUS[t[3]] then
    name = t[2] -- `󰆍 bash ✓ …` (icons on)
  end
  if name and name ~= "thinking" then
    return name
  end
  return nil
end

local function compact_member(rest)
  local row = rest:match("^ │ ([^ ].*)$")
  if not row then
    return false
  end
  return member_row_name(row) ~= nil
end

-- An open member box's top row: the tick gutter ` ├─` glued to the row
-- (no space: `├─󰆍 bash …`). A space after the joint is a reply frame or a
-- custom entry box; a continuing `─` is an always-shown box's border.
-- (Prefix compares stay whole-glyph: Lua's sub() counts bytes, and one byte
-- of a multibyte glyph never equals the glyph.)
local function tick_member_top(rest)
  if not startswith(rest, " ├─") then
    return false
  end
  local after = rest:sub(#" ├─" + 1)
  return after ~= "" and not startswith(after, " ") and not startswith(after, "─")
end

local function is_body(rest)
  -- ` │` + 2+ spaces: an open box's body, its nested rows, a thought body.
  return rest:match("^ │  ") ~= nil
end

--- One pass over the transcript lines. Every line gets:
---   kind = "turn" | "group" | "member" | "body" | "other"
---   turn = 1-based turn ordinal (0 before the first turn summary)
---   marker = "▸" | "▾" (turn/group lines)
---   before = members of this turn that precede the line
---   member = 1-based ordinal of the member this line belongs to
--- Group headers of folded groups count their whole membership; open groups
--- are counted member by member from their rows, so `before` stays correct
--- under any mixture of opened and closed groups.
function M.analyze(lines)
  local meta = {}
  local turn = 0
  local members = 0
  local current_member = nil -- ordinal of the member whose box body we are in

  for ln, raw in ipairs(lines) do
    local line = M.clean(raw)
    local tm = turn_marker(line)
    if tm then
      turn = turn + 1
      members = 0
      current_member = nil
      meta[ln] = { turn = turn, kind = "turn", marker = tm }
    else
      local rest = strip_rail(line)
      local marker, n = group_header(rest)
      if marker then
        meta[ln] = { turn = turn, kind = "group", marker = marker, before = members }
        current_member = nil
        if marker == "▸" then
          members = members + n
        end
      elseif tick_member_top(rest) then
        members = members + 1
        current_member = members
        meta[ln] = { turn = turn, kind = "member", open = true, member = members }
      elseif compact_member(rest) then
        members = members + 1
        current_member = members
        meta[ln] = { turn = turn, kind = "member", open = false, member = members }
      elseif is_body(rest) and current_member then
        meta[ln] = { turn = turn, kind = "body", member = current_member }
      else
        meta[ln] = { turn = turn, kind = "other" }
      end
    end
  end
  return meta
end

--- First member ordinal of the group governing line `row` (the cursor's own
--- header, else the nearest group header above it in the same turn).
local function group_start(meta, row)
  local t = meta[row].turn
  for ln = row, 1, -1 do
    local m = meta[ln]
    if m and m.turn == t and m.kind == "group" then
      return (m.before or 0) + 1
    end
  end
  return meta[row].member
end

--- Return the command (without Enter) and expected state after the redraw,
--- or nothing for a no-op. Row, turn and member numbers are 1-based.
function M.command(meta, row, mode)
  local here = meta[row]
  if not here or here.turn == 0 then
    return
  end
  local turn = here.turn
  if mode == "open" then
    if here.kind == "turn" and here.marker == "▸" then
      return ("/zturn %d open"):format(turn), { turn = turn, kind = "turn", marker = "▾" }
    elseif here.kind == "group" and here.marker == "▸" then
      return ("/zgroup %d %d open"):format(turn, here.before + 1),
        { turn = turn, kind = "group", member = here.before + 1, marker = "▾" }
    elseif here.kind == "member" and not here.open then
      return ("/zbox %d %d open"):format(turn, here.member),
        { turn = turn, kind = "member", member = here.member, open = true }
    end
    return
  end

  -- Close the nearest open fold. A compact row addresses its own ordinal
  -- on the wire, but the collapsed header is anchored by the group's FIRST.
  if here.kind == "turn" and here.marker ~= "▾" then
    return
  elseif here.kind == "group" and here.marker == "▾" then
    return ("/zgroup %d %d close"):format(turn, here.before + 1),
      { turn = turn, kind = "group", member = here.before + 1, marker = "▸" }
  elseif here.kind == "member" and not here.open then
    return ("/zgroup %d %d close"):format(turn, here.member),
      { turn = turn, kind = "group", member = group_start(meta, row), marker = "▸" }
  elseif here.kind == "member" or here.kind == "body" then
    return ("/zbox %d %d close"):format(turn, here.member),
      { turn = turn, kind = "member", member = here.member, open = false }
  end
  -- Open summary, folded group or any other text following a turn marker.
  return ("/zturn %d close"):format(turn), { turn = turn, kind = "turn", marker = "▸" }
end

return M

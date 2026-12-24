-- SPDX-License-Identifier: MIT
-- rt/patchparts.lua: a whole patch file as the list of its patches, for lib/cmd/patch.lua. All of it is read before the
-- first file is changed: a rename may take the name of a file that a later patch renames
local C = R.need("compare")
local formats = R.need("patchformats")
local H = R.need("hunks")
local heads = R.need("patchhead")
local M = {}

-- LINES without the CR before each newline
local function plain(lines)
  return setmetatable({}, {__index = function(_, i)
    local line = lines[i]
    return line and (line:gsub("\r\n$", "\n"))
  end})
end

-- the error that ends the run at LINES[AT]
local function malformed(lines, at)
  return "malformed patch at line " .. at .. ": " .. (lines[at] or "")
end

-- the hunks of the patch with HEAD as unified ones -> hunks, the number of the line after them | nil, the error
local function hunksof(o, head, lines)
  if (o.c or o.u or o.n) and not o[head.format] then return nil, "Only garbage was found in the patch input." end
  head.cr = head.cr and not o.binary
  if head.cr then lines = plain(lines) end
  if head.format == "u" then
    local hunks, at, why = H.parse(lines, head.first)
    if hunks then return hunks, at end
    return nil, why .. " at line " .. at .. ": " .. (lines[at] or "")
  end
  local text, at = formats.convert(lines, head.first)
  local hunks = text and H.parse(C.lines(table.concat(text)), 1)
  if hunks then return hunks, at end
  -- (a converted hunk that does not hold together has no line of its own to name)
  if text then at = head.first end
  return nil, malformed(lines, at)
end

-- whether the hunk H says that the file is empty before it (KEY "start") or after it ("new"): no line, at line 0
function M.empty(h, key)
  if h[key] ~= 1 then return false end
  local other = key == "start" and "+" or "-"
  for _, line in ipairs(h.body) do
    if line:sub(1, 1) ~= other then return false end
  end
  return true
end

-- The patches in LINES. NAMED: the file to patch was given
-- -> a list of {head = see rt/patchhead.lua, hunks, from = the line its header starts at, at = the line it is told by},
--    {lost = the line of a hunk that belongs to no patch} and, last, {why = the error that ends the run};
--    the number of the line after the last patch
function M.read(o, lines, named)
  local parts, from = {}, 1
  while from <= #lines do
    local head, lost = heads.read(lines, from, named)
    if lost and (head or #parts > 0) then parts[#parts + 1] = {lost = lost} end
    if not head then break end
    local part = {head = head, hunks = {}, from = from, at = head.first or head.ed or head.after - 1}
    parts[#parts + 1] = part
    if head.ed then break end
    local after = head.after
    if head.first then
      part.hunks, after = hunksof(o, head, lines)
      -- (what looked like a hunk and gave none: the reader must not stand still)
      if part.hunks and after <= head.first then part.hunks, after = nil, malformed(lines, head.first) end
      if not part.hunks then
        part.why = after
        break
      end
      -- (/dev/null or the time 1970 means a missing file only when the first hunk says that this side is empty, GNU)
      head.creating = head.creating and M.empty(part.hunks[1], "start")
      head.deleting = head.deleting and M.empty(part.hunks[1], "new")
    end
    from = after
  end
  return parts, from
end

-- the names that the patches PARTS rename (REVERSED: the other way round), as a set
function M.renamed(parts, reversed)
  local set = {}
  for _, part in ipairs(parts) do
    local head = part.head
    if head and head.action == "renamed" then set[reversed and head.to or head.from] = true end
  end
  return set
end
return M

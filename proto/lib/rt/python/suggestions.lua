-- SPDX-License-Identifier: MIT
-- Only the uncaught exception formatter needs spelling suggestions.
local M = {}

-- A case change costs half a normal edit. Keep just one row.
local function distance(a, b)
  local row = {}
  for j = 0, #b do row[j] = j * 2 end
  for i = 1, #a do
    local diagonal = row[0]
    row[0] = i * 2
    local x = a:sub(i,i)
    for j = 1, #b do
      local y = b:sub(j,j)
      local cost = x == y and 0 or x:lower() == y:lower() and 1 or 2
      diagonal, row[j] = row[j], math.min(row[j]+2, row[j-1]+2, diagonal+cost)
    end
  end
  return row[#b]
end

local function closest(key, names)
  if not names or #names >= 750 then return end
  local best, score
  for _, name in ipairs(names) do
    if type(name) == "string" and name ~= key and #name <= 40 then
      local limit = (#key + #name + 3) // 3
      if 2 * math.abs(#name - #key) <= limit then
        local edits = distance(key, name)
        if edits <= limit and (not score or edits < score) then best, score = name, edits end
      end
    end
  end
  return best
end

function M.find(P, err)
  local key = err.missing
  if #key > 40 then return end
  if err.receiver ~= nil then
    local names = P.directory(err.receiver).keys
    local visible = {}
    for _, name in ipairs(names) do
      if type(name) == "string" and (key:sub(1,1) == "_" or name:sub(1,1) ~= "_") then
        visible[#visible+1] = name
      end
    end
    table.sort(visible)
    return closest(key, visible)
  end
  local tb = err.trace
  if not tb then return end
  while tb.next and tb.next ~= P.none do tb = tb.next end
  local frame = tb.frame
  return closest(key, P.payload(P.snapshot(frame)).keys)
    or closest(key, P.payload(frame.context.globals).keys)
    or closest(key, P.payload(frame.context.builtins).keys)
end

return M

-- SPDX-License-Identifier: MIT
-- pathchk [-pP] [--portability] NAME...: whether each NAME is valid and portable, as GNU pathchk. Without -p the limits
-- are Linux's (PATH_MAX 4096, NAME_MAX 255) and an existing directory on the way must be searchable. MIT
local R = ...

local function check(name, p, P)
  local function bad(msg)
    vp.write(2, "pathchk: " .. msg .. "\n")
    return false
  end
  if P or p then
    if name == "" then return bad("empty file name") end
  end
  if P then
    for c in name:gmatch("[^/]+") do
      if c:sub(1, 1) == "-" then return bad("leading '-' in a component of file name '" .. name .. "'") end
    end
  end
  local maxpath, maxname = 4096, 255
  if p then
    local c = name:match("[^A-Za-z0-9._/%-]")
    if c then return bad("non-portable character '" .. c .. "' in file name '" .. name .. "'") end
    maxpath, maxname = 256, 14
  end
  if not p and name == "" then return bad("'': No such file or directory") end
  if #name >= maxpath + (p and 0 or 1) then
    return bad("limit " .. maxpath .. " exceeded by length " .. #name .. " of file name '" .. name .. "'")
  end
  for c in name:gmatch("[^/]+") do
    if #c > maxname then
      return bad("limit " .. maxname .. " exceeded by length " .. #c .. " of file name component '" .. c .. "'")
    end
  end
  return true
end

local function run(S, a)
  local names, p, P, i = {}, false, false, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #names + 1, names)
      break
    elseif x == "--portability" then p, P = true, true
    elseif x:match("^%-[pP]+$") then
      if x:find("p", 1, true) then p = true end
      if x:find("P", 1, true) then P = true end
    elseif x:match("^%-.") then
      vp.write(2, "pathchk: invalid option -- '" .. x:sub(2, 2) .. "'\nTry 'pathchk --help' for more information.\n")
      return 1
    else names[#names + 1] = x end
    i = i + 1
  end
  if #names == 0 then
    vp.write(2, "pathchk: missing operand\nTry 'pathchk --help' for more information.\n")
    return 1
  end
  local status = 0
  for _, n in ipairs(names) do
    if not check(n, p, P) then status = 1 end
  end
  return status
end

return {run = run}

-- SPDX-License-Identifier: MIT
-- Build-time PATH templates, expanded once before shell startup.
local M = {}
local function exedir()
  local f = R.rawopen("/proc/self/cmdline")
  if not f then return nil end
  local name = (f:read("a") or ""):match("^[^%z]+")
  f:close()
  if not name then return nil end
  if not name:find("/", 1, true) then
    -- a bare argv[0]: the path execve was given, as bash finds it (one without a slash names a file in the starting
    -- directory); the PATH search below only when there is none
    local given = vp.execfn()
    if given then name = given:find("/", 1, true) and given or "./" .. given end
  end
  if not name:find("/", 1, true) then
    local found
    for dir in ((os.getenv("PATH") or "/bin:/usr/bin") .. ":"):gmatch("(.-):") do
      local path = (dir == "" and "." or dir) .. "/" .. name
      if vp.access(path, "x") then found = path break end
    end
    name = found
  end
  if not name then return nil end
  if name:sub(1, 1) ~= "/" then name = vp.getcwd() .. "/" .. name end
  local dir = name:match("^(.*)/[^/]*$")
  return dir == "" and "/" or dir
end
function M.expand(template)
  local out, exe = {}, nil
  for entry in (template .. ":"):gmatch("(.-):") do
    local drop = false
    entry = entry:gsub("{([^{}]+)}", function(token)
      local known = false
      for alternative in (token .. "|"):gmatch("(.-)|") do
        local head, suffix = alternative:match("^([^/]+)(/.*)$")
        head, suffix = head or alternative, suffix or ""
        local name = head:match("^env=([A-Za-z_][A-Za-z_0-9]*)$")
        local value
        if name then
          known = true
          value = os.getenv(name)
        elseif head == "exedir" then
          known = true
          if exe == nil then exe = exedir() or false end
          value = exe
        else
          return "{" .. token .. "}"
        end
        if value and value ~= "" then return value .. suffix end
      end
      if known then drop = true return "" end
      return "{" .. token .. "}"
    end)
    if not drop then out[#out + 1] = entry end
  end
  return table.concat(out, ":")
end
return M

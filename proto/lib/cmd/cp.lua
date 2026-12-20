-- SPDX-License-Identifier: MIT
-- Explicit sparse copies to a new regular file. The native copier already handles auto.
local R = ...
local dfs = require "dfs"

local function sparse(a)
  local mode = a[2] and a[2]:match("^%-%-sparse=(%a+)$")
  if mode ~= "always" and mode ~= "never" and mode ~= "auto" then return end
  local i = a[3] == "--" and 4 or 3
  if #a ~= i+1 or i == 3 and (a[i]:match("^%-") or a[i+1]:match("^%-")) then return end
  return mode, a[i], a[i+1]
end

local function accepts(a)
  local mode, src, dst = sparse(a)
  if not mode then return R.need("tbopts").accepts(a) end
  if mode == "auto" then return true end
  local st = dfs.stat(src)
  return st and st.type == "f" and not dfs.stat(dst, true)
end

local function transfer(input, output, holes)
  local trailing = false
  while true do
    local data, err = vp.read(input, 65536)
    if not data then return nil, err end
    if data == "" then break end
    local ok
    trailing = holes and not data:find("[^%z]")
    if trailing then
      ok, err = vp.seek(output, #data, "cur")
    else
      ok, err = vp.write(output, data)
    end
    if not ok then return nil, err end
  end
  if trailing then
    local pos, err = vp.seek(output, -1, "cur")
    if not pos then return nil, err end
    return vp.write(output, "\0")
  end
  return true
end

local function copy(input, dst, holes)
  local st, err = dfs.fstat2(input)
  if not st or st.type ~= "f" then return nil, err or "expected regular file" end
  local entry <close>, msg = dfs.hold(dst, false)
  if not entry then return nil, msg end
  local output, e = entry:open("wx", st.mode & 511)
  if not output then return nil, e end
  local ok, why = transfer(input, output, holes)
  local closed, reason = dfs.closefd(output)
  return ok and closed, why or reason
end

local function run(S, a)
  local mode, src, dst = sparse(a)
  if mode == "auto" then a = {"cp", "--", src, dst} end
  if not mode or mode == "auto" then return R.exec(S, a, nil, "util", {"applet"}) end
  local input, err = vp.open(src, "r")
  local ok
  if input then
    ok, err = copy(input, dst, mode == "always")
    vp.close(input)
  end
  if ok then return 0 end
  vp.write(2, "cp: " .. (input and dst or src) .. ": " .. tostring(err) .. "\n")
  return 1
end

return {accepts=accepts, run=run}

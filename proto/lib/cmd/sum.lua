-- SPDX-License-Identifier: MIT
-- sum [-rs] [FILE...]: the BSD (default, -r) or System V (-s) 16-bit checksum and block count, as GNU sum. MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function bsd(s)
  local c = 0
  for k = 1, #s do
    c = (c >> 1) + ((c & 1) << 15)
    c = (c + s:byte(k)) & 0xffff
  end
  return string.format("%05d %5d", c, (#s + 1023) // 1024)
end

local function sysv(s)
  local t = 0
  for k = 1, #s do t = t + s:byte(k) end
  local r = (t & 0xffff) + ((t & 0xffffffff) >> 16)
  return string.format("%d %d", (r & 0xffff) + (r >> 16), (#s + 511) // 512)
end

local function run(S, a)
  local files, f, i = {}, bsd, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #files + 1, files)
      break
    elseif x == "-s" or x == "--sysv" then f = sysv
    elseif x == "-r" then f = bsd
    elseif x:match("^%-.") then
      H.fail("sum: invalid option -- '" .. x:sub(2, 2) .. "'\nTry 'sum --help' for more information.", 1)
    else files[#files + 1] = x end
    i = i + 1
  end
  local status = 0
  if #files == 0 then files[1] = "-" end
  for _, name in ipairs(files) do
    local data, e = H.read(name)
    if not data then
      vp.write(2, "sum: " .. name .. ": " .. tostring(e) .. "\n")
      status = 1
    else
      vp.write(1, f(data) .. (name ~= "-" and (" " .. name) or "") .. "\n")
    end
  end
  return status
end

return {run = run}

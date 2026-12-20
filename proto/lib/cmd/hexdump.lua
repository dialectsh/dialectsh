-- SPDX-License-Identifier: MIT
-- One integer format unit, for reading binary fields. Leave compound formats to the host.
local R = ...
local function parse(a)
  local i, limit, verbose, format = 2, math.maxinteger
  while a[i] do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    elseif x == "-v" then
      verbose = true
    elseif x:match("^%-[ne]") then
      local value = x:sub(3)
      if value == "" then
        i = i + 1
        value = a[i]
        if not value then return end
      end
      if x:sub(2,2) == "n" then
        limit = value:match("^%d+$") and math.tointeger(value)
        if not limit then return end
      elseif format then
        return
      else
        format = value
      end
    elseif x:sub(1,1) == "-" and x ~= "-" then
      return
    else
      break
    end
    i = i + 1
  end
  if not format or a[i+1] then return end
  local spec, fmt, suffix = format:match('^%s*([1/248]*)%s*"(%%0?%d?%d?[diuoxX])([^"%%]*)"%s*$')
  if not spec then return end
  local bytes = spec == "" and 4 or tonumber(spec:match("^1?/([1248])$"))
  if not bytes or suffix:gsub("\\[nt]", ""):find("\\", 1, true) then return end
  local code = fmt:match("[di]$") and "i" or "I"
  return {bytes=bytes, unpack=code .. bytes, fmt=fmt, suffix=suffix:gsub("\\n","\n"):gsub("\\t","\t"),
    file=a[i] or "-", limit=limit, verbose=verbose}
end

local function dump(fd, o)
  local carry, last, repeated = ""
  while o.limit > 0 or carry ~= "" do
    local data, err = vp.read(fd, math.min(8192, o.limit))
    if not data then return nil, err end
    o.limit = o.limit - #data
    local eof = data == "" or o.limit == 0
    data = carry .. data
    local stop = eof and #data or #data - #data % o.bytes
    local output = {}
    for i = 1, stop, o.bytes do
      local word = data:sub(i, i + o.bytes - 1)
      if not o.verbose and word == last then
        if not repeated then output[#output+1] = "*\n" end
        repeated = true
      else
        last, repeated = word, false
        local n = string.unpack(o.unpack, word .. string.rep("\0", o.bytes - #word))
        output[#output+1] = string.format(o.fmt, n) .. o.suffix
      end
    end
    local ok, e = vp.write(1, table.concat(output))
    if not ok then return nil, e end
    if eof then break end
    carry = data:sub(stop+1)
  end
  return true
end

local function run(S, a)
  local o = parse(a)
  if not o then return R.exec(S, a, nil, "util", {"applet"}) end
  local fd, err = 0
  if o.file ~= "-" then fd, err = vp.open(o.file, "r") end
  local ok
  if fd then
    ok, err = dump(fd, o)
    if o.file ~= "-" then vp.close(fd) end
  end
  if ok then return 0 end
  vp.write(2, "hexdump: " .. o.file .. ": " .. tostring(err) .. "\n")
  return 1
end

return {run=run, accepts=function(a) return parse(a) ~= nil or R.need("tbopts").accepts(a) end}

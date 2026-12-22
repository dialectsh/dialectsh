-- SPDX-License-Identifier: MIT
-- unexpand [-a] [--first-only] [-t N|LIST] [FILE...]: blanks that reach a tab stop become a tab, the leading ones only
-- unless -a (or -t) asks for all, as GNU unexpand. MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function usage(msg)
  H.fail("unexpand: " .. msg .. "\nTry 'unexpand --help' for more information.", 1)
end

local function stops(o, v)
  for n in (v .. ","):gmatch("([^, ]*)[, ]") do
    if not n:match("^%d+$") or tonumber(n) == 0 then H.fail("unexpand: tab size contains invalid character(s): '" .. v .. "'", 1) end
    o.stops[#o.stops + 1] = tonumber(n)
  end
  o.all = not o.first
end

local function parse(a)
  local o, files, i = {stops = {}}, {}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #files + 1, files)
      break
    elseif x == "-a" or x == "--all" then o.all = true
    elseif x == "--first-only" then o.first, o.all = true, false
    elseif x:match("^%-%-tabs=") then stops(o, x:sub(8))
    elseif x == "-t" or x == "--tabs" then
      i = i + 1
      if not a[i] then usage("option requires an argument -- 't'") end
      stops(o, a[i])
    elseif x:match("^%-t") then stops(o, x:sub(3))
    elseif x:match("^%-%d[%d,]*$") then stops(o, x:sub(2))
    elseif x:match("^%-%-") then usage("unrecognized option '" .. x .. "'")
    elseif x:match("^%-.") then usage("invalid option -- '" .. x:sub(2, 2) .. "'")
    else files[#files + 1] = x end
    i = i + 1
  end
  if #o.stops == 0 then o.stops[1] = 8 end
  if #files == 0 then files[1] = "-" end
  return o, files
end

-- the next tab stop after column col, or nil past the last one of a list
local function nextstop(o, col)
  local t = o.stops
  if #t == 1 then return col + t[1] - col % t[1] end
  for _, s in ipairs(t) do
    if s > col then return s end
  end
end

local function line(o, s)
  local out, pend, col, lead = {}, {}, 0, true
  local function flush()
    for _, c in ipairs(pend) do out[#out + 1] = c end
    pend = {}
  end
  for p = 1, #s do
    local c = s:sub(p, p)
    if (c == " " or c == "\t") and (o.all or lead) then
      local stop = nextstop(o, col)
      if not stop then
        flush()
        out[#out + 1] = c
        col = col + 1
      else
        col = c == " " and col + 1 or stop
        pend[#pend + 1] = c
        if col == stop then
          if #pend > 1 or c == "\t" then out[#out + 1] = "\t" else out[#out + 1] = " " end
          pend = {}
        end
      end
    else
      flush()
      out[#out + 1] = c
      col = c == "\b" and math.max(col - 1, 0) or col + 1
      lead = false
    end
  end
  flush()
  return table.concat(out)
end

local function run(S, a)
  local o, files = parse(a)
  local status = 0
  for _, f in ipairs(files) do
    local data, e = H.read(f)
    if not data then
      vp.write(2, "unexpand: " .. f .. ": " .. tostring(e) .. "\n")
      status = 1
    else
      local out = {}
      for l, nl in data:gmatch("([^\n]*)(\n?)") do
        if l == "" and nl == "" then break end
        out[#out + 1] = line(o, l) .. nl
      end
      if not vp.write(1, table.concat(out)) then return 1 end
    end
  end
  return status
end

return {run = run}

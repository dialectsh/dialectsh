-- SPDX-License-Identifier: MIT
-- comm [-123z] [--check-order|--nocheck-order] [--output-delimiter=STR] [--total] FILE1 FILE2: the lines only in
-- FILE1, only in FILE2 and in both, as GNU comm. Lines compare as bytes. Without --check-order or --nocheck-order the
-- order is checked once a line has been only in one file, told once per file and the status is 1 at the end;
-- --check-order stops at the first line out of order. MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function usage(msg)
  H.fail("comm: " .. msg .. "\nTry 'comm --help' for more information.", 1)
end

local LONG = {["check-order"] = "C", ["nocheck-order"] = "N", ["output-delimiter"] = "d", ["total"] = "t",
  ["zero-terminated"] = "z"}

local function parse(a)
  local o, ops, i = {}, {}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #ops + 1, ops)
      break
    elseif x:match("^%-%-.") then
      local name, eq, v = x:match("^%-%-([^=]+)(=?)(.*)$")
      local k
      for l, s in pairs(LONG) do
        if l == name then k = s break end
        if l:sub(1, #name) == name then
          if k then usage("option '" .. x .. "' is ambiguous") end
          k = s
        end
      end
      if not k then usage("unrecognized option '" .. x .. "'") end
      if k == "d" then
        if eq == "" then
          i = i + 1
          v = a[i]
          if not v then usage("option '--output-delimiter' requires an argument") end
        end
        if o.d and o.d ~= v then H.fail("comm: multiple output delimiters specified", 1) end
        o.d = v
      else
        o[k] = true
      end
    elseif x:match("^%-.") then
      for c in x:sub(2):gmatch(".") do
        if not ("123z"):find(c, 1, true) then usage("invalid option -- '" .. c .. "'") end
        o[c] = true
      end
    else
      ops[#ops + 1] = x
    end
    i = i + 1
  end
  if #ops < 2 then usage(#ops == 0 and "missing operand" or "missing operand after '" .. ops[1] .. "'") end
  if #ops > 2 then usage("extra operand '" .. ops[3] .. "'") end
  return o, ops
end

-- the lines of a file, without their ends
local function lines(path, eol)
  local data, e = H.read(path)
  if not data then H.fail("comm: " .. path .. ": " .. tostring(e), 1) end
  local t, p = {}, 1
  while p <= #data do
    local q = data:find(eol, p, true)
    if not q then
      t[#t + 1] = data:sub(p)
      break
    end
    t[#t + 1] = data:sub(p, q - 1)
    p = q + 1
  end
  return t
end

local function run(S, a)
  local o, ops = parse(a)
  local eol = o.z and "\0" or "\n"
  local d = o.d or "\t"
  if d == "" then d = "\0" end
  local f = {lines(ops[1], eol), lines(ops[2], eol)}
  local pos, n, out = {1, 1}, {0, 0, 0}, {}
  local unpaired, warned, bad = false, {}, false
  local pre = {"", o["1"] and "" or d, (o["1"] and "" or d) .. (o["2"] and "" or d)}
  local function put(col, s)
    n[col] = n[col] + 1
    if not o[tostring(col)] then out[#out + 1] = pre[col] .. s .. eol end
  end
  -- advance file k past its line, checking the order of the next one
  local function step(k)
    local cur = f[k][pos[k]]
    pos[k] = pos[k] + 1
    local nxt = f[k][pos[k]]
    if nxt and not o.N and (o.C or unpaired) and not warned[k] and nxt < cur then
      warned[k], bad = true, true
      vp.write(1, table.concat(out))
      out = {}
      vp.write(2, "comm: file " .. k .. " is not in sorted order\n")
      if o.C then error({k = "exit", n = 1}, 0) end
    end
  end
  while f[1][pos[1]] or f[2][pos[2]] do
    local x, y = f[1][pos[1]], f[2][pos[2]]
    if x and (not y or x < y) then
      unpaired = true
      put(1, x)
      step(1)
    elseif y and (not x or y < x) then
      unpaired = true
      put(2, y)
      step(2)
    else
      put(3, x)
      step(1)
      step(2)
    end
  end
  if o.t then out[#out + 1] = n[1] .. d .. n[2] .. d .. n[3] .. d .. "total" .. eol end
  if not vp.write(1, table.concat(out)) then return 1 end
  if bad then
    vp.write(2, "comm: input is not in sorted order\n")
    return 1
  end
  return 0
end

return {run = run}

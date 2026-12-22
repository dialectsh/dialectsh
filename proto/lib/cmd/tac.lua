-- SPDX-License-Identifier: MIT
-- tac [-br] [-s SEP] [FILE...]: each file's records in reverse order, as GNU tac. A record ends with its separator
-- (newline by default); with -b the separator starts the record after it instead; with -r SEP is a regular expression
-- (basic syntax). MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function usage(msg)
  H.fail("tac: " .. msg .. "\nTry 'tac --help' for more information.", 1)
end

local LONG = {before = "b", regex = "r", separator = "s"}

local function parse(a)
  local o, files, i = {s = "\n"}, {}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #files + 1, files)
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
      if k == "s" then
        if eq == "" then
          i = i + 1
          v = a[i]
          if not v then usage("option '--separator' requires an argument") end
        end
        o.s = v
      else
        o[k] = true
      end
    elseif x:match("^%-.") then
      local p = 2
      while p <= #x do
        local c = x:sub(p, p)
        if c == "s" then
          local v = x:sub(p + 1)
          if v == "" then
            i = i + 1
            v = a[i]
            if not v then usage("option requires an argument -- 's'") end
          end
          o.s = v
          break
        elseif c == "b" or c == "r" then o[c] = true
        else usage("invalid option -- '" .. c .. "'") end
        p = p + 1
      end
    else
      files[#files + 1] = x
    end
    i = i + 1
  end
  if o.s == "" then H.fail("tac: separator cannot be empty", 1) end
  if #files == 0 then files[1] = "-" end
  return o, files
end

-- GNU tac's regular expression syntax as an extended one (the engine reads extended syntax): + and ? repeat, \( \)
-- and \| group and alternate; \+ \? and plain ( ) | { } and \{ \} are the characters themselves
local function basic(s)
  local out, escaped, bracket = {}, false, false
  for c in s:gmatch(".") do
    if escaped then
      out[#out + 1] = c:match("[()|]") and c or "\\" .. c
      escaped = false
    elseif c == "\\" and not bracket then escaped = true
    else
      if c == "[" then bracket = true elseif c == "]" then bracket = false end
      out[#out + 1] = not bracket and c:match("[(){}|]") and "\\" .. c or c
    end
  end
  return table.concat(out)
end

-- the next separator at or after p: its first and last byte
local function nextsep(o, re, data, p)
  if not re then
    local q = data:find(o.s, p, true)
    return q, q and q + #o.s - 1
  end
  local m, at = vp.regex(re, data:sub(p))
  if m == nil then H.fail("tac: " .. tostring(at), 1) end
  if not m or m[0] == "" then return nil end
  return p + at[1] - 1, p + at[2] - 1
end

-- -r: GNU tac searches from the end backwards, so a separator is the longest match at the last place one starts
-- before the previous separator (a1b22c with [0-9]+ has the separators 1, 2 and 2): every place a match starts,
-- then from the last one back, the match there that ends before the separator after it
local function regexseps(o, re, data)
  local starts, p = {}, 1
  while p <= #data do
    local q = nextsep(o, re, data, p)
    if not q then break end
    starts[#starts + 1] = q
    p = q + 1
  end
  local seps, limit, anchored = {}, #data + 1, "^(" .. re .. ")"
  for k = #starts, 1, -1 do
    local q = starts[k]
    if q < limit then
      local m = vp.regex(anchored, data:sub(q, limit - 1))
      if m and m[0] ~= "" then
        table.insert(seps, 1, {q, q + #m[0] - 1})
        limit = q
      end
    end
  end
  return seps
end

local function tac(o, re, data)
  -- the separators, in order
  local seps, p = {}, 1
  while not re and p <= #data do
    local q, e = nextsep(o, re, data, p)
    if not q then break end
    seps[#seps + 1] = {q, e}
    p = e + 1
  end
  if re then seps = regexseps(o, re, data) end
  -- the records: each ends with its separator, or with -b starts with it
  local recs, start = {}, 1
  for _, sp in ipairs(seps) do
    if o.b then
      recs[#recs + 1] = data:sub(start, sp[1] - 1)
      start = sp[1]
    else
      recs[#recs + 1] = data:sub(start, sp[2])
      start = sp[2] + 1
    end
  end
  recs[#recs + 1] = data:sub(start)
  local out = {}
  for k = #recs, 1, -1 do out[#out + 1] = recs[k] end
  return table.concat(out)
end

local function run(S, a)
  local o, files = parse(a)
  local re = o.r and basic(o.s) or nil
  local status = 0
  for _, f in ipairs(files) do
    local data, e = H.read(f)
    if not data then
      vp.write(2, "tac: failed to open '" .. f .. "' for reading: " .. tostring(e) .. "\n")
      status = 1
    elseif not vp.write(1, tac(o, re, data)) then
      return 1
    end
  end
  return status
end

return {run = run}

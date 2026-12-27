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

-- the end of the bracket expression that starts at I of S, or nil
local function bracketend(s, i)
  local p = i + 1
  if s:sub(p, p) == "^" then p = p + 1 end
  if s:sub(p, p) == "]" then p = p + 1 end
  while p <= #s do
    local kind = s:match("^%[([:.=])", p)
    local close = kind and s:find(kind .. "]", p + 2, true)
    if close then p = close + 2
    elseif s:sub(p, p) == "]" then return p
    else p = p + 1 end
  end
end

-- GNU tac's regular expression syntax as an extended one (vp.regback reads extended syntax): + and ? repeat, \( \)
-- and \| group and alternate; \+ \? and plain ( ) | { } and \{ \} are the characters themselves, and so are * + ?
-- with nothing before them, ^ that is not at the start and $ that is not at the end (of the expression, a group or an
-- alternative). [^x] matches a newline, which . does not (nor does [^x] of an engine that knows lines)
local function basic(s)
  local out, i, start, group, groups = {}, 1, true, 0, {}
  while i <= #s do
    local c, now = s:sub(i, i), false
    if c == "\\" and i < #s then
      i = i + 1
      c = s:sub(i, i)
      if c == "(" then
        -- (the groups made here for [^x] shift the numbers of the expression's own)
        group = group + 1
        groups[#groups + 1] = group
      elseif c:match("[1-9]") then c = tostring(groups[tonumber(c)] or c) end
      now = c == "(" or c == "|"
      out[#out + 1] = c:match("[()|]") and c or "\\" .. c
    elseif c == "[" then
      local last = bracketend(s, i) or #s
      local set = s:sub(i, last)
      if set:sub(2, 2) == "^" and not set:find("\n", 1, true) then
        group = group + 1
        set = "(" .. set .. "|\n)"
      end
      out[#out + 1] = set
      i = last
    elseif c == "^" and start then
      out[#out + 1] = c
      now = true
    elseif c == "$" and (i == #s or s:match("^\\[)|]", i + 1)) then out[#out + 1] = c
    else out[#out + 1] = (c:match("[(){}|^$]") or start and c:match("[*+?]")) and "\\" .. c or c end
    start = now
    i = i + 1
  end
  return table.concat(out)
end

-- the separators of DATA in order, {first, last byte, first, last, ...}, from BACK, which has them from the end back
local function inorder(back)
  local seps = {}
  for k = #back - 1, 1, -2 do
    seps[#seps + 1] = back[k]
    seps[#seps + 1] = back[k + 1]
  end
  return seps
end

-- GNU tac searches from the end backwards: of xaaay the separator aa is the later one
local function plainseps(sep, data)
  local starts, q = {}, data:find(sep, 1, true)
  while q do
    starts[#starts + 1] = q
    q = data:find(sep, q + 1, true)
  end
  local back, limit = {}, #data + 1
  for k = #starts, 1, -1 do
    local first, last = starts[k], starts[k] + #sep - 1
    if last < limit then
      back[#back + 1] = first
      back[#back + 1] = last
      limit = first
    end
  end
  return inorder(back)
end

-- -r: likewise, so a separator is the longest match at the last place one starts before the previous separator
-- (a1b22c with [0-9]+ has the separators 1, 2 and 2)
local function regexseps(re, data, ctype)
  local back, from, limit = {}, #data, #data + 1
  while from > 0 do
    local found, nxt = vp.regback(re, data, from, limit, ctype)
    if not found then H.fail("tac: " .. tostring(nxt), 1) end
    table.move(found, 1, #found, #back + 1, back)
    limit, from = back[#back - 1] or limit, nxt
  end
  return inorder(back)
end

local function tac(o, re, data, ctype)
  local seps = re and regexseps(re, data, ctype) or plainseps(o.s, data)
  -- the records: each ends with its separator, or with -b starts with it
  local recs, start = {}, 1
  for k = 1, #seps, 2 do
    local stop = o.b and seps[k] - 1 or seps[k + 1]
    recs[#recs + 1] = data:sub(start, stop)
    start = stop + 1
  end
  recs[#recs + 1] = data:sub(start)
  local out = {}
  for k = #recs, 1, -1 do out[#out + 1] = recs[k] end
  return table.concat(out)
end

local function why(f, e, opened)
  if not opened then return "failed to open '" .. f .. "' for reading: " .. tostring(e) end
  return (f == "-" and "'standard input'" or f) .. ": read error: " .. tostring(e)
end

local function run(S, a)
  local o, files = parse(a)
  local re = o.r and basic(o.s) or nil
  local ctype = re and H.locale(S)
  local status = 0
  for _, f in ipairs(files) do
    local data, e, opened = H.read(f)
    if not data then
      vp.write(2, "tac: " .. why(f, e, opened) .. "\n")
      status = 1
    elseif not vp.write(1, tac(o, re, data, ctype)) then
      return 1
    end
  end
  return status
end

return {run = run}

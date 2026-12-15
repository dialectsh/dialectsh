-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- clilib.opt: command-line options exactly as glibc's getopt_long (permutation, clusters, --opt=val, abbreviations,
-- optional arguments, "--"), with its messages. Pure Lua, no other module.
--
--   local spec = opt.spec {
--     { "a", "all" },                          -- a flag: names of one byte are short, longer ones long
--     { "o", "output", arg = true },           -- required argument
--     { "color", "colour", arg = "?" },        -- optional argument (--color=x or -cx only)
--     { "v", "verbose", count = true },        -- number of times given
--     { "e", "expr", arg = true, multi = true },     -- list of all values
--     { "w", arg = true, parse = function(s) ... return value or nil, "message" end },
--   }
--   local o, operands = opt.parse(spec, argv [, how])     -- o.all, o.output (key = row.key, else the first long name)
--                                                         -- nil, message     on the first wrong option
--   for row, value, name, at in opt.each(spec, argv, how, operands) do ... end  -- in order; row == nil never; a wrong
--                                                         -- option gives row = false, value = message, and goes on;
--                                                         -- at = index in argv of the word that held the value (or the
--                                                         -- option, or the operand); operands after "--" go to operands
-- how.mode: "permute" (default), "+" (stop at the first operand), "-" (operands are items too: row = opt.OPERAND)
-- how.posixly: POSIXLY_CORRECT is set (default: from the environment); turns "permute" into "+"
-- how.numeric: key for an argument that is exactly -NUM ("numeric = 'lines'": o.lines = 12)
-- Not here, on purpose: "W;", single-dash long options, git's --no-X. spec() refuses what it does not know.
local M = { OPERAND = { key = "operand", operand = true } }

local KNOWN = { arg = 1, key = 1, multi = 1, count = 1, parse = 1 }
function M.spec(rows)
  local s = { short = {}, long = {}, rows = rows }
  for i, r in ipairs(rows) do
    for k in pairs(r) do if type(k) == "string" and not KNOWN[k] then error("option " .. i .. ": unknown field '" .. k .. "'", 2) end end
    if r.arg ~= nil and r.arg ~= true and r.arg ~= "?" and r.arg ~= false then error("option " .. i .. ": arg must be true or '?'", 2) end
    if not r.arg and (r.parse or r.multi) then error("option " .. i .. ": parse and multi need arg", 2) end
    if r.arg and r.count then error("option " .. i .. ": count excludes arg", 2) end
    if not r[1] then error("option " .. i .. " has no name", 2) end
    for _, n in ipairs(r) do
      if #n == 1 then
        if n:find("[:;%-]") or s.short[n] then error("option " .. i .. ": bad or repeated short name '" .. n .. "'", 2) end
        s.short[n] = r
      else
        if n == "" or n:find("=", 1, true) then error("option " .. i .. ": bad name", 2) end
        for _, l in ipairs(s.long) do if l.name == n then error("option " .. i .. ": repeated name '" .. n .. "'", 2) end end
        s.long[#s.long + 1] = { name = n, row = r }
      end
    end
    if not r.key then for _, n in ipairs(r) do if #n > 1 then r.key = n break end end end
    r.key = r.key or r[1]
  end
  return s
end

-- the argument a row takes, as a number: none 0, required 1, optional 2
local function argkind(r) return r.arg == true and 1 or r.arg == "?" and 2 or 0 end
-- two long entries name one option: the same row, or rows with the same key that take the same kind of argument
local function same(a, b) return a.row == b.row or (a.row.key == b.row.key and argkind(a.row) == argkind(b.row)) end

-- the long entry {name=, row=} that --NAME selects: an exact name, else the only option whose names begin with NAME
-- (candidates in declaration order). -> entry | nil, message (WHOLE: the word after "--", "=VALUE" included)
local function lookup(s, name, whole)
  local cands = {}
  for _, l in ipairs(s.long) do
    if l.name == name then return l end
    if l.name:sub(1, #name) == name then cands[#cands + 1] = l end
  end
  local first = cands[1]
  if not first then return nil, "unrecognized option '--" .. whole .. "'" end
  local others = {}
  for k = 2, #cands do
    if not same(first, cands[k]) then others[#others + 1] = " '--" .. cands[k].name .. "'" end
  end
  if #others == 0 then return first end
  return nil, "option '--" .. whole .. "' is ambiguous; possibilities: '--" .. first.name .. "'" .. table.concat(others)
end

function M.each(s, argv, how, operands)
  how = how or {}; operands = operands or {}
  local mode = how.mode or "permute"
  if mode ~= "permute" and mode ~= "+" and mode ~= "-" then error("bad mode", 2) end
  local posix = how.posixly; if posix == nil then posix = os.getenv("POSIXLY_CORRECT") ~= nil end
  if mode == "permute" and posix then mode = "+" end
  local i, n, cluster, ci = 1, #argv, nil, nil
  local num = how.numeric and { key = how.numeric }
  local function rest() while i <= n do operands[#operands + 1] = argv[i]; i = i + 1 end end
  return function()
    if not cluster then
      while true do
        if i > n then return nil end
        local a = argv[i]
        if a == "--" then i = i + 1; rest(); return nil end
        if #a > 1 and a:byte() == 45 then break end
        if mode == "+" then rest(); return nil end
        i = i + 1
        if mode == "-" then return M.OPERAND, a, a, i - 1 end
        operands[#operands + 1] = a
      end
      local a = argv[i]
      if a:sub(1, 2) == "--" then
        i = i + 1
        local whole = a:sub(3)
        local name, val = whole:match("^([^=]*)=(.*)$")
        local l, msg = lookup(s, name or whole, whole)
        if not l then return false, msg, a end
        local r = l.row
        if val then
          if not r.arg then return false, "option '--" .. l.name .. "' doesn't allow an argument", a end
        elseif r.arg == true then
          if i > n then return false, "option '--" .. l.name .. "' requires an argument", a end
          val = argv[i]; i = i + 1
        end
        return r, val, "--" .. l.name, i - 1
      end
      if num and a:find("^%-%d+$") then i = i + 1; return num, math.tointeger(a:sub(2)) or a:sub(2), a, i - 1 end
      cluster, ci = a:sub(2), i
    end
    local c = cluster:sub(1, 1); cluster = cluster:sub(2)
    local r, val, at = s.short[c], nil, ci
    local tail = cluster
    if cluster == "" then cluster = nil; i = i + 1 end
    if not r then return false, "invalid option -- '" .. c .. "'", "-" .. c end
    if r.arg then
      if tail ~= "" then val = tail; cluster = nil; i = i + 1
      elseif r.arg == true then
        if i > n then return false, "option requires an argument -- '" .. c .. "'", "-" .. c end
        val = argv[i]; at = i; i = i + 1
      end
    end
    return r, val, "-" .. c, at
  end
end

-- store one option into o: -> true | nil, message
function M.store(o, row, value, name)
  local v = value
  if row.parse and value then
    local msg; v, msg = row.parse(value)
    if v == nil then return nil, msg or ("invalid argument '" .. value .. "' for '" .. name .. "'") end
  end
  if row.count then o[row.key] = (o[row.key] or 0) + 1
  else
    if v == nil then v = true end
    if row.multi then local t = o[row.key] or {}; t[#t + 1] = v; o[row.key] = t else o[row.key] = v end
  end
  return true
end

function M.parse(s, argv, how)
  local o, operands = {}, {}
  for row, value, name in M.each(s, argv, how, operands) do
    if not row then return nil, value end
    if row.operand then operands[#operands + 1] = value
    else
      local ok, msg = M.store(o, row, value, name)
      if not ok then return nil, msg end
    end
  end
  return o, operands
end

return M

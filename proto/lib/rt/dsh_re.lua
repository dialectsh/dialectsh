-- SPDX-License-Identifier: MIT
-- runtime of dsh `re { }` blocks: PCRE2 patterns with Kotlin-style methods. MIT
-- Positions are 0-based and count characters (spec/10 "Strings"); a match is a map [value: text, start: i, end: j (exclusive), groups: [whole, 1, 2, …]],
-- and named: [name: text] when the pattern names groups.
local M = {}
local PC
-- a pattern's own errors, before it is made (the runtime below, and dialectsh --check): -> nil, or the message and
-- the byte offset in pat where PCRE2 stopped (nil when it is the whole pattern), and the compiled handle and names
function M.syntax(pat, flags)
  PC = PC or require("pcre")
  -- \C matches one byte: a match could end inside a character
  local i = 1 while true do i = pat:find("\\", i) if not i then break end
    if pat:sub(i + 1, i + 1) == "C" then return "re: \\C (one byte) is not allowed; positions count characters", i - 1 end i = i + 2 end
  local h, e, off = PC.compile(pat, "u" .. flags)
  if not h then return "re: " .. tostring(e), off end
  local names, dup = h:names()
  if dup then return "re: a group name is used twice; give each group its own name" end
  return nil, nil, h, names end
function M.new(d, E, DM, S)
  PC = PC or require("pcre")
  local fail, failat, str = DM.fail, DM.failat, DM.str
  local REX = {__name = "regex"}
  local RM = {}
  REX.__index = RM
  REX.__tostring = function(r) return r.pattern end
  local cache, cached = {}, 0                     -- patterns made from values (${ }, toRegex) could grow it without end: at most 500
  local function compile(line, pat, flags)
    local key = flags .. "\0" .. pat
    local r = cache[key] if r then return r end
    local function err(m) if line then failat(line, m) else fail(m) end end   -- no line: s.toRegex(), the script's current line
    local m, off, h, names = M.syntax(pat, flags)
    -- PCRE2's offset in the pattern is part of its message here
    if m then err(m .. (off and not m:find("^re: \\C") and " (at " .. off .. ")" or "")) end
    local order = {} for n, g in pairs(names) do order[#order + 1] = {n, g} end table.sort(order, function(x, y) return x[2] < y[2] end)
    r = setmetatable({pattern = pat, h = h, flags = flags, names = #order > 0 and order or nil}, REX)
    if cached >= 500 then cache, cached = {}, 0 end cache[key] = r cached = cached + 1 return r end
  local o = {}
  function o.check(line, pat, flags)
    if pat == "" then
      failat(line, "re { } is empty, which matches between every two characters; the blanks at its ends are not part of it: a space is [ ] or \\x20")
    end
    compile(line, pat, flags) end
  o.get = compile
  function o.from(pat) if type(pat) ~= "string" then fail("toRegex needs a string") end return compile(nil, pat, "") end
  function o.sample() return compile(0, "x", "") end   -- for the editor: a regex value
  local META = "[%^%$%.%|%?%*%+%(%)%[%]{}\\]"
  function o.make(line, flags, ...)
    local t = {}
    for i = 1, select("#", ...) do local x = select(i, ...)
      local boxed, v = DM.unbox(x)
      if not boxed then t[#t + 1] = x
      elseif v == nil then failat(line, "re: null in ${ }")
    elseif getmetatable(v) == REX then
      t[#t + 1] = v.flags:find("x") and "(?x:" .. v.pattern .. "\n)" or "(?-x:" .. v.pattern .. ")"   -- a regex goes in as pattern
      else local s = str(v):gsub(META, "\\%0")
        -- '#' and blanks always (an inline (?x) is not known here, and there they are syntax), and the whole
        -- value in (?:…), so it never joins the token before it (\1 then 1, not \11) or gives a quantifier to it
        s = s:gsub("[%s#]", function(c) return c == "#" and "\\#" or string.format("\\x%02x", c:byte()) end)
        t[#t + 1] = "(?:" .. s .. ")" end end
    return compile(line, table.concat(t), flags) end

  local function text(s, what) if type(s) ~= "string" then fail(what .. " needs a string, not " .. DM.kind(s)) end return s end
  local function find(r, s, init)                 -- init 1-based; -> first, last (inclusive), caps
    local res = table.pack(r.h:find(s, init))
    if res[1] == nil then if res[2] then fail("re: " .. tostring(res[2])) end return nil end
    return res end
  local function result(r, s, res)
    local m = DM.newmap() local a, z = res[1], res[2]
    DM.put(m, "value", s:sub(a, z)) DM.put(m, "start", DM.cindex(s, a)) DM.put(m, "end", DM.cindex(s, z + 1))
    local g = DM.newlist() g.n = 1 g[1] = s:sub(a, z)
    for i = 3, res.n do g.n = g.n + 1 g[g.n] = res[i] or nil end
    for i = res.n + 1, r.h:ncap() + 2 do g.n = g.n + 1 end
    DM.put(m, "groups", g)
    if r.names then local nm = DM.newmap()           -- (?<year>…): m.named.year; a record, so a misspelled name is an error
      for _, x in ipairs(r.names) do DM.put(nm, x[1], g[x[2] + 1]) end
      nm.cls, nm.cid = "Groups", "groups" DM.put(m, "named", nm) end
    m.cls, m.cid = "Match", "match"                 -- a record: m.groupValues (Kotlin) is an error that names the fields, not a quiet null
    return m end
  local function nextinit(s, a, z)                  -- after an empty match, step one character
    if z >= a then return z + 1 end
    if a > #s then return a + 1 end return DM.cend(s, a) + 1 end
  local function each(r, s, f)
    local init = 1
    while init <= #s + 1 do local res = find(r, s, init) if not res then return end
      if f(res) == false then return end
      init = nextinit(s, res[1], res[2]) end end
  function RM.find(r, s, start) text(s, "find") if start ~= nil and (not DM.isint(start) or start < 0) then fail("find: the start is a character index") end
    local res = find(r, s, start and DM.cbyte(s, start) or 1) return res and result(r, s, res) or nil end
  function RM.findAll(r, s) text(s, "findAll") local l = DM.newlist() each(r, s, function(res) l.n = l.n + 1 l[l.n] = result(r, s, res) end) return l end
  function RM.containsMatchIn(r, s) text(s, "containsMatchIn") return find(r, s, 1) ~= nil end
  function RM.matches(r, s)
    text(s, "matches")
    local res, err = r.h:exec(s, 1, "AE")
    if err then fail("re: " .. tostring(err)) end
    return res ~= nil end
  local function replace(r, s, with, how, once)
    text(s, how)
    local fn = type(with) == "function" and DM.cmdcheck(with, how)
    if not fn then text(with, how)
      -- Kotlin reads $1 / ${name} (a group) and \ (an escape) in a regex replacement; dsh puts the text in as it is: refused
      local c = with:match("%$[%d{]") or with:match("\\.?") or with:match("%$")
      if c then
        fail(how .. "(re, text) puts the text in as it is, but Kotlin (and sed) would read '" .. c .. "' in it"
            .. (c:find("^%$[%d{]") and " as a group" or c:find("^\\%d") and " (a group in sed, an escape in Kotlin)" or c:sub(1,
            1) == "\\" and " as an escape" or " (a lone $ is an error there)") .. "; for a group write a lambda: " .. how
            .. "(re) { it.groups[1] }; for the text as it is, give it from a lambda: " .. how .. "(re) { text }")
      end
    end
    local o, last, size = {}, 1, #s
    each(r, s, function(res) local w = fn and str(fn(result(r, s, res))) or with size = size + #w - (res[2] - res[1] + 1) DM.room(size, how)
      o[#o + 1] = s:sub(last, res[1] - 1) o[#o + 1] = w last = res[2] + 1 if once then return false end end)
    o[#o + 1] = s:sub(last)
    return table.concat(o) end
  function RM.replace(r, s, with) return replace(r, s, with, "replace") end
  function RM.replaceFirst(r, s, with) return replace(r, s, with, "replaceFirst", true) end
  function RM.split(r, s, limit)
    text(s, "split") limit = DM.limitof(limit)
    local l, last = DM.newlist(), 1
    each(r, s, function(res) if limit > 0 and l.n >= limit - 1 then return false end
      if res[2] >= res[1] or res[1] > last then l.n = l.n + 1 l[l.n] = s:sub(last, res[1] - 1) last = res[2] + 1 end end)
    l.n = l.n + 1 l[l.n] = s:sub(last)
    return l end
  function RM.toString(r) return r.pattern end
  -- the members a script sees: not h, whole, flags
  DM.register(REX, {name = "regex", m = RM, arity = {find = 2, findAll = 1, containsMatchIn = 1, matches = 1, replace = 2, replaceFirst = 2, split = 2,
      toString = 0}, get = {pattern = function(r)
    return r.pattern
  end}, str = function(r)
    return r.pattern
  end})
  return o end
return M

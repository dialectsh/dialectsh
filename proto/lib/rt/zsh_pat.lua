-- SPDX-License-Identifier: MIT
-- rt/zsh_pat.lua: zsh's glob flags (#b), (#m), (#s) and (#e) for lib/rt/zsh.lua (zshexpn, "Globbing Flags").
-- zp (rt/zsh.lua) writes a pattern with these flags as bash's pattern text with marks in it: \1 before a group
-- that captures, \2 for (#s), \3 for (#e), \4 when (#m) is on, \5 when (#b) is on. Such a pattern is matched here
-- as a POSIX extended regular expression (the vendored engine, leftmost longest), which also gives where each
-- group matched: $match, $mbegin and $mend for (#b), $MATCH, $MBEGIN and $MEND for (#m). MIT
local J = R.need("zsh_opts")
local concat, find, gsub, match, sub, X, Z = J.concat, J.find, J.gsub, J.match, J.sub, J.X, J.Z
local refuse = J.refuse

local P = {}
-- a regex that never matches: a character, then the start of the string
local NEVER = ".^"

-- a bracket expression of the pattern from i (at its [): the regex's, and where the pattern goes on
local function bracket(p, i)
  local j, n = i + 1, #p
  local neg = false
  local c = sub(p, j, j)
  if c == "!" or c == "^" then neg = true j = j + 1 end
  local items, rb, hy, caret = {}, false, false, false
  local first = true
  while j <= n do
    c = sub(p, j, j)
    if c == "]" and not first then break end
    first = false
    local cl = match(p, "^%[[:=.][^%]]*[:=.]%]", j)
    if cl then items[#items + 1] = cl j = j + #cl
    else
      local ch = c
      if c == "\\" and j < n then j = j + 1 ch = sub(p, j, j) end
      local hi = sub(p, j + 1, j + 1) == "-" and sub(p, j + 2, j + 2) or nil
      if hi and hi ~= "]" and hi ~= "" then
        local to = hi
        local k = j + 2
        if hi == "\\" then k = k + 1 to = sub(p, k, k) end
        items[#items + 1] = ch .. "-" .. to j = k + 1
      else
        if ch == "]" then rb = true elseif ch == "-" then hy = true elseif ch == "^" then caret = true
        else items[#items + 1] = ch end
        j = j + 1
      end
    end
  end
  if j > n then return nil end
  local body = concat(items)
  if not neg and not rb and not hy and body == "" and caret then return "\\^", j + 1 end
  return "[" .. (neg and "^" or "") .. (rb and "]" or "") .. body .. (caret and "^" or "") .. (hy and "-" or "") .. "]", j + 1
end

local SPECIAL = {}
for c in ("\\.[]()*+?{}|^$"):gmatch(".") do SPECIAL[c] = true end
local function lit(c) if SPECIAL[c] then return "\\" .. c end return c end

-- the pattern text as a regex for the whole of a string: (#s) holds only when atstart, (#e) when atend. Results:
-- the regex (nil when the pattern has a part no regex says: a !(...) group), and the group numbers that capture
local function ere(p, atstart, atend)
  local o, st, caps = {}, {}, {}
  local ng, cap = 0, false
  local i, n = 1, #p
  while i <= n do
    local c = sub(p, i, i)
    local nx = sub(p, i + 1, i + 1)
    if c == "\1" then cap = true i = i + 1
    elseif c == "\4" or c == "\5" then i = i + 1
    elseif c == "\2" then o[#o + 1] = atstart and "^" or NEVER i = i + 1
    elseif c == "\3" then o[#o + 1] = atend and "$" or NEVER i = i + 1
    elseif c == "\\" then o[#o + 1] = lit(nx) i = i + 2
    elseif nx == "(" and find("@*+?!", c, 1, true) then
      if c == "!" then return nil end
      ng = ng + 1
      if cap then caps[#caps + 1] = ng end
      cap = false
      st[#st + 1] = c == "@" and "" or c
      o[#o + 1] = "("
      i = i + 2
    elseif c == "|" and #st > 0 then o[#o + 1] = "|" i = i + 1
    elseif c == ")" and #st > 0 then
      o[#o + 1] = ")" .. table.remove(st)
      i = i + 1
    elseif c == "*" then o[#o + 1] = ".*" i = i + 1
    elseif c == "?" then o[#o + 1] = "." i = i + 1
    elseif c == "[" then
      local b, e = bracket(p, i)
      if b then o[#o + 1] = b i = e else o[#o + 1] = "\\[" i = i + 1 end
    else o[#o + 1] = lit(c) i = i + 1 end
  end
  return concat(o), caps
end

local cache = {}
local function compiled(S, p, atstart, atend)
  local k = (atstart and "s" or "-") .. (atend and "e" or "-") .. p
  local c = cache[k]
  if not c then
    local re, caps = ere(p, atstart, atend)
    if not re then refuse(S, "a negated pattern (^x) with the glob flags (#b), (#m), (#s) or (#e)") end
    c = {"^(" .. re .. ")$", caps}
    cache[k] = c
  end
  return c
end

-- byte offset k (from 0) of s as zsh counts it: characters in a multibyte locale
local function chpos(S, s, k)
  if not X.ismb(S) then return k end
  local _, c = gsub(sub(s, 1, k), "[^\128-\191]", "")
  return c
end

-- a match m (groups, and e where they are) of the part of w after byte offset off: the variables (#b) and (#m) set
local function setvars(S, p, w, off, m, e, caps)
  if find(p, "\4", 1, true) then
    local a, b = off + e[3], off + e[4]
    S.vars.MATCH = {v = m[1] or ""}
    S.vars.MBEGIN = {v = tostring(chpos(S, w, a - 1) + 1)}
    S.vars.MEND = {v = tostring(chpos(S, w, b))}
  end
  if find(p, "\5", 1, true) then
    local a, mb, me = {}, {}, {}
    for k, g in ipairs(caps) do
      local x = m[g + 1]
      a[k - 1] = x or ""
      local gs, ge = e[2 * (g + 1) + 1], e[2 * (g + 1) + 2]
      if x and gs >= 0 then
        mb[k - 1] = tostring(chpos(S, w, off + gs - 1) + 1)
        me[k - 1] = tostring(chpos(S, w, off + ge))
      else mb[k - 1] = "-1" me[k - 1] = "-1" end
    end
    S.vars.match = {a = a}
    S.vars.mbegin = {a = mb}
    S.vars.mend = {a = me}
  end
end

local function rx(S, re, s)
  local m, e = vp.regex(re, s, false, X.ismb(S) and "" or "c", X.ctypename(S), X.collname(S))
  if m == nil then refuse(S, "pattern (" .. tostring(e) .. ")") end
  return m, e
end

-- does the part of w from byte i to byte j match p as a whole (set the variables when it does)
local function part(S, p, w, i, j)
  if not P.has(p) then return X.patmatch(S, p, sub(w, i, j), true) end
  local c = compiled(S, p, i == 1, j == #w)
  local m, e = rx(S, c[1], sub(w, i, j))
  if not m then return false end
  setvars(S, p, w, i - 1, m, e, c[2])
  return true
end

-- a pattern with any of the marks: matched here, never by bash's matcher
function P.has(p) return find(p, "[\1-\5]") ~= nil end
function P.test(S, p, s) return (part(S, p, s, 1, #s)) end

-- the byte offsets where characters end (0 the start), in a multibyte locale; bytes elsewhere
local function cuts(S, v)
  local o = {}
  if X.ismb(S) and find(v, "[\128-\255]") then
    o[1] = 0
    local e = 0
    for _, pc in ipairs(X.mbpieces(v)) do e = e + #pc[1] o[#o + 1] = e end
  else for k = 0, #v do o[#o + 1] = k end end
  return o
end

-- Search from a character boundary, using the shortest or longest match there.
local function endpoint(S, v, p, c, k, shortest)
  local first, last, step = #c, k, -1
  if shortest then first, last, step = k, #c, 1 end
  for t = first, last, step do
    if part(S, p, v, c[k] + 1, c[t]) then return t end
  end
end

-- (S) removes a match anywhere. % searches starting positions from the right.
function P.search(S, v, op, p, keep)
  local c = cuts(S, v)
  local first, last, step = 1, #c, 1
  if sub(op, 1, 1) == "%" then first, last, step = #c, 1, -1 end
  for k = first, last, step do
    local t = endpoint(S, v, p, c, k, #op == 1)
    if t then
      if keep then return sub(v, c[k] + 1, c[t]) end
      return sub(v, 1, c[k]) .. sub(v, c[t] + 1)
    end
  end
  return keep and "" or v
end

-- ${v#p} ${v##p} ${v%p} ${v%%p}: what is left, and what matched
function P.trim(S, v, op, p)
  local c = cuts(S, v)
  if op == "#" then
    for k = 1, #c do if part(S, p, v, 1, c[k]) then return sub(v, c[k] + 1), sub(v, 1, c[k]) end end
  elseif op == "##" then
    for k = #c, 1, -1 do if part(S, p, v, 1, c[k]) then return sub(v, c[k] + 1), sub(v, 1, c[k]) end end
  elseif op == "%" then
    for k = #c, 1, -1 do if part(S, p, v, c[k] + 1, #v) then return sub(v, 1, c[k]), sub(v, c[k] + 1) end end
  else
    for k = 1, #c do if part(S, p, v, c[k] + 1, #v) then return sub(v, 1, c[k]), sub(v, c[k] + 1) end end
  end
  return v, ""
end

-- ${v/p/r} ${v//p/r} ${v/#p/r} ${v/%p/r}: rf gives the replacement, made after each match (so it sees $match and
-- $MATCH); the longest match at the first place that has one
function P.replace(S, v, op, p, rf, shortest)
  local c = cuts(S, v)
  local n = #v
  if op == "/#" then
    for k = #c, 1, -1 do if part(S, p, v, 1, c[k]) then return rf() .. sub(v, c[k] + 1) end end
    return v
  end
  if op == "/%" then
    for k = 1, #c do if part(S, p, v, c[k] + 1, n) then return sub(v, 1, c[k]) .. rf() end end
    return v
  end
  local o = {}
  local k = 1
  while k <= #c do
    local i = c[k] + 1
    local hit = endpoint(S, v, p, c, k, shortest)
    if hit then
      o[#o + 1] = rf()
      if op ~= "//" then o[#o + 1] = sub(v, c[hit] + 1) return concat(o) end
      -- (an empty match: the character after it is kept, and the search goes on after it)
      if hit == k then
        if k < #c then o[#o + 1] = sub(v, i, c[k + 1]) end
        k = k + 1
      else k = hit end
    else
      if k < #c then o[#o + 1] = sub(v, i, c[k + 1]) end
      k = k + 1
    end
  end
  return concat(o)
end

-- in filename generation these flags are not done: refused
function P.noglob(S, p)
  if find(p, "[\1-\5]") then refuse(S, "glob flags (#b), (#m), (#s) or (#e) in filename generation") end
  return p
end

X.zrx = P.test
J.zrx = P
return P

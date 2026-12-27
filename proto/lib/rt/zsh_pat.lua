-- SPDX-License-Identifier: MIT
-- rt/zsh_pat.lua: zsh's glob flags (#b), (#m), (#s) and (#e) for lib/rt/zsh.lua (zshexpn, "Globbing Flags").
-- zp writes a pattern with these flags as bash's pattern text with marks in it: \1 before a group
-- that captures, \2 for (#s), \3 for (#e), \4 when (#m) is on, \5 when (#b) is on. Such a pattern is matched here
-- as a POSIX extended regular expression (the vendored engine, leftmost longest), which also gives where each
-- group matched: $match, $mbegin and $mend for (#b), $MATCH, $MBEGIN and $MEND for (#m). Only a byte without a
-- backslash is a mark: zp writes one before each such byte that the script's or the data's text has itself. MIT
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

-- the pattern without its escaped characters: what is left of the bytes \1 to \5 are marks
local function bare(p) return find(p, "\\", 1, true) and gsub(p, "\\.", "") or p end
-- a text from outside as a pattern: these bytes, which stand for themselves, get a backslash
local function noticed(c) if find(c, "^[\1-\5]$") then return "\\" .. c end end
local function plain(s) return find(s, "[\1-\5]") and gsub(s, "\\?.", noticed) or s end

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
  local marks = bare(p)
  if find(marks, "\4", 1, true) then
    local a, b = off + e[3], off + e[4]
    S.vars.MATCH = {v = m[1] or ""}
    S.vars.MBEGIN = {v = tostring(chpos(S, w, a - 1) + 1)}
    S.vars.MEND = {v = tostring(chpos(S, w, b))}
  end
  if find(marks, "\5", 1, true) then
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
function P.has(p) return find(p, "[\1-\5]") and find(bare(p), "[\1-\5]") ~= nil end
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

-- Return character boundaries, with the end just past the match.
local function bounds(S, v, op, p, c, search, nth)
  local suffix = sub(op, 1, 1) == "%"
  if search then
    local first, last, step = 1, #c, 1
    if suffix then first, last, step = #c, 1, -1 end
    for k = first, last, step do
      local t = endpoint(S, v, p, c, k, #op == 1)
      if t then
        nth = nth - 1
        if nth == 0 then return k, t end
      end
    end
  elseif suffix then
    local first, last, step = 1, #c, 1
    if op == "%" then first, last, step = #c, 1, -1 end
    for k = first, last, step do
      if part(S, p, v, c[k] + 1, #v) then return k, #c end
    end
  else
    local t = endpoint(S, v, p, c, 1, op == "#")
    if t then return 1, t end
  end
  return 1, 1
end

function P.trim(S, v, op, p, f)
  local c = cuts(S, v)
  local i, j = bounds(S, v, op, p, c, f.S, f.I or 1)
  local out = {}
  if f.M then out[#out + 1] = sub(v, c[i] + 1, c[j]) end
  if f.R then out[#out + 1] = sub(v, 1, c[i]) .. sub(v, c[j] + 1) end
  if f.B then out[#out + 1] = i end
  if f.E then out[#out + 1] = j end
  if f.N then out[#out + 1] = j - i end
  if #out > 0 then return concat(out, " ") end
  return sub(v, 1, c[i]) .. sub(v, c[j] + 1)
end

-- ${v/p/r} ${v//p/r} ${v/#p/r} ${v/%p/r}: rf gives the replacement, made after each match (so it sees $match and
-- $MATCH); the longest match at the first place that has one
function P.replace(S, v, op, p, rf, shortest, nth)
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
  local skip = (nth or 1) - 1
  while k <= #c do
    local i = c[k] + 1
    local hit = endpoint(S, v, p, c, k, shortest)
    if hit then
      if skip > 0 then
        skip = skip - 1
        if op ~= "//" then hit = k end
        o[#o + 1] = sub(v, i, c[hit])
      else
        o[#o + 1] = rf()
        if op ~= "//" then return concat(o) .. sub(v, c[hit] + 1) end
      end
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
  if P.has(p) then refuse(S, "glob flags (#b), (#m), (#s) or (#e) in filename generation") end
  return p
end

local byte, char, opt, rep = J.byte, J.char, J.opt, J.rep
-- patterns -------------------------------------------------------------------------------------------------
-- zsh's pattern text for bash's matcher: a bare group (a|b) is @(a|b); with EXTENDED_GLOB, ^x is !(x), x# and x##
-- repeat; (#i) and (#I) turn case-insensitive matching on and off (letters made classes, [aA]); <a-b> is a group of
-- digit patterns; ~ excludes the alternatives that follow it
-- (the digit patterns of the numbers lo..hi, all of n digits: lo and hi strings of that length)
local function samelen(lo, hi, o)
  if lo == hi then o[#o + 1] = lo return end
  local n = #lo
  if find(lo, "^0*$") and find(hi, "^9*$") then o[#o + 1] = rep("[0-9]", n) return end
  local a, b = sub(lo, 1, 1), sub(hi, 1, 1)
  if a == b then local t = {} samelen(sub(lo, 2), sub(hi, 2), t) for _, x in ipairs(t) do o[#o + 1] = a .. x end return end
  local rlo, rhi = sub(lo, 2), sub(hi, 2)
  local function cls(x, y) return x == y and x or "[" .. x .. "-" .. y .. "]" end
  if find(rlo, "^0*$") and find(rhi, "^9*$") then o[#o + 1] = cls(a, b) .. rep("[0-9]", n - 1) return end
  local t = {} samelen(rlo, rep("9", n - 1), t) for _, x in ipairs(t) do o[#o + 1] = a .. x end
  if byte(b) - byte(a) > 1 then o[#o + 1] = cls(char(byte(a) + 1), char(byte(b) - 1)) .. rep("[0-9]", n - 1) end
  t = {} samelen(rep("0", n - 1), rhi, t) for _, x in ipairs(t) do o[#o + 1] = b .. x end
end
-- <lo-hi> (either may be empty): a number in that range, leading zeros allowed, as zsh matches it
local function numrange(lo, hi)
  if lo == "" and hi == "" then return "+([0-9])" end
  local a = tonumber(lo ~= "" and lo or "0") or 0
  local b = hi ~= "" and tonumber(hi) or nil
  local o = {}
  local la = #tostring(a)
  local top = b and #tostring(b) or la
  if not b or a <= b then
    for d = la, top do
      local x = d == la and tostring(a) or "1" .. rep("0", d - 1)
      local y = (b and d == top) and tostring(b) or rep("9", d)
      samelen(x, y, o)
    end
  end
  if not b then o[#o + 1] = "[1-9]" .. rep("[0-9]", la) .. "*([0-9])" end
  if #o == 0 then return "!(*)" end
  return "*(0)@(" .. concat(o, "|") .. ")"
end
-- a bracket expression under (#i): each letter with its other case, a-z with A-Z
local function cibr(t)
  local o, i = {}, 1
  local h = match(t, "^%[[!^]?%]?") o[1] = h i = #h + 1
  while i <= #t do
    local cl = match(t, "^%[:%a+:%]", i)
    local r1, r2 = match(t, "^(%a)%-(%a)", i)
    if cl then o[#o + 1] = cl i = i + #cl
    elseif r1 then o[#o + 1] = r1 .. "-" .. r2
      if r1:lower() == r1 and r2:lower() == r2 then o[#o + 1] = r1:upper() .. "-" .. r2:upper()
      elseif r1:upper() == r1 and r2:upper() == r2 then o[#o + 1] = r1:lower() .. "-" .. r2:lower() end
      i = i + 3
    else local c = sub(t, i, i) o[#o + 1] = c
      if c ~= "]" and match(c, "%a") then o[#o + 1] = c:lower() == c and c:upper() or c:lower() end
      i = i + 1 end
  end
  return concat(o)
end
-- where the bracket expression of s at i (its [) ends: its ], past [:class:] items and \ escapes; nil if none
local function brend(s, i)
  local j, n = i + 1, #s
  if find("!^", sub(s, j, j), 1, true) and j <= n then j = j + 1 end
  if sub(s, j, j) == "]" then j = j + 1 end
  while j <= n do
    local c = sub(s, j, j)
    if c == "]" then return j end
    local cl = match(s, "^%[[:=.][^%]]*[:=.]%]", j)
    if cl then j = j + #cl
    elseif c == "\\" then j = j + 2
    else j = j + 1 end
  end
  return nil
end
-- A lone [ is the test command. Zsh accepts [] as an empty class.
function P.badbracket(s)
  if s == "[" then return false end
  local i = 1
  while i <= #s do
    local c = sub(s, i, i)
    if c == "\\" then
      i = i + 1
    elseif c == "[" then
      local last = brend(s, i)
      if not last then
        local empty = match(s, "^%[[!^]?%]()", i)
        if empty then last = empty - 1 end
      end
      if not last then return true end
      i = last
    end
    i = i + 1
  end
  return false
end

-- Only top-level exclusions filter the complete pathname. A tilde inside
-- a group belongs to that subpattern, and a final tilde is literal.
function P.exclusion(s, i, more)
  if not find(s, "~", i, true) then return end
  local depth, last = 0, more and #s or #s - 1
  while i <= last do
    local c = sub(s, i, i)
    if c == "\\" then i = i + 1
    elseif c == "[" then i = brend(s, i) or i
    elseif c == "(" then depth = depth + 1
    elseif c == ")" then depth = depth - 1
    elseif c == "~" and depth == 0 and i > 1 then return i end
    i = i + 1
  end
end

-- Zsh adds character classes whose members depend on shell parameters.
local function zclass(S, t, filename)
  local function members(name)
    if name == "IDENT" then return opt(S, "posixidentifiers") and "a-zA-Z0-9_" or "[:alnum:]_" end
    local chars
    if name == "WORD" then
      chars = R.get(S, "WORDCHARS") or "*?_-.[]~=/&;!#$%^(){}<>"
    elseif name == "IFS" or name == "IFSSPACE" then
      chars = R.get(S, "IFS") or " \t\n"
      if name == "IFSSPACE" then
        local single = gsub(chars, "([ \t\n])%1", "")
        chars = gsub(single, "[^ \t\n]", "")
      end
    else
      return nil
    end
    if filename then chars = gsub(chars, "/", "") end
    return (name == "WORD" and "[:alnum:]" or "") .. gsub(chars, "[!%^%[%]%-\\\1-\5]", "\\%0")
  end
  t = gsub(t, "%[:(%u+):%]", members)
  if t == "[]" then return "!(*)" end
  if t == "[^]" or t == "[!]" then return "?" end
  return t
end
-- Repetition applies to one atom, including the whole preceding group.
local function takeatom(o, lastg)
  if lastg and lastg[2] == #o then
    local prev = concat(o, "", lastg[1], #o)
    for _ = lastg[1], #o do table.remove(o) end
    return prev
  end
  return table.remove(o)
end

local function counted(S, atom, spec)
  local lo, comma, hi = match(spec, "^%(#c(%d*)(,?)(%d*)%)$")
  lo = tonumber(lo) or 0
  if comma == "" then hi = lo else hi = tonumber(hi) end
  if hi and hi < lo then return "!(*)" end
  -- Nested counts can multiply the translated pattern size.
  if (hi or lo) > 65536 / (#atom + 3) then refuse(S, "large pattern repeat count") end
  local required = rep(atom, lo)
  if not hi then return required .. "*(" .. atom .. ")" end
  return required .. rep("?(" .. atom .. ")", hi - lo)
end

-- The listing order follows zsh's pattern operator table. Replace the set
-- on each change so a function can restore the caller's LOCAL_PATTERNS.
local operators = {"|", "~", "(", "?", "*", "[", "<", "^", "#", "?(", "*(", "+(", "!(", "\\!(", "@("}
function P.switch(S, a)
  local off = a[1] == "disable"
  local disabled, names = {}, {}
  for _, op in ipairs(operators) do
    disabled[op] = S.zdisabled and S.zdisabled[op] or false
    if disabled[op] == off then names[#names + 1] = "'" .. op .. "'" end
  end
  if #a == 2 then
    if #names > 0 then vp.write(1, concat(names, " ") .. "\n") end
    return 0
  end
  for i = 3, #a do
    local op = a[i]
    if disabled[op] == nil then
      J.say(S, a[1] .. ": invalid pattern: " .. op)
      return 1
    end
    disabled[op] = off
  end
  S.zdisabled = nil
  for _, op in ipairs(operators) do
    if disabled[op] then S.zdisabled = disabled break end
  end
  return 0
end

local function zp(S, s, filename, extended)
  local off = S.zdisabled
  s = plain(s)
  if not off and not find(s, "[(^#~<|]") and not find(s, "%[:%u+:%]") then return s end
  local eg = extended or opt(S, "extendedglob")
  local shglob = opt(S, "shglob")
  local function kshgroup(prev)
    return prev and opt(S, "kshglob") and match(prev, "^[@!%+%?%*]$") and not (off and off[prev .. "("])
  end
  local o, i, n = {}, 1, #s
  local ci, cis = false, {}
  local alternatives = false
  -- In each alternative, a~b~c is the complement of (!a or b or c).
  local start, excluding = {[0] = 1}, {}
  -- Each ^ negates the remaining pattern in the current alternative, up
  -- to an exclusion or (in a filename) the next path component.
  local neg = {}
  local function close_neg()
    local d = #cis
    if neg[d] then
      o[#o + 1] = string.rep(")", neg[d])
      neg[d] = nil
    end
  end
  local function finish()
    close_neg()
    local d = #cis
    if excluding[d] then o[#o + 1] = ")" end
    excluding[d] = nil
  end
  -- ((#b): the groups after it capture, up to the end of the group it is in; marks for rt/zsh_pat.lua)
  local cap, caps, gst, lastg = false, {}, {}, nil
  local fm, fb = false, false
  -- (#l) folds lowercase literals only. Bracket expressions stay case-sensitive.
  local function lit(x)
    if ci and match(x, ci == "l" and "^%l$" or "^%a$") then
      return "[" .. x:lower() .. x:upper() .. "]"
    end
    return x
  end
  while i <= n do
    local c = sub(s, i, i)
    if c == "\\" then local d = sub(s, i + 1, i + 1) o[#o + 1] = (ci and match(d, "^%a$")) and lit(d) or sub(s, i, i + 1) i = i + 2
    elseif off and off[c] and c ~= "(" and not (sub(s, i + 1, i + 1) == "(" and kshgroup(c)) then
      o[#o + 1] = "\\" .. c
      i = i + 1
    elseif c == "[" then
      local e = brend(s, i)
      if e then
        local t = sub(s, i, e)
        if ci == "i" then t = cibr(t) end
        o[#o + 1] = find(t, "%[:%u+:%]") and zclass(S, t, filename) or t
        i = e + 1
      else
        o[#o + 1] = c
        i = i + 1
      end
    elseif c == "(" and (shglob or off and off[c]) and not kshgroup(o[#o]) then
      o[#o + 1] = "\\("
      i = i + 1
    elseif c == "(" and eg and match(s, "^%(#c%d*,?%d*%)", i) then
      local spec = match(s, "^%(#c%d*,?%d*%)", i)
      if #o < start[#cis] or o[#o] == "*" then
        J.say(S, "bad pattern: " .. s)
        error({k = "exit", n = 2, err = true, zerr = true}, 0)
      end
      local atom = takeatom(o, lastg)
      o[#o + 1] = counted(S, atom, spec)
      i = i + #spec
    elseif c == "(" and eg and match(s, "^%(#q", i) and match(s, "^%b()", i) then
      -- An embedded qualifier in a filename does not consume the suffix.
      if not filename then break end
      i = i + #match(s, "^%b()", i)
    elseif c == "(" and eg and match(s, "^%(#[iIlbBmMse]+%)", i) then
      local fl = match(s, "^%(#(%a+)%)", i)
      for f in fl:gmatch(".") do
        if f == "i" or f == "l" or f == "I" then ci = f ~= "I" and f
        elseif f == "b" or f == "B" then cap = f == "b" fb = fb or cap
        elseif f == "m" or f == "M" then fm = fm or f == "m"
        elseif f == "s" then o[#o + 1] = "\2" elseif f == "e" then o[#o + 1] = "\3" end
      end
      i = i + #fl + 3
    elseif c == "(" then
      if eg and sub(s, i + 1, i + 1) == "#" then refuse(S, "glob flags " .. (match(s, "^%(#[^)]*%)", i) or "(#...)")) end
      local prev = o[#o]
      local ksh = kshgroup(prev)
      gst[#gst + 1] = ksh and #o or #o + 1
      if ksh then
        if cap then o[#o] = "\1" .. prev end
      else
        if cap then o[#o + 1] = "\1" end
        o[#o + 1] = "@"
      end
      cis[#cis + 1] = ci
      caps[#caps + 1] = cap
      o[#o + 1] = c i = i + 1
      start[#cis] = #o + 1
    elseif c == "|" and (#cis > 0 or not filename and not shglob) then
      if #cis == 0 then alternatives = true end
      finish()
      o[#o + 1] = c
      start[#cis] = #o + 1
      i = i + 1
    elseif c == ")" and #cis > 0 then
      finish()
      ci = table.remove(cis) cap = table.remove(caps)
      o[#o + 1] = c i = i + 1
      lastg = {table.remove(gst), #o}
    elseif c == "^" and eg then
      neg[#cis] = (neg[#cis] or 0) + 1
      o[#o + 1] = "!("
      i = i + 1
    elseif c == "/" and filename then
      close_neg()
      o[#o + 1] = c
      i = i + 1
    elseif c == "#" and eg and #o > 0 then
      local prev = takeatom(o, lastg)
      if sub(s, i + 1, i + 1) == "#" then o[#o + 1] = "+(" .. prev .. ")" i = i + 2 else o[#o + 1] = "*(" .. prev .. ")" i = i + 1 end
    elseif c == "~" and eg and #o >= start[#cis] and i < n and not match(sub(s, i + 1, i + 1), "[)|]") then
      close_neg()
      local d = #cis
      if excluding[d] then
        o[#o + 1] = "|"
      else
        table.insert(o, start[d], "!(!(")
        o[#o + 1] = ")|"
        excluding[d] = true
      end
      i = i + 1
    elseif c == "<" and not shglob and match(s, "^<%d*%-%d*>", i) then
      local m, lo, hi = match(s, "^(<(%d*)%-(%d*)>)", i)
      o[#o + 1] = numrange(lo, hi) i = i + #m
    else o[#o + 1] = lit(c) i = i + 1 end
  end
  finish()
  local pattern = concat(o)
  if alternatives then pattern = "@(" .. pattern .. ")" end
  return (fm and "\4" or "") .. (fb and "\5" or "") .. pattern
end
J.zp = zp
Z.zp = zp
-- a pattern word (case arms, [[ == ]], ${x#pat}): R.pat's text, translated
function Z.pat(S, fr, cs, extended)
  local p, anc, hq = R.pat(S, fr, cs)
  return zp(S, p, false, extended), anc, hq
end

X.zrx = P
J.zrx = P
return P

-- SPDX-License-Identifier: MIT
-- rt/regex.lua: small regex engine for the common subset of the syntax of Rust and Go (bytes, UTF-8 aware dot), used by
-- nu and task. MIT
-- supported: literals . [] [^] \d \w \s \D \W \S \b \B ^ $ ( ) (?: ) (?<name> ) | * + ? {n,m} lazy variants, (?i); others fail loudly.
local M = {}
local function fail(m) error({k="err", msg="regex: unsupported or invalid pattern: "..m, status=1, value=nil}, 0) end
-- Unicode's White_Space (Rust's \s): besides ASCII, NEL, NBSP, U+1680, U+2000..U+200A, U+2028, U+2029, U+202F, U+205F, U+3000
local USPACE = {[0x85]=true, [0xA0]=true, [0x1680]=true, [0x2028]=true, [0x2029]=true, [0x202F]=true, [0x205F]=true, [0x3000]=true}
-- the character at s[i]: its code point and length in bytes (a byte that starts no UTF-8 character is itself)
local function charat(s, i)
  local b = s:byte(i) if not b then return nil end
  if b < 192 then return b, 1 end
  local L = b >= 240 and 4 or b >= 224 and 3 or 2
  local c = b & (L == 4 and 7 or L == 3 and 15 or 31)
  for j = 1, L - 1 do local x = s:byte(i + j) if not x or x < 128 or x >= 192 then return b, 1 end c = (c << 6) | (x & 63) end
  return c, L
end

local function parse(pat, carry)
  local i, n = 1, #pat
  local ncap = 0
  local names = {}
  local icase = false
  local alt
  local function peek() return pat:sub(i, i) end
  local function cls(c) -- escape class
    if c == "d" then return function(b) return b >= 48 and b <= 57 end
    elseif c == "w" then return function(b) return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b >= 128 end
    elseif c == "s" then return function(b) return b == 32 or (b >= 9 and b <= 13) or (b >= 0x85 and (USPACE[b] or (b >= 0x2000 and b <= 0x200A))) end
    elseif c == "D" then local f = cls("d") return function(b) return not f(b) end
    elseif c == "W" then local f = cls("w") return function(b) return not f(b) end
    elseif c == "S" then local f = cls("s") return function(b) return not f(b) end end
  end
  local ESC = {n="\n", t="\t", r="\r", ["0"]="\0", f="\f", v="\v"}
  local function atom()
    local c = peek()
    if c == "(" then
      i = i + 1
      local cap, name = true, nil
      if pat:sub(i, i + 1) == "?:" then cap = false i = i + 2
      elseif pat:sub(i, i + 1) == "?<" or pat:sub(i, i + 2) == "?P<" then
        local a = pat:find("<", i, true) local e = pat:find(">", a, true) if not e then fail(pat) end
        name = pat:sub(a + 1, e - 1) i = e + 1
        if name:sub(1, 1) == "=" or name:sub(1, 1) == "!" then fail("lookbehind") end
      elseif pat:sub(i, i + 2) == "?i)" then
        icase = true -- (from here to the end of the group around it; carry: of the (?: ) around it)
        i = i + 3
        return {t="empty"}
      elseif peek() == "?" then fail("group flag "..pat:sub(i, i + 1)) end
      local idx
      if cap then ncap = ncap + 1 idx = ncap if name then names[name] = idx end end
      local outer = icase
      local r = alt()
      if peek() ~= ")" then fail("unclosed group") end
      if not (cap and carry) then icase = outer end
      i = i + 1
      return {t="group", e=r, idx=idx}
    elseif c == "[" then
      i = i + 1
      local neg = false
      if peek() == "^" then neg = true i = i + 1 end
      local items = {}
      local first = true
      while true do
        local d = peek()
        if d == "" then fail("unclosed class") end
        if d == "]" and not first then i = i + 1 break end
        first = false
        if d == "[" and pat:sub(i, i + 1) == "[:" then
          local e = pat:find(":]", i, true) if not e then fail("posix class") end
          local nm = pat:sub(i + 2, e - 1) i = e + 2
          local map = {alpha="%a", digit="%d", alnum="%w", space="%s", upper="%u", lower="%l", punct="%p", xdigit="%x"}
          if not map[nm] then fail("[:"..nm..":]") end
          local lp = map[nm] items[#items + 1] = function(b) return b < 128 and string.char(b):find(lp) ~= nil end
        else
          local lo
          if d == "\\" then
            local e = pat:sub(i + 1, i + 1) i = i + 2
            local f = cls(e)
            if f then items[#items + 1] = f goto cont end
            lo = (ESC[e] or e):byte()
          else local L lo, L = charat(pat, i) i = i + L end
          if peek() == "-" and pat:sub(i + 1, i + 1) ~= "]" and pat:sub(i + 1, i + 1) ~= "" then
            i = i + 1 local hi
            if peek() == "\\" then local h = pat:sub(i + 1, i + 1) i = i + 2 hi = (ESC[h] or h):byte()
            else local L hi, L = charat(pat, i) i = i + L end
            items[#items + 1] = function(b) return b >= lo and b <= hi end
          else items[#items + 1] = function(b) return b == lo end end
        end
        ::cont::
      end
      return {t="set", items=items, neg=neg, icase=icase}
    elseif c == "." then i = i + 1 return {t="any"}
    elseif c == "^" then i = i + 1 return {t="bol"}
    elseif c == "$" then i = i + 1 return {t="eol"}
    elseif c == "\\" then
      local e = pat:sub(i + 1, i + 1) i = i + 2
      if e == "b" then return {t="wb"} elseif e == "B" then return {t="nwb"} elseif e == "A" then return {t="bol"} elseif e == "z" then return {t="eol"} end
      local f = cls(e)
      if f then return {t="set", items={f}, neg=false, icase=icase} end
      if e:match("%d") then fail("backreference") end
      if e == "p" or e == "P" or e == "u" or e == "x" then fail("\\"..e) end
      return {t="char", c=ESC[e] or e, icase=icase}
    elseif c == "*" or c == "+" or c == "?" then fail("nothing to repeat")
    else
      -- one UTF-8 char as a literal
      local ch = pat:match("^[\192-\255][\128-\191]*", i) or c
      i = i + #ch
      return {t="char", c=ch, icase=icase}
    end
  end
  local function seq()
    local items = {}
    while i <= n do
      local c = peek()
      if c == "|" or c == ")" then break end
      local a = atom()
      while true do
        local q = peek()
        local lo, hi
        if q == "*" then lo, hi = 0, math.huge i = i + 1
        elseif q == "+" then lo, hi = 1, math.huge i = i + 1
        elseif q == "?" then lo, hi = 0, 1 i = i + 1
        elseif q == "{" and pat:match("^{%d*,?%d*}", i) then
          local a1, c1, b1 = pat:match("^{(%d*)(,?)(%d*)}", i)
          if a1 == "" and b1 == "" then break end
          lo = tonumber(a1) or 0 hi = c1 == "" and lo or (tonumber(b1) or math.huge)
          i = i + #pat:match("^{[%d,]*}", i)
        else break end
        local lazy = false
        if peek() == "?" then lazy = true i = i + 1 end
        a = {t="rep", e=a, lo=lo, hi=hi, lazy=lazy}
      end
      items[#items + 1] = a
    end
    return {t="seq", items=items}
  end
  function alt()
    local alts = {seq()}
    while peek() == "|" do i = i + 1 alts[#alts + 1] = seq() end
    if #alts == 1 then return alts[1] end
    return {t="alt", alts=alts}
  end
  local ast = alt()
  if i <= n then fail("unmatched ) in "..pat) end
  return ast, ncap, names
end

local function isw(b)
  return b and ((b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95) or false
end

-- The engine: a program of instructions run with a stack of its own, so a long text needs no nested calls, and each
-- instruction that has a choice is tried once at each position, so the time grows with the length of the text times
-- that of the program. That is also how Rust and Go choose among the matches, with repeated empty ones too.
--   LIT text, length   FOLD the same in any case (ASCII)   SET a function   SAVE a slot of the captures
--   SPLIT first, second   JMP to   LOOP a function, the most times: one character as often as it goes, then less
--   BOL EOL WB NWB   MATCH
local LIT, FOLD, SET, SAVE, SPLIT, JMP, LOOP, BOL, EOL, WB, NWB, MATCH = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
local ASSERT = {bol = BOL, eol = EOL, wb = WB, nwb = NWB}
local MAXPROG = 200000

-- a function for one character: (s, position) -> the position after it, nil when it is another
local function any(s, p)
  local b = s:byte(p)
  if not b or b == 10 then return nil end
  if b < 192 then return p + 1 end
  local _, L = charat(s, p)
  return p + L
end
local function set(node)
  local items, neg = node.items, node.neg
  local function has(c)
    for j = 1, #items do if items[j](c) then return true end end
    return false
  end
  local ascii = {}
  for b = 0, 127 do
    local yes = has(b)
    if node.icase and not yes then
      local c = string.char(b)
      yes = has(c:lower():byte()) or has(c:upper():byte())
    end
    ascii[b] = yes ~= neg
  end
  return function(s, p)
    local b = s:byte(p)
    if not b then return nil end
    local yes = ascii[b]
    if yes then return p + 1 elseif yes == false then return nil end
    local c, L = charat(s, p)
    if has(c) ~= neg then return p + L end
  end
end

local function nullable(node)
  local t = node.t
  if t == "char" or t == "any" or t == "set" then return false end
  if t == "group" then return nullable(node.e) end
  if t == "rep" then return node.lo == 0 or nullable(node.e) end
  if t == "seq" then
    for _, x in ipairs(node.items) do if not nullable(x) then return false end end
  elseif t == "alt" then
    for _, x in ipairs(node.alts) do if nullable(x) then return true end end
    return false
  end
  return true
end

local function program(ast)
  local op, x, y = {}, {}, {}
  local function put(o, a, b)
    local pc = #op + 1
    if pc > MAXPROG then fail("too large") end
    op[pc], x[pc], y[pc] = o, a or false, b or false
    return pc
  end
  local emit
  -- a SPLIT whose way into the repeated part is the next instruction; set_out gives it the other one
  local function choice(lazy)
    local pc = put(SPLIT)
    if lazy then y[pc] = pc + 1 else x[pc] = pc + 1 end
    return pc
  end
  local function set_out(pc, lazy)
    if lazy then x[pc] = #op + 1 else y[pc] = #op + 1 end
  end
  local function rep(node)
    local e, lo, hi, lazy = node.e, node.lo, node.hi, node.lazy
    local endless = hi == math.huge
    if hi < lo then return put(SET, function() end) end -- (no match)
    if endless and lo == 0 and nullable(e) then
      -- (e+)?, as Rust and Go have it
      local pc = choice(lazy)
      rep({e = e, lo = 1, hi = hi, lazy = lazy})
      return set_out(pc, lazy)
    end
    local last
    for _ = 1, lo do
      last = #op + 1
      emit(e)
    end
    if not lazy and (e.t == "set" or e.t == "any") then
      if hi > lo then put(LOOP, e.t == "any" and any or set(e), hi - lo) end
    elseif endless and nullable(e) then
      local pc = put(SPLIT, last, last)
      set_out(pc, lazy)
    elseif endless then
      local pc = choice(lazy)
      emit(e)
      put(JMP, pc)
      set_out(pc, lazy)
    else
      local outs = {}
      for k = lo + 1, hi do
        outs[k - lo] = choice(lazy)
        emit(e)
      end
      for _, pc in ipairs(outs) do set_out(pc, lazy) end
    end
  end
  function emit(node)
    local t = node.t
    if t == "char" then
      put(node.icase and FOLD or LIT, node.icase and node.c:lower() or node.c, #node.c)
    elseif t == "any" then put(SET, any)
    elseif t == "set" then put(SET, set(node))
    elseif t == "seq" then
      local text -- (characters one after the other make one instruction)
      for _, item in ipairs(node.items) do
        if item.t ~= "char" then
          text = nil
          emit(item)
        elseif text and op[text] == (item.icase and FOLD or LIT) then
          x[text] = x[text] .. (item.icase and item.c:lower() or item.c)
          y[text] = #x[text]
        else
          text = #op + 1
          emit(item)
        end
      end
    elseif t == "group" then
      if node.idx then put(SAVE, node.idx * 2 - 1) end
      emit(node.e)
      if node.idx then put(SAVE, node.idx * 2) end
    elseif t == "alt" then
      local ends = {}
      for k, a in ipairs(node.alts) do
        local pc = k < #node.alts and choice(false)
        emit(a)
        if pc then
          ends[k] = put(JMP)
          set_out(pc, false)
        end
      end
      for _, pc in ipairs(ends) do x[pc] = #op + 1 end
    elseif t == "rep" then rep(node)
    elseif ASSERT[t] then put(ASSERT[t])
    elseif t ~= "empty" then fail("node " .. tostring(t)) end
  end
  emit(ast)
  put(MATCH)
  return op, x, y
end

-- the position one character before p (a byte that belongs to no UTF-8 character is one itself)
local function before(s, p)
  if s:byte(p - 1) < 128 then return p - 1 end
  for L = 2, 4 do
    if p > L then
      local _, got = charat(s, p - L)
      if got == L then return p - L end
    end
  end
  return p - 1
end

-- run(s, p, seen) -> the end of the match that begins at p, its captures; nil: none. seen: what one search has tried
-- already, for its next beginning too: seen[pc][position], and from[pc] to till[pc] for the last run of an endless LOOP;
-- far: the last position in seen[pc], marks: how many there are
local function runner(op, x, y)
  return function(s, p, seen)
    local caps, stack, top, pc = {}, {}, 0, 1
    local from, till = seen.from, seen.till
    local function first(at, q)
      local v = seen[at]
      if not v then
        v = {}
        seen[at] = v
      end
      if v[q] then return false end
      v[q] = true
      seen.marks = seen.marks + 1
      if q > seen.far then seen.far = q end
      return true
    end
    while true do
      local o, a, nextp = op[pc], x[pc], nil
      if o == LIT then
        if s:sub(p, p + y[pc] - 1) == a then nextp = p + y[pc] end
      elseif o == SET then nextp = a(s, p)
      elseif o == SPLIT then
        if first(pc, p) then
          stack[top + 1], stack[top + 2], stack[top + 3] = y[pc], p, 0
          top = top + 3
          nextp, pc = p, a - 1
        end
      elseif o == LOOP then
        local most = y[pc]
        local endless = most == math.huge
        local known
        if endless then known = from[pc] and from[pc] <= p and p <= till[pc]
        else known = not first(pc, p) end
        if not known then
          local e, n = p, 0
          while n < most do
            local q = a(s, e)
            if not q then break end
            e, n = q, n + 1
          end
          if endless then
            from[pc], till[pc] = p, e
          end
          if e > p then
            stack[top + 1], stack[top + 2], stack[top + 3] = -pc, e, p
            top = top + 3
          end
          nextp = e
        end
      elseif o == SAVE then
        stack[top + 1], stack[top + 2], stack[top + 3] = 0, a, caps[a] or false
        top = top + 3
        caps[a] = p
        nextp = p
      elseif o == JMP then nextp, pc = p, a - 1
      elseif o == MATCH then return p, caps
      elseif o == FOLD then
        if s:sub(p, p + y[pc] - 1):lower() == a then nextp = p + y[pc] end
      elseif o == BOL then nextp = p == 1 and p
      elseif o == EOL then nextp = p == #s + 1 and p
      else
        local edge = (p > 1 and isw(s:byte(p - 1))) ~= isw(s:byte(p))
        nextp = edge == (o == WB) and p
      end
      -- the way failed: back to the last choice, the captures as they were then
      while not nextp do
        if top == 0 then return nil end
        top = top - 3
        local back, q, r = stack[top + 1], stack[top + 2], stack[top + 3]
        if back == 0 then caps[q] = r or nil
        elseif back > 0 then nextp, pc = q, back - 1
        else
          q = before(s, q)
          if q > r then
            stack[top + 2] = q
            top = top + 3
          end
          nextp, pc = q, -back
        end
      end
      p, pc = nextp, pc + 1
    end
  end
end

-- the text that every match begins with (or nil)
local function prefix(op, x)
  local pc = 1
  while op[pc] == SAVE do pc = pc + 1 end
  return op[pc] == LIT and x[pc] or nil
end

local caches = {[true] = {}, [false] = {}}
-- carry: a (?i) in a group that captures runs on after it, as in nu (its fancy-regex); in Go's syntax and in Rust's regex
-- it ends with the group
function M.compile(pat, carry)
  carry = carry == true
  local cache = caches[carry]
  local c = cache[pat]
  if c then return c end
  local ast, ncap, names = parse(pat, carry)
  local op, x, y = program(ast)
  local run, lit = runner(op, x, y), prefix(op, x)
  local re = {ncap=ncap, names=names}
  local anch = ast.t == "seq" and ast.items[1] and ast.items[1].t == "bol"
  -- find(s, init) -> start, end(exclusive), caps; a match starts at a character, not inside one
  function re:find(s, init)
    init = init or 1
    local from, till = {}, {}
    local seen = {from = from, till = till, far = 0, marks = 0}
    local st = init
    while st <= #s + 1 do
      if lit then
        st = s:find(lit, st, true)
        if not st then return nil end
      end
      local b = s:byte(st)
      if st == init or not b or b < 128 or b >= 192 then
        local e, caps = run(s, st, seen)
        if e then return st, e, caps end
        if anch then break end
        -- (what lies before the next beginning is of no more use)
        if seen.marks > 100000 and seen.far <= st then seen = {from = from, till = till, far = 0, marks = 0} end
      end
      st = st + 1
    end
  end
  cache[pat] = re
  return re
end
return M

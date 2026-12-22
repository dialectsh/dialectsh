-- bash/brace.lua - brace expansion of a parsed word. SPDX-License-Identifier: MIT
-- Follows brush's brace grammar (word.rs brace_expr): {a,b,...} with at least one comma, or {x..y[..n]}
-- with numbers (zero padded when a bound has a leading zero) or single letters. Only unquoted text
-- takes part; quoted text and expansions are opaque items. A brace that opens no expression is text.
local M = {}
local concat, sub = table.concat, string.sub

-- word -> items: one-character strings (unquoted text) and pieces (anything else)
local function items(w)
  local o = {}
  for _, p in ipairs(w) do
    if p.t == "lit" and not p.q then for c in p.s:gmatch(".") do o[#o + 1] = c end
    else o[#o + 1] = p end
  end
  return o
end
-- items -> word, joining runs of text
-- (bash expands braces in the text: an unbraced $name followed by name characters names a longer variable,
-- {$va,$ba}r is $var $bar)
local function word(it)
  local o, buf = {}, {}
  local function fl() if #buf > 0 then o[#o + 1] = {t = "lit", s = concat(buf)} buf = {} end end
  for _, x in ipairs(it) do
    local last = o[#o]
    if type(x) == "string" and #buf == 0 and last and last.t == "var" and last.plain and not last.q and x:match("^[%w_]") then
      local nm, rest = x:match("^([%w_]*)(.*)$")
      local c = {} for k, v in pairs(last) do c[k] = v end c.n = c.n .. nm o[#o] = c
      if rest ~= "" then buf[#buf + 1] = rest end
    elseif type(x) == "string" then buf[#buf + 1] = x else fl() o[#o + 1] = x end
  end
  fl()
  return o
end

local function slice(t, a, b) local o = {} for i = a, b do o[#o + 1] = t[i] end return o end
local function text(t, a, b) local o = {} for i = a, b do if type(t[i]) ~= "string" then return nil end o[#o + 1] = t[i] end return concat(o) end

-- a 64-bit integer written in decimal, or nil (bash: a bound or increment it cannot hold leaves the text alone)
local function int(t)
  local sg, d = t:match("^([%-%+]?)(%d+)$") if not d then return nil end
  d = d:gsub("^0+", "") if d == "" then d = "0" end
  local lim = sg == "-" and "9223372036854775808" or "9223372036854775807"
  if #d > 19 or #d == 19 and d > lim then return nil end
  if sg == "-" and d == "9223372036854775808" then return math.mininteger end
  local v = math.tointeger(tonumber(d)) return v and (sg == "-" and -v or v)
end
-- from x to y by inc (its size: the direction is the bounds'), stepping without overflow; at most a million
local function steps(x, y, inc, f)
  local step = x <= y and inc or -inc
  local i = x
  for _ = 1, 1000000 do
    f(i)
    local dist = step > 0 and y - i or i - y -- (as unsigned: it cannot overflow)
    if math.ult(dist, inc) then break end
    i = i + step
  end
end
-- s -> "n" (numbers) or "c" (letters), from, to, increment (its size), the width zero padding gives (or nil); nil
-- when s is no sequence
local function seqspec(s, zsh)
  local a, b, n = s:match("^([%-%+]?%d+)%.%.([%-%+]?%d+)%.%.([%-%+]?%d+)$")
  if not a then a, b = s:match("^([%-%+]?%d+)%.%.([%-%+]?%d+)$") end
  local inc = 1
  if a then
    if n then inc = int(n) if not inc or inc == math.mininteger then return nil end inc = math.abs(inc) if inc == 0 then inc = 1 end end
    local x, y = int(a), int(b)
    if not x or not y then return nil end
    -- zero padded when a bound has a leading zero (after a minus sign: not after a plus) to the longer one's width
    local function lead0(t) t = t:gsub("^%-", "") return #t > 1 and t:sub(1, 1) == "0" end
    local width = (lead0(a) or lead0(b)) and math.max(#a, #b) or nil
    -- (bounds further apart than a 64-bit integer holds: no sequence, bash)
    if (y > x and y - x < 0) or (x > y and x - y < 0) then return nil end
    if zsh and n then
      if lead0(n) then width = math.max(width or 0, #n) end
      -- A negative step traverses the same aligned sequence in reverse.
      if n:sub(1, 1) == "-" then
        local step = x <= y and inc or -inc
        x, y = x + ((y - x) // step) * step, x
      end
    end
    return "n", x, y, inc, width
  end
  local c1, c2, m = s:match("^(%a)%.%.(%a)%.%.([%-%+]?%d+)$")
  if not c1 then c1, c2 = s:match("^(%a)%.%.(%a)$") end
  if zsh and not c1 then c1, c2 = s:match("^(%g)%.%.(%g)$") end
  if c1 then
    if m then inc = int(m) if not inc or inc == math.mininteger then return nil end inc = math.abs(inc) if inc == 0 then inc = 1 end end
    return "c", c1:byte(), c2:byte(), inc
  end
end
-- the number of words a sequence makes (as steps makes them: at most a million), without making them; nil: none
local function seqlen(s, zsh)
  local k, x, y, inc = seqspec(s, zsh)
  if not k then return nil end
  local d = x <= y and y - x or x - y
  -- (d // inc + 1 wraps negative when the bounds are the whole 64-bit range apart: then the limits never held)
  return d // inc >= 1000000 and 1000000 or d // inc + 1
end
local function sequence(s, zsh)
  local k, x, y, inc, width = seqspec(s, zsh)
  if not k then return nil end
  local o = {}
  if k == "c" then
    steps(x, y, inc, function(i) o[#o + 1] = string.char(i) end)
    return o
  end
  local function pad(i) local t = tostring(i) local sg = "" if sub(t, 1, 1) == "-" then sg, t = "-", sub(t, 2) end
    return sg .. string.rep("0", width - #sg - #t) .. t end
  steps(x, y, inc, function(i) o[#o + 1] = width and pad(i) or tostring(i) end)
  return o
end

-- the first brace expression of a list of items: -> where it opens, where it closes, the commas at its level; nil
local function find(it, zsh)
  local n = #it
  local i = 1
  while i <= n do
    if it[i] == "{" and not (i > 1 and it[i - 1] == "$") then
      -- find the matching close brace and the commas at this level
      local d, commas = 0, {}
      local j = i + 1
      while j <= n do
        local x = it[j]
        if x == "{" then d = d + 1
        -- (a } that closes no list and no sequence is text: the expression runs to a later one, bash)
        elseif x == "}" then if d == 0 then if #commas > 0 or seqlen(text(it, i + 1, j - 1) or "", zsh) then return i, j, commas end else d = d - 1 end
        elseif x == "," and d == 0 then commas[#commas + 1] = j
        elseif x == "\\" then j = j + 1 end
        j = j + 1
      end
    end
    i = i + 1
  end
end
-- the number of words expand makes of a list of items, without making them (a float: products can be large)
local function count(it, zsh)
  local i, close, commas = find(it, zsh)
  if not i then return 1 end
  local alts = 0
  if #commas > 0 then
    local s = i + 1
    for _, c in ipairs(commas) do alts = alts + count(slice(it, s, c - 1), zsh) s = c + 1 end
    alts = alts + count(slice(it, s, close - 1), zsh)
  else
    alts = seqlen(text(it, i + 1, close - 1), zsh) + 0.0
  end
  return alts * count(slice(it, close + 1, #it), zsh)
end

-- items with each run of text joined into one string (a word's parts, once its braces are found)
local function pack(it)
  local o, buf = {}, {}
  for _, x in ipairs(it) do
    if type(x) == "string" then buf[#buf + 1] = x
    else
      if #buf > 0 then o[#o + 1] = concat(buf) buf = {} end
      o[#o + 1] = x
    end
  end
  if #buf > 0 then o[#o + 1] = concat(buf) end
  return o
end
-- expand a list of items into a list of item lists
local function expand(it, zsh)
  local i, close, commas = find(it, zsh)
  if not i then return {it} end
  local pre, post = pack(slice(it, 1, i - 1)), slice(it, close + 1, #it)
  local alts
  if #commas > 0 then
    alts = {}
    local s = i + 1
    for _, c in ipairs(commas) do alts[#alts + 1] = slice(it, s, c - 1) s = c + 1 end
    alts[#alts + 1] = slice(it, s, close - 1)
  else
    alts = {}
    for _, s in ipairs(sequence(text(it, i + 1, close - 1), zsh)) do
      -- (bash: a backslash the range makes is taken away by quote removal, leaving an empty word)
      local literal = s == "\\" or zsh and s:find("^[%[%*%?%^#]$")
      alts[#alts + 1] = {literal and {t = "lit", s = zsh and s or "", q = true} or s, seq = true}
    end
  end
  local out = {}
  local posts = expand(post, zsh)
  for k, p in ipairs(posts) do posts[k] = pack(p) end
  for _, a in ipairs(alts) do
    -- (a sequence's word has no brace in it)
    local eas = a.seq and {a} or expand(a, zsh)
    for _, ea in ipairs(eas) do
      if not a.seq then ea = pack(ea) end
      for _, p in ipairs(posts) do
        local w = {}
        for _, x in ipairs(pre) do w[#w + 1] = x end
        for _, x in ipairs(ea) do w[#w + 1] = x end
        for _, x in ipairs(p) do w[#w + 1] = x end
        out[#out + 1] = w
      end
    end
  end
  return out
end

-- In zsh an array creates word boundaries before braces expand. Keep
-- complete literal alternatives together until the array values are known.
-- M.expand has already checked the limits for the whole word.
function M.zparts(w)
  local param = false
  for _, p in ipairs(w) do
    if p.t == "zvar" then param = true end
    if p.t == "lit" and not p.q and p.s:find("[{}]") then
      if p.s:find("~", 1, true) or p.s:gsub("%b{}", ""):find("[{}]") then return end
    end
  end
  if not param and (#w ~= 1 or not w[1].s:find("%b{}.*%b{}")) then return end
  local parts, mixed = {}, false
  for _, p in ipairs(w) do
    if p.t == "lit" and not p.q and p.s:find("{", 1, true) then
      local it = items({p})
      local first = find(it, true)
      -- A preceding {abc} can still be a runtime BRACE_CCL expression.
      if first and sub(p.s, 1, first - 1):find("%b{}") then
        mixed = true
        parts[#parts + 1] = {t = "lit", s = sub(p.s, 1, first - 1)}
        it = slice(it, first, #it)
      end
      if first and (mixed or param) then
        local alts = {}
        for k, alt in ipairs(expand(it, true)) do alts[k] = word(alt) end
        p = {t = "zbrace", alts = alts}
      end
    end
    parts[#parts + 1] = p
  end
  if mixed or param then return parts end
end

-- the most expand makes in one compile (fe.units calls M.reset): words, and words times their length (the
-- generated code grows with both)
M.MAXWORDS, M.MAXSIZE = 100000, 2000000
-- A zsh range can depend on parameters. Reuse the literal sequence rules
-- after expansion, without charging the compiler's per-script counters.
function M.zsequence(s)
  if not (s:match("^%-?%d+%.%.%-?%d+$") or s:match("^%-?%d+%.%.%-?%d+%.%.%-?%d+$") or s:match("^%g%.%.%g$")) then return end
  local n = seqlen(s, true)
  if not n or n > M.MAXWORDS or n * #s > M.MAXSIZE then return end
  return sequence(s, true)
end

local used, usedsz = 0, 0
function M.reset() used, usedsz = 0, 0 end
-- word -> list of words (the word itself when it has no brace expression), and when it makes too many: {word}, count
function M.expand(w, zsh)
  local any = false
  for _, p in ipairs(w) do if p.t == "lit" and not p.q and p.s:find("{", 1, true) then any = true break end end
  if not any then return {w} end
  local its = items(w)
  -- (over the limits: the word as it is, and how many words it would make; the caller refuses it when it runs)
  local n = count(its, zsh)
  if used + n > M.MAXWORDS or usedsz + n * #its > M.MAXSIZE then return {w}, string.format("%.0f", math.min(n, 1e18)) end
  used, usedsz = used + n, usedsz + n * #its
  local r = expand(its, zsh)
  if #r == 1 and r[1] == its then return {w} end -- nothing expanded ({01..01} expands to one word: not this)
  local o = {}
  for i, it in ipairs(r) do o[i] = word(it) end
  return o
end
return M

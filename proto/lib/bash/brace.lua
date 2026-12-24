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
-- from x to y by inc (its size: the direction is the bounds'), stepping without overflow
local function steps(x, y, inc, f)
  local step = x <= y and inc or -inc
  local i = x
  while true do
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
-- the number of words a sequence makes, without making them (a float: the bounds may be far apart); nil: none
local function seqlen(s, zsh)
  local k, x, y, inc = seqspec(s, zsh)
  if not k then return nil end
  local d = x <= y and y - x or x - y
  return d // inc + 1.0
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

-- does a brace expression open at item i? Its closing brace and the commas at its level; nil: no, up to item n
local function closing(it, i, n, zsh)
  local d, commas = 0, {}
  local j = i + 1
  while j <= n do
    local x = it[j]
    if x == "{" then d = d + 1
    -- (a } that closes no list and no sequence is text: the expression runs to a later one, bash)
    elseif x == "}" then
      if d > 0 then d = d - 1
      elseif #commas > 0 or seqlen(text(it, i + 1, j - 1) or "", zsh) then return j, commas end
    elseif x == "," and d == 0 then commas[#commas + 1] = j
    elseif x == "\\" then j = j + 1 end
    j = j + 1
  end
end
-- the first brace expression of the items a to n: -> where it opens, where it closes, the commas at its level; nil.
-- One pass, however many braces have no partner. first[d]: the first { that sees the current item d levels below the
-- innermost ones (false: none); list[d]: a comma was at its level, so the next } there closes it
local function find(it, zsh, a, n)
  a, n = a or 1, n or #it
  local first, list, top = {false}, {false}, 1
  local best, live = nil, 0 -- the first { known to open an expression; the levels that have one before it
  local last = 0            -- the last brace, for a sequence: it has none inside
  local function found(i)
    if not best or i < best then best = i end
    if first[top] and first[top] >= best then
      first[top], list[top] = false, false
      live = live - 1
    end
  end
  local function opens(i) return it[i] == "{" and (i == a or it[i - 1] ~= "$") end
  local function open(i)
    if first[top] or best then return end
    first[top] = i
    live = live + 1
  end
  local j = a
  while j <= n and not (best and live == 0) do
    local x = it[j]
    if x == "{" then
      top = top + 1
      first[top], list[top] = false, false
      if opens(j) then open(j) end
      last = j
    elseif x == "}" then
      if list[top] then found(first[top])
      else
        if last >= a and opens(last) and closing(it, last, j, zsh) then found(last) end
        -- (zsh: the bounds may be braces, {{..}})
        if zsh and j - 5 >= a and opens(j - 5) and closing(it, j - 5, j, zsh) then found(j - 5) end
      end
      if top > 1 then
        top = top - 1
        if first[top + 1] then
          if first[top] then live = live - 1 else first[top] = first[top + 1] end
        end
      end
      last = j
    elseif x == "," then list[top] = first[top] and true
    elseif x == "\\" then
      j = j + 1
      if j <= n and it[j] == "{" then
        open(j)
        last = j
      end
    end
    j = j + 1
  end
  if best then return best, closing(it, best, n, zsh) end
end
-- the number of words expand makes of the items a to n, without making them (a float: products can be large)
local function count(it, zsh, a, n)
  local total = 1.0
  while true do
    local i, close, commas = find(it, zsh, a, n)
    if not i or total >= 1e18 then return total end -- (shown says no more than that)
    if #commas > 0 then
      local alts, s = 0, i + 1
      for _, c in ipairs(commas) do alts, s = alts + count(it, zsh, s, c - 1), c + 1 end
      total = total * (alts + count(it, zsh, s, close - 1))
    else total = total * seqlen(text(it, i + 1, close - 1), zsh) end
    a = close + 1
  end
end

-- What an expansion makes is a list of steps in the order of its words: {word = w} is one word; {open = h} ... {close =
-- true} repeats the steps between them for each value of a hole, which the generated code counts through when it runs.
-- In a word's text a hole is MARK .. its name .. MARK (a script's own text holds none such); fe_bash.lua's q writes it as the loop's
-- variable. h: {name, from, to, step, width} for numbers, {name, list} for texts.
local MARK = "\0"
local HOLE = "%z([na]%d+)%z"
function M.holes(s) return s:find(HOLE) ~= nil end
-- the text with a digit or letter in each hole's place, for a test of its form
function M.sample(s) return (s:gsub("%z([na])%d+%z", {n = "0", a = "a"})) end
-- the text as a Lua expression: quote(text)..name..quote(text)
function M.holed(s, quote)
  local o, pos = {}, 1
  for first, name, last in s:gmatch("()" .. HOLE .. "()") do
    if first > pos or first == 1 then o[#o + 1] = quote(sub(s, pos, first - 1)) end
    o[#o + 1] = name
    pos = last
  end
  if pos <= #s then o[#o + 1] = quote(sub(s, pos)) end
  return concat(o, "..")
end

-- may a hole follow these items? Not where the text of each word decides how it is read: a name that goes on ($x{1..3}
-- is $x1 $x2 $x3), a user's or a directory's tilde (~{1..3}), zsh's =command, after a backslash
local function holefits(pre, zsh)
  local k = #pre
  while k > 0 and type(pre[k]) == "string" do k = k - 1 end
  local s = concat(pre, "", k + 1)
  local before = pre[k]
  if before and before.t == "var" and before.plain and not before.q and not s:find("[^%w_]") then return false end
  if s:find("[:=]~[^/]*$") or sub(s, -1) == "\\" then return false end
  if k == 0 and s:find("^~[^/]*$") then return false end
  return not (zsh and (s:find("==", 1, true) or k == 0 and sub(s, 1, 1) == "="))
end

-- the texts between the commas when a loop over them is the same as each written out, else nil: plain, not empty
local function plaintexts(alts)
  local o = {}
  for k, alt in ipairs(alts) do
    local s = text(alt, 1, #alt)
    if not s or not s:find("^[%w_./%-]+$") then return nil end
    o[k] = s
  end
  return o
end

local function append(a, b)
  local o = table.move(a, 1, #a, 1, {})
  return table.move(b, 1, #b, #o + 1, o)
end

-- expand: the steps of a list of items. mode 0: every word is written out; 1: sequences are holes; 2: lists of plain
-- texts too. nil when that takes more than maxwords words or maxsize items; else the steps, the words, the items
local function expand(its, zsh, mode, maxwords, maxsize)
  local steps_, words, size, depth = {}, 0, 0, 0
  local over = {}
  local walk
  -- (a loop around the steps of what follows)
  local function loop(kind, hole, pre, post, rest)
    depth = depth + 1
    hole.name = kind .. depth
    steps_[#steps_ + 1] = {open = hole}
    walk(append(pre, {MARK .. hole.name .. MARK}), post, rest)
    steps_[#steps_ + 1] = {close = true}
    depth = depth - 1
  end
  -- pre: the word so far; it: the items to go on with; rest: {items, rest} after those (apart: a brace opened in an
  -- alternative does not close in the text after it)
  function walk(pre, it, rest)
    local i, close, commas = find(it, zsh)
    if not i then
      pre = append(pre, it)
      if rest then return walk(pre, rest[1], rest[2]) end
      words, size = words + 1, size + #pre
      if words > maxwords or size > maxsize then error(over, 0) end
      steps_[#steps_ + 1] = {word = word(pre)}
      return
    end
    pre = append(pre, slice(it, 1, i - 1))
    local post = slice(it, close + 1, #it)
    -- (Lua allows 200 local variables in a function, and a loop has up to six)
    local fits = mode > 0 and depth < 25 and holefits(pre, zsh)
    if #commas > 0 then
      local alts, s = {}, i + 1
      for k, c in ipairs(commas) do alts[k], s = slice(it, s, c - 1), c + 1 end
      alts[#alts + 1] = slice(it, s, close - 1)
      local list = fits and mode > 1 and plaintexts(alts)
      if list then return loop("a", {list = list}, pre, post, rest) end
      for _, alt in ipairs(alts) do walk(pre, alt, {post, rest}) end
      return
    end
    local spec = text(it, i + 1, close - 1)
    local kind, from, to, inc, width = seqspec(spec, zsh)
    if fits and kind == "n" then
      return loop("n", {from = from, to = to, step = from <= to and inc or -inc, width = width}, pre, post, rest)
    end
    if words + seqlen(spec, zsh) > maxwords then error(over, 0) end
    local list = sequence(spec, zsh)
    if fits and not concat(list):find("%A") then return loop("a", {list = list}, pre, post, rest) end
    for _, s in ipairs(list) do
      -- (bash: a backslash the range makes is taken away by quote removal, leaving an empty word)
      local literal = s == "\\" or zsh and s:find("^[%[%*%?%^#]$")
      walk(append(pre, {literal and {t = "lit", s = zsh and s or "", q = true} or s}), post, rest)
    end
  end
  local ok, e = pcall(walk, {}, its, nil)
  if ok then return steps_, words, size end
  if e ~= over then error(e, 0) end
end

-- the most words written out in one compile (one command of the script: fe.units calls M.reset), and their items; the most words a command's
-- arguments may have, which are held in memory
M.MAXWORDS, M.MAXSIZE, M.MAXARGS = 100000, 2000000, 100000000
local FEW = 16 -- an expression of no more words is written out: the code is as short, and runs faster
local used, usedsz = 0, 0
function M.reset() used, usedsz, M.refused = 0, 0, nil end
local function charge(steps_, words, size)
  if steps_ then used, usedsz = used + words, usedsz + size end
  return steps_
end
local function shown(n) return n < 1e18 and string.format("%.0f", n) or "more than 1000000000000000000" end
local function refuse(n)
  M.refused = shown(n)
  return nil, M.refused
end
-- the steps with every word written out, for what cannot loop; as expand's callers get them
local function written(its, zsh)
  return charge(expand(its, zsh, 0, M.MAXWORDS - used, M.MAXSIZE - usedsz))
end
local function braceitems(w, zsh)
  local any = false
  for _, p in ipairs(w) do if p.t == "lit" and not p.q and p.s:find("{", 1, true) then any = true break end end
  local its = any and items(w)
  return its and find(its, zsh) and its
end
-- word -> its steps; nil when it has no brace expression; nil, a text with the count when it makes too many words.
-- lazy: the words are used one after the other, so their number does not matter
function M.expand(w, zsh, lazy)
  local its = braceitems(w, zsh)
  if not its then return nil end
  local n = count(its, zsh, 1, #its)
  if n <= FEW then return (expand(its, zsh, 0, FEW, math.huge)) end
  if n > M.MAXARGS and not lazy then return refuse(n) end
  local steps_ = expand(its, zsh, 1, 256, M.MAXSIZE) or
    charge(expand(its, zsh, 2, M.MAXWORDS - used, M.MAXSIZE - usedsz)) or written(its, zsh)
  if not steps_ then return refuse(n) end
  return steps_
end
-- word -> the list of its words; nil when it has no brace expression or makes too many to be written out
function M.list(w, zsh)
  local its = braceitems(w, zsh)
  local steps_ = its and written(its, zsh)
  if not steps_ then return nil end
  local o = {}
  for i, s in ipairs(steps_) do o[i] = s.word end
  return o
end

-- an integer as Lua code (-9223372036854775808 would be read as a float)
local function number(i) return i == math.mininteger and "math.mininteger" or tostring(i) end
M.number = number
-- the code of steps: each(word) gives a word's code. quote: a text as a Lua string; K: a constant table's code
function M.code(steps_, each, quote, K)
  local o = {}
  for k, s in ipairs(steps_) do
    local h = s.open
    if s.word then o[k] = each(s.word)
    elseif s.close then o[k] = "end"
    elseif h.list then
      local list = {}
      for i, x in ipairs(h.list) do list[i] = quote(x) end
      o[k] = "for _," .. h.name .. " in ipairs(" .. K("{" .. concat(list, ",") .. "}") .. ") do"
    else
      o[k] = "for " .. h.name .. "=" .. number(h.from) .. "," .. number(h.to) .. "," .. number(h.step) .. " do" ..
        (h.width and " local " .. h.name .. "=R.bx.bracepad(" .. h.name .. "," .. h.width .. ")" or "")
    end
  end
  return concat(o, " ")
end
-- the steps of one word that counts through one sequence of numbers: its hole and the word; else nil
function M.counted(steps_)
  local h = steps_ and #steps_ == 3 and steps_[1].open
  if h and not h.list then return h, steps_[2].word end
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
        local steps_ = M.expand(word(it), true)
        if not steps_ then return end
        p = {t = "zbrace", steps = steps_}
      end
    end
    parts[#parts + 1] = p
  end
  if mixed or param then return parts end
end

-- A zsh range can depend on parameters: the same sequence rules after expansion. nil: no range; nil, a text with the
-- count: too many
function M.zsequence(s)
  if not (s:match("^%-?%d+%.%.%-?%d+$") or s:match("^%-?%d+%.%.%-?%d+%.%.%-?%d+$") or s:match("^%g%.%.%g$")) then return end
  local n = seqlen(s, true)
  if n and n > M.MAXARGS then return nil, shown(n) end
  return n and sequence(s, true)
end
return M

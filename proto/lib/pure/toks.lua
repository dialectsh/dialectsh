-- SPDX-License-Identifier: MIT
-- toks: tokens as offsets into one source string, for hand-written parsers (parser notes 6, 7). MIT
-- A token is an index i into flat arrays: B.kind[i], B.a[i] (first byte), B.z[i] (last byte), B.nl[i] (a line end came
-- before it). No table per token and no copy of its text: B:text(i) cuts it only when asked. Kinds are the strings of
-- the spec (a keyword's or an operator's own text, or a rule's kind name), so comparing kinds compares interned strings.
--
-- spec = {
--   space = "[ \t\r]*",                    -- skipped before every token (anchored Lua pattern); default " \t\r\f\v"
--   newline = "nl" | false,                -- "\n" as a token of this kind; false (default): skipped, B.nl[i] is set
--   comments = {"#[^\n]*", …},             -- skipped like space (anchored patterns)
--   rules = {{"name", "[%a_][%w_]*"}, {"num", "%d+"}, {"str", function(src, p) return lastbyte end}, …},
--                                          -- tried in order after the operators fail; a function rule returns the
--                                          -- token's last byte, or nil if it does not apply; it may raise B:fail
--   ops = {"==", "=", "(", …},             -- fixed texts, longest match first (a byte trie: no text is cut)
--   words = {name = {"if", "else", …}},    -- a token of rule "name" whose text is one of these gets that text as kind
-- }
-- The tokens are made as the parser asks for them, so a parser can change the rules where the language does (a here-
-- document, a command word): B:cut(i, spec) drops the tokens from i on and goes on from their start with another spec.
-- Plain Lua on purpose: frontends run sealed, where a scanner bug is a clean error, not memory corruption. Measured on
-- the dsh test corpus (53 KB, 20605 tokens, t/parse/bench.lua): as fast as a lexer that makes a table and a text per
-- token (about 14 ms a pass), with half the allocation; lexing is about a tenth of a whole dsh compile.
local find, byte, sub = string.find, string.byte, string.sub
local M = {}

-- lines: byte offset -> line, column -------------------------------------------------------------------------------
-- Positions are asked for mostly in order: the last line and the next are tried before a binary search.
function M.lines(src)
  local starts = {1} for e in src:gmatch("\n()") do starts[#starts + 1] = e end
  local last, n = 1, #starts
  local L = {starts = starts}
  function L.line(p)
    local s = starts[last]
    if s <= p then local nx = starts[last + 1] if not nx or p < nx then return last end
      local n2 = starts[last + 2] if not n2 or p < n2 then last = last + 1 return last end end
    local lo, hi = 1, n
    while lo < hi do local m = (lo + hi + 1) // 2 if starts[m] <= p then lo = m else hi = m - 1 end end
    last = lo return lo end
  -- the column in characters (UTF-8), 1-based; bytes if the line is not valid UTF-8
  function L.col(p) local s = starts[L.line(p)] if p <= s then return 1 end
    return (utf8.len(src, s, p - 1) or p - s) + 1 end
  return L
end

-- a byte trie of fixed texts: node[byte] = child, node[0] = the text that ends here ------------------------------------
local function trie(texts)
  local root = {}
  for _, t in ipairs(texts or {}) do local nd = root
    for k = 1, #t do local b = byte(t, k) local c = nd[b] if not c then c = {} nd[b] = c end nd = c end
    nd[0] = t end
  return root
end
-- the longest text of the trie at p: text, last byte | nil
local function longest(root, src, p)
  local nd, best, bz, k = root, nil, nil, p
  while true do nd = nd[byte(src, k)] if not nd then return best, bz end
    if nd[0] then best, bz = nd[0], k end k = k + 1 end
end
-- the text of the trie that is exactly src[a..z]: text | nil
local function exact(root, src, a, z)
  local nd = root
  for k = a, z do nd = nd[byte(src, k)] if not nd then return nil end end
  return nd[0]
end

-- the first element of an anchored pattern ("[%a_]", "%d", "x"), to know which bytes can start a match; nil: any byte
local function firstclass(pat)
  local c = sub(pat, 1, 1)
  if c == "[" then local k = 2 if sub(pat, k, k) == "^" then k = k + 1 end if sub(pat, k, k) == "]" then k = k + 1 end
    while k <= #pat do local d = sub(pat, k, k) if d == "%" then k = k + 2 elseif d == "]" then break else k = k + 1 end end
    return sub(pat, 1, k) end
  if c == "%" then local d = sub(pat, 2, 2) if d:match("%a") then return sub(pat, 1, 2) end return "%" .. d end
  if c == "" or c:match("[%^%$%(%)%.%*%+%-%?]") then return nil end
  return "%" .. c                                -- a literal ("%" before a punctuation byte is always safe)
end
-- for each byte, the entries of list that can start there (an entry without a first class: every byte)
local function dispatch(list, patof)
  local d = {}
  for bt = 0, 255 do local ch, o = string.char(bt), {}
    for _, e in ipairs(list) do local fc = patof(e) fc = type(fc) == "string" and firstclass(fc)
      if not fc or find(ch, "^" .. fc) then o[#o + 1] = e end end
    d[bt] = o end
  return d
end

local function compile(spec)
  if spec.compiled then return spec.compiled end
  local nlskip = not spec.newline                 -- line ends are space too (B.nl tells where they were)
  local c = {space = "^" .. (spec.space or (nlskip and "[ \t\r\f\v\n]*" or "[ \t\r\f\v]*")), newline = spec.newline or false,
    ops = trie(spec.ops), words = {}}
  local comments, rules = {}, {}
  for i, p in ipairs(spec.comments or {}) do comments[i] = {"^" .. p, p} end
  for i, r in ipairs(spec.rules or {}) do rules[i] = {r[1], type(r[2]) == "string" and "^" .. r[2] or r[2], r[2]} end
  c.comments = dispatch(comments, function(e) return e[2] end)
  c.rules = dispatch(rules, function(e) return e[3] end)
  for k, ws in pairs(spec.words or {}) do c.words[k] = trie(ws) end
  spec.compiled = c return c
end

-- a token buffer and its cursor ------------------------------------------------------------------------------------
local B = {} B.__index = B

function M.new(src, spec, name)
  local b = setmetatable({src = src, name = name, kind = {}, a = {}, z = {}, nl = {}, n = 0, i = 1, p = 1,
    spec = compile(spec), lines = M.lines(src)}, B)
  return b
end

-- an error at a token (or a byte position, as {pos = p}): {k = "syntax", m, line, col, pos}, the shape the frontends raise
function B:fail(at, m, eof)
  local p = type(at) == "table" and at.pos or self.a[at] or #self.src + 1
  error({k = "syntax", m = m, name = self.name, line = self.lines.line(p), col = self.lines.col(p), pos = p, eof = eof}, 0)
end

-- the next token from byte p: kind, a, z, nl
local function scan(self, p)
  local c, src, nl = self.spec, self.src, false
  local space, comments = c.space, c.comments
  while true do
    local _, e = find(src, space, p)
    if e >= p and not nl and not c.newline then local x = find(src, "\n", p, true) if x and x <= e then nl = true end end
    p = e + 1
    local cs, moved = comments[byte(src, p) or 0], false
    for k = 1, #cs do local _, ce = find(src, cs[k][1], p) if ce and ce >= p then p = ce + 1 moved = true break end end
    if not moved then break end
  end
  if p > #src then return "eof", p, p - 1, true end
  local bt = byte(src, p)
  if bt == 10 and c.newline then return c.newline, p, p, nl end
  local op, oz = longest(c.ops, src, p)
  local kind, z
  local rs = c.rules[bt]
  for k = 1, #rs do local r = rs[k] local pat, e = r[2]
    if type(pat) == "string" then _, e = find(src, pat, p) else e = pat(src, p, self) end
    if e and e >= p then kind, z = r[1], e break end
  end
  -- an operator wins over a rule only if it is at least as long (">=" against a rule for ">"; "in" against a name: words)
  if op and (not z or oz >= z) then return op, p, oz, nl end
  if not kind then self:fail({pos = p}, "unexpected character '" .. (sub(src, p, p):match("[%g]") or ("\\" .. bt)) .. "'") end
  local w = c.words[kind] if w then local t = exact(w, src, p, z) if t then kind = t end end
  return kind, p, z, nl
end

-- make tokens up to index i
local function fill(self, i)
  local kind, a, z, nl = self.kind, self.a, self.z, self.nl
  while self.n < i do
    local n = self.n
    if n > 0 and kind[n] == "eof" then return end
    local k, ta, tz, tn = scan(self, self.p)
    n = n + 1 kind[n], a[n], z[n], nl[n] = k, ta, tz, tn self.n = n self.p = tz + 1
  end
end

-- the index of the token k ahead (0: the current one); past the end, the eof token
function B:peek(k) local i = self.i + (k or 0) if i > self.n then fill(self, i) if i > self.n then return self.n end end return i end
function B:kindof(k) return self.kind[self:peek(k)] end
-- take the current token: its index
function B:next() local i = self:peek() if self.kind[i] ~= "eof" then self.i = i + 1 end return i end
-- take the current token if it is of this kind: its index | nil
function B:accept(kind) local i = self:peek() if self.kind[i] == kind then self.i = i + 1 return i end end
-- take a token of this kind, or fail: "want expected near 'text'"
function B:expect(kind, want)
  local i = self:accept(kind) if i then return i end
  i = self:peek()
  if self.kind[i] == "eof" then self:fail(i, (want or "'" .. kind .. "'") .. " expected at the end", true) end
  self:fail(i, (want or "'" .. kind .. "'") .. " expected near '" .. self:text(i) .. "'")
end
-- backtracking: a mark is the cursor's index
function B:mark() return self.i end
function B:rewind(m) self.i = m end

-- a token's text (the only copy), and comparisons that make none
function B:text(i) return sub(self.src, self.a[i], self.z[i]) end
function B:len(i) return self.z[i] - self.a[i] + 1 end
function B:is(i, s)
  local a, z = self.a[i], self.z[i]
  if z - a + 1 ~= #s then return false end
  for k = 0, z - a do if byte(self.src, a + k) ~= byte(s, k + 1) then return false end end
  return true
end
function B:line(i) return self.lines.line(self.a[i]) end
function B:col(i) return self.lines.col(self.a[i]) end

-- change the rules from token i on (the cursor goes there too): the tokens after it are made again with spec
function B:cut(i, spec)
  local p = self.a[i] or self.p
  for k = self.n, i, -1 do self.kind[k], self.a[k], self.z[k], self.nl[k] = nil, nil, nil, nil end
  self.n = i - 1 self.p = p self.i = i
  if spec then self.spec = compile(spec) end
end
-- skip raw text up to byte p (a here-document's body, a fence): the next token starts there
function B:jump(p) self:cut(self.i) self.p = p end

M.trie, M.longest, M.exact = trie, longest, exact
return M

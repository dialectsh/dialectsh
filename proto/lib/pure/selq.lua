-- SPDX-License-Identifier: MIT
-- the sel query language's parser (spec/16 §7.2): query text -> steps. Pure, no runtime: the compiler checks a
-- sel { } block with it (lib/dsh/sel.lua) and the runtime compiles with it (lib/pure/dsel.lua). MIT
-- Q.parse(text) -> {steps..., text = text} or raises {pos =, m =}. A hole is written "${" .. "\0" .. n .. "}" by the
-- compiler (the n-th ${…} of the block); any other "${" in the text is an error naming a hole.
-- Steps: {k = "key", key = s | hole = n}, {k = "all"}, {k = "desc", key = | hole = | all = true}, {k = "attr", name = | all = true},
--   {k = "text"}, {k = "sub", t = "idx", i} | {t = "slice", a, b, s} | {t = "every"} | {t = "str", s} | {t = "hole", n} | {t = "filter", c}.
-- Conditions: {t = "or" | "and", a, b}, {t = "not", x}, {t = "exists", p = single}, {t = "cmp", op, l, r}, {t = "match", p = single, n = hole}.
-- Operands: {t = "path", p = {steps: key, attr, text, idx, str, hole}}, {t = "lit", v = s | true | false} or {t = "lit", null = true}, {t = "num", s = text}, {t = "hole", n}.
local sub, find, match, byte = string.sub, string.find, string.match, string.byte
local Q = {}

function Q.parse(text)
  local p = 1
  local function fail(m, at) error({pos = at or p, m = m}, 0) end
  local function ws() p = match(text, "^[ \t\r\n]*()", p) end
  local function hole()
    -- p at "${"
    local n = match(text, "^%${\0(%d+)}", p)
    if not n then fail("${…} in query text: a hole is bound only in a sel { } block; for a key or value from a variable write sel { … ${x} … }") end
    p = p + 4 + #n return tonumber(n) end
  local function name()
    local a, z = find(text, "^[%a_\128-\255][%w_\128-\255%-:]*", p)
    if not a then return nil end
    p = z + 1 return sub(text, a, z) end
  local function str()
    -- p at '"': JSON escapes
    local o, q = {}, p + 1
    while true do
      local a, z = find(text, '^[^"\\%z\1-\31$]+', q) if a then o[#o + 1] = sub(text, a, z) q = z + 1 end
      local c = sub(text, q, q)
      if c == '"' then p = q + 1 return table.concat(o) end
      if c == "$" then
        if sub(text, q + 1, q + 1) == "{" then
          fail("\"${\" inside a query string: a hole stands alone (.${x}, == ${x}), not inside quotes", q)
        end o[#o + 1] = "$" q = q + 1
      elseif c == "\\" then local e = sub(text, q + 1, q + 1)
        local map = {b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/"}
        if map[e] then o[#o + 1] = map[e] q = q + 2
        elseif e == "u" then local h = match(text, "^%x%x%x%x", q + 2) if not h then fail("bad \\u escape", q) end
          -- a surrogate pair is one character, as in JSON text (lib/pure/jsontext.lua); half of one is refused
          local cp, lo = tonumber(h, 16), match(text, "^\\u([dD][c-fC-F]%x%x)", q + 6)
          if cp >= 0xD800 and cp < 0xDC00 and lo then cp = 0x10000 + (cp - 0xD800) * 0x400 + (tonumber(lo, 16) - 0xDC00) q = q + 6
          elseif cp >= 0xD800 and cp < 0xE000 then fail("\\u" .. h .. " is half of a UTF-16 surrogate pair, not a character", q) end
          o[#o + 1] = utf8.char(cp) q = q + 6
        else fail("bad escape in a query string", q) end
      elseif c == "" then fail("unfinished string in the query", p)
      else fail("a control character in a query string", q) end end end
  local function int()
    local s = match(text, "^%-?%d+", p) if not s then return nil end
    local v = math.tointeger(tonumber(s)) if not v then fail("index too large") end
    p = p + #s return v end
  -- key = name | string | hole
  local function key(what)
    local c = sub(text, p, p)
    if c == '"' then return {key = str()} end
    if c == "$" and sub(text, p + 1, p + 1) == "{" then return {hole = hole()} end
    local n = name() if n then return {key = n} end
    fail("a key expected after " .. what .. " (a name, \"quoted\" or ${…})") end
  local cond
  local function single()
    -- p after "it"
    local steps = {}
    while true do
      local c = sub(text, p, p)
      if c == "." then
        if sub(text, p + 1, p + 1) == "." then
          fail("'..' is not allowed in a filter operand: an operand is a single path (it.a.b, it.@x, it.x.text(), it[0])")
        end
        p = p + 1
        local c2 = sub(text, p, p)
        if c2 == "@" then p = p + 1 local n = name() if not n then fail("an attribute name expected after .@") end steps[#steps + 1] = {k = "attr", name = n}
        elseif c2 == "*" then fail("'*' is not allowed in a filter operand: an operand is a single path")
        elseif find(text, "^text%(%)", p) then p = p + 6 steps[#steps + 1] = {k = "text"}
        else local k = key("'.'") k.k = "key" steps[#steps + 1] = k end
      elseif c == "[" then p = p + 1 ws()
        local c2 = sub(text, p, p)
        local st
        if c2 == '"' then st = {k = "key", key = str()}
        elseif c2 == "$" and sub(text, p + 1, p + 1) == "{" then st = {k = "sub", t = "hole", n = hole()}
      else
        local i = int()
        if not i then
          fail("an operand takes [index], [\"key\"] or [${…}] only: an operand is a single path")
        end st = {k = "sub", t = "idx", i = i}
      end
        ws() if sub(text, p, p) ~= "]" then fail("']' expected (an operand takes [index], [\"key\"] or [${…}] only)") end p = p + 1
        steps[#steps + 1] = st
      else return steps end end end
  local function operand()
    ws()
    local c = sub(text, p, p)
    if find(text, "^it[^%w_\128-\255%-]", p) or sub(text, p) == "it" then p = p + 2 return {t = "path", p = single()} end
    if c == '"' then return {t = "lit", v = str()} end
    if c == "$" and sub(text, p + 1, p + 1) == "{" then return {t = "hole", n = hole()} end
    if find(text, "^true%f[^%w_]", p) then p = p + 4 return {t = "lit", v = true} end
    if find(text, "^false%f[^%w_]", p) then p = p + 5 return {t = "lit", v = false} end
    if find(text, "^null%f[^%w_]", p) then p = p + 4 return {t = "lit", null = true} end
    local nm = match(text, "^%-?%d+%.?%d*[eE]?[-+]?%d*", p)
    if nm and nm ~= "" and nm ~= "-" then
      local m, ex = match(nm, "^(%-?[%d.]*)(.*)$")
      if not ((ex == "" and not find(m, "%.$")) or find(ex, "^[eE][-+]?%d+$")) then fail("a JSON number expected") end
      p = p + #nm return {t = "num", s = nm} end
    local w = match(text, "^[%a_][%w_]*", p)
    if w then fail("'" .. w .. "' in a filter: an operand is it.path, a literal (\"text\", a number, true, false, null) or ${…}; the candidate is 'it'") end
    fail("an operand expected (it.path, a literal or ${…})") end
  local function test()
    ws()
    if find(text, "^exists%s*%(", p) then p = match(text, "^exists%s*%(()", p) ws()
      if not (find(text, "^it[^%w_\128-\255%-]", p)) then fail("exists( ) takes a path from it: exists(it.x)") end
      p = p + 2 local s = single() ws() if sub(text, p, p) ~= ")" then fail("')' expected") end p = p + 1
      return {t = "exists", p = s} end
    local at = p
    local l = operand() ws()
    if sub(text, p, p + 1) == "=~" then p = p + 2 ws()
      if l.t ~= "path" then fail("=~ takes a path from it on its left: it.name =~ ${rx}", at) end
      if sub(text, p, p + 1) ~= "${" then fail("=~ takes a regex as a hole: it.name =~ ${re { … }} (there is no regex syntax inside sel)") end
      return {t = "match", p = l.p, n = hole()} end
    local op = match(text, "^[=!<>]=", p) or match(text, "^[<>]", p)
    if not op then
      if l.t == "path" then fail("a comparison expected after the path (==, !=, <, <=, >, >=); for presence write exists(" .. sub(text, at, p - 1) .. ")") end
      fail("a comparison expected (==, !=, <, <=, >, >=)") end
    p = p + #op
    local r = operand()
    if l.t ~= "path" and r.t ~= "path" then fail("a comparison in a filter needs it on one side (it.x == 1)", at) end
    return {t = "cmp", op = op, l = l, r = r} end
  local function unary()
    ws()
    local c = sub(text, p, p)
    if c == "!" and sub(text, p + 1, p + 1) ~= "=" then p = p + 1 return {t = "not", x = unary()} end
    if c == "(" then p = p + 1 local x = cond() ws() if sub(text, p, p) ~= ")" then fail("')' expected") end p = p + 1 return x end
    return test() end
  local function conj()
    local a = unary()
    while true do ws() if sub(text, p, p + 1) == "&&" then p = p + 2 a = {t = "and", a = a, b = unary()} else return a end end end
  function cond()
    local a = conj()
    while true do ws() if sub(text, p, p + 1) == "||" then p = p + 2 a = {t = "or", a = a, b = conj()} else return a end end end
  local depth = 0
  local function subscript()
    -- p after "["
    ws()
    local c = sub(text, p, p)
    local st
    if c == "]" then st = {k = "sub", t = "every"}
  elseif c == "?" then
    p = p + 1 depth = depth + 1
    if depth > 64 then
      fail("filters nested too deep")
    end st = {k = "sub", t = "filter", c = cond()} depth = depth - 1
    elseif c == '"' then st = {k = "sub", t = "str", s = str()}
    elseif c == "$" and sub(text, p + 1, p + 1) == "{" then st = {k = "sub", t = "hole", n = hole()}
    else
      local a = int() ws()
      if sub(text, p, p) == ":" then p = p + 1 ws()
        local b = int() ws() local s
        if sub(text, p, p) == ":" then
          p = p + 1 ws() s = int()
          if not s then
            fail("a slice step is an integer")
          end
          if s == 0 then
            fail("a slice step cannot be 0")
          end
        end
        st = {k = "sub", t = "slice", a = a, b = b, s = s or 1}
      elseif a then st = {k = "sub", t = "idx", i = a}
      else fail("inside [ ]: an index, a slice a:b, a \"key\", ${…}, ?filter or nothing") end end
    ws() if sub(text, p, p) ~= "]" then fail("']' expected") end p = p + 1
    return st end
  local q = {text = text}
  ws()
  if p > #text then fail("an empty query: a query starts with '.' (.key, .*, ..key, .[0])") end
  while true do
    ws()
    if p > #text then break end
    local c = sub(text, p, p)
    if c == "." and sub(text, p + 1, p + 1) == "." then p = p + 2
      if sub(text, p, p) == "*" then p = p + 1 q[#q + 1] = {k = "desc", all = true}
      elseif sub(text, p, p) == "." then fail("'...' is not a step")
      else local k = key("'..'") k.k = "desc" q[#q + 1] = k end
    elseif c == "." then p = p + 1
      local c2 = sub(text, p, p)
      if c2 == "*" then p = p + 1 q[#q + 1] = {k = "all"}
      elseif c2 == "@" then p = p + 1
        if sub(text, p, p) == "*" then p = p + 1 q[#q + 1] = {k = "attr", all = true}
        else local n = name() if not n then fail("an attribute name or * expected after .@") end q[#q + 1] = {k = "attr", name = n} end
      elseif c2 == "[" then p = p + 1 q[#q + 1] = subscript()
      elseif find(text, "^text%(%)", p) then p = p + 6 q[#q + 1] = {k = "text"}
      elseif c2 == "" or find(c2, "[ \t\r\n]") then
        if #q == 0 and p > #text then fail("'.' alone is the document; sel takes a path (.key, .*, ..key, .[0])") end
        fail("a key expected after '.'")
      else local k = key("'.'") k.k = "key" q[#q + 1] = k end
    elseif c == "[" then
      if #q == 0 then fail("a query starts with '.': .[0]") end
      p = p + 1 q[#q + 1] = subscript()
    elseif c == "|" then fail("sel has no pipes: it finds and edits; for reshaping use jq { }")
    elseif c == "$" and sub(text, p + 1, p + 1) == "{" then fail("a hole after a step needs '.': .${x}")
    else fail("unexpected '" .. c .. "' in the query; steps are .key, .*, ..key, .@attr, .text(), [ ]") end end
  return q end

-- a singular path (yamlSet, tomlSet, jsonSet): keys and indexes only, no hole left unbound
function Q.singular(q)
  for _, s in ipairs(q) do
    if not (s.k == "key" or (s.k == "sub" and (s.t == "idx" or s.t == "str" or s.t == "hole"))) then return false end end
  return true end

return setmetatable(Q, {__call = function() return Q end})

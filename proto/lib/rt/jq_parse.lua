-- SPDX-License-Identifier: MIT
-- rt/jq_parse.lua: the jq language's lexer and recursive-descent parser (program text to AST, jq.parse_program),
-- for lib/rt/jq.lua; the shared names go through J (rt/jq_value.lua). MIT
local J = R.need("jq_value")
local concat, M, make_number, newobj, NULL = J.concat, J.M, J.make_number, J.newobj, J.NULL
local oset, unsupported = J.oset, J.unsupported
---------------------------------------------------------------------------------------------------------------
-- lexer
---------------------------------------------------------------------------------------------------------------
local keywords = { ["module"] = 1, ["def"] = 1, ["if"] = 1, ["then"] = 1, ["elif"] = 1, ["else"] = 1, ["end"] = 1, ["as"] = 1,
  ["reduce"] = 1, ["foreach"] = 1, ["try"] = 1, ["catch"] = 1, ["label"] = 1, ["import"] = 1, ["include"] = 1,
  ["and"] = 1, ["or"] = 1, ["__loc__"] = 1 }
local ops = { "?//=", "?//", "//=", "|=", "+=", "-=", "*=", "/=", "%=", "==", "!=", "<=", ">=", "//", "..",
  "|", ",", "+", "-", "*", "/", "%", "=", "<", ">", "(", ")", "[", "]", "{", "}", ":", ";", "?", "." }
local function cerr(msg, pos, len) error({ compile = msg, pos = pos, len = len }, 0) end

local lex
-- string literal at s:sub(i) (s:byte(i) == '"') -> {parts = {str | {src}}}, next index
local function lex_string(s, i)
  local parts, buf, j = {}, {}, i + 1
  while true do
    local c = s:sub(j, j)
    if c == "" then cerr("syntax error, unterminated string literal", i, 1) end
    if c == '"' then
      if #buf > 0 or #parts == 0 then parts[#parts + 1] = concat(buf) end
      return parts, j + 1
    end
    if c == "\\" then
      local e = s:sub(j + 1, j + 1)
      if e == "(" then
        if #buf > 0 then parts[#parts + 1] = concat(buf); buf = {} end
        -- find the matching ')' by lexing
        local toks, endi = lex(s, j + 2, true)
        parts[#parts + 1] = { toks = toks }
        j = endi
      else
        -- jq's lexer takes a run of escapes as one token and reads it as a JSON string (surrogate pairs, lone
        -- surrogates and their messages are the JSON parser's)
        local q = j
        while true do
          if s:find('^\\["\\/bfnrt]', q) then q = q + 2
          elseif s:find("^\\u%x%x%x%x", q) then q = q + 6
          else break end
        end
        if q == j then q = j + 2 end
        local run = s:sub(j, q - 1)
        local ok, r = pcall(M.parse_json, '"' .. run .. '"')
        if not ok then
          if type(r) == "table" and r.parse then cerr(r.parse, j, #run) end
          error(r, 0)
        end
        buf[#buf + 1] = r
        j = q
      end
    else
      buf[#buf + 1] = c; j = j + 1
    end
  end
end
-- tokens: {t = "num"|"str"|"ident"|"field"|"var"|"format"|"op"|"kw"|"eof", v = ..., pos = i}
lex = function(s, i, interp)
  local toks, depth = {}, 0
  i = i or 1
  while true do
    local a = s:find("[^ \t\r\n]", i)
    if not a then
      if interp then cerr("unterminated string interpolation") end
      toks[#toks + 1] = { t = "eof", pos = #s + 1 }; return toks, #s + 1
    end
    i = a
    local c = s:sub(i, i)
    if c == "#" then
      -- (jq 1.7.1: a backslash escapes the next character, a newline too)
      local q = i + 1
      while true do
        local x = s:find("[\\\n]", q)
        if not x then i = #s + 1 break end
        if s:byte(x) == 10 then i = x + 1 break end
        q = (s:byte(x + 1) == 13 and s:byte(x + 2) == 10) and x + 3 or x + 2
      end
    elseif c == '"' then
      local parts, ni = lex_string(s, i)
      toks[#toks + 1] = { t = "str", v = parts, pos = i }; i = ni
    elseif s:find("^%d", i) or s:find("^%.%d", i) then
      local lit = s:match("^%d+%.?%d*", i) or s:match("^%.%d+", i)
      local e = s:match("^[eE][-+]?%d+", i + #lit)
      if e then lit = lit .. e end
      toks[#toks + 1] = { t = "num", v = lit, pos = i }; i = i + #lit
    elseif s:find("^[%a_]", i) then
      local w = s:match("^[%a_][%w_]*", i)
      local w2 = s:match("^[%a_][%w_]*::[%a_][%w_]*", i)
      w = w2 or w
      toks[#toks + 1] = { t = keywords[w] and "kw" or "ident", v = w, pos = i }; i = i + #w
    elseif c == "$" then
      local w = s:match("^%$([%a_][%w_]*::[%a_][%w_]*)", i) or s:match("^%$([%a_][%w_]*)", i)
      if not w then cerr("syntax error: unexpected '$'") end
      toks[#toks + 1] = { t = "var", v = w, pos = i }; i = i + 1 + #w
    elseif c == "@" then
      local w = s:match("^@([%w_]+)", i)
      if not w then cerr("syntax error: unexpected '@'") end
      toks[#toks + 1] = { t = "format", v = w, pos = i }; i = i + 1 + #w
    elseif s:find("^%.[%a_]", i) then
      local w = s:match("^%.([%a_][%w_]*)", i)
      toks[#toks + 1] = { t = "field", v = w, pos = i }; i = i + 1 + #w
    else
      local found
      for _, op in ipairs(ops) do
        if s:sub(i, i + #op - 1) == op then found = op break end
      end
      if not found then cerr("syntax error: unexpected character '" .. c .. "'") end
      if interp then
        if found == "(" then depth = depth + 1
        elseif found == ")" then
          if depth == 0 then toks[#toks + 1] = { t = "eof", pos = i }; return toks, i + 1 end
          depth = depth - 1
        end
      end
      toks[#toks + 1] = { t = "op", v = found, pos = i }; i = i + #found
    end
  end
end

---------------------------------------------------------------------------------------------------------------
-- parser -> AST
---------------------------------------------------------------------------------------------------------------
local P = {}
P.__index = P
local function parser(toks, src) return setmetatable({ toks = toks, i = 1, src = src }, P) end
-- $__loc__: {file, line} of the token
function P:loc(t)
  local line = 1
  for _ in (self.src or ""):sub(1, t.pos - 1):gmatch("\n") do line = line + 1 end
  local o = newobj(); oset(o, "file", "<top-level>"); oset(o, "line", line + 0.0)
  return o
end
function P:peek(o) return self.toks[self.i + (o or 0)] end
function P:next() local t = self.toks[self.i]; self.i = self.i + 1; return t end
function P:isop(v, o) local t = self:peek(o); return t.t == "op" and t.v == v end
function P:iskw(v, o) local t = self:peek(o); return t.t == "kw" and t.v == v end
local TOKNAME = { num = "LITERAL", str = "QQSTRING_START", ident = "IDENT", field = "FIELD", var = "BINDING", format = "FORMAT" }
local function tokdesc(t)
  if t.t == "eof" then return "end of file" end
  if TOKNAME[t.t] then return TOKNAME[t.t] end
  if t.t == "op" then return #t.v == 1 and "'" .. t.v .. "'" or '"' .. t.v .. '"' end
  return '"' .. tostring(t.v) .. '"'
end
local function toklen(t)
  if t.t == "var" then return #t.v + 1 elseif t.t == "field" or t.t == "format" then return #t.v + 1 end
  if t.t == "eof" or t.t == "str" then return 1 end
  return #tostring(t.v)
end
local function synerr(t, extra) cerr("syntax error, unexpected " .. tokdesc(t) .. (extra or ""), t.pos, toklen(t)) end
function P:expectop(v)
  local t = self:next()
  if not (t.t == "op" and t.v == v) then synerr(t, ", expecting '" .. v .. "'") end
end
function P:expectkw(v)
  local t = self:next()
  if not (t.t == "kw" and t.v == v) then synerr(t) end
end

-- pipe level: def, 'as', '|'
function P:pipe()
  if self:iskw("def") then
    local d = self:funcdef()
    local rest = self:pipe()
    return { t = "def", name = d.name, params = d.params, body = d.body, rest = rest }
  end
  local lhs = self:comma()
  if self:iskw("as") then
    self:next()
    local pats = { self:pattern() }
    while self:isop("?//") do self:next(); pats[#pats + 1] = self:pattern() end
    self:expectop("|")
    local body = self:pipe()
    if #pats == 1 then return { t = "as", src = lhs, pat = pats[1], body = body } end
    return { t = "asalt", src = lhs, pats = pats, body = body, pat = pats[1] }
  end
  if self:isop("|") then self:next(); return { t = "pipe", a = lhs, b = self:pipe() } end
  return lhs
end
function P:funcdef()
  self:expectkw("def")
  local nt = self:next()
  if nt.t ~= "ident" and nt.t ~= "kw" then cerr("syntax error: bad function name") end
  local params = {}
  if self:isop("(") then
    self:next()
    repeat
      local p = self:next()
      if p.t == "var" then params[#params + 1] = { name = p.v, var = true }
      elseif p.t == "ident" then params[#params + 1] = { name = p.v }
      else cerr("syntax error: bad parameter") end
      local more = self:isop(";"); if more then self:next() end
    until not more
    self:expectop(")")
  end
  self:expectop(":")
  local body = self:pipe()
  self:expectop(";")
  return { name = nt.v, params = params, body = body }
end
function P:pattern()
  local t = self:peek()
  if t.t == "var" then self:next(); return { t = "pvar", name = t.v } end
  if self:isop("[") then
    self:next()
    local elems = {}
    repeat elems[#elems + 1] = self:pattern(); local m = self:isop(","); if m then self:next() end until not m
    self:expectop("]")
    return { t = "parr", elems = elems }
  end
  if self:isop("{") then
    self:next()
    local entries = {}
    repeat
      local k = self:next()
      local e
      if k.t == "var" then
        e = { key = { t = "lit", v = k.v }, bind = k.v }
        if self:isop(":") then self:next(); e.pat = self:pattern() end
      elseif k.t == "ident" or k.t == "kw" then
        self:expectop(":"); e = { key = { t = "lit", v = k.v }, pat = self:pattern() }
      elseif k.t == "str" then
        self:expectop(":"); e = { key = { t = "str", parts = k.v }, pat = self:pattern() }
      elseif k.t == "op" and k.v == "(" then
        local ke = self:pipe(); self:expectop(")"); self:expectop(":")
        e = { key = ke, pat = self:pattern() }
      else synerr(k) end
      entries[#entries + 1] = e
      local m = self:isop(","); if m then self:next() end
    until not m
    self:expectop("}")
    return { t = "pobj", entries = entries }
  end
  synerr(self:peek(), ", expecting BINDING or '[' or '{'")
end
function P:comma()
  local lhs = self:alt()
  while self:isop(",") do self:next(); lhs = { t = "comma", a = lhs, b = self:alt() } end
  return lhs
end
-- '//' is right-associative and binds looser than assignment (jq 1.7.1 parser.y: %right "//" above %nonassoc
-- '=' SETPIPE ...): `.a |= empty // 2` is `(.a |= empty) // 2`
function P:alt()
  local lhs = self:assign()
  if self:isop("//") then self:next(); return { t = "alt", a = lhs, b = self:alt() } end
  return lhs
end
local assignops = { ["="] = 1, ["|="] = 1, ["+="] = 1, ["-="] = 1, ["*="] = 1, ["/="] = 1, ["%="] = 1, ["//="] = 1 }
function P:assign()
  local lhs = self:orexp()
  local t = self:peek()
  if t.t == "op" and assignops[t.v] then
    self:next()
    local rhs = self:orexp()
    local t2 = self:peek()
    -- non-associative
    if t2.t == "op" and assignops[t2.v] then synerr(t2) end
    return { t = "assign", op = t.v, lhs = lhs, rhs = rhs }
  end
  return lhs
end
function P:orexp()
  local lhs = self:andexp()
  while self:iskw("or") do self:next(); lhs = { t = "or", a = lhs, b = self:andexp() } end
  return lhs
end
function P:andexp()
  local lhs = self:cmpexp()
  while self:iskw("and") do self:next(); lhs = { t = "and", a = lhs, b = self:cmpexp() } end
  return lhs
end
local cmpops = { ["=="] = 1, ["!="] = 1, ["<"] = 1, ["<="] = 1, [">"] = 1, [">="] = 1 }
function P:cmpexp()
  local lhs = self:addexp()
  local t = self:peek()
  if t.t == "op" and cmpops[t.v] then
    self:next()
    local rhs = self:addexp()
    local t2 = self:peek()
    if t2.t == "op" and cmpops[t2.v] then synerr(t2) end
    return { t = "cmp", op = t.v, a = lhs, b = rhs }
  end
  return lhs
end
function P:addexp()
  local lhs = self:mulexp()
  while self:isop("+") or self:isop("-") do
    local op = self:next().v
    lhs = { t = "arith", op = op, a = lhs, b = self:mulexp() }
  end
  return lhs
end
function P:mulexp()
  local lhs = self:unary()
  while self:isop("*") or self:isop("/") or self:isop("%") do
    local op = self:next().v
    lhs = { t = "arith", op = op, a = lhs, b = self:unary() }
  end
  return lhs
end
function P:unary()
  if self:isop("-") then self:next(); return { t = "neg", e = self:postfix() } end
  return self:postfix()
end
-- object values (DictExpr): Expr ('|' Expr)*, an expression without ','
function P:objval()
  local lhs = self:alt()
  if self:isop("|") then self:next(); return { t = "pipe", a = lhs, b = self:objval() } end
  return lhs
end

function P:suffixes(e, start_dot)
  while true do
    local t = self:peek()
    if t.t == "field" then self:next(); e = { t = "index", target = e, key = { t = "lit", v = t.v } }
    elseif t.t == "op" and t.v == "." and self:peek(1).t == "str" then
      self:next(); local s = self:next(); e = { t = "index", target = e, key = { t = "str", parts = s.v } }
    elseif t.t == "op" and t.v == "." and self:isop("[", 1) then
      -- jq 1.7: .a.[0]
      self:next()
    elseif t.t == "op" and t.v == "[" then
      self:next()
      if self:isop("]") then self:next(); e = { t = "iter", target = e }
      elseif self:isop(":") then
        self:next(); local to = self:pipe(); self:expectop("]")
        e = { t = "slice", target = e, to = to }
      else
        local k = self:pipe()
        if self:isop(":") then
          self:next()
          if self:isop("]") then self:next(); e = { t = "slice", target = e, from = k }
          else local to = self:pipe(); self:expectop("]"); e = { t = "slice", target = e, from = k, to = to } end
        else self:expectop("]"); e = { t = "index", target = e, key = k } end
      end
    elseif t.t == "op" and t.v == "?" then
      self:next()
      -- jq's INDEX_OPT/EACH_OPT: after an index, slice or iteration only that one step is optional
      if (e.t == "index" or e.t == "slice" or e.t == "iter") and not e.opt then e.opt = true
      else e = { t = "try", body = e } end
    elseif t.t == "kw" and t.v == "as" then return e
    else return e end
  end
end

function P:postfix() return self:suffixes(self:term()) end

function P:term()
  local t = self:next()
  if t.t == "num" then return { t = "lit", v = make_number(t.v), pos = t.pos, len = #t.v } end
  if t.t == "str" then return { t = "str", parts = t.v } end
  if t.t == "format" then
    if self:peek().t == "str" then local s = self:next(); return { t = "str", parts = s.v, fmt = t.v } end
    return { t = "format", name = t.v }
  end
  if t.t == "field" then return { t = "index", target = { t = "id" }, key = { t = "lit", v = t.v } } end
  if t.t == "var" then
    if t.v == "__loc__" then return { t = "lit", v = self:loc(t) } end
    return { t = "var", name = t.v, pos = t.pos, len = #t.v + 1 }
  end
  if t.t == "op" then
    if t.v == "." then
      if self:peek().t == "str" then local s = self:next(); return { t = "index", target = { t = "id" }, key = { t = "str", parts = s.v } } end
      return { t = "id" }
    elseif t.v == ".." then return { t = "call", name = "recurse", args = {} }
    elseif t.v == "(" then local e = self:pipe(); self:expectop(")"); return { t = "paren", e = e }
    elseif t.v == "[" then
      if self:isop("]") then self:next(); return { t = "array" } end
      local e = self:pipe(); self:expectop("]"); return { t = "array", e = e }
    elseif t.v == "{" then return self:object()
    elseif t.v == "-" then return { t = "neg", e = self:postfix() }
    end
    if t.v == "}" then cerr("syntax error, unexpected INVALID_CHARACTER, expecting end of file", t.pos) end
    synerr(t, self.i == 2 and ", expecting end of file" or nil)
  end
  if t.t == "kw" then
    if t.v == "if" then return self:ifexp()
    elseif t.v == "try" then
      local body = self:postfix_noq()
      local catch
      if self:iskw("catch") then self:next(); catch = self:postfix_noq() end
      return { t = "try", body = body, catch = catch, explicit = true }
    elseif t.v == "reduce" or t.v == "foreach" then
      local src = self:alt()
      self:expectkw("as")
      local pat = self:pattern()
      self:expectop("(")
      local init = self:pipe(); self:expectop(";")
      local upd = self:pipe()
      local ext
      if t.v == "foreach" and self:isop(";") then self:next(); ext = self:pipe() end
      self:expectop(")")
      return { t = t.v, src = src, pat = pat, init = init, upd = upd, ext = ext }
    elseif t.v == "label" then
      local v = self:next()
      if v.t ~= "var" then cerr("syntax error: label needs $name") end
      self:expectop("|")
      return { t = "label", name = v.v, body = self:pipe() }
    elseif t.v == "def" then
      self.i = self.i - 1
      local d = self:funcdef()
      local rest = self:pipe()
      return { t = "def", name = d.name, params = d.params, body = d.body, rest = rest }
    end
    synerr(t)
  end
  if t.t == "ident" then
    if t.v == "break" then
      local v = self:next()
      if v.t ~= "var" then cerr("syntax error: break needs $label") end
      return { t = "break", name = v.v, pos = t.pos, len = v.pos + 1 + #v.v - t.pos }
    end
    if t.v == "null" or t.v == "true" or t.v == "false" then
      if not self:isop("(") then return { t = "lit", v = (t.v == "null") and NULL or (t.v == "true"), pos = t.pos, len = #t.v } end
    end
    local args = {}
    if self:isop("(") then
      self:next()
      repeat args[#args + 1] = self:pipe(); local m = self:isop(";"); if m then self:next() end until not m
      self:expectop(")")
    end
    return { t = "call", name = t.v, args = args, pos = t.pos, len = #t.v }
  end
  synerr(t)
end
-- try bodies bind tighter than postfix '?': parse a term with suffixes except a trailing '?'
function P:postfix_noq() return self:suffixes(self:term()) end
function P:ifexp()
  local conds = {}
  local c = self:pipe(); self:expectkw("then"); local b = self:pipe()
  conds[1] = { c, b }
  local els
  while true do
    if self:iskw("elif") then
      self:next(); local c2 = self:pipe(); self:expectkw("then"); conds[#conds + 1] = { c2, self:pipe() }
    elseif self:iskw("else") then self:next(); els = self:pipe(); self:expectkw("end"); break
    else self:expectkw("end"); break end
  end
  return { t = "if", conds = conds, els = els }
end
function P:object()
  local entries = {}
  if self:isop("}") then self:next(); return { t = "object", entries = entries } end
  repeat
    local k = self:next()
    local e
    if k.t == "var" then
      if k.v == "__loc__" then e = { key = { t = "lit", v = "__loc__" }, val = { t = "lit", v = self:loc(k) } }
      elseif self:isop(":") then e = { key = { t = "var", name = k.v, pos = k.pos, len = #k.v + 1 } }
      else e = { key = { t = "lit", v = k.v }, val = { t = "var", name = k.v, pos = k.pos, len = #k.v + 1 } } end
    elseif k.t == "ident" or k.t == "kw" then
      e = { key = { t = "lit", v = k.v } }
    elseif k.t == "num" then
      local q = self:peek()
      local stop = q.pos
      while not (q.t == "eof" or (q.t == "op" and (q.v == ":" or q.v == "," or q.v == "}"))) do self:next(); q = self:peek(); stop = q.pos end
      cerr("May need parentheses around object key expression", k.pos, stop - k.pos)
    elseif k.t == "str" then
      e = { key = { t = "str", parts = k.v } }
    elseif k.t == "format" then
      if self:peek().t == "str" then local s = self:next(); e = { key = { t = "str", parts = s.v, fmt = k.v } }
      else unsupported("format as object key") end
    elseif k.t == "op" and k.v == "(" then
      local ke = self:pipe(); self:expectop(")"); e = { key = ke }
      if not self:isop(":") then cerr("syntax error: computed object key needs a value") end
    else synerr(k) end
    if self:isop(":") and not e.val then
      self:next()
      e.val = self:objval()
    elseif not e.val then
      -- {a} = {a: .a}, {"a b"} = {"a b": .["a b"]}
      e.val = { t = "index", target = { t = "id" }, key = e.key }
    end
    entries[#entries + 1] = e
    local m = self:isop(","); if m then self:next() end
    -- (jq 1.8: a trailing comma)
    if m and self:isop("}") then m = false end
  until not m
  self:expectop("}")
  return { t = "object", entries = entries }
end

-- Module headers accept literal metadata only. Never run filters while loading a file.
local function constant(n)
  if n.t == "lit" then return n.v end
  if n.t == "neg" and n.e.t == "lit" and J.kind(n.e.v) == "number" then return J.negate(n.e.v) end
  if n.t == "paren" then return constant(n.e) end
  if n.t == "str" and not n.fmt and #n.parts == 1 and type(n.parts[1]) == "string" then return n.parts[1] end
  if n.t == "object" then
    local obj = newobj()
    for _, entry in ipairs(n.entries) do
      local key, val = constant(entry.key), constant(entry.val)
      if type(key) ~= "string" or val == nil then return end
      oset(obj, key, val)
    end
    return obj
  end
  if n.t == "array" then
    local a = J.newarr()
    local function add(e)
      if e.t == "comma" then return add(e.a) and add(e.b) end
      local v = constant(e)
      if v == nil then return false end
      a[#a + 1] = v
      return true
    end
    if not n.e or add(n.e) then return a end
  end
end

function P:metadata()
  local pos = self:peek().pos
  local value = constant(self:pipe())
  local len = self:peek().pos - pos
  if value == nil then cerr("Module metadata must be constant", pos, len) end
  if J.kind(value) ~= "object" then cerr("Module metadata must be an object", pos, len) end
  return value
end

function P:header()
  local meta, deps = newobj(), J.newarr()
  if self:iskw("module") then
    self:next()
    meta = self:metadata()
    self:expectop(";")
  end
  while self:iskw("import") or self:iskw("include") do
    local directive, path = self:next(), self:next()
    if path.t ~= "str" then synerr(path) end
    if #path.v ~= 1 or type(path.v[1]) ~= "string" then
      cerr("Import path must be constant", path.pos, self:peek().pos - path.pos)
    end
    local alias, data = NULL, false
    if directive.v == "import" then
      self:expectkw("as")
      local name = self:next()
      if name.t ~= "ident" and name.t ~= "var" then synerr(name) end
      alias, data = name.v, name.t == "var"
    end
    local dep = self:isop(";") and newobj() or self:metadata()
    self:expectop(";")
    oset(dep, "as", alias)
    oset(dep, "is_data", data)
    oset(dep, "relpath", path.v[1])
    deps[#deps + 1] = dep
  end
  oset(meta, "deps", deps)
  return meta
end

local function parse_program(src, library)
  local toks = lex(src, 1, false)
  local p = parser(toks, src)
  -- string parts with interpolation: parse their token lists
  local function fix(node)
    if type(node) ~= "table" then return end
    if node.t == "str" or (node.parts and node.t == nil) then
      for i, part in ipairs(node.parts) do
        if type(part) == "table" and part.toks then
          local sp = parser(part.toks, src)
          local e = sp:pipe()
          if sp:peek().t ~= "eof" then cerr("syntax error in string interpolation") end
          node.parts[i] = { e = e }
        end
      end
    end
    for k, v in pairs(node) do if type(v) == "table" and k ~= "v" then fix(v) end end
  end
  local meta = p:header()
  if library then
    local defs, keys = {}, J.newarr()
    while p:iskw("def") do
      local d = p:funcdef()
      fix(d.body)
      defs[#defs + 1] = d
      keys[#keys + 1] = d.name .. "/" .. #d.params
    end
    if p:peek().t ~= "eof" then synerr(p:peek(), ", expecting end of file") end
    oset(meta, "defs", keys)
    return defs, meta
  end
  if p:peek().t == "eof" then error({ compile_errors = { "jq: error: Top-level program not given (try \".\")" } }, 0) end
  local ast = p:pipe()
  if p:peek().t ~= "eof" then synerr(p:peek(), ", expecting end of file") end
  fix(ast)
  return ast, meta
end
M.parse_program = parse_program
J.cerr, J.parse_program = cerr, parse_program
return J

-- SPDX-License-Identifier: MIT
-- ninja frontend: a build.ninja file -> Lua text for lib/rt/ninja.lua (spec/13-ninja.md). MIT
-- Pure compiler: ninja's lexer and parser. units() emits the file's statements as Lua table literals and a call
-- __n.main(statements); the runtime evaluates them in order (variables, scopes, include and subninja, which it parses
-- with fe.parse). A syntax error is emitted as __n.fail(error), so the runtime prints it in ninja's form.
-- Statements (lists; at: byte offsets where ninja would point an error):
--   {"v", at, name, ev}                                  a variable
--   {"r", at, name, binds, atend}                        a rule (at: the end of its line; atend: after its block)
--   {"p", at, name, binds, atend}                        a pool
--   {"b", at, outs, impouts, rule, ins, imps, orders, valids, binds, atend}   a build (at: its rule name)
--   {"d", at, paths, ats}                                a default (ats: after each path)
--   {"i", at, path} include, {"s", at, path} subninja
-- binds: a list of {name, ev, at}. ev, an unevaluated string: a list of pieces, text (a string) or a variable ({name}).
local fe = {program = true, chunk = true, environment = "ninja"}
local find, sub = string.find, string.sub
local KEYWORDS = {build = true, rule = true, pool = true, default = true, include = true, subninja = true}

-- errors: {k = "ninja", msg, at, path}; the runtime prints ninja's "FILE:LINE: MSG", the line and a caret
local function lexer(src, path)
  local L = {pos = 1, last = 1}
  local n = #src
  local function fail(msg, at) error({k = "ninja", msg = msg, at = at or L.last, path = path}, 0) end
  L.fail = fail
  local function atstart(p) return p == 1 or sub(src, p - 1, p - 1) == "\n" end
  -- spaces and `$` line continuations
  local function eatspace()
    while true do
      local _, b = find(src, "^ +", L.pos)
      if b then L.pos = b + 1
      elseif sub(src, L.pos, L.pos + 1) == "$\n" then L.pos = L.pos + 2
      elseif sub(src, L.pos, L.pos + 2) == "$\r\n" then L.pos = L.pos + 3
      else return end end end
  -- the next token: kind, word. Comment lines are skipped; a blank line is a newline; spaces at a line's start an indent
  function L.token()
    while true do
      local p = L.pos
      local st = atstart(p)
      local _, b = find(src, "^ *", p)
      local q = b + 1
      local c = sub(src, q, q)
      L.last = st and p or q
      if q > n then L.pos = q L.last = q return "eof" end
      if c == "#" and st then
        local e = find(src, "\n", q, true)
        L.pos = e and e + 1 or n + 1
      elseif c == "\n" or sub(src, q, q + 1) == "\r\n" then
        L.last = q L.pos = q + (c == "\n" and 1 or 2) return "newline"
      elseif b >= p and st then L.pos = q return "indent"
      else
        L.last = q
        local i, j = find(src, "^[%w_.%-]+", q)
        if i then local w = sub(src, i, j) L.pos = j + 1 eatspace()
          if KEYWORDS[w] then return w, w end
          return "ident", w end
        if c == ":" then L.pos = q + 1 eatspace() return ":" end
        if c == "=" then L.pos = q + 1 eatspace() return "=" end
        if sub(src, q, q + 1) == "||" then L.pos = q + 2 eatspace() return "||" end
        if sub(src, q, q + 1) == "|@" then L.pos = q + 2 eatspace() return "|@" end
        if c == "|" then L.pos = q + 1 eatspace() return "|" end
        if c == "\t" then fail("tabs are not allowed, use spaces", q) end
        L.pos = q + 1
        return "error", c end end end
  -- an unevaluated string: a path (ends at a space, ':', '|' or a line end) or a value (ends at the line end, taken)
  function L.evalstring(ispath)
    local ev, buf = {}, {}
    local function flush() if #buf > 0 then ev[#ev + 1] = table.concat(buf) buf = {} end end
    while true do
      local p = L.pos
      local c = sub(src, p, p)
      L.last = p
      if p > n then if not ispath then fail("unexpected EOF") end break end
      if c == "$" then
        local d = sub(src, p + 1, p + 1)
        if d == "$" or d == " " or d == ":" then buf[#buf + 1] = d L.pos = p + 2
        elseif d == "\n" or sub(src, p + 1, p + 2) == "\r\n" then
          L.pos = p + (d == "\n" and 2 or 3)
          local _, b = find(src, "^ *", L.pos) L.pos = b + 1
        elseif d == "{" then
          local i, j = find(src, "^[%w_.%-]+}", p + 2)
          if not i then fail("bad $-escape (literal $ must be written as $$)", p) end
          flush() ev[#ev + 1] = {sub(src, i, j - 1)} L.pos = j + 1
        else
          local i, j = find(src, "^[%w_%-]+", p + 1)
          if not i then fail("bad $-escape (literal $ must be written as $$)", p) end
          flush() ev[#ev + 1] = {sub(src, i, j)} L.pos = j + 1 end
      elseif ispath then
        local i, j = find(src, "^[^$ :|\r\n]+", p)
        if not i then break end
        buf[#buf + 1] = sub(src, i, j) L.pos = j + 1
      else
        local i, j = find(src, "^[^$\r\n]+", p)
        if i then buf[#buf + 1] = sub(src, i, j) L.pos = j + 1
        elseif c == "\n" then L.pos = p + 1 break
        elseif sub(src, p, p + 1) == "\r\n" then L.pos = p + 2 break
        else fail("carriage returns are not allowed, use newlines") end end end
    flush()
    if ispath then eatspace() end
    return ev end
  return L end

-- the statements of a file -> list
function fe.parse(src, path)
  local L = lexer(src, path)
  local out = {}
  local NAMES = {newline = "newline", eof = "eof", ident = "identifier", ["="] = "'='", [":"] = "':'", ["|"] = "'|'", ["||"] = "'||'", indent = "indent"}
  local function expect(want, got)
    local k = got or L.token()
    if k ~= want then L.fail("expected " .. (NAMES[want] or want) .. ", got " .. (NAMES[k] or k)) end end
  local function paths()
    local t = {}
    while true do local ev = L.evalstring(true) if #ev == 0 then break end t[#t + 1] = ev end
    return t end
  -- the indented `name = value` lines under a rule, build or pool; ends at the first other line (peeked)
  local function binds()
    local t = {}
    while true do
      local save = L.pos
      local k = L.token()
      if k ~= "indent" then L.pos = save break end
      local k2, name = L.token()
      if k2 ~= "ident" and not KEYWORDS[k2] then L.fail("expected variable name") end
      expect("=")
      local ev = L.evalstring(false)
      t[#t + 1] = {name, ev, L.last} end
    return t end
  while true do
    local k, w = L.token()
    local at = L.last
    if k == "eof" then break
    elseif k == "newline" then
    elseif k == "indent" then L.fail("unexpected indent")
    elseif k == "ident" then
      expect("=")
      out[#out + 1] = {"v", at, w, L.evalstring(false)}
    elseif k == "rule" or k == "pool" then
      local k2, name = L.token()
      if k2 ~= "ident" and not KEYWORDS[k2] then L.fail("expected " .. k .. " name") end
      expect("newline")
      local at2 = L.last
      local b = binds()
      out[#out + 1] = {k == "rule" and "r" or "p", at2, name, b, L.last}
    elseif k == "build" then
      local outs = paths()
      local impouts = {}
      local k2 = L.token()
      if k2 == "|" then impouts = paths() k2 = L.token() end
      if #outs == 0 and #impouts == 0 then L.fail("expected path") end
      expect(":", k2)
      local k3, rule = L.token()
      if k3 ~= "ident" and not KEYWORDS[k3] then L.fail("expected build command name") end
      local at2 = L.last
      local ins, imps, orders, valids = paths(), {}, {}, {}
      local k4 = L.token()
      if k4 == "|" then imps = paths() k4 = L.token() end
      if k4 == "||" then orders = paths() k4 = L.token() end
      if k4 == "|@" then valids = paths() k4 = L.token() end
      expect("newline", k4)
      local b = binds()
      out[#out + 1] = {"b", at2, outs, impouts, rule, ins, imps, orders, valids, b, L.last}
    elseif k == "default" then
      local t, ats = {}, {}
      while true do local ev = L.evalstring(true) if #ev == 0 then break end t[#t + 1] = ev ats[#ats + 1] = L.last end
      if #t == 0 then L.fail("expected target name") end
      expect("newline")
      out[#out + 1] = {"d", at, t, ats}
    elseif k == "include" or k == "subninja" then
      local p = L.evalstring(true)
      if #p == 0 then L.fail("expected path") end
      local at2 = L.last
      expect("newline")
      out[#out + 1] = {k == "include" and "i" or "s", at2, p}
    else L.fail("unexpected " .. (k == "error" and "'" .. tostring(w) .. "'" or NAMES[k] or k)) end end
  return out end

-- a value as Lua text
local function lit(s) return (string.format("%q", s):gsub("\\\n", "\\n"):gsub("\r", "\\r")) end
local function ser(x)
  if type(x) == "string" then return lit(x) end
  if type(x) == "number" then return tostring(x) end
  local o = {}
  for i = 1, #x do o[i] = ser(x[i]) end
  local keys = {}
  for k in pairs(x) do if type(k) == "string" then keys[#keys + 1] = k end end
  table.sort(keys)
  for _, k in ipairs(keys) do o[#o + 1] = "[" .. lit(k) .. "]=" .. ser(x[k]) end
  return "{" .. table.concat(o, ",") .. "}" end

function fe.units(src)
  local done
  return function()
    if done then return nil end
    done = true
    local ok, st = pcall(fe.parse, src, nil)
    if not ok then
      if type(st) == "table" and st.k == "ninja" then return "__n.fail(" .. ser(st) .. ")" end
      error(st, 0) end
    -- one statement per line of Lua (a long file is not one huge constructor)
    local o = {"local s={}"}
    for i, x in ipairs(st) do o[#o + 1] = "s[" .. i .. "]=" .. ser(x) end
    o[#o + 1] = "__n.main(s)"
    return table.concat(o, "\n") end end
return fe

-- SPDX-License-Identifier: MIT
-- nu/sigs.lua: the signatures of nu's own commands, for signature-driven parsing and the type pass. MIT
-- The data is nu/sigdata.lua, generated from real nu by t/nu/gen_sigs.py (78 KB, about 11 KB in a release build's
-- compressed library). It is required on the first question, not when this module loads; get() expands one entry
-- on first use and keeps it.
--
-- sigdata layout, per command name (multi-word names are one key, words joined by one space):
--   c = category, k = "b" built-in | "k" keyword (parser handles it) | "c" defined in nu's own std (banner, pwd),
--   x = true when usable in a const context, d = {since, removal or false, help} when deprecated,
--   df = deprecated flags {{flag, since, removal or false, help}},
--   p = positionals {name, shape[, 1 = optional]}, r = rest {name, shape}, f = flags {long, short or "", shape or
--   false for a switch[, 1 = required]}, io = {input type, output type} pairs.
-- Shapes are nu's syntax-shape strings ("int", "list<string>", "oneof<string, closure()>", "\"=\" expression");
-- S.shape parses one. --help/-h is not listed: every command takes it.
local S = {}

local D
local function data()
  if not D then D = require "sigdata" end
  return D
end

local KIND = {b="builtin", k="keyword", c="custom"}
local cache, first = {}, nil

-- the expanded signature of a command, or nil when nu has no such command:
-- {name, category, kind, const, deprecated ({since, removal, help} or false), depflags ({flag = {since, removal,
--  help}} or nil), positional = {{name, shape, optional}}, rest = {name, shape} or nil,
--  flags = {long = {long, short, shape (nil: switch), required}}, short = {char = flag}, io = {{input, output}}}
function S.get(name)
  local c = cache[name]
  if c ~= nil then return c or nil end
  local r = data().cmds[name]
  if not r then cache[name] = false return nil end
  c = {name=name, category=r.c, kind=KIND[r.k], const=r.x or false, deprecated=false, positional={}, flags={}, short={}, io={}}
  if r.d then c.deprecated = {since=r.d[1], removal=r.d[2] or nil, help=r.d[3] ~= "" and r.d[3] or nil} end
  if r.df then
    c.depflags = {}
    for _, d in ipairs(r.df) do c.depflags[d[1]] = {since=d[2], removal=d[3] or nil, help=d[4] ~= "" and d[4] or nil} end
  end
  for i, p in ipairs(r.p or {}) do c.positional[i] = {name=p[1], shape=p[2], optional=p[3] == 1} end
  if r.r then c.rest = {name=r.r[1], shape=r.r[2]} end
  for _, f in ipairs(r.f or {}) do
    local fl = {long=f[1], short=f[2] ~= "" and f[2] or nil, shape=f[3] or nil, required=f[4] == 1}
    c.flags[fl.long] = fl
    if fl.short then c.short[fl.short] = fl end
  end
  for i, t in ipairs(r.io) do c.io[i] = {input=t[1], output=t[2]} end
  cache[name] = c
  return c
end

-- the deprecation warnings nu gives for a call of a built-in: {title, label, help, flag (the flag argument, for its
-- span) or nil}; args are the parser's arguments of the call
function S.deprecations(sig, args)
  local o = {}
  local function label(what, d) return what.." was deprecated in "..d.since.." and will be removed in "..(d.removal or "a future release").."." end
  if sig.deprecated then o[1] = {title="Command deprecated.", label=label(sig.name, sig.deprecated), help=sig.deprecated.help} end
  if sig.depflags then
    for _, a in ipairs(args or {}) do
      local d = a.k == "flag" and sig.depflags[a.name]
      if d then o[#o + 1] = {title="Flag deprecated.", label=label(sig.name.." --"..a.name, d), help=d.help, flag=a} end
    end
  end
  return o
end

-- whether nu has a command of this exact name
function S.known(name) return data().cmds[name] ~= nil end

-- whether a word starts some command of nu (a single-word command counts)
function S.firstword(w)
  if not first then
    first = {}
    for k in pairs(data().cmds) do first[k:match("^[^ ]+")] = true end
  end
  return first[w] == true
end

-- the longest command name made of words[i], words[i+1], ...: name and the number of words, or nil.
-- A prefix that is no command is skipped over ("str" is one, "str foo" is not, "str replace" is), as nu does.
function S.longest(words, i)
  i = i or 1
  local cmds, best, bn, name = data().cmds, nil, 0, nil
  for j = i, #words do
    name = name and name.." "..words[j] or words[j]
    if cmds[name] then best, bn = name, j - i + 1 end
  end
  return best, best and bn or 0
end

-- POSIX tools that are nu commands too: while a nu version of one is missing, it runs as the external of that name.
-- Empty: mkdir, rm, cp, mv, touch, mktemp, uname and whoami are the runtime's own (rt/vtools.lua)
S.FALLBACK = {}

-- known-but-unimplemented: name is not implemented (impl[name] is nil: the runtime's specs, or any set) but nu has
-- a command of that name or first word, and it is not a FALLBACK. Such a call is refused loudly, never run as an
-- external of the same name (the role known.lua had for the old parser).
function S.unimplemented(name, impl)
  if impl and impl[name] ~= nil then return false end
  local fw = name:match("^[^ ]+")
  if S.FALLBACK[fw] then return false end
  return S.known(name) or S.firstword(fw)
end

function S.version() return data().version end

-- all names, sorted
function S.names()
  local o = {}
  for k in pairs(data().cmds) do o[#o + 1] = k end
  table.sort(o)
  return o
end

-- a shape string as a tree: {k = "int" | "string" | ...} for a plain shape, {k="list", of=shape},
-- {k="table", cols={{name, shape}}} and {k="record", cols=...} when given, {k="oneof", alts={shape...}},
-- {k="closure", args={shape...}} (args nil for a bare "closure"), {k="kw", kw="=", of=shape} for a keyword shape.
-- Shapes nu prints that this does not know raise an error: the data and this parser must agree.
local shapecache = {}
function S.shape(str)
  local hit = shapecache[str]
  if hit then return hit end
  local i = 1
  local function ws() i = str:find("[^ ]", i) or #str + 1 end
  local function expect(c)
    ws()
    if str:sub(i, i) ~= c then error("nu/sigs: bad shape '"..str.."' at "..i, 0) end
    i = i + 1
  end
  local one
  local function list(close)
    local o = {}
    ws()
    if str:sub(i, i) == close then i = i + 1 return o end
    while true do
      o[#o + 1] = one()
      ws()
      local c = str:sub(i, i)
      i = i + 1
      if c == close then return o end
      if c ~= "," then error("nu/sigs: bad shape '"..str.."' at "..(i - 1), 0) end
    end
  end
  function one()
    ws()
    if str:sub(i, i) == '"' then
      local e = str:find('"', i + 1, true)
      local kw = str:sub(i + 1, e - 1)
      i = e + 1
      return {k="kw", kw=kw, of=one()}
    end
    local w = str:match("^[%a][%w%-]*", i)
    if not w then error("nu/sigs: bad shape '"..str.."' at "..i, 0) end
    i = i + #w
    local c = str:sub(i, i)
    if c == "<" then
      i = i + 1
      if w == "list" then local t = {k="list", of=one()} expect(">") return t end
      if w == "oneof" then return {k="oneof", alts=list(">")} end
      if w == "record" or w == "table" then
        local cols = {}
        ws()
        if str:sub(i, i) == ">" then i = i + 1 return {k=w, cols=cols} end
        while true do
          ws()
          local nm = str:match("^[^:,>]+", i)
          i = i + #nm
          ws()
          local sh
          if str:sub(i, i) == ":" then i = i + 1 sh = one() else sh = {k="any"} end
          cols[#cols + 1] = {nm:match("^(.-)%s*$"), sh}
          ws()
          local d = str:sub(i, i)
          i = i + 1
          if d == ">" then return {k=w, cols=cols} end
        end
      end
      error("nu/sigs: bad shape '"..str.."': '"..w.."<'", 0)
    elseif c == "(" and w == "closure" then
      i = i + 1
      return {k="closure", args=list(")")}
    end
    return {k=w}
  end
  local t = one()
  ws()
  if i <= #str then error("nu/sigs: bad shape '"..str.."': trailing text at "..i, 0) end
  shapecache[str] = t
  return t
end

return S

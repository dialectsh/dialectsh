-- SPDX-License-Identifier: MIT
-- fe_nu.lua: nushell frontend. Pure: source -> AST (nu/parser, nu 0.117's parser) -> Lua text (nu/gen). MIT
local P, G, E, L, C = require "parser", require "gen", require "errors", require "lex", require "check"
local fe = {values=true, program=true, hints="nu"}
local function syntax(f, ...) -- parse errors are the ABI's syntax errors
  local ok, r = pcall(f, ...)
  if ok then return r end
  if type(r) == "table" and (r.k == "nuparse" or r.k == "err") then error({k="syntax", m=r.m or r.msg, line=r.line, shell=r.k == "err", code=r.code}, 0) end
  -- a tagged error of nu/errors (parse, type or compile pass; a runtime code here is still raised before running)
  if E.is(r) then error({k="syntax", m=r.m, code=r.code, span=r.span, help=r.help, label=r.label, line=r.line}, 0) end
  error(r, 0)
end
-- the AST of a source, or its first error raised as a syntax error: the parser's, else the type pass's (before a
-- construct the frontend refuses as unsupported: nu reports the type error); nothing runs when there is one
local function parse(src, o)
  local ast = P.parse(src, E.file((o.name and o.name ~= "stdin") and o.name or "source", src), {specs=o.commands, files=o.files, name=o.name})
  local e = ast.errors[1]
  if not e then e = C.check(ast)[1] or ast.unsupported[1] end
  if e then syntax(error, e) end
  return ast
end
function fe.units(src, o)
  local done
  return function()
    if done then return nil end
    done = true
    return syntax(G.compile, parse(src, o), o.commands, o.const)
  end
end
-- nu-check: parse a source as nu does (the parser and the type pass) without running it. Returns nil when it
-- parses, else the first error and its rendered text. A construct this frontend refuses comes back as the third
-- value (the caller fails loudly: it cannot tell whether nu would accept the source)
function fe.check(src, name, o)
  local ast = P.parse(src, E.file(name, src), {specs=o.commands, name=name})
  local e = ast.errors[1] or C.check(ast)[1]
  if e then return e, E.render(e) end
  if ast.unsupported[1] then return nil, nil, ast.unsupported[1] end
end
function fe.message(e)
  if e.quiet then return "" end
  -- an error with a code (nu's, or a script's own `error make {code: ...}`): nu's plain layout
  if type(e.code) == "string" and e.code:find("::", 1, true) then return E.render({code=e.code, m=e.m or e.msg or e.code, span=e.span, help=e.help, label=e.label}) end
  if e.k == "syntax" and not e.shell then return "Error: nu::parser::error\n\n  x "..tostring(e.m)..(e.line and ("\n  at line "..e.line) or "").."\n" end
  return "Error: nu::shell::error\n\n  x "..tostring(e.m or e.msg or "error").."\n"
end
-- the commands a script could run, without executing it, in source order
function fe.analyze(src, o)
  local ast = parse(src, o)
  local cmds, vars = {}, {}
  -- f: the file a node is in (a sourced file's or module file's nodes carry theirs: AST.md section 5)
  local function walk(n, f)
    if type(n.file) == "number" then f = n.file end
    if n.t == "cmd" then cmds[#cmds + 1] = {name=n.name, ext=n.ext or false, line=n.s and f == ast.file and (L.line(f, n.s)) or nil} end
    if n.t == "var" and n.name then vars[n.name] = true end
    for _, v in ipairs(n) do if type(v) == "table" then walk(v, f) end end
    local keys = {}
    for k, v in pairs(n) do if type(k) == "string" and type(v) == "table" and k ~= "sig" and k ~= "path" then keys[#keys + 1] = k end end
    table.sort(keys)
    for _, k in ipairs(keys) do walk(n[k], f) end
  end
  walk(ast.body, ast.file)
  return {commands=cmds, vars=vars}
end
return fe

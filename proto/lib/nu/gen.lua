-- SPDX-License-Identifier: MIT
-- nu/gen.lua: AST of parser.lua (lib/nu/AST.md) -> Lua text. Expressions become Lua expressions, nu closures become
-- Lua closures inside one strand, `$in` is the first parameter of every block function. Variables are named by their
-- id (v<vid>), user commands are called through their decl id (D[did]); scopes, captures and signature checks are
-- the parser's. Output follows the sh frontend's shape: return function(S) ... end, and talks to the runtime only
-- through R.* and the N helper table. MIT
local E = require "errors"
local G = {}

local concat = table.concat
local function q(s)
  return (string.format("%q", s):gsub("\\\n", "\\n"):gsub("\r", "\\r"):gsub("%z", "\\0"))
end

local ENVCMDS = {cd=1, ["load-env"]=1, ["hide-env"]=1}
local ISCTRL = {["if"]=1, match=1, ["for"]=1, ["while"]=1, loop=1, try=1, let=1, assign=1, def=1, ["break"]=1, ["continue"]=1,
  ["return"]=1, alias=1, extern=1, srcenv=1, envblk=1, hide=1, unlet=1}

-- a statement's dropped value: an external's bytes still reach stdout (nu prints them); values and the bytes of
-- internal commands (open --raw, save's input, str join) are discarded
local DROPDEF = "local SPN\n".."local function DROP(S,x) if type(x)=='table' and x.t=='bytes' and x.p then return N.emit(S,x) end return N.drain(x) end\n"
  -- `{...$r}`: the spread record's fields in place (recmk refuses a key given twice)
  .."local function RSP(x) x=N.val(x) if type(x)~='table' or x.t~='rec' then N.fail('nu::shell::cannot_spread_as_record','Not a record',"
  .."'cannot spread value','Only records can be spread inside records. Try converting the value to a record before spreading.') end return {sp=x} end\n"
  .."local function RSPX(ps) local o={} for _,p in ipairs(ps) do if p.sp then for _,k in ipairs(p.sp.k) do o[#o+1]={k,p.sp.v[k]} end else o[#o+1]=p end end return o end\n"

-- static analysis helpers --------------------------------------------------------------------------
local function walk(node, f, intoclosure)
  if type(node) ~= "table" then return end
  if f(node) == false then return end
  if node.t == "closure" and not intoclosure then return end
  for k, v in pairs(node) do
    if type(v) == "table" and k ~= "path" and k ~= "sig" and k ~= "target" then walk(v, f, intoclosure) end
  end
end
local function isin(n) return n.t == "var" and n.builtin == "in" end
-- a node's span end: e, or e_ where e holds a child (AST.md section 2)
local function nend(n)
  if type(n.e) == "number" then return n.e end
  if type(n.e_) == "number" then return n.e_ end
  if type(n.e) == "table" then return nend(n.e) end
end
local function usesin(node)
  local found = false
  walk(node, function(n)
    if isin(n) then found = true end
    if n.t == "closure" then return false end
  end)
  return found
end
-- does a block read its own input? `$in` in a later pipeline element is that element's input, and
-- closures have their own, so only first elements count
local function inref(node)
  local found = false
  local function w(n)
    if found or type(n) ~= "table" or n.t == "closure" then return end
    if isin(n) then found = true return end
    if n.elems then w(n.elems[1]) return end
    for k, v in pairs(n) do if type(v) == "table" and k ~= "path" and k ~= "sig" and k ~= "target" then w(v) end end
  end
  w(node)
  return found
end

-- codegen ---------------------------------------------------------------------------------------
function G.compile(ast, specs, RT)
  local decls, vars, fid = ast.decls, ast.vars, ast.file
  local K, nk = {}, 0
  local function konst(code) nk = nk + 1 K[nk] = "K["..nk.."]="..code return "K["..nk.."]" end
  local function cerr(m, node) error({k="nuparse", m=m}, 0) end
  local function unsup(m, node)
    error(E.err("nu::parser::error", "unsupported: "..m, node and node.s and E.span(fid, node.s, type(node.e) == "number" and node.e or node.s)), 0)
  end
  local function touches_env(node)
    local found = false
    walk(node, function(n)
      if n.t == "assign" and n.target.builtin == "env" then found = true end
      if n.t == "cmd" and (ENVCMDS[n.name] or (n.decl and decls[n.decl].env)) then found = true end
    end, true)
    return found
  end
  -- locals: vacc[vid] is the Lua expression that reads the variable. fun counts the Lua locals live in the current
  -- Lua function; past LOCALS a scope spills its variables into one table (Lua allows 200 locals per function)
  local LOCALS = 100
  local vacc = {}
  local cx = {fd=0, loops={}, retfd=0, lbl=0, fun={nloc=0}}
  cx.scopes = {{n=0, spn=0, fun=cx.fun}}
  local ex, pipeexpr, stmts, stmt, block_iife, closure_expr, body_fn
  local function newlbl() cx.lbl = cx.lbl + 1 return cx.lbl end

  local function push() cx.scopes[#cx.scopes + 1] = {n=0, spn=0, fun=cx.fun} end
  local function pop()
    local s = cx.scopes[#cx.scopes]
    s.fun.nloc = s.fun.nloc - s.n
    cx.scopes[#cx.scopes] = nil
  end
  local function enterfun() local f = cx.fun cx.fun = {nloc=0} return f end
  local function leavefun(f) cx.fun = f end
  -- declare variable vid in the innermost scope; returns its access expression and the text that starts its
  -- definition (append "=value"). forcelocal is for function parameters
  local function declare(vid, forcelocal)
    local s = cx.scopes[#cx.scopes]
    local acc, decl
    if forcelocal or cx.fun.nloc < LOCALS then
      s.n = s.n + 1 cx.fun.nloc = cx.fun.nloc + 1
      acc = "v"..vid decl = "local "..acc
    else
      local hdr = ""
      if not s.sp then
        s.sp = "SP"..newlbl() s.n = s.n + 1 cx.fun.nloc = cx.fun.nloc + 1
        hdr = "local "..s.sp.."={} "
      end
      s.spn = s.spn + 1
      acc = s.sp.."["..s.spn.."]" decl = hdr..acc
    end
    vacc[vid] = acc
    return acc, decl
  end
  local function bind(vid, code) local _, d = declare(vid) return d.."="..code end

  local function pathelems(path)
    local o = {}
    for i, e in ipairs(path) do
      o[i] = "{k="..(type(e.k) == "string" and q(e.k) or tostring(e.k))..(e.opt and ",opt=true" or "").."}"
    end
    return o
  end
  local function pathlit(path)
    for _, e in ipairs(path) do if e.insensitive then unsup("case-insensitive cell path member (!)") end end
    local extra = path.rootopt and ",rootopt=true" or ""
    return konst("{"..concat(pathelems(path), ",")..extra.."}")
  end

  local function numlit(v)
    if math.type(v) == "integer" then if v == math.mininteger then return "math.mininteger" end return tostring(v) end
    if v ~= v then return "(0/0)" elseif v == math.huge then return "math.huge" elseif v == -math.huge then return "(-math.huge)" end
    local s = string.format("%.17g", v)
    if not s:find("[%.eEn]") then s = s.."e0" end
    return s
  end

  local function varref(node)
    local base
    local b = node.builtin
    if b == "in" then base = "N.input(S,IN)"
    elseif b == "env" then
      local p = node.path
      if p and #p >= 1 then
        if type(p[1].k) ~= "string" then cerr("$env needs a variable name", node) end
        local rest = {table.unpack(p, 2)}
        local code = "N.envget(S,"..q(p[1].k)..(p[1].opt and ",true" or "")..")"
        if #rest == 0 then return code end
        return "N.getp("..code..","..pathlit(rest)..")"
      end
      return "N.envrec(S)"
    elseif b == "nu" then base = "N.nuvar(S)"
    else
      -- after `unlet $x`: nu's runtime error
      if vars[node.var] and vars[node.var].kind == "unset" then return "N.fail('nu::shell::variable_not_found','Variable not found','variable not found')" end
      base = vacc[node.var]
      if not base then unsup("variable $"..tostring(node.name).." used before its definition is generated", node) end
    end
    if node.path then return "N.getp("..base..","..pathlit(node.path)..")" end
    return base
  end

  local function single_expr(body)
    -- a body of one pipeline with one expression element: usable as a plain Lua expression
    if #body == 1 and #body[1].elems == 1 and body[1].elems[1].t == "expr" and body[1].elems[1].e.t ~= "run" then return body[1].elems[1].e end
  end

  local function single_stmt(body)
    if #body == 1 and #body[1].elems == 1 and ISCTRL[body[1].elems[1].t] then return body[1].elems[1] end
  end

  local function interp(node)
    local o = {}
    for _, p in ipairs(node.parts) do
      if type(p) == "string" then o[#o + 1] = q(p)
      else
        local se = single_expr(p)
        if se then o[#o + 1] = "N.to_str("..ex(se)..")"
        else o[#o + 1] = "N.to_str(N.val("..block_iife(p).."))" end
      end
    end
    if #o == 0 then return '""' end
    return "("..concat(o, "..")..")"
  end

  local function listcode(items)
    local o, sp = {}, false
    for i, it in ipairs(items) do
      if it.t == "spread" then sp = true o[i] = "N.SPREAD("..ex(it.e)..")" else o[i] = ex(it) end
    end
    return (sp and "N.listsp({" or "N.list({")..concat(o, ",").."})"
  end

  function ex(node)
    local t = node.t
    if t == "lit" then
      if type(node.v) == "boolean" then return tostring(node.v) end
      return numlit(node.v)
    elseif t == "null" then return "NULL"
    elseif t == "binlit" then return "N.bin("..q(node.v)..")"
    elseif t == "datelit" then return "N.parsedate("..q(node.v)..",S)"
    elseif t == "str" then return q(node.v)
    elseif t == "dur" then return "N.dur("..numlit(node.ns)..")"
    elseif t == "fs" then return "N.fs("..numlit(node.b)..")"
    elseif t == "var" then return varref(node)
    elseif t == "interp" then return interp(node)
    elseif t == "list" then return listcode(node.items)
    elseif t == "rec" then
      local o, sp = {}, false
      for i, p in ipairs(node.pairs) do
        if p.t == "spread" then o[i] = "RSP("..ex(p.e)..")" sp = true else
        o[i] = "{"..(p[1].t == "str" and q(p[1].v) or "N.to_str("..ex(p[1])..")")..","..ex(p[2]).."}" end
      end
      if sp then return "N.recmk(RSPX({"..concat(o, ",").."}))" end
      return "N.recmk({"..concat(o, ",").."})"
    elseif t == "table" then
      local cols, computed = {}, false
      for i, c in ipairs(node.cols) do
        if type(c) == "string" then cols[i] = q(c) else cols[i] = ex(c) computed = true end
      end
      local cl = "{"..concat(cols, ",").."}"
      if computed then cl = "N.colnames("..cl..")" end
      local rows = {} for i, r in ipairs(node.rows) do rows[i] = listcode(r.items) end
      return "N.tablemk("..cl..",{"..concat(rows, ",").."})"
    elseif t == "range" then
      local f, st, to = node.from, node.step, node.to
      local args = (f and ex(f) or "nil")..","..(st and ex(st) or "nil")..","..(to and ex(to) or "nil")..","..tostring(node.excl or false)
      return "N.range("..args..")"
    elseif t == "bin" then
      local op = node.op
      if op == "and" then return "(N.andf("..ex(node.l)..") and N.andf("..ex(node.r).."))"
      elseif op == "or" then return "(N.orf("..ex(node.l)..") or N.orf("..ex(node.r).."))" end
      return "OP["..q(op).."]("..ex(node.l)..","..ex(node.r)..")"
    elseif t == "unop" then
      if node.op == "neg" then return "N.neg("..ex(node.e)..")" end
      return "N.not_("..ex(node.e)..")"
    elseif t == "closure" then return closure_expr(node)
    elseif t == "sub" then
      local se = single_expr(node.body)
      if se then return ex(se) end
      return "N.val("..block_iife(node.body)..")"
    elseif t == "access" then return "N.getp("..ex(node.base)..","..pathlit(node.path)..")"
    elseif t == "cp" then return konst("{t=\"cpv\",path={"..concat(pathelems(node.path), ",").."}}")
    elseif t == "rowcond" then
      local f = enterfun()
      push()
      local _, d = declare(node.var, true)
      local body = ex(node.e)
      pop()
      leavefun(f)
      return "N.closure(function(IN) "..d.."=IN return "..body.." end)"
    elseif t == "spread" then unsup("a spread here", node)
    elseif t == "matchblock" or t == "signature" or t == "vardecl" or t == "kw" then unsup("a "..t.." as a value", node)
    end
    cerr("internal: cannot generate expression "..tostring(t), node)
  end

  -- function bodies ---------------------------------------------------------------------------------------
  local function finish(val, mode)
    if mode == "ret" then return "do return "..val.." end"
    elseif mode == "emit" then return "N.emit(S,"..val..")"
    -- the last value of a script file with a main: shown without its final newline, before main's output (nu's)
    elseif mode == "emitraw" then return "N.emit(S,"..val..",true)"
    elseif mode == "drop" then return "DROP(S,"..val..")"
    else return mode:match("^set:(.*)$").."="..val end
  end

  -- a def can be hoisted to the top of its block when it reads no variable declared in the block (consts are
  -- hoisted first)
  local function hoistable(d, blockvars)
    for _, vid in ipairs(d.captures or {}) do
      if blockvars[vid] and vars[vid].kind ~= "const" then return false end
    end
    return true
  end
  -- the module system's statements in a block: a `source`d file's statements and the definitions of a module (where it
  -- is defined, or where a file module is used) join the block; a `use` adds its `const` records and runs the
  -- module's export-env blocks. Each statement keeps its file (fid) for its span
  local MODDEF = {def=true, extern=true, alias=true, module=true, use=true}
  local flat
  -- the definitions of a block (what nu runs of a script with a main under -c or `run`)
  local function defsonly(list)
    local o = {}
    for _, p in ipairs(list) do
      local e = p.elems[1]
      if #p.elems == 1 and (MODDEF[e.t] or (e.t == "let" and e.kind == "const")) then o[#o + 1] = p end
    end
    return o
  end
  local function nullpipe() return {t="pipe", elems={{t="expr", e={t="null"}}}} end
  local function modflat(m, out, f)
    f = m.file or f
    for _, p in ipairs(m.body) do
      local el = p.elems[1]
      if #p.elems == 1 and (MODDEF[el.t] or (el.t == "let" and el.kind == "const")) then flat({p}, out, f) end
    end
  end
  function flat(list, out, f)
    for _, p in ipairs(list) do
      local el = #p.elems == 1 and p.elems[1]
      local t = el and el.t
      if t == "source" then
        local n0 = #out
        flat(el.body, out, el.file or f)
        if #out == n0 then out[#out + 1] = nullpipe() end
      elseif t == "module" then
        modflat(el, out, f)
        out[#out + 1] = nullpipe()
      elseif t == "use" then
        if el.mod then modflat(el.mod, out, f) end
        if el.ovkey then out[#out + 1] = {t="pipe", elems={{t="hide", ov="mark", key=el.ovkey, s=el.s, e=el.e}}, fid=f} end
        for _, l in ipairs(el.lets) do out[#out + 1] = {t="pipe", elems={l}, fid=f} end
        if not el.inmod then for _, b in ipairs(el.envs) do out[#out + 1] = {t="pipe", elems={b}, fid=b.file} end end
        out[#out + 1] = nullpipe()
      else
        if f and not p.fid then p.fid = f end
        out[#out + 1] = p
      end
    end
    return out
  end
  local function withfid(f, fn)
    local sv = cx.fid
    if f then cx.fid = f end
    local r = fn()
    cx.fid = sv
    return r
  end
  function stmts(list, mode)
    list = flat(list, {})
    -- an empty block passes its input through
    if #list == 0 then if mode == "drop" then return "" end return finish("N.input(S,IN)", mode) end
    local o = {}
    local declared = {}
    for _, p in ipairs(list) do local e = p.elems[1] if e and (e.t == "let" or e.t == "for") and e.var then declared[e.var] = true end end
    -- hoist const then def statements of this block
    local order, done = {}, {}
    for i, p in ipairs(list) do local e = p.elems[1] if #p.elems == 1 and e.t == "let" and e.kind == "const" then order[#order + 1] = i done[i] = true end end
    for i, p in ipairs(list) do
      local e = p.elems[1]
      if #p.elems == 1 and e.t == "def" and hoistable(e, declared) then
        order[#order + 1] = i done[i] = true
      end
    end
    for i = 1, #list do if not done[i] then order[#order + 1] = i end end
    for _, i in ipairs(order) do
      local m = (i == #list) and mode or "drop"
      o[#o + 1] = stmt(list[i], m)
    end
    return concat(o, "\n")
  end

  function body_fn(params, body, kind)
    -- builds `function(IN, ...) ... end` text for a closure body
    local fsave = enterfun()
    push()
    local savedloops, savedretfd = cx.loops, cx.retfd
    cx.loops = {} cx.fd = cx.fd + 1 cx.retfd = cx.fd
    local spf = cx.pipefail cx.pipefail = false
    local pre, names = {}, {}
    -- `$in` is collected once, so every use sees the same value
    if inref(body) then pre[1] = "IN=N.inval(IN)" end
    for _, p in ipairs(params or {}) do
      if p.flag then unsup("a flag parameter of a closure", p) end
      if p.rest then
        local _, d = declare(p.var, true) names[#names + 1] = "..."
        pre[#pre + 1] = d.."=N.list({...})"
      else
        local m = declare(p.var, true) names[#names + 1] = m
        if p.default then pre[#pre + 1] = "if "..m.."==nil then "..m.."="..ex(p.default).." end"
        else pre[#pre + 1] = "if "..m.."==nil then "..m.."=NULL end" end
        if p.ty then pre[#pre + 1] = "if "..m.."~=NULL then "..m.."=N.argconv("..q(p.ty)..","..m..","..q(p.name)..") end" end
      end
    end
    -- a catch block keeps its environment changes, like the try block
    local touches = kind ~= "catch" and kind ~= "keepenv" and touches_env(body)
    local savedTag = cx.retTag cx.retTag = nil
    local code = stmts(body, "ret")
    local ret = cx.retTag
    cx.retTag = savedTag
    if touches then code = "local _sc <close> = N.scope(S)\n"..code end
    local fn = "function(IN"..(#names > 0 and ","..concat(names, ",") or "")..")\n"..concat(pre, "\n").."\n"
    if ret then fn = fn.."local ok,r=pcall(function()\n"..code.."\nend) if ok then return r end return N.retctl(r)\n"
    else fn = fn..code.."\n" end
    fn = fn.."end"
    cx.fd = cx.fd - 1 cx.loops = savedloops cx.retfd = savedretfd cx.pipefail = spf
    pop()
    leavefun(fsave)
    return fn
  end

  function closure_expr(node, kind)
    -- the names of the required parameters, for `do` (other callers give every parameter a value)
    local req = {}
    for _, p in ipairs(node.params or {}) do if not p.opt and not p.rest and not p.flag and p.default == nil then req[#req + 1] = q(p.name) end end
    -- A single unredirected external can use the process pipes chosen by do.
    local body, saved = node.body, cx.direct
    local cmd = #body == 1 and #body[1].elems == 1 and body[1].elems[1]
    local direct = cmd and cmd.ext and not cmd.redirs
    cx.direct = direct and cmd
    local fn = body_fn(node.params, body, kind or (node.keepenv and "keepenv") or "closure")
    cx.direct = saved
    if direct then fn = "function(OUT) return "..fn.." end" end
    local required = #req > 0 and "{"..concat(req, ",").."}" or "nil"
    return "N.closure("..fn..","..(node.params and #node.params or 0)..","..required..(direct and ",true" or "")..")"
  end

  function block_iife(body)
    -- statements as an expression returning pipeline data
    cx.fd = cx.fd + 1
    local fsave = enterfun()
    push()
    local spf = cx.pipefail cx.pipefail = false
    local code = stmts(body, "ret")
    cx.pipefail = spf
    pop()
    leavefun(fsave)
    cx.fd = cx.fd - 1
    return "(function() "..code.." end)()"
  end

  -- a par-each closure as an upvalue-free strand body: its captures become explicit (the ABI's rule 1)
  local function strand_closure(node)
    local caps = node.captures or {}
    local saved = {}
    for _, vid in ipairs(caps) do saved[vid] = vacc[vid] vacc[vid] = "v"..vid end
    local sv = {cx.scopes, cx.fd, cx.loops, cx.retfd, cx.usesD, cx.fun}
    local oldK, oldn = K, nk
    K, nk = {}, 0
    cx.scopes, cx.fd, cx.loops, cx.retfd, cx.usesD, cx.fun = {{n=0, spn=0, fun={nloc=0}}}, 0, {}, 0, false, {nloc=0}
    cx.scopes[1].fun = cx.fun
    local ok, fn = pcall(body_fn, node.params, node.body, "closure")
    local usedD = cx.usesD
    local lines = {} for i = 1, nk do lines[i] = K[i] end
    K, nk = oldK, oldn
    cx.scopes, cx.fd, cx.loops, cx.retfd, cx.usesD, cx.fun = sv[1], sv[2], sv[3], sv[4], sv[5], sv[6]
    for _, vid in ipairs(caps) do vacc[vid] = saved[vid] end
    if not ok or usedD then return nil end
    local pre = {}
    for _, vid in ipairs(caps) do pre[#pre + 1] = "local v"..vid.."=A.caps["..q("v"..vid).."]" end
    return "local N=R.values() local C,NULL,OP=N.C,N.NULL,N.OPS local K,D={},{}\n"..DROPDEF..concat(lines, "\n")..
      "\nlocal S,A=...\n"..concat(pre, "\n").."\nlocal f="..fn.."\nreturn N.par_worker(S,A.items,f)", caps
  end

  -- calls ------------------------------------------------------------------------------------------------
  -- the runtime's name of a flag nu knows: long name, then short letter, then `-` as `_`
  local function rtflag(spec, a)
    local fl = spec.flags or {}
    if fl[a.name] then return a.name, fl[a.name] end
    for k, f in pairs(fl) do if a.short and f.short == a.short then return k, f end end
    local u = a.name:gsub("%-", "_")
    if fl[u] then return u, fl[u] end
  end
  -- an argument as the runtime's spec wants it: the nu signature shaped it, the runtime names its own kinds
  local function coerce(e, want)
    if want == "string" and e.t == "cp" then
      local o = {} for i, m in ipairs(e.path) do o[i] = tostring(m.k)..(m.opt and "?" or "") end
      return q(concat(o, "."))
    end
    if want == "cellpath" and e.t == "str" and not e.quoted then
      local path = {}
      for part in (e.v.."."):gmatch("([^.]*)%.") do
        local opt = false
        if part:sub(-1) == "?" then opt = true part = part:sub(1, -2) end
        path[#path + 1] = {k=part:match("^%d+$") and math.tointeger(tonumber(part)) or part, opt=opt}
      end
      return ex({t="cp", path=path})
    end
    if want == "cellpath" and e.t == "lit" and math.type(e.v) == "integer" then return ex({t="cp", path={{k=e.v}}}) end
    -- a glob argument: a bare or backquoted word with pattern characters (where the shape is a glob) or a leading ~
    -- is a pattern (N.GLOB); a quoted one or a value is the name as it is
    if want == "glob" and e.t == "str" and (e.glob or not e.quoted) then
      if (e.glob or e.glob == nil) and e.v:find("[%*%?%[]") or e.v:sub(1, 1) == "~" then return "N.GLOB("..q(e.v)..")" end
    end
    return ex(e)
  end
  -- redirections of an internal command or an expression, `e>|`/`o+e>|` after it, and the stderr that `complete`
  -- after it captures: N.rdcall runs the call with stderr pointed where it goes
  local function rdwrap(el, call, cmpl, files, job)
    local pipe = el.pipesrc
    if not (files and el.redirs) and not pipe and not cmpl then return call end
    local rd = {}
    if files then for _, r in ipairs(el.redirs or {}) do rd[#rd + 1] = "{"..q(r.m)..",N.to_str("..ex(r.target)..")}" end end
    return "N.rdcall(S,function("..(job and "job_" or "")..") return "..call.." end,{"..concat(rd, ",").."},"
      ..q(pipe or "")..","..tostring(cmpl and true or false)..(job and ","..job or "")..")"
  end
  -- what rt/vhelp.lua is told of a user command or alias (help, --help, scope): a table constructor
  local function declinfo(did)
    local d = decls[did]
    if d.kind == "alias" then
      local tg = d.target
      local t = "nil"
      if tg and tg.decl then t = declinfo(tg.decl) elseif tg and not tg.ext then t = q(tg.rtname or tg.name) end
      return "{kind='alias',id="..did..",name="..q(d.name)..",exp="..q(d.expansion or "")..",target="..t.."}"
    end
    local node, doc = d.node, d.doc or {}
    local ps, io, exs, terms = {}, {}, {}, {}
    for _, pp in ipairs(node and node.params or {}) do
      local k = pp.flag and (pp.switch and "switch" or "named") or (pp.rest and "rest" or "positional")
      ps[#ps + 1] = "{n="..q(pp.flag and (pp.long or "") or pp.name)..",k="..q(k)..",ty="..q(pp.ty or "any")
        ..((pp.opt or pp.default) and ",opt=true" or "")..(pp.short and ",short="..q(pp.short) or "")
        ..(pp.desc and ",d="..q(pp.desc) or "")..(pp.default and ",def="..ex(pp.default) or "").."}"
    end
    for _, t in ipairs(node and node.io or {}) do io[#io + 1] = "{"..q(t[1])..","..q(t[2]).."}" end
    for _, x in ipairs(doc.ex or {}) do
      exs[#exs + 1] = "{d="..q(x.d)..",x="..q(x.code or "")..(x.result and ",r="..ex(x.result) or "").."}"
    end
    for _, t in ipairs(doc.terms or {}) do terms[#terms + 1] = q(t) end
    return "{kind="..q(d.kind == "extern" and "extern" or "custom")..",id="..did..",name="..q(d.name)..",d="..q(doc.d or "")
      ..",x="..q(doc.x or "")..(doc.cat and ",cat="..q(doc.cat) or "")..",terms={"..concat(terms, ",").."},params={"
      ..concat(ps, ",").."},io={"..concat(io, ",").."},ex={"..concat(exs, ",").."}}"
  end
  local function argval(a)
    if a.k == "spread" then return "N.SPREAD("..ex(a.e)..")" end
    return ex(a.e)
  end
  local function cmdcall(el, inp, sink, nextname, isfirst)
    local name = el.name
    if isfirst and (el.help or el.ext) then inp = "N.input(S,IN)" end
    if el.help then
      -- `cmd --help`: the help text, the call does not run
      if el.ext then unsup("--help of '"..name.."'", el) end
      return "N.pipeval("..inp..",N.helpof(S,"..(el.decl and declinfo(el.decl) or q(el.rtname or name)).."))"
    end
    if el.decl and not el.ext then
      -- user-defined: arguments as the parser bound them
      cx.usesD = true
      local d = decls[el.decl]
      -- positionals at the index the parser bound them to (a gap, left by a spread, is null), then the rest
      -- arguments after the def's last positional: one plain list, as policy hooks and `def main` see it
      local fixed, rest, flags, sp, maxp = {}, {}, {}, false, 0
      local fsp = {}
      for _, a in ipairs(el.args) do
        if a.k == "fspread" then fsp[#fsp + 1] = ex(a.e)
        elseif a.k == "flag" then
          if a.val then flags[#flags + 1] = "["..q(a.name).."]="..ex(a.val) else flags[#flags + 1] = "["..q(a.name).."]=true" end
        elseif a.k == "spread" then sp = true rest[#rest + 1] = argval(a)
        elseif a.p == "rest" then rest[#rest + 1] = ex(a.e)
        else fixed[a.p] = ex(a.e) if a.p > maxp then maxp = a.p end end
      end
      if #rest > 0 then
        local npos = #(decls[el.decl].sig.positional or {})
        if npos > maxp then maxp = npos end
      end
      local pos = {}
      for i = 1, maxp do pos[i] = fixed[i] or "NULL" end
      for _, r in ipairs(rest) do pos[#pos + 1] = r end
      local fl = "{"..concat(flags, ",").."}"
      if #fsp > 0 then
        local fs = {}
        for long, f in pairs(d.sig.flags or {}) do
          if long ~= "help" then fs[#fs + 1] = "["..q(long).."]={rt="..q(f.key or long)..(f.shape == nil and ",switch=true" or "").."}" end
        end
        table.sort(fs)
        fl = "N.fspread("..fl..","..konst("{"..concat(fs, ",").."}")..",{"..concat(fsp, ",").."})"
      end
      return rdwrap(el, "N.calluser(S,D["..el.decl.."],"..inp..","..(sp and "N.spread({" or "{")..concat(pos,
          ",").."}"..(sp and ")" or "")..","..fl..")", nextname == "complete", true)
    end
    if el.ext then
      local av, defer = {}, {}
      av[1] = el.nameexpr and ("N.argstr("..ex(el.nameexpr)..")") or q(name)
      for _, a in ipairs(el.args) do
        if a.k == "flag" then av[#av + 1] = q(a.raw)
        elseif a.k == "spread" then av[#av + 1] = "N.SPREAD("..ex(a.e)..")"
        else
          local e = a.e
          if e.t == "str" then
            if e.glob and not e.quoted then av[#av + 1] = "N.GLOB("..q(e.v)..")" else av[#av + 1] = q(e.v) end
          elseif (e.t == "lit" or e.t == "dur" or e.t == "fs") and e.raw then av[#av + 1] = q(e.raw)
          elseif el.nameexpr then av[#av + 1] = "N.argstr("..ex(e)..")"
          else
            -- evaluated now, converted to a string after the command is found (nu's order)
            defer[#defer + 1] = ex(e)
            av[#av + 1] = "N.argstr(A_["..#defer.."])"
          end
        end
      end
      local o = {}
      local istty = (sink == "tty")
      local hasout, haserr = false, false
      if el.redirs then for _, r in ipairs(el.redirs) do if r.m:find("^o") then hasout = true end if r.m:find("e") then haserr = true end end end
      -- `e>|`: the process pump reads stderr and leaves redirected stdout in place.
      local epipe = el.pipesrc == "e"
      -- (stdout to a file before `complete`: still a stage, so complete has the status; its record has no stdout)
      local cmplout = hasout and nextname == "complete" and not epipe
      o[#o + 1] = "tty="..tostring(istty or (hasout and not epipe and not cmplout))
      if cmplout then o[#o + 1] = "noout=true" end
      o[#o + 1] = "chk="..tostring(nextname == nil or cx.pipefail == true)
      if epipe then o[#o + 1] = "pipeerr=true" end
      if el == cx.direct then o[#o + 1] = "err=OUT=='cap',rd=OUT=='oe' and {{2,'>&','1'}} or nil"
      elseif nextname == "complete" and not haserr and not (epipe and hasout) then o[#o + 1] = "err=true" end
      if el.redirs then
        local rd = {}
        for _, r in ipairs(el.redirs) do
          local m = r.m
          local tgt = "N.to_str("..ex(r.target)..")"
          local app = m:find("a$") and true
          local mm = m:gsub("a$", "")
          local op = app and ">>" or ">"
          if mm == "o" then rd[#rd + 1] = "{1,"..q(op)..","..tgt.."}"
          elseif mm == "e" then rd[#rd + 1] = "{2,"..q(op)..","..tgt.."}"
          elseif mm == "oe" then rd[#rd + 1] = "{1,"..q(op)..","..tgt.."},{2,'>&','1'}" end
        end
        if el.pipesrc == "oe" then rd[#rd + 1] = "{2,'>&','1'}" end
        o[#o + 1] = "rd={"..concat(rd, ",").."}"
      elseif el.pipesrc == "oe" then o[#o + 1] = "rd={{2,'>&','1'}}" end
      local call = "N.ext(S,N.argv({"..concat(av, ",").."}),"..inp..",{"..concat(o, ",").."})"
      if #defer > 0 then
        call = "(function(A_) N.extchk(S,{"..q(name).."}) return "..call.." end)({"..concat(defer, ",").."})"
      end
      return call
    end
    name = el.rtname or name
    local spec = specs[name]
    if not spec then unsup("command '"..name.."'", el) end
    local pos, flags, sp = {}, {}, false
    local spos = spec.pos or {}
    local fsp = {}
    local job
    for _, a in ipairs(el.args) do
      if name == "do" and a.k == "flag" and a.name == "env" then
        -- `do --env {...}`: the closure keeps its environment changes (it opens no scope of its own)
        local c
        for _, b in ipairs(el.args) do if b.k ~= "flag" then c = b break end end
        if not (c and c.k == "pos" and c.e.t == "closure") then unsup("do --env with a closure that is not written in place", el) end
        c.e.keepenv = true
      end
    end
    for _, a in ipairs(el.args) do
      if a.k == "fspread" then fsp[#fsp + 1] = ex(a.e)
      elseif name == "do" and a.k == "flag" and a.name == "env" then
      elseif a.k == "flag" then
        local rn, rf = rtflag(spec, a)
        if not rn then unsup("flag "..(a.raw or ("--"..a.name)).." for '"..name.."'", el) end
        if a.val then flags[#flags + 1] = "["..q(rn).."]="..coerce(a.val, rf.val) else flags[#flags + 1] = "["..q(rn).."]=true" end
      elseif a.k == "spread" then sp = true pos[#pos + 1] = argval(a)
      else
        if name == "default" and #pos == 0 and a.e.t == "closure" then flags[#flags + 1] = '["\\0lazy"]=true' end
        pos[#pos + 1] = coerce(a.e, spos[#pos + 1] or spec.rest)
        if name == "do" and #pos == 1 and isfirst and not el.redirs
            and (a.e.t == "closure" or (a.e.t == "var" and a.e.var and not a.e.path))
            and (el.pipesrc == "oe" or (not el.pipesrc and nextname == "complete")) then
          job, pos[1] = pos[1], "job_"
        end
      end
    end
    if name == "get" and sp then flags[#flags + 1] = '["\\0spread"]=true' end
    if not sp and not spec.rest and #pos > #(spec.pos or {}) then unsup("argument "..(#(spec.pos or {}) + 1).." of '"..name.."'", el) end
    local o = "nil"
    if spec.out == "bytes" then
      o = "{tty="..tostring(sink == "tty")..",chk="..tostring(nextname == nil or cx.pipefail == true)..(nextname == "complete" and ",err=true" or "").."}"
    end
    if el.converters then
      cx.usesD = true
      local from = {}
      for _, id in ipairs(el.converters) do
        from[#from+1] = "["..q(decls[id].name:sub(6)).."]=D["..id.."]"
      end
      flags[#flags+1] = '["\\0from"]={'..concat(from, ",").."}"
    end
    if el.visible then
      local o = {}
      for _, did in ipairs(el.visible) do o[#o + 1] = declinfo(did) end
      flags[#flags + 1] = '["\\0scope"]={'..concat(o, ",").."}"
    end
    -- At the start of a pipeline, NULL can mean there is no input to map.
    if name == "par-each" and isfirst then flags[#flags + 1] = '["\\0first"]=true' end
    local pa for _, x in ipairs(name == "par-each" and el.args or {}) do if x.k == "pos" then pa = pa or x end end
    if pa and pa.e.t == "closure" then
      local code, caps = strand_closure(pa.e)
      if code then
        local cv = {}
        for _, vid in ipairs(caps) do cv[#cv + 1] = "["..q("v"..vid).."]="..(vacc[vid] or "nil") end
        flags[#flags + 1] = '["\\0par"]={code='..q(code)..',caps={'..concat(cv, ",")..'}}'
      end
    end
    local fl = "{"..concat(flags, ",").."}"
    if #fsp > 0 then
      -- `...$record`: flags by nu's long names; a flag of nu's the runtime lacks is refused when it is given
      local fs = {}
      for long, f in pairs(el.sig and el.sig.flags or {}) do
        if long ~= "help" then
          local rn, rf = rtflag(spec, {name=long, short=f.short})
          if rn then fs[#fs + 1] = "["..q(long).."]={rt="..q(rn)..(not rf.val and ",switch=true" or "").."}"
          else fs[#fs + 1] = "["..q(long).."]={unsup=true}" end
        end
      end
      table.sort(fs)
      fl = "N.fspread("..fl..","..konst("{"..concat(fs, ",").."}")..",{"..concat(fsp, ",").."},"..q(name)..")"
    end
    local call = "N.call(S,C["..q(name).."],"..inp..","..(sp and "N.spread({" or "{")..concat(pos, ",").."}"..(sp and ")" or "")..","..fl..","..o..")"
    return rdwrap(el, call, nextname == "complete" and spec.out ~= "bytes", true, job)
  end

  -- pipelines -----------------------------------------------------------------------------------------------
  local function typechk(ty, v, name) if ty then return "N.chk("..q(ty)..","..v..","..q(name)..")" end return v end
  local function elem_uses_in(el)
    if el.t == "expr" then return usesin(el.e) end
    if el.t == "cmd" then for _, a in ipairs(el.args) do if a.e and usesin(a.e) then return true end if a.val and usesin(a.val) then return true end end end
    return false
  end

  local function ctrl_iife(el, inp)
    -- control statement used inside a pipeline: run as a function with $in = previous output
    cx.fd = cx.fd + 1
    local fsave = enterfun()
    push()
    local savedloops = cx.loops cx.loops = {}
    local code = stmt({t="pipe", elems={el}}, "ret")
    if inref(el) then code = "IN=N.inval(IN)\n"..code end
    cx.loops = savedloops
    pop()
    leavefun(fsave)
    cx.fd = cx.fd - 1
    return "(function(IN) "..code.." end)("..inp..")"
  end

  -- one pipeline without `| let`; inp0 is the input of its first element when it continues another
  local function pipe1(p, sink, inp0)
    local cur
    local elems = p.elems
    for i, el in ipairs(elems) do
      if el.t == "expr" and el.e.t == "run" then el = el.e end
      local last = (i == #elems)
      local first = (i == 1 and not inp0)
      local esink = last and sink or "value"
      local nextel = elems[i + 1]
      local nextname = nextel and ((nextel.t == "cmd" and nextel.name) or "?") or nil
      local inp = cur or inp0 or "IN"
      local code
      local se = el.t == "expr" and el.e.t == "sub" and el.e.stmt and single_stmt(el.e.body)
      if se and not first then
        -- `x | if ...`, `x | match ...`: the statement gets the pipeline's input
        code = ctrl_iife(se, inp)
      elseif el.t == "expr" then
        if first then code = ex(el.e)
        elseif el.e.t == "sub" and #el.e.body == 0 then code = inp
        elseif usesin(el.e) then code = "(function(IN) return "..ex(el.e).." end)(N.val("..inp.."))"
        else code = "N.pipeval("..inp..","..ex(el.e)..")" end
        code = rdwrap(el, code, nextname == "complete", true)
      elseif el.t == "cmd" then
        if not first and elem_uses_in(el) then
          code = "(function(IN) return "..cmdcall(el, "IN", esink, nextname, false).." end)(N.val("..inp.."))"
        else code = cmdcall(el, inp, esink, nextname, first) end
      elseif ISCTRL[el.t] then
        code = ctrl_iife(el, inp)
      elseif el.t == "source" or el.t == "module" or el.t == "use" then
        -- `let x = source f.nu`: the statements in a block of their own
        code = block_iife({{t="pipe", elems={el}}})
      elseif el.t == "run" then
        -- run FILE: its statements, then its main, in a function; its environment and directory changes end with it
        local body = {}
        for _, bp in ipairs(el.body) do body[#body + 1] = bp end
        -- with a main, nu runs only the file's definitions, then main
        if el.call then body = defsonly(body) body[#body + 1] = {t="pipe", elems={el.call}, fid=cx.fid or fid} end
        code = "("..withfid(el.file, function() return body_fn(nil, body, "closure") end)..")("..inp..")"
      else cerr("internal: bad pipeline element "..tostring(el.t)) end
      cur = code
    end
    return cur
  end

  -- The binding succeeds only after materialization and its type check.
  local function bound(code, el)
    local v = "N.val("..code..")"
    if el then v = typechk(el.ty, v, el.name) end
    return "(function() local _p <close> = N.pipeline(S,'bind') return "..v.." end)()"
  end
  -- `a | let x | b`: x is bound to the value of `a` in the enclosing block, and `b` gets it as input.
  -- Returns the binding statements and the expression for the rest (the value itself when let ends it)
  local function haslet(p)
    for i = 2, #p.elems do if p.elems[i].t == "let" then return true end end
  end
  local function letsplit(p, sink)
    local elems, pre, inp0, start = p.elems, {}, nil, 1
    for i = 2, #elems do
      local el = elems[i]
      if el.t == "let" then
        local v = bound(pipe1({t="pipe", elems={table.unpack(elems, start, i - 1)}}, "value", inp0), el)
        local acc, d = declare(el.var)
        pre[#pre + 1] = d.."="..v
        inp0, start = acc, i + 1
      end
    end
    if start > #elems then return concat(pre, "\n"), inp0 end
    return concat(pre, "\n"), pipe1({t="pipe", elems={table.unpack(elems, start)}}, sink, inp0)
  end
  function pipeexpr(p, sink)
    if not haslet(p) then return pipe1(p, sink) end
    -- inside an expression the bindings live in their own function
    cx.fd = cx.fd + 1
    local fsave = enterfun()
    push()
    local pre, e = letsplit(p, sink)
    pop()
    leavefun(fsave)
    cx.fd = cx.fd - 1
    return "(function() "..pre.." return "..e.." end)()"
  end

  local function genloop(header, bodyfn)
    -- header(id) returns the opening code; bodyfn(L) generates the body statements
    local id = newlbl()
    local L = {fd=cx.fd, id=id, force=false}
    cx.loops[#cx.loops + 1] = L
    push()
    local body = bodyfn(L)
    pop()
    cx.loops[#cx.loops] = nil
    if L.tagged and not L.force then
      -- regenerate: break/continue cross a function boundary, so use tags
      L.force = true
      cx.loops[#cx.loops + 1] = L
      cx.fd = cx.fd + 1
      push()
      body = bodyfn(L)
      pop()
      cx.fd = cx.fd - 1
      cx.loops[#cx.loops] = nil
      body = "local ok,e=pcall(function()\n"..body.."\nend) if not ok then if N.loopctl(e)=='b' then break end end"
    end
    return header(id).."do\n"..body.."\nend ::cont_"..id.."::"
  end

  local function loopinfo(el)
    local L = cx.loops[#cx.loops]
    if not L then local kw = el.name or el.t or "break"
      E.raise("nu::compile::not_in_a_loop", "'"..kw.."' can only be used inside a loop", E.span(fid, el.s, type(el.e) == "number" and el.e or el.s),
          nil, "can't be used outside of a loop")
    end
    return L
  end

  local function pat(pn)
    local k = pn.t
    if k == "pany" then return "{k='any'}"
    elseif k == "pvar" then return "{k='var',n="..q("v"..pn.var).."}"
    elseif k == "plit" then return "{k='lit',v="..ex(pn.e).."}"
    elseif k == "plist" then
      local items = {}
      for i, it in ipairs(pn.items) do
        if it.t == "prest" then
          items[i] = "{k='rest',n="..(it.var and q("v"..it.var) or "nil").."}"
        else
          items[i] = pat(it)
        end
      end
      return "{k='list',"..concat(items, ",").."}"
    elseif k == "prec" then
      local fs = {} for i, f in ipairs(pn.fields) do fs[i] = "{"..q(f[1])..","..pat(f[2]).."}" end
      return "{k='rec',"..concat(fs, ",").."}"
    elseif k == "por" then
      local as = {} for i, a in ipairs(pn.alts) do as[i] = pat(a) end return "{k='or',"..concat(as, ",").."}"
    end
    cerr("internal: bad pattern "..tostring(k))
  end
  local function patvars(pn, acc, seen)
    local k = pn.t
    if k == "pvar" then if not seen[pn.var] then seen[pn.var] = true acc[#acc + 1] = pn.var end
  elseif k == "plist" then
    for _, it in ipairs(pn.items) do
      if it.t == "prest" then
        if it.var and not seen[it.var] then
          seen[it.var] = true acc[#acc + 1] = it.var
        end
      else
        patvars(it, acc, seen)
      end
    end
    elseif k == "prec" then for _, f in ipairs(pn.fields) do patvars(f[2], acc, seen) end
    elseif k == "por" then for _, a in ipairs(pn.alts) do patvars(a, acc, seen) end end
    return acc
  end

  local function defcode(d, mode)
    local pos, rest = {}, nil
    for _, pp in ipairs(d.params) do if not pp.flag and not pp.rest then pos[#pos + 1] = pp elseif pp.rest then rest = pp end end
    local fsave = enterfun()
    push()
    local savedloops, savedretfd = cx.loops, cx.retfd
    cx.loops = {} cx.fd = cx.fd + 1 cx.retfd = cx.fd
    local pre = {}
    local body = d.body
    if body.params and #body.params > 0 then unsup("parameters in a def's body", d) end
    if inref(body.body) then pre[1] = "IN=N.inval(IN)" end
    -- declared input types (`def f []: int -> int`) are checked when the command runs (nu also checks literals at
    -- parse time); no input passes
    local ins, anyin = {}, false
    for _, io in ipairs(d.io or {}) do
      local it = io[1]
      if it == "any" then anyin = true end
      ins[#ins + 1] = it
    end
    if #ins > 0 and not anyin then
      local tl = {} for i, it in ipairs(ins) do tl[i] = q(it) end
      pre[#pre + 1] = "IN=N.input(S,IN) if IN~=NULL then IN=N.val(IN) local ok_=false for _,t in ipairs("..konst("{"..concat(tl,
          ",").."}")..") do if pcall(N.chk,t,IN) then ok_=true break end end"
        .." if not ok_ then N.badinput(IN,"..q(concat(ins, ", "))..") end end"
    end
    pre[#pre + 1] = "local IN, _guard <close> = N.doinput(S,IN)"
    local i = 0
    for _, pp in ipairs(d.params) do
      local m = declare(pp.var, true)
      -- a null argument takes the default, unless the parameter accepts null (untyped or `any`)
      local nullok = not pp.ty or pp.ty == "any"
      if pp.flag then
        if pp.switch then pre[#pre + 1] = "local "..m.."=flags["..q(pp.name).."] or false"
        else
          local d_ = pp.default and ex(pp.default) or "NULL"
          pre[#pre + 1] = "local "..m.."=flags["..q(pp.name).."] if "..m.."==nil"..(nullok and "" or " or "..m.."==NULL").." then "..m.."="..d_.." end"
          if pp.ty then pre[#pre + 1] = "if "..m.."~=NULL then "..m.."=N.argconv("..q(pp.ty)..","..m..","..q(pp.name)..") end" end
        end
      elseif pp.rest then
        pre[#pre + 1] = "local "..m.."=N.list({table.unpack(args,"..(#pos + 1)..")})"
      else
        i = i + 1
        pre[#pre + 1] = "local "..m.."=args["..i.."]"
        if pp.default then pre[#pre + 1] = "if "..m.."==nil"..(nullok and "" or " or "..m.."==NULL").." then "..m.."="..ex(pp.default).." end"
        elseif pp.opt then pre[#pre + 1] = "if "..m.."==nil then "..m.."=NULL end"
        else pre[#pre + 1] = "if "..m.."==nil then N.throw('Missing required positional argument: "..pp.name.."') end" end
        if pp.ty then pre[#pre + 1] = "if "..m.."~=NULL then "..m.."=N.argconv("..q(pp.ty)..","..m..","..q(pp.name)..") end" end
      end
    end
    if not rest then pre[#pre + 1] = "if #args>"..#pos.." then N.throw('Extra positional argument') end" end
    local savedTag = cx.retTag cx.retTag = nil
    local code = stmts(body.body, "ret")
    local ret = cx.retTag cx.retTag = savedTag
    local touches = (not d.env) and touches_env(body.body)
    local w = "function(IN,args,flags)\n"..(touches and "local _sc <close> = N.scope(S)\n" or "")..concat(pre, "\n").."\n"
    if ret then w = w.."local ok,r=pcall(function()\n"..code.."\nend) if ok then return r end return N.retctl(r)\nend"
    else w = w..code.."\nend" end
    cx.fd = cx.fd - 1 cx.loops = savedloops cx.retfd = savedretfd
    pop()
    leavefun(fsave)
    -- the signature, for calls from the command line (`def main`)
    local sig = {}
    for _, pp in ipairs(d.params) do
      sig[#sig + 1] = "{name="..q(pp.name)..(pp.flag and ",flag=true" or "")..(pp.switch and ",switch=true" or "")..(pp.short and ",short="..q(pp.short) or "")
        ..(pp.ty and ",ty="..q(pp.ty) or "")..(pp.rest and ",rest=true" or "")..((pp.opt or pp.default) and ",opt=true" or "").."}"
    end
    local did = d.decl
    local code2 = "D["..did.."]={f="..w..",name="..q(d.name)..",sig={"..concat(sig, ",").."}}"
    if not d.nomain and (d.name == "main" or d.name:match("^main ")) then code2 = code2.." D["..q(d.name).."]=D["..did.."]" end
    return code2.."\n"..(mode == "drop" and "" or finish("NULL", mode))
  end

  local function stmt1(p, mode)
    if #p.elems == 1 and ISCTRL[p.elems[1].t] then
      local el = p.elems[1]
      local t = el.t
      if t == "let" then
        local code = bound(el.rhs and pipeexpr(el.rhs, "value") or "N.input(S,IN)", el)
        -- the value is computed before the variable is declared (shadowing sees the old binding)
        local tmp = bind(el.var, code)
        return tmp.."\n"..(mode == "drop" and "" or finish("NULL", mode))
      elseif t == "alias" or t == "extern" or t == "hide" then
        -- (overlay new/use and overlay hide: the environment changes made while the overlay is active go with it)
        local ov = el.ov == "mark" and "N.ovmark(S,"..el.key..")\n" or el.ov == "hide" and "N.ovhide(S,"..el.key..")\n" or ""
        return ov..(mode == "drop" and "" or finish("NULL", mode))
      elseif t == "unlet" then
        if el.bad then E.raise("nu::compile::invalid_literal", nil, E.span(cx.fid or fid, el.bad.s, el.bad.e)) end
        return mode == "drop" and "" or finish("NULL", mode)
      elseif t == "srcenv" or t == "envblk" then
        -- source-env FILE, export-env { }: a block whose environment changes stay
        local body = t == "srcenv" and el.body or el.body.body
        push()
        local code = withfid(el.file, function() return stmts(body, "drop") end)
        pop()
        return "do\n"..code.."\nend\n"..(mode == "drop" and "" or finish("NULL", mode))
      elseif t == "assign" then
        local tg = el.target
        local rhs = bound(pipeexpr(el.rhs, "value"))
        local code
        if tg.builtin == "env" then
          if not tg.path or type(tg.path[1].k) ~= "string" then unsup("assignment to $env itself", el) end
          local nm = q(tg.path[1].k)
          if #tg.path > 1 then
            -- $env.X.a.b = v: X with the path set (an unset X starts as an empty record)
            local pl = pathlit({table.unpack(tg.path, 2)})
            local nv = el.op == "" and rhs or "OP["..q(el.op).."](N.getp(N.envget(S,"..nm..",true),"..pl.."),"..rhs..")"
            code = "N.envset(S,"..nm..",N.setp(N.envbase(S,"..nm.."),"..pl..",'upsert',function() return "..nv.." end))"
          elseif el.op == "" then code = "N.envset(S,"..nm..","..rhs..")"
          else code = "N.envset(S,"..nm..",OP["..q(el.op).."](N.envget(S,"..nm.."),"..rhs.."))" end
        else
          local v = vacc[tg.var]
          if not v then unsup("assignment to $"..tostring(tg.name), el) end
          if tg.path then
            local pl = pathlit(tg.path)
            local nv = el.op == "" and rhs or "OP["..q(el.op).."](N.getp("..v..","..pl.."),"..rhs..")"
            code = v.."=N.setp("..v..","..pl..",'upsert',function() return "..nv.." end)"
          else
            code = v.."="..(el.op == "" and rhs or "OP["..q(el.op).."]("..v..","..rhs..")")
          end
        end
        return code.."\n"..(mode == "drop" and "" or finish("NULL", mode))
      elseif t == "def" then
        return defcode(el, mode)
      elseif t == "if" then
        local cond = "N.cond("..ex(el.cond)..")"
        local function blk(b)
          push()
          local c = stmts(b.body, mode)
          pop()
          return c
        end
        local code = "if "..cond.." then\n"..blk(el.thn)
        local e = el.els
        if e then code = code.."\nelse\n"..blk(e) else code = code.."\nelse\n"..(mode == "drop" and "" or finish("NULL", mode)) end
        return code.."\nend"
      elseif t == "for" then
        local iter = ex(el.iter)
        local code = genloop(function(id_)
          return "do local nx,cl=N.iter("..iter..") while true do local x=nx() if x==nil then break end\n"
        end, function(L)
          return bind(el.var, "x").."\n"..stmts(el.body.body, "drop")
        end)
        return code.." end if cl then cl() end end"..(mode == "drop" and "" or "\n"..finish("NULL", mode))
      elseif t == "while" then
        local code = genloop(function(id) return "while N.cond("..ex(el.cond)..") do " end, function(L) return stmts(el.body.body, "drop") end)
        return code.." end"..(mode == "drop" and "" or "\n"..finish("NULL", mode))
      elseif t == "loop" then
        local code = genloop(function(id) return "while true do " end, function(L) return stmts(el.body.body, "drop") end)
        return code.." end"..(mode == "drop" and "" or "\n"..finish("NULL", mode))
      elseif t == "break" then
        local L = loopinfo(el)
        if L.fd == cx.fd and not L.force then return "do break end" end
        L.tagged = true return "N.brk()"
      elseif t == "continue" then
        local L = loopinfo(el)
        if L.fd == cx.fd and not L.force then return "goto cont_"..L.id end
        L.tagged = true return "N.cont()"
      elseif t == "return" then
        local v = el.e and ex(el.e) or "NULL"
        -- a top-level return ends the script and shows its value
        if cx.retfd == 0 and cx.fd == 0 then return "do return N.emit(S,"..v..") end" end
        if cx.fd == cx.retfd then return "do return "..v.." end" end
        cx.retTag = true
        return "N.ret("..v..")"
      elseif t == "try" then
        if el.badcall then
          E.raise("nu::compile::invalid_keyword_call", "Encountered invalid `try` keyword call.", E.span(fid, el.s, el.s + 3), false,
              "this call is not properly formed")
        end
        local id = newlbl()
        cx.fd = cx.fd + 1
        push()
        local savedtry = cx.tryfd cx.tryfd = cx.fd
        local code = stmts(el.body.body, "ret")
        cx.tryfd = savedtry
        pop()
        cx.fd = cx.fd - 1
        local fnbody = "function()\n"..code.."\nend"
        local catch = "nil"
        if el.catch then
          if el.catch.t == "closure" then catch = closure_expr(el.catch, "catch") else catch = ex(el.catch) end
        end
        local var = "tr"..id
        if el.finally then
          -- finally runs after the try (and catch) however they end; its output is dropped
          -- and gets the result (or, without a catch, the error record, the error then going on) as $in and parameter
          -- (an if, not `ok and r or NULL`: a false result stays false)
          local fin = body_fn(el.finally.params, el.finally.body, "closure")
          local ok, v = "ok"..id, "fv"..id
          if catch == "nil" then
            return "do local "..ok..","..var.."=pcall(function() return N.val(("..fnbody..")()) end)\nlocal "..v.."="..var..
              "\nif not "..ok.." then local o2,ev=pcall(N.try,IN,function() error("..var..",0) end,N.closure(function(_,e) return e end,1)) if o2 then "..v.."=ev else "..v.."=NULL end end"..
              "\nDROP(S,("..fin..")("..v..","..v.."))\nif not "..ok.." then error("..var..",0) end\n"..finish(var, mode).." end"
          end
          return "do local "..ok..","..var.."=pcall(N.try,IN,"..fnbody..","..catch..",S.nupipe)\nlocal "..v.." if "..ok.." then "..v.."="..var.." else "..v.."=NULL end"..
            "\nDROP(S,("..fin..")("..v..","..v.."))\nif not "..ok.." then error("..var..",0) end\n"..finish(var, mode).." end"
        end
        return "do local "..var.."=N.try(IN,"..fnbody..","..catch..",S.nupipe)\n"..finish(var, mode).." end"
      elseif t == "match" then
        local id = newlbl()
        local subj = ex(el.subject)
        local o = {"do local m=N.val("..subj..") local r=NULL local b"}
        for _, arm in ipairs(el.arms) do
          push()
          local pvars = patvars(arm.pat, {}, {})
          local bnd = {}
          for _, vid in ipairs(pvars) do bnd[#bnd + 1] = bind(vid, "b["..q("v"..vid).."]") end
          local g = arm.guard and ("if N.guard("..ex(arm.guard)..") then ") or "do "
          local bodyc = stmts(arm.body.body, "set:r")
          pop()
          o[#o + 1] = "do b={} if N.pm("..pat(arm.pat)..",m,b) then "..concat(bnd, " ").." "..g..bodyc.." goto done"..id.." end end end"
        end
        o[#o + 1] = "::done"..id.."::"
        o[#o + 1] = finish("r", mode)
        return concat(o, "\n").."\nend"
      end
      cerr("internal: unhandled control "..t)
    end
    -- general pipeline
    local sink = (mode == "drop" or mode == "emit" or mode == "emitraw") and "tty" or "value"
    -- nu's pipefail: a statement, and the value of a try body, check every external stage's exit status
    local spf = cx.pipefail
    cx.pipefail = mode == "drop" or mode == "emit" or mode == "emitraw" or (mode == "ret" and cx.tryfd == cx.fd)
    -- (not into `complete`: it reports the last external's status, earlier ones fail nothing, nu 0.117)
    for _, e in ipairs(p.elems) do if e.t == "cmd" and e.name == "complete" then cx.pipefail = false end end
    local pre, e = "", nil
    if haslet(p) then pre, e = letsplit(p, sink) else e = pipe1(p, sink) end
    cx.pipefail = spf
    return pre.."\ndo local _p <close> = N.pipeline(S,"..tostring(sink == "value")..") "..finish(e, mode).." end"
  end

  -- every statement first records its span (SPN), which a runtime error without one is given
  local function stmt0(p, mode)
    local a, z = p.elems[1], p.elems[#p.elems]
    local ze = z and nend(z)
    local f = cx.fid or fid
    if not (a and a.s and ze) or not f then return stmt1(p, mode) end
    return "SPN="..konst("{file="..f..",s="..a.s..",e="..ze.."}").."\n"..stmt1(p, mode)
  end
  function stmt(p, mode)
    local code = withfid(p.fid, function() return stmt0(p, mode) end)
    -- A discarded try owns its local reads just like a discarded pipeline.
    if mode == "drop" and #p.elems == 1 and p.elems[1].t == "try" then
      return "do local _p <close> = N.pipeline(S,'block')\n"..code.."\nend"
    end
    return code
  end

  -- top level
  -- a script that defines `main` (subcommands `main x` alone do not count, as in nu) calls main with the script's
  -- arguments. A file runs its top level first and shows its last value; `-c` runs only the definitions
  local hasmain = false
  for _, p in ipairs(flat(ast.body, {})) do
    local e = p.elems[1]
    if #p.elems == 1 and e.t == "def" and not e.nomain and e.name == "main" then
      hasmain = true
    end
  end
  local top
  if not hasmain then top = stmts(ast.body, "emit")
  elseif ast.fromfile then top = stmts(ast.body, "emitraw")
  else top = stmts(defsonly(ast.body), "drop") end
  if cx.retTag then top = "local ok,r=pcall(function()\n"..top.."\nend) if not ok then N.emit(S,N.retctl(r)) end" end
  -- (with the help of main and its subcommands: `script.nu --help`, `script.nu sub --help`)
  if hasmain then local hs = {}
    for _, p in ipairs(flat(ast.body, {})) do
      local e = p.elems[1]
      if #p.elems == 1 and e.t == "def" and e.decl and (e.name == "main" or e.name:sub(1, 5) == "main ") then
        hs[#hs + 1] = declinfo(e.decl)
      end
    end
    top = top.."\nN.emit(S,N.runmain(S,D,{"..concat(hs, ",").."}))" end
  -- a runtime error with no span gets the span of the statement that was running (SPN); one without a nu code
  -- (a library's plain message) is nu::shell::error, so it is shown with its source line too
  top = "local ok_,e_=pcall(function()\n"..top.."\nend) if not ok_ then e_=N.scripterr(e_) if type(e_)=='table' and (e_.code or e_.k=='err' and not e_.quiet) and not e_.span then e_.span=SPN if not e_.code then e_.code='nu::shell::error' end end error(e_,0) end"
  -- parse warnings (`@deprecated`) go to stderr before the script runs, as nu's
  local warn = {}
  for _, w in ipairs(ast.warnings or {}) do
    local m = E.render(w):gsub("^Error:", "Warning:"):gsub("\n  x ", "\n  ! ", 1)
    warn[#warn + 1] = "N.call(S,C.print,NULL,{"..q(m).."},{noeol=true,stderr=true})"
  end
  if #warn > 0 then top = concat(warn, "\n").."\n"..top end
  local head = "local N=R.values() local C,NULL,OP=N.C,N.NULL,N.OPS local K,D={},{}\n"..DROPDEF
  -- `--stdin`: the CLI read standard input, the script's $in
  -- Keep failed top-level bindings protected across subsequent statements.
  return head..concat(K, "\n").."\nreturn function(S) local IN=S.nustdin or NULL local _p <close> = N.pipeline(S,'block')\n"..top.."\nend"
end

return G

-- SPDX-License-Identifier: MIT
-- nu/parser.lua: nu's parser (crates nu-parser of 0.117): lite parse of lex.lua's tokens into pipelines of commands,
-- then a full parse of each command by its signature in a working set of scopes. Output: the AST of lib/nu/AST.md
-- (variables and declarations by id, aliases as nodes, spans on every node), errors with nu's codes. MIT
local E = require "errors"
local L = require "lex"
local S = require "sigs"
local P = {}
local byte, sub, find, match, gsub = string.byte, string.sub, string.find, string.match, string.gsub
local concat = table.concat
-- the stream a redirection names, for "Multiple redirections provided for ..."
local REDIRNAME = {o="stdout", e="stderr", oe="stdout and stderr"}

local PFX = "nu::parser::"
local DOLLAR, LP, RP, LB, RB, LC, RC = 36, 40, 41, 91, 93, 123, 125
local DQ, SQ, BT, MINUS, R, HASH, CARET, PCT, AT = 34, 39, 96, 45, 114, 35, 94, 37, 64

local ANY = {k="any"}
-- shapes that take any value but a block (a `{ }` that is no record and no closure with parameters): the untyped
-- rest of a `def --wrapped` (nu's external-argument) and a range bound
local EXTARG = {k="any", nonblock="external-argument"}
local RANGEBOUND = {k="any", nonblock="number"}
local STRING = {k="string"}
local BLOCK = {k="block"}
local CLOSURE0 = {k="closure", args={}}
local MATH = {k="variable"}
local EXPR = {k="expression"}
local MULTI = {variable=true, vardecl=true, expression=true, signature=true, ["external-signature"]=true, condition=true, oneof=true, kw=true}
-- shapes that take any bare word: tried last in a oneof unless the word starts with $ ( {
local BAREWORD = {string=true, path=true, directory=true, glob=true, ["cell-path"]=true, external_arg=true, any=true}
local NEGOK = {any=true, number=true, int=true, float=true, duration=true, filesize=true}
local LISTOK = {any=true, list=true, table=true, signature=true, ["external-signature"]=true, path=true, string=true, glob=true, external_arg=true}

-- reserved variable names (let/mut/const/params) and the words a pipeline cannot hold
local RESERVED = {["in"]=true, nu=true, env=true, ans=true}
local BUILTIN_IN_PIPE = {def=true, extern=true, ["for"]=true, module=true, type=true, use=true, source=true, alias=true,
  export=true, ["export-env"]=true, hide=true}
-- alias targets nu refuses (parse_alias) and the keywords it allows
local UNALIASABLE = {}
for w in ("alias const def extern module type use export for loop while return break continue let mut hide export-env source-env source run where"):gmatch("%S+") do UNALIASABLE[w] = true end
for _, w in ipairs{"export alias", "export const", "export def", "export extern", "export module", "export type", "export use", "plugin use"} do UNALIASABLE[w] = true end
-- keywords whose call becomes a statement node (AST.md section 5)
local STMT = {["if"]=true, ["while"]=true, loop=true, try=true, match=true, ["return"]=true, ["break"]=true, ["continue"]=true}
-- the commands that are given the declarations visible where they are called (rt/vhelp.lua, which)
local HELPCMDS = {help=true, ["scope commands"]=true, ["scope aliases"]=true, which=true}
-- module system words: statements of their own (modcall), refused inside an expression
local MODWORDS = {module=true, use=true, export=true, ["export-env"]=true, hide=true, overlay=true, source=true, ["source-env"]=true,
  type=true, run=true, plugin=true, ["export def"]=true, ["export alias"]=true, ["export const"]=true, ["export extern"]=true,
  ["export module"]=true, ["export use"]=true, ["export type"]=true, ["overlay use"]=true, ["overlay new"]=true, ["overlay hide"]=true,
  ["overlay list"]=true, ["plugin use"]=true, ["hide-env"]=false}

local function isident(t) return t ~= "" and not find(t, "[%.%[%(%{%+%-%*%^%%/=!<>&|]") end
local function isvariable(t) if byte(t, 1) == DOLLAR then t = sub(t, 2) end return isident(t) end
local function isenvname(t) return match(t, "^[%a_][%w_]*$") ~= nil end

-- a type name of a signature (nu's parse_shape_name): a shape tree as sigs.shape gives, or nil and an error text
local BASETYPES = {any="any", binary="binary", bool="bool", ["cell-path"]="cell-path", closure="closure", datetime="datetime",
  directory="directory", duration="duration", error="error", external_arg="external_arg", float="float", filesize="filesize",
  glob="glob", int="int", nothing="nothing", number="number", path="path", range="range", string="string"}

-- builtin signatures (sigs.lua) with shape trees, cached
local bsigs = {}
local function bsig(name)
  local c = bsigs[name]
  if c ~= nil then return c or nil end
  local g = S.get(name)
  if not g then bsigs[name] = false return nil end
  c = {name=name, kind=g.kind, positional={}, flags={}, short={}, io=g.io, deprecated=g.deprecated}
  for i, p in ipairs(g.positional) do c.positional[i] = {name=p.name, shape=S.shape(p.shape), optional=p.optional} end
  c.nreq = 0
  for _, p in ipairs(c.positional) do if not p.optional then c.nreq = c.nreq + 1 end end
  if g.rest then c.rest = {name=g.rest.name, shape=S.shape(g.rest.shape)} end
  for long, f in pairs(g.flags) do
    local fl = {long=long, short=f.short, shape=f.shape and S.shape(f.shape) or nil, required=f.required}
    c.flags[long] = fl
    if f.short then c.short[f.short] = fl end
  end
  c.flags.help = c.flags.help or {long="help", short="h"}
  c.short.h = c.short.h or c.flags.help
  bsigs[name] = c
  return c
end
P.bsig = bsig

function P.parse(src, fid, env)
  env = env or {}
  local sources = {E.retain(fid)}
  local specs = env.specs or {}
  local xsigs, warnedb = {}, {}
  local errs, unsup, warns = {}, {}, {}
  local vars, decls = {}, {}
  local scopes, frames = {}, {}
  local predecl = {}
  local usesin = false

  local function tx(a, b) return sub(src, a, b - 1) end
  local function ttx(t) return sub(src, t.s, t.e - 1) end
  local function span(s, e) return E.span(fid, s, e) end
  local function perr(code, msg, s, e, help, label, fill)
    -- nu's layout for a shape mismatch: the expectation as the message and as the label under the span
    if code:find("^parse_mismatch") and msg and label == nil then
      local want = match(msg, "^Expected (.*)$")
      if want then msg, label = "Parse mismatch: expected "..want..".", "expected "..want end
    end
    if code == "variable_not_found" and label == nil then label = "variable not found" end
    errs[#errs + 1] = E.err(PFX..code, msg, span(s, e), help, label, fill)
    return {t="garbage", s=s, e=e}
  end
  local function addcode(r) errs[#errs + 1] = r end
  local function unsupported(what, s, e)
    unsup[#unsup + 1] = E.err(PFX.."error", "unsupported: "..what, span(s, e))
    return {t="garbage", s=s, e=e}
  end
  local function mark() return {#errs, #unsup} end
  local function reset(m) for i = #errs, m[1] + 1, -1 do errs[i] = nil end for i = #unsup, m[2] + 1, -1 do unsup[i] = nil end end
  local function failed(m) return #errs > m[1] end
  -- a literal classifier of lex.lua: its node, nil (not of its kind) or false (its error is recorded)
  local function lit(f, ...)
    local ok, r = pcall(f, ...)
    if ok then return r end
    if E.is(r) then errs[#errs + 1] = r return false end
    error(r, 0)
  end
  local function lex(s, e, opts)
    local toks, le = L.lex(src, fid, s, e, opts)
    if le[1] then errs[#errs + 1] = le[1] end
    return toks
  end

  -- scopes, variables, declarations -----------------------------------------------------------------------------
  -- a scope: variables (v), commands (d) and modules (m) by name; `false` is a name hidden there (hide, unlet)
  local function enter() scopes[#scopes + 1] = {v={}, d={}, m={}} end
  local function leave() scopes[#scopes] = nil end
  local function addvar(name, kind, s, e, ty)
    local id = #vars + 1
    vars[id] = {name=name, kind=kind, s=s, e=e, ty=ty, scope=#scopes, frame=#frames}
    scopes[#scopes].v[name] = id
    return id
  end
  local function findvar(name)
    for i = #scopes, 1, -1 do local id = scopes[i].v[name] if id then return id end if id == false then return nil end end
  end
  -- the closure of a row condition (`where {...}`) may read a mutable variable, as in nu
  local rowclosure = false
  local function usevar(id, s, e)
    local v = vars[id]
    if v.frame < #frames then
      local mutok = true
      for k = v.frame + 1, #frames do if not frames[k].mutok then mutok = false end end
      if v.kind == "mut" and not mutok then perr("expected_keyword", "Capture of mutable variable.", s, e, nil, "capture of mutable variable") end
      v.captured = true
      for k = v.frame + 1, #frames do
        local f = frames[k]
        if not f.seen[id] then f.seen[id] = true f.captures[#f.captures + 1] = id end
      end
    end
  end
  local function adddecl(name, d)
    local id = #decls + 1
    d.name = name
    decls[id] = d
    scopes[#scopes].d[name] = id
    return id
  end
  local function finddecl(name)
    for i = #scopes, 1, -1 do local id = scopes[i].d[name] if id then return id end if id == false then return nil end end
  end
  local function findmod(name)
    for i = #scopes, 1, -1 do local id = scopes[i].m[name] if id then return id end if id == false then return nil end end
  end
  -- module system state (M4): the files nu reads while parsing (env.files, from the runtime), the directory of the file
  -- being parsed, the module being parsed (modctx: its exports), nomain > 0 where a `def main` is not the script's
  local files = env.files
  local function dirof(p) local d = match(p, "^(.*)/[^/]*$") if d == nil then return "." end if d == "" then return "/" end return d end
  local curdir = files and (env.name and dirof(byte(env.name, 1) == 47 and env.name or files.cwd.."/"..env.name) or files.cwd)
  local modctx, nomain = nil, 0
  -- the overlay a new command joins: the last one active (overlay use/new)
  local function activeov()
    for k = #scopes, 1, -1 do local o = scopes[k].ov if o and #o > 0 then return o[#o] end end
  end
  -- bind a command name in the current scope (a def, an import)
  -- (an overlay's names: what each one binds, and in the scope what the name was before the first overlay bound it,
  -- which comes back when no active overlay binds it any more; a def's own predeclaration is not that)
  local function bindcmd(name, did)
    local sc = scopes[#scopes]
    local o = activeov()
    if o then
      sc.ovbase = sc.ovbase or {}
      if sc.ovbase[name] == nil then local was = sc.d[name] if was == did then was = nil end sc.ovbase[name] = {was} end
      o.names[#o.names + 1] = name o.binds[name] = did
    elseif sc.ovbase and sc.ovbase[name] then sc.ovbase[name] = {did} end
    sc.d[name] = did
  end
  -- whether a command of nu only shows its help when called alone (`str`, `math`: "You must use one of the
  -- following subcommands"; not `version`, which has a subcommand but does something itself)
  local function helponly(name)
    local h = require("helpdata").cmds[name]
    return h ~= nil and h.x ~= nil and find(h.x, "You must use one of the following subcommands", 1, true) ~= nil
  end
  -- the decls visible here, one per name, in declaration order
  local function visible()
    local seen, o = {}, {}
    for i = #scopes, 1, -1 do
      for name, id in pairs(scopes[i].d) do
        if not seen[name] then seen[name] = true if id then o[#o + 1] = id end end
      end
    end
    table.sort(o)
    return o
  end
  -- the signature of a name: user decl first, then nu's builtins
  local function lookup(name)
    local did = finddecl(name)
    if did then return did, decls[did].sig end
    local b = bsig(name)
    if b then return nil, b end
    -- a dialectsh command nu does not have (`sh`): its signature from the runtime's spec
    local sp = specs[name]
    if sp then
      local c = xsigs[name]
      if c then return nil, c end
      local RTSHAPE = {any="any", cellpath="cell-path", closure="closure(any)", rowcond="condition", string="string", ["int?"]="int"}
      c = {name=name, kind="runtime", positional={}, flags={}, short={}, nreq=0}
      for i, k in ipairs(sp.pos or {}) do
        c.positional[i] = {name="arg"..i, shape=S.shape(RTSHAPE[k] or "any"), optional=k:sub(-1) == "?"}
        if k:sub(-1) ~= "?" then c.nreq = c.nreq + 1 end
      end
      if sp.rest then c.rest = {name="rest", shape=S.shape(RTSHAPE[sp.rest] or "any")} end
      for long, f in pairs(sp.flags or {}) do
        local fl = {long=long, short=f.short, shape=f.val and S.shape(RTSHAPE[f.val] or "any") or nil}
        c.flags[long] = fl
        if f.short then c.short[f.short] = fl end
      end
      c.flags.help = c.flags.help or {long="help", short="h"}
      c.short.h = c.short.h or c.flags.help
      xsigs[name] = c
      return nil, c
    end
  end

  local parse_value, parse_multispan, parse_block, parse_expression, parse_call, parse_math, parse_full_cell_path
  local parse_closure, parse_signature, parse_internal_call, subbody
  local resolved, rowcond, fullsig, assignment
  local modcall

  -- types --------------------------------------------------------------------------------------------------------
  local typeshape
  local function lexsig(s, e, ws, special)
    return lex(s, e, {ws=ws, special=special, mode="sig"})
  end
  function typeshape(s, e)
    local t = tx(s, e)
    if BASETYPES[t] then
      if t == "closure" then return {k="closure"} end
      return {k=BASETYPES[t]}
    end
    if t == "block" then perr("error", "Blocks are not support as first-class values", s, e, "Use 'closure' instead of 'block'") return ANY end
    local name, rest = match(t, "^([%w_%-]+)(.*)$")
    if name == "list" or name == "oneof" or name == "record" or name == "table" then
      if rest == "" then
        if name == "list" then return {k="list", of=ANY} elseif name == "oneof" then return {k="oneof", alts={}} end
        return {k=name, cols={}}
      end
      if byte(rest, 1) ~= 60 then perr("unknown_type", nil, s, e) return ANY end
      if byte(t, #t) ~= 62 then perr("unclosed_delimiter", nil, s + #name, s + #name + 1, "expected `>`", "unclosed") return ANY end
      local ps, pe = s + #name + 1, e - 1
      if name == "list" or name == "oneof" then
        local toks = lexsig(ps, pe, "\n\r,", "")
        local alts = {}
        for _, tk in ipairs(toks) do if tk.k == "item" then alts[#alts + 1] = typeshape(tk.s, tk.e) end end
        if name == "list" then
          if #alts > 1 then perr("error", "expected a single type parameter", ps, pe) return {k="list", of=ANY} end
          return {k="list", of=alts[1] or ANY}
        end
        return {k="oneof", alts=alts}
      end
      local toks = lexsig(ps, pe, "\n\r", ":,")
      local cols, i = {}, 1
      while i <= #toks do
        local tk = toks[i]
        if tk.k ~= "item" then perr("error", "annotation key not string", tk.s, tk.e) return {k=name, cols={}} end
        local kt = ttx(tk)
        if kt == "," then i = i + 1 goto continue end
        do
          local key = lit(L.string, fid, tk.s, tk.e)
          key = key and key.v or kt
          if i == #toks then cols[#cols + 1] = {key, ANY} break end
          i = i + 1
          local c = ttx(toks[i])
          if c == ":" then
            if i == #toks then perr("parse_mismatch", "Expected type after colon", toks[i].s, toks[i].e) break end
            i = i + 1
            cols[#cols + 1] = {key, typeshape(toks[i].s, toks[i].e)}
            i = i + 1
          else cols[#cols + 1] = {key, ANY} end
        end
        ::continue::
      end
      return {k=name, cols=cols}
    end
    if find(t, "@", 1, true) then perr("unknown_type", nil, s, e) return ANY end
    perr("unknown_type", nil, s, e)
    return ANY
  end

  -- lite parse (nu's lite_parse) ----------------------------------------------------------------------------------
  -- tokens to {{cmds = {{parts, redirs, attrs, pipesrc}}}}; the first error is recorded
  local function lite(toks, top)
    local block, pipe, cmd = {}, {cmds={}}, {parts={}}
    local mode = "normal"
    local last, pending
    -- doc comments: the comment lines right above a command (a blank line ends them), as cmd.doc
    local doc, dprev
    local lerr
    local function le(code, msg, s, e, help, label, fill) if not lerr then lerr = E.err(PFX..code, msg, span(s, e), help, label, fill) end end
    local function endcmd()
      if pending then le("parse_mismatch", "Expected redirection target", pending.e, pending.e) pending = nil end
      if #cmd.parts == 0 and cmd.redirs then le("unexpected_redirection", nil, cmd.redirs[1].tok.s, cmd.redirs[1].tok.e) end
      if #cmd.parts > 0 then pipe.cmds[#pipe.cmds + 1] = cmd end
      cmd = {parts={}}
    end
    local function endpipe()
      endcmd()
      if #pipe.cmds > 0 then block[#block + 1] = pipe end
      pipe = {cmds={}}
      mode = "normal"
    end
    for _, t in ipairs(toks) do
      local k = t.k
      if k == "comment" then
        if dprev == nil or dprev == "eol" then doc = doc or {} doc[#doc + 1] = t else doc = nil end
      elseif k == "item" then
        if #cmd.parts == 0 and doc then cmd.doc = doc end
        doc = nil
      elseif k ~= "eol" or dprev == nil or dprev == "eol" then doc = nil end
      dprev = k
      if pending and k == "item" then
        cmd.redirs = cmd.redirs or {}
        local r = pending
        for _, o in ipairs(cmd.redirs) do
          if o.src == r.src or o.src == "oe" or r.src == "oe" then le("multiple_redirections", nil, r.s, r.e, nil, nil, {["0"] = REDIRNAME[r.src] or "stdout"}) end
        end
        cmd.redirs[#cmd.redirs + 1] = {src=r.src, append=r.append, target=t, tok=r}
        pending = nil
        last = k
      elseif mode == "attr" and k ~= "eol" and k ~= "semi" and k ~= "comment" then
        if k == "item" then cmd.parts[#cmd.parts + 1] = t
        else le("parse_mismatch", "Expected attribute", t.s, t.e) end
        last = k
      elseif mode == "assign" and (k == "item" or k == "assign" or k == "pipe" or k == "redir" or k == "pipepipe") then
        if k == "pipepipe" then le("shell_oror", nil, t.s, t.e) end
        cmd.parts[#cmd.parts + 1] = t
        last = k
      elseif k == "item" then
        if #cmd.parts == 0 and byte(src, t.s) == AT and mode == "normal" and not cmd.attrs and #pipe.cmds == 0 then
          mode = "attr"
          cmd.attrs = {1}
        elseif #cmd.parts > 0 and byte(src, t.s) == AT and cmd.attrs and cmd.attrend == #cmd.parts then
          mode = "attr"
          cmd.attrs[#cmd.attrs + 1] = #cmd.parts + 1
        end
        cmd.parts[#cmd.parts + 1] = t
        last = k
      elseif k == "assign" then
        cmd.parts[#cmd.parts + 1] = t
        mode = "assign"
        last = k
      elseif k == "pipe" or k == "pipepipe" then
        if k == "pipepipe" then le("shell_oror", nil, t.s, t.e) end
        if mode == "attr" then mode = "normal" end
        if pending then le("parse_mismatch", "Expected redirection target", pending.e, pending.e) pending = nil end
        cmd.pipesrc = t.src
        if #cmd.parts == 0 and t.src and t.src ~= "o" then le("unexpected_redirection", nil, t.s, t.e) end
        if t.src and t.src ~= "o" then
          for _, o in ipairs(cmd.redirs or {}) do
            if o.src == t.src or o.src == "oe" or t.src == "oe" then le("multiple_redirections", nil, t.s, t.e, nil, nil, {["0"] = REDIRNAME[t.src] or "stdout"}) end
          end
        end
        if #cmd.parts == 0 and #pipe.cmds == 0 and not cmd.redirs then
          -- a leading `|`: nu ignores it
        else
          if #cmd.parts == 0 then le("unexpected_eof", nil, t.s, t.e) end
          endcmd()
        end
        last = k
        pipe.lastpipe = t
      elseif k == "redir" then
        if pending then le("parse_mismatch", "Expected redirection target", pending.e, pending.e) end
        pending = t
        last = k
      elseif k == "eol" then
        if mode == "attr" then
          mode = "normal"
          cmd.attrend = #cmd.parts
        elseif mode == "assign" then
          if last ~= "pipe" then endpipe() end
        elseif last ~= "pipe" then endpipe() end
      elseif k == "semi" then
        if mode == "attr" then mode = "normal" cmd.attrend = #cmd.parts
        else endpipe() end
        last = k
      end
    end
    -- a pipe at the end of the source's last line ends its pipeline (nu); at the very end or in a block it is an error
    if last == "pipe" and not (top and find(src, "\n", pipe.lastpipe.e, true)) then
      local p = pipe.lastpipe
      le("unexpected_eof", "Unexpected end of code.", p.s, p.e, nil, "expected closing pipeline missing end")
    end
    if mode == "attr" then cmd.attrend = #cmd.parts end
    endpipe()
    if lerr then errs[#errs + 1] = lerr end
    return block
  end

  -- values --------------------------------------------------------------------------------------------------------
  local function garbage(t) return {t="garbage", s=t.s, e=t.e} end
  local function anyrange(a, b) return parse_value({s=a, e=b}, byte(src, a) == LC and RANGEBOUND or ANY) end

  -- a `( )` body: statements of a new scope
  function subbody(s, e)
    return parse_block(s, e, false, true)
  end
  local function fixinterp(n)
    if n and n.t == "interp" then
      for i, p in ipairs(n.parts) do
        if type(p) == "table" then
          local ie = (p.e - p.s >= 2 and byte(src, p.e - 1) == RP) and p.e - 1 or p.e
          n.parts[i] = subbody(p.s + 1, ie)
        end
      end
    end
    return n
  end
  local function strlit(t)
    local n = lit(L.string, fid, t.s, t.e)
    if n == nil then return perr("parse_mismatch", "Expected string", t.s, t.e) end
    if n == false then return garbage(t) end
    return fixinterp(n)
  end

  -- cell path members after a head (nu's parse_cell_path)
  local function cellpath(toks, i, expectdot)
    local path = {}
    local want = expectdot and "dot" or "member"
    while i <= #toks do
      local tk = toks[i]
      local t = ttx(tk)
      if t == "" then perr("parse_mismatch", "Expected string", tk.s, tk.e) return path end
      if want == "member" then
        local n
        if match(t, "^%-?%d+$") then
          n = lit(L.int, fid, tk.s, tk.e)
          if n and n.v < 0 then perr("error", "Invalid literal", tk.s, tk.e, nil, "negative index") return path end
        end
        if n then path[#path + 1] = {k=n.v}
        else
          local sn = lit(L.string, fid, tk.s, tk.e)
          if not sn or sn.t ~= "str" then perr("parse_mismatch", "Expected string", tk.s, tk.e) return path end
          path[#path + 1] = {k=sn.v}
        end
        want = "sign"
      elseif t == "." then want = "member"
      elseif t == "?" and (want == "sign" or want == "dotq") then
        path[#path].opt = true
        want = want == "sign" and "dotx" or "dot"
      elseif t == "!" and (want == "sign" or want == "dotx") then
        path[#path].insensitive = true
        want = want == "sign" and "dotq" or "dot"
      else
        perr("parse_mismatch", "Expected one of `.`, `?`, `!`", tk.s, tk.e)
        return path
      end
      i = i + 1
    end
    -- a trailing dot (`$x.`, `get 0.`) ends the path, as in nu
    return path
  end
  local function simple_cellpath(t)
    local toks = lex(t.s, t.e, {ws="\n\r", special=".?!"})
    return {t="cp", path=cellpath(toks, 1, false), s=t.s, e=t.e}
  end

  local function parse_variable(tk)
    local t = ttx(tk)
    local name = sub(t, 2)
    if name == "in" then usesin = true return {t="var", builtin="in", name="in", s=tk.s, e=tk.e} end
    if name == "env" then return {t="var", builtin="env", name="env", s=tk.s, e=tk.e} end
    if name == "nu" then return {t="var", builtin="nu", name="nu", s=tk.s, e=tk.e} end
    if name == "" then return perr("error", "Incomplete variable", tk.s, tk.e) end
    if not isident(name) then
      -- a variable followed by other text (`$x=2`): nu suggests the variable
      for k = #name - 1, 1, -1 do
        local pre = sub(name, 1, k)
        if isident(pre) and findvar(pre) then
          return perr("parse_mismatch_with_did_you_mean", "Parse mismatch: expected valid variable name.", tk.s, tk.e,
            "Check the syntax around this position \u{2014} a typo, missing delimiter, or wrong separator is common.",
            "expected valid variable name. Did you mean '$"..pre.."'?")
        end
      end
      return perr("parse_mismatch", "Expected valid variable name", tk.s, tk.e)
    end
    local id = findvar(name)
    if not id and name == "NU_LIB_DIRS" then id = modcall("libdirs") end
    if not id then return perr("variable_not_found", nil, tk.s, tk.e) end
    usevar(id, tk.s, tk.e)
    return {t="var", var=id, name=name, s=tk.s, e=tk.e}
  end

  -- a list `[ ]` or a table `[[cols]; [row]...]` (nu's parse_table_expression / parse_list_expression)
  local function parse_list(t, elem)
    local s, e = t.s, t.e
    local ie = (e - s >= 2 and byte(src, e - 1) == RB) and e - 1 or e
    local toks = lex(s + 1, ie, {ws=",", mode="list"})
    local rows, cur, semis = {}, {}, {}
    for _, tk in ipairs(toks) do
      if tk.k == "semi" then rows[#rows + 1] = cur cur = {} semis[#semis + 1] = tk
      elseif tk.k == "item" or tk.k == "assign" or tk.k == "redir" then cur[#cur + 1] = tk
      elseif tk.k == "pipe" or tk.k == "pipepipe" then cur[#cur + 1] = tk end
    end
    rows[#rows + 1] = cur
    elem = elem or ANY
    local function items(list, sh)
      local o = {}
      for _, tk in ipairs(list) do
        local tt = ttx(tk)
        if tk.k ~= "item" then o[#o + 1] = perr("parse_mismatch", "Expected list item", tk.s, tk.e)
        elseif sub(tt, 1, 3) == "..." and (byte(tt, 4) == LB or byte(tt, 4) == DOLLAR or byte(tt, 4) == LP) then
          o[#o + 1] = {t="spread", e=parse_value({s=tk.s + 3, e=tk.e}, {k="list", of=ANY}), s=tk.s, e_=tk.e}
        else o[#o + 1] = parse_value(tk, sh) end
      end
      return o
    end
    if #rows >= 2 and #rows[1] == 1 and byte(src, rows[1][1].s) == LB then
      -- a table: the header is a list of column names
      local hd = rows[1][1]
      local hie = (byte(src, hd.e - 1) == RB) and hd.e - 1 or hd.e
      local htoks = lex(hd.s + 1, hie, {ws=",", mode="list"})
      local cols, seen = {}, {}
      for _, tk in ipairs(htoks) do
        if tk.k == "item" then
          local n = parse_value(tk, ANY)
          local name
          if n.t == "str" then name = n.v
          elseif n.t == "lit" then name = n.raw
          elseif n.t ~= "garbage" then
            -- a computed name: its type is checked by nu/check.lua, its string made and checked at run time
            cols[#cols + 1] = n
          end
          if name then
            if seen[name] then perr("column_defined_twice", nil, tk.s, tk.e, nil, nil, {["0"] = name}) end
            seen[name] = true
            cols[#cols + 1] = name
          end
        end
      end
      local trows = {}
      for ri = 2, #rows do
        for _, tk in ipairs(rows[ri]) do
          if byte(src, tk.s) ~= LB then
            trows[#trows + 1] = perr("error", "Table item not list", tk.s, tk.e, "All table items must be lists", "not a list")
          else
            local r = parse_list(tk, ANY)
            if r.t == "list" then
              local n = #r.items
              local sp = false
              for _, it in ipairs(r.items) do if it.t == "spread" then sp = true end end
              if not sp then
                if n < #cols then perr("missing_columns", nil, tk.s, tk.e)
                elseif n > #cols then perr("extra_columns", nil, r.items[#cols + 1].s, tk.e) end
              end
            end
            trows[#trows + 1] = r
          end
        end
      end
      return {t="table", cols=cols, rows=trows, s=s, e=e}
    end
    local all = {}
    for _, r in ipairs(rows) do for _, tk in ipairs(r) do all[#all + 1] = tk end end
    if #rows > 1 then
      -- `;` inside a list that is no table
      perr("error", "Unexpected semicolon in list", semis[1].s, semis[1].e, "Use commas or whitespace to separate list items.", "not a valid list separator")
      return {t="list", items=items(all, elem.k == "list" and elem.of or (elem.k == "table" and ANY) or ANY), s=s, e=e}
    end
    local sh = (elem.k == "list" and elem.of) or ANY
    return {t="list", items=items(all, sh), s=s, e=e}
  end

  -- a record `{a: 1, ...}` (nu's parse_record)
  local function parse_record(t)
    local s, e = t.s, t.e
    local ie = (e - s >= 2 and byte(src, e - 1) == RC) and e - 1 or e
    local toks = lex(s + 1, ie, {ws="\n\r,", special=":"})
    local pairs_, i = {}, 1
    while i <= #toks do
      local tk = toks[i]
      local tt = ttx(tk)
      if tk.k == "comment" then i = i + 1 goto continue end
      if tk.k ~= "item" then perr("error", "Unexpected token in record", tk.s, tk.e, nil, "expected a record key here") i = i + 1 goto continue end
      if sub(tt, 1, 3) == "..." and (byte(tt, 4) == LC or byte(tt, 4) == DOLLAR or byte(tt, 4) == LP) then
        pairs_[#pairs_ + 1] = {t="spread", e=parse_value({s=tk.s + 3, e=tk.e}, {k="record", cols={}}), s=tk.s, e_=tk.e}
        i = i + 1
        goto continue
      end
      do
        local kc = byte(src, tk.s)
        local key = (kc == DOLLAR or kc == LP or kc == DQ or kc == SQ or kc == BT or kc == LB or kc == LC) and parse_value(tk, ANY) or {t="str", v=ttx(tk), bare=true, s=tk.s, e=tk.e}
        i = i + 1
        if i > #toks then perr("parse_mismatch", "Expected ':'", tk.e, tk.e) break end
        if ttx(toks[i]) ~= ":" then perr("error", "Expected `:` after record key", toks[i].s, toks[i].e) break end
        i = i + 1
        if i > #toks then perr("parse_mismatch", "Expected value for record field", toks[i - 1].e, toks[i - 1].e) break end
        local vt = toks[i]
        if vt.k ~= "item" then
          perr("error", "Unexpected token in record value", vt.s, vt.e, nil, "expected a value, found `"..ttx(vt).."`")
          break
        end
        -- (a datetime value is not split at its colons: 2000-01-01T00:00:00Z; another bare word with a colon is an error)
        if toks[i + 1] and toks[i + 1].s == vt.e and ttx(toks[i + 1]) == ":" then
          local k = i
          while toks[k + 1] and toks[k + 1].s == toks[k].e and (toks[k + 1].k == "item" or ttx(toks[k + 1]) == ":") do k = k + 1 end
          local ok, d = pcall(L.date, fid, vt.s, toks[k].e)
          if not (ok and d) then perr("error", "Invalid literal", vt.s, toks[k].e, nil, "colon in bare word specifying record value") break end
          vt = {k="item", s=vt.s, e=toks[k].e} i = k
        end
        local val = parse_value(vt, ANY)
        i = i + 1
        pairs_[#pairs_ + 1] = {key, val}
      end
      ::continue::
    end
    return {t="rec", pairs=pairs_, s=s, e=e}
  end

  -- `{ }` with a block shape: statements in a new scope
  local function parse_blockexpr(t)
    local s, e = t.s, t.e
    local ie = (e - s >= 2 and byte(src, e - 1) == RC) and e - 1 or e
    local body = parse_block(s + 1, ie)
    return {t="closure", block=true, body=body, s=s, e=e}
  end

  local constbad, CONSTMSG
  local function builtinvar(name, s_, e_)
    perr("name_is_builtin_var", "`"..name.."` used as variable name.", s_, e_,
      "'"..name.."' is the name of a builtin Nushell variable and cannot be used as a variable name", "already a builtin variable")
  end
  -- match patterns (nu's parse_pattern)
  local parse_pattern
  local function varpattern(s, e)
    local t = tx(s, e)
    if not isvariable(t) then perr("parse_mismatch", "Expected valid variable name", s, e) return {t="pany", s=s, e=e} end
    local name = byte(t, 1) == DOLLAR and sub(t, 2) or t
    if RESERVED[name] then builtinvar(name, s, e) end
    local id = scopes[#scopes].v[name] or addvar(name, "pattern", s, e)
    return {t="pvar", var=id, name=name, s=s, e=e}
  end
  function parse_pattern(tk)
    local t = ttx(tk)
    local c = byte(t, 1)
    if c == DOLLAR then return varpattern(tk.s, tk.e)
    elseif c == LC then
      local ie = byte(src, tk.e - 1) == RC and tk.e - 1 or tk.e
      local toks = lex(tk.s + 1, ie, {ws="\n\r,", special=":"})
      local fields, i = {}, 1
      while i <= #toks do
        local ft = ttx(toks[i])
        if byte(ft, 1) == DOLLAR then
          fields[#fields + 1] = {sub(ft, 2), varpattern(toks[i].s, toks[i].e)}
        else
          local key = lit(L.string, fid, toks[i].s, toks[i].e)
          key = key and key.v or ft
          i = i + 1
          if i > #toks or ttx(toks[i]) ~= ":" or i + 1 > #toks then
            perr("parse_mismatch", "Expected record", tk.s, tk.e)
            return {t="pany", s=tk.s, e=tk.e}
          end
          i = i + 1
          fields[#fields + 1] = {key, parse_pattern(toks[i])}
        end
        i = i + 1
      end
      return {t="prec", fields=fields, s=tk.s, e=tk.e}
    elseif c == LB then
      local ie = byte(src, tk.e - 1) == RB and tk.e - 1 or tk.e
      local toks = lex(tk.s + 1, ie, {ws="\n\r,"})
      local items, rest = {}, false
      for _, it in ipairs(toks) do
        if it.k == "semi" then perr("error", "Unexpected semicolon in list pattern", it.s, it.e)
        elseif it.k == "item" then
          local iv = ttx(it)
          local p
          if iv == ".." then p = {t="prest", s=it.s, e=it.e}
          elseif sub(iv, 1, 3) == "..$" then
            local vp = varpattern(it.s + 2, it.e)
            p = {t="prest", var=vp.var, name=vp.name, s=it.s, e=it.e}
          else p = parse_pattern(it) end
          if p.t == "prest" then
            if rest then perr("error", "`..` can only be used once per list pattern", it.s, it.e) end
            rest = true
          end
          items[#items + 1] = p
        end
      end
      return {t="plist", items=items, s=tk.s, e=tk.e}
    elseif t == "_" then return {t="pany", s=tk.s, e=tk.e} end
    local v = parse_value(tk, ANY)
    if c == LP then
      -- a pattern in parentheses is evaluated at parse time, as a const
      local b, code = constbad(v)
      if b then
        local m = CONSTMSG[code]
        local be = type(b.e) == "number" and b.e or b.e_ or b.s
        perr("error", "Error: "..m[1], b.s, be, m[3], m[2])
      end
    end
    return {t="plit", e=v, s=tk.s, e_=tk.e}
  end

  -- a match block `{ pat => result, ... }`
  local function parse_matchblock(t)
    local s, e = t.s, t.e
    local ie = (e - s >= 2 and byte(src, e - 1) == RC) and e - 1 or e
    local toks0 = lex(s + 1, ie, {ws="\r\n,"})
    local toks = {}
    for _, tk in ipairs(toks0) do if tk.k ~= "comment" and tk.k ~= "eol" and tk.k ~= "semi" then toks[#toks + 1] = tk end end
    local arms, pos = {}, 1
    local function txt(i) return toks[i] and ttx(toks[i]) or "" end
    while pos <= #toks do
      enter()
      local pat = parse_pattern(toks[pos])
      pos = pos + 1
      if pos > #toks then perr("type_mismatch", "Mismatch: expected =>", toks[pos - 1].e, toks[pos - 1].e) leave() break end
      local conn = txt(pos)
      if toks[pos].k == "pipe" then
        local alts = {pat}
        while toks[pos] and toks[pos].k == "pipe" do
          pos = pos + 1
          if pos > #toks then perr("type_mismatch", "Mismatch: expected pattern", toks[pos - 1].e, toks[pos - 1].e) break end
          alts[#alts + 1] = parse_pattern(toks[pos])
          pos = pos + 1
          if pos > #toks then perr("type_mismatch", "Mismatch: expected =>", toks[pos - 1].e, toks[pos - 1].e) break end
        end
        pat = {t="por", alts=alts, s=alts[1].s, e=alts[#alts].e}
        conn = txt(pos)
      end
      local guard
      if conn == "if" then
        local ifend = toks[pos].e
        pos = pos + 1
        local gs = {}
        while pos <= #toks and txt(pos) ~= "=>" do gs[#gs + 1] = toks[pos] pos = pos + 1 end
        if #gs == 0 then perr("error", "Match guard without an expression", ifend, ifend) leave() return garbage(t) end
        guard = parse_math(gs, 1, #gs)
        conn = txt(pos)
      end
      if conn ~= "=>" then
        local p = toks[pos - 1] or toks[pos]
        perr("type_mismatch", "Mismatch: expected =>", p.e, p.e)
      else pos = pos + 1 end
      if pos > #toks then
        local p = toks[pos - 1]
        perr("type_mismatch", "Mismatch: expected match result", p.e, p.e)
        leave()
        break
      end
      local rt = toks[pos]
      local body
      if byte(src, rt.s) == LC then
        local r = parse_multispan({rt}, 1, 1, {k="oneof", alts={BLOCK, EXPR}})
        if r.t == "closure" then body = r
        else body = {t="closure", block=true, body={{t="pipe", elems={(r.t == "expr" or r.t == "cmd") and r or {t="expr", e=r}}}}, s=rt.s, e=rt.e} end
      else
        local r = parse_expression({rt}, 1, 1)
        body = {t="closure", block=true, body={{t="pipe", elems={r}}}, s=rt.s, e=rt.e}
      end
      pos = pos + 1
      leave()
      arms[#arms + 1] = {pat=pat, guard=guard, body=body}
    end
    return {t="matchblock", arms=arms, s=s, e=e}
  end

  -- `{ }`: closure, block, record or match block by its contents and the shape (nu's parse_brace_expr)
  local function parse_brace(t, sh)
    local s, e = t.s, t.e
    local k = sh.k
    local ie = (e - s >= 2 and byte(src, e - 1) == RC) and e - 1 or e
    local toks = L.lex(src, fid, s + 1, ie, {ws="\r\n\t", special=":"})
    local first, second
    for _, tk in ipairs(toks) do
      if tk.k ~= "comment" and tk.k ~= "eol" then if not first then first = tk elseif not second then second = tk break end end
    end
    if not first then
      if k == "closure" then return parse_closure(t, sh)
      elseif k == "block" then return parse_blockexpr(t)
      elseif k == "match-block" then return {t="matchblock", arms={}, s=s, e=e} end
      return {t="rec", pairs={}, s=s, e=e}
    end
    if first.k == "pipe" or first.k == "pipepipe" then
      if k == "block" then return perr("type_mismatch", "Type mismatch: expected block, found closure", s, e) end
      if k == "closure" or k == "any" or k == "oneof" then return parse_closure(t, sh) end
      if k == "match-block" then return parse_matchblock(t) end
      return perr("parse_mismatch", "Expected "..k, s, e)
    end
    if second and second.k == "item" and ttx(second) == ":" and k ~= "block" and k ~= "closure" and k ~= "match-block" then
      return parse_full_cell_path(nil, t)
    end
    if k == "closure" then return parse_closure(t, sh)
    elseif k == "block" then return parse_blockexpr(t)
    elseif k == "match-block" then return parse_matchblock(t)
    elseif k == "record" then return parse_full_cell_path(nil, t) end
    -- `{...$r}`: a record that starts with a spread
    local ft = ttx(first)
    if sub(ft, 1, 3) == "..." and (byte(ft, 4) == DOLLAR or byte(ft, 4) == LC or byte(ft, 4) == LP) then return parse_full_cell_path(nil, t) end
    if sh.nonblock then return perr("parse_mismatch_with_full_string_msg", "Expected non-block value: "..sh.nonblock, s, e) end
    if k == "any" then return parse_closure(t, sh) end
    return perr("parse_mismatch_with_full_string_msg", "Expected "..k, s, e)
  end

  -- a closure `{|params| body}` (nu's parse_closure_expression): a frame for captures
  function parse_closure(t, sh)
    local s, e = t.s, t.e
    local ie = (e - s >= 2 and byte(src, e - 1) == RC) and e - 1 or e
    local toks = L.lex(src, fid, s + 1, ie)
    local frame = {captures={}, seen={}, mutok=rowclosure}
    rowclosure = false
    frames[#frames + 1] = frame
    enter()
    local params
    local bs = s + 1
    local ft
    for _, tk in ipairs(toks) do if tk.k ~= "eol" and tk.k ~= "comment" then ft = tk break end end
    if ft and ft.k == "pipe" then
      local close
      for j, tk in ipairs(toks) do if tk.k == "pipe" and tk ~= ft and tk.s > ft.s then close = tk break end end
      local pe
      if close then pe = close.s bs = close.e else perr("unclosed_delimiter", nil, ft.s, ft.e, "expected `|`", "unclosed") pe = ie bs = ie end
      params = parse_signature(ft.e, pe, false, true)
      -- a command's closure shape with parameters (closure(any, any)) takes at most that many positional ones
      local want = sh and sh.k == "closure" and sh.args and #sh.args > 0 and #sh.args
      if want and params and params.params then
        local np = 0 for _, p in ipairs(params.params) do if not p.rest and not p.flag then np = np + 1 end end
        if np > want then perr("parse_mismatch_with_full_string_msg", "Expected "..want.." closure parameter"..(want > 1 and "s" or ""), ft.s, close and close.e or pe) end
      end
    elseif ft and ft.k == "pipepipe" then
      params = {} bs = ft.e
    end
    local body = parse_block(bs, ie, true)
    leave()
    frames[#frames] = nil
    return {t="closure", block=false, params=params and params.params or nil, sig=params, body=body, captures=frame.captures, s=s, e=e}
  end

  -- string with the external argument's rules: quotes inside a bare word are removed (nu's parse_external_string)
  local function extstring(t)
    local tt = ttx(t)
    local c = byte(tt, 1)
    if c == R and byte(tt, 2) == HASH then return strlit(t) end
    if c == DQ or c == SQ or c == BT then
      local n = strlit(t)
      if n.t == "str" then n.glob = false end
      return n
    end
    if find(tt, "(", 1, true) then return fixinterp(lit(L.bare, fid, t.s, t.e) or garbage(t)) end
    if not find(tt, "[\"'`]") then return {t="str", v=tt, bare=true, glob=find(tt, "[%*%?%[]") ~= nil, s=t.s, e=t.e} end
    -- a bare word with quoted pieces: the pieces join, the quotes go
    local o, i, n = {}, t.s, t.e
    local quoted = false
    while i < n do
      local q = find(src, "[\"'`]", i)
      if not q or q >= n then o[#o + 1] = sub(src, i, n - 1) break end
      if q > i then o[#o + 1] = sub(src, i, q - 1) end
      local qc = byte(src, q)
      local qe = q + 1
      while qe < n do
        local d = byte(src, qe)
        if d == 92 and qc == DQ then qe = qe + 2
        elseif d == qc then break
        else qe = qe + 1 end
      end
      local piece = lit(L.string, fid, q, math.min(qe + 1, n))
      if piece and piece.t == "str" then o[#o + 1] = piece.v else o[#o + 1] = sub(src, q, qe) end
      quoted = true
      i = qe + 1
    end
    return {t="str", v=concat(o), quoted=quoted, s=t.s, e=t.e}
  end

  local function parse_dollar(t, sh)
    local c2 = byte(src, t.s + 1)
    if c2 == DQ or c2 == SQ then return strlit(t) end
    if c2 == 46 and t.e > t.s + 2 and byte(src, t.s + 2) ~= 46 then
      -- `$.a.b`: a cell path value
      local cp = simple_cellpath({s=t.s + 2, e=t.e})
      cp.s = t.s
      return cp
    end
    if find(src, "..", t.s, true) and find(src, "..", t.s, true) < t.e then
      local m = mark()
      local r = lit(L.range, fid, t.s, t.e, anyrange)
      if r then return r end
      reset(m)
    end
    return parse_full_cell_path(nil, t)
  end
  local function parse_paren(t, sh)
    local p = find(src, "..", t.s, true)
    if p and p < t.e then
      local m = mark()
      local r = lit(L.range, fid, t.s, t.e, anyrange)
      if r then return r end
      reset(m)
    end
    if sh.k == "signature" then return parse_signature(t.s + 1, t.e - 1, false) end
    -- text after the closing paren (`(1)(2)`, `(1)a`) makes a bare word with interpolation, as in nu
    local depth, q, k = 0, nil, t.s
    while k < t.e do
      local ch = byte(src, k)
      if q then
        if ch == q then q = nil end
      elseif ch == DQ or ch == SQ or ch == BT then q = ch
      elseif ch == LP then depth = depth + 1
      elseif ch == RP then
        depth = depth - 1
        if depth == 0 then break end
      end
      k = k + 1
    end
    if depth == 0 and k < t.e - 1 and not find(sub(src, k + 1, k + 1), "^[.?!]") then
      return strlit(t)
    end
    return parse_full_cell_path(nil, t)
  end

  -- a value of one span by its shape (nu's parse_value)
  local parse_oneof
  function parse_value(t, sh)
    local s, e = t.s, t.e
    if s >= e then return perr("parse_mismatch", "Incomplete parser", s, e) end
    local k = sh.k
    if k == "oneof" then return parse_oneof({t}, 1, 1, sh.alts, false) end
    local c = byte(src, s)
    if c == MINUS and NEGOK[k] then
      local c2 = byte(src, s + 1)
      local tt = ttx(t)
      if c2 == DOLLAR and #tt > 2 and not find(tt, "..", 1, true) then
        return {t="unop", op="neg", e=parse_dollar({s=s + 1, e=e}, ANY), s=s, e_=e}
      elseif c2 == LP and byte(src, e - 1) == RP then
        return {t="unop", op="neg", e=parse_paren({s=s + 1, e=e}, ANY), s=s, e_=e}
      end
    end
    if c == DOLLAR then return parse_dollar(t, sh)
    elseif c == LP then return parse_paren(t, sh)
    elseif c == LC then return parse_brace(t, sh)
    elseif c == LB then
      if not LISTOK[k] then return perr("parse_mismatch_with_full_string_msg", "Expected "..k, s, e) end
    elseif c == R and byte(src, s + 1) == HASH then return strlit(t) end
    if sh.nonblock == "external-argument" and c ~= LB then
      -- a bare word to a `def --wrapped`: a string as an external gets it (`3`, `true`, `1kb` stay text)
      if c == 126 then return unsupported("a `~` word as an argument of a --wrapped command", s, e) end
      local n = extstring(t)
      -- nu passes a glob value on (an external it reaches expands it); this runtime has no glob values
      if n.t == "str" and n.glob then return unsupported("a glob word as an argument of a --wrapped command", s, e) end
      return n
    end
    local tt = ttx(t)
    local function want(n, what)
      if n == nil then return perr("parse_mismatch", "Expected "..what, s, e) end
      if n == false then return garbage(t) end
      return n
    end
    if k == "number" then return want(lit(L.number, fid, s, e), "number")
    elseif k == "float" then return want(lit(L.float, fid, s, e), "float")
    elseif k == "int" then return want(lit(L.int, fid, s, e), "int")
    elseif k == "duration" then return want(lit(L.duration, fid, s, e), "duration with valid units")
    elseif k == "datetime" then return want(lit(L.date, fid, s, e), "datetime")
    elseif k == "filesize" then return want(lit(L.filesize, fid, s, e), "filesize with valid units")
    elseif k == "range" then return want(lit(L.range, fid, s, e, anyrange), "range")
    elseif (k == "nothing" or k == "any") and tt == "null" then return {t="null", raw=tt, s=s, e=e}
    elseif (k == "bool" or k == "any") and (tt == "true" or tt == "false") then return {t="lit", v=tt == "true", raw=tt, s=s, e=e}
    elseif (k == "path" or k == "directory" or k == "glob" or k == "string") and (tt == "true" or tt == "false" or tt == "null") then
      return perr("parse_mismatch_with_full_string_msg", "Expected "..k, s, e)
    elseif k == "path" or k == "directory" or k == "string" then
      local n = strlit(t)
      if n.t == "str" and k ~= "string" then n.glob = false end
      return n
    elseif k == "glob" then return strlit(t)
    elseif k == "binary" then return want(lit(L.binary, fid, s, e), "binary")
    elseif (k == "signature" or k == "external-signature") and c == LB then return parse_signature(s + 1, (byte(src, e - 1) == RB) and e - 1 or e, k == "external-signature")
    elseif k == "list" and c == LB then return parse_list(t, sh)
    elseif k == "table" and c == LB then return parse_list(t, ANY)
    elseif k == "cell-path" then return simple_cellpath(t)
    elseif k == "block" or k == "closure" or k == "record" then return perr("parse_mismatch", "Expected block, closure or record", s, e)
    elseif k == "external_arg" then return extstring(t)
    elseif k == "any" then
      if c == LB then return parse_full_cell_path(nil, t) end
      local n = lit(L.value, fid, s, e, anyrange)
      if n == false then return garbage(t) end
      if n == nil then return perr("parse_mismatch", "Expected any shape", s, e) end
      return fixinterp(n)
    end
    return perr("parse_mismatch_with_full_string_msg", "Expected "..tostring(k), s, e)
  end

  -- nu's parse_oneof: the first shape that parses without errors, else the best guess or one error
  function parse_oneof(parts, i, j, alts, multi)
    local first = parts[i]
    local c = byte(src, first.s)
    local defer = not (c == DOLLAR or c == LP or c == LC)
    local order = {}
    for _, a in ipairs(alts) do if not (defer and BAREWORD[a.k]) then order[#order + 1] = a end end
    if defer then for _, a in ipairs(alts) do if BAREWORD[a.k] then order[#order + 1] = a end end end
    local best, besterrs, bestoff, propagate, bestnext = nil, nil, 0, false, i
    local nscopes = #scopes
    for _, a in ipairs(order) do
      local m = mark()
      local v, nx
      if multi then v, nx = parse_multispan(parts, i, j, a) else v, nx = parse_value(first, a), i end
      while #scopes > nscopes do leave() end
      if not failed(m) then return v, nx end
      local off = math.huge
      for q = m[1] + 1, #errs do local sp = errs[q].span if sp and sp.s < off then off = sp.s end end
      if off > bestoff then
        local last = errs[#errs]
        local lsp = last.span
        if last.code == PFX.."parse_mismatch" or last.code == PFX.."parse_mismatch_with_full_string_msg" then
          propagate = (a.k == "block" or a.k == "closure" or a.k == "expression") and not (lsp and lsp.s == first.s and lsp.e == first.e)
        else propagate = true end
        bestoff = off
        best = v bestnext = nx
        besterrs = {}
        for q = m[1] + 1, #errs do besterrs[#besterrs + 1] = errs[q] end
      end
      reset(m)
    end
    if best and (bestoff > first.s or propagate) then
      for _, x in ipairs(besterrs) do errs[#errs + 1] = x end
      return best, bestnext
    end
    return perr("parse_mismatch_with_full_string_msg", "Expected one of a list of accepted shapes", first.s, first.e), i
  end

  -- a full cell path: a head (subexpression, list, record, variable or the implicit `$it`) and members
  function parse_full_cell_path(implicit, t)
    local toks = lex(t.s, t.e, {ws="\n\r", special=".?!"})
    if #toks == 0 then return perr("parse_mismatch", "Expected value", t.s, t.e) end
    local head = toks[1]
    local c = byte(src, head.s)
    local base, i
    if implicit then
      base = {t="var", var=implicit, name="it", s=head.s, e=head.s}
      i = 1
      local path = cellpath(toks, 1, false)
      base.path = path
      base.e = t.e
      return base
    elseif c == LP then
      local ie = (head.e - head.s >= 2 and byte(src, head.e - 1) == RP) and head.e - 1 or head.e
      base = {t="sub", body=subbody(head.s + 1, ie), s=head.s, e=head.e}
      i = 2
    elseif c == LB then base = parse_list(head, ANY) i = 2
    elseif c == LC then base = parse_record(head) i = 2
    elseif c == DOLLAR then base = parse_variable(head) i = 2
    else
      return perr("type_mismatch", "Mismatch: expected variable or subexpression", t.s, t.e)
    end
    if i > #toks then return base end
    local path = cellpath(toks, i, true)
    if #path == 0 then return base end
    if base.t == "var" then base.path = path base.e = t.e return base end
    return {t="access", base=base, path=path, s=t.s, e=t.e}
  end

  -- math -------------------------------------------------------------------------------------------------------------
  local function isliteral(s, e)
    for _, f in ipairs{L.number, L.filesize, L.duration, L.date} do
      local ok, r = pcall(f, fid, s, e)
      if not ok or r then return true end
    end
    local ok, r = pcall(L.binary, fid, s, e)
    if not ok or r then return true end
    if find(src, "..", s, true) and find(src, "..", s, true) < e then
      local m = mark()
      local ok2, r2 = pcall(L.range, fid, s, e, anyrange)
      -- a bound that does not parse (`..{a: }`, `..$nope`): no range, so a command name (nu's is_math_expression_like)
      local bad = failed(m)
      reset(m)
      if not ok2 or (r2 and not bad) then return true end
    end
    return false
  end
  local function mathlike(tk)
    local t = ttx(tk)
    if t == "" then return false end
    if t == "true" or t == "false" or t == "null" or t == "not" or t == "if" or t == "match" then return true end
    local c = byte(t, 1)
    if c == R and byte(t, 2) == HASH then return true end
    if c == LP or c == LC or c == LB or c == DOLLAR or c == DQ or c == SQ or c == MINUS then return true end
    return isliteral(tk.s, tk.e)
  end
  local function expand_cp(n, rowvar)
    if n.t == "str" then return parse_full_cell_path(rowvar, n) end
    if n.t == "unop" and n.op == "not" then n.e = expand_cp(n.e, rowvar) end
    return n
  end
  local function asexpr(stmt)
    -- a statement (a keyword call) used as a value
    if stmt.t == "garbage" then return stmt end
    if stmt.t == "cmd" or STMT[stmt.t] or stmt.t == "let" or stmt.t == "assign" or stmt.t == "def" or stmt.t == "for" or stmt.t == "alias" then
      return {t="sub", stmt=true, body={{t="pipe", elems={stmt}}}, s=stmt.s, e=type(stmt.e) == "number" and stmt.e or stmt.e_}
    end
    return stmt
  end
  local function operand(parts, idx, j, rowvar)
    -- `not`s, then one value
    local nots = {}
    while idx <= j and ttx(parts[idx]) == "not" do nots[#nots + 1] = parts[idx].s idx = idx + 1 end
    if #nots > 0 and idx > j then
      local p = parts[j]
      return perr("parse_mismatch", "Expected expression", p.e, p.e), idx
    end
    if #nots == 0 then return parse_value(parts[idx], ANY), idx + 1 end
    -- the negated operand runs to the first operator binding looser than `not` (nu's NOT_PRECEDENCE 55)
    local start, stop = idx, idx + 1
    while stop <= j and (L.BINPREC[ttx(parts[stop])] or 0) > 55 do
      stop = stop + 1
      while stop <= j and ttx(parts[stop]) == "not" do stop = stop + 1 end
      local w = stop <= j and ttx(parts[stop])
      if not w or w == "if" or w == "match" then stop = j + 1 else stop = stop + 1 end
    end
    local v = parse_math(parts, start, stop - 1, rowvar)
    for q = #nots, 1, -1 do v = {t="unop", op="not", e=v, s=nots[q], e_=parts[stop - 1].e} end
    return v, stop
  end
  -- nu's parse_math_expression over parts[i..j]; rowvar: the `$it` of a row condition
  function parse_math(parts, i, j, rowvar)
    local ft = ttx(parts[i])
    if ft == "if" or ft == "match" then
      if j > i then return asexpr(parse_call(parts, i, j)) end
      return perr("parse_mismatch", "Expected expression", parts[i].e, parts[i].e)
    end
    local lhs, idx = operand(parts, i, j, rowvar)
    if idx > j and rowvar then lhs = expand_cp(lhs, rowvar) end
    local vals, ops = {lhs}, {}
    while idx <= j do
      local optk = parts[idx]
      local ot = ttx(optk)
      local op
      if L.BINPREC[ot] then op = ot
      elseif L.BADOPS[ot] then perr("unknown_operator", nil, optk.s, optk.e, L.BADOPS[ot]) op = "+"
      elseif L.ASSIGN[ot] then perr("parse_mismatch", "Expected operator", optk.s, optk.e) op = "+"
      else perr("parse_mismatch", "Expected operator", optk.s, optk.e) op = "+" end
      idx = idx + 1
      if idx > j then
        perr("incomplete_math_expression", nil, optk.s, optk.e)
        vals[#vals + 1] = {t="garbage", s=optk.e, e=optk.e}
        ops[#ops + 1] = {op=op, s=optk.s, e=optk.e}
        break
      end
      local nt = ttx(parts[idx])
      local rhs
      if nt == "if" or nt == "match" then
        rhs = asexpr(parse_call(parts, idx, j))
        idx = j + 1
      else
        rhs, idx = operand(parts, idx, j, rowvar)
      end
      ops[#ops + 1] = {op=op, s=optk.s, e=optk.e}
      vals[#vals + 1] = rhs
    end
    -- precedence: left associative, `**` right associative
    local vs, os = {vals[1]}, {}
    local function reduce()
      local r = table.remove(vs)
      local o = table.remove(os)
      local l = table.remove(vs)
      if rowvar then
        l = expand_cp(l, rowvar)
        if o.op == "and" or o.op == "or" or o.op == "xor" then r = expand_cp(r, rowvar) end
      end
      vs[#vs + 1] = {t="bin", op=o.op, l=l, r=r, s=l.s or o.s, e=r.e or o.e, ops=o.s}
    end
    for q, o in ipairs(ops) do
      local pr = L.BINPREC[o.op]
      while #os > 0 do
        local tp = L.BINPREC[os[#os].op]
        if tp > pr or (tp == pr and o.op ~= "**") then reduce() else break end
      end
      os[#os + 1] = o
      vs[#vs + 1] = vals[q + 1]
    end
    while #os > 0 do reduce() end
    return vs[1]
  end

  -- signatures (nu's parse_signature_helper): params with fresh variables in the current scope ------------------
  -- returns {params = {param...}, sig = usig, io}; for a closure (inclosure) the `|..|` contents
  function parse_signature(s, e, external, inclosure)
    local toks = lex(s, e, {ws="\n\r", special=":=,", mode="sig"})
    local args = {}
    local mode = "arg"
    local pending = {}
    local function addv(name, s_, e_, ty)
      if external then return nil end
      if RESERVED[name] then builtinvar(name, s_, e_) end
      local id = #vars + 1
      vars[id] = {name=name, kind="param", s=s_, e=e_, ty=ty, scope=#scopes, frame=#frames}
      pending[#pending + 1] = {name, id}
      return id
    end
    for ti, tk in ipairs(toks) do
      local lastt = ti == #toks
      if tk.k == "item" or tk.k == "assign" then
        local c = ttx(tk)
        if c == ":" then
          if mode == "arg" and lastt then perr("parse_mismatch", "Expected type", tk.e, tk.e)
          elseif mode == "arg" then mode = "type"
          elseif mode == "aftercomma" or mode == "aftertype" then perr("parse_mismatch", "Expected parameter or flag", tk.s, tk.e)
          else perr("parse_mismatch", "Expected type", tk.s, tk.e) end
        elseif c == "=" then
          if (mode == "arg" or mode == "aftertype") and lastt then perr("parse_mismatch", "Expected default value", tk.e, tk.e)
          elseif mode == "arg" or mode == "aftertype" then mode = "default"
          elseif mode == "type" then perr("parse_mismatch", "Expected type", tk.s, tk.e)
          elseif mode == "aftercomma" then perr("parse_mismatch", "Expected parameter or flag", tk.s, tk.e)
          else perr("parse_mismatch", "Expected default value", tk.s, tk.e) end
        elseif c == "," then
          if mode == "arg" or mode == "aftertype" then mode = "aftercomma"
          elseif mode == "aftercomma" then perr("parse_mismatch", "Expected parameter or flag", tk.s, tk.e)
          elseif mode == "type" then perr("parse_mismatch", "Expected type", tk.s, tk.e)
          else perr("parse_mismatch", "Expected default value", tk.s, tk.e) end
        elseif mode == "arg" or mode == "aftercomma" or mode == "aftertype" then
          if sub(c, 1, 2) == "--" and #c > 2 then
            local long, short = match(c, "^%-%-([^%(]*)%((.*)$")
            if not long then long = sub(c, 3) end
            if long == "help" and not external then perr("error", "The `--help` flag is reserved", tk.s, tk.e, nil, "every command already has `--help`") end
            local vname = long:gsub("%-", "_")
            if not isident(vname) then perr("parse_mismatch", "Expected valid variable name for this long flag", tk.s, tk.e) end
            local id = addv(vname, tk.s, tk.e, "bool")
            local a = {flag=true, long=long, var=id, name=long, s=tk.s, e=tk.e}
            if short then
              if find(short, "(", 1, true) then perr("parse_mismatch", "Expected only one short flag alternative", tk.s, tk.e)
              else
                local sc = match(short, "^%-(.*)%)$")
                if not sc then perr("parse_mismatch", "Expected short flag alternative for the long flag", tk.s, tk.e) sc = short end
                if utf8.len(sc) == 1 then a.short = sc else perr("parse_mismatch", "Expected short flag", tk.s, tk.e) end
              end
            end
            args[#args + 1] = a
            mode = "arg"
          elseif byte(c, 1) == MINUS and #c > 1 then
            local sc = sub(c, 2)
            if (utf8.len(sc) or 2) > 1 then perr("parse_mismatch", "Expected short flag", tk.s, tk.e) end
            local ch = match(sc, "^[%z\1-\127\194-\244][\128-\191]*") or sc
            if not isident(ch) then perr("parse_mismatch", "Expected valid variable name for this short flag", tk.s, tk.e) end
            local id = addv(ch, tk.s, tk.e, "bool")
            args[#args + 1] = {flag=true, long="", short=ch, var=id, name=ch, s=tk.s, e=tk.e}
            mode = "arg"
          elseif sub(c, 1, 2) == "(-" then
            if mode == "aftercomma" then perr("parse_mismatch", "Expected parameter or flag", tk.s, tk.e) end
            local sc = match(c, "^%(%-(.*)%)$")
            if not sc then perr("parse_mismatch", "Expected short flag", tk.s, tk.e) sc = sub(c, 3) end
            if utf8.len(sc) == 1 then
              local la = args[#args]
              if la and la.flag then
                if la.short then perr("parse_mismatch", "Expected one short flag", tk.s, tk.e) else la.short = sc end
              else perr("parse_mismatch", "Expected unknown flag", tk.s, tk.e) end
            else perr("parse_mismatch", "Expected short flag", tk.s, tk.e) end
          elseif byte(c, #c) == 63 then
            local nm = sub(c, 1, -2)
            if not isvariable(nm) then perr("parse_mismatch", "Expected valid variable name for this optional parameter", tk.s, tk.e) end
            nm = byte(nm, 1) == DOLLAR and sub(nm, 2) or nm
            args[#args + 1] = {name=nm, var=addv(nm, tk.s, tk.e), opt=true, shape=ANY, s=tk.s, e=tk.e}
            mode = "arg"
          elseif sub(c, 1, 3) == "..." then
            local nm = sub(c, 4)
            if not isvariable(nm) then perr("parse_mismatch", "Expected valid variable name for this rest parameter", tk.s, tk.e) end
            nm = byte(nm, 1) == DOLLAR and sub(nm, 2) or nm
            args[#args + 1] = {name=nm, var=addv(nm, tk.s, tk.e), rest=true, shape=ANY, s=tk.s, e=tk.e}
            mode = "arg"
          else
            if not isvariable(c) then perr("parse_mismatch", "Expected valid variable name for this parameter", tk.s, tk.e) end
            local nm = byte(c, 1) == DOLLAR and sub(c, 2) or c
            args[#args + 1] = {name=nm, var=addv(nm, tk.s, tk.e), req=true, shape=ANY, s=tk.s, e=tk.e}
            mode = "arg"
          end
        elseif mode == "type" then
          local a = args[#args]
          if a then
            local tt = c
            local at = find(tt, "@", 1, true)
            local sh = typeshape(tk.s, at and tk.s + at - 1 or tk.e)
            if a.flag then
              if sh.k == "bool" then perr("error", "Type annotations are not allowed for boolean switches.", tk.s, tk.e, nil, "Remove the `: bool` type annotation.") end
              a.shape = sh
              a.ty = at and sub(tt, 1, at - 1) or tt
              a.typed = true
            else
              a.shape = sh
              a.ty = at and sub(tt, 1, at - 1) or tt
              a.typed = true
            end
            if a.var then vars[a.var].ty = a.ty end
          end
          mode = "aftertype"
        elseif mode == "default" then
          local a = args[#args]
          if not external and a then
            local dsh = a.shape or ANY
            if a.flag and not a.shape then dsh = ANY end
            local v = parse_value(tk, dsh)
            if a.rest then perr("assignment_mismatch", "Rest parameter was given a default value", v.s or tk.s, v.e or tk.e)
            else
              if not P.isconst(v, vars) then perr("non_constant_default_value", nil, tk.s, tk.e) end
              a.default = v
              if not a.flag then a.req = false end
              -- an untyped parameter takes its default's type (nu: the shape of the default expression)
              local ity
              if not a.typed then
                if v.t == "lit" then ity = type(v.v) == "boolean" and "bool" or (math.type(v.v) == "integer" and "int" or "float")
                elseif v.t == "str" then ity = "string"
                elseif v.t == "dur" then ity = "duration"
                elseif v.t == "fs" then ity = "filesize"
                elseif v.t == "list" then ity = "list<any>"
                elseif v.t == "rec" then ity = "record" end
              end
              if ity then
                a.shape, a.ty, a.typed = S.shape(ity), ity, true
                if a.var then vars[a.var].ty = ity end
              end
              if a.flag and not a.typed then a.shape = ANY a.defaulted = true end
            end
          end
          mode = "arg"
        end
      elseif tk.k == "comment" then
        -- parameter descriptions: each comment line adds a line to the last parameter's
        local a = args[#args]
        if a then
          local d = sub(src, tk.s + 1, tk.e - 1):gsub("^%s+", ""):gsub("%s+$", "")
          a.desc = a.desc and a.desc.."\n"..d or d
        end
      end
    end
    for _, pv in ipairs(pending) do scopes[#scopes].v[pv[1]] = pv[2] end
    -- the signature: order and duplicate checks
    local sig = {positional={}, flags={}, short={}, nreq=0}
    local names, shorts = {}, {}
    local params = {}
    local optseen = false
    for _, a in ipairs(args) do
      if not external then
        if not a.flag then
          if a.name ~= "_" and names[a.name] then perr("duplicate_parameter", nil, a.s, a.e) end
          names[a.name] = true
          if not a.rest and sig.rest then perr("positional_after_rest", nil, a.s, a.e) end
        else
          local nm = a.long ~= "" and a.long:gsub("%-", "_") or a.short
          if names[nm] then perr("duplicate_parameter", nil, a.s, a.e) end
          names[nm] = true
          if a.short then
            if shorts[a.short] then perr("duplicate_parameter", nil, a.s, a.e) end
            shorts[a.short] = true
          end
        end
      end
      if a.flag then
        local fl = {long=a.long ~= "" and a.long or nil, short=a.short, shape=a.typed and a.shape or (a.defaulted and ANY) or nil, required=false}
        if fl.long then sig.flags[fl.long] = fl end
        if fl.short then sig.short[fl.short] = fl end
        local key = fl.long or fl.short
        fl.key = key
        params[#params + 1] = {name=key, var=a.var, flag=true, switch=fl.shape == nil, long=fl.long, short=a.short, ty=a.ty, default=a.default, desc=a.desc, s=a.s, e=a.e}
      elseif a.rest then
        if sig.rest then perr("multiple_rest_params", nil, s, e)
        else
          sig.rest = {name=a.name, shape=a.shape or ANY}
          params[#params + 1] = {name=a.name, var=a.var, rest=true, ty=a.ty, desc=a.desc, s=a.s, e=a.e}
        end
      else
        if a.req then
          if optseen then perr("required_after_optional", nil, s, e) end
          sig.nreq = sig.nreq + 1
        else optseen = true end
        sig.positional[#sig.positional + 1] = {name=a.name, shape=a.shape or ANY, optional=not a.req}
        params[#params + 1] = {name=a.name, var=a.var, opt=not a.req, ty=a.ty, default=a.default, desc=a.desc, s=a.s, e=a.e}
      end
    end
    sig.flags.help = sig.flags.help or {long="help", short="h", key="help"}
    sig.short.h = sig.short.h or sig.flags.help
    return {t="signature", params=params, sig=sig, s=s, e=e}
  end

  -- nu's parse_var_with_opt_type: parts[i..j] (the name and maybe `: type`), a new variable
  local function vardecl(parts, i, j, kind)
    local tk = parts[i]
    local t = ttx(tk)
    if find(t, "[ \"'`]") then return perr("variable_not_valid", nil, tk.s, tk.e), i end
    local name, ty, tyshape
    local ni = i
    if byte(t, #t) == 58 then
      name = sub(t, 1, -2)
      if i + 1 <= j then
        local ts, te = parts[i + 1].s, parts[j].e
        local ttoks = lexsig(ts, te, "", ",")
        local f = ttoks[1]
        tyshape = typeshape(f.s, f.e)
        ty = ttx(f)
        ni = j
      else
        if not isvariable(name) then return perr("parse_mismatch", "Expected valid variable name", tk.s, tk.e), i end
        perr("missing_type", nil, tk.s, tk.e)
      end
    else
      local p = find(t, ":", 1, true)
      if p and p > 1 then
        name = sub(t, 1, p - 1)
        ty = sub(t, p + 1)
        tyshape = typeshape(tk.s + p, tk.e)
      else name = t end
    end
    if not isvariable(name) then return perr("parse_mismatch", "Expected valid variable name", tk.s, tk.e), ni end
    if byte(name, 1) == DOLLAR then name = sub(name, 2) end
    if RESERVED[name] then builtinvar(name, tk.s, tk.e) end
    local id = addvar(name, kind, tk.s, tk.e, ty)
    return {t="vardecl", var=id, name=name, ty=ty, s=tk.s, e=tk.e}, ni
  end

  -- a value of possibly several parts (nu's parse_multispan_value): the node and the index of its last part
  function parse_multispan(parts, i, j, sh)
    local k = sh.k
    if k == "vardecl" then
      local v, ni = vardecl(parts, i, j, "let")
      return v, ni
    elseif k == "condition" then
      return rowcond(parts, i, j), j
    elseif k == "variable" then
      return parse_math(parts, i, j), j
    elseif k == "oneof" then
      return parse_oneof(parts, i, j, sh.alts, true)
    elseif k == "expression" then
      return parse_expression(parts, i, j), j
    elseif k == "signature" or k == "external-signature" then
      return fullsig(parts, i, j, k == "external-signature"), j
    elseif k == "kw" then
      local tk = parts[i]
      if ttx(tk) ~= sh.kw then perr("expected_keyword", nil, tk.s, tk.e) end
      if i + 1 > j then
        perr("keyword_missing_arg", nil, tk.e, tk.e, nil, nil, {["1"] = ttx(tk)})
        return {t="kw", kw=sh.kw, e={t="garbage", s=tk.s, e=tk.e}, s=tk.s, e_=tk.e}, i
      end
      local v, ni = parse_multispan(parts, i + 1, j, sh.of)
      return {t="kw", kw=sh.kw, e=v, s=tk.s, e_=v.e}, ni
    end
    return parse_value(parts[i], sh), i
  end

  -- nu's parse_full_signature: `[params]` with optional `: in -> out` pairs
  function fullsig(parts, i, j, external)
    local n = j - i + 1
    local first = parts[i]
    local function sigof(s, e)
      local t = tx(s, e)
      local c = byte(t, 1)
      if c ~= LB and c ~= LP then perr("parse_mismatch", "Expected [ or (", s, s + 1) return {t="signature", params={}, sig={positional={}, flags={}, short={}, nreq=0}} end
      local closer = c == LB and RB or RP
      local ie = e
      if byte(src, e - 1) == closer and e - s >= 2 then ie = e - 1
      else perr("unclosed_delimiter", nil, s, s + 1, "expected `]`", "unclosed") end
      return parse_signature(s + 1, ie, external)
    end
    if n == 1 or (n == 2 and byte(src, parts[i + 1].s) == LC) then return sigof(first.s, first.e) end
    local sig, iopos
    if byte(src, first.e - 1) == 58 then sig = sigof(first.s, first.e - 1) iopos = i + 1
    elseif ttx(parts[i + 1]) == ":" then sig = sigof(first.s, first.e) iopos = i + 2
    else
      perr("parse_mismatch", "Expected colon (:) before type signature", parts[i + 1].s, parts[j].e)
      sig = sigof(first.s, first.e) iopos = i + 1
    end
    if iopos <= j then
      local s, e = parts[iopos].s, parts[j].e
      if byte(src, s) == LB then s = s + 1 end
      if byte(src, e - 1) == RB then e = e - 1 end
      local toks = lexsig(s, e, "\n\r,", "")
      local io, q = {}, 1
      while q <= #toks do
        local it = typeshape(toks[q].s, toks[q].e)
        local itx = ttx(toks[q])
        q = q + 1
        if q > #toks then perr("parse_mismatch", "Expected arrow (->)", toks[q - 1].e, toks[q - 1].e) break end
        if ttx(toks[q]) ~= "->" then perr("parse_mismatch", "Expected arrow (->)", toks[q].s, toks[q].e) end
        q = q + 1
        if q > #toks then perr("missing_type", nil, toks[q - 1].e, toks[q - 1].e) break end
        typeshape(toks[q].s, toks[q].e)
        io[#io + 1] = {itx, ttx(toks[q])}
        q = q + 1
      end
      sig.io = io
    end
    return sig
  end

  -- nu's parse_row_condition: a closure, or an expression of `$it`
  function rowcond(parts, i, j)
    if i == j and byte(src, parts[i].s) == LC then
      local m = mark()
      rowclosure = true
      local cl = parse_closure(parts[i], ANY)
      if not failed(m) then return cl end
      reset(m)
    end
    enter()
    local id = addvar("it", "param", parts[i].s, parts[i].s)
    local e = parse_math(parts, i, j, id)
    leave()
    if e.t == "var" and e.var ~= id and not e.builtin then return e end
    -- a closure that names `$it` sees the declaration, but nothing sets it: nu's runtime variable_not_found
    if e.t == "closure" then vars[id].kind = "unset" return e end
    return {t="rowcond", e=e, var=id, s=parts[i].s, e_=parts[j].e}
  end

  -- calls ---------------------------------------------------------------------------------------------------------
  local function extarg(tk)
    local t = ttx(tk)
    if sub(t, 1, 3) == "..." and (byte(t, 4) == LB or byte(t, 4) == DOLLAR or byte(t, 4) == LP) then
      return {k="spread", e=parse_value({s=tk.s + 3, e=tk.e}, {k="list", of=ANY})}
    end
    local c = byte(t, 1)
    local e
    if c == DOLLAR then e = parse_dollar(tk, ANY)
    elseif c == LP then e = parse_paren(tk, ANY)
    elseif c == LB then e = parse_list(tk, ANY)
    elseif c == LC then e = parse_brace(tk, ANY)
    else e = extstring(tk) end
    return {k="pos", e=e}
  end
  local function parse_external(parts, i, j, headoff)
    local h = parts[i]
    local hs = h.s + (headoff or 0)
    local hd = {s=hs, e=h.e}
    local ht = tx(hs, h.e)
    local node = {t="cmd", ext=true, args={}, s=parts[i].s, e=parts[j].e}
    local c = byte(ht, 1)
    if c == DOLLAR or c == LP then
      node.nameexpr = parse_expression({hd}, 1, 1)
      if node.nameexpr.t == "expr" then node.nameexpr = node.nameexpr.e end
      node.name = "<dynamic>"
    else
      local n = extstring(hd)
      if n.t == "str" then node.name = n.v
      else node.nameexpr = n node.name = "<dynamic>" end
    end
    for q = i + 1, j do node.args[#node.args + 1] = extarg(parts[q]) end
    return node
  end

  -- calculate_end_span of nu: the last part (exclusive end index) a positional may take
  local function endspan(sig, parts, idx, j, pidx)
    if sig.rest then return j + 1 end
    local npos = #sig.positional
    for q = pidx + 2, npos do
      local p = sig.positional[q]
      if p.shape.k == "kw" then
        for x = idx, j do
          if ttx(parts[x]) == p.shape.kw then
            local between = q - pidx - 2
            if between >= x - idx then return x end
            return x - between
          end
        end
      end
    end
    local remaining = j - idx
    local rempos = math.max(0, sig.nreq - pidx - 1)
    local extra = math.max(0, remaining - rempos)
    return idx + 1 + extra
  end

  -- nu's usage line of a signature, for the help of positional errors
  local function usagetext(name, sig)
    local o = {name}
    for k in pairs(sig.flags) do if k ~= "help" then o[#o + 1] = "{flags}" break end end
    for _, p in ipairs(sig.positional) do o[#o + 1] = p.optional and "("..p.name..")" or "<"..p.name..">" end
    if sig.rest then o[#o + 1] = "...("..sig.rest.name..")" end
    return table.concat(o, " ").." "
  end
  local function usage(name, sig) return "Usage: "..usagetext(name, sig)..". Use `--help` for more information." end

  -- nu's parse_internal_call over parts[i..j]; sig is a usig. Returns args (and whether --help was given)
  function parse_internal_call(name, hs, he, sig, parts, i, j, pos0, wrapped)
    local args = {}
    local pidx = pos0 or 0
    local idx = i
    local endopts = false
    local help = false
    local npos = 0
    local lastend = he
    local spreads = false
    while idx <= j do
      local tk = parts[idx]
      local t = ttx(tk)
      if not endopts and sub(t, 1, 2) == "--" then
        if t == "--" then
          endopts = true
          if wrapped then args[#args + 1] = {k="pos", e={t="str", v="--", bare=true, s=tk.s, e=tk.e}, p="rest"} end
          idx = idx + 1
          goto continue
        end
        local eq = find(t, "=", 3, true)
        local long = eq and sub(t, 3, eq - 1) or sub(t, 3)
        local fl = sig.flags[long]
        if fl then
          if long == "help" then help = true end
          local a = {k="flag", name=fl.key or fl.long, raw=t, s=tk.s, e=tk.e}
          if fl.shape then
            if eq then a.val = parse_value({s=tk.s + eq, e=tk.e}, fl.shape)
            elseif idx < j then idx = idx + 1 a.val = parse_value(parts[idx], fl.shape)
            else perr("missing_flag_param", nil, tk.s, tk.e) end
          elseif eq then
            a.val = parse_value({s=tk.s + eq, e=tk.e}, {k="bool"})
          end
          args[#args + 1] = a
        elseif wrapped then
          local sh = sig.rest and sig.rest.shape or ANY
          args[#args + 1] = {k="pos", e=parse_value(tk, (sh.k == "any" and (byte(t, 3) == DOLLAR or byte(t, 3) == LP)) and STRING or sh), p="rest", s=tk.s}
        else
          perr("unknown_flag", nil, tk.s, tk.e, "Use `--help` to see available flags", "unknown flag", {["0"] = name, ["1"] = long})
        end
        lastend = tk.e
        idx = idx + 1
        goto continue
      end
      if not endopts and byte(t, 1) == MINUS and #t > 1 then
        local found, unmatched = {}, {}
        local m = mark()
        local chars = {}
        for _, cp in utf8.codes(t) do chars[#chars + 1] = utf8.char(cp) end
        local bad = false
        for q = 2, #chars do
          local fl = sig.short[chars[q]]
          if fl then
            if fl.shape and q < #chars then perr("only_last_flag_in_batch_can_take_arg", nil, tk.s + q - 1, tk.s + q) bad = true break end
            found[#found + 1] = fl
          else unmatched[#unmatched + 1] = q end
        end
        local p = sig.positional[pidx + 1] or (sig.rest and {shape=sig.rest.shape})
        local negok = false
        if p then
          local sk = p.shape.k
          if sk == "int" or sk == "number" or sk == "float" then negok = true
          elseif sk == "oneof" then for _, a in ipairs(p.shape.alts) do if a.k == "int" or a.k == "number" or a.k == "float" then negok = true end end end
        end
        if #found == 0 and not bad and negok and tonumber(t) then
          -- a negative number: a positional
        else
          if #unmatched > 0 and not bad then
            if wrapped then
              reset(m)
              local sh = sig.rest and sig.rest.shape or ANY
              if sh == ANY then sh = EXTARG end
              args[#args + 1] = {k="pos", e=parse_value(tk, (sh.k == "any" and (byte(t, 2) == DOLLAR or byte(t, 2) == LP)) and STRING or sh), p="rest"}
              idx = idx + 1
              goto continue
            end
            local q = unmatched[1]
            perr("unknown_flag", nil, tk.s + q - 1, tk.s + q, "Use `--help` to see available flags", "unknown flag", {["0"] = name, ["1"] = "-"..chars[q]})
          end
          for _, fl in ipairs(found) do
            if fl.long == "help" then help = true end
            local a = {k="flag", name=fl.key or fl.long or fl.short, short=fl.short, raw=t, s=tk.s, e=tk.e}
            if fl.shape then
              if idx < j then idx = idx + 1 a.val = parse_value(parts[idx], fl.shape)
              else perr("missing_flag_param", nil, tk.s, tk.e) end
            end
            args[#args + 1] = a
          end
          lastend = parts[idx].e
          idx = idx + 1
          goto continue
        end
      end
      do
        -- spreads
        if sub(t, 1, 3) == "..." and (byte(t, 4) == LB or byte(t, 4) == DOLLAR or byte(t, 4) == LP or byte(t, 4) == LC) then
          local c4 = byte(t, 4)
          local canrest = sig.rest ~= nil or wrapped
          -- a record spread gives flags: a record literal, or any value but a list where there is no rest
          local hasflags = false
          for k in pairs(sig.flags) do if k ~= "help" then hasflags = true break end end
          if hasflags and (c4 == LC or (c4 ~= LB and not canrest)) then
            args[#args + 1] = {k="fspread", e=parse_value({s=tk.s + 3, e=tk.e}, ANY), s=tk.s, e_=tk.e}
          elseif c4 == LC then
            perr("unexpected_spread_arg", nil, tk.s, tk.e)
          elseif not canrest then
            perr("unexpected_spread_arg", nil, tk.s, tk.e)
          elseif pidx < sig.nreq then
            perr("missing_positional", nil, tk.s, tk.s, usage(name, sig), "missing "..sig.positional[pidx + 1].name)
          else
            local rsh = sig.rest and sig.rest.shape or ANY
            local v = c4 == LB and parse_value({s=tk.s + 3, e=tk.e}, {k="list", of=rsh}) or parse_value({s=tk.s + 3, e=tk.e}, ANY)
            args[#args + 1] = {k="spread", e=v, s=tk.s, e_=tk.e}
            spreads = true
            pidx = #sig.positional
          end
          lastend = tk.e
          idx = idx + 1
          goto continue
        end
        local p = sig.positional[pidx + 1]
        local isrest = false
        if not p and sig.rest then p = sig.rest isrest = true end
        if p then
          local endx = endspan(sig, parts, idx, j, pidx)
          if endx == idx then
            local prev = idx > i and parts[idx - 1].e or he
            perr("missing_positional", nil, prev, tk.s, usage(name, sig), "missing "..p.name)
            pidx = pidx + 1
            goto continue
          end
          local v, ni = parse_multispan(parts, idx, endx - 1, (isrest and wrapped and p.shape == ANY) and EXTARG or p.shape)
          args[#args + 1] = {k="pos", e=v, p=isrest and "rest" or pidx + 1, s=tk.s, pe=parts[ni] and parts[ni].e or tk.e}
          npos = npos + 1
          if not isrest then pidx = pidx + 1 end
          lastend = parts[ni] and parts[ni].e or tk.e
          idx = ni + 1
        elseif wrapped then
          args[#args + 1] = {k="pos", e=parse_value(tk, (byte(t, 1) == MINUS and (byte(t, 2) == DOLLAR or byte(t, 2) == LP)) and STRING or EXTARG), p="rest"}
          idx = idx + 1
        else
          perr("extra_positional", nil, tk.s, tk.e, "Usage: "..usagetext(name, sig), "extra positional argument")
          idx = idx + 1
        end
      end
      ::continue::
    end
    -- check_call
    if not help then
      local have = 0
      for _, a in ipairs(args) do if a.k == "pos" and a.p ~= "rest" then have = have + 1 end end
      have = have + (pos0 or 0)
      if have < sig.nreq and not spreads then
        local last
        for _, a in ipairs(args) do if a.k == "pos" then last = a end end
        local off = last and (last.pe or he) or he
        perr("missing_positional", nil, off, off, usage(name, sig), "missing "..(sig.positional[have + 1] and sig.positional[have + 1].name or "argument"))
      elseif not spreads then
        for long, fl in pairs(sig.flags) do
          if fl.required then
            local got = false
            for _, a in ipairs(args) do if a.k == "flag" and a.name == (fl.key or long) then got = true end end
            if not got then perr("missing_required_flag", nil, hs, he) break end
          end
        end
      end
    end
    return args, help
  end

  -- statements from keyword calls ----------------------------------------------------------------------------------
  local function argpos(args, n)
    for _, a in ipairs(args) do if a.k == "pos" and a.p == n then return a.e end end
  end
  local function asblock(v)
    if not v then return nil end
    if v.t == "closure" then return v end
    if v.t == "garbage" then return v end
    local el = v
    if not (v.t == "expr" or v.t == "cmd" or STMT[v.t] or v.t == "let" or v.t == "assign" or v.t == "for" or v.t == "def") then el = {t="expr", e=v} end
    return {t="closure", block=true, body={{t="pipe", elems={el}}}, s=v.s, e=v.e}
  end
  local function kwstmt(name, args, s, e)
    if name == "if" then
      local els = argpos(args, 3)
      return {t="if", cond=argpos(args, 1), thn=argpos(args, 2), els=els and asblock(els.e), s=s, e=e}
    elseif name == "while" then return {t="while", cond=argpos(args, 1), body=argpos(args, 2), s=s, e=e}
    elseif name == "loop" then return {t="loop", body=argpos(args, 1), s=s, e=e}
    elseif name == "try" then
      local n = {t="try", body=argpos(args, 1), s=s, e=e}
      for q = 2, 3 do
        local a = argpos(args, q)
        if a and a.t == "kw" then
          -- nu compiles `catch` then `finally`, each once: another order is an invalid call
          if (a.kw == "catch" and (q == 3 or n.catch)) or (a.kw ~= "catch" and n.finally) then n.badcall = true end
          if a.kw == "catch" then n.catch = a.e else n.finally = a.e end
        end
      end
      return n
    elseif name == "match" then
      local mb = argpos(args, 2)
      return {t="match", subject=argpos(args, 1), arms=mb and mb.arms or {}, s=s, e=e}
    elseif name == "return" then return {t="return", e=argpos(args, 1), s=s, e_=e}
    elseif name == "break" then return {t="break", s=s, e=e}
    elseif name == "continue" then return {t="continue", s=s, e=e}
    end
  end

  -- an alias's target: its args, then this call's (no text splicing)
  local function callalias(did, parts, i, j, hs, he, ncw)
    local d = decls[did]
    local tg = d.target
    local node = {t="cmd", name=tg.name, decl=tg.decl, sig=tg.sig, ext=tg.ext, nameexpr=tg.nameexpr, fallback=tg.fallback,
      alias=did, args={}, s=parts[i].s, e=parts[j].e}
    for _, a in ipairs(tg.args) do node.args[#node.args + 1] = a end
    if tg.ext then
      for q = i + ncw, j do node.args[#node.args + 1] = extarg(parts[q]) end
      return node
    end
    local sig = tg.decl and decls[tg.decl].sig or tg.sig
    local n0 = 0
    for _, a in ipairs(tg.args) do if a.k == "pos" and a.p ~= "rest" then n0 = n0 + 1 end end
    local more, help = parse_internal_call(tg.name, hs, he, sig, parts, i + ncw, j, n0, tg.decl and decls[tg.decl].wrapped)
    for _, a in ipairs(more) do node.args[#node.args + 1] = a end
    node.help = help or tg.help
    return node
  end

  -- the longest declared name from parts[i..] (nu's find_longest_decl): name, word count, did or sig
  local function longest(parts, i, j, prefix)
    local words = {}
    local name = prefix or ""
    local ends = {}
    for q = i, j do
      local w = ttx(parts[q])
      if #ends > 0 and #name + 1 + #w > 64 then break end
      name = name == "" and w or name.." "..w
      ends[#ends + 1] = name
    end
    for n = #ends, 1, -1 do
      local did, sig = lookup(ends[n])
      if did or sig then return ends[n], n, did, sig end
    end
  end

  -- nu's parse_call over parts[i..j]
  function parse_call(parts, i, j)
    local h = parts[i]
    local ht = ttx(h)
    local c = byte(ht, 1)
    local s, e = parts[i].s, parts[j].e
    if c == CARET then return parse_external(parts, i, j, 1) end
    if c == PCT then
      -- `%name`: nu's built-in of that name, past any def or alias of the user's
      local name, nw
      if byte(ht, 2) == DOLLAR then
        local id = findvar(sub(ht, 3))
        name = id and vars[id].strval
        if not name then return unsupported("the `%` sigil with a variable that is not a string constant", h.s, h.e) end
        nw = 1
        if not bsig(name) then name = nil end
      elseif byte(ht, 2) == LP or #ht == 1 then
        return unsupported("the `%` sigil with a computed name", h.s, h.e)
      else
        local words = {sub(ht, 2)}
        for q = i + 1, j do words[#words + 1] = ttx(parts[q]) end
        name, nw = S.longest(words)
      end
      if not name or not bsig(name) or bsig(name).kind == "keyword" then
        perr("error", "percent sigil requires a built-in command", h.s + 1, h.e,
          "remove `%` to use normal resolution, or use `^` to run an external command explicitly", "unknown built-in command")
        return garbage({s=s, e=e})
      end
      return resolved(name, nil, bsig(name), parts, i, j, nw, s, e)
    end
    local name, nw, did, sig = longest(parts, i, j)
    if name then
      if i < j and ttx(parts[i + 1]) == "=" then return perr("unknown_state", "Incomplete statement", s, e) end
      local hs, he = parts[i].s, parts[i + nw - 1].e
      if did and decls[did].kind == "alias" then
        local d = decls[did]
        -- subcommands of an aliased command: `alias s = str; s trim`
        if d.target and not d.target.ext and i + nw <= j then
          local n2, nw2, did2, sig2 = longest(parts, i + nw, j, d.target.name)
          if n2 and nw2 >= 1 and #d.target.args == 0 then
            local base = d.target.name
            if n2 ~= base then
              return resolved(n2, did2, sig2, parts, i, j, nw + nw2, s, e)
            end
          end
        end
        if d.target then return callalias(did, parts, i, j, hs, he, nw) end
        if d.kwparts then
          if d.kwfid ~= fid then return unsupported("an alias of '"..ttx(d.kwparts[1]).."' from another file", hs, he) end
          local cp = {}
          for _, t in ipairs(d.kwparts) do cp[#cp + 1] = t end
          for q = i + nw, j do cp[#cp + 1] = parts[q] end
          if d.kwstmt then return parse_call(cp, 1, #cp) end
          return modcall("overlay", cp, 1, #cp)
        end
        return garbage({s=s, e=e})
      end
      return resolved(name, did, sig, parts, i, j, nw, s, e)
    end
    -- not a declared name: a range, or an external (also when a bound does not parse: `..{a: }`, as in nu)
    if sub(ht, 1, 2) == ".." then
      local m = mark()
      local r = lit(L.range, fid, h.s, h.e, anyrange)
      if r and not failed(m) then return {t="expr", e=r, s=s, e_=e} end
      reset(m)
    end
    -- `@name` past a pipe is an external, as in nu (at the start it is an attribute)
    if c == AT then return parse_external(parts, i, j) end
    if c == DQ or c == SQ or c == BT or c == DOLLAR or c == LP then return parse_external(parts, i, j) end
    local fw = ht
    if find(fw, "[<>]") then return unsupported("redirection or operator '"..fw.."' in command position", h.s, h.e) end
    local lw = fw:lower()
    if match(lw, "^[+-]?inf$") or match(lw, "^[+-]?infinity$") or match(lw, "^[+-]?nan$") then return unsupported("float literal '"..fw.."'", h.s, h.e) end
    -- any other word is an external, as in nu (`!true`, `1+2`, `ñame`, a no-break space inside a word)
    local node = parse_external(parts, i, j)
    if S.FALLBACK[fw] then node.fallback = fw end
    return node
  end

  -- a call of a resolved name: user decl, keyword or builtin
  function resolved(name, did, sig, parts, i, j, nw, s, e)
    local hs, he = parts[i].s, parts[i + nw - 1].e
    if did then
      local d = decls[did]
      local args, help = parse_internal_call(name, hs, he, d.sig, parts, i + nw, j, 0, d.wrapped)
      if d.deprecated and (d.depevery or not d.warned) then d.warned = true warns[#warns + 1] = E.err(PFX.."deprecated", "Command deprecated.", span(hs, he), d.dephelp or false, name.." is deprecated and will be removed in a future release.") end
      if d.kind == "extern" then
        -- a known external: its arguments by the extern's signature, run as the external
        local node = {t="cmd", name=name, ext=true, args={}, s=s, e=e}
        for _, a in ipairs(args) do
          if a.k == "flag" then
            node.args[#node.args + 1] = {k="pos", e={t="str", v=a.raw, bare=true, s=a.s, e=a.e}}
            if a.val then node.args[#node.args + 1] = {k="pos", e=a.val} end
          else node.args[#node.args + 1] = a end
        end
        return node
      end
      return {t="cmd", name=name, decl=did, args=args, help=help, s=s, e=e}
    end
    if name == "run" or name == "overlay list" then return modcall(name, parts, i, j) end
    if sig.kind == "keyword" then
      if MODWORDS[name] then
        return unsupported("module system ("..name..")", hs, he)
      end
      if STMT[name] or name == "where" then
        local args, help = parse_internal_call(name, hs, he, sig, parts, i + nw, j, 0)
        if not help and STMT[name] then return kwstmt(name, args, s, e) end
        return {t="cmd", name=name, sig=sig, args=args, help=help, s=s, e=e}
      end
      if name == "for" or name == "let" or name == "mut" or name == "const" or name == "def" or name == "extern" or name == "alias" then
        -- in a pipeline or expression: nu's BuiltinCommandInPipeline was raised by the caller
        local args = parse_internal_call(name, hs, he, sig, parts, i + nw, j, 0)
        return {t="garbage", s=s, e=e}
      end
      if not specs[name] then
        local args = parse_internal_call(name, hs, he, sig, parts, i + nw, j, 0)
        return unsupported("keyword '"..name.."'", hs, he)
      end
    end
    local args, help = parse_internal_call(name, hs, he, sig, parts, i + nw, j, 0)
    for _, w in ipairs(S.deprecations(sig, args)) do
      local key = name..(w.flag and " --"..w.flag.name or "")
      if not warnedb[key] then warnedb[key] = true warns[#warns + 1] = E.err(PFX.."deprecated", w.title, w.flag and span(w.flag.s, w.flag.e) or span(hs, he), w.help or false, w.label) end
    end
    local node = {t="cmd", name=name, sig=sig, args=args, help=help, s=s, e=e}
    if name == "open" then
      for _, id in ipairs(visible()) do
        local d = decls[id]
        if d.kind == "def" and d.name:match("^from ") then
          node.converters = node.converters or {}
          node.converters[#node.converters + 1] = id
        end
      end
    end
    if HELPCMDS[name] then
      -- help and scope see the commands and aliases declared where they are called
      node.visible = visible()
      if name == "help" and #args > 0 and not help then
        local words, lit = {}, true
        for _, a in ipairs(args) do if a.k == "pos" and a.e.t == "str" then words[#words + 1] = a.e.v else lit = false end end
        local hn = table.concat(words, " ")
        if lit and not finddecl(hn) and not S.get(hn) then
          perr("not_found", "Not found.", args[1].e.s, args[#args].e.e, nil, "did not find anything under this name")
        end
      end
    end
    if not specs[name] and #args == 0 and helponly(name) then
      -- a command of subcommands alone (`math`, `str`) shows its help, as in nu
      node.help = true
      return node
    end
    if not specs[name] then
      -- the runtime names some argument values as subcommands (`encode utf8`)
      local a1 = args[1]
      if a1 and a1.k == "pos" and a1.e.t == "str" and specs[name.." "..a1.e.v] then
        node.rtname = name.." "..a1.e.v
        table.remove(args, 1)
        return node
      end
      local fw = match(name, "^[^ ]+")
      if S.FALLBACK[fw] then
        -- a POSIX tool nu also has: the external while the runtime lacks it
        local x = parse_external(parts, i, j)
        x.fallback = fw
        return x
      end
      return unsupported("nushell command '"..name.."' (a nu 0.117 built-in that this nu does not implement yet; run the script with the real nu)", hs, he)
    end
    return node
  end

  -- let / mut / const (nu's parse_let): parts[i..j], the head at i
  local function parse_let(parts, i, j, kind)
    local s, e = parts[i].s, parts[j].e
    local eqi
    if j - i + 1 >= 4 then
      for q = i + 2, j - 1 do if ttx(parts[q]) == "=" and parts[q].k == "assign" then eqi = q break end end
    end
    if eqi then
      -- the value first: the new variable is not visible in it
      local rs, re = parts[eqi + 1].s, parts[j].e
      local body = parse_block(rs, re)
      local rhs = body[1] or {t="pipe", elems={}}
      if #body > 1 then perr("extra_tokens", "Extra tokens in code.", body[2].s or rs, re) end
      local lv, ni = vardecl(parts, i + 1, eqi - 1, kind)
      if ni + 1 < eqi then perr("extra_tokens", "Extra tokens in code.", parts[ni + 1].s, parts[ni + 1].e) end
      if lv.t ~= "vardecl" then return lv end
      -- a string constant in a variable that cannot change: `%$cmd` names a built-in with it
      local el1 = #rhs.elems == 1 and rhs.elems[1]
      if kind ~= "mut" and el1 and el1.t == "expr" and el1.e.t == "str" and vars[lv.var] then vars[lv.var].strval = el1.e.v end
      return {t="let", kind=kind, var=lv.var, name=lv.name, ty=lv.ty, rhs=rhs, s=s, e=e}
    end
    local sig = bsig(kind)
    local args = parse_internal_call(kind, parts[i].s, parts[i].e, sig, parts, i + 1, j, 0)
    local lv = argpos(args, 1)
    if not lv or lv.t ~= "vardecl" then return lv or {t="garbage", s=s, e=e} end
    local iv = argpos(args, 2)
    if kind ~= "let" and not iv then return {t="garbage", s=s, e=e} end
    if iv and iv.t == "kw" then
      return {t="let", kind=kind, var=lv.var, name=lv.name, ty=lv.ty, rhs={t="pipe", elems={{t="expr", e=iv.e}}}, s=s, e=e}
    end
    -- `let x` alone: the input
    return {t="let", kind=kind, var=lv.var, name=lv.name, ty=lv.ty, s=s, e=e}
  end
  -- nu's parse-time evaluation of a const's value: the first variable or command it cannot evaluate
  function constbad(n)
    if type(n) ~= "table" then return end
    local t = n.t
    if t == "closure" and not n.block then return n, "not_a_constant" end
    if t == "var" then
      if n.builtin == "nu" then return end
      if n.builtin or not (vars[n.var] and vars[n.var].kind == "const") then return n, "not_a_constant" end
    end
    if t == "cmd" then
      if n.decl or n.ext or not (n.sig and S.get(n.name) and S.get(n.name).const) then return n, "not_a_const_command" end
    end
    for k, v in pairs(n) do
      if type(v) == "table" and k ~= "sig" and k ~= "path" then
        local b, c = constbad(v)
        if b then return b, c end
      end
    end
  end
  CONSTMSG = {not_a_constant={"Not a constant.", "Value is not a parse-time constant",
    "Only a subset of expressions are allowed constants during parsing. Try using the 'const' command or typing the value literally."},
    not_a_const_command={"Not a const command.", "This command cannot run at parse time.", "Only a subset of builtin commands can run at parse time."}}
  local parse_let0 = parse_let
  function parse_let(parts, i, j, kind)
    local n = parse_let0(parts, i, j, kind)
    if kind == "const" and n.t == "let" and n.var then vars[n.var].letnode = n end
    if kind == "const" and n.t == "let" and n.rhs then
      local b, code = constbad(n.rhs)
      if b then
        local m = CONSTMSG[code]
        local be = type(b.e) == "number" and b.e or b.e_ or b.s
        perr("error", "Error: "..m[1], b.s, be, m[3], "Encountered error during parse-time evaluation")
      end
    end
    return n
  end

  -- for (nu's parse_for): the variable is visible in the block only
  local function parse_for(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    enter()
    local sig = bsig("for")
    local args = parse_internal_call("for", parts[i].s, parts[i].e, sig, parts, i + 1, j, 0)
    leave()
    local v = argpos(args, 1)
    local it = argpos(args, 2)
    local body = argpos(args, 3)
    if not v or v.t ~= "vardecl" or not it or not body then return {t="garbage", s=s, e=e} end
    vars[v.var].kind = "loop"
    return {t="for", var=v.var, name=v.name, iter=it.t == "kw" and it.e or it, body=body, s=s, e=e}
  end

  -- def: name, flags, signature and body; the decl was predeclared
  local function defparts(parts, i, j)
    -- the head words, then the flags and positionals: name, signature parts, body
    local flags, pos = {}, {}
    for q = i, j do
      local t = ttx(parts[q])
      if byte(t, 1) == MINUS and #pos == 0 then flags[#flags + 1] = parts[q] else pos[#pos + 1] = q end
    end
    return flags, pos
  end
  -- a def's doc comment lines to its description and extra description (nu's build_desc): the spaces after the
  -- first line's `#` are dropped from every line, at most as many; the text is trimmed and split at a blank line
  local function builddesc(cmts)
    local o, nsp = {}, nil
    for k, t in ipairs(cmts) do
      local line = sub(src, t.s, t.e - 1):gsub("\r$", "")
      local pos = 2
      if k == 1 then
        while byte(line, pos) == 32 do pos = pos + 1 end
        nsp = pos - 1
      else
        while pos <= nsp and byte(line, pos) == 32 do pos = pos + 1 end
      end
      o[#o + 1] = sub(line, pos).."\n"
    end
    local text = table.concat(o):gsub("^%s+", ""):gsub("%s+$", "")
    local a, b = find(text, "\n\n", 1, true)
    if a then return sub(text, 1, a - 1), sub(text, b + 1) end
    return text, ""
  end
  -- the doc of a def: its comments and the attributes @example, @category and @search-terms before parts[i]
  local function defdoc(c, parts, i)
    local doc = {d="", x="", ex={}, terms={}}
    if c and c.doc then doc.d, doc.x = builddesc(c.doc) end
    local q = 1
    while q < i do
      local t = ttx(parts[q])
      local a = q + 1
      while a < i and byte(ttx(parts[a]), 1) ~= AT do a = a + 1 end
      local function str(k) local v = k < a and parse_value(parts[k], STRING) return v and v.t == "str" and v.v or nil end
      if t == "@example" then
        local bt = parts[q + 2]
        local ex = {d=str(q + 1) or ""}
        if bt and q + 2 < a and byte(src, bt.s) == LC then ex.code = sub(src, bt.s + 1, bt.e - 2):gsub("^%s+", ""):gsub("%s+$", "") end
        for k = q + 3, a - 2 do if ttx(parts[k]) == "--result" then ex.result = parse_value(parts[k + 1], ANY) end end
        doc.ex[#doc.ex + 1] = ex
      elseif t == "@category" then doc.cat = str(q + 1)
      elseif t == "@search-terms" then for k = q + 1, a - 1 do doc.terms[#doc.terms + 1] = str(k) end
      end
      q = a
    end
    return doc
  end
  local function parse_def(parts, i, j, attrs, kind, c)
    local s, e = parts[i].s, parts[j].e
    local flags, pos = defparts(parts, i + 1, j)
    local env, wrapped = false, false
    for _, f in ipairs(flags) do
      local t = ttx(f)
      if kind == "def" and t == "--env" then env = true
      elseif kind == "def" and t == "--wrapped" then wrapped = true
      elseif kind == "extern" and t == "--strict" then
      else perr("unknown_flag", nil, f.s, f.e, "Use `--help` to see available flags", "unknown flag", {["0"] = kind, ["1"] = (gsub(t, "^%-%-?", ""))}) end
    end
    if #pos == 0 then return perr("missing_positional", nil, parts[i].e, parts[i].e, nil, "missing name", {usage = kind.." <name> <params> <block>"}) end
    local nt = parts[pos[1]]
    local ntx = ttx(nt)
    if find(ntx, "[%[%(]") and not match(ntx, "^[\"'`]") then
      return perr("error", "no space between name and parameters", nt.s, nt.e)
    end
    if byte(ntx, 1) == DOLLAR then
      -- the name is not a constant string (`def $name`)
      return perr("unknown_state", "Unknown state.", nt.s, nt.e, nil, "Could not get string from string expression")
    end
    local nmn = lit(L.string, fid, nt.s, nt.e)
    if not nmn then return garbage({s=s, e=e}) end
    local name = nmn.v
    if #pos < 2 then return perr("missing_positional", nil, nt.e, nt.e, nil, "missing params", {usage = kind.." <name> <params> <block>"}) end
    local did = predecl[nt.s]
    -- the def takes its name here again: a later import of the same name was shadowed until now
    if did then bindcmd(name, did) end
    if kind == "extern" then
      local sg = fullsig(parts, pos[2], pos[#pos], true)
      if did then decls[did].sig = sg.sig decls[did].sig.unknown = true end
      return {t="extern", decl=did, name=name, s=s, e=e}
    end
    if #pos < 3 then return perr("missing_positional", nil, parts[pos[#pos]].e, parts[pos[#pos]].e, nil, "missing block", {usage = kind.." <name> <params> <block>"}) end
    local bt = parts[pos[#pos]]
    if byte(src, bt.s) ~= LC then
      return perr("parse_mismatch", "Expected block, closure or record", bt.s, bt.e)
    end
    local frame = {captures={}, seen={}}
    frames[#frames + 1] = frame
    enter()
    local sg = fullsig(parts, pos[2], pos[#pos - 1], false)
    if did then
      local d = decls[did]
      d.sig = sg.sig d.params = sg.params d.env = env d.wrapped = wrapped
      d.sig.unknown = wrapped
    end
    local ie = (bt.e - bt.s >= 2 and byte(src, bt.e - 1) == RC) and bt.e - 1 or bt.e
    local bodytoks = L.lex(src, fid, bt.s + 1, ie)
    local ft
    for _, tk in ipairs(bodytoks) do if tk.k ~= "eol" and tk.k ~= "comment" then ft = tk break end end
    local body
    if ft and (ft.k == "pipe" or ft.k == "pipepipe") then
      body = parse_closure(bt, CLOSURE0)
    else
      body = {t="closure", block=true, body=parse_block(bt.s + 1, ie, true), s=bt.s, e=bt.e}
    end
    leave()
    frames[#frames] = nil
    local wrappedok = true
    if wrapped and not sg.sig.rest then
      perr("missing_positional", "Missing required positional argument: rest", sg.e or bt.s, sg.e or bt.s)
      wrappedok = false
    end
    local node = {t="def", decl=did, name=name, params=sg.params, body=body, env=env, wrapped=wrapped, io=sg.io,
      captures=frame.captures, nomain=nomain > 0 or nil, s=s, e=e}
    if did then decls[did].node = node decls[did].doc = defdoc(c, parts, i) end
    return node
  end

  -- predeclare the defs and externs of a block (nu's parse_def_predecl)
  local function predeclare(block)
    -- the names this block declares (a sourced file is a block of its own: it may define a name again)
    local seen = {}
    for _, pl in ipairs(block) do
      if #pl.cmds == 1 then
        local c = pl.cmds[1]
        local parts = c.parts
        local i = (c.attrend or 0) + 1
        local h = parts[i] and ttx(parts[i])
        if h == "export" and parts[i + 1] then i = i + 1 h = ttx(parts[i]) end
        if (h == "def" or h == "extern") and parts[i + 1] then
          local flags, pos = defparts(parts, i + 1, #parts)
          if pos[1] then
            local nt = parts[pos[1]]
            local ntx = ttx(nt)
            local ok, nn = pcall(L.string, fid, nt.s, nt.e)
            if ok and nn and nn.t == "str" and not find(ntx, "^[^\"'`]*[%[%(]") then
              local name = nn.v
              if find(name, "^[%^%%#]") or find(name, "^%-") then
                perr("variable_not_valid", nil, nt.s, nt.e)
              elseif S.get(name) and S.get(name).kind == "keyword" and not match(name, " ") then
                perr("name_is_keyword", "Can't use parser keyword `"..name.."` as command name.", nt.s, nt.e,
                  "Parser keywords cannot be shadowed (including via module exports and `use *`). Choose a different command name so language constructs keep working.",
                  "'"..name.."' is a parser keyword")
              else
                if seen[name] then perr("duplicate_command_def", nil, nt.s, nt.e) end
                seen[name] = true
                -- the signature, errors dropped (the def parses it again)
                local sig = {positional={}, flags={help={long="help", short="h", key="help"}}, short={}, nreq=0}
                if pos[2] then
                  local m = mark()
                  local nv = #vars
                  enter()
                  local sg = fullsig(parts, pos[2], (h == "def" and #pos >= 3) and pos[#pos - 1] or pos[2], h == "extern")
                  leave()
                  reset(m)
                  if sg and sg.sig then sig = sg.sig end
                end
                local wrapped = false
                for _, f in ipairs(flags) do if ttx(f) == "--wrapped" then wrapped = true end end
                sig.unknown = wrapped or h == "extern"
                local d = {kind=h, sig=sig, wrapped=wrapped or h == "extern"}
                for a = 1, (c.attrend or 0) do
                  if ttx(parts[a]) == "@deprecated" then
                    d.deprecated = true
                    local hp = parts[a + 1]
                    if hp and a + 1 <= c.attrend and (byte(ttx(hp), 1) == DQ or byte(ttx(hp), 1) == SQ) then d.dephelp = sub(ttx(hp), 2, -2) end
                    for b = a + 1, c.attrend - 1 do if ttx(parts[b]) == "--report" and ttx(parts[b + 1]) == "every" then d.depevery = true end end
                  end
                end
                predecl[nt.s] = adddecl(name, d)
              end
            end
          end
        end
      end
    end
  end

  -- alias (nu's parse_alias)
  local function parse_alias(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    local n = j - i + 1
    if n == 1 then return perr("unknown_state", "Unknown state.", parts[i].s, parts[i].e, nil, "Missing positional after call check") end
    if n < 4 then
      if ttx(parts[i + 1]) == "=" then return perr("assignment_mismatch", "alias missing name", parts[i + 1].s, parts[i + 1].e) end
      if n == 2 and find(ttx(parts[i + 1]), "=", 1, true) then return perr("incorrect_value", "Incorrect value.", parts[i + 1].s, parts[i + 1].e) end
      if n == 3 and ttx(parts[i + 2]) ~= "=" then return perr("assignment_mismatch", "alias missing sign", parts[i + 2].s, parts[i + 2].e) end
      return perr("incorrect_value", "Incomplete alias", s, e)
    end
    if ttx(parts[i + 2]) ~= "=" then return perr("assignment_mismatch", "alias missing sign", parts[i + 2].s, parts[i + 2].e) end
    local nt = parts[i + 1]
    local nn = lit(L.string, fid, nt.s, nt.e)
    if not nn then return garbage({s=s, e=e}) end
    local name = nn.v
    if S.get(name) and S.get(name).kind == "keyword" and not match(name, " ") then
      return perr("name_is_keyword", "Can't use parser keyword `"..name.."` as alias name.", nt.s, nt.e,
        "Parser keywords cannot be shadowed (including via module exports and `use *`). Choose a different alias name so language constructs keep working.",
        "'"..name.."' is a parser keyword")
    end
    if find(name, "^[%^%%#]") or find(name, "[%s]") and not match(name, "^%S+ %S+") or mathlike(nt) and not match(ttx(nt), "^[\"']") then
      return perr("variable_not_valid", nil, nt.s, nt.e)
    end
    local rs = i + 3
    local rt = ttx(parts[rs])
    for q = rs, j do
      local tk = parts[q]
      if tk.k == "pipe" then return perr("cant_alias_expression", nil, tk.s, tk.e, nil, "pipeline") end
      if tk.k == "redir" then return perr("cant_alias_expression", nil, tk.s, tk.e, nil, "redirection") end
    end
    local wn = longest(parts, rs, j)
    local kwname = wn
    if kwname and (UNALIASABLE[kwname]) then return perr("cant_alias_keyword", nil, parts[rs].s, parts[rs].e, nil, nil, {["0"] = "overlay hide, overlay new, overlay use"}) end
    if mathlike(parts[rs]) and rt ~= "if" and rt ~= "match" then
      return perr("cant_alias_expression", nil, parts[rs].s, parts[j].e)
    end
    if STMT[rt] and wn == rt then
      -- an alias of a keyword statement (`alias i = if`): its words go before the arguments where it is used
      local kw = {}
      for q = rs, j do kw[#kw + 1] = parts[q] end
      local did = adddecl(name, {kind="alias", kwparts=kw, kwfid=fid, kwstmt=true, sig=bsig(rt), expansion=tx(parts[rs].s, parts[j].e)})
      return {t="alias", decl=did, name=name, s=s, e=e}
    end
    -- an alias of an overlay keyword: the keyword's words, parsed with the call's arguments where it is called
    if wn == "overlay use" or wn == "overlay new" or wn == "overlay hide" then
      local kp = {}
      for q = rs, j do kp[#kp + 1] = parts[q] end
      local did = adddecl(name, {kind="alias", kwparts=kp, kwfid=fid, sig={positional={}, flags={}, short={}, nreq=0, unknown=true},
        expansion=tx(parts[rs].s, parts[j].e)})
      return {t="alias", decl=did, name=name, s=s, e=e}
    end
    local em = #errs
    local target = parse_call(parts, rs, j)
    -- the arguments an alias leaves out are given where it is used (nu: no missing-argument error here)
    for k = #errs, em + 1, -1 do
      local c = errs[k].code
      if c == PFX.."missing_positional" or c == PFX.."missing_required_flag" then table.remove(errs, k) end
    end
    if target.t ~= "cmd" then
      if target.t == "garbage" then
        local d = {kind="alias", sig={positional={}, flags={}, short={}, nreq=0}}
        adddecl(name, d)
        return target
      end
      return unsupported("an alias of keyword '"..rt.."'", parts[rs].s, parts[rs].e)
    end
    local d = {kind="alias", target=target, expansion=tx(parts[rs].s, parts[j].e)}
    d.sig = target.decl and decls[target.decl].sig or target.sig or {positional={}, flags={}, short={}, nreq=0, unknown=true}
    local did = adddecl(name, d)
    return {t="alias", decl=did, name=name, target=target, s=s, e=e}
  end

  -- module system (M4): source, source-env, run, module, use, export, export-env, hide, overlay, unlet -------------
  -- nu reads files while parsing: a `source`d file's statements join the block (its definitions and variables stay
  -- visible after it), `source-env` and `run` parse a file on its own (only the environment, or nothing, leaks), a
  -- module's exports are bound by `use`. File names are parse-time constants.
  local Cx
  local NULLV = {}
  local EMPTYSIG = {positional={}, flags={help={long="help", short="h"}}, short={}, nreq=0}
  EMPTYSIG.short.h = EMPTYSIG.flags.help
  -- the arguments of `run` for a file without main: any words, dropped
  local RUNARGS = {positional={}, rest={name="arguments", shape=S.shape("any")}, flags=EMPTYSIG.flags, short=EMPTYSIG.short, nreq=0}
  -- values of const variables, for the evaluator of check.lua (computed on demand from their `let` node)
  local CV = setmetatable({}, {__index=function(t, id)
    local v = vars[id]
    local ln = v and v.kind == "const" and v.letnode
    if not (ln and ln.rhs and #ln.rhs.elems == 1) then return nil end
    Cx = Cx or require "check"
    local x = Cx.eval(ln.rhs.elems[1], t)
    if x ~= nil then rawset(t, id, x) end
    return x
  end})
  local function notconst(tk)
    return perr("error", "Error: nu::shell::not_a_constant", tk.s, tk.e,
      "Only a subset of expressions are allowed constants during parsing. Try using the 'const' command or typing the value literally.",
      "Value is not a parse-time constant")
  end
  -- a file name argument: a string, NULLV for null, or nil after an error
  local function constarg(tk)
    local n = parse_value(tk, ANY)
    if n.t == "garbage" then return nil end
    Cx = Cx or require "check"
    local v = Cx.eval(n, CV)
    if v == Cx.NULL then return NULLV end
    if type(v) == "string" then return v end
    if v == nil then notconst(tk) return nil end
    perr("parse_mismatch", "Parse mismatch: expected string.", tk.s, tk.e)
    return nil
  end
  -- the library directories: a `const NU_LIB_DIRS` in scope, then $env.NU_LIB_DIRS (nu's default when unset)
  local function libdirs()
    local o = {}
    local id = findvar("NU_LIB_DIRS")
    local v = id and vars[id].letnode and CV[id]
    if type(v) == "table" and v.list then for k = 1, #v do if type(v[k]) == "string" then o[#o + 1] = v[k] end end end
    if files then for _, d in ipairs(files.libdirs or {}) do o[#o + 1] = d end end
    return o
  end
  -- a file or directory a name means: absolute, else from the directory of the file being parsed, the current
  -- directory, then the library directories -> path, "f" or "d"
  local function findpath(name)
    if not files or name == "" then return nil end
    if sub(name, 1, 2) == "~/" and files.home then name = files.home..sub(name, 2) end
    local c = {name}
    if byte(name, 1) ~= 47 then
      c = {curdir.."/"..name, files.cwd.."/"..name}
      for _, d in ipairs(libdirs()) do c[#c + 1] = d.."/"..name end
    end
    for _, p in ipairs(c) do local k = files.stat(p) if k == "f" or k == "d" then return p, k end end
  end
  -- run f on another file's text: spans, errors and relative names are the file's -> f's value, the file's id.
  -- opening: the files being parsed (the script's own too), by real path; one of them again is a circular import
  local depth = 0
  local opening = {}
  local function realof(p) return files and files.real and files.real(p) or p end
  if files and env.name then opening[realof(byte(env.name, 1) == 47 and env.name or files.cwd.."/"..env.name)] = true end
  local function withfile(text, path, f)
    if depth > 32 then E.raise(PFX.."error", "source and use nest too deep", span(1, 1)) end
    local key = realof(path)
    local s0, f0, d0, o0 = src, fid, curdir, opening[key]
    local nf = E.file(path, text)
    sources[#sources + 1] = E.retain(nf)
    src, fid, curdir, depth = text, nf, dirof(path), depth + 1
    opening[key] = true
    local ok, r = pcall(f)
    src, fid, curdir, depth = s0, f0, d0, depth - 1
    opening[key] = o0
    if not ok then error(r, 0) end
    return r, nf
  end
  local function circular(path, tk)
    local key = realof(path)
    if not opening[key] then return false end
    perr("circular_import", "Circular import.", tk.s, tk.e, key.."\nuses "..key, "detected circular import")
    return true
  end
  -- run f in a working set of its own: a fresh scope stack, nothing of the caller visible
  local function isolated(f)
    local sc, fr = scopes, frames
    scopes, frames = {}, {}
    enter()
    local r = table.pack(pcall(f))
    scopes, frames = sc, fr
    if not r[1] then error(r[2], 0) end
    return table.unpack(r, 2, r.n)
  end
  local function readfile(tk, v)
    local path, k = findpath(v)
    local text = k == "f" and files.read(path)
    if not text then
      perr("sourced_file_not_found", "File not found", tk.s, tk.e, "sourced files need to be available before your script is run", "File not found: "..v)
      return nil
    end
    return text, path
  end

  -- source FILE / source-env FILE
  local function parse_source(parts, i, j, kind)
    local s, e = parts[i].s, parts[j].e
    local m = mark()
    local args = parse_internal_call(kind, parts[i].s, parts[i].e, bsig(kind), parts, i + 1, j, 0)
    local tk = parts[i + 1]
    if not argpos(args, 1) or failed(m) then return garbage({s=s, e=e}) end
    local v = constarg(tk)
    if v == nil then return garbage({s=s, e=e}) end
    if v == NULLV then return {t="source", body={}, s=s, e=e} end
    local text, path = readfile(tk, v)
    if not text or circular(path, tk) then return garbage({s=s, e=e}) end
    local function body() return parse_block(1, #src + 1, true) end
    if kind == "source-env" then
      local b, nf = isolated(function() return withfile(text, path, body) end)
      return {t="srcenv", body=b, file=nf, s=s, e=e}
    end
    local b, nf = withfile(text, path, body)
    return {t="source", body=b, file=nf, s=s, e=e}
  end

  -- run [-f] FILE ARGS...: the file parsed on its own, then its `def main` called with ARGS (parsed by its signature)
  local function parse_run(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    local q = i + 1
    while q <= j and (ttx(parts[q]) == "-f" or ttx(parts[q]) == "--full-reparse") do q = q + 1 end
    if q > j then return perr("missing_positional", "Missing required positional argument.", parts[j].e, parts[j].e, "Usage: run {flags} <filename> ...(arguments)", "missing filename") end
    local tk = parts[q]
    local v = constarg(tk)
    if v == nil then return garbage({s=s, e=e}) end
    if v == NULLV then
      if q < j then return perr("extra_positional", nil, parts[q + 1].s, parts[j].e) end
      return {t="expr", e={t="null", s=tk.s, e=tk.e}, s=s, e_=e}
    end
    local text, path = readfile(tk, v)
    if not text or circular(path, tk) then return garbage({s=s, e=e}) end
    nomain = nomain + 1
    local ok, r, nf = pcall(isolated, function()
      return withfile(text, path, function() return {body=parse_block(1, #src + 1, true), main=scopes[#scopes].d.main} end)
    end)
    nomain = nomain - 1
    if not ok then error(r, 0) end
    local node = {t="run", body=r.body, file=nf, s=s, e=e}
    local did = r.main
    local args = parse_internal_call("main", tk.s, tk.e, did and decls[did].sig or RUNARGS, parts, q + 1, j, 0, did and decls[did].wrapped)
    if did then node.call = {t="cmd", name="main", decl=did, args=args, s=s, e=e} end
    return node
  end

  -- module NAME { body }: its exports (decls, consts, submodules), its export-env blocks
  local function newmod(name, ctx)
    local id = #decls + 1
    decls[id] = {kind="module", name=name, exports=ctx.exports, envs=ctx.envs}
    return id
  end
  local MODSTMT = {def=true, extern=true, alias=true, module=true, use=true, envblk=true, hide=true, garbage=true}
  local function modbody(name, s, e)
    local ctx = {name=name, exports={}, envs={}}
    local save = modctx
    modctx, nomain = ctx, nomain + 1
    enter()
    local ok, b = pcall(parse_block, s, e, true)
    leave()
    modctx, nomain = save, nomain - 1
    if not ok then error(b, 0) end
    -- a module holds definitions only
    for _, p in ipairs(b) do
      local el = p.elems[1]
      if #p.elems > 1 or not (MODSTMT[el.t] or (el.t == "let" and el.kind == "const")) then
        perr("expected_keyword", "Expected keyword.", p.s or el.s, p.e or el.e, nil, "expected def, const, alias, extern, module, use or export-env")
        break
      end
    end
    return {body=b, ctx=ctx}
  end
  local function parse_module(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    if j == i then return perr("missing_positional", "Missing required positional argument.", parts[i].e, parts[i].e, "Usage: module <module> {block}", "missing module") end
    local nt = parts[i + 1]
    local nn = lit(L.string, fid, nt.s, nt.e)
    if not nn or nn.t ~= "str" then return garbage({s=s, e=e}) end
    if j == i + 1 then return unsupported("module without a block (a module file)", s, e) end
    if j > i + 2 then return perr("extra_positional", nil, parts[i + 3].s, parts[j].e) end
    local bt = parts[i + 2]
    if byte(src, bt.s) ~= LC then return perr("parse_mismatch", "Expected block", bt.s, bt.e) end
    local ie = (bt.e - bt.s >= 2 and byte(src, bt.e - 1) == RC) and bt.e - 1 or bt.e
    local r = modbody(nn.v, bt.s + 1, ie)
    local did = newmod(nn.v, r.ctx)
    scopes[#scopes].m[nn.v] = did
    return {t="module", decl=did, name=nn.v, body=r.body, s=s, e=e}
  end
  -- `export X` inside a module: X is one of its exports
  local function export(n, hs, he)
    local ctx = modctx
    if not ctx or not n then return end
    local t = n.t
    if (t == "def" or t == "alias" or t == "extern") and n.decl then
      if n.name == ctx.name then
        perr("named_as_module", "Can't export command named same as the module.", n.s, n.e,
          "Module "..ctx.name.." can't export command named the same as the module. Either change the module name, or export `main` command.")
      end
      ctx.exports[#ctx.exports + 1] = {name=n.name, kind="decl", id=n.decl}
    elseif t == "let" and n.kind == "const" and n.var then ctx.exports[#ctx.exports + 1] = {name=n.name, kind="const", id=n.var}
    elseif t == "module" then ctx.exports[#ctx.exports + 1] = {name=n.name, kind="module", id=n.decl}
    elseif t == "use" then
      for _, x in ipairs(n.names or {}) do ctx.exports[#ctx.exports + 1] = x end
      for _, b in ipairs(n.envs or {}) do ctx.envs[#ctx.envs + 1] = b end
    end
  end

  -- importing: bind names of a module's exports in the current scope; acc collects the `let`s of const records,
  -- the names bound (for `export use`)
  local function constrec(name, consts, s, e)
    local ps = {}
    for _, x in ipairs(consts) do ps[#ps + 1] = {{t="str", v=x.name, s=s, e=s}, {t="var", var=x.id, name=x.name, s=s, e=e}} end
    local id = addvar(name, "const", s, e)
    local n = {t="let", kind="const", var=id, name=name, s=s, e=e,
      rhs={t="pipe", elems={{t="expr", e={t="rec", pairs=ps, s=s, e=e}, s=s, e_=e}}, s=s, e=e}}
    vars[id].letnode = n
    return n
  end
  local function bindc(acc, name, id) bindcmd(name, id) acc.names[#acc.names + 1] = {name=name, kind="decl", id=id} end
  -- `use m`: commands as `m name` (main as `m`), constants as the record $m; submodules are not imported
  local function import_whole(mid, as, acc, s, e)
    local consts = {}
    for _, x in ipairs(decls[mid].exports) do
      if x.kind == "decl" then bindc(acc, x.name == "main" and as or as.." "..x.name, x.id)
      elseif x.kind == "const" then consts[#consts + 1] = x end
    end
    if #consts > 0 then
      local n = constrec(as, consts, s, e)
      acc.lets[#acc.lets + 1] = n
      acc.names[#acc.names + 1] = {name=as, kind="const", id=n.var}
    end
  end
  -- one export of module mid by its own name (main as the module's name; a submodule as `use sub`)
  local function import_one(mid, x, acc, s, e)
    if x.kind == "decl" then bindc(acc, x.name == "main" and decls[mid].name or x.name, x.id)
    elseif x.kind == "const" then
      scopes[#scopes].v[x.name] = x.id
      acc.names[#acc.names + 1] = {name=x.name, kind="const", id=x.id}
    else import_whole(x.id, x.name, acc, s, e) end
  end
  local function findexport(mid, name)
    for _, x in ipairs(decls[mid].exports) do if x.name == name then return x end end
  end
  -- the module a `use` names: in scope, else a file (NAME.nu, or a directory with mod.nu) -> did and the module node
  -- of a file (its definitions, which gen emits where it is used), NULLV for null, nil after an error
  local function resolvemod(tk)
    local t = ttx(tk)
    local c = byte(t, 1)
    if c == LC then return nil, perr("type_mismatch", "Type mismatch.", tk.s, tk.e, nil, "expected string, found record") end
    if c ~= DOLLAR and c ~= LP and c ~= LB then
      local m = mark()
      local nn = lit(L.string, fid, tk.s, tk.e)
      reset(m)
      local did = nn and nn.t == "str" and findmod(nn.v)
      if did then return did end
    end
    local v = constarg(tk)
    if v == nil then return nil end
    if v == NULLV then return NULLV end
    -- nu's standard library: the modules of nu/nustd.lua (nu's own source); the rest is refused at once (what
    -- follows would fail on its names)
    local path, k, text
    if v == "std" or match(v, "^std[/%-]") then
      local key = match(v, "^(.-)/*$")
      text = require("nustd")[key]
      if not text then E.raise(PFX.."error", "unsupported: nu's standard library (use "..v..")", span(tk.s, tk.e)) end
      path, k = key.."/mod.nu", "d"
    else
      path, k = findpath(v)
      if k == "d" then path = path.."/mod.nu" if files.stat(path) ~= "f" then path = nil end end
      text = path and files.read(path)
    end
    if not text then
      return nil, perr("module_not_found", "Module not found.", tk.s, tk.e,
        "module files and their paths must be available before your script is run as parsing occurs before anything is evaluated", "module "..v.." not found")
    end
    if circular(path, tk) then return nil end
    local name = k == "d" and match(v, "([^/]+)/*$") or match(v, "([^/]+)$")
    name = match(name, "^(.*)%.nu$") or name
    local r, nf = isolated(function() return withfile(text, path, function() return modbody(name, 1, #src + 1) end) end)
    local did = newmod(name, r.ctx)
    return did, {t="module", decl=did, name=name, body=r.body, file=nf, s=tk.s, e=tk.e}
  end
  local function badpattern(tk) return perr("wrong_import_pattern", "Wrong import pattern structure.", tk.s, tk.e) end
  -- the members of an import pattern after the module: a path of submodule names, then a name, `*` or a list
  local function members(mid, parts, q, j, acc, s, e)
    local cur = mid
    for k = q, j do
      local tk = parts[k]
      local t = ttx(tk)
      local last = k == j
      local c = byte(t, 1)
      if t == "*" then
        if not last then return badpattern(parts[k + 1]) end
        for _, x in ipairs(decls[cur].exports) do import_one(cur, x, acc, s, e) end
      elseif c == LB then
        if not last then return badpattern(parts[k + 1]) end
        local l = parse_value(tk, ANY)
        if l.t == "garbage" then return l end
        for _, it in ipairs(l.items or {}) do
          if it.t ~= "str" then return badpattern(it) end
          local x = findexport(cur, it.v)
          if not x then return perr("export_not_found", "Export not found.", it.s, it.e, nil, "could not find imports") end
          import_one(cur, x, acc, s, e)
        end
      elseif c == DOLLAR or c == LP or c == LC then return badpattern(tk)
      else
        local nn = lit(L.string, fid, tk.s, tk.e)
        if not nn or nn.t ~= "str" then return badpattern(tk) end
        local x = findexport(cur, nn.v)
        if not x then return perr("export_not_found", "Export not found.", tk.s, tk.e, nil, "could not find imports") end
        if last then import_one(cur, x, acc, s, e)
        elseif x.kind == "module" then cur = x.id
        else return badpattern(parts[k + 1]) end
      end
    end
  end
  -- use MODULE [MEMBERS]
  local function parse_use(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    if j == i then return perr("missing_positional", "Missing required positional argument.", parts[i].e, parts[i].e, "Usage: use <module> ...(members)", "missing module") end
    local mt = parts[i + 1]
    if sub(ttx(mt), 1, 3) == "..." then return perr("missing_positional", "Missing required positional argument.", mt.s, mt.e, "Usage: use <module> ...(members)", "missing module") end
    for q = i + 2, j do
      local t = ttx(parts[q])
      if sub(t, 1, 3) == "..." or (byte(t, 1) == LB and find(t, "...", 1, true)) then return badpattern(parts[q]) end
    end
    local mid, mnode = resolvemod(mt)
    if mid == NULLV then return {t="use", lets={}, envs={}, names={}, s=s, e=e} end
    if not mid then return garbage({s=s, e=e}) end
    local acc = {lets={}, envs={}, names={}}
    if j == i + 1 then import_whole(mid, decls[mid].name, acc, s, e)
    else
      local g = members(mid, parts, i + 2, j, acc, s, e)
      if g then return g end
    end
    for _, b in ipairs(decls[mid].envs) do acc.envs[#acc.envs + 1] = b end
    return {t="use", mod=mnode, lets=acc.lets, envs=acc.envs, names=acc.names, inmod=modctx and true or nil, s=s, e=e}
  end

  -- export-env { block }: in a module, run by `use`; elsewhere, run here
  local function parse_exportenv(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    local args = parse_internal_call("export-env", parts[i].s, parts[i].e, bsig("export-env"), parts, i + 1, j, 0)
    local b = argpos(args, 1)
    if not b or b.t ~= "closure" then return garbage({s=s, e=e}) end
    local n = {t="envblk", body=b, file=fid, s=s, e=e}
    if modctx then modctx.envs[#modctx.envs + 1] = n return {t="hide", s=s, e=e} end
    return n
  end

  -- hide NAME [MEMBERS]: the commands drop out of this scope (a module's name hides all of its imported commands)
  local function parse_hide(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    if j == i then return perr("missing_positional", "Missing required positional argument.", parts[i].e, parts[i].e, "Usage: hide <name> (members)", "missing name") end
    local nt = parts[i + 1]
    local nn = lit(L.string, fid, nt.s, nt.e)
    if not nn or nn.t ~= "str" then return garbage({s=s, e=e}) end
    local name = nn.v
    local names = {}
    if j > i + 1 then
      for q = i + 2, j do
        local tk = parts[q]
        local items
        if byte(src, tk.s) == LB then items = parse_value(tk, ANY).items or {}
        elseif ttx(tk) == "*" then
          items = {}
          for k = 1, #scopes do for nm in pairs(scopes[k].d) do if sub(nm, 1, #name + 1) == name.." " then names[#names + 1] = nm end end end
        else items = {lit(L.string, fid, tk.s, tk.e)} end
        for _, it in ipairs(items) do
          if it and it.t == "str" then names[#names + 1] = it.v == "main" and name or name.." "..it.v end
        end
      end
    else
      names[1] = name
      for k = 1, #scopes do for nm in pairs(scopes[k].d) do if sub(nm, 1, #name + 1) == name.." " then names[#names + 1] = nm end end end
      if findmod(name) then scopes[#scopes].m[name] = false end
    end
    for _, nm in ipairs(names) do
      if finddecl(nm) then scopes[#scopes].d[nm] = false
      elseif bsig(nm) then return unsupported("hiding nu's built-in '"..nm.."'", s, e) end
    end
    return {t="hide", s=s, e=e}
  end

  -- overlays: a scope's `ov` lists the overlays made active in it, each with the command names it bound
  local function overlays()
    local o = {}
    for k = 1, #scopes do for _, x in ipairs(scopes[k].ov or {}) do o[#o + 1] = x end end
    return o
  end
  local ovhidden
  -- push overlay `name` in this scope; one of that name already active here moves to the top (its names stay its own)
  local ovkeys = 0
  local function ovpush(sc, name, s, e)
    sc.ov = sc.ov or {}
    local names, binds = {}, {}
    for k = #sc.ov, 1, -1 do
      if sc.ov[k].name == name then names, binds = sc.ov[k].names, sc.ov[k].binds table.remove(sc.ov, k) end
    end
    for k = 1, #scopes - 1 do
      for _, x in ipairs(scopes[k].ov or {}) do if x.name == name then return unsupported("overlay '"..name.."' made active again in an inner block", s, e) end end
    end
    ovkeys = ovkeys + 1
    sc.ov[#sc.ov + 1] = {name=name, names=names, binds=binds, key=ovkeys}
  end
  local function overlay_list(s, e)
    -- nu lists hidden overlays too (inactive, first): not followed here
    if ovhidden then return unsupported("overlay list after overlay hide", s, e) end
    local rows = {{t="list", items={{t="str", v="zero", s=s, e=e}, {t="lit", v=true, s=s, e=e}}, s=s, e=e}}
    for _, x in ipairs(overlays()) do rows[#rows + 1] = {t="list", items={{t="str", v=x.name, s=s, e=e}, {t="lit", v=true, s=s, e=e}}, s=s, e=e} end
    return {t="expr", e={t="table", cols={"name", "active"}, rows=rows, s=s, e=e}, s=s, e_=e}
  end
  local function parse_overlay(parts, i, j)
    local s, e = parts[i].s, parts[j].e
    local w = parts[i + 1] and ttx(parts[i + 1])
    if w == "list" then return overlay_list(s, e) end
    if w ~= "use" and w ~= "new" and w ~= "hide" then return unsupported("overlay "..(w or ""), s, e) end
    local pos, flags = {}, {}
    for q = i + 2, j do
      local t = ttx(parts[q])
      if byte(t, 1) == MINUS and #t > 1 then flags[t] = true else pos[#pos + 1] = parts[q] end
    end
    for f in pairs(flags) do
      local ok = (w == "use" and (f == "--prefix" or f == "-p" or f == "--reload" or f == "-r")) or (w == "new" and (f == "--reload" or f == "-r"))
      if not ok then return unsupported("overlay "..w.." "..f, s, e) end
    end
    local sc = scopes[#scopes]
    if w == "new" then
      if not pos[1] then return perr("missing_positional", "Missing required positional argument.", parts[j].e, parts[j].e, nil, "missing name") end
      local nn = lit(L.string, fid, pos[1].s, pos[1].e)
      if not nn or nn.t ~= "str" then return garbage({s=s, e=e}) end
      local g = ovpush(sc, nn.v, s, e)
      if g then return g end
      return {t="hide", ov="mark", key=sc.ov[#sc.ov].key, s=s, e=e}
    elseif w == "hide" then
      local list = overlays()
      local name = pos[1] and lit(L.string, fid, pos[1].s, pos[1].e)
      name = name and name.v
      local target
      for k = #list, 1, -1 do if not name or list[k].name == name then target = list[k] break end end
      if not target then
        if not name or name == "zero" then return perr("cant_hide_default_overlay", "Can't hide default overlay.", pos[1] and pos[1].s or s, pos[1] and pos[1].e or e) end
        return perr("active_overlay_not_found", "Active overlay not found.", pos[1].s, pos[1].e)
      end
      local own
      for k, x in ipairs(sc.ov or {}) do if x == target then own = k end end
      if not own then return unsupported("hiding an overlay of an enclosing block", s, e) end
      table.remove(sc.ov, own)
      ovhidden = true
      -- (each name of it: an overlay still active that binds it, the one on top first; else what it was before)
      for _, nm in ipairs(target.names) do
        local d
        for k = #sc.ov, 1, -1 do d = sc.ov[k].binds[nm] if d then break end end
        if not d then d = sc.ovbase and sc.ovbase[nm] and sc.ovbase[nm][1] end
        sc.d[nm] = d
      end
      return {t="hide", ov="hide", key=target.key, s=s, e=e}
    end
    -- overlay use MODULE [as NAME] [--prefix]
    if not pos[1] then return perr("missing_positional", "Missing required positional argument.", parts[j].e, parts[j].e, "Usage: overlay use {flags} <name> (as <as>)", "missing name") end
    local as
    if pos[2] then
      if ttx(pos[2]) ~= "as" or not pos[3] or pos[4] then return perr("extra_positional", nil, pos[2].s, pos[#pos].e) end
      local nn = lit(L.string, fid, pos[3].s, pos[3].e)
      as = nn and nn.v
    end
    local mid, mnode = resolvemod(pos[1])
    if mid == NULLV then return {t="hide", s=s, e=e} end
    if not mid then return garbage({s=s, e=e}) end
    local g = ovpush(sc, as or decls[mid].name, s, e)
    if g then return g end
    local acc = {lets={}, envs={}, names={}}
    if flags["--prefix"] or flags["-p"] then import_whole(mid, decls[mid].name, acc, s, e)
    else for _, x in ipairs(decls[mid].exports) do import_one(mid, x, acc, s, e) end end
    for _, b in ipairs(decls[mid].envs) do acc.envs[#acc.envs + 1] = b end
    return {t="use", mod=mnode, lets=acc.lets, envs=acc.envs, names=acc.names, ovkey=sc.ov[#sc.ov].key, s=s, e=e}
  end

  -- unlet $a $b: a let or mut reads as nu's runtime error after it, a const as a parse error
  local function parse_unlet(parts, i, j)
    local n = {t="unlet", s=parts[i].s, e=parts[j].e}
    for q = i + 1, j do
      local tk = parts[q]
      local t = ttx(tk)
      local name = sub(t, 2)
      if byte(t, 1) ~= DOLLAR or name == "env" or name == "in" or name == "nu" or not isident(name) then
        n.bad = n.bad or {s=tk.s, e=tk.e}
      else
        local id = findvar(name)
        if not id then perr("variable_not_found", nil, tk.s, tk.e)
        elseif vars[id].kind == "const" then scopes[#scopes].v[name] = false
        elseif vars[id].scope ~= #scopes or vars[id].frame ~= #frames then unsupported("unlet of a variable of an enclosing block", tk.s, tk.e)
        else addvar(name, "unset", tk.s, tk.e) end
      end
    end
    return n
  end

  -- the builtin const $NU_LIB_DIRS: declared at the top when a script reads it
  local libvar, liblet
  local function libdirsvar()
    if libvar then return libvar end
    if not files then return nil end
    local items = {}
    for _, d in ipairs(files.libdirs or {}) do items[#items + 1] = {t="str", v=d, quoted=true, s=1, e=1} end
    local id = #vars + 1
    vars[id] = {name="NU_LIB_DIRS", kind="const", s=1, e=1, scope=1, frame=0}
    liblet = {t="let", kind="const", var=id, name="NU_LIB_DIRS", s=1, e=1,
      rhs={t="pipe", elems={{t="expr", e={t="list", items=items, s=1, e=1}, s=1, e_=1}}, s=1, e=1}}
    vars[id].letnode = liblet
    libvar = id
    return id
  end

  function modcall(what, a, b, c)
    if what == "source" or what == "source-env" then return parse_source(a, b, c, what)
    elseif what == "run" then return parse_run(a, b, c)
    elseif what == "module" then return parse_module(a, b, c)
    elseif what == "use" then return parse_use(a, b, c)
    elseif what == "export-env" then return parse_exportenv(a, b, c)
    elseif what == "hide" then return parse_hide(a, b, c)
    elseif what == "overlay" then return parse_overlay(a, b, c)
    elseif what == "overlay list" then return overlay_list(a[b].s, a[c].e)
    elseif what == "unlet" then return parse_unlet(a, b, c)
    elseif what == "export" then
      if not a then return export() end
      if a.t then return export(a, b, c) end
      -- `export` alone, or before a word it does not take
      return perr("unexpected_keyword", "Unexpected keyword.", a[b].s, a[b].e, "'export' keyword is allowed only in a module.", "unexpected export")
    elseif what == "libdirs" then return libdirsvar()
    elseif what == "liblet" then return liblet
    end
  end

  -- attributes before a def (nu's parse_attribute_block)
  local function parse_attrs(c)
    local parts = c.parts
    local ae = c.attrend or #parts
    for q = 1, ae do
      local t = ttx(parts[q])
      if byte(t, 1) == AT then
        local nm = "attr "..sub(t, 2)
        if not S.get(nm) then perr("unknown_command", nil, parts[q].s + 1, parts[q].e) end
      end
    end
    local h = parts[ae + 1] and ttx(parts[ae + 1])
    if h == "export" then h = parts[ae + 2] and ttx(parts[ae + 2]) end
    if h ~= "def" and h ~= "extern" then
      local p = parts[ae + 1] or parts[ae]
      return nil, perr("attribute_requires_definition", nil, parts[1].s, parts[ae].e)
    end
    return ae + 1
  end

  -- one command of a single-command pipeline (nu's parse_builtin_commands)
  local function parse_builtin(c)
    local parts = c.parts
    local i, j = 1, #parts
    if c.attrs then
      local ni, g = parse_attrs(c)
      if not ni then return g end
      i = ni
    end
    local h = ttx(parts[i])
    -- `export def` outside a module: a plain def (nu ignores the export at a script's top)
    local exported
    if h == "export" and parts[i + 1] then
      local h2 = ttx(parts[i + 1])
      if h2 == "def" or h2 == "extern" or h2 == "alias" or h2 == "const" or h2 == "module" or h2 == "use" then i = i + 1 h = h2 exported = true end
    end
    if c.redirs and c.redirs[1] and (h == "def" or h == "extern" or h == "alias" or h == "for" or MODWORDS[h]) then
      local r = c.redirs[1].tok
      perr("error", "Redirection can not be used with "..h..".", r.s, r.e, nil, "not allowed here")
    end
    local n
    if h == "def" then n = parse_def(parts, i, j, c.attrs, "def", c)
    elseif h == "extern" then n = parse_def(parts, i, j, c.attrs, "extern", c)
    elseif h == "let" or h == "mut" or h == "const" then n = parse_let(parts, i, j, h)
    elseif h == "for" then return parse_for(parts, i, j)
    elseif h == "alias" then n = parse_alias(parts, i, j)
    elseif h == "export" or h == "module" or h == "use" or h == "overlay" or h == "source" or h == "source-env" or h == "hide"
      or h == "export-env" or h == "unlet" then
      n = modcall(h, parts, i, j)
    elseif h == "type" then return unsupported("module system ("..h..")", parts[i].s, parts[i].e)
    else return parse_expression(parts, i, j) end
    if exported then modcall("export", n, parts[i].s, parts[i].e) end
    return n
  end

  -- nu's parse_expression over parts[i..j]: env shorthand, assignment, math or a call
  function parse_expression(parts, i, j)
    local pos = i
    local short = {}
    while pos <= j do
      local t = ttx(parts[pos])
      local eq = find(t, "=", 1, true)
      if not eq or not isenvname(sub(t, 1, eq - 1)) then break end
      local m = mark()
      local tk = parts[pos]
      local rhs
      if tk.s + eq < tk.e then
        local r = {s=tk.s + eq, e=tk.e}
        if byte(src, r.s) == DOLLAR then rhs = parse_dollar(r, ANY) else rhs = strlit(r) end
      else rhs = {t="str", v="", s=tk.e, e=tk.e} end
      if failed(m) then reset(m) break end
      short[#short + 1] = {{t="str", v=sub(t, 1, eq - 1), s=tk.s, e=tk.s + eq - 1}, rhs}
      pos = pos + 1
    end
    if pos > j then return perr("unknown_command", nil, parts[i].s, parts[i].e) end
    local out
    local assign
    for q = pos, j do if L.ASSIGN[ttx(parts[q])] then assign = q break end end
    if assign then out = assignment(parts, pos, j, assign)
    elseif mathlike(parts[pos]) then out = parse_math(parts, pos, j)
    else
      local h = ttx(parts[pos])
      if BUILTIN_IN_PIPE[h] then
        perr("unexpected_keyword", nil, parts[i].s, parts[i].e, nil, nil, {["0"] = h})
        out = parse_call(parts, pos, j)
      elseif h == "const" or h == "mut" then
        perr("unexpected_keyword", h.." statement used in pipeline.", parts[i].s, parts[i].e)
        out = parse_call(parts, pos, j)
      elseif h == "overlay" and not (pos < j and ttx(parts[pos + 1]) == "list") then
        perr("unexpected_keyword", nil, parts[i].s, parts[i].e, nil, nil, {["0"] = h})
        out = parse_call(parts, pos, j)
      else
        out = parse_call(parts, pos, j)
      end
    end
    if #short > 0 then
      local el = out
      if not (el.t == "cmd" or STMT[el.t] or el.t == "expr" or el.t == "garbage") then el = {t="expr", e=el} end
      local cl = {t="closure", block=false, body={{t="pipe", elems={el}}}, captures={}, s=parts[pos].s, e=parts[j].e}
      local sig = bsig("with-env")
      if not specs["with-env"] then return unsupported("with-env", parts[i].s, parts[j].e) end
      return {t="cmd", name="with-env", sig=sig, args={{k="pos", e={t="rec", pairs=short}, p=1}, {k="pos", e=cl, p=2}}, s=parts[i].s, e=parts[j].e}
    end
    if out.t == "cmd" or out.t == "garbage" or STMT[out.t] or out.t == "assign" or out.t == "expr" or out.t == "use" or out.t == "hide" then return out end
    return {t="expr", e=out, s=out.s, e_=out.e}
  end

  -- nu's parse_assignment_expression: target, operator, then a pipeline as the value
  function assignment(parts, i, j, opi)
    local opt = parts[opi]
    if opi == i then return perr("parse_mismatch", "Expected left hand side of assignment", opt.s, opt.e) end
    if opi == j then return perr("parse_mismatch", "Expected right hand side of assignment", opt.s, opt.e) end
    local lhs = parse_expression(parts, i, opi - 1)
    if lhs.t == "expr" then lhs = lhs.e end
    if lhs.t == "var" then
      if not lhs.builtin and vars[lhs.var].kind ~= "mut" then
        perr("assignment_requires_mutable_variable", nil, lhs.s, lhs.e)
      elseif lhs.builtin and lhs.builtin ~= "env" then
        perr("assignment_requires_mutable_variable", nil, lhs.s, lhs.e)
      end
      if lhs.var then
        local v = vars[lhs.var]
        v.mutated = true
        -- a row condition's closure reads a mutable variable but cannot assign it
        if v.kind == "mut" and v.frame < #frames and frames[#frames].mutok then
          perr("expected_keyword", "Capture of mutable variable.", lhs.s, lhs.e, nil, "capture of mutable variable")
        end
      end
    elseif lhs.t ~= "garbage" then
      perr("assignment_requires_variable", nil, lhs.s or opt.s, lhs.e or opt.e)
    end
    local rs, re = parts[opi + 1].s, parts[j].e
    local body = parse_block(rs, re)
    local rhs = body[1] or {t="pipe", elems={}}
    local f = rhs.elems[1]
    if f and f.t == "cmd" and f.ext and byte(src, parts[opi + 1].s) ~= CARET and not f.nameexpr and not match(ttx(parts[opi + 1]), "^[\"'`]") then
      perr("error", "External command calls must be explicit in assignments", parts[opi + 1].s, parts[opi + 1].e)
    end
    return {t="assign", target=lhs, op=L.ASSIGN[ttx(opt)], rhs=rhs, s=parts[i].s, e=parts[j].e}
  end

  -- a pipeline element's redirections
  local function redirs(el, c)
    if not c.redirs then return el end
    local rd = {}
    for _, r in ipairs(c.redirs) do
      local m = r.src..(r.append and "a" or "")
      rd[#rd + 1] = {m=m, target=parse_value(r.target, ANY)}
    end
    if el.t == "cmd" or el.t == "expr" then el.redirs = rd return el end
    if el.t == "garbage" then return el end
    return unsupported("a redirection of an expression", c.redirs[1].tok.s, c.redirs[1].tok.e)
  end

  -- A bare help request needs only a catalog entry, even for syntax handled before
  -- ordinary calls (let, export def, overlay list) and commands without a runtime.
  local function help_topic(parts)
    local j = #parts
    if j < 2 or byte(src, parts[j].s) ~= MINUS then return end
    local flag = ttx(parts[j])
    if flag ~= "--help" and flag ~= "-h" then return end
    local name, nw, did, sig = longest(parts, 1, j)
    if nw == j - 1 and not did and S.known(name) and (sig.kind == "keyword" or not specs[name]) then
      return name
    end
  end

  -- a lite pipeline to a pipe node
  local function parse_pipeline(pl)
    local cmds = pl.cmds
    local elems = {}
    for q, c in ipairs(cmds) do
      local parts = c.parts
      local h = ttx(parts[1])
      local topic = not c.attrs and help_topic(parts)
      local el
      if topic then el = {t="cmd", name=topic, args={}, help=true, s=parts[1].s, e=parts[#parts].e}
      elseif #cmds == 1 then el = parse_builtin(c)
      elseif c.attrs then el = perr("attribute_requires_definition", nil, parts[1].s, parts[#parts].e)
      elseif q > 1 and h == "let" then
        -- `... | let x`: the variable takes the pipeline's value
        if #parts >= 2 and #parts <= 3 then
          local lv = vardecl(parts, 2, #parts, "let")
          if lv.t == "vardecl" then el = {t="let", kind="let", var=lv.var, name=lv.name, ty=lv.ty, s=parts[1].s, e=parts[#parts].e}
          else el = lv end
        else
          el = perr("unexpected_keyword", "let statement used in pipeline.", parts[1].s, parts[1].e)
        end
      elseif h == "while" or h == "loop" then
        el = perr("unexpected_keyword", nil, parts[1].s, parts[1].e, nil, nil, {["0"] = h})
      else
        el = parse_expression(parts, 1, #parts)
      end
      el = redirs(el, c)
      -- `e>|`, `o+e>|`: which streams go on to the next element
      if c.pipesrc and c.pipesrc ~= "o" and q < #cmds then
        if el.t == "cmd" or el.t == "expr" then el.pipesrc = c.pipesrc
        elseif el.t ~= "garbage" then unsupported("stderr pipe (e>|)", parts[1].s, parts[#parts].e) end
      end
      elems[#elems + 1] = el
    end
    return {t="pipe", elems=elems, s=cmds[1].parts[1].s, e=cmds[#cmds].parts[#cmds[#cmds].parts].e}
  end

  -- a block: the statements of [s, e) in a new scope (nu's parse_block)
  function parse_block(s, e, noscope, paren)
    local toks = lex(s, e, paren and {ws="\r\n"} or nil)
    local lb = lite(toks, s == 1 and e == #src + 1)
    if not noscope then enter() end
    predeclare(lb)
    local body = {}
    for _, pl in ipairs(lb) do body[#body + 1] = parse_pipeline(pl) end
    if not noscope then leave() end
    return body
  end

  -- the whole source ------------------------------------------------------------------------------------------------
  enter()
  local ok, r = pcall(parse_block, 1, #src + 1, true)
  if not ok then
    if E.is(r) then errs[#errs + 1] = r
    else error(r, 0) end
    r = {}
  end
  local lib = modcall("liblet")
  if lib then table.insert(r, 1, {t="pipe", elems={lib}, s=1, e=1}) end
  local ast = {t="closure", block=true, top=true, file=fid, body=r, vars=vars, decls=decls, errors=errs, unsupported=unsup,
    warnings=warns, sources=sources, s=1, e=#src + 1, fromfile=env.name ~= nil}
  return ast
end

-- whether a default value is a constant nu can evaluate at parse time
function P.isconst(v, vars)
  local t = v.t
  if t == "lit" or t == "null" or t == "str" or t == "dur" or t == "fs" or t == "binlit" or t == "datelit" or t == "garbage" then return true end
  if t == "list" then for _, x in ipairs(v.items) do if not P.isconst(x, vars) then return false end end return true end
  if t == "rec" then for _, p in ipairs(v.pairs) do if p.t == "spread" or not P.isconst(p[1], vars) or not P.isconst(p[2], vars) then return false end end return true end
  if t == "table" then for _, r in ipairs(v.rows) do if not P.isconst(r, vars) then return false end end return true end
  if t == "range" then return (not v.from or P.isconst(v.from, vars)) and (not v.to or P.isconst(v.to, vars)) and (not v.step or P.isconst(v.step, vars)) end
  if t == "unop" then return P.isconst(v.e, vars) end
  if t == "bin" then return P.isconst(v.l, vars) and P.isconst(v.r, vars) end
  if t == "var" then return v.builtin == "nu" or (vars and v.var and vars[v.var] and vars[v.var].kind == "const") or false end
  if t == "interp" then for _, p in ipairs(v.parts) do if type(p) ~= "string" then return false end end return true end
  if t == "closure" then return true end
  if t == "sub" then
    for _, p in ipairs(v.body) do
      for _, el in ipairs(p.elems) do
        if el.t == "expr" then if not P.isconst(el.e, vars) then return false end
        elseif el.t == "cmd" and el.sig and not el.decl and not el.ext and S.get(el.name) and S.get(el.name).const then
          for _, a in ipairs(el.args) do if (a.e and not P.isconst(a.e, vars)) or (a.val and not P.isconst(a.val, vars)) then return false end end
        else return false end
      end
    end
    return true
  end
  return false
end

-- the first error to report: a parse error of nu's, else an unsupported construct
function P.firsterror(ast)
  return ast.errors[1] or ast.unsupported[1]
end

return P

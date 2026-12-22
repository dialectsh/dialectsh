-- SPDX-License-Identifier: MIT
-- Lua emission and source line mapping for lib/fe_dsh.lua. I holds the shared locals.
local operators = require("operators")

return function(I)
  local ANSWER, ANYOPTS, ARITH, C, CK, F = I.ANSWER, I.ANYOPTS, I.ARITH, I.C, I.CK, I.F
  local HTTPOPTS, J, KINDM, KINDNAME, KINDOPTS, KINDPROP = I.HTTPOPTS, I.J, I.KINDM, I.KINDNAME, I.KINDOPTS, I.KINDPROP
  local NOSET, NT, OPTNAMES, PREARITY, PRELUDEOPTS, STMTWORD = I.NOSET, I.NT, I.OPTNAMES, I.PREARITY, I.PRELUDEOPTS, I.STMTWORD
  local TY, cb, concat, exactnum, fail, failline = I.TY, I.cb, I.concat, I.exactnum, I.fail, I.failline
  local hoist, intry, joinargs, lead, lenient, lineof = I.hoist, I.intry, I.joinargs, I.lead, I.lenient, I.lineof
  local literal, litmax, luaint, luaname, marks, nearhint = I.literal, I.litmax, I.luaint, I.luaname, I.marks, I.nearhint
  local otherhint, probe, prologue, q, ses = I.otherhint, I.probe, I.prologue, I.q, I.ses
  local set, spilled, src, sub, text, top = I.set, I.spilled, I.src, I.sub, I.text, I.top
  local tops, tree, value, write = I.tops, I.tree, I.value, I.write
  local resetprologue = I.resetprologue
  -- emit: tree -> fragments -----------------------------------------------------
  local EX, ES = {}, {}
  local function E(e)
    return EX[e.k](e)
  end
  local function istest(x, t)  -- the Lua test of `x is T`
    local k = t.sv and "__d.cidof(" .. t.sv.lua .. ")" or q(t.cid or t.kind)
    return J(F(lead(x), "__d.is("), x, ", " .. k .. ((t.cid or t.sv) and ", true" or ", false") .. (t.nullable and ", true)" or ")"))
  end
  local emitstmts, valuestmt, mixedtry
  local function body(b, valued)
    return emitstmts(b.stmts, valued), b.cl
  end
  local function loc(v)
    local h = sub(v.lua, 1, 4)
    return (h == "__s." or h == "__g." or v.pre) and "" or "local "
  end  -- a session name (or a spilled one) is a field, not a local
  local function fill(x, f)
    x.hole.f = f
    local t = x.frag
    t[1] = nil
    for i, p in ipairs(f) do
      t[i] = p
    end
    for k, v in pairs(f) do
      if type(k) ~= "number" then
        t[k] = v
      end
    end
  end

  EX.num = function(e)
    if not e.v:find("[.eE]") or e.v:find("^0[xX]") then
      local f = F(e.l, luaint(e.v))
      f.num = true
      f.lit = true
      f.max = litmax(tonumber(e.v))
      return f
    end
    local v = exactnum(e.v)  -- a number with a point or an exponent is exact: 0.1 is 1/10 (spec/10 "Numbers")
    if not v then
      fail(e.at, "D2", "the number " .. e.v .. " has no exact value that fits in 64 bits; for an approximate value write " .. e.v .. ".toDouble()")
    end
    if type(v) == "table" then
      local f = F(e.l, C.ratref(v[1], v[2]))
      f.rat = v
      return f
    end
    local f = F(e.l, luaint(tostring(v)))
    f.num = true
    f.lit = true
    f.max = litmax(v)
    return f
  end
  EX.raw = function(e)
    return F(e.l, e.lua)
  end
  EX.tyck = function(e)
    local x = E(e.e)
    local f = J(F(lead(x) > 0 and lead(x) or e.l or 0, "__d.ty("), x, ", " .. q(e.spec) .. ", " .. q(e.what) .. ")")
    f.call = true
    return f
  end
  local function tyline(v, spec, what, dflt)
    return " " .. v .. " = __d.ty(" .. v .. ", " .. q(spec) .. ", " .. q(what) .. (dflt and ", true" or "") .. ")"
  end
  EX.bool = function(e)
    local f = F(e.l, e.v)
    f.bool = true
    f.lit = true
    return f
  end
  EX.null = function(e)
    local f = F(e.l, "nil")
    f.lit = true
    f.null = true
    return f
  end
  EX.key = function(e)
    return F(e.l, q(e.s))
  end
  EX.name = function(e)
    local p = e.v and not e.callee and e.v.params
    if p and p.dflt then
      return J(F(lineof(e.at), "__d.fv("), F(0, e.v.lua), ")")
    end
    local f = F(lineof(e.at), e.v and e.v.lua or e.pre and (luaname(e.n) == e.n and "__d." .. e.n or "__d[" .. q(e.n) .. "]") or e.n)
    f.var = e.v
    return f
  end
  EX.str = function(e)
    local parts, l0 = e.parts, e.l
    local f
    if #parts == 0 then
      f = F(l0, '""')
      f.lit = true
      f.str = ""
    else
      local vals = false
      for _, x in ipairs(parts) do
        if x.node then
          vals = true
        end
      end
      if not vals then
        f = {}
        for i, x in ipairs(parts) do
          f[#f + 1] = {i == 1 and l0 or x.line, (i > 1 and ".. " or "") .. q(x.lit)}
        end
        if #parts > 1 then
          f[1][2] = "(" .. f[1][2]
          f[#f][2] = f[#f][2] .. ")"
        end
        f.lit = true
        f.str = #parts == 1 and parts[1].lit or nil
      else
        -- a null in a template is an error that names the hole; the names ride along
        local nm = {}
        for i, x in ipairs(parts) do
          nm[i] = x.node and (x.src or "?"):gsub("[\1\n]", " ") or ""
        end
        f = F(l0, "__d.tcat(" .. q(concat(nm, "\1")))
        for i, x in ipairs(parts) do
          f[#f + 1] = {0, ", "}
          if x.node then
            local v
            -- a.b in a template: a missing key is named as the cause (__d.tget)
            if x.node.k == "get" and not x.node.safe then
              local o = E(x.node.o)
              v = J(F(lead(o), "__d.tget("), o, ", " .. q(x.node.m) .. ", " .. q(nm[i]) .. ")")
              v.call = true
            else
              v = E(x.node)
              if x.dot then
                v = J(F(lead(v), "__d.tdot("), v, ", " .. q(x.dot) .. ", " .. q(nm[i]) .. ")")
                v.call = true
              end
            end
            if v.null then
              fail(x.node.at or e.at, "D2", "null in a template: a template does not turn null into the text null; to show the word write it as text")
            end
            if x.paren then
              v = J("(", v, ")")
            end
            if e.globq then
              v = J("__d.globq(", v, ")")
            end
            for _, p in ipairs(v) do
              f[#f + 1] = p
            end
          else
            f[#f + 1] = {x.line, q(x.lit)}
          end
        end
        f[#f + 1] = {0, ")"}
        f.call = true
      end
    end
    f.kind = "string"
    return f
  end
  EX.paren = function(e)
    local x = E(e.e)
    local f = J(F(e.l, "("), x, ")")
    f.bool = x.bool
    f.range = x.range
    f.kind = x.kind
    return f
  end
  EX.emptymap = function(e)
    local f = F(e.l, "__d.M()")
    f.call = true
    return f
  end
  local function items(e)
    local o = {}
    for i, x in ipairs(e.items) do
      o[i] = E(x)
    end
    return o
  end
  EX.list = function(e)
    local f = literal(e.l, false, items(e))
    f.call = true
    f.kind = "list"
    return f
  end
  EX.map = function(e)
    local f = literal(e.l, true, items(e))
    f.call = true
    return f
  end
  local curlambda
  -- the script's functions by what Lua sees of them (line, parameters, the first one's Lua name), for call traces
  -- (spec/10 "Call traces"): "line.n.first" (n parameters, or v for a lambda that takes it) -> name ("" for a lambda).
  -- A catch body, a value if and the like are functions of the compiler's own and are not listed; a named one wins a shared key.
  -- A named one or a lambda gets parameters of its own at the end (FN.hide), unused, so its key is its alone: one without
  -- parameters would share the compiler's function() (a try body on its line), and two on one line would share one
  -- FN.at: key -> name; FN.order: the keys in order
  local FN = {at = {}, order = {}, key = function(l, n, first)
    return l .. "." .. n .. "." .. (n ~= "v" and first or "")
  end}
  local function fnat(l, n, first, name)
    local k = FN.key(l, n, first)
    local o = FN.at[k]
    if o == nil then
      FN.order[#FN.order + 1] = k
    end
    if o == nil or o == "" then
      FN.at[k] = name
    end
  end
  -- the names of a named function's parameters, then the ones it gets so that its key is new: -> the head's names
  function FN.hide(l, names, name)
    local h = {}
    for i, x in ipairs(names) do
      h[i] = x
    end
    if #h == 0 then
      h[1] = "__tr"
    end
    while FN.at[FN.key(l, #h, h[1])] ~= nil do
      h[#h + 1] = "__tr" .. #h
    end
    fnat(l, #h, h[1], name)
    return h
  end
  -- operators.lua supplies the static shape of a table map { } lambda and its Lua text.
  local lamshape, shapelit
  EX.lambda = function(e)
    local saved = curlambda
    curlambda = e
    -- (one with no parameter that does not use it has none: { 5 } is a () -> Int as well, M.needs)
    local names = {}
    if e.params then
      for i, p in ipairs(e.params) do
        names[i] = p.v.lua
      end
    elseif e.useit then
      names[1] = "it"
    end
    -- one with parameters gets hidden ones as a named function does; one that uses it
    -- takes ... and its key ("v") is a lambda's alone
    if e.useit then
      fnat(e.l, "v", names[1], "")
    else
      names = FN.hide(e.l, names, "")
    end
    -- a lambda that uses it, called with no argument: Kotlin's it would be the outer lambda's (or not compile); dsh's would be
    -- null quietly, so it is an error
    -- (registered, __d.itl, so that a map's method gives it the entry where it is stored in a value: NT.kvf)
    local head = e.useit and "__d.itl(function(...) local it = __d.itarg(...) " or "function(" .. concat(names, ", ") .. ") "
    if e.params then
      for _, p in ipairs(e.params) do
        if p.tyspec then
          head = head .. tyline(p.v.lua, p.tyspec, "parameter " .. p[1]) .. " "
        end
      end
    end
    local f = J(F(e.l, head), emitstmts(e.body, true), F(e.cl, e.useit and "return nil end)" or "return nil end"))
    f.fn = true
    curlambda = saved
    -- a lambda whose shape is seen, stored or passed (val f = { [b: it.a] }; t.map(f)): its value carries the shape, so
    -- naming it gives the same columns as writing it inline (spec/16 §15.1); the inline map's call has it already
    local sh = not e.inmap and lamshape(e)
    if sh then
      f = J(F(e.l, "__d.lshape("), f, F(e.cl, ", " .. shapelit(sh) .. ")"))
      f.fn = true
    end
    -- one that can end in a command block alone, not written at a known consumer: registered (spec/10 "Transparent grouping")
    if e.cmdtail and not e.uses and not e.drops then
      f = J(F(e.l, "__d.cmdtail("), f, F(e.cl, ", " .. q(e.cmdtail) .. ")"))
      f.fn = true
      -- one that ends in x.let(g) with g a name: marked when made if g is (val g = { run { … } }; val h = { it.let(g) })
    elseif e.cmdfrom and not e.uses and not e.drops then
      f = J(F(e.l, "__d.cmdfrom("), f, F(e.cl, ", "), E(e.cmdfrom), ")")
      f.fn = true
    elseif e.mixtry and not e.uses and not e.drops then
      f = J(F(e.l, "__d.mixtry("), f, F(e.cl, ", " .. q(e.mixtry[1]) .. ", " .. q(e.mixtry[2]) .. ")"))
      f.fn = true
    end
    return f
  end
  EX.tryx = function(e)
    local f = J(F(e.l, "(function() local __r; "), ES.try(e.s, nil, true, e.lam).f, " return __r end)()")
    f.call = true
    f.iife = true
    return f
  end
  EX.ifx = function(e)
    local c = E(e.c)
    local a = body(e.a, "value")
    local b, cl
    if e.b.k == "ifx" then
      local x = E(e.b)
      b = J(F(lead(x), "do return ("), x, ") end")
      cl = 0
    else
      b, cl = body(e.b, "value")
    end
    local f = J(F(e.l, "(function() if "), cb(c), " then ", a, " else ", b, F(cl, " end return nil end)()"))
    f.call = true
    f.iife = true
    return f
  end
  local wn = 0
  local function emitwhen(e, bv, stmtform)  -- bv: the branches give the value (a when as a value, or the last statement of a lambda)
    local valued, w = e.valued and not stmtform, nil  -- stmtform: a value when written as statements that assign or return (no closure)
    if e.subj then
      wn = wn + 1
      w = "__w" .. wn
    end
    local o = J(F(e.l, (valued and "(function() " or "do ") .. (w and "local " .. w .. " = " or "")))
    if w then
      o = J(o, E(e.subj), "; ")
    end
    local first = true
    for _, arm in ipairs(e.arms) do
      if arm.els then
        o = J(o, first and F(arm.l, "if true then ") or F(arm.l, " else "))
      else
        local c
        for _, cd in ipairs(arm.conds) do
          local x = not cd.istype and E(cd.e)
          local t
          if cd.istype then
            t = istest(F(arm.l, w), cd.istype)
            if cd.neg then
              t = J(F(arm.l, "(not "), t, ")")
            end
          elseif cd.isin then
            t = J(F(lead(x), cd.neg and "(not __d.has(" or "__d.has("), x, ", " .. w .. (cd.neg and "))" or ")"))
          elseif w then
            t = J(F(lead(x), "__d.weq(" .. w .. ", "), x, ", 'a when branch')")
          else
            t = cb(x)
          end
          c = c and J(c, " or ", t) or t
        end
        o = J(o, F(arm.l, first and "if " or " elseif "), c, " then ")
      end
      o = J(o, (body(arm.b, bv)))
      first = false
    end
    if first then
      return J(o, F(e.close, valued and "return nil end)()" or "end"))
    end
    return J(o, F(e.close, valued and " end return nil end)()" or " end end"))
  end
  EX.when = function(e)
    local f = emitwhen(e, "value")
    f.call = true
    f.iife = true
    return f
  end
  -- a value if/when where its value is assigned or returned: statements, not a closure per evaluation.
  -- bv: {to = lua} assigns the value, {ret = tag} or true returns it
  local function isvalueif(e)
    return e.k == "ifx" or (e.k == "when" and e.valued)
  end
  function valuestmt(e, bv)
    if e.k == "when" then
      return emitwhen(e, bv, true)
    end
    local a = body(e.a, bv)
    local b, cl
    if isvalueif(e.b) and e.b.k == "ifx" then
      b = valuestmt(e.b, bv)
      cl = 0
    else
      b, cl = body(e.b, bv)
    end
    return J(F(e.l, "if "), cb(E(e.c)), " then ", a, " else ", b, F(cl, " end"))
  end
  EX.block = function(e)
    for _, x in ipairs(e.subs) do
      local f = E(x.node)
      if x.paren then
        f = J("(", f, ")")
      end
      fill(x, f)
    end
    local chain = {}
    for i, c in ipairs(e.chain) do
      local a = {}
      for j, x in ipairs(c.args) do
        a[j] = E(x)
      end
      if c.args.named then
        a.named = {}
        for j, x in ipairs(c.args.named) do
          a.named[j] = {n = x.n, at = x.at, f = E(x.e)}
        end
      end
      chain[i] = {n = c.n, at = c.at, args = a}
    end
    local f = e.L.lower(C, e.b, e.node, chain)
    f.runstmt = e.b.stmt and f.runstmt
    return f
  end
  EX.get = function(e)
    local o = E(e.o)
    local f = J(F(lead(o), e.safe and "__d.sget(" or "__d.get("), o, ", " .. q(e.m) .. ")")
    f.call = true
    return f
  end
  EX.idx = function(e)
    local o, i = E(e.o), E(e.i)
    local f = J(F(lead(o), "__d.idx("), o, ", ", i, ")")
    f.call = true
    return f
  end
  EX.nn = function(e)
    local x = E(e.e)
    local f = J(F(lead(x), "__d.nn("), x, ")")
    f.call = true
    return f
  end
  local DROPS
  DROPS, lamshape, shapelit = operators({
    ANYOPTS = ANYOPTS, ARITH = ARITH, C = C, E = E, EX = EX, F = F, HTTPOPTS = HTTPOPTS, J = J, KINDM = KINDM,
    KINDNAME = KINDNAME, KINDOPTS = KINDOPTS, KINDPROP = KINDPROP, NOSET = NOSET, NT = NT, OPTNAMES = OPTNAMES,
    PREARITY = PREARITY, PRELUDEOPTS = PRELUDEOPTS, TY = TY, cb = cb, concat = concat, fail = fail, istest = istest,
    joinargs = joinargs, lead = lead, lenient = lenient, lineof = lineof, nearhint = nearhint,
    otherhint = otherhint, prologue = prologue, q = q, set = set
  })

  -- statements: each gives {f = frag, e = frag of an expression statement}
  local function emitif(s, bv)
    local o, cl
    for i, arm in ipairs(s.arms) do
      local c = E(arm.c)
      local b
      b, cl = body(arm.b, bv)
      if i == 1 then
        o = J(F(s.l, "if "), cb(c), " then ", b)
      else
        o = J(o, F(arm.el, " elseif "), cb(c), " then ", b)
      end
    end
    if s.els then
      local b
      b, cl = body(s.els.b, bv)
      o = J(o, F(s.els.el, " else "), b)
    end
    return J(o, F(cl, " end"))
  end
  local function emitparams(s)
    local names, pre = {}, {}
    for _, p in ipairs(s.params) do
      names[#names + 1] = p.v.lua
      local x = p.v.lua
      if p.default then
        pre[#pre + 1] = J(" if " .. x .. " == nil then " .. x .. " = ", E(p.default), " elseif " .. x .. " == __d.NUL then " .. x .. " = nil end")
      end
    end
    for _, p in ipairs(s.params) do
      if p.tyspec then
        pre[#pre + 1] = F(0, tyline(p.v.lua, p.tyspec, (s.k == "data" and "property " or "parameter ") .. p.n .. " of " .. s.n, p.default))
      end
    end
    return names, pre
  end
  -- a fun with defaults: the arguments a call must give, for a declared function type (val g: (A) -> R = f), and its defaulted
  -- parameters, whose given nulls its value marks (__d.defs, __d.fv; a given null comes as __d.NUL, spec/10)
  local function needs(s)
    local n, d = 0, {}
    for i, p in ipairs(s.params) do
      if not p.default then
        n = i
      else
        d[#d + 1] = "[" .. i .. "] = true"
      end
    end
    local o = #d > 0 and " __d.defs(" .. s.v.lua .. ", {" .. concat(d, ", ") .. "})" or ""
    if n == #s.params then
      return o
    end
    return " __d.need(" .. s.v.lua .. ", " .. n .. ")" .. o
  end
  local function head(s)  -- a top-level one is a name of the file (or of the session); a ready-check wraps it
    local v = s.v
    if v.fwd and (not s.top or not ses.names[s.n]) then
      return v.lua .. " = __d.define(" .. v.lua .. ", function(", ")"
    end  -- fills the stub
    if not s.top then
      return "local function " .. v.lua .. "(", ""
    end
    if s.rd then
      return v.lua .. " = __d.early(" .. q(s.n) .. ", " .. q(s.rd.n) .. ", " .. s.rd.line .. ", function(", ")"
    end
    return v.lua .. " = function(", ""
  end
  ES.fun = function(s)
    local names, pre = emitparams(s)
    names = FN.hide(s.l, names, s.n)
    local bodyf, cl
    if s.e and isvalueif(s.e) then
      bodyf = J(valuestmt(s.e, {ret = false}), " return nil")
      cl = 0
    elseif s.e then
      local x = E(s.e)
      bodyf = J(F(lead(x), "return ("), x, ") ")
      cl = 0
    else
      bodyf = J(emitstmts(s.body, false), s.rtyspec and "return __d.ty(nil, " .. q(s.rtyspec) .. ", " .. q("the value of " .. s.n) .. ")" or "return nil")
      cl = s.cl
    end
    local h, tail = head(s)
    return {f = J(F(s.l, h .. concat(names, ", ") .. ") "), J(table.unpack(pre)), " ", bodyf, F(cl, " end" .. tail .. needs(s)))}
  end
  ES.data = function(s)  -- data class P(val x, val y = 0): a constructor; the value is a map that knows its class
    local names, pre = emitparams(s)
    local hnames = FN.hide(s.l, names, s.n)
    local keys, vars, tys = {}, {}, {}
    for i, p in ipairs(s.params) do
      keys[i] = q(p.n)
      if p.var then
        vars[#vars + 1] = p.n
      end
      if p.tyspec then
        tys[#tys + 1] = "[" .. q(p.n) .. "] = " .. q(p.tyspec)
      end
    end
    -- the declared types go with the keys: a var property and copy() check them (lib/rt/dshcore.lua regclass)
    if #tys > 0 then
      keys[#keys + 1] = "ty = {" .. concat(tys, ", ") .. "}"
    end
    local h, tail = head(s)
    if ses and s.top and not s.v.fwd then
      h, tail = s.v.lua .. " = __d.ctor(" .. q(s.v.params.cid) .. ", function(", ")"
    end  -- is P on a later line asks the class P is then
    local o = J(F(s.l, h .. concat(hnames, ", ") .. ")"))
    for _, x in ipairs(pre) do
      o = J(o, x)
    end
    return {f = J(o, " return __d.rec(" .. q(s.n) .. ", " .. q(s.v.params.cid) .. ", " .. q(concat(vars, " ")) .. ", {"
      .. concat(keys, ", ") .. "}" .. (#names > 0 and ", " .. concat(names, ", ") or "") .. ") end" .. tail .. needs(s))}
  end
  local function withjump(s, f, target)
    if not s.jump then
      return f
    end
    return {f = J(f.f, F(s.jump.l, " if " .. target .. " == nil then "), ES[s.jump.k](s.jump).f, " end")}
  end
  EX.throwx = function(e)
    local f = J(F(e.l, "__d.throw("), E(e.e), ")")
    f.call = true
    return f
  end
  EX.rawlua = function(e)
    return F(0, e.v)
  end
  ES.decl = function(s)  -- val x = a ?: return x: the jump sees the outer x, so a temp holds a first
    if s.jump and (s.jumpref or s.tyj) then
      local v = s.v
      local val = s.tyj and "__d.ty(__j, " .. q(s.tyj) .. ", " .. q(s.tyw) .. ")" or "__j"
      return {f = J(F(s.l, "local __j = "), E(s.e), F(s.jump.l, " if __j == nil then "), ES[s.jump.k](s.jump).f, " end " .. loc(v) .. v.lua .. " = " .. val)}
    end
    return withjump(s, ES.decl0(s), s.v.lua)
  end
  ES.decl0 = function(s)
    local v = s.v
    local lc = loc(v)
    if not s.e then
      return {f = F(s.l, lc .. v.lua .. (lc == "" and " = nil" or ""))}
    end
    -- the branches assign a temp (a branch may declare a name that hides the target), then the target takes it
    if isvalueif(s.e) and not s.selfref then
      return {f = J(F(s.l, (lc == "" and "" or lc .. v.lua .. "; ") .. "do local __v; "), valuestmt(s.e, {to = "__v"}), " " .. v.lua .. " = __v end")}
    end
    return {f = J(F(s.l, lc .. v.lua .. " = "), E(s.e))}
  end
  ES.destr = function(s)
    local lua = {}
    for i, v in ipairs(s.vs) do
      lua[i] = v.lua
    end
    local ck = ""
    for i, v in ipairs(s.vs) do
      if v.tyspec then
        ck = ck .. tyline(v.lua, v.tyspec, s.kind .. " " .. v.n)
      end
    end
    -- names on both sides of the 100th top-level one: the locals are declared first, then all are assigned
    local lc, mixed = {}, false
    for _, v in ipairs(s.vs) do
      if loc(v) == "" then
        mixed = true
      else
        lc[#lc + 1] = v.lua
      end
    end
    local head = not mixed and "local " or #lc > 0 and "local " .. concat(lc, ", ") .. "; " or ""
    return {f = J(F(s.l, head .. concat(lua, ", ") .. " = __d.unpack(" .. #lua .. ", "), E(s.e), ")" .. ck)}
  end
  ES.nop = function(s)
    return {f = F(s.l, "")}
  end
  ES.when = function(s, bv)
    return {f = emitwhen(s, bv)}
  end
  ES["if"] = function(s, bv)
    return {f = emitif(s, bv)}
  end
  local function loopbody(s, header)
    local b, cl = body(s.body, false)
    return J(header, " ", b, s.used and (" ::" .. s.label .. ":: ") or " ", F(cl, "end"))
  end
  ES["while"] = function(s)
    return {f = loopbody(s, J(F(s.l, "while "), cb(E(s.c)), " do"))}
  end
  ES["for"] = function(s)
    local x = E(s.e)
    local lua = {}
    for i, n in ipairs(s.names) do
      lua[i] = n.v.lua
    end
    local header
    if #lua == 1 and x.range then
      local ia, ib = x.range.a, x.range.b  -- integer literals need no check
      local function chk(e)
        local t = #e == 1 and e[1][2]
        if type(t) == "string" and t:find("^%-?%d+$") then
          return e
        end
        return J("__d.ri(", e, ")")
      end
      local lit = #ib == 1 and type(ib[1][2]) == "string" and ib[1][2]:find("^%-?%d+$")
      header = J(F(s.l, "for " .. lua[1] .. " = "), chk(ia), ", ", (x.range.incl or lit) and chk(ib) or J("__d.ru(", ib,
        ")"), (x.range.incl or not lit) and "" or " - 1", " do")
    elseif #lua == 1 then
      header = J(F(s.l, "for __i, " .. lua[1] .. " in __d.each("), x, ") do")
    else
      header = J(F(s.l, "for __i, " .. concat(lua, ", ") .. " in __d.eachn(" .. #lua .. ", "), x, ") do")
    end
    if s.tyspec then
      header = J(header, tyline(lua[1], s.tyspec, "loop variable " .. s.names[1].n))
    end
    return {f = loopbody(s, header)}
  end
  ES.jump = function(s)
    if s.intry then
      return {f = F(s.l, s.w == "break" and "do return \"b\" end" or "do return \"c\" end")}
    end
    return {f = F(s.l, s.w == "break" and "break" or "goto " .. s.loop.label)}
  end
  ES.ret = function(s)
    local tag = s.intry and "\"r\", " or ""
    if s.e and isvalueif(s.e) then
      return {f = valuestmt(s.e, s.intry and {ret = true} or {ret = false})}
    end
    if not s.e then
      return {f = F(s.l, s.intry and "do return \"r\" end" or "do return end")}
    end
    return {f = J(F(s.l, "do return " .. tag .. "("), E(s.e), ") end")}
  end
  ES.throw = function(s)
    return {f = J(F(s.l, "__d.throw("), E(s.e), ")")}
  end
  ES.try = function(s, _, valued, lam)  -- valued: try as a value; try and catch bodies assign their last value to __r
    local d = s.disp  -- lam: the try ends a lambda, whose last line keeps a statement's meaning
    local bv = valued and {to = "__r", lam = lam} or false
    -- a try body's lines may be there for the error they raise (try { s.toInt() } catch …): no D36 in it
    intry = intry + 1
    local b0, last = body(s.body, bv)
    intry = intry - 1
    local o = J(F(s.l, (d and "do local __t, __v = " or "") .. "__d.try(function() "), b0, " end")
    local cs, typed = s.catches or {}, false
    for _, c in ipairs(cs) do
      if c.t then
        typed = true
      end
    end
    -- the catch body's parameter is __e, so that its key (FN) is never one of the script's functions
    if #cs == 1 and not typed then
      local c = cs[1]
      local b, cl = body(c.b, bv)
      last = cl
      o = J(o, F(c.l, ", function(__e) local " .. c.v.lua .. " = __e "), b, F(cl, " end"))
    elseif #cs > 0 then  -- catch clauses by kind: the first that takes the error runs; none: it goes on
      local conds = {}
      for i, c in ipairs(cs) do
        local b, cl = body(c.b, bv)
        last = cl
        local test = c.t and istest(F(c.l, "__e"), c.t) or F(c.l, "true")
        conds[i] = test
        o = J(o, F(c.l, i == 1 and ", function(__e) if " or " elseif "), test, F(c.l, " then local " .. c.v.lua .. " = __e "), b)
      end
      o = J(o, F(last, " end end"))
      local m = {}
      for i, t in ipairs(conds) do
        m[#m + 1] = i > 1 and " or " or ""
        m[#m + 1] = t
      end
      typed = J(F(last, ", function(__e) return "), J(table.unpack(m)), " end")
    else
      o = J(o, ", nil")
    end
    if s.fin then
      local b, cl = body(s.fin.b, false)
      last = cl
      o = J(o, F(s.fin.l, ", function() "), b, F(cl, " end"))
    elseif typed then
      o = J(o, ", nil")
    end
    if typed then
      o = J(o, typed)
    end
    o = J(o, ")")
    if d then
      local w = {}  -- on the line of the last }: carry out (or pass on) what the bodies returned
      if d.r then
        w[#w + 1] = "if __t == \"r\" then " .. (d.r == "local" and "return __v" or "return \"r\", __v") .. " end"
      end
      if d.b then
        w[#w + 1] = "if __t == \"b\" then " .. (d.b == "local" and "break" or "return \"b\"") .. " end"
      end
      if d.c then
        w[#w + 1] = "if __t == \"c\" then " .. (d.c == "local" and "goto " .. s.loop.label or "return \"c\"") .. " end"
      end
      o = J(o, F(last, " " .. concat(w, " ") .. " end"))
    end
    return {f = o}
  end
  ES.assign = function(s)  -- x = a ?: break: x keeps its value when a is null
    if not s.jump then
      return ES.assign0(s)
    end
    local rhs = s.rhs
    s.rhs = {k = "rawlua", v = s.tyj and "__d.ty(__j, " .. q(s.tyj) .. ", " .. q(s.tyw) .. ")" or "__j"}
    local a = ES.assign0(s)
    s.rhs = rhs
    return {f = J(F(s.l, "do local __j = "), E(rhs), F(s.jump.l, " if __j == nil then "), ES[s.jump.k](s.jump).f, F(s.l, " end "), a.f, " end")}
  end
  ES.assign0 = function(s)
    local lv, op = s.lv, s.op and ARITH[s.op]
    -- x = if …, x += if …: statements into a temp (the old x read first), then x; a[i] = if … and o.f = if … keep the
    -- closure, so the target is evaluated before the right side, as with any other right side
    if s.rhs and isvalueif(s.rhs) and lv.k == "name" then
      local nm = EX.name(lv)
      if not op then
        return {f = J(F(s.rhs.l, "do local __v; "), valuestmt(s.rhs, {to = "__v"}), " ", nm, " = __v end")}
      end
      return {f = J(F(s.rhs.l, "do local __o, __v = "), F(s.rhs.l, lv.v and lv.v.lua or text(nm)), "; ", valuestmt(s.rhs,
        {to = "__v"}), " ", nm, " = __d." .. op .. "(__o, __v) end")}
    end  -- x += if …: the old x first
    local function rhs()
      return s.rhs and E(s.rhs) or F(0, "1")
    end
    if lv.k == "name" then
      local nm = EX.name(lv)
      local r = rhs()
      local k = op and (op == "add" or op == "sub" or op == "mod") and s.rhs and s.rhs.k == "num"
        and tostring(s.rhs.v):find("^%d+$") and math.tointeger(tonumber(s.rhs.v))
      -- x++ and x-- (no right side) step by the literal 1
      if op and not s.rhs and (op == "add" or op == "sub") then
        k = 1
      end
      if k and k > 0 then
        op = op .. "k"
      end  -- i += 1: the literal path of EX.arith
      if op then
        return {f = J(nm, " = ", F(lead(nm), "__d." .. op .. "("), F(lead(nm), lv.v and lv.v.lua or text(nm)), ", ", r, ")")}
      end
      return {f = J(nm, " = ", r)}
    end
    local o = E(lv.o)
    if lv.k == "idx" then
      local i = E(lv.i)
      local r = rhs()
      if op then
        return {f = J(F(lead(o), "do local __t, __k = "), o, ", ", i,
          "; local __x = __d.idx(__t, __k); __d.seti(__t, __k, __d." .. op .. "(__x, ", r, ")) end")}
      end  -- the old value before the right side (Kotlin)
      return {f = J(F(lead(o), "__d.seti("), o, ", ", i, ", ", r, ")")}
    end
    local r = rhs()
    if op then
      return {f = J(F(lead(o), "do local __t = "), o, "; local __x = __d.get(__t, " .. q(lv.m) .. "); __d.setf(__t, "
        .. q(lv.m) .. ", __d." .. op .. "(__x, ", r, ")) end")}
    end
    return {f = J(F(lead(o), "__d.setf("), o, ", " .. q(lv.m) .. ", ", r, ")")}
  end
  -- a value surely pure, dropped as a statement: s.trim(), xs.sorted(), a == b, a + 1
  -- on a receiver whose kind is not known, toList() may read a Sequence: that is an effect
  local READS = set"toList toMutableList"
  local PUREM = set"trim trimStart trimEnd trimIndent uppercase lowercase toAscii replace replaceFirst substring take \z
    drop takeLast dropLast sorted sortedBy sortedDescending sortedByDescending reversed distinct map mapIndexed \z
    mapNotNull filter filterNot filterNotNull filterIndexed plus minus split lines padStart padEnd removePrefix \z
    removeSuffix toInt toLong toDouble toString toList toMutableList joinToString isEmpty isNotEmpty isBlank startsWith \z
    endsWith flatten zip chunked groupBy associateBy partition"
  local DROPK = {eq = "a comparison", cmp = "a comparison", arith = "arithmetic", str = "a string", num = "a number",
    bool = "a Boolean", list = "a list", map = "a map", emptymap = "a map"}
  local function dropped(e)
    if e.k == "mcall" and PUREM[e.m] and not e.safe and (e.okind and KINDM[e.okind] and KINDM[e.okind][e.m] or not e.okind and not READS[e.m]) then
      return "the value of ." .. e.m .. "() is dropped: it gives a new value and changes nothing" .. (e.m == "map"
        and "; for its effects write forEach { }" or "; keep it (x = x." .. e.m .. "(…)) or use it")
    end
    local w = DROPK[e.k]
    if not w then
      return nil
    end
    -- File("conf") / name: a path, which does nothing on its own (blind test 185: the write was left out)
    local f = e
    while f.k == "arith" and f.op == "/" do
      f = f.a
    end
    if f ~= e and f.k == "call" and f.f.k == "name" and f.f.n == "File" then
      return "a path on its own line is dropped: File(…) / name only names the file; to write it: (File(…) / name).writeText(text)"
    end
    if e.k == "eq" then
      return "the answer of '" .. e.op .. "' is dropped" .. (e.op == "==" and "; to assign write =" or "") .. "; for a check write assert(…) or if (…)"
    end
    return w .. " on its own line is dropped: its value is never used"
  end
  local exprstmt
  -- checked after the line compiles, so an error found there (D22 …) is the one shown
  ES.expr = function(s, bv)
    local r = exprstmt(s, bv)
    if not bv and not ses and not s.jump and intry == 0 then
      local why = dropped(s.e)
      if why then
        failline(s.l, "D36", why)
      end
    end
    return r
  end
  exprstmt = function(s, bv)
    if s.e.k == "lambda" and not bv then
      failline(s.l, "D35", "a lambda that nobody calls: { … } on its own line is a lambda in dialectsh script (as in \z
        Kotlin), not a block, so its code would never run; for a scope write if (true) { … }, or a function")
    end
    if s.jump then
      if bv then
        fail(s.jump.at, "D2", "'" .. (s.jump.w or "return")
          .. "' after ?: where a value is needed; give it a name first: val x = a ?: " .. (s.jump.w or "return"))
      end
      return {f = J(F(s.l, "if "), E(s.e), F(s.jump.l, " == nil then "), ES[s.jump.k](s.jump).f, " end")}
    end
    local valuectx = bv == "value" or (type(bv) == "table" and not bv.lam)  -- bv.lam: the last line of a lambda, inside its try
    local tail = bv == true or (type(bv) == "table" and bv.lam)
    -- grouping decides nothing (spec/10 "Transparent grouping"): a command block in parentheses as a statement or a
    -- lambda's last line would capture the output and drop it, so it is an error
    local px = s.e
    while px.k == "paren" do
      px = px.e
    end
    if px ~= s.e and px.k == "block" and px.L.commands and not valuectx then
      local ans = false
      for _, c in ipairs(px.chain) do
        if ANSWER[c.n] or c.n == "start" then
          ans = true
        end
      end
      if not ans then
        failline(s.l, "D29", "parentheses do not capture a command's output: write " .. px.b.name ..
          " { … }.text() for the output, or drop the parentheses to run it")
      end
    end
    -- x.let { … } whose value nobody uses (a statement, the last line of a lambda whose value is dropped)
    if px.k == "mcall" and not valuectx and not (tail and curlambda and curlambda.uses and not curlambda.stmtok) then
      px.dropped = true
    end
    if px.k == "call" and not valuectx then
      px.discard = true
    end  -- a statement (or a lambda's last line): no value is needed
    -- the last statement of a valued body is its value; a command block only when it asks for an answer (.text() …):
    -- `task("b") { run { make } }` still runs make with its output on the terminal
    if bv and s.e.k == "block" and s.e.b.stmt then
      local ask = not s.e.L.commands or valuectx  -- a branch of an if or when used as a value captures, as fun f() = run { } does
      for _, c in ipairs(s.e.chain) do
        if ANSWER[c.n] then
          ask = true
        end
        if c.n == "start" and bv == true and curlambda and not curlambda.drops then
          ask = true
        end
      end  -- xs.map { run { … }.start() }: the jobs are the value
      if ask then
        s.e.b.stmt = false
        s.e.b.ctx = "value"
      end
    end
    local x = E(s.e)
    local f = x
    local first = x[1] and x[1][2]
    if not x.call or x.iife or (type(first) == "string" and sub(first, 1, 1) == "(") then
      f = J(F(lead(x), "__d.nop("), x, ")")
    end
    if x.runstmt then
      return {f = x}
    end
    return {f = f, e = x}
  end
  -- a lambda's last try where one body ends in a value and another ends without one (a statement, a command alone, a call
  -- that gives nothing): when it fails, or when it does not, the lambda's value is a quiet null
  local NOVALUEPRE = {println = true, print = true, eprintln = true, eprint = true, onExit = true, assert = true, sleep = true, exit = true}
  local gives
  function gives(b)  -- true: a value; false: none; nil: cannot tell here
    local s = b.stmts[#b.stmts]
    if not s then
      return false
    end
    if s.k == "try" then
      local g = gives(s.body)  -- a nested try: what all its bodies give, if they agree
      for _, c in ipairs(s.catches or {}) do
        if gives(c.b) ~= g then
          return nil
        end
      end
      return g
    end
    local function agree(bs)
      local g = gives(bs[1])
      for i = 2, #bs do
        if gives(bs[i]) ~= g then
          return nil
        end
      end
      return g
    end
    if s.k == "if" then
      if not s.els then
        return false
      end
      local bs = {}
      for _, a in ipairs(s.arms) do
        bs[#bs + 1] = a.b
      end
      bs[#bs + 1] = s.els.b
      return agree(bs)
    end
    if s.k == "when" then
      if not s.haselse then
        return false
      end
      local bs = {}
      for _, a in ipairs(s.arms) do
        bs[#bs + 1] = a.b
      end
      return agree(bs)
    end
    if STMTWORD[s.k] then
      return false
    end
    if s.k ~= "expr" then
      return nil
    end
    local x = s.e
    if x.k == "block" then
      if not x.L.commands then
        return true
      end
      for _, c in ipairs(x.chain) do
        if ANSWER[c.n] then
          return true
        end
      end
      return false
    end
    if x.k == "call" and x.f.k == "name" then
      if x.f.v and x.f.v.novalue then
        return false
      end
      if x.f.pre and NOVALUEPRE[x.f.n] then
        return false
      end
    end
    if x.k == "mcall" and DROPS[x.m] then
      return false
    end
    if x.k == "ifx" or x.k == "when" or x.k == "tryx" then
      return nil
    end
    return true
  end
  -- lam: the lambda the try ends; one whose value is used inline is D28, one stored or passed on is marked when it is
  -- made (EX.lambda, __d.mixtry), and a library method that uses its value refuses it, as for a command alone (D29)
  function mixedtry(s, lam)
    local bodies = {{b = s.body, w = "the try"}}
    for _, c in ipairs(s.catches or {}) do
      bodies[#bodies + 1] = {b = c.b, w = "the catch", l = c.l}
    end
    local yes, no
    for _, x in ipairs(bodies) do
      local g = gives(x.b)
      if g == true then
        yes = yes or x
      elseif g == false then
        no = no or x
      end
    end
    if yes and no and not lam.uses then
      lam.mixtry = lam.mixtry or {yes.w, no.w}
    elseif yes and no then
      local last = no.b.stmts[#no.b.stmts]
      failline(last and last.l or no.l or s.l, "D28", "this lambda ends in a try where " .. yes.w .. " gives a value and " .. no.w ..
        " gives none, so the lambda's value would be a quiet null " .. (no.w == "the catch" and "when it fails" or "when it works") ..
        "; end " .. no.w .. " with a value (null if that is meant)")
    end
  end
  -- a fun's stub before its definition: the arguments a call must give and its parameters, for a declared function
  -- type and a map's method (as the function itself tells them once defined)
  local function stubneed(s)
    if s.k ~= "fun" or not s.params then
      return ""
    end
    local n, d = 0, {}
    for i, p in ipairs(s.params) do
      if not p.default then
        n = i
      else
        d[#d + 1] = "[" .. i .. "] = true"
      end
    end
    return ", " .. n .. ", " .. #s.params .. (#d > 0 and ", {" .. concat(d, ", ") .. "}" or "")
  end
  -- valued: the last statement is the value (an expression; a statement if or when gives the value of its branches)
  function emitstmts(l, valued)
    local o = {}
    for _, s in ipairs(l) do
      if (s.k == "fun" or s.k == "data") and s.v and s.v.fwd and not (s.top
        and ses.names[s.n]) then  -- named by a function above its definition (a prompt line keeps an earlier line's)
        o[#o + 1] = {0, {f = F(l[1].l, loc(s.v) .. s.v.lua .. " = __d.notyet(" .. q(s.n) .. ", " .. (ses and s.top and "nil" or s.l) .. stubneed(s) .. ") ")}}
      end
    end
    for i, s in ipairs(l) do
      local cl, it = curlambda, intry
      local ok, e = true, nil
      if CK.on then
        ok, e = pcall(CK.emitone, o, l, i, s, valued)
      else
        CK.emitone(o, l, i, s, valued)
      end
      if not ok then
        CK.keep(e)
        curlambda, intry = cl, it
      end
    end
    return o
  end
  function CK.emitone(o, l, i, s, valued)
    local bv = i == #l and valued  -- true (a lambda) or "value" (a branch of an if or when used as a value)
    if bv and s.k == "expr" and isvalueif(s.e) then
      o[#o + 1] = {0, {f = valuestmt(s.e, bv)}}
      o[#o + 1] = {0, " "}  -- its branches give the value
    elseif (bv == true or (type(bv) == "table" and bv.lam)) and s.k == "try" then  -- a lambda's last try gives its value, as a lambda's last line would
      if bv == true and curlambda and not curlambda.unused and not curlambda.drops then
        mixedtry(s, curlambda)
      end
      local x = EX.tryx({s = s, l = s.l, lam = true})
      o[#o + 1] = {0, {f = bv == true and J(F(s.l, "do return ("), x, ") end ") or J(F(s.l, bv.to .. " = ("), x, ") ")}}
    else
      -- a lambda's normal exit that ends in a command block alone (also the last line of a branch or a try body that ends
      -- it): D29 where its value is used inline; elsewhere the lambda is registered when it is made (EX.lambda,
      -- __d.cmdtail) and a library method that uses its value refuses it before the first call
      if (bv == true or (type(bv) == "table" and bv.lam)) and curlambda and s.k == "expr" and s.e.k == "block" and s.e.b.stmt and s.e.L.commands then
        local start = false
        for _, c in ipairs(s.e.chain) do
          if c.n == "start" or ANSWER[c.n] then
            start = true
          end
        end
        if not start and curlambda.uses and not curlambda.stmtok then
          failline(s.l, "D29", "this lambda's value is used, but it ends in " .. s.e.b.name .. " { }, which runs the command and gives null; " ..
            "write " .. s.e.b.name .. " { … }.ok() for a test, .text() for the output, .status() for the exit status")
        end
        if not start then
          curlambda.cmdtail = curlambda.cmdtail or s.e.b.name
        end
      end
      local r = ES[s.k](s, bv)
      -- a lambda that ends in x.let { … } (or ifEmpty) whose lambda can end in a command alone can end in it too
      if (bv == true or (type(bv) == "table" and bv.lam)) and curlambda and s.k == "expr" then
        local px = s.e
        while px.k == "paren" do
          px = px.e
        end
        local lam = px.k == "mcall" and (px.m == "let" or px.m == "ifEmpty") and px.args[#px.args]
        if lam and lam.k == "lambda" and lam.cmdtail then
          curlambda.cmdtail = curlambda.cmdtail or lam.cmdtail
        end
        if lam and lam.k == "name" and #px.args == 1 and lam.v and (lam.v.kind == "val" or lam.v.kind == "var" or lam.v.kind == "param") then
          curlambda.cmdfrom = lam
        end
      end
      -- each statement is one nested piece (written in place, not copied again by every block around it)
      if bv and r.e and type(bv) == "table" and bv.to then
        o[#o + 1] = {0, {f = J(F(lead(r.e), bv.to .. " = ("), r.e, ") ")}}
      elseif bv and r.e and type(bv) == "table" and bv.ret then
        o[#o + 1] = {0, {f = J(F(lead(r.e), "do return \"r\", ("), r.e, ") end ")}}
      elseif bv and r.e then
        o[#o + 1] = {0, {f = J(F(lead(r.e), "do return ("), r.e, ") end ")}}  -- ( ): no tail call, so errors keep this line
      else
        o[#o + 1] = {0, {f = r.f}}
        o[#o + 1] = {0, " "}
      end
    end
  end

  -- the map of functions as a comment on the last line (lib/rt/sh.lua reads the last one): " --dsh:fns:3.1.x.f,7.v..".
  -- Always there, so the text of a string on that line is never taken for it
  local function fnmark()
    local o = {}
    for i, k in ipairs(FN.order) do
      o[i] = k .. "." .. FN.at[k]
    end
    return " --dsh:fns:" .. concat(o, ",")
  end
  local out
  if spilled then
    table.insert(prologue, 1, "local __g = {}")
  end
  C.ratflush()
  if value then
    local x = E(value)
    out = J(F(lead(x) > 0 and lead(x) or 1, probe and "__d.probe((" or "__d.println(("), x, probe and "), " .. q(probe) .. ")" or "))")
  elseif hoist then
    -- a top-level statement; under --check its error is kept and the next one is made
    function CK.emittop(s)
      if not CK.on then
        return ES[s.k](s, false).f
      end
      local cl, it = curlambda, intry
      local ok, r = pcall(ES[s.k], s, false)
      if ok then
        return r.f
      end
      CK.keep(r)
      curlambda, intry = cl, it
      return F(s.l, "")
    end
    -- the functions are defined before line 1 runs: line 1 jumps to the first, each jumps to the next, the last back to
    -- line 1; when the text reaches a definition later, it steps over it. Bodies stay on their own lines.
    local o, n, k = {}, 0, #tops
    for _, s in ipairs(tree) do
      local f = CK.emittop(s)
      if s.k == "fun" or s.k == "data" then
        n = n + 1
        f = J(F(s.l, "goto __k" .. n .. " ::__h" .. n .. ":: "), f, " goto " .. (n == k and "__b" or "__h" .. (n + 1)) .. " ::__k" .. n .. "::")
      end
      local m = marks[s.at]
      if m and (s.k == "decl" or s.k == "destr") then
        f = J(f, "; " .. concat(m, "; "))
      end
      o[#o + 1] = {0, {f = f}}
      o[#o + 1] = {0, " "}
    end
    local ns = {}
    for _, v in ipairs(top.order) do
      if sub(v.lua, 1, 4) ~= "__g." then
        ns[#ns + 1] = v.lua
      end
    end
    out = J(F(1, "local " .. concat(ns, ", ") .. "; "), #prologue > 0 and F(1, concat(prologue, "; ") .. "; ") or nil, F(1, "goto __h1 ::__b:: "), o)
    prologue = resetprologue()
  else
    out = emitstmts(tree, false)
  end
  -- a script's tasks run when its body ends
  if not ses then
    local z = #src
    if sub(src, z, z) == "\n" then
      z = z - 1
    end
    out = J(out, F(lineof(z > 0 and z or 1), "; __d.finish()" .. fnmark()))
  end
  C.ratflush()
  if #prologue > 0 then
    out = J(F(1, concat(prologue, "; ") .. "; "), out)
  end
  return write(out)
end

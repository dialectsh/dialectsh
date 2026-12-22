-- SPDX-License-Identifier: MIT
-- Call, method and operator emitters for lib/fe_dsh.lua. I holds the shared locals.
return function(I)
  local ANYOPTS, ARITH, C, E, EX, F = I.ANYOPTS, I.ARITH, I.C, I.E, I.EX, I.F
  local HTTPOPTS, J, KINDM, KINDNAME, KINDOPTS, KINDPROP = I.HTTPOPTS, I.J, I.KINDM, I.KINDNAME, I.KINDOPTS, I.KINDPROP
  local NOSET, NT, OPTNAMES, PREARITY, PRELUDEOPTS, TY = I.NOSET, I.NT, I.OPTNAMES, I.PREARITY, I.PRELUDEOPTS, I.TY
  local cb, concat, fail, istest, joinargs, lead = I.cb, I.concat, I.fail, I.istest, I.joinargs, I.lead
  local lenient, lineof, nearhint, otherhint, prologue, q = I.lenient, I.lineof, I.nearhint, I.otherhint, I.prologue, I.q
  local set = I.set
  local lamshape, shapelit
  -- consumers that drop a lambda's value: a mixed try at its end is fine there (D28 is for lambdas whose value may be used)
  local DROPS = {forEach = true, forEachIndexed = true, task = true, test = true, watch = true, ["repeat"] = true}
  -- consumers known to use a lambda's value: D28 is checked there only (a user's function may drop it). The runtime
  -- reads the same list (lib/pure/lamuse.lua); let, ifEmpty and getOrElse are the compiler's own (markdrops)
  local USES = set(require("lamuse") .. " let ifEmpty getOrElse")
  local MAPKV = set"forEach map filter mapValues mapKeys count"
  -- x?.let { run { … } } as a statement drops the lambda's value: no D29 there (dropped, from exprstmt), and so does
  -- ifEmpty; getOrElse is a statement as often as a value. The callback is the last argument: fold's first is its seed
  local function markdrops(n, a, dropped)
    for _, x in ipairs(a) do
      if x.k == "lambda" and x == a[#a] then
        x.drops, x.uses, x.stmtok = DROPS[n], USES[n], ((n == "let" or n == "ifEmpty") and dropped) or n == "getOrElse"
        x.unused = (n == "let" or n == "ifEmpty") and dropped
      end
    end
  end
  -- the static shape of a table map { } lambda (spec/16 §15.1): "same" (its
  -- parameter, or the parameter's copy(…)), a list of names (a map literal with literal keys, none twice), an if or
  -- when whose branches all give one shape; nil for anything else (the first result decides at run time)
  function lamshape(lam)
    local pv = lam.pv
    local function keysof(m)
      if m.k == "emptymap" then
        return {}
      end
      local ks, seen = {}, {}
      for i = 1, #m.items, 2 do
        local k, n = m.items[i], nil
        if k.k == "key" then
          n = k.s
        elseif k.k == "str" and #k.parts == 1 and k.parts[1].lit and not k.parts[1].node then
          n = k.parts[1].lit
        end
        if not n or n == "" or seen[n] then
          return nil
        end
        seen[n] = true
        ks[#ks + 1] = n
      end
      return ks
    end
    local function same(a, b)
      if a == nil or b == nil then
        return nil
      end
      if a == "same" or b == "same" then
        return a == b and a or nil
      end
      if #a ~= #b then
        return nil
      end
      for i = 1, #a do
        if a[i] ~= b[i] then
          return nil
        end
      end
      return a
    end
    local ofstmts, ofstmts1
    local vals = {}
    local function of(e)
      while e.k == "paren" do
        e = e.e
      end
      if e.k == "name" then
        if pv and e.v == pv then
          return "same"
        end
        local d = vals[e.n]
        if d and d ~= e then
          return of(d)
        end
        return nil
      end
      if e.k == "mcall" and e.m == "copy" and not e.safe and not e.trailonly and e.o.k == "name" and pv and e.o.v == pv then
        local a = e.args
        if a.copy or (#a == 1 and not a.named and (a[1].k == "map" or a[1].k == "emptymap") and keysof(a[1])) then
          return "same"
        end
        return nil
      end
      if e.k == "map" or e.k == "emptymap" then
        return keysof(e)
      end
      if e.k == "ifx" then
        return same(ofstmts(e.a.stmts), e.b.k == "ifx" and of(e.b) or e.b.stmts and ofstmts(e.b.stmts))
      end
      if e.k == "when" and e.haselse then
        local r = "?"
        for _, arm in ipairs(e.arms) do
          local s = ofstmts(arm.b.stmts)
          if r == "?" then
            r = s
          else
            r = same(r, s)
          end
          if r == nil then
            return nil
          end
        end
        return r ~= "?" and r or nil
      end
      return nil
    end
    function ofstmts(st)
      local s = st[#st]
      if not s then
        return nil
      end
      -- a name the block gives a val (val r = [b: it.a]; r) has the shape of its value, as the value written there
      local outer = vals
      vals = setmetatable({}, {__index = outer})
      for i = 1, #st - 1 do
        if st[i].k == "decl" and st[i].kind == "val" and st[i].e and not st[i].ty then
          vals[st[i].n] = st[i].e
        end
      end
      local r = ofstmts1(s)
      vals = outer
      return r
    end
    function ofstmts1(s)
      if s.k == "expr" then
        return of(s.e)
      end
      if s.k == "when" then
        return of(s)
      end
      if s.k == "if" and s.els then
        local r = ofstmts(s.els.b.stmts)
        for _, arm in ipairs(s.arms) do
          r = same(r, ofstmts(arm.b.stmts))
        end
        return r
      end
      return nil
    end
    return ofstmts(lam.body)
  end
  function shapelit(sh)
    if sh == "same" then
      return '"same"'
    end
    local t = {}
    for i, n in ipairs(sh) do
      t[i] = q(n)
    end
    return "{" .. concat(t, ", ") .. "}"
  end
  EX.mcall = function(e)
    if e.o.k == "num" and e.m == "toDouble" and #e.args == 0 and not e.trailonly and not e.args.copy and not e.args.named then
      local d = tonumber(e.o.v) * 1.0
      if d == math.huge then
        fail(e.o.at, "D2", "the number " .. e.o.v .. " is past the largest Double (1.7976931348623157e308)")
      end
      local t = string.format("%.17g", d)
      if not t:find("[.eEn]") then
        t = t .. ".0"
      end
      return F(e.o.l, "(" .. t .. ")")
    end
    local o, m, a = E(e.o), e.m, e.args
    e.okind = o.kind
    markdrops(m, a, e.dropped)
    -- a server is left out (spec/16 §11): D5 when the script compiles, as an unknown name
    if (m == "serve" or m == "socket") and e.o.k == "name" and e.o.n == "http" and e.o.pre then
      fail(e.at, "D5", "http has no method '" .. m .. "'; dialectsh scripts have no " .. (m == "serve" and "server" or "raw sockets"))
    end
    local tsh = m == "map" and not e.safe and not a.copy and a[#a] and a[#a].k == "lambda" and lamshape(a[#a]) or nil
    if tsh then
      a[#a].inmap = true
    end
    if not e.trailonly and o.kind and KINDM[o.kind] and not KINDM[o.kind][m] then
      fail(e.at, "D22", KINDNAME[o.kind] .. " has no method '" .. m .. "'" .. (KINDPROP[o.kind] and KINDPROP[o.kind][m]
        and "; it is a property: write ." .. m or (m == "toSet" or m == "toMutableSet") and NOSET or otherhint(o.kind, m)
        or m == "input" and o.kind == "list" and "; .input(…) feeds commands: jq takes its input as jq(value) { … }, awk \z
        as awk(files) { … } or a command's .input" or o.kind == "string" and m == "size" and "; its length is .length" or nearhint(KINDM[o.kind], m) or ""))
    end
    local fa = {}
    if a.copy then
      local kv = {}
      for _, x in ipairs(a.named) do
        kv[#kv + 1] = F(lineof(x.at), q(x.n))
        kv[#kv + 1] = E(x.e)
      end
      fa[1] = J(F(0, "__d.M("), joinargs(kv), ")")
    elseif a.named then
      -- options (spec/16 L1): on a receiver of a known kind the names are checked here; the box comes before the lambda
      local ko = o.kind and KINDOPTS[o.kind]
      -- http.get(…) and the other verbs on the prelude's http: the option names are checked here (lib/pure/dnet.lua's lists)
      if e.o.k == "name" and e.o.n == "http" and e.o.pre and HTTPOPTS[m] then
        for _, x in ipairs(a.named) do
          local ok = false
          for _, k in ipairs(HTTPOPTS[m]) do
            if k == x.n then
              ok = true
            end
          end
          if not ok then
            fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(HTTPOPTS[m], ", "))
          end
        end
      end
      if not (o.kind and KINDM[o.kind]) and not OPTNAMES[m] then
        fail(a.named[1].at, "D8", m .. " takes no options (no name = value); named arguments work for functions declared \z
          with fun (and copy) and for a method's options")
      end
      if not (o.kind and KINDM[o.kind]) and ANYOPTS[m] then
        for _, x in ipairs(a.named) do
          if not ANYOPTS[m][x.n] then
            fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(ANYOPTS[m], ", "))
          end
        end
      end
      if o.kind and KINDM[o.kind] then
        local acc = ko and ko[m]
        if not acc then
          fail(a.named[1].at, "D8", KINDNAME[o.kind] .. "'s " .. m .. " takes no options (no name = value)")
        end
        for _, x in ipairs(a.named) do
          local ok = false
          for _, k in ipairs(acc) do
            if k == x.n then
              ok = true
            end
          end
          if not ok then
            fail(x.at, "D8", m .. " has no option '" .. x.n .. "'; its options are " .. concat(acc, ", "))
          end
        end
      end
      local n = #a - (a.trail and 1 or 0)
      for i = 1, n do
        fa[i] = E(a[i])
      end
      local kv = {}
      for _, x in ipairs(a.named) do
        kv[#kv + 1] = F(lineof(x.at), q(x.n))
        kv[#kv + 1] = E(x.e)
      end
      fa[#fa + 1] = J(F(0, "__d.N("), joinargs(kv), ")")
      if a.trail then
        fa[#fa + 1] = E(a[#a])
      end
      local f
      if e.safe then
        f = J(F(lead(o), "__d.smt("), o, ", " .. q(m) .. ", function() return ", joinargs(fa), " end)")
      elseif tsh then
        f = J(F(lead(o), "__d.tmap("), o, ", " .. shapelit(tsh) .. ", false, ", joinargs(fa), ")")
      else
        f = J(F(lead(o), "__d.m("), o, ", " .. q(m) .. ", ", joinargs(fa), ")")
      end
      f.call = true
      return f
    else
      for i, x in ipairs(a) do
        fa[i] = E(x)
      end
    end
    -- x.let(f) whose value is used, with a function kept in a value: refused when it runs if f ends in a command alone
    if (m == "let" or m == "ifEmpty") and not e.dropped and #a == 1 and a[1].k ~= "lambda" then
      fa[1] = J(F(lead(fa[1]), "__d.cmduse("), fa[1], ", " .. q(m) .. ")")
    end
    local f
    -- a map's forEach/map/filter/mapValues pass k, v: a one-parameter lambda (Kotlin's entry) is refused there at run time
    local last = a[#a]
    local one = MAPKV[m] and last and last.k == "lambda" and last.one and #a == 1 and not a.copy
    local dm = one and "__d.m1(" or "__d.m("
    if tsh then
      f = J(F(lead(o), "__d.tmap("), o, ", " .. shapelit(tsh) .. ", " .. tostring(one and true or false) .. ", ", joinargs(fa), ")")
      f.call = true
      return f
    end
    if e.trailonly then
      f = J(F(lead(o), e.safe and (one and "__d.sm1(" or "__d.sm(") or dm), o, ", " .. q(m) .. ", ", joinargs(fa), ")")
    elseif e.safe and one then
      f = J(F(lead(o), "__d.sm1("), o, ", " .. q(m) .. ", ", joinargs(fa), ")")  -- a lambda has no effects to delay
    elseif e.safe and #fa > 0 then
      f = J(F(lead(o), "__d.smt("), o, ", " .. q(m) .. ", function() return ", joinargs(fa), " end)")  -- x?.f(args): args only when x is not null
    else
      f = J(F(lead(o), e.safe and "__d.sm(" or dm), o, ", " .. q(m), #fa > 0 and ", " or "", joinargs(fa), ")")
    end
    f.call = true
    return f
  end
  -- pure arguments: their order cannot be seen
  local PURE = {num = true, bool = true, null = true, lambda = true, emptymap = true}
  local function pure(x)
    if x.k == "str" then
      for _, p in ipairs(x.parts) do
        if p.node then
          return false
        end
      end
      return true
    end
    return PURE[x.k]
  end
  -- an argument given to defaulted parameter i: null is marked (__d.NUL); a literal null for a non-null type is D33; such a
  -- function used as a value is __d.fv(f), which marks the null arguments of every call (EX.name)
  function TY.given(e, v, i, x, f)
    if not v.params.req or v.params.req[i] then
      return f
    end
    local p = v.params.ps and v.params.ps[i]
    if TY.lit(x) == "null" then
      if p and p.ty and not p.ty.nullable then
        local ok, sp = pcall(TY.spec, p.ty)
        if ok and sp ~= "Unit" then
          local shown = sp:gsub("=[^|]*|", "")
          local what = (v.params.what == "data class" and "property " or "parameter ") .. p.n .. " of " .. (v.params.n or e.f.n)
          fail(x.at or e.at, "D33", what .. " is declared " .. shown .. ", but its value is null; declare it " .. shown
            .. "? if null is meant, or omit the argument for the default")
        end
      end
      return F(lead(f), "__d.NUL")
    end
    if f.num or f.str or f.bool or f.fn or x.k == "lambda" then
      return f
    end
    return J(F(lead(f), "__d.giv("), f, ")")
  end
  -- named arguments: a fun declared by name gets them in its parameters (missing ones are null, so defaults apply); they are
  -- evaluated in source order (bound first when that differs from the parameters' order); a prelude function gets them as a map
  -- before a trailing lambda (task("b", deps = ["a"]) { }). Returns the argument list, and the source-order values if bound first.
  local function namedcall(e, a)
    local callee = e.f.k == "name" and e.f
    local v = callee and callee.v
    if lenient then
      local l = {}
      for i = 1, #a do
        l[i] = E(a[i])
      end
      for _, x in ipairs(a.named or {}) do
        l[#l + 1] = E(x.e)
      end
      return l
    end
    if v and v.params then
      local slots, n, order, nodes = {}, #v.params, {}, {}
      local npos = #a - (a.trail and 1 or 0)
      local function sig()
        local t = {}
        for i, pn in ipairs(v.params) do
          t[i] = pn .. ((v.params.req and not v.params.req[i]) and " = …" or "")
        end
        return (v.params.what or "fun") .. " " .. (v.params.n or callee.n) .. "(" .. concat(t, ", ") .. ")"
      end
      if npos + (a.trail and 1 or 0) > n then
        fail(e.at, "D8", "too many arguments: " .. sig() .. " takes " .. n .. ", not " .. (npos + (a.trail and 1 or 0)))
      end
      for i = 1, npos do
        slots[i] = a[i]
        order[#order + 1] = i
      end
      for _, x in ipairs(a.named or {}) do
        local k
        for i, pn in ipairs(v.params) do
          if pn == x.n then
            k = i
          end
        end
        if not k then
          fail(x.at, "D8", "no parameter '" .. x.n .. "'")
        end
        if slots[k] then
          fail(x.at, "D8", "'" .. x.n .. "' is given twice")
        end
        slots[k] = x.e
        order[#order + 1] = k
      end
      if a.trail then
        if slots[n] then
          fail(e.at, "D8", "the trailing lambda and '" .. v.params[n] .. "' both give the last parameter")
        end
        slots[n] = a[#a]
        order[#order + 1] = n
      end
      if v.params.req then
        for i = 1, n do
          if v.params.req[i] and not slots[i] then
            fail(e.at, "D8", "no argument for '" .. v.params[i] .. "': " .. sig() .. (a.trail and i < n
              and "; a trailing lambda gives the last parameter" or ""))
          end
        end
      end
      local last = 0
      for i = 1, n do
        if slots[i] then
          last = i
        end
      end
      local prev, inorder = 0, true
      for _, k in ipairs(order) do
        if not pure(slots[k]) then
          if k < prev then
            inorder = false
          end
          prev = k
        end
      end
      local l = {}
      if inorder then
        for i = 1, last do
          l[i] = slots[i] and TY.given(e, v, i, slots[i], E(slots[i])) or F(0, "nil")
        end
        return l
      end
      local vals, ps, name = {}, {}, {}
      for j, k in ipairs(order) do
        ps[j] = "__a" .. j
        name[k] = ps[j]
        vals[j] = E(slots[k])
      end
      for i = 1, last do
        l[i] = name[i] and TY.given(e, v, i, slots[i], F(0, name[i])) or F(0, "nil")
      end
      return l, vals, ps
    end
    if callee and callee.pre then
      local po = PRELUDEOPTS[callee.n]
      if not po then
        fail(a.named[1].at, "D8", callee.n .. " takes no options (no name = value)")
      end
      do
        for _, x in ipairs(a.named) do
          local ok = false
          for _, k in ipairs(po.opts) do
            if k == x.n then
              ok = true
            end
          end
          if not ok then
            fail(x.at, "D8", callee.n .. " has no option '" .. x.n .. "'" .. (#po.opts > 0 and "; its options are "
              .. concat(po.opts, ", ") or "; it takes none"))
          end
        end
      end
      local l = {}
      for i = 1, #a - (a.trail and 1 or 0) do
        l[#l + 1] = E(a[i])
      end
      local kv = {}
      for _, x in ipairs(a.named) do
        kv[#kv + 1] = F(lineof(x.at), q(x.n))
        kv[#kv + 1] = E(x.e)
      end
      l[#l + 1] = J(F(0, "__d.N("), joinargs(kv), ")")
      if a.trail then
        l[#l + 1] = E(a[#a])
      end
      return l
    end
    fail(e.at, "D8", "named arguments need a function declared with fun, or one of the prelude")
  end
  EX.call = function(e)
    local v = e.f.k == "name" and e.f.v
    -- glob("$dir/*.txt"): the value's text is a name, not a pattern (as run { ls $dir/*.txt } keeps it)
    if e.f.k == "name" and e.f.pre and e.f.n == "glob" and e.args[1] and e.args[1].k == "str" then
      e.args[1].globq = true
    end
    if e.f.k == "name" and e.f.pre then
      markdrops(e.f.n, e.args)
      local most = PREARITY[e.f.n]
      if most and #e.args > most then
        fail(e.args[most + 1].at or e.f.at, "D8", e.f.n .. " takes " .. (most == 1 and "one argument" or most .. " arguments") .. ", not " .. #e.args)
      end
    end
    local po = e.f.k == "name" and e.f.pre and PRELUDEOPTS[e.f.n]
    if po and #e.args - (e.args.trail and 1 or 0) ~= po.pos then
      fail(e.at, "D8", e.f.n .. " takes " .. po.pos .. " argument" .. (#po.opts > 0 and " and its options by name" or "") .. ": " .. po.form)
    end
    if v and v.novalue and not e.discard then
      fail(e.f.at, "D24", "'" .. e.f.n .. "' gives no value (its { } body has no return with a value); call it as a statement")
    end
    e.f.callee = true
    local fe, a = E(e.f), e.args
    local fa, vals, ps
    if a.named or (v and v.params) then
      fa, vals, ps = namedcall(e, a)
    else
      fa = {}
      for i, x in ipairs(a) do
        fa[i] = E(x)
      end
    end
    local f
    if e.f.k == "name" then
      f = J(fe, "(", joinargs(fa), ")")
    else
      f = J(F(lead(fe), "__d.call("), fe, #fa > 0 and ", " or "", joinargs(fa), ")")
    end
    if vals then
      f = J(F(lead(fe), "(function(" .. concat(ps, ", ") .. ") return ("), f, ") end)(", joinargs(vals), ")")
    end
    f.call = true
    return f
  end
  EX.neg = function(e)
    local x = E(e.x)
    if x.rat then
      local v = {x.rat[1], x.rat[2], not x.rat[3]}
      local f = F(e.l, C.ratref(v[1], v[2], v[3]))
      f.rat = v
      return f
    end
    -- (literals whose magnitude is at most 2^63 - 1: f.max is exact, math.huge where it is not known)
    if x.num and x.max <= math.maxinteger then
      local f = J(F(e.l, "(-"), x, ")")
      f.num = true
      f.max = x.max
      return f
    end
    local f = J(F(e.l, "__d.neg("), x, ")")
    f.call = true
    return f
  end
  EX["not"] = function(e)
    local f = J(F(e.l, "(not "), cb(E(e.x)), ")")
    f.bool = true
    return f
  end
  EX.arith = function(e)
    local a, b, v = E(e.a), E(e.b), e.op
    if (v == "+" or v == "-") and a.num and b.num and a.max and b.max
      and a.max <= math.maxinteger - b.max then  -- literals whose sum stays in 64 bits (max: exact Ints)
      local f = J(F(lead(a), "("), a, " " .. v .. " ", b, ")")
      f.num = true
      f.max = a.max + b.max
      return f
    end
    -- a positive integer literal on the right: a shorter runtime path, overflow still checked
    local k = (v == "+" or v == "-" or v == "%") and #b == 1 and b.num and type(b[1][2]) == "string" and b[1][2]:find("^%d+$") and tonumber(b[1][2])
    if k and k > 0 and math.type(k) == "integer" then
      local f = J(F(lead(a), "__d." .. ARITH[v] .. "k("), a, ", ", b, ")")
      f.call = true
      return f
    end
    local f = J(F(lead(a), "__d." .. ARITH[v] .. "("), a, ", ", b, ")")
    f.call = true
    return f
  end
  EX.range = function(e)
    local a, b, incl = E(e.a), E(e.b), e.op == ".."
    if e.op == "step" then
      local f = J(F(lead(a), "__d.step("), a, ", ", b, ")")
      f.call = true
      return f
    end
    if e.op == "downTo" then
      local f = J(F(lead(a), "__d.range("), a, ", ", b, ", true, -1)")
      f.call = true
      return f
    end
    local f = J(F(lead(a), "__d.range("), a, ", ", b, incl and ", true)" or ", false)")
    f.call = true
    f.range = {a = a, b = b, incl = incl}
    return f
  end
  EX.elvis = function(e)
    local a, b = E(e.a), E(e.b)
    local f = J(F(lead(a), "__d.elv("), a, ", function() return ", b, " end)")
    f.call = true
    return f
  end
  EX["in"] = function(e)
    local a, b = E(e.a), E(e.b)
    local i = e.op == "in"
    local f = J(F(lead(a), i and "__d.has(" or "(not __d.has("), b, ", ", a, i and ")" or "))")
    f.bool = true
    return f
  end
  EX.is = function(e)
    local f = istest(E(e.a), e.t)
    if e.neg then
      f = J(F(lead(f), "(not "), f, ")")
    end
    f.bool = true
    return f
  end
  local mtalias, tyalias = false, false
  EX.cmp = function(e)
    local a, b = E(e.a), E(e.b)
    -- a name against a number literal: Lua's own comparison when the name holds a number; the
    -- name is read more than once, which a name allows
    local nm = e.a.k == "name" and e.a.v and b.num and b.lit and b.max < 2^53 and a or e.b.k == "name" and e.b.v and a.num and a.lit and a.max < 2^53 and b
    -- a plain number: a Double or an Int (a Rational is a box, which math.type does not take; NaN compares false either way)
    if nm then
      if not mtalias then
        mtalias = true
        prologue[#prologue + 1] = "local __mt = __d.mtype"
      end
      local function pl()
        return J(F(0, "__mt("), nm, ")")
      end
      local f = J(F(lead(a), "("), pl(), " and ", a, " " .. e.op .. " ", b, " or not ", pl(), " and __d.cmp(" .. q(e.op) .. ", ", a, ", ", b, "))")
      f.bool = true
      return f
    end
    local f = J(F(lead(a), "__d.cmp(" .. q(e.op) .. ", "), a, ", ", b, ")")
    f.bool = true
    return f
  end
  EX.eq = function(e)
    local a, b, v = E(e.a), E(e.b), e.op
    local f
    if v == "===" or v == "!==" then
      f = J(F(lead(a), v == "===" and "__d.same(" or "(not __d.same("), a, ", ", b, v == "===" and ")" or "))")
    elseif (a.lit and not (a.num and a.max >= 2^53)) or (b.lit and not (b.num
      and b.max >= 2^53)) then  -- an integer literal past 2^53 against a Double: dsh's comparison
      -- a literal: Lua's == (fast), except where text could read as the number: x == 0 asks the runtime when x is a string
      -- and the raw test said no; "0" == x likewise (D.eqs, D.eqn: dsh refuses rather than answer false quietly)
      local L, O = a, b
      if not (a.lit and not (a.num and a.max >= 2^53)) then
        L, O = b, a
      end
      local function numtext(t)
        return t and t:find("%d") and not t:find("[^%s%d+%-./eE]")
      end  -- could read as a number (the runtime decides)
      local numstr = numtext(L.str) or numtext(O.str)
      -- known when compiled: a number literal against text that reads as a number, or against a command's output
      -- (the conversion named is one that reads this text: "1e20" is no Int, nor a Rational that fits)
      local function readas(t)
        if not t then
          return "s.toInt()"
        end
        local k, sg, a, b, ex = NT.shape(t)
        if k == "fraction" then
          return NT.fraction(a, b, sg == "-") and "s.toRational()"
        end
        local w = t:match("^%s*([+-]?%d+)%s*$")
        if w and math.tointeger(tonumber(w)) then
          return t:find("^[+-]?%d+$") and "s.toInt()" or "s.trim().toInt()"
        end
        if NT.decimal(a, b, ex, sg == "-") then
          return "s.toRational()"
        end
        return "s.toDouble() (approximate)"
      end
      local tx = L.num and O.str or L.str
      local function isnum(t)
        local k, _, _, b = NT.shape(t or "")
        return k == "decimal" or k == "fraction" and b:find("[1-9]") ~= nil
      end
      if (L.num and (isnum(O.str) or O.capture)) or (O.num and O.lit and isnum(L.str)) then
        local way = readas(tx)
        fail(e.at, "D2", "'" .. v .. "' compares text with a number, which are never equal in dialectsh script (text is \z
          not read as a number): " .. (way and "for the number write " .. way .. ", " or "") .. "for the text n.toString()")
      end
      if L.num and not O.lit and (O.var and #O == 1) then
        if not tyalias then
          tyalias = true
          prologue[#prologue + 1] = "local __ty = __d.ltype"
        end
        f = J(F(lead(a), "("), a, " == ", b, " or __ty(", O, ') == "string" and __d.eqs(', a, ", ", b, v == "==" and "))" or ", \"'!='\"))")
        if v ~= "==" then
          f = J(F(lead(f), "(not "), f, ")")
        end
      elseif L.num and not O.lit then
        f = J(F(lead(a), v == "==" and "__d.eqn(" or "(not __d.eqn("), O, ", ", L, v == "==" and ")" or ", \"'!='\"))")
      elseif (L.str == nil and not L.num and not L.bool and not L.null) or numstr then
        f = J(F(lead(a), v == "==" and "__d.eq(" or "(not __d.eq("), a, ", ", b, v == "==" and ")" or ", \"'!='\"))")
      else
        f = J(F(lead(a), "("), a, v == "==" and " == " or " ~= ", b, ")")
      end
    else
      f = J(F(lead(a), v == "==" and "__d.eq(" or "(not __d.eq("), a, ", ", b, v == "==" and ")" or ", \"'!='\"))")
    end
    f.bool = true
    return f
  end
  EX["and"] = function(e)
    local a, b = E(e.a), E(e.b)
    local f = J(F(lead(a), "("), cb(a), " and ", cb(b), ")")
    f.bool = true
    return f
  end
  EX["or"] = function(e)
    local a, b = E(e.a), E(e.b)
    local f = J(F(lead(a), "("), cb(a), " or ", cb(b), ")")
    f.bool = true
    return f
  end
  return DROPS, lamshape, shapelit
end

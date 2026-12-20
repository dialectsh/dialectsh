-- SPDX-License-Identifier: MIT
-- Scope resolution, type checks and hoisting for lib/fe_dsh.lua. I holds the shared locals.
return function(I)
  local ANSWER, BLOCKS, C, CTXWORD, ENVLIKE, HTTPOPTS = I.ANSWER, I.BLOCKS, I.C, I.CTXWORD, I.ENVLIKE, I.HTTPOPTS
  local ISKINDS, ISLIST, KOTLINNAME, KTORHINT, KTORNAME, PRELUDE = I.ISKINDS, I.ISLIST, I.KOTLINNAME, I.KTORHINT, I.KTORNAME, I.PRELUDE
  local PRELUDE16, SHLINE, TYALIAS, TYHINT, concat, exactnum = I.PRELUDE16, I.SHLINE, I.TYALIAS, I.TYHINT, I.concat, I.exactnum
  local fail, lenient, lineof, luaname, match, nearhint = I.fail, I.lenient, I.lineof, I.luaname, I.match, I.nearhint
  local opts, serial, ses, set, src, starts = I.opts, I.serial, I.ses, I.set, I.src, I.starts
  local sub, tree, value = I.sub, I.tree, I.value
  -- resolve: scopes and names --------------------------------------------------
  local scope
  local ctx = {kind = "top", loops = {}}  -- function, lambda, try, when or if-expression: the boundary for return/break/continue
  local labels = 0
  local curfun  -- the top-level function (or data class) being resolved: what it uses
  local curbody  -- the fun whose body is being resolved (nil: plain code of the script or line)
  local discards = 0
  -- the fun whose body is being resolved: a `return value` marks it
  local curret
  -- --check (opts.check, a list): an error of the names (D3, D5 …) is kept and the next statement is resolved, so one run
  -- finds them all; the state a statement may leave half done is put back. recover[k](s): what a failed statement still
  -- declares, so its names do not fail again further on.
  local CK = {on = opts.check, recover = {}}
  function CK.keep(e)
    if type(e) ~= "table" or e.k ~= "syntax" then
      error(e, 0)
    end
    CK.on[#CK.on + 1] = e
  end
  local function open()
    scope = {vars = {}, up = scope}
  end
  local function shut()
    scope = scope.up
  end
  local function declare(n, kind, p)
    if sub(n, 1, 2) == "__" then
      fail(p, "D3", "names starting with '__' are reserved")
    end
    if BLOCKS[n] and not BLOCKS[n].soft then
      fail(p, "D3", "'" .. n .. "' is a block language and cannot be a name")
    end
    if n == "_" then
      discards = discards + 1  -- '_' (Kotlin, Go): declared any number of times, never read
      local v = {n = n, kind = kind, lua = (ses and scope.top and "__s." or "") .. "__discard" .. discards, top = scope.top}
      if scope.top then
        scope.order[#scope.order + 1] = v
      end
      return v
    end
    local o = scope.vars[n]  -- a hoisted function is declared first; the error goes to the later of the two
    if o then
      fail(o.node and o.node.na and o.node.na > p and o.node.na or p, "D3", "'" .. n .. "' is already declared in this block")
    end
    local v = {n = n, kind = kind, lua = (ses and scope.top and "__s." or "") .. luaname(n), top = scope.top}
    scope.vars[n] = v
    if scope.top then
      scope.order[#scope.order + 1] = v
    end
    return v
  end
  local function lookup(n)
    local s = scope
    while s do
      local v = s.vars[n]
      if v then
        return v
      end
      s = s.up
    end
  end
  local named = {}  -- how often each name was used: `val x = if (…) x …` names itself
  local onexitat  -- the first line that names onExit: level 3 refuses the script before it starts
  local laterp  -- while a default is resolved: the names of the parameters after it
  -- inside the trailing lambda of an http verb: Ktor's names get their hint
  local inhttp = 0
  local function hintof(n, p)
    -- the name starts its line, and the line reads as a command (ls -la): the whole run { } is shown
    if p and match(sub(src, starts[lineof(p)], p - 1), "^%s*$") then
      local m = SHLINE(src, p)
      if m then
        return "; " .. m
      end
    end
    local h = KOTLINNAME[n] and "; " .. KOTLINNAME[n] or inhttp > 0 and KTORNAME[n] and "; " .. KTORHINT or ENVLIKE(n)
    if h ~= "" then
      return h
    end
    -- a misspelt name: the closest one in scope or in the prelude
    local c = {}
    for k in pairs(PRELUDE) do
      c[#c + 1] = k
    end
    for k in pairs(PRELUDE16) do
      c[#c + 1] = k
    end
    local sc = scope
    while sc do
      for k in pairs(sc.vars) do
        c[#c + 1] = k
      end
      sc = sc.up
    end
    return nearhint(c, n) or ""
  end
  local function use(e, write)  -- a name node: e.v (a declared name), e.pre (the prelude) or e.free (the editor)
    local n, p = e.n, e.at
    if laterp and laterp[n] then
      fail(p, "D5", "'" .. n .. "' is a later parameter; a default sees only the parameters before it (as in Kotlin): put " .. n .. " first")
    end
    named[n] = (named[n] or 0) + 1
    local v = lookup(n)
    if v then
      if write and v.kind ~= "var" then
        fail(p, "D4", "'" .. n .. "' is a " .. (v.what or v.kind == "fun" and "function" or v.kind == "param" and "parameter" or "val")
          .. "; only a var can be assigned" .. (v.kind == "val" and not v.what and ": declare it var " .. n .. " to change it" or ""))
      end
      -- a script's top-level val or var is known before its line in function bodies (spec/10 "Hoisting"), not in plain code
      if v.pending then
        if not curbody then
          if PRELUDE[n] and not write then
            e.pre = true
            if n == "onExit" and not onexitat then
              onexitat = lineof(p)
              if CK.on then
                CK.on.onexit = onexitat
              end
            end
            if n == "task" then
              C.tasks = true
            end
            return
          end
          fail(p, "D5", "unknown name '" .. n .. "'" .. hintof(n, p))
        end
        -- the names of spec/16 (L5) are newer than many scripts: there the later top-level declaration wins, as before them
        if PRELUDE[n] and not PRELUDE16[n] then
          fail(v.at, "D3", "'" .. n .. "' is used as the prelude's " .. n .. " in a function above (line " .. lineof(p)
            .. "); a top-level " .. v.kind .. " of that name would take its place there: choose another name")
        end
      end
      e.v = v
      v.ref = true
      -- a function of a block (or of a prompt line) exists from its definition on: named in the plain code before it, D26;
      -- named in the body of another function there, a stub until then (v.fwd) gives a runtime error if called too early
      if v.node and v.node.blockfun and not v.node.defined then
        if v.owner == curbody then
          fail(p, "D26", "'" .. n .. "' is used before its definition" .. (ses and v.top
            and " later on this line; at the prompt a line runs in order: define it first"
            or " on line " .. v.node.l .. "; a function in a block exists from its definition on (the functions of a block may call each other)"))
        end
        v.fwd = true
      end
      if curfun and v.top and not ses then
        if v.kind == "fun" then
          curfun.fdeps[#curfun.fdeps + 1] = v.node
        else
          curfun.deps[#curfun.deps + 1] = v
        end
      end
      return
    end
    if PRELUDE[n] then
      if write then
        fail(p, "D4", "'" .. n .. "' cannot be assigned")
      end
      e.pre = true
      if n == "onExit" and not onexitat then
        onexitat = lineof(p)
        if CK.on then
          CK.on.onexit = onexitat
        end
      end
      -- a task script: its top-level cli(args) leaves the task names to the task runner (lib/dsh/cli.lua)
      if n == "task" then
        C.tasks = true
      end
      return
    end
    if lenient then
      e.free = true
      return
    end
    if n == "it" then
      fail(p, "D5", "'it' exists only in a lambda without named parameters")
    end
    if n == "_" then
      fail(p, "D5", "'_' discards a value and cannot be read; give it a name")
    end
    fail(p, "D5", "unknown name '" .. n .. "'" .. hintof(n, p))
  end
  -- a '/' in the arithmetic of a count (take, drop, repeat …) or a range end: '/' is
  -- exact, so the place takes it only when it divides; an error that would wait for odd data is one here, naming the
  -- spellings. An index may be a map key, and text takes any number with a decimal form: those are checked at run time
  local function quot(e)
    while e and e.k == "paren" do
      e = e.e
    end
    if not e then
      return
    end
    if e.k == "arith" then
      if e.op == "/" then
        return e
      end
      return quot(e.a) or quot(e.b)
    end
    if e.k == "neg" then
      return quot(e.x)
    end
  end
  local function noquot(e, where)
    local qn = quot(e)
    if not qn then
      return
    end
    fail(qn.at, "D34", "a quotient " .. where .. ": '/' is exact, so this works only when the division comes out whole \z
      (xs.size / 2 fails for an odd size); write a div b (toward zero), a.floorDiv(b), or (a / b).roundToInt()")
  end
  local INTM = set"take drop takeLast dropLast chunked windowed subList getOrNull removeAt elementAt repeat padStart padEnd substring"
  local function boundary(kind, fn, node)
    local saved = ctx
    ctx = {kind = kind, loops = {}, up = saved, node = node}
    fn()
    ctx = saved
  end
  -- return/break/continue inside try { } or catch { }: those bodies are closures, so the statement
  -- returns a tag; each try crossed on the way out passes it on ("prop"), the outermost one carries it out ("local")
  local function crosstries(tag)
    local c, crossed = ctx, {}
    while c.kind == "try" and (tag == "r" or #c.loops == 0) do
      crossed[#crossed + 1] = c.node
      c = c.up
    end
    for i, t in ipairs(crossed) do
      t.disp = t.disp or {}
      t.disp[tag] = i == #crossed and "local" or "prop"
    end
    return c, #crossed > 0, crossed[#crossed]
  end

  local RX, RS, TY = {}, {}, {}
  local rxtype
  local function rx(e)
    local f = RX[e.k]
    if f then
      f(e)
    end
  end
  local function rxs(l)
    -- the functions of a block know each other
    if not scope.top then
      for _, s in ipairs(l) do
        if s.k == "fun" or s.k == "data" then
          local ok, v = pcall(declare, s.n, "fun", s.na)
          if not ok then
            if not CK.on then
              error(v, 0)
            end
            CK.keep(v)
            v = scope.vars[s.n]
          end
          if v then
            v.node, v.owner = s, curbody
          end
          s.blockfun = true
        end
      end
    end
    if not CK.on then
      for _, s in ipairs(l) do
        RS[s.k](s)
      end
      return
    end
    for _, s in ipairs(l) do
      local sc, cx, nl, cf, cb, cr, lp, ih = scope, ctx, #ctx.loops, curfun, curbody, curret, laterp, inhttp
      local ok, e = pcall(RS[s.k], s)
      if not ok then
        CK.keep(e)
        scope, ctx, curfun, curbody, curret, laterp, inhttp = sc, cx, cf, cb, cr, lp, ih
        for i = #ctx.loops, nl + 1, -1 do
          ctx.loops[i] = nil
        end
        if CK.recover[s.k] then
          pcall(CK.recover[s.k], s)
        end
      end
    end
  end
  local function rxbody(b)
    open()
    rxs(b.stmts)
    shut()
  end
  local function rxargs(a)
    local n = #a - (a.trail and 1 or 0)
    for i = 1, n do
      rx(a[i])
    end
    for _, x in ipairs(a.named or {}) do
      rx(x.e)
    end
    if a.trail then
      rx(a[#a])
    end
  end
  local function two(e)
    rx(e.a)
    rx(e.b)
  end
  RX.name = use
  RX.str = function(e)
    for _, x in ipairs(e.parts) do
      if x.node then
        rx(x.node)
      end
    end
  end
  RX.paren = function(e)
    rx(e.e)
  end
  RX.list = function(e)
    for _, x in ipairs(e.items) do
      rx(x)
    end
  end
  RX.map = RX.list
  RX.neg = function(e)
    rx(e.x)
  end
  RX["not"] = RX.neg
  RX.arith, RX.elvis, RX["in"], RX.cmp, RX.eq, RX["and"], RX["or"] = two, two, two, two, two, two, two
  RX.range = function(e)
    two(e)
    noquot(e.a, "as a range end")
    noquot(e.b, e.op == "step" and "as a step" or "as a range end")
  end
  RX.nn = function(e)
    rx(e.e)
  end
  RX.get = function(e)
    rx(e.o)
  end
  RX.idx = function(e)
    rx(e.o)
    rx(e.i)
  end
  RX.mcall = function(e)
    if HTTPOPTS[e.m] and e.args.trail and e.args[#e.args] and e.args[#e.args].k == "lambda" then
      e.args[#e.args].httplam = true
    end
    rx(e.o)
    rxargs(e.args)
    if INTM[e.m] then
      for _, x in ipairs(e.args) do
        noquot(x, "as the count or index of " .. e.m)
      end
    end
  end
  -- the query of a span edit (spec/16 §7.3): a literal is checked here; a template would paste text into a query
  do
    local mcall = RX.mcall
    RX.mcall = function(e)
      mcall(e)
      local q = (e.m == "yamlSet" or e.m == "tomlSet" or e.m == "jsonSet") and e.args[1]
      if not (q and q.k == "str") then
        return
      end
      for _, x in ipairs(q.parts) do
        if x.node then
          fail(q.at or e.at, "D1", e.m .. ": a string template as the query would paste text into it; write sel { … ${x} \z
            … }, where a hole is bound as a value")
        end
      end
      local text = q.parts[1] and q.parts[1].lit or ""
      local ok, r = pcall(require("selq").parse, text)
      if not ok then
        fail(q.at or e.at, "D1", "sel: " .. (type(r) == "table" and r.m or tostring(r)) .. " (in the query " .. text .. ")")
      end
    end
  end
  RX.call = function(e)
    rx(e.f)
    rxargs(e.args)
    if e.f.k == "name" and e.f.pre then
      local n = e.f.n
      if (n == "repeat" or n == "exit") and e.args[1] then
        noquot(e.args[1], "as the count of " .. n)
      end
    end
  end
  local tailtry
  RX.lambda = function(e)
    if e.httplam then
      inhttp = inhttp + 1
      local ok, r = pcall(RX.lambda0, e)
      inhttp = inhttp - 1
      if not ok then
        error(r, 0)
      end
      return
    end
    RX.lambda0(e)
  end
  RX.lambda0 = function(e)
    boundary("lambda", function()
      open()
      local itv
      if e.params then
        for _, p in ipairs(e.params) do
          p.v = declare(p[1], "param", p[2])
          if p.ty then
            p.tyspec = TY.spec(p.ty)
          end
        end
      else
        itv = declare("it", "param", e.l)
      end
      rxs(e.body)
      shut()
      e.pv = itv or (e.params and #e.params == 1 and e.params[1].v) or nil
      e.one = e.params and #e.params == 1 or (itv and itv.ref)
      e.useit = itv and itv.ref and true
    end)
  end  -- one parameter: Kotlin's map lambdas would get an entry
  -- a branch of an if or when used as a value must end in a value: a declaration, an assignment,
  -- a loop or an if without else there would give null quietly
  local function failline(l, code, m)
    error({k = "syntax", m = m .. " [" .. code .. "]", line = l, code = code, pos = starts[l] or 1}, 0)
  end
  local STMTWORD = {decl = "a declaration", destr = "a declaration", assign = "an assignment", ["while"] = "a loop", ["for"] = "a loop",
    fun = "a function declaration", data = "a class declaration", try = "a try", nop = "an import"}
  local function valuebranch(b, l0, what)
    local s = b.stmts[#b.stmts]
    if not s then
      failline(l0, "D25", "an empty branch of " .. what .. " used as a value; its value would be null")
    end
    if s.k == "if" then
      if not s.els then
        failline(s.l, "D25", "an if without else ends a branch of " .. what .. " used as a value; when no branch runs its value would be null")
      end
      for _, arm in ipairs(s.arms) do
        valuebranch(arm.b, s.l, what)
      end
      valuebranch(s.els.b, s.l, what)
      return
    end
    if s.k == "when" then
      if not s.haselse then
        failline(s.l, "D25", "a when without else ends a branch of " .. what .. " used as a value; when no branch runs its value would be null")
      end
      for _, arm in ipairs(s.arms) do
        valuebranch(arm.b, arm.l, what)
      end
      return
    end
    if STMTWORD[s.k] then
      failline(s.l, "D25", "a branch of " .. what .. " used as a value ends in " .. STMTWORD[s.k] .. "; its value would be null")
    end
  end
  -- try as a value: its body and catches end in a value; return/break/continue cannot leave it (it is a closure)
  -- a try that ends a branch of a value if/when/try is that value too; one that ends a lambda only when every body of it
  -- ends in a value (a lambda may end in a statement: task("b") { try { … } finally { … } })
  function tailtry(stmts)
    local s = stmts[#stmts]
    if not s then
      return
    end
    if s.k == "if" then
      for _, arm in ipairs(s.arms) do
        tailtry(arm.b.stmts)
      end
      if s.els then
        tailtry(s.els.b.stmts)
      end
      return
    end
    if s.k == "when" then
      for _, arm in ipairs(s.arms) do
        tailtry(arm.b.stmts)
      end
      return
    end
    if s.k == "try" then
      stmts[#stmts] = {k = "expr", e = {k = "tryx", s = s, l = s.l}, l = s.l}
    end
  end
  RX.tryx = function(e)
    tailtry(e.s.body.stmts)
    for _, c in ipairs(e.s.catches or {}) do
      tailtry(c.b.stmts)
    end
    boundary("tryexpr", function()
      RS.try(e.s)
    end)
    valuebranch(e.s.body, e.l, "a try")
    for _, c in ipairs(e.s.catches or {}) do
      valuebranch(c.b, c.l, "a try")
    end
  end
  RX.ifx = function(e)
    rx(e.c)
    tailtry(e.a.stmts)
    if e.b.k ~= "ifx" then
      tailtry(e.b.stmts)
    end
    boundary("ifexpr", function()
      rxbody(e.a)
      if e.b.k == "ifx" then
        rx(e.b)
      else
        rxbody(e.b)
      end
    end)
    valuebranch(e.a, e.l, "an if")
    if e.b.k ~= "ifx" then
      valuebranch(e.b, e.l, "an if")
    end
  end
  local function rxwhen(e)
    if e.subj then
      rx(e.subj)
    end
    local function arms()
      for _, arm in ipairs(e.arms) do
        for _, c in ipairs(arm.conds) do
          if c.istype then
            rxtype(c.istype)
          else
            rx(c.e)
          end
        end
        rxbody(arm.b)
      end
    end
    if e.valued then
      for _, arm in ipairs(e.arms) do
        tailtry(arm.b.stmts)
      end
      boundary("when", arms)
      for _, arm in ipairs(e.arms) do
        valuebranch(arm.b, arm.l, "a when")
      end
    else
      arms()
    end
  end
  RX.when = rxwhen
  RX.is = function(e)
    rx(e.a)
    rxtype(e.t)
  end
  RX.block = function(e)
    if e.L.shvars and e.node and e.node.text and e.node.at then  -- sh { … $dir … }: sh's unset variable, not the val dir
      local own = e.L.shvars.own(e.node.text)
      for _, x in ipairs(e.b.named or {}) do
        own[x.n] = true
      end
      for _, u in ipairs(e.L.shvars.uses(e.node.text)) do
        local v = not own[u.n] and lookup(u.n)
        if v and (v.kind == "val" or v.kind == "var" or v.kind == "param") then
          fail(e.node.at + u.at, "E25", "$" .. u.n .. " in sh { } is sh's variable (unset unless the environment has it), \z
            not the script's " .. u.n .. ", which goes in by name: sh(" .. u.n .. " = " .. u.n .. ") { … \"$" .. u.n .. "\" … }")
        end
      end
    end
    -- sql quotes, jq, awk: a $name or name the block's language reads as its own
    if e.node and e.node.strays and #e.node.strays > 0 then
      -- awk(…, map literal, …) { }: the names its map literals give, in any place; a literal string or
      -- list is files; any other argument may be a map, so the names are not known here
      local given = {}
      if e.node.strays[1].awk and e.b.args then
        for i = 1, #e.b.args do
          local a = e.subs[i].node
          if a and a.k == "map" then
            for i = 1, #a.items, 2 do
              local k = a.items[i]
              if k.k == "key" then
                given[k.s] = true
              elseif k.k == "str" and k.parts[1] and k.parts[1].lit and #k.parts == 1 then
                given[k.parts[1].lit] = true
              end
            end
          elseif not (a and (a.k == "str" or a.k == "list")) then
            given = nil
            break
          end
        end
      end
      if given then
        for _, u in ipairs(e.node.strays) do
          local v = not given[u.n] and lookup(u.n)
          if v and (v.kind == "val" or v.kind == "var" or v.kind == "param") then
            fail(u.at, u.code, u.hint)
          end
        end
      end
    end
    for _, x in ipairs(e.subs) do
      rx(x.node)
    end
    for _, c in ipairs(e.chain) do
      rxargs(c.args)
    end
  end

  function rxtype(t)  -- is T: a built-in kind, or a data class (by its declaration)
    local v = lookup(t.tn)
    if v and v.pending then  -- a script's top-level val below: plain code does not see it yet
      if not curbody and ISKINDS[t.tn] then
        t.kind = t.tn
        return
      end
      fail(v.at, "D3", "'" .. t.tn .. "' is used as a kind above (line " .. lineof(t.at) .. "); a top-level " .. v.kind
        .. " of that name would take its place there: choose another name")
    end
    if v and v.node and v.node.k == "data" then
      if v.node.blockfun and not v.node.defined and v.owner == curbody then
        fail(t.at, "D26", "'" .. t.tn .. "' is used before its definition" .. (ses and v.top
          and " later on this line; at the prompt a line runs in order: define it first" or " on line " .. v.node.l
          .. "; a class in a block exists from its definition on"))
      end
      t.cid = serial .. ":" .. v.node.at
      return
    end  -- also above a hoisted one
    if v and v.params and v.params.what == "data class" then
      t.sv = v
      return
    end  -- an earlier prompt line's: the class P is now
    if ISKINDS[t.tn] and not v then
      t.kind = t.tn
      return
    end
    if ISKINDS[t.tn] then
      fail(t.at, "D5", "'" .. t.tn .. "' is a " .. (v.kind == "fun" and "function" or v.kind) .. " here, not the kind "
        .. t.tn .. "; choose another name for it")
    end
    fail(t.at, "D5", "'" .. t.tn .. "' is not a kind; is takes " .. ISLIST .. " or a data class")
  end
  -- declared types: TY.spec(t) is the runtime's text of a type (an unknown name is D5),
  -- TY.check a literal against it at compile time (D33), TY.wrap a value checked when it runs

  function TY.spec(t)
    if t.fn then
      local a = {}
      for i, x in ipairs(t.ps or {}) do
        a[i] = TY.spec(x)
      end
      a[#a + 1] = t.r and TY.spec(t.r) or "Any?"
      return "Function<" .. concat(a, ",") .. ">" .. (t.nullable and "?" or "")
    end
    local n, k = t.n, nil
    local v = lookup(n)
    if v and v.node and v.node.k == "data" then
      k = "=" .. serial .. ":" .. v.node.at .. "|" .. n
    elseif v and v.params and v.params.what == "data class" then
      k = "=" .. v.params.cid .. "|" .. n
    elseif v and not v.pending and TYALIAS[n] then
      fail(t.at, "D5", "'" .. n .. "' is a " .. (v.kind == "fun" and "function" or v.kind) .. " here, not the type " .. n .. "; choose another name for it")
    elseif TYALIAS[n] then
      k = TYALIAS[n]
    else
      fail(t.at, "D5", "unknown type '" .. n .. "'" .. (TYHINT[n] and "; " .. TYHINT[n] or "") .. "; a type is one of "
        .. ISLIST .. ", Unit, a data class, or (A) -> B")
    end
    local o = k
    if t.args then
      local want = (k == "List" or k == "Sequence") and 1 or k == "Map" and 2 or 0
      if want == 0 then
        fail(t.at, "D33", n .. " takes no type arguments")
      end
      if #t.args ~= want then
        fail(t.at, "D33", n .. (want == 2 and " takes two type arguments: Map<K, V>" or " takes one type argument: " .. n .. "<T>"))
      end
      local a = {}
      for i, x in ipairs(t.args) do
        a[i] = TY.spec(x)
      end
      if k ~= "Sequence" then
        o = o .. "<" .. concat(a, ",") .. ">"
      end
    end
    return o .. (t.nullable and "?" or "")
  end
  function TY.lit(e)
    while e.k == "paren" do
      e = e.e
    end
    if e.k == "neg" then
      return TY.lit(e.x)
    end
    if e.k == "num" then
      if e.v:find("^%-?0[xX]") or not e.v:find("[.eE]") then
        return "Int"
      end
      local v = exactnum(e.v) or exactnum((e.v:gsub("^%-", "")))
      return math.type(v) == "integer" and "Int" or "Rational"
    end
    if e.k == "str" then
      return "String"
    elseif e.k == "bool" then
      return "Boolean"
    elseif e.k == "null" then
      return "null"
    elseif e.k == "list" then
      return "List"
    elseif e.k == "map" or e.k == "emptymap" then
      return "Map"
    elseif e.k == "lambda" then
      return "Function"
    end
  end
  local LITOK = {Rational = {Int = true}, Number = {Int = true, Rational = true}}
  function TY.check(e, t, spec, what)
    if not e then
      return
    end
    local lk = TY.lit(e)
    if not lk then
      return
    end
    local k = spec:match("^[^<?]*")
    if k == "Unit" then
      if lk == "null" then
        return
      end
      fail(e.at or t.at, "D33", what .. " is declared Unit, which is no value, but it gives " .. (lk == "Int"
        and "an integer" or "a " .. lk) .. "; drop ': Unit' to give a value")
    end
    if lk == "null" then
      if t.nullable then
        return
      end
    elseif k == "Any" or k == lk or (LITOK[k] and LITOK[k][lk]) then
      return
    end
    local shown = spec:gsub("=[^|]*|", "")
    fail(e.at or t.at, "D33", what .. " is declared " .. shown .. ", but its value is " .. (lk == "Int" and "an integer"
      or lk == "null" and "null" or "a " .. lk) ..
      (lk == "null" and "; declare it " .. shown .. "? if null is meant" or k == "Double" and (lk == "Int"
        or lk == "Rational") and "; a decimal is exact in dialectsh script (a Rational): declare it Number or Rational, or write x.toDouble()" or
      k == "Int" and lk == "Rational" and "; it is not an integer" or k == "String" and (lk == "Int" or lk == "Rational"
        or lk == "Boolean") and "; for text write it in quotes, or x.toString()" or ""))
  end
  function TY.wrap(e, spec, what)
    return {k = "tyck", e = e, spec = spec, what = what, l = e.l, at = e.at}
  end
  -- a declared name x (with its value e): the spec, and e checked
  function TY.decl(x, ty, what, e)
    local sp = TY.spec(ty)
    x.tyspec = sp
    TY.check(e, ty, sp, what)
    return sp
  end
  -- an expression without effects: as the last line of a { } function body its value is surely lost (D23)
  local INERT = {num = true, bool = true, null = true, name = true, emptymap = true, lambda = true, key = true}
  local function inert(e)
    if INERT[e.k] then
      return true
    end
    if e.k == "str" then
      for _, x in ipairs(e.parts) do
        if x.node and not inert(x.node) then
          return false
        end
      end
      return true
    end
    if e.k == "paren" or e.k == "nn" then
      return inert(e.e)
    end
    if e.k == "list" or e.k == "map" then
      for _, x in ipairs(e.items) do
        if not inert(x) then
          return false
        end
      end
      return true
    end
    if e.k == "neg" or e.k == "not" then
      return inert(e.x)
    end
    if e.k == "get" then
      return inert(e.o)
    end
    if e.k == "idx" then
      return inert(e.o) and inert(e.i)
    end
    if e.a and e.b and (e.k == "arith" or e.k == "range" or e.k == "elvis" or e.k == "in" or e.k == "cmp" or e.k == "eq" or e.k == "and" or e.k == "or") then
      return inert(e.a) and inert(e.b)
    end
    return false
  end
  local shadows = 0
  -- the parameter names of a fun or data class, with what a call must give: req[i] for one without a default (D8 at the call);
  -- dflt when some parameter has a default (req is sparse then, so its length tells nothing)
  local function pnames(s, what)
    local l = {req = {}, what = what, n = s.n, cid = what == "data class" and serial .. ":" .. s.at or nil}
    for i, p in ipairs(s.params) do
      l[i] = p.n
      if p.default then
        l.dflt = true
      else
        l.req[i] = true
      end
    end
    l.ps = s.params
    return l
  end
  local function param(p)  -- a parameter that hides an outer name gets its own Lua name: `fun f(x = x)`
    local outer = lookup(p.n)
    p.v = declare(p.n, "param", p.at)
    if outer then
      shadows = shadows + 1
      p.v.lua = "__p" .. shadows .. "_" .. p.v.lua
    end
  end
  local function vdecl(n, kind, p)  -- a script's top-level ones were declared ahead (pending): now they are here
    local v = scope.top and not ses and scope.vars[n]
    if v and v.pending and v.at == p then
      v.pending = nil
      return v
    end
    return declare(n, kind, p)
  end
  function CK.recover.decl(s)
    if not s.v then
      s.v = vdecl(s.n, s.kind, s.na)
    end
  end
  function CK.recover.destr(s)
    for _, n in ipairs(s.names) do
      pcall(vdecl, n.n, s.kind, n.at)
    end
  end
  -- val x = a ?: return / break / continue (Kotlin): the jump is a statement after the declaration, when x is null
  local function elvisjump(s, key)  -- a ?: b ?: return: the chain is right-nested; the jump ends it
    local e, up = s[key], nil
    while e and e.k == "elvis" and e.b.k == "elvis" do
      up, e = e, e.b
    end
    if not (e and e.k == "elvis" and e.b.k == "jumpx") then
      return
    end
    s.jump = e.b.s
    if up then
      up.b = e.a
    else
      s[key] = e.a
    end
  end
  RX.throwx = function(e)
    rx(e.e)
  end
  RX.jumpx = function(e)
    fail(e.at, "D2", "'" .. e.w .. "' as a value only after ?: that gives a val, a var or a name its value: val x = a ?: " .. e.w)
  end
  RS.decl = function(s)
    elvisjump(s, "e")
    local k = named[s.n] or 0
    if s.e then
      rx(s.e)
    end
    if s.jump then
      local k2 = named[s.n] or 0
      RS[s.jump.k](s.jump)
      s.jumpref = (named[s.n] or 0) > k2
    end
    s.selfref = (named[s.n] or 0) > k
    s.v = vdecl(s.n, s.kind, s.na)
    s.v.pos, s.v.line = s.at, s.l
    if s.ty then
      local w = s.kind .. " " .. s.n
      local sp = TY.decl(s, s.ty, w, s.e)
      s.v.tyspec = sp
      if not s.e and not s.ty.nullable then
        fail(s.na, "D33", w .. ": " .. sp .. " needs a value, or declare it " .. sp .. "?")
      end
      -- val n: Int = x ?: return: the check is of the value that stays, after the jump took the null
      if s.e and s.jump then
        s.tyj, s.tyw = sp, w
      elseif s.e then
        s.e = TY.wrap(s.e, sp, w)
      end
    end
  end
  RS.destr = function(s)
    rx(s.e)
    s.vs = {}
    for i, n in ipairs(s.names) do
      s.vs[i] = vdecl(n.n, s.kind, n.at)
      s.vs[i].pos, s.vs[i].line = s.at, s.l
      if n.ty then
        s.vs[i].tyspec = TY.decl(n, n.ty, s.kind .. " " .. n.n)
      end
    end
  end
  local function defaults(ps, i)
    local p = ps[i]
    if not p.default then
      return
    end
    laterp = {}
    for j = i + 1, #ps do
      laterp[ps[j].n] = true
    end
    rx(p.default)
    laterp = nil
  end
  RS.fun = function(s)
    local v = (s.top or s.blockfun) and scope.vars[s.n] or declare(s.n, "fun", s.na)
    s.v = v
    s.defined = true
    v.params = pnames(s, "fun")
    local saved = curfun
    if s.top then
      curfun = s
      s.deps, s.fdeps = {}, {}
    end
    -- fun f() = run { … }: the body is a value, so the block would give its output as
    -- text and a call as a statement would show nothing; the two meanings are spelt apart
    if s.e and s.e.k == "block" and s.e.L.commands then
      local verb = false
      for _, c in ipairs(s.e.chain) do
        if ANSWER[c.n] or c.n == "start" or c.n == "run" then
          verb = true
        end
      end
      if not verb then
        fail(s.e.b.at, "D32", "fun " .. s.n .. "() = " .. s.e.b.name
          .. " { … } would give the command's output as text, so a call as a statement would show nothing: to run the \z
          command write fun " .. s.n .. "() { " .. s.e.b.name .. " { … } }; for its output write = " .. s.e.b.name .. " { … }.text()")
      end
    end
    local sret, sbody = curret, curbody
    curret, curbody = s, s  -- defaults are part of the function: they run at its calls
    boundary("fun", function()
      open()
      -- a default sees the parameters before it (Kotlin's fun f(a, b = a * 2))
      for i, p in ipairs(s.params) do
        defaults(s.params, i)
        param(p)
        if p.ty then
          TY.decl(p, p.ty, "parameter " .. p.n .. " of " .. s.n, p.default)
        end
      end
      if s.rty then
        s.rtyspec = TY.spec(s.rty)
      end
      if s.e then
        rx(s.e)
        if s.rtyspec then
          TY.check(s.e, s.rty, s.rtyspec, "the value of " .. s.n)
          s.e = TY.wrap(s.e, s.rtyspec, "the value of " .. s.n)
        end
      else
        rxs(s.body)
      end
      shut()
    end)
    curret, curbody = sret, sbody
    if not s.e and not s.hasret then  -- a { } body without `return value`: it gives no value
      local last = s.body[#s.body]
      if last and last.k == "expr" and inert(last.e) then
        failline(last.l, "D23", "the value of this line is lost: a function with { } gives a value only by return; write \z
          'return …', or 'fun " .. s.n .. "(…) = …'")
      end
      local ends = last and (last.k == "throw" or (last.k == "expr" and last.e.k == "call" and last.e.f.k == "name" and last.e.f.pre and last.e.f.n == "exit"))
      if not ends then
        v.novalue = true
      end
    end
    curfun = saved
  end
  RS.data = function(s)
    local v = (s.top or s.blockfun) and scope.vars[s.n] or declare(s.n, "fun", s.na)
    s.v = v
    s.defined = true
    v.params = pnames(s, "data class")
    local saved, sbody = curfun, curbody
    curbody = s
    if s.top then
      curfun = s
      s.deps, s.fdeps = {}, {}
    end
    open()
    for i, p in ipairs(s.params) do
      defaults(s.params, i)
      param(p)
      if p.ty then
        TY.decl(p, p.ty, "property " .. p.n .. " of " .. s.n, p.default)
      end
    end
    shut()
    curbody = sbody
    curfun = saved
  end
  RS.nop = function()
  end
  RS.when = rxwhen
  RS["if"] = function(s)
    for _, arm in ipairs(s.arms) do
      rx(arm.c)
      rxbody(arm.b)
    end
    if s.els then
      rxbody(s.els.b)
    end
  end
  local function loop(s)
    ctx.loops[#ctx.loops + 1] = s
    labels = labels + 1
    s.label = "__c" .. labels
    rxbody(s.body)
    ctx.loops[#ctx.loops] = nil
  end
  RS["while"] = function(s)
    rx(s.c)
    loop(s)
  end
  RS["for"] = function(s)
    rx(s.e)
    open()
    for _, n in ipairs(s.names) do
      n.v = declare(n.n, "val", n.at)
      n.v.what = "loop variable"
    end
    if s.ty then
      s.tyspec = TY.spec(s.ty)
    end
    loop(s)
    shut()
  end
  RS.jump = function(s)
    local tag = s.w == "break" and "b" or "c"
    local c = ctx
    while c.kind == "try" and #c.loops == 0 do
      c = c.up
    end
    local lp = c.loops[#c.loops]
    if not lp then
      fail(s.at, "D16", "'" .. s.w .. "' outside a loop" .. (c.kind ~= "top" and c.kind ~= "fun" and " ("
        .. (CTXWORD[c.kind] or "a " .. c.kind) .. " is in between" .. (c.kind == "tryexpr" and "; a statement try lets it through" or "") .. ")" or ""))
    end
    local _, intry, outer = crosstries(tag)
    s.intry = intry
    if outer then
      outer.loop = lp
    end
    if s.w == "continue" then
      lp.used = true
      s.loop = lp
    end
  end
  RS.ret = function(s)
    if s.e and curret then
      curret.hasret = true
    end
    local c
    c, s.intry = crosstries("r")
    if c.kind ~= "fun" then
      fail(s.at, "D17", c.kind == "lambda" and "no return in a lambda; its last expression is its value" or c.kind == "top"
        and "no return at the top level; use exit(n)" or "no return inside " .. (CTXWORD[c.kind] or c.kind)
        .. (c.kind == "tryexpr" and "; write a statement try that assigns a var, or returns, in its bodies" or
        (c.kind == "ifexpr" or c.kind == "when") and "; write it as a statement whose branches return, or give null and \z
          test it: val x = (if (…) … else null) ?: return" or ""))
    end
    if s.e then
      rx(s.e)
    end
    if curret and curret.rtyspec and c.kind == "fun" then
      local w = "the value of " .. curret.n
      if s.e then
        TY.check(s.e, curret.rty, curret.rtyspec, w)
      end
      s.e = TY.wrap(s.e or {k = "null", l = s.l}, curret.rtyspec, w)
    end
  end
  RS.throw = function(s)
    rx(s.e)
  end
  RS.try = function(s)
    boundary("try", function()
      rxbody(s.body)
    end, s)
    for _, c in ipairs(s.catches or {}) do
      if c.t then
        rxtype(c.t)
      end
      boundary("try", function()
        open()
        c.v = declare(c.n, "val", c.na)
        c.v.what = "caught error"
        rxs(c.b.stmts)
        shut()
      end, s)
    end
    if s.fin then
      boundary("finally", function()
        rxbody(s.fin.b)
      end)
    end
  end
  RS.assign = function(s)
    if s.lv.k == "name" and not s.op then
      elvisjump(s, "rhs")
    end
    if s.lv.k == "name" then
      use(s.lv, true)
    else
      rx(s.lv)
    end
    if s.rhs then
      rx(s.rhs)
    end
    if s.jump then
      RS[s.jump.k](s.jump)
    end
    local v = s.lv.k == "name" and s.lv.v
    -- a typed var: every value it takes, x += 1 too
    if v and v.tyspec and s.jump then
      s.tyj, s.tyw = v.tyspec, "var " .. s.lv.n
    end
    if v and v.tyspec and not s.jump then
      if s.op then
        s.rhs = {k = "arith", op = s.op, a = {k = "name", n = s.lv.n, at = s.lv.at, v = v}, b = s.rhs or {k = "num", v = "1", l = s.l}, at = s.lv.at}
        s.op = nil
      end
      TY.check(s.rhs, {at = s.lv.at, nullable = v.tyspec:sub(-1) == "?"}, v.tyspec, "var " .. s.lv.n)
      s.rhs = TY.wrap(s.rhs, v.tyspec, "var " .. s.lv.n)
    end
  end
  RS.expr = function(s)
    elvisjump(s, "e")
    rx(s.e)
    if s.jump then
      RS[s.jump.k](s.jump)
    end
  end  -- a ?: return as a statement

  if ses then
    open()
    for n, k in pairs(ses.names) do
      scope.vars[n] = {kind = k, lua = "__s." .. luaname(n), params = ses.params and ses.params[n]}
    end
  end  -- earlier lines: a scope around the line
  open()
  scope.top = true
  scope.order = {}
  local top = scope
  local tops = {}  -- top-level functions and data classes: known on every line (hoisted)
  -- under --check a name declared twice is kept as an error and the first declaration stays
  function CK.ahead(n, kind, p)
    local ok, v = pcall(declare, n, kind, p)
    if ok then
      return v
    end
    if not CK.on then
      error(v, 0)
    end
    CK.keep(v)
  end
  -- at the prompt a line runs in order: its functions exist from their definitions on
  for _, s in ipairs(tree or {}) do
    if s.k == "fun" or s.k == "data" then
      local v = CK.ahead(s.n, "fun", s.na)
      if v then
        v.node = s
        tops[#tops + 1] = s
      end
      if ses then
        s.blockfun = true
      end
    end
  end
  -- a script's top-level vals and vars: function bodies may name them before their line
  if not ses then
    for _, s in ipairs(tree or {}) do
      if s.k == "decl" then
        local v = CK.ahead(s.n, s.kind, s.na)
        if v then
          v.pending, v.at = true, s.na
        end
      elseif s.k == "destr" then
        for _, n in ipairs(s.names) do
          local v = CK.ahead(n.n, s.kind, n.at)
          if v then
            v.pending, v.at = true, n.at
          end
        end
      end
    end
  end
  if value then
    rx(value)
  else
    rxs(tree)
  end
  -- fun main() that nothing calls: a script runs from its first line
  if not ses then
    for _, f in ipairs(tops) do
      if f.k == "fun" and f.n == "main" and f.v and not f.v.ref then
        local ok, e = pcall(fail, f.na, "D35", "fun main() is never called: a script runs from its first line and has no \z
          entry point; call main() at the end, or write the code at the top level")
        if CK.on then
          CK.keep(e)
        else
          error(e, 0)
        end
      end
    end
  end
  -- the errors of the names are all told; the code is made only when there are none (its own errors, D36 …, come one by one)
  if CK.on and #CK.on > 0 then
    return nil
  end
  -- Lua allows 200 locals in a chunk: a script's top-level names past the 100th are fields of __g;
  -- locals and the values of an expression share 255 registers, so 100 names leave room for literals of CHUNK values nested three deep
  local spilled = false
  if not ses and #top.order > 100 then
    spilled = true
    for i, v in ipairs(top.order) do
      if i > 100 then
        v.lua = "__g." .. luaname(v.n)
      end
    end
  end
  if ses then
    opts.declared, opts.params = {}, {}
    for n, v in pairs(top.vars) do
      opts.declared[n] = v.kind
      opts.params[n] = v.params
    end
  end
  -- hoisting (spec/10-dsh.md): a script's top-level functions exist before its first line runs. One that uses top-level vals
  -- (itself or through the functions it calls) is ready once the last of them has its value; called before, it names that line.
  local hoist = not ses and #tops > 0
  local marks = {}  -- position of a val's statement -> functions it makes ready
  if hoist then
    local function later(a, b)
      return b and (not a or b.pos > a.pos or (b.pos == a.pos and b.n > a.n))
    end
    for _, f in ipairs(tops) do
      for _, v in ipairs(f.deps) do
        if later(f.rd, v) then
          f.rd = v
        end
      end
    end
    repeat
      local changed = false
      for _, f in ipairs(tops) do
        for _, g in ipairs(f.fdeps) do
          if later(f.rd, g.rd) then
            f.rd = g.rd
            changed = true
          end
        end
      end
    until not changed
    for _, f in ipairs(tops) do
      if f.rd then
        local m = marks[f.rd.pos] or {}
        marks[f.rd.pos] = m
        m[#m + 1] = f.v.lua .. " = __d.ready(" .. f.v.lua .. ")"
      end
    end
    for _, v in ipairs(top.order) do
      v.pre = true
    end  -- every top-level name is a local of line 1, so the jumps below enter no scope
  end
  return CK, TY, STMTWORD, failline, top, tops, spilled, hoist, marks, onexitat
end

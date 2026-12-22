-- SPDX-License-Identifier: MIT
-- Expressions, statements and sublanguage blocks for lib/fe_dsh.lua. I holds the shared locals.
local lexer = require("lexer")
local hints = require("hints")
local blockparse = require("blockparse")

return function(I)
  local ASHINT, BLOCKS, F, ISLIST, J, KOTLINNAME = I.ASHINT, I.BLOCKS, I.F, I.ISLIST, I.J, I.KOTLINNAME
  local KW, OPS1, OPS2, OPS3, SHLINE, SHWORDS = I.KW, I.OPS1, I.OPS2, I.OPS3, I.SHLINE, I.SHWORDS
  local STMT0, concat, condcmd, copied, exactnum, fail = I.STMT0, I.concat, I.condcmd, I.copied, I.exactnum, I.fail
  local fencehints, find, fwriter, lead, lenient, libblock = I.fencehints, I.find, I.fwriter, I.lead, I.lenient, I.libblock
  local lineof, match, opts, q, rawjoin, ses = I.lineof, I.match, I.opts, I.q, I.rawjoin, I.ses
  local set, sink, src, starts, sub = I.set, I.sink, I.src, I.starts, I.sub
  local subexpr
  local span, lex, lexat, icache, strparts = lexer({
    KW = KW, OPS1 = OPS1, OPS2 = OPS2, OPS3 = OPS3, concat = concat, exactnum = exactnum, fail = fail, find = find,
    lineof = lineof, match = match, sink = sink, src = src, sub = sub
  }, function(p)
    return subexpr(p)
  end)

  -- tokens ------------------------------------------------------------------
  local T, pos, nest, hi = nil, 1, 0, 0  -- nest: inside ( ) or [ ], line ends do not end anything; hi: spans given up to here
  local function advance()
    T = lexat(pos)
    pos = T.z + 1
    if span and T.t ~= "eof" then
      span(T.t, T.a, T.z, T.v)
      if T.z > hi then
        hi = T.z
      end
      if T.ips then
        for _, p in ipairs(T.ips) do
          local c = icache[p]
          if c and c.spans then
            for _, s in ipairs(c.spans) do
              span(s[1], s[2], s[3], s[4])
            end
          end
        end
      end
    end
  end
  local function seek(p)
    pos = p
    advance()
  end
  local function peek()
    return lexat(pos)
  end
  local function is(v)
    return T.v == v and (T.t == "op" or T.t == "kw")
  end
  local function line()
    return lineof(T.a)
  end
  local tokenhint, kotlinstart = hints({
    ASHINT = ASHINT, KOTLINNAME = KOTLINNAME, SHLINE = SHLINE, SHWORDS = SHWORDS, fail = fail, is = is,
    match = match, peek = peek, set = set, src = src, sub = sub
  })
  local function unexpected(want)
    return tokenhint(T, want)
  end
  local function accept(v)
    if is(v) then
      advance()
      return true
    end
  end
  local function expect(v)
    if not is(v) then
      unexpected("'" .. v .. "'")
    end
    local l = line()
    advance()
    return l
  end
  local function ended()
    return T.nl and nest == 0
  end

  -- parse: text -> tree ---------------------------------------------------------
  local expr, stmts, statement, lambda, ifexpr, blockexpr, whenexpr, trystmt
  local stmtat, iterat = nil, nil  -- where the current statement starts; what a for loop goes over
  local subs  -- the dsh values of the block being read: {node, hole, frag, paren}
  local topnames = {}  -- names declared at the top so far (import checks them)
  local bad, stopped  -- the editor: the first syntax error; an error the parse cannot go on after
  -- soft block names (spec/16 L7): softoff[n] is the line of a declaration of n in scope, so n is a plain name there;
  -- softused[n] the line of its first use as a block in this scope (and the ones closed inside it). Lexical: each scope
  -- construct enters with softused empty and leaves with softoff as it was, its uses merged into the outer softused
  local softoff, softused = {}, {}
  if ses then
    for n in pairs(ses.names) do
      local L = BLOCKS[n]
      if L and L.soft then
        softoff[n] = 0
      end
    end
  end
  local function isblock(n)
    local L = BLOCKS[n]
    return L and not softoff[n] and L
  end
  local function bind(n, at, hoisted)
    local L = BLOCKS[n]
    if not (L and L.soft) then
      return
    end
    if hoisted and softused[n] then
      fail(at, "D3", "'" .. n .. "' is used as the " .. (L.what or n) .. " block on line " .. softused[n]
        .. "; a function of this name stands above its first use (functions are known in the whole file), or give it another name")
    end
    -- a new table: the ones saved by enclosing scopes stay as they were
    local o = {}
    for k, v in pairs(softoff) do
      o[k] = v
    end
    o[n] = lineof(at)
    softoff = o
  end
  local function enter()
    local so, su = softoff, softused
    softused = {}
    return so, su
  end
  local function leave(so, su)
    for k, v in pairs(softused) do
      if not su[k] or v < su[k] then
        su[k] = v
      end
    end
    softoff, softused = so, su
  end

  -- ${ … } inside a string or a block: p at '{'; returns the node and the position after '}'
  -- maybe: ${e?} is allowed (run { }: "maybe nothing", spec/10-dsh.md); the third result tells
  function subexpr(p, maybe)
    local sT, spos, snest = T, pos, nest
    seek(p + 1)
    nest = 1
    if is"}" then
      fail(p, "D6", "empty ${ }: put a name or an expression inside it, as in ${x}")
    end
    local e = expr()
    local q = maybe and is"?"
    if q then
      advance()
    end
    local bang = maybe and not q and is"!" and match(src, "^%s*}", T.z + 1)
    if bang then
      advance()
    end
    if not is"}" then
      unexpected("'}' (${ } holds one expression" .. (maybe and not q and "; ${x?} for 'maybe nothing'" or "") .. ")")
    end
    local after = T.z + 1
    T, pos, nest = sT, spos, snest
    return e, after, q, bang
  end

  -- a type after ':': read into {n, at, args, nullable} or {fn = true}; the names are
  -- checked when names are resolved, the value when it is bound (D33 for a literal, an error at run time otherwise)
  local function skiptype()
    local at = T.a
    -- (A, B) -> R (a parameter may be named: (x: Int) -> R), checked when it is called; (T)? is T, nullable
    if accept"(" then
      local ps = {}
      if not is")" then
        repeat
          if T.t == "name" and peek().t == "op" and peek().v == ":" then
            advance()
            advance()
          end
          ps[#ps + 1] = skiptype()
        until not accept","
      end
      expect")"
      if accept"->" then
        local r = skiptype()
        return {fn = true, at = at, ps = ps, r = r, nullable = accept"?" or nil}
      end
      if #ps == 1 then
        local t = ps[1]
        if accept"?" then
          t.nullable = true
        end
        return t
      end
      unexpected("'->' (a function type is (A, B) -> R)")
    end
    if T.t ~= "name" then
      unexpected("type")
    end
    local t = {n = T.v, at = at}
    advance()
    while is"." do
      advance()
      if is"(" then
        fail(at, "D5", "a function type with a receiver (" .. t.n .. ".() -> R) is not in dialectsh script: take the receiver as the first parameter, (" .. t.n .. ") -> R, and call it as f(x)")
      end
      if T.t ~= "name" then
        unexpected("type")
      end
      t.n = t.n .. "." .. T.v
      advance()
    end
    if is"<" then
      advance()
      t.args = {}
      repeat
        if is"*" then
          advance()
          t.args[#t.args + 1] = {n = "Any", at = T.a, nullable = true}
        else
          t.args[#t.args + 1] = skiptype()
        end
      until not accept","
      -- List<Int>= and List<List<Int>>: the > that ends the arguments is the first character of the token
      if T.t == "op" and #T.v > 1 and sub(T.v, 1, 1) == ">" then
        seek(T.a + 1)
      else
        expect">"
      end
    end
    -- a function type is written (A) -> B, so a lambda's `{ s: Int -> … }` ends its type at ->
    if is"?" then
      advance()
      t.nullable = true
    end
    return t
  end

  local function args()  -- at '('; returns a list of nodes; l.named = {{n, at, e}} for `name = value`
    local l = {}
    nest = nest + 1
    advance()
    if not is")" then
      repeat
        if T.t == "name" and peek().v == "=" and peek().t == "op" then
          local n, at = T.v, T.a
          advance()
          advance()
          l.named = l.named or {}
          for _, x in ipairs(l.named) do
            if x.n == n then
              fail(at, "D8", "'" .. n .. "' is given twice")
            end
          end
          l.named[#l.named + 1] = {n = n, at = at, e = expr()}
        else
          if l.named then
            fail(T.a, "D8", "a positional argument after a named one")
          end
          l[#l + 1] = expr()
        end
      until not accept"," or is")"
    end  -- a trailing comma is allowed (Kotlin)
    nest = nest - 1
    expect")"
    return l
  end
  local function trailing(l)
    if is"{" and not T.nl then
      local s = nest
      nest = 0
      l[#l + 1] = lambda()
      l.trail = true
      nest = s
    end
    return l
  end

  local function listormap()
    local l0 = line()
    nest = nest + 1
    advance()
    if is":" then
      advance()
      nest = nest - 1
      expect"]"
      return {k = "emptymap", l = l0}
    end
    if is"]" then
      nest = nest - 1
      advance()
      return {k = "list", l = l0, items = {}}
    end
    local items, ismap = {}, nil
    repeat
      if is"]" then
        break
      end  -- trailing comma
      local key
      local nx = peek()
      if (T.t == "name" or T.t == "kw") and nx.t == "op" and nx.v == ":" then
        key = {k = "key", s = T.v, l = line()}
        advance()
      else
        key = expr()
      end
      if is":" then
        if ismap == false then
          fail(T.a, "D9", "a list cannot hold 'key: value'; a map is written [a: 1, b: 2], a list [1, 2]")
        end
        ismap = true
        advance()
        items[#items + 1] = key
        items[#items + 1] = expr()
      else
        if ismap then
          unexpected("':'")
        end
        ismap = false
        items[#items + 1] = key
      end
    until not accept","
    nest = nest - 1
    expect"]"
    return {k = ismap and "map" or "list", l = l0, items = items}
  end

  local function primary()
    local t, l = T, line()
    -- (a decimal one, 9223372036854775808.0: EX.num refuses it as any other with no exact value, and .toDouble() takes it)
    if t.t == "num" then
      if t.edge and not t.float then
        fail(t.a, "D2", "the integer " .. t.v .. " does not fit in dialectsh's integers (64 bits, the largest is 9223372036854775807); for an approximate value write a Double: " .. t.v .. ".0.toDouble()")
      end
      advance()
      return {k = "num", v = t.v, l = l, at = t.a}
    end
    if t.t == "str" then
      advance()
      return {k = "str", parts = strparts(t), l = l, char1 = t.kind == "sq" and utf8.len(sub(src, t.a + 1, t.z - 1)) == 1
        and sub(src, t.a + 1, t.a + 1) ~= "\\" and sub(src, t.a + 1, t.z - 1) or nil, at = t.a}
    end
    if is"true" or is"false" then
      advance()
      return {k = "bool", v = t.v, l = l}
    end
    if is"null" then
      advance()
      return {k = "null", l = l}
    end
    if is"(" then
      nest = nest + 1
      advance()
      local e = expr()
      nest = nest - 1
      expect")"
      return {k = "paren", e = e, l = l}
    end
    if is"[" then
      return listormap()
    end
    if is"{" then
      local s = nest
      nest = 0
      local f = lambda()
      nest = s
      return f
    end
    if is"if" then
      return ifexpr()
    end
    if is"when" then
      return whenexpr(true)
    end
    if is"try" then
      local s = trystmt()
      return {k = "tryx", s = s, l = s.l}
    end  -- try as a value (Kotlin): the last expression of try or catch
    if is"throw" then
      advance()
      return {k = "throwx", e = expr(), l = l}
    end  -- a ?: throw "…" (Kotlin): never gives a value
    if is"return" or is"break" or is"continue" then
      local w, at = T.v, T.a
      advance()  -- a ?: return …: only as a val's or a name's value (RS.decl)
      local st
      if w ~= "return" then
        st = {k = "jump", w = w, at = at, l = l}
      elseif T.nl or is"}" or is";" or is")" or T.t == "eof" then
        st = {k = "ret", at = at, l = l}
      else
        st = {k = "ret", at = at, l = l, e = expr()}
      end
      return {k = "jumpx", s = st, l = l, at = at, w = w}
    end
    if t.t == "name" and isblock(t.v) then
      local nx = peek()
      if (nx.v == "{" or nx.v == "(") and nx.t == "op" and not nx.nl then
        local L = BLOCKS[t.v]
        -- a soft name: sel( is never the block; cli(…) is the block only when '{' follows its ')' on the line. Its
        -- arguments are read once (spec/16 L7): then the next token says which it is
        if not L.soft or nx.v == "{" then
          return blockexpr()
        end
        if L.args then
          local pre = {n = t.v, p0 = t.a, l0 = l}
          advance()
          local at = T.a
          pre.a = args()
          if is"{" and not T.nl then
            return blockexpr(pre)
          end
          return {k = "call", f = {k = "name", n = pre.n, at = pre.p0}, args = pre.a, at = at}
        end
      end
    end
    if t.t == "name" then
      if KOTLINNAME[t.v] and find(src, "^<%s*%u[%w_%.%s,?<>]*>%s*%(", t.z + 1) then
        fail(t.a, "D5", "unknown name '" .. t.v .. "'; " .. KOTLINNAME[t.v])
      end  -- mutableMapOf<K, V>()
      advance()
      return {k = "name", n = t.v, at = t.a}
    end
    if t.t == "kw" and t.v == "do" then
      fail(t.a, "D2", "'do' is not in this version: for a loop that runs at least once write while (true) { …; if (!(cond)) break }")
    end
    if t.t == "kw" then
      fail(t.a, "D2", "'" .. t.v .. "' " .. ((t.v == "class" or t.v == "object" or t.v == "this" or t.v == "do") and "is not in this version" or "cannot stand here"))
    end
    unexpected("expression")
  end

  local function postfix(e)
    while true do
      if (is"." or is"?.") then
        local safe = T.v == "?."
        advance()
        if T.t ~= "name" and T.t ~= "kw" then
          unexpected("name")
        end
        local m, mat = T.v, T.a
        advance()
        -- Kotlin's receiver scopes: the block's names would be looked up as plain names (add(1) as a function)
        if (m == "apply" or m == "run") and is"{" and not T.nl then
          fail(mat, "D5", "dialectsh script has no receiver scopes (." .. m .. " { … } with this as the value): write ."
            .. (m == "apply" and "also { it.add(1) }" or "let { it.uppercase() }") .. ", naming the value it")
        end
        if is"(" and not T.nl then
          local a = trailing(args())
          if a.named and m == "copy" and #a == 0 then
            a.copy = true
          end
          local lim = a[2] or a.named and a.named[1] and a.named[1].n == "limit" and a.named[1].e
          if m == "split" and lim and lim.k == "num" and lim.v == "1" then
            fail(mat, "D30", "split(sep, 1) is the whole string (a limit counts pieces, as in Kotlin); to split once write split(sep, 2)")
          end
          do
            local w = copied(e, m)
            if w then
              fail(mat, "D31", w)
            end
          end
          e = {k = "mcall", o = e, m = m, safe = safe, args = a, at = mat}
        elseif is"{" and not T.nl then
          do
            local w = copied(e, m)
            if w then
              fail(mat, "D31", w)
            end
          end
          e = {k = "mcall", o = e, m = m, safe = safe, args = trailing({}), at = mat, trailonly = true}
        else
          e = {k = "get", o = e, m = m, safe = safe, at = mat}
        end
      elseif is"(" and not T.nl then
        local at = T.a
        local a0 = args()
        -- sel(doc) { .a } (jq's form): the query block takes no argument (spec/16 L7), so it is named
        if e.k == "name" and e.n == "sel" and BLOCKS.sel and not softoff.sel and is"{" and not T.nl and (peek().v == "." or peek().v == "..") then
          fail(at, "D3", "sel(x) { … } is written sel { … }.findAll(x) (or .get(x)): a query block takes no argument")
        end
        e = {k = "call", f = e, args = trailing(a0), at = at}
      elseif is"{" and not T.nl and e.k == "name" then
        local at, n = T.a, e.n
        -- a declared soft name: { } is a lambda for it, not the block (spec/16 L7)
        if BLOCKS[n] and softoff[n] then
          local fa = peek().a
          local ok, a = pcall(trailing, {})
          if not ok then
            if type(a) == "table" and a.k == "syntax" and softoff[n] > 0 and a.pos == fa then
              local tag = a.code and " [" .. a.code .. "]" or ""
              local m0 = tag ~= "" and a.m:sub(-#tag) == tag and a.m:sub(1, -#tag - 1) or a.m
              a.m = m0 .. "; '" .. n .. "' is declared on line " .. softoff[n] .. ", so " .. n .. " { } is not the " .. (BLOCKS[n].what or n) .. " block there" .. tag
            end
            error(a, 0)
          end
          e = {k = "call", f = e, args = a, at = at}
        else
          e = {k = "call", f = e, args = trailing({}), at = at}
        end
      elseif is"[" and not T.nl then
        nest = nest + 1
        advance()
        local i = expr()
        nest = nest - 1
        expect"]"
        e = {k = "idx", o = e, i = i}
      elseif is"!!" and not T.nl then
        advance()
        e = {k = "nn", e = e}
      else
        return e
      end
    end
  end

  local function unary()
    local l = line()
    if is"-" then
      advance()
      -- -9223372036854775808, the least integer: its magnitude alone does not fit, so the minus and the digits are one literal
      if T.t == "num" and T.edge then
        local t = T
        advance()
        return postfix({k = "num", v = "-" .. t.v, l = l, at = t.a})
      end
      return {k = "neg", x = unary(), l = l}
    end
    if is"+" then
      advance()
      return unary()
    end
    if is"!" then
      advance()
      return {k = "not", x = unary(), l = l}
    end
    if is"++" or is"--" then
      fail(T.a, "D11", "'" .. T.v .. "' goes after a name, as a statement of its own: x" .. T.v .. " (or x " .. sub(T.v, 1, 1) .. "= 1)")
    end
    return postfix(primary())
  end
  local function contline(v)
    return v == "?:" or v == "&&" or v == "||"
  end
  local function binlevel(sub_, opsset, k)
    return function()
      local a = sub_()
      while true do
        local v = (T.t == "op" or T.t == "kw" or T.t == "name") and T.v
        if T.t == "name" and not (v == "until" or v == "downTo" or v == "step" or v == "div" or v == "matches") then
          break
        end
        local bang = false
        if not (v and opsset[v]) then
          if opsset["!in"] and is"!" and peek().v == "in" and peek().a == T.z + 1 then
            v = "!in"
            bang = true
          else
            break
          end
        end
        if ended() and not contline(v) then
          break
        end
        local opat = T.a
        advance()
        if bang then
          advance()
        end
        -- s matches re { … }: Kotlin's infix CharSequence.matches(Regex), the call s.matches(r)
        if v == "matches" then
          a = {k = "mcall", o = a, m = "matches", args = {sub_()}, at = opat}
          goto
          next
        end
        a = {k = k, op = v, a = a, b = sub_(), at = opat}
        -- "a" / "b": two strings never divide; the run time says the same for values that are strings
        if k == "arith" and v == "/" and a.a.k == "str" and a.b.k == "str" then
          local function lit(x)
            return #x.parts == 1 and x.parts[1].lit or "…"
          end
          fail(opat, "D2", "'/' on two strings; paths join as File(\"" .. lit(a.a) .. "\") / \"" .. lit(a.b) .. "\"")
        end
        if k == "arith" and (v == "+" or v == "-") then
          local c, o = a.a.char1 and a.a or a.b.char1 and a.b, a.a.char1 and a.b or a.a  -- 'a' + 1: Kotlin's Char arithmetic
          if c and (o.k == "num" or (o.k == "neg" and o.x.k == "num")) then
            fail(c.at, "D2", "'" .. c.char1 .. "' is a one-character string, not a Char: dialectsh script has no Char \z
              type, so '" .. c.char1 .. "' " .. v .. " n would " .. (v == "+" and "join the text" or "fail") .. "; for a \z
              shifted letter look it up: val abc = \"abcdefghijklmnopqrstuvwxyz\"; abc[(abc.indexOf(c) + n) % 26]")
          end
        end
        ::next::
      end
      return a
    end
  end
  local mult = binlevel(unary, set"* / % div", "arith")
  local addi = binlevel(mult, set"+ -", "arith")
  local range = binlevel(addi, set"..", "range")
  local infix = binlevel(range, set"until downTo step matches", "range")  -- Kotlin: one level, left to right: 10 downTo 0 step 2
  local function elvis()
    local a = infix()
    if is"?:" then
      advance()
      return {k = "elvis", a = a, b = elvis()}
    end
    return a
  end
  local function istype()  -- the right side of is: a kind name or a data class, maybe with ?
    if T.t ~= "name" then
      unexpected("a kind (" .. ISLIST .. ") or a data class")
    end
    local t = {tn = T.v, at = T.a}
    advance()
    if is"<" or is"." then
      fail(T.a, "D2", "is checks the kind only: write is " .. t.tn)
    end
    if T.t == "op" and T.v == "?" and T.a == t.at + #t.tn then
      advance()
      t.nullable = true
    end
    return t
  end
  local inlevel = binlevel(elvis, set"in !in", "in")
  local function member()
    local a = inlevel()
    while true do
      local neg = is"!" and peek().v == "is" and peek().a == T.z + 1
      if not (is"is" or neg) or ended() then
        break
      end
      local at = T.a
      advance()
      if neg then
        advance()
      end
      local t = istype()
      a = {k = "is", a = a, neg = neg, t = t, at = at}
    end
    return a
  end
  local compare = binlevel(member, set"< > <= >=", "cmp")
  local equality = binlevel(compare, set"== != === !==", "eq")
  local conj = binlevel(equality, set"&&", "and")
  expr = binlevel(conj, set"||", "or")

  -- statements until '}' (not consumed) or eof. The editor's parse goes on after a syntax error: the rest of the statement
  -- is only lexed (for its spans), and the next statement starts at the next line, ';' or the '}' of the block
  local function resync(p)
    local depth, first = 0, true
    while true do
      local ok, t = pcall(lex, p)
      if not ok then
        p = p + 1
      else
        if t.t == "eof" or (not first and t.nl and depth <= 0) then
          seek(t.a)
          return
        end
        if t.t == "op" then
          if t.v == "{" or t.v == "(" or t.v == "[" then
            depth = depth + 1
          elseif t.v == "}" or t.v == ")" or t.v == "]" then
            if depth <= 0 and t.v == "}" then
              seek(t.a)
              return
            end
            depth = depth - 1
          elseif t.v == ";" and depth <= 0 then
            seek(t.z + 1)
            return
          end
        end
        if t.a > hi then
          span(t.t, t.a, t.z, t.v)
          hi = t.z
        end
        p = t.z + 1
        first = false
      end
    end
  end
  local function onestmt(top)
    local at0 = T.a
    local ok, s = pcall(statement, top)
    -- a plain syntax error on a line that reads as a command (du -sh .): the run { } it wants is told instead
    if not ok then
      if type(s) == "table" and s.k == "syntax" and (not s.code or s.generic) and s.line and s.line <= lineof(at0) + 1 then
        local m = SHLINE(src, at0)
        if m then
          fail(at0, "D12", m)
        end
      end
      error(s, 0)
    end
    if not (is";" or is"}" or T.t == "eof" or T.nl) then
      kotlinstart(T, s, at0)
      if T.t == "name" and T.v == "to" then
        fail(T.a, "D12", "dialectsh script has no pairs (a to b): a map is written [a: b], two values as a list [a, b]")
      end
      if T.t == "name" and T.v == "as" then
        fail(T.a, "D2", ASHINT)
      end
      if is"?" then
        fail(T.a, "D2", sub(src, T.a, T.a + 1) == "??" and "dialectsh script writes '??' as '?:': x ?: default" or "dialectsh script has no ?: ternary: write if (c) a else b")
      end
      if match(sub(src, 1, T.a - 1), "[^%w_]new%s*$") or match(sub(src, 1, T.a - 1), "^new%s*$") then
        fail(T.a, "D2", "dialectsh script has no 'new': a data class is called as P(…); a file is read with run { cat f }, JSON with s.parseJson()")
      end
      local pw, ws = match(sub(src, 1, T.a - 1), "([%a_][%w_]*)([ \t]+)$")  -- if (c) echo yes: the body is a command
      if pw and (SHWORDS[pw] or sub(src, T.a, T.a) == "$") and not STMT0[pw] then
        fail(T.a - #ws - #pw, "D12", "a command in dialectsh script is run { " .. pw .. " … }")
      end
      do
        local m = SHLINE(src, at0)
        if m then
          fail(at0, "D12", m)
        end
      end
      fail(T.a, "D12", "one statement per line; put ';' between statements")
    end
    return s
  end
  -- a line that starts with + or - after a statement (val msg = "a"⏎  + "b" would quietly leave out "b", as Kotlin does)
  local function contop(l)
    if #l > 0 and T.nl and (is"+" or is"-") then
      fail(T.a, "D2", "a line that starts with '" .. T.v
        .. "' is a new statement (as in Kotlin), so the line above ends before it: put the '" .. T.v .. "' at the end of the line above; a value on its own line is (" .. T.v .. "x)")
    end
  end
  function stmts(top)
    local l, n0 = {}, nest
    while true do
      while accept";" do
      end
      if T.t == "eof" then
        return l
      end
      if is"}" then
        if not (top and lenient) then
          return l
        end
        bad = bad or {k = "syntax", m = "unexpected '}'", line = line(), pos = T.a}
        advance()
      elseif lenient then
        local s0 = T.a
        local ok, s = pcall(function(t)
          contop(l)
          return onestmt(t)
        end, top)
        if ok then
          l[#l + 1] = s
        elseif type(s) ~= "table" then
          error(s, 0)
        elseif stopped or s.k ~= "syntax" or s.eof then
          stopped = true
          error(bad or s, 0)
        else
          bad = bad or s
          nest = n0
          resync(math.max(s.pos or T.a, s0))
        end
      else
        contop(l)
        l[#l + 1] = onestmt(top)
      end
    end
  end
  local function block()  -- '{' statements '}': {stmts, cl = line of '}'}
    expect"{"
    local snest = nest
    local so, su = enter()
    nest = 0
    local l = stmts()
    nest = snest
    leave(so, su)
    local cl = line()
    expect"}"
    return {stmts = l, cl = cl}
  end
  function trystmt()  -- at 'try': try { } catch (e[: Kind]) { } … finally { }
    local t, l0 = T, line()
    advance()
    local s = {k = "try", l = l0, body = block()}
    while is"catch" do
      local cl0, ca = line(), T.a
      advance()
      expect"("
      if T.t ~= "name" then
        unexpected("name")
      end
      local n, na = T.v, T.a
      advance()
      if T.t == "name" then
        fail(na, "D2", "a catch is written catch (" .. T.v .. ": " .. n .. "), or catch (" .. T.v .. ") for any")
      end
      local ty
      if accept":" then
        ty = istype()
      end
      expect")"
      s.catches = s.catches or {}
      if s.catch and not s.catch.t then
        fail(ca, "D27", "this catch is never reached: the catch above it has no kind and takes every error")
      end
      local so, su = enter()
      bind(n, na)
      s.catch = {n = n, na = na, l = cl0, b = block(), t = ty}
      s.catches[#s.catches + 1] = s.catch
      leave(so, su)
    end
    if is"finally" then
      local fl = line()
      advance()
      s.fin = {l = fl, b = block()}
    end
    if not s.catch and not s.fin then
      fail(t.a, "D18", "try needs catch or finally: try { … } catch (e) { … }")
    end
    return s
  end
  local function body()  -- of if/while/for/when: a block or one statement
    if is"{" then
      return block()
    end
    local so, su = enter()
    local st = statement()
    leave(so, su)
    return {stmts = {st}, cl = 0}
  end

  function lambda()
    local l0 = line()
    advance()  -- '{'
    if (T.t == "str" or T.t == "name") and peek().v == ":" and not (T.t == "name" and (match(sub(src, T.z + 1, T.z + 2),
      "^::") or match(sub(src, T.z + 1, T.z + 300), "^[^}\n]-%->"))) then  -- Python's {"a": 1}; not { s: Int -> … }
      fail(T.a, "D2", "a map is written [a: 1] or [\"a b\": 1] in dialectsh script; { … } is a lambda")
    end
    local params, so, su
    -- Kotlin's destructured parameter { (k, v) -> }: a map's lambdas already get the key and the value
    if is"(" and match(sub(src, T.a, T.a + 200), "^%(%s*[%a_][%w_]*%s*,[%w_%s,]*%)%s*%->") then
      local ns = match(sub(src, T.a, T.a + 200), "^%(%s*([%w_%s,]-)%s*%)"):gsub("%s*,%s*", ", ")
      fail(T.a, "D2", "a lambda's parameters have no parentheses (no destructuring): a map's forEach, map, filter … give \z
        the key and the value, { " .. ns .. " -> … }; for a list of pairs write { p -> val (" .. ns .. ") = p … }")
    end
    do  -- names followed by '->'
      local sT, spos = T, pos
      local ok, list = pcall(function()
        local ps = {}
        if is"->" then
          return ps
        end
        while true do
          if T.t ~= "name" then
            error("no")
          end
          ps[#ps + 1] = {T.v, T.a}
          advance()
          if is":" then
            advance()
            ps[#ps].ty = skiptype()
          end
          if is"," then
            advance()
          elseif is"->" then
            return ps
          else
            error("no")
          end
        end
      end)
      if not ok and type(list) == "table" then
        error(list, 0)
      end
      -- the parameters are bound before the token after '->' is read: a string's ${ } is read with the token
      so, su = enter()
      if ok then
        params = list
        for _, p in ipairs(params) do
          bind(p[1], p[2])
        end
        advance()
      else
        T, pos = sT, spos
      end
    end
    local snest = nest
    nest = 0
    local l = stmts()
    nest = snest
    leave(so, su)
    local cl = line()
    expect"}"
    return {k = "lambda", params = params, body = l, l = l0, cl = cl}
  end

  -- when (x) { 1, 2 -> a; in r -> b; else -> c } and when { cond -> a; else -> b }: an if chain
  function whenexpr(valued)
    local l0, a0 = line(), T.a
    advance()
    local w = {k = "when", valued = valued, l = l0, arms = {}}
    if accept"(" then
      nest = nest + 1
      w.subj = expr()
      nest = nest - 1
      expect")"
    end
    if not is"{" then
      unexpected("'{'")
    end
    local s0 = nest
    nest = 0
    advance()
    while true do
      while accept";" do
      end
      if is"}" then
        break
      end
      if w.haselse then
        fail(T.a, "D21", "else must be the last branch of a when")
      end
      local arm = {l = line(), conds = {}}
      if accept"else" then
        w.haselse = true
        arm.els = true
      else
        repeat
          local neg = false
          if is"!" and peek().v == "in" then
            advance()
            neg = true
          end
          local negis = not neg and is"!" and peek().v == "is"
          if w.subj and (is"is" or negis) then
            advance()
            if negis then
              advance()
            end
            arm.conds[#arm.conds + 1] = {istype = istype(), neg = negis}
          elseif w.subj and (is"in" or neg) then
            advance()
            arm.conds[#arm.conds + 1] = {isin = true, neg = neg, e = expr()}
          else
            arm.conds[#arm.conds + 1] = {e = expr()}
            if not w.subj then
              local at, m = condcmd(arm.conds[#arm.conds].e)
              if at then
                fail(at, "D29", m)
              end
            end
          end
        until not accept","
      end
      if not is"->" then
        unexpected("'->'")
      end
      advance()
      arm.b = body()
      w.arms[#w.arms + 1] = arm
      if not (T.nl or is";" or is"}") then
        fail(T.a, "D12", "one branch per line; put ';' between branches")
      end
    end
    w.close = line()
    if valued and not w.haselse then
      fail(a0, "D13", "a when used as a value needs an else")
    end
    advance()
    nest = s0
    return w
  end
  function ifexpr()
    local l0, a0 = line(), T.a
    advance()
    expect"("
    nest = nest + 1
    local c = expr()
    nest = nest - 1
    expect")"
    local at, m = condcmd(c)
    if at then
      fail(at, "D29", m)
    end
    local a = body()
    local el = line()
    if not accept"else" then
      fail(a0, "D13", "an if used as a value needs an else: if (c) a else b")
    end
    return {k = "ifx", c = c, a = a, el = el, b = is"if" and ifexpr() or body(), l = l0}
  end

  -- a block language: `name { … }` or `name(args) { … }`; the module reads its text (lib/dsh/blocks.lua lists them). Its `${ }`
  -- values (C.expr, C.name) are holes in its fragments, filled when the tree is emitted, before the module's lower runs.
  local C = {src = src, starts = starts, lineof = lineof, fail = fail, span = span, F = F, J = J, q = q, lead = lead, writer = fwriter, joinargs = rawjoin}
  local function hole(node, paren)
    local h = {}
    local f = {{0, h}}
    subs[#subs + 1] = {node = node, hole = h, frag = f, paren = paren}
    return f
  end
  C.expr = function(p, maybe)
    local e, after, q, bang = subexpr(p, maybe)
    return hole(e, true), after, q, bang
  end
  C.name = function(n, p)
    return hole({k = "name", n = n, at = p})
  end
  local prologue = {}
  C.prologue = function(s)
    prologue[#prologue + 1] = s
  end
  -- fraction literals: made once when the chunk loads (__Q[i]), not at each evaluation; one per value
  -- The block callbacks and the emitter share the same prologue through C.
  do
    local l, at = {}, {}
    function C.ratref(p, q, neg)
      local k = (neg and "-" or "") .. p .. "/" .. q
      local i = at[k]
      if not i then
        i = #l + 1
        l[i] = "__d.Q(" .. p .. ", " .. q .. (neg and ", true)" or ")")
        at[k] = i
      end
      return "__Q[" .. i .. "]"
    end
    function C.ratflush()
      if #l > 0 then
        table.insert(prologue, 1, "local __Q = {" .. concat(l, ", ") .. "}")
        l, at = {}, {}
      end
    end
  end
  local namedargs, readblock, chainopts = blockparse({
    C = C, concat = concat, fail = fail, fencehints = fencehints, find = find, hole = hole, lineof = lineof,
    match = match, opts = opts, span = span, src = src, sub = sub
  })
  -- pre: the name and arguments a soft block's call form read already (cli(…) {)
  function blockexpr(pre)
    local n, p0, l0 = T.v, T.a, line()
    if pre then
      n, p0, l0 = pre.n, pre.p0, pre.l0
    end
    local L = BLOCKS[n]
    if L.soft and not softused[n] then
      softused[n] = l0
    end
    local cand = p0 == stmtat  -- the block starts a statement
    local iter = p0 == iterat  -- the block is what a for loop goes over
    local a = pre and pre.a
    if not pre then
      advance()
      if is"(" then
        if not L.args then
          fail(T.a, "D14", "'" .. n .. "' takes no arguments; write " .. n .. " { … }")
        end
        a = args()
      end
    end
    namedargs(a, L, n)
    if not is"{" then
      unexpected("'{'")
    end
    if T.nl then
      fail(T.a, "D14", "the '{' of a block stands on the line of its name")
    end
    local b = {name = n, at = p0, line = l0, open = T.a, stmt = cand}
    local ssubs = subs
    subs = {}
    local node, e = readblock(T, a, L, n, b)
    local inner = subs
    subs = ssubs
    if span then
      span("blockend", e - 1, e - 1, n)
    end
    seek(e)
    local chain = {}
    while L.methods and is"." and peek().t == "name" and L.methods[peek().v] do
      local at = T.a
      advance()
      local m = T.v
      advance()
      if not is"(" and #chain > 0 then
        seek(at)
        break
      end  -- run { … }.result().status: a property of the answer
      if not is"(" then
        unexpected("'('")
      end
      local ca = trailing(args())
      chainopts(ca, L, m)
      chain[#chain + 1] = {n = m, at = at, args = ca}
    end
    -- nothing follows: the block is the statement; a '.' on the next line continues it (a receiver, as on its line)
    b.stmt = cand and (T.t == "eof" or T.nl and not (is"." or is"?.") or is";" or is"}" or is"else")
    b.cand = cand  -- a statement's place, whatever follows (a grouped if's last branch: statement)
    b.ctx = b.stmt and "statement" or (iter and is")") and "iterate" or "value"  -- lowering context (statement, iteration or value)
    return {k = "block", L = L, b = b, node = node, chain = chain, subs = inner, l = l0}
  end

  -- fun f(a, b = 1) { … } / = e, and data class P(val x, val y = 0)
  local function fundecl(top)
    local l0, at = line(), T.a
    advance()
    if is"<" then
      fail(T.a, "D2", "dialectsh script has no generic functions: write fun name(x) without <T>: a parameter without a type takes any value, and one with a type (x: Number) is checked")
    end
    if T.t ~= "name" then
      unexpected("function name")
    end
    local n, na = T.v, T.a
    advance()
    if is"." then
      fail(na, "D2", "dialectsh script has no extension functions: write fun name(s: " .. n .. ", …) and call name(x, …)")
    end
    if top then
      topnames[n] = true
    end
    bind(n, na, true)
    local so, su = enter()
    expect"("
    nest = nest + 1
    local ps = {}
    if not is")" then
      repeat
        if T.t ~= "name" then
          unexpected("parameter name")
        end
        bind(T.v, T.a)
        if T.v == "vararg" and peek().t == "name" then
          fail(T.a, "D2", "dialectsh script has no vararg: take a list, and call f([a, b])")
        end
        local p = {n = T.v, at = T.a}
        advance()
        if accept":" then
          p.ty = skiptype()
        end
        if accept"=" then
          p.default = expr()
        end
        ps[#ps + 1] = p
      until not accept"," or is")"
    end
    nest = nest - 1
    expect")"
    local rty
    if accept":" then
      rty = skiptype()
    end
    local f = {k = "fun", n = n, na = na, params = ps, l = l0, at = at, top = top, rty = rty}
    if accept"=" then
      f.e = expr()
      f.cl = 0
    else
      if not is"{" then
        unexpected("'{' or '='")
      end
      local snest = nest
      nest = 0
      advance()
      f.body = stmts()
      nest = snest
      f.cl = line()
      expect"}"
    end
    leave(so, su)
    return f
  end
  local function dataclass(top)
    local l0, at = line(), T.a
    advance()
    advance()  -- 'data' 'class'
    if T.t ~= "name" then
      unexpected("class name")
    end
    local n, na = T.v, T.a
    advance()
    if top then
      topnames[n] = true
    end
    bind(n, na, true)
    expect"("
    nest = nest + 1
    local ps = {}
    if not is")" then
      repeat
        local var = is"var"
        if is"val" or is"var" then
          advance()
        end
        if T.t ~= "name" then
          unexpected("property name")
        end
        local p = {n = T.v, at = T.a, var = var}
        advance()
        for _, o in ipairs(ps) do
          if o.n == p.n then
            fail(p.at, "D3", "'" .. p.n .. "' is already a property")
          end
        end
        if accept":" then
          p.ty = skiptype()
        end
        if accept"=" then
          p.default = expr()
        end
        ps[#ps + 1] = p
      until not accept"," or is")"
    end
    nest = nest - 1
    expect")"
    if is"{" then
      fail(T.a, "D2", "a data class has no body in dialectsh script: write its functions outside, taking it: fun total(m) = m.a + m.b")
    end
    if is":" then
      fail(T.a, "D2", "a data class has no supertypes in dialectsh script (an error class is data class E(val message), thrown as it is)")
    end
    return {k = "data", n = n, na = na, params = ps, l = l0, at = at, top = top}
  end
  -- if (run { test … }): D29 (condcmd)
  local function cond()
    expect"("
    nest = nest + 1
    local c = expr()
    nest = nest - 1
    expect")"
    local at, m = condcmd(c)
    if at then
      fail(at, "D29", m)
    end
    return c
  end

  function statement(top)
    local t, l0 = T, line()
    if is"val" or is"var" then
      local kind = T.v
      advance()
      if is"(" then  -- destructuring
        advance()
        local names = {}
        repeat
          if T.t ~= "name" then
            unexpected("name")
          end
          names[#names + 1] = {n = T.v, at = T.a}
          if top then
            topnames[T.v] = true
          end
          advance()
          if accept":" then
            names[#names].ty = skiptype()
          end
        until not accept","
        expect")"
        expect"="
        -- the names are in scope after their value (spec/16 L7)
        local e = expr()
        for _, x in ipairs(names) do
          bind(x.n, x.at)
        end
        return {k = "destr", kind = kind, names = names, e = e, l = l0, at = t.a, top = top}
      end
      if T.t ~= "name" then
        unexpected("name")
      end
      local n, na = T.v, T.a
      advance()
      if top then
        topnames[n] = true
      end
      local ty
      if accept":" then
        ty = skiptype()
      end
      if not accept"=" then
        if T.t == "name" and T.v == "by" then
          unexpected()
        end
        if kind == "val" then
          fail(na, "D15", "a val needs a value: val x = …")
        end
        bind(n, na)
        return {k = "decl", kind = kind, n = n, na = na, l = l0, at = t.a, top = top, ty = ty}
      end
      local e = expr()
      bind(n, na)
      return {k = "decl", kind = kind, n = n, na = na, e = e, l = l0, at = t.a, top = top, ty = ty}
    end
    if is"fun" then
      return fundecl(top)
    end
    if t.t == "name" and t.v == "import" and peek().t == "name" and peek().v == "block" then  -- import block.NAME: a library block
      if not top then
        fail(t.a, "B2", "import stands at the top of the script")
      end
      advance()
      advance()
      expect"."
      if T.t ~= "name" then
        unexpected("block name")
      end
      local n, at = T.v, T.a
      advance()
      if rawget(BLOCKS, n) or getmetatable(BLOCKS).__index[n] then
        return {k = "nop", l = lineof(at)}
      end
      local ok, m = pcall(require, "block_" .. n)
      if not ok then
        fail(at, "B2", type(m) == "string" and m:find("^DSH_BLOCK_PATH: ") and m or "no library block '" .. n .. "' (block_" .. n .. ".lua on DSH_BLOCK_PATH)")
      end
      local L = libblock(n, m and m.block)
      if not L then
        fail(at, "B2", "block_" .. n .. ".lua is not a library block (block = {library = true, parse, lower})")
      end
      if topnames[n] then
        fail(at, "D3", "'" .. n .. "' is already a name")
      end
      BLOCKS[n] = L
      return {k = "nop", l = lineof(at)}
    end
    if t.t == "name" and t.v == "data" and peek().t == "kw" and peek().v == "class" then
      return dataclass(top)
    end
    if is"when" then
      return whenexpr(false)
    end
    if is"if" then
      advance()
      local s = {k = "if", l = l0, arms = {}}
      s.arms[1] = {c = cond(), b = body()}
      while is"else" do
        local el = line()
        advance()
        if is"if" then
          advance()
          s.arms[#s.arms + 1] = {c = cond(), b = body(), el = el}
        else
          s.els = {b = body(), el = el}
          break
        end
      end
      return s
    end
    if is"while" then
      advance()
      local c = cond()
      return {k = "while", c = c, body = body(), l = l0}
    end
    if is"for" then
      advance()
      expect"("
      nest = nest + 1
      local names = {}
      if accept"(" then
        repeat
          if T.t ~= "name" then
            unexpected("name")
          end
          names[#names + 1] = {n = T.v, at = T.a}
          advance()
        until not accept","
        expect")"
      else
        if T.t ~= "name" then
          unexpected("loop variable")
        end
        names[1] = {n = T.v, at = T.a}
        advance()
      end
      -- Java's for (String l : xs)
      if T.t == "name" and (peek().v == ":" or peek().v == "in") then
        fail(names[1].at, "D2", "dialectsh script's loop is for (" .. T.v .. " in xs): no type before the name")
      end
      local fty
      if accept":" then
        fty = skiptype()
      end
      expect"in"
      iterat = T.a
      local e = expr()
      nest = nest - 1
      expect")"
      local so, su = enter()
      for _, x in ipairs(names) do
        bind(x.n, x.at)
      end
      local b = body()
      leave(so, su)
      return {k = "for", names = names, e = e, body = b, l = l0, ty = fty}
    end
    if is"break" or is"continue" then
      local w = T.v
      advance()
      return {k = "jump", w = w, at = t.a, l = l0}
    end
    if is"return" then
      advance()
      if T.nl or is"}" or is";" or T.t == "eof" then
        return {k = "ret", at = t.a, l = l0}
      end
      return {k = "ret", at = t.a, l = l0, e = expr()}
    end
    if is"throw" then
      advance()
      return {k = "throw", e = expr(), l = l0}
    end
    if is"try" then
      return trystmt()
    end
    -- expression or assignment
    stmtat = t.a
    local e = expr()
    local lv = e.k == "name" or e.k == "idx" or (e.k == "get" and not e.safe)
    if is"=" or is"+=" or is"-=" or is"*=" or is"/=" or is"%=" then
      if not lv then
        fail(T.a, "D19", "only a name, x[i] or x.name can be assigned")
      end
      local opv = T.v ~= "=" and sub(T.v, 1, 1) or nil
      advance()
      return {k = "assign", lv = e, op = opv, rhs = expr(), l = l0}
    end
    if (is"++" or is"--") and not T.nl then
      if not lv then
        fail(T.a, "D19", "only a name, x[i] or x.name can be counted")
      end
      local opv = sub(T.v, 1, 1)
      advance()
      return {k = "assign", lv = e, op = opv, l = l0}
    end
    -- grouping decides nothing (spec/10 "Transparent grouping"): (if …), (when …) and (try …) on their own are the statement
    local g = e
    while g.k == "paren" do
      g = g.e
    end
    if g ~= e and g.k == "tryx" then
      return g.s
    end
    if g ~= e and g.k == "when" then
      g.valued = false
      return g
    end
    if g ~= e and g.k == "ifx" then
      local s, el = {k = "if", l = l0, arms = {}}, nil
      while true do
        s.arms[#s.arms + 1] = {c = g.c, b = g.a, el = el}
        el = g.el
        if g.b.k ~= "ifx" then
          s.els = {b = g.b, el = el}
          -- its last branch, unbraced, ended at the ')': a command block there is a statement after all
          local t = g.b.stmts[#g.b.stmts]
          if t and t.k == "expr" and t.e.k == "block" and t.e.b.cand then
            t.e.b.stmt, t.e.b.ctx = true, "statement"
          end
          return s
        end
        g = g.b
      end
    end
    return {k = "expr", e = e, l = l0}
  end

  -- the file ------------------------------------------------------------------
  do
    local cr = find(src, "\r[^\n]") or find(src, "\r$")
    if cr then
      fail(cr, "D2", "a carriage return without a line feed")
    end
  end
  do
    local b = sub(src, 1, 3) == "\239\187\191" and 3 or 0
    if sub(src, b + 1, b + 2) == "#!" then
      pos = match(src, "^[^\n]*()")
    end
  end
  advance()
  local tree, value
  if opts.value then  -- the prompt's `= e`: one expression, shown
    if T.t == "eof" then
      fail(T.a, "D20", "'=' needs an expression")
    end
    value = expr()
    if T.t ~= "eof" then
      fail(T.a, "D20", "'=' shows one expression")
    end
  else
    tree = stmts(true)
    if T.t ~= "eof" then
      fail(T.a, "D2", "unexpected '" .. tostring(T.v) .. "'", nil, true)
    end
  end
  if bad then
    error(bad, 0)
  end
  -- the prompt: a line that is only xs.size, xs[0] or xs.sum() has no effect but its value; the runtime says once how to see it
  local probe
  if opts.probe and not opts.tree and tree and #tree == 1 and tree[1].k == "expr" and (tree[1].e.k == "get" or tree[1].e.k == "idx" or tree[1].e.k == "mcall") then
    value, tree, probe = tree[1].e, nil, tree[1].e.k == "mcall" and "" or (src:gsub("^%s+", ""):gsub("%s+$", ""))
  end  -- a call may have changed something: not offered again
  local function resetprologue()
    prologue = {}
    return prologue
  end
  return tree, value, probe, C, prologue, resetprologue
end

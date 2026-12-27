-- SPDX-License-Identifier: MIT
-- Shared Bash and zsh arithmetic parser.
local sub, find, match, gsub, byte = string.sub, string.find, string.match, string.gsub, string.byte
local subscriptend = R.need("bash_lvname").close
return function(aerr, zchar, X, amarks)
-- where expr's top-level commas are (not inside parentheses, brackets, ? : or marked text)
function X.acommas(expr, marks)
  local o, d, q = {}, 0, 0
  expr = amarks.mask(expr, marks)
  for i = 1, #expr do local c = sub(expr, i, i)
    if c == "(" or c == "[" then d = d + 1 elseif c == ")" or c == "]" then d = d - 1
    elseif c == "?" and d == 0 then q = q + 1 elseif c == ":" and d == 0 and q > 0 then q = q - 1
    elseif c == "," and d == 0 and q == 0 then o[#o + 1] = i end
  end
  return o
end
-- tokens: numbers, names, operators
local OPS = {"<<=", ">>=", "**", "++", "--", "<<", ">>", "<=", ">=", "==", "!=", "&&", "||", "+=", "-=", "*=", "/=", "%=", "&=", "^=", "|=",
  "+", "-", "*", "/", "%", "<", ">", "&", "|", "^", "!", "~", "?", ":", "=", "(", ")", ",", "[", "]"}
-- (zf, zsh: a constant with a point or an exponent is floating point, 1.5 .5 1. 1e3)
-- (keyend, let: where the subscript of the name before the [ at i ends, or nil for the usual rules)
-- (done: a subscript whose expansions are done; its brackets alone say where a key ends)
-- (marks: the places of quoted text and of expansions' text in the subscripts, rt/bash_marks.lua. s has NULs there, no
-- character of any token, so that such text can be nothing but a part of a subscript; text is the expression itself)
local function alex(S, text, zf, keyend, done, marks)
  local s = amarks.mask(text, marks)
  local t, i, n = {}, 1, #s
  local mark = 1 -- the first one not passed
  while i <= n do
    local c = sub(s, i, i)
    local fm = zf and (match(s, "^%d[%d_]*%.[%d_]*[eE][-+]?%d[%d_]*", i)
      or match(s, "^%.%d[%d_]*[eE][-+]?%d[%d_]*", i)
      or match(s, "^%d[%d_]*[eE][-+]?%d[%d_]*", i)
      or match(s, "^%d[%d_]*%.[%d_]*", i) or match(s, "^%.%d[%d_]*", i))
    if fm and not match(s, "^[%w_#@]", i + #fm) then
      t[#t + 1] = {k = "num", s = gsub(fm, "_", ""), at = i, f = true}
      i = i + #fm
    -- (a carriage return, vertical tab or form feed is none)
    elseif c == " " or c == "\t" or c == "\n" then i = i + 1
    elseif c == "[" and t[#t] and t[#t].k == "name" and t[#t].at + #t[#t].s == i and (function()
        -- a name's subscript: the text to the matching ], whatever it holds (an associative key: app.log)
        local d, j = 0, i + 1
        -- (quotes and expansions are stepped over)
        local e = keyend and keyend(s, t[#t].s, i)
        if e then j = e
        elseif not done and not (zf and marks) then j = subscriptend(s, i, zf) or n + 1 end
        while j <= n do
          local cj = sub(s, j, j)
          if cj == "[" then d = d + 1 elseif cj == "]" then if d == 0 then break end d = d - 1 end
          j = j + 1
        end
        -- (one that does not end: the parser tells of it there, what follows is not looked at)
        if j > n then
          t[#t + 1] = {k = "op", s = "[", at = i}
          i = j
          return true
        end
        t[#t + 1] = {k = "op", s = "[", at = i}
        local ix, inner
        ix, inner, mark = amarks.cut(S, text, marks, i + 1, j - 1, mark)
        t[#t + 1] = {k = "ix", s = ix, at = i + 1, marks = inner}
        t[#t + 1] = {k = "op", s = "]", at = j}
        i = j + 1 return true end)() then
    elseif zf and c == "#" then
      local name = match(s, "^#([%a_][%w_]*)", i)
      if name then
        t[#t + 1] = {k = "char", s = name, at = i}
        i = i + 1 + #name
      elseif sub(s, i + 1, i + 1) == "#" and i + 2 <= n then
        local control = match(s, "^##\\C%-(.)", i)
        local literal = match(s, "^" .. utf8.charpattern, i + 2) or sub(s, i + 2, i + 2)
        local code = control and (byte(control) == 63 and 127 or byte(control) & 31) or zchar(literal)
        t[#t + 1] = {k = "num", s = tostring(code), at = i}
        i = i + (control and 6 or 2 + #literal)
      else
        return nil, sub(text, i), true
      end
    elseif match(c, "%d") then
      local m = match(s, "^[%w@_#]+", i)
      local digits = zf and gsub(m, "_", "") or m
      if zf then digits = gsub(digits, "^0[bB]([01]+)$", "2#%1") end
      t[#t + 1] = {k = "num", s = digits, at = i}
      i = i + #m
    elseif match(c, "[%a_]") then
      local m = match(s, "^[%w_]+", i)
      local word = zf and m:lower()
      -- Keep the argument text until evaluation. A -Ms function takes it
      -- literally, and the same cached expression can outlive a redefinition.
      local call = zf and match(s, "^%b()", i + #m)
      if call then
        local raw, inner = amarks.cut(S, text, marks, i + #m + 1, i + #m + #call - 2)
        t[#t + 1] = {k = "zcall", s = m, raw = raw, marks = inner, at = i}
        i = i + #call
      elseif word == "nan" or word == "inf" then
        t[#t + 1] = {k = "num", s = m, at = i, value = word == "inf" and math.huge or 0/0}
      else
        t[#t + 1] = {k = "name", s = m, at = i}
      end
      i = i + #m
    else
      local op
      for _, o in ipairs(OPS) do if sub(s, i, i + #o - 1) == o then op = o break end end
      if op == "++" or op == "--" then
        local prev = t[#t]
        -- a[i]++
        if not ((prev and (prev.k == "name" or prev.s == "]")) or match(s, "^%s*[%a_]", i + 2)) then op = sub(op, 1, 1) end
      end
      if not op then
        -- where an operand belongs the character cannot start one; after an operand it is no operator
        local prev = t[#t]
        local after = prev and (prev.k ~= "op" or prev.s == "]" or ((prev.s == "++" or prev.s == "--") and t[#t - 1] and t[#t - 1].k == "name"))
        return nil, sub(text, i), not after
      end
      t[#t + 1] = {k = "op", s = op, at = i} i = i + #op
    end
  end
  return t
end
local function number(S, expr, s, at)
  -- (a constant's error names the expression up to that constant)
  local function fail(why)
    local before = expr and (at and sub(expr, 1, at + #s - 1) or gsub(expr, "%s+$", "")) or s
    aerr(S, before, why, s)
  end
  local v
  local b, d = match(s, "^(%d+)#(.+)$")
  -- (a base is decimal: one with a leading 0 is read as octal, an 8 or 9 in it too great)
  local ob = match(s, "^(0%d*)#")
  if ob and not S.zsh then fail(match(ob, "[89]") and "value too great for base" or "invalid number") end
  if match(s, "^0[xX]%x*#") then fail("invalid number") end
  if b then
    -- (the base as a 64-bit integer, wrapping as bash's does)
    local bb = 0 for c in b:gmatch(".") do bb = bb * 10 + (byte(c) - 48) end b = bb
    if b < 2 or b > (S.zsh and 36 or 64) then fail("invalid arithmetic base") end
    local err
    v, err = R.basedint(b, d)
    if not v then fail(err) end
    return v
  end
  if match(s, "^0[xX]%x*$") then
    v = 0 for c in sub(s, 3):gmatch(".") do v = v * 16 + tonumber(c, 16) end return v end
  -- (zsh: a leading 0 is decimal, OCTAL_ZEROES being off)
  if S.zsh and match(s, "^%d+$") and not (sub(s, 1, 1) == "0" and X.Z.opt(S, "octalzeroes")) then
    v = 0
    for c in s:gmatch(".") do v = v * 10 + (byte(c) - 48) end
    return v
  end
  if match(s, "^0[0-7]*$") then v = 0 for c in s:gmatch(".") do v = v * 8 + (byte(c) - 48) end return v end
  if match(s, "^%d+#$") then local bb = 0 for c in sub(s, 1, -2):gmatch(".") do bb = bb * 10 + (byte(c) - 48) end
    fail((bb < 2 or bb > 64) and "invalid arithmetic base" or "invalid integer constant") end
  -- 08: octal
  if match(s, "^0") then fail("value too great for base") end
  if match(s, "^%d+$") then v = 0 for c in s:gmatch(".") do v = v * 10 + (byte(c) - 48) end return v end
  fail(match(s, "^%d") and "value too great for base" or "invalid number")
end
-- parse to a tree: precedence climbing (brush arithmetic.rs order)
local BIN = {
  ["||"] = 1, ["&&"] = 2, ["|"] = 3, ["^"] = 4, ["&"] = 5, ["=="] = 6, ["!="] = 6,
  ["<"] = 7, [">"] = 7, ["<="] = 7, [">="] = 7, ["<<"] = 8, [">>"] = 8, ["+"] = 9, ["-"] = 9,
  ["*"] = 10, ["/"] = 10, ["%"] = 10, ["**"] = 11}
local ASG = {["="] = true, ["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/", ["%="] = "%", ["<<="] = "<<", [">>="] = ">>",
  ["&="] = "&", ["^="] = "^", ["|="] = "|"}
-- Native zsh groups shifts and bitwise operators more tightly than powers.
local ZBIN = setmetatable({["<<"] = 15, [">>"] = 15, ["&"] = 14, ["^"] = 13, ["|"] = 12}, {__index = BIN})
-- In let the first ] ends an associative array's subscript, whatever the key is, until an indexed array's subscript has
-- been evaluated (v[1]+=m[a[0]]; y+m[a[0]] with y='v[1]'): from there on brackets pair up as elsewhere, bash. A plain
-- v[1]=... evaluates its subscript after its right side. (pairs: false under array_expand_once, where that never comes)
local function firstbracket(S, pairs)
  local free, waiting, from = false, false, 1
  local function assoc(name) return (S.vars[X.deref(S, name)] or {}).A end
  return function(s, name, i)
    local between = sub(s, from, i - 1)
    if waiting and find(between, ",", 1, true) then free = true end
    if pairs and not free then
      for word in string.gmatch(between, "[%a_][%w_]*") do
        local r = word ~= name and S.vars[X.deref(S, word)]
        local other = r and type(r.v) == "string" and match(r.v, "([%a_][%w_]*)%[")
        if other and not assoc(other) then free = true end
      end
    end
    local e, last
    if assoc(name) then
      e = not free and (find(s, "]", i + 1, true) or #s + 1)
    elseif pairs then
      last = subscriptend(s, i)
      if last and find(s, "^[ \t\n]*=[^=]", last + 1) then waiting = true else free = true end
    end
    from = (e or last or i) + 1
    return e
  end
end
local function aparse(S, expr, done, marks)
  local precedence = S.zsh and not X.Z.opt(S, "cprecedences") and ZBIN or BIN
  local let = S.inlet == "let"
  local keyend = not done and let and firstbracket(S, not S.shopt.array_expand_once)
  local t, bad, opnd = alex(S, expr, S.zsh, keyend, done, marks)
  if not t then aerr(S, expr, "arithmetic syntax error: " .. (opnd and "operand expected" or "invalid arithmetic operator"), bad) end
  local p = 1
  local function peek() return t[p] end
  local function rest() local x = t[p] or t[p - 1] return x and sub(expr, x.at) or "" end
  -- A node that can fail keeps where in the text the token of its message begins, not the rest of the text: that would
  -- be memory in the square of the length. The next token's place, or the last one's when there is none.
  -- (a name with its subscript is one token, bash)
  local function place()
    if t[p] then return t[p].at end
    local k = p - 1
    if t[k] and t[k].s == "]" and t[k - 1] and t[k - 1].k == "ix" and t[k - 3] and t[k - 3].k == "name" then k = k - 3 end
    return t[k] and t[k].at or #expr + 1
  end
  local function want(o) local x = t[p] if not x or x.s ~= o then
      if o == ":" then aerr(S, expr, "`:' expected for conditional expression", rest()) end
      if o == ")" and (not x or x.s ~= "]") then aerr(S, expr, "missing `)'", rest()) end
      if not x then aerr(S, expr, "arithmetic syntax error in expression", rest()) end
      aerr(S, expr, "arithmetic syntax error in expression", rest()) end p = p + 1 end
  local comma, assign, cond, unary
  local function lvalue()
    local x = t[p]
    if x and x.k == "name" then
      p = p + 1
      if t[p] and t[p].s == "[" then
        -- the index text as written (the lexer took it whole; blanks count, a[ ] is no empty subscript)
        if not (t[p + 1] and t[p + 1].k == "ix") then
          -- (a [ apart from the name is no subscript)
          if t[p].at > x.at + #x.s then aerr(S, expr, "arithmetic syntax error: invalid arithmetic operator", sub(expr, t[p].at)) end
          aerr(S, expr, "bad array subscript", sub(expr, x.at)) end
        local ix = t[p + 1]
        p = p + 3
        return {k = "var", n = x.s, ix = ix.s, marks = ix.marks, done = done}
      end
      return {k = "var", n = x.s}
    end
  end
  function unary()
    local x = t[p]
    if not x then aerr(S, expr, "arithmetic syntax error: operand expected", rest()) end
    if x.k == "op" then
      if S.zsh and x.s == "?" then
        p = p + 1
        return {k = "status"}
      end
      if x.s == "++" or x.s == "--" then
        p = p + 1
        local l = lvalue()
        if not l then aerr(S, expr, "arithmetic syntax error: operand expected", rest()) end
        -- (++x++: what the second one would change is no variable)
        if t[p] and (t[p].s == "++" or t[p].s == "--") then aerr(S, expr, t[p].s .. ": assignment requires lvalue", rest()) end
        return {k = "pre", op = x.s, l = l}
      end
      if x.s == "+" or x.s == "-" or x.s == "!" or x.s == "~" then p = p + 1 return {k = "un", op = x.s, e = unary()} end
      if x.s == "(" then p = p + 1 local e = comma() want(")") return e end
      aerr(S, expr, "arithmetic syntax error: operand expected", rest())
    end
    if x.k == "char" or x.k == "zcall" then
      p = p + 1
      return x
    end
    if x.k == "num" then
      p = p + 1
      return {k = "num", v = x.value or x.f and tonumber(x.s) + 0.0 or number(S, expr, x.s, x.at)}
    end
    local l = lvalue()
    local y = t[p]
    if y and (y.s == "++" or y.s == "--") then p = p + 1 return {k = "post", op = y.s, l = l} end
    return l
  end
  local function binary(minp)
    local l = unary()
    while true do
      local x = t[p]
      if not x or x.k ~= "op" then break end
      local pr = precedence[x.s]
      if not pr or pr < minp then break end
      p = p + 1
      local r
      local et = t[p] and t[p].at or #expr + 1
      if x.s == "**" then r = binary(pr) else r = binary(pr + 1) end
      if x.s ~= "/" and x.s ~= "%" then et = place() end
      if x.s == "&&" or x.s == "||" then l = {k = x.s, l = l, r = r} else l = {k = "bin", op = x.s, l = l, r = r, et = et} end
    end
    return l
  end
  function cond()
    local c = binary(1)
    local x = t[p]
    if x and x.s == "?" then
      p = p + 1
      -- (a branch left empty)
      if t[p] and t[p].s == ":" then aerr(S, expr, "expression expected", rest()) end
      local a = comma()
      want(":")
      if not t[p] then aerr(S, expr, "expression expected", rest()) end
      local b = cond()
      return {k = "?", c = c, a = a, b = b}
    end
    return c
  end
  function assign()
    local save = p
    local l = lvalue()
    if l then
      local x = t[p]
      -- (a compound assignment's error names what follows the value, or else its last token)
      if x and ASG[x.s] then p = p + 1 local r = assign() return {k = "asg", op = ASG[x.s], l = l, r = r, et = place()} end
    end
    p = save
    local c = cond()
    local x = t[p]
    if x and ASG[x.s] then aerr(S, expr, "attempted assignment to non-variable", rest()) end
    do return c end
    return cond()
  end
  function comma()
    local e = assign()
    while t[p] and t[p].s == "," do p = p + 1 e = {k = ",", l = e, r = assign()} end
    return e
  end
  if #t == 0 then return {k = "num", v = 0} end
  local e = comma()
  -- (h[a][b])
  -- (a ] too many, also as what comes after a name that is out of place: bash has read one token ahead)
  if not S.zsh and t[p] and t[p].k == "name" and t[p + 1] and t[p + 1].s == "]" then p = p + 1 end
  if t[p] and (t[p].s == "[" or t[p].s == "]" and not S.zsh) then aerr(S, expr, "arithmetic syntax error: invalid arithmetic operator", rest()) end
  if t[p] then aerr(S, expr, "arithmetic syntax error in expression", rest()) end
  return e
end
return aparse
end

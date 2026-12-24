-- SPDX-License-Identifier: MIT
-- rt/zsh_b.lua: the zsh dialect's builtins (Z.B: setopt, emulate, print, typeset, zparseopts, autoload ...), for
-- lib/rt/zsh.lua; the shared names go through J (rt/zsh_opts.lua). MIT
local J = R.need("zsh_opts")
local ALL, arith, B, BB, concat, escapes = J.ALL, J.arith, J.B, J.BB, J.concat, J.escapes
local find, format, gsub, match, opt, optname = J.find, J.format, J.gsub, J.match, J.opt, J.optname
local pmatch, pos1, quote, refuse, restore, say = J.pmatch, J.pos1, J.quote, J.refuse, J.restore, J.say
local setopt, snapshot, sort, splitix, stickyset, sub = J.setopt, J.snapshot, J.sort, J.splitix, J.stickyset, J.sub
local unpack, X, Z, ZDEF, zp = J.unpack, J.X, J.Z, J.ZDEF, J.zp
R.need("zsh_tie")
-- builtins ------------------------------------------------------------------------------------------------------
local function out(S, s, fd) vp.write(fd or 1, s) end
local function bad(S, cmd, m, st) vp.write(2, X.prefix(S) .. cmd .. ": " .. m .. "\n") return st or 1 end
-- print [-rnlNcaoOiDRez] [-u fd] [-f fmt] [-v name] [--] args
-- printf: an argument of a numeric conversion is an arithmetic expression (1+2, x*2, 3.9 for %d), 'c a character's code
B.printf = function(S, a)
  local i = 2
  while a[i] == "-v" do i = i + 2 end
  if a[i] == "--" then i = i + 1 end
  local fmt = a[i]
  -- (-v name: bash's printf, which stores the text; the shared one has no -v)
  local f = i > 2 and BB.printf or R.builtin.printf or BB.printf
  if not fmt then return f(S, a) end
  -- A literal \c ends both the format and its reuse. Skip escaped backslashes.
  local stop
  for pos, c in fmt:gmatch("()\\(.)") do
    if c == "c" then
      stop = true
      fmt = sub(fmt, 1, pos - 1)
      a = table.move(a, 1, #a, 1, {})
      a[i] = fmt
      break
    end
  end
  -- Strip positional selectors while recording the operand order for one format pass.
  -- Width and precision precede the value in the sequential format.
  local kinds, order, implicit, stride = {}, {}, 0, 0
  local function operand(kind, selector)
    local n = tonumber(selector)
    if not n then
      implicit = implicit + 1
      n = implicit
    end
    kinds[#kinds + 1] = kind
    order[#order + 1] = selector and n or -n
    stride = math.max(stride, n)
  end
  local numbered, quoted = false, false
  local j, parts = 1, {}
  local function selector()
    local digits, after = match(fmt, "^(%d+)%$()", j)
    if digits then
      numbered = true
      j = after
    end
    return digits
  end
  local function field()
    if sub(fmt, j, j) == "*" then
      j = j + 1
      local index = selector()
      operand("n", index)
      if index then implicit = math.max(implicit, tonumber(index)) end
      return "*"
    end
    local digits, after = match(fmt, "^(%d*)()", j)
    j = after
    return digits
  end
  while true do
    local p = find(fmt, "%", j, true)
    if not p then break end
    parts[#parts + 1] = sub(fmt, j, p)
    j = p + 1
    if sub(fmt, j, j) == "%" then
      parts[#parts + 1] = "%"
      j = j + 1
    else
      local value = selector()
      local flags, after = match(fmt, "^([-+ #0'I]*)()", j)
      j = after
      local width, prec = field(), ""
      if width == "*" then f = BB.printf end
      if sub(fmt, j, j) == "." then
        j = j + 1
        prec = "." .. field()
        if prec == ".*" then f = BB.printf end
      end
      local length, conv, stop = match(fmt, "^([hlLjzt]*)(.?)()", j)
      if conv == "" or conv == "\0" then return bad(S, "printf", "invalid directive") end
      j = stop
      if conv == "n" or conv == "s" and (width ~= "" or prec ~= "") then f = BB.printf end
      if conv == "q" then quoted = true end
      parts[#parts + 1] = flags .. width .. prec .. length .. (conv == "q" and "s" or conv)
      local kind = find("diouxX", conv, 1, true) and "n" or find("eEfFgGaA", conv, 1, true) and "d" or "s"
      operand(conv == "q" and "q" or kind, value)
    end
  end
  if #kinds == 0 then return f(S, a) end
  local b, st = {}, 0
  parts[#parts + 1] = sub(fmt, j)
  if numbered then
    f = BB.printf
    local args = table.move(a, 1, i - 1, 1, {})
    args[i] = concat(parts)
    local base = i
    repeat
      for _, n in ipairs(order) do
        if n == 0 or n > #a - base then
          say(S, "printf: " .. n .. ": argument specifier out of range")
          if base == i then return 1 end
          st = 1
          break
        end
      end
      if st ~= 0 then break end
      for _, n in ipairs(order) do
        args[#args + 1] = a[base + math.abs(n)] or ""
      end
      base = base + stride
    until stop or base >= #a
    a = args
  end
  for k = 1, i do b[k] = a[k] end
  if quoted then b[i] = concat(parts) end
  local last = stop and math.min(#a, i + #kinds) or #a
  local function specialfloat(x)
    local word = x:lower():match("^[+-]?(%a+)$")
    if word == "nan" then return "nan" end
    if word == "inf" or word == "infinity" or x:match("^%-0+%.0+$") then return x end
  end
  for k = i + 1, last do
    local x, kd = a[k], kinds[(k - i - 1) % #kinds + 1]
    local special = kd == "d" and specialfloat(x)
    if kd == "q" then
      x = quote(x, 1, S)
    elseif special then
      f, x = BB.printf, special
    elseif kd ~= "s" and not match(x, "^['\"]") then
      local q = S.aquiet S.aquiet = true
      local ok, v = pcall(X.arith, S, x ~= "" and x or "0")
      S.aquiet = q
      if not ok then
        R.nomem(v)
        say(S, "bad math expression: " .. x)
        st = 1
        v = 0
      end
      x = kd == "n" and tostring(X.aint(v)) or format("%.17g", v + 0.0)
    end
    b[#b + 1] = x
  end
  local r = f(S, b)
  return r ~= 0 and r or st
end
local function expandtabs(S, args, sep, width, all)
  local col = 0
  for k, text in ipairs(args) do
    if k > 1 then col = sep == " " and col + 1 or 0 end
    local leading = true
    local start = 1
    local out = {}
    while true do
      local i = find(text, "[\t\n]", start)
      local chunk = sub(text, start, i and i - 1 or -1)
      out[#out + 1] = chunk
      col = col + X.dwidth(S, chunk)
      if not i then break end
      if find(chunk, "[^ ]") then leading = false end
      if sub(text, i, i) == "\n" then
        col, leading = 0, true
        out[#out + 1] = "\n"
      else
        local spaces = width - col % width
        col = col + spaces
        out[#out + 1] = (all or leading) and string.rep(" ", spaces) or "\t"
      end
      start = i + 1
    end
    args[k] = concat(out)
  end
end

-- Fixed columns share a width. Values in the last column need no padding.
local function columns(S, args, o)
  local n, width = #args, 0
  local cols = o.cols
  local rows = cols and math.ceil(n / cols)
  local sizes = {}
  for i, x in ipairs(args) do
    sizes[i] = X.dwidth(S, (gsub(x, "%c", "")))
    local last = cols and (o.a and i % cols == 0 or not o.a and (i - 1) // rows == cols - 1)
    if not last then width = math.max(width, sizes[i]) end
  end
  if not cols then
    local screen = math.tointeger(tonumber(R.get(S, "COLUMNS") or "")) or 0
    cols = math.max(1, math.floor((screen + 1) / (width + 2)))
    rows = math.ceil(n / cols)
  end
  local lines = {}
  for row = 1, rows do
    local line = {}
    local i = o.a and (row - 1) * cols + 1 or row
    for col = 1, cols do
      if i > n then break end
      line[#line + 1] = args[i]
      local nextarg = i + (o.a and 1 or rows)
      if col < cols and (o.a or nextarg <= n) then
        line[#line + 1] = string.rep(" ", width + 2 - sizes[i])
      end
      i = nextarg
    end
    lines[row] = concat(line) .. (o.N and "\0" or "\n")
  end
  return concat(lines)
end

B.print = function(S, a)
  local i = 2
  local o = {}
  while a[i] do
    local x = a[i]
    if x == "--" then i = i + 1 break end
    if x == "-" then i = i + 1 break end
    if not match(x, "^%-%a") then break end
    local k, stop = 2, false
    while k <= #x do local c = sub(x, k, k)
      if c == "u" then local fd = sub(x, k + 1) if fd == "" then i = i + 1 fd = a[i] end o.fd = tonumber(fd) k = #x
      elseif c == "f" then
        local f = sub(x, k + 1)
        if f == "" then i = i + 1 f = a[i] end
        if not f then return bad(S, "print", "argument expected: -f") end
        o.fmt = f
        k = #x
      elseif c == "v" then
        local f = sub(x, k + 1)
        if f == "" then i = i + 1 f = a[i] end
        -- (a name that is no identifier, as "-v|x" when an option-like value runs into it: fatal, as in zsh)
        if f and not match(f, "^[%a_][%w_]*$") and not match(f, "^[%a_][%w_]*%[.*%]$") then
          J.say(S, "not an identifier: " .. f)
          X.exitnow(S, 1, {err = true})
        end
        o.var = f
        k = #x
      elseif c == "C" then
        local f = sub(x, k + 1)
        if f == "" then i = i + 1 f = a[i] end
        o.cols = math.tointeger(tonumber(f or ""))
        if not o.cols or o.cols < 1 then return bad(S, "print", "invalid number of columns: " .. (f or "")) end
        k = #x
      elseif c == "p" then
        if not S.zcoproc then return bad(S, "print", "-p: no coprocess") end
        o.fd = S.zcoproc.w
      elseif c == "P" then o.prompt = true
      elseif c == "s" or c == "S" or c == "z" then refuse(S, "print -" .. c .. " (history and line editor)")
      elseif c == "c" then o.c = true
      elseif c == "x" or c == "X" then
        local width = sub(x, k + 1)
        if width == "" then
          i = i + 1
          width = a[i] or ""
        end
        o.tabs = tonumber(match(width, "^%d+$") or "")
        if not o.tabs or o.tabs < 1 or o.tabs > 65536 then return bad(S, "print", "invalid tab width") end
        o.alltabs = c == "X"
        k = #x
      elseif find("rnlNaoOiDRem", c, 1, true) then o[c] = true
      else stop = true break end
      k = k + 1 end
    if stop then break end
    i = i + 1
  end
  local args = table.move(a, i, #a, 1, {})
  -- (-m: the first argument a pattern; only the arguments after it that match it are printed)
  if o.m then
    if not args[1] then return bad(S, "print", "no pattern specified") end
    local pat, kept = zp(S, args[1]), {}
    for k = 2, #args do if pmatch(S, pat, args[k]) then kept[#kept + 1] = args[k] end end
    if #kept == 0 and o.fmt then return 0 end
    args = kept
  end
  if o.prompt then
    local expand = R.need("zsh_prompt").expand
    for k, x in ipairs(args) do args[k] = expand(S, x, true) end
  end
  if o.R then o.r = not o.e end
  if o.o or o.O then
    local lt = function(x, y)
      if o.i then return x:lower() < y:lower() end
      return x < y
    end
    sort(args, lt)
    if o.O then
      local r2 = {}
      for k = #args, 1, -1 do r2[#r2 + 1] = args[k] end
      args = r2
    end
  end
  if o.fmt then
    local pa = {"printf", "--", o.fmt} for _, x in ipairs(args) do pa[#pa + 1] = x end
    if o.var then table.insert(pa, 2, "-v") table.insert(pa, 3, o.var) end
    if o.fd and not o.var then
      return R.with(S, {{1, ">&", tostring(o.fd)}}, function(S1) S1.st = B.printf(S1, pa) end)
    end
    return B.printf(S, pa)
  end
  local stopped = false
  if not o.r then
    for k, x in ipairs(args) do
      if not stopped then
        local s, c = escapes(x, true)
        args[k] = s
        if c then
          stopped = true
          for j = k + 1, #args do args[j] = nil end
        end
      end
    end
  end
  if o.D then
    local abbreviate = R.need("zsh_prompt").abbreviate
    for k, x in ipairs(args) do args[k] = abbreviate(S, x) end
  end
  local text
  if o.cols or o.c then
    text = columns(S, args, o)
  else
    local sep = o.l and "\n" or o.N and "\0" or " "
    if o.tabs then expandtabs(S, args, sep, o.tabs, o.alltabs) end
    text = concat(args, sep)
    if not stopped and (o.n and o.N or not o.n and not o.var) then text = text .. (o.N and "\0" or "\n") end
  end
  if o.var then X.assign(S, o.var, nil, false, text) return 0 end
  local ok, e, no = vp.write(o.fd or 1, text)
  if not ok and no == 9 and not o.fd then return 0 end
  if not ok then return X.wfail(S, "print", e, no) end
  return 0
end
local function optlist(S, on)
  local ks = {} for k in pairs(ALL) do ks[#ks + 1] = k end sort(ks)
  local columns = opt(S, "kshoptionprint")
  for _, k in ipairs(ks) do
    local name = (ZDEF[k] and "no" or "") .. k
    local changed = opt(S, k) ~= (ZDEF[k] or false)
    if columns then out(S, format("%-22s%s\n", name, changed and "on" or "off"))
    elseif changed == on then out(S, name .. "\n") end
  end
  return 0
end
local function applyoption(S, n, on)
  if n == "localoptions" and S.zfopt and #S.zfopt > 0 then S.zfopt[#S.zfopt].loc = on end
  setopt(S, n, on)
end
local function setopts(S, a, on)
  if #a == 1 then return optlist(S, on) end
  local patterns = a[2] == "-m"
  local start = (patterns or a[2] == "--") and 3 or 2
  local st = 0
  for i = start, #a do
    local x = a[i]
    if patterns then
      local pat = zp(S, (gsub(x:lower(), "_", "")))
      for name in pairs(ALL) do
        if pmatch(S, pat, name) then applyoption(S, name, on) end
      end
    elseif match(x, "^[-+]%a") and not optname(x) then
      for c in sub(x, 2):gmatch(".") do
        local m = ({e = "errexit", x = "xtrace", u = "unset", v = "verbose", n = "exec", f = "glob"})[c]
        if not m then return bad(S, a[1], "bad option: -" .. c) end
        local val = (sub(x, 1, 1) == "-") == on
        if c == "u" or c == "n" or c == "f" then val = not val end
        setopt(S, m, val)
      end
    else
      local n, v = optname(x)
      if n then applyoption(S, n, v == on)
      else st = bad(S, a[1], "no such option: " .. x) end
    end
  end
  return st
end
B.setopt = function(S, a) return setopts(S, a, true) end
B.unsetopt = function(S, a) return setopts(S, a, false) end
B.emulate = function(S, a)
  local i, loc, how, reset = 2, false, nil, false
  while a[i] do local x = a[i]
    if x == "-L" then loc = true elseif x == "-R" then reset = true
    elseif x == "-c" then return bad(S, "emulate", "-c needs a shell to emulate")
    elseif x == "-LR" or x == "-RL" then loc, reset = true, true
    elseif match(x, "^%-") then return bad(S, "emulate", "bad option: " .. x)
    else how = x i = i + 1 break end
    i = i + 1 end
  if not how then out(S, (S.zmode or "zsh") .. "\n") return 0 end
  if how ~= "zsh" and how ~= "sh" and how ~= "ksh" and how ~= "bash" then refuse(S, "emulate " .. how) end
  -- emulate mode [-o opt | +o opt]... -c command: the command runs under that emulation, the options come back after
  local st, cmd = {how = how, reset = reset, sets = {}}, nil
  while a[i] do
    local x = a[i]
    if x == "-c" and a[i + 1] then cmd = a[i + 1] i = i + 2
    elseif (x == "-o" or x == "+o") and a[i + 1] then
      local n, pos = optname(a[i + 1])
      if not n then return bad(S, "emulate", "no such option: " .. a[i + 1]) end
      st.sets[#st.sets + 1] = {n, pos == (x == "-o")}
      i = i + 2
    else refuse(S, "emulate " .. how .. " " .. x) end
  end
  if cmd then
    local snap = snapshot(S)
    if loc then return bad(S, "emulate", "option -L incompatible with -c") end
    local ost = S.zsticky
    local ok, r = pcall(function() stickyset(S, st) S.zsticky = st return BB.eval(S, {"eval", cmd}) end)
    S.zsticky = ost
    restore(S, snap)
    if not ok then error(r, 0) end
    return r
  end
  if loc and S.zfopt and #S.zfopt > 0 then S.zfopt[#S.zfopt].loc = true end
  stickyset(S, st)
  if loc then
    setopt(S, "localoptions", true)
    setopt(S, "localtraps", true)
    setopt(S, "localpatterns", true)
  end
  return 0
end
-- The reserved word is recognized at parse time, independently of the builtin.
B.disable = function(S, a)
  if a[2] == "-p" then return J.zrx.switch(S, a) end
  local off = a[1] == "disable"
  if a[2] == "-r" and a[3] == "typeset" and #a == 3 then S.ztypesetbuiltin = off
  elseif a[2] == "typeset" and #a == 2 then S.ztypesetoff = off
  else refuse(S, a[1]) end
  return 0
end
B.enable = B.disable
-- builtin name: zsh's own builtins first
B.builtin = function(S, a)
  local f = a[2] and B[a[2]]
  if f and a[2] ~= "builtin" then return R.exec(S, table.move(a, 2, #a, 1, {}), nil, true, {"builtin", f}) end
  return BB.builtin(S, a)
end
-- source and .: an error in the file (not a refusal) ends the file, not the shell; status 126, as zsh. Given
-- arguments, the caller's positional parameters come back after it, whatever set did in the file
local function zsource(name)
  return function(S, a)
    local sp = (a[2] == "--" and a[4] or a[2] ~= "--" and a[3]) and S.pos
    local ok, r = pcall(BB[name] or BB.source, S, a)
    if sp then S.pos = sp end
    if ok then return r end
    if type(r) == "table" and r.zerr then return 126 end
    error(r, 0)
  end
end
B.source = zsource("source")
B["."] = zsource(".")
B.autoload = function(S, a)
  if not a[2] or a[2] == "+" and not a[3] then return Z.listfunctions(S, a, 2, nil, true) end
  S.zauto = S.zauto or {}
  local i = 2
  local now, resolve, strict, fallback, noalias, style
  while a[i] and match(a[i], "^[-+]") do local x = a[i]
    if x == "--" then i = i + 1 break end
    if find(x, "X") then now = sub(x, 1, 1) .. "X" end
    if find(x, "R") then strict = true end
    if find(x, "U") then noalias = true end
    if find(x, "k") then style = "ksh" end
    if find(x, "z") then style = "zsh" end
    if find(x, "[rR]") then resolve = true end
    if find(x, "d") then fallback = true end
    i = i + 1 end
  if now == "-X" then
    local s = S.fstack and S.fstack[#S.fstack]
    local name = s and s.name
    if not name then return bad(S, "autoload", "-X: not in a function") end
    local path = a[i] and a[i] .. "/" .. name or true
    local file = Z.findautoload(S, name, path, fallback)
    if not file then return bad(S, name, "function definition file not found") end
    S.zauto[name] = {path = file, noalias = noalias, style = style}
    S.funcs[name] = nil
    Z.autoload(S, name)
    if not S.funcs[name] then return bad(S, name, "function definition file not found") end
    return R.exec(S, {name, unpack(S.pos)})
  end
  for k = i, #a do
    local n = a[k]
    local file = true
    if find(n, "/", 1, true) then file = n n = match(n, "([^/]+)$") end
    -- (a path that ends in / names no function: nothing is marked, as in zsh)
    if n == nil then if now == "+X" then return bad(S, "autoload", a[k] .. ": function definition file not found") end goto nextname end
    -- A file on fpath takes precedence over a bundled library implementation.
    if not S.funcs[n] and not B[n] then
      if resolve or fallback then
        local found = Z.findautoload(S, n, file, fallback)
        if not found and strict then return bad(S, "autoload", n .. ": function definition file not found") end
        file = found or true
      end
      local mark = S.zauto[n] or {}
      if file ~= true or not mark.path then mark.path = file end
      if noalias then mark.noalias = true end
      if style then mark.style = style end
      S.zauto[n] = mark
      Z.fdef(S, n)
    end
    if now == "+X" then
      if S.funcs[n] then return 1 end
      Z.autoload(S, n, true)
      if not S.funcs[n] then
        return bad(S, "autoload", n .. ": function definition file not found")
      end
    end
    ::nextname::
  end
  return 0
end
-- typeset and friends: zsh's flags made bash's; -U, -T, -F, -E, -L, -R, -Z refused or kept
local zprint = Z.printparam
local function typeset(S, a, cmd)
  local mode = a[2]
  if cmd == "typeset" and (#a == 1 or #a == 2 and mode == "+") then
    local names = {}
    for n, r in pairs(S.vars) do
      if r.v ~= nil or r.a or r.A or r.zdeclared then names[#names + 1] = n end
    end
    sort(names)
    for _, n in ipairs(names) do zprint(S, n, mode == "+" and "+m" or "list") end
    return 0
  end
  if mode and a[3] and match(mode, "^[-+]f[tT]+$") then return Z.tracefunctions(S, a) end
  if mode and match(mode, "^[-+]m?fm?$") then return Z.listfunctions(S, a, 2) end
  if mode == "-m" or mode == "+m" or mode == "-pm" then
    if not a[3] then refuse(S, cmd .. " " .. mode .. " with no pattern") end
    for i = 3, #a do
      if find(a[i], "=", 1, true) then refuse(S, cmd .. " -m assignment") end
      local pat, names = zp(S, a[i]), {}
      for name in pairs(S.vars) do
        if pmatch(S, pat, name) then names[#names + 1] = name end
      end
      sort(names)
      for _, name in ipairs(names) do zprint(S, name, mode) end
    end
    return 0
  end
  -- (typeset -p names: zsh's form; with no names, every parameter, which is not done)
  do local k, pf = 2, false
    while a[k] and (match(a[k], "^%-%a+$") or a[k] == "-p1") do
      if find(a[k], "p", 1, true) then pf = true end
      k = k + 1
    end
    if pf then
      if not a[k] then refuse(S, cmd .. " -p with no names") end
      local st = 0 for j = k, #a do if zprint(S, a[j], mode) ~= 0 then st = 1 end end return st
    end
  end
  local o = {cmd == "local" and "local" or "declare"}
  local uniq = {}
  local noval = {}
  local i = 2
  -- (isU: true for -U, false for +U, nil when neither is given)
  local isA, isa, isg, isU, isx = false, false, nil, nil, false
  -- (-F n, -E n: floating point, n digits (10 when 0 or none); fd: the letter, its digits, whether set)
  local hide, hideval, patterns
  local fd, justify, width, left, zero, base, tie
  while a[i] and match(a[i], "^[-+].") do
    local x = a[i]
    local on = sub(x, 1, 1) == "-"
    local keep = {}
    if x == "--" then
      i = i + 1
      break
    end
    local fx = match(x, "^[-+]%a*[FELRZi](%d+)$")
    if fx then x = sub(x, 1, -#fx - 1) end
    for c in sub(x, 2):gmatch(".") do
      if c == "U" then isU = on
      elseif c == "g" then
        if cmd ~= "local" and on then keep[#keep + 1] = c end
        isg = on
      elseif c == "h" then hide = on
      elseif c == "H" then hideval = on
      elseif c == "T" then
        if not on then return bad(S, cmd, "use unset to remove tied variables") end
        tie = true
      elseif c == "F" or c == "E" then
        if not fx and match(a[i + 1] or "", "^%d+$") and sub(x, -1) == c then fx = a[i + 1] i = i + 1 end
        fd = {c, tonumber(fx or "0"), on}
      elseif c == "L" or c == "R" or c == "Z" then
        if not fx and match(a[i + 1] or "", "^%d+$") and sub(x, -1) == c then
          i = i + 1
          fx = a[i]
        end
        justify = on
        if c == "L" then left = on
        elseif c == "Z" then zero = on
        else left, zero = false, false end
        if fx then width = tonumber(fx) end
        if width and width > 1048576 then refuse(S, cmd .. " (excessive justification width)") end
      elseif c == "m" then patterns = true
      elseif c == "f" then keep[#keep + 1] = c
      elseif c == "A" then isA = true keep[#keep + 1] = c
      elseif c == "a" then isa = true keep[#keep + 1] = c
      elseif c == "l" then keep[#keep + 1] = "l" elseif c == "u" then keep[#keep + 1] = "u"
      elseif c == "i" then
        keep[#keep + 1] = c
        if not on then base = false
        elseif sub(x, -1) == c then
          if not fx and match(a[i + 1] or "", "^%d+$") then
            i = i + 1
            fx = a[i]
          end
          if fx then
            base = tonumber(fx)
            if base < 2 or base > 36 then return bad(S, cmd, "invalid base: " .. fx) end
          end
        end
      elseif find("rxpnt", c, 1, true) then keep[#keep + 1] = c if c == "x" and on then isx = true end
      else return bad(S, cmd, "bad option: " .. sub(x, 1, 1) .. c) end
    end
    if #keep > 0 then o[#o + 1] = sub(x, 1, 1) .. concat(keep) end
    i = i + 1
  end
  if patterns then
    if isg ~= false or not S.depth or S.depth == 0 then refuse(S, cmd .. " -m") end
    local names = {}
    for k = i, #a do
      if find(a[k], "=", 1, true) then refuse(S, cmd .. " -m assignment") end
      local pat = zp(S, a[k])
      for n in pairs(S.vars) do
        if pmatch(S, pat, n) then names[#names + 1] = n end
      end
    end
    if #names == 0 then return 0 end
    a, i = names, 1
  end
  -- (GLOBAL_EXPORT: typeset -x in a function makes the variable global)
  if cmd ~= "local" and isx and isg == nil and opt(S, "globalexport") and S.depth and S.depth > 0 and cmd ~= "export" then
    o[#o + 1] = "-g"
    isg = true
  end
  if cmd ~= "local" and S.depth and S.depth > 0 and not isg and cmd ~= "export" then o[1] = "local" end
  if tie then return Z.tie(S, o, a, i, isU) end
  local tied, obase = {}, #o
  local display = (i == 2 or i == 3 and a[2] == "--") and not opt(S, "typesetsilent")
  local frame = S.frames[#S.frames]
  for k = i, #a do
    local x = a[k]
    -- (the first = ends the name of an operand that is no assignment as written: typeset "m[$k]=1", with k='a=b')
    local head = match(x, "^[%a_][%w_]*%[[^=]*")
    if head and #head < #x and not match(head, "%]$") and not (a.written and a.written[k]) then
      say(S, cmd .. ": not an identifier: " .. head)
      error({k = "abort", n = 1}, 0)
    end
    local n = X.declname(S, x)
    -- A hidden local can shadow a readonly parameter without changing its attributes.
    if hide and frame and o[1] == "local" and n and frame[n] == nil and S.vars[n] and S.vars[n].ro then
      frame[n] = S.vars[n]
      S.vars[n] = {decl = true}
    end
    local index, id = match(x, "^[%a_][%w_]*%[(.*)%]%+?=%zarr(%d+)$")
    local slice = id and S.darr and S.darr[tonumber(id)]
    -- (typeset -i, -F, -E or -r of an element: refused, its key not looked at)
    local shaped = head and #head < #x and not id and (fd and "i" or match(concat(o, " ", 2), "%-%a*([ir])"))
    if shaped then
      say(S, cmd .. ": " .. head .. ": " ..
        (shaped == "r" and "can't create readonly array elements" or "inconsistent array element or slice assignment"))
      error({k = "abort", n = 1}, 0)
    end
    if (slice and not slice.done or head and #head < #x) and frame and o[1] == "local" and frame[n] == nil then
      say(S, cmd .. ": " .. (slice and n .. "[" .. index .. "]" or gsub(head, "%+$", "")) .. ": can't create local array elements")
      error({k = "abort", n = 1}, 0)
    end
    if slice and not slice.done then
      slice.st = Z.slicearr(S, n, index, slice.append, slice.f)
      slice.done = true
    end
    -- A bare declaration displays an existing value in the same scope.
    if display and n and x == n and S.vars[n] and (not frame or frame[n] ~= nil) then
      if S.vars[n].zimplicit then S.vars[n].zimplicit = nil
      else zprint(S, n, "-m") end
    end
    -- (local path, local path=(...): path and PATH are made local as a pair, empty, then given the value)
    if n and o[1] == "local" and Z.TIED[n] and Z.istied(S, n) and not isA and (x == n or sub(x, #n + 1, #n + 1) == "=" or sub(x, #n + 1, #n + 2) == "+=") then
      local up = Z.TIED[n]
      local fr = S.frames and S.frames[#S.frames]
      local v = match(x, "^[%a_][%w_]*%+?=(.*)$")
      local id = v and match(v, "^%zarr(%d+)$")
      local arr = id and S.darr and S.darr[tonumber(id)]
      if not (arr and arr.done) then
        if fr and fr[up] == nil then BB.declare(S, {"local", up .. "="}) end
        if arr then Z.settied(S, n, arr.append, arr.f(S)) arr.done = true arr.st = 0
        elseif v then Z.settied(S, n, sub(x, #n + 1, #n + 1) == "+", {v}) end
      end
      uniq[#uniq + 1] = n tied.loc = true
      goto nexttied
    end
    -- (typeset -U path: the tie stays, PATH loses its repeats)
    if n and Z.TIED[n] and x == n and Z.istied(S, n) then tied[#tied + 1] = n else o[#o + 1] = x end
    if n then uniq[#uniq + 1] = n if not find(x, "=", 1, true) then noval[#noval + 1] = n end end
    ::nexttied::
  end
  if cmd == "export" then o[1] = "export" end
  for _, n in ipairs(tied) do
    if isU ~= nil then
      S.zuniq = S.zuniq or {}
      S.zuniq[n] = isU or nil
      if isU then Z.settied(S, n, false, Z.get(S, n) or {}) end
    end
  end
  if #tied > 0 and #o == 1 or tied.loc and #o == obase then return 0 end
  if fd and (isA or isa) then refuse(S, cmd .. " -" .. fd[1] .. " with an array") end
  local st = BB.declare(S, o)
  if st == 0 then
    for _, n in ipairs(uniq) do
      local r = S.vars[n]
      if r then
        if hide ~= nil then r.zhide = hide or nil end
        if hideval ~= nil then r.zhideval = hideval or nil end
        if r.decl and opt(S, "typesettounset") then r.zdeclared = true end
      end
    end
  end
  -- Bash declarations start unset. Zsh normally initializes bare names,
  -- including arrays, unless TYPESET_TO_UNSET was active at declaration.
  if not opt(S, "typesettounset") then
    for _, n in ipairs(noval) do
      local r = S.vars[n]
      if r and r.decl then
        if not r.a and not r.A and r.v == nil then r.v = "" end
        r.decl = nil
      end
    end
  end
  if fd and st == 0 then for _, n in ipairs(uniq) do
    local r = S.vars[n]
    if r and not r.a and not r.A then
      r.F, r.E = nil, nil
      if fd[3] then
        r.i = nil r[fd[1]] = fd[2] > 0 and fd[2] or 10
        if r.v ~= nil then r.v = X.attrval(S, r, r.v) end
      end
    end
  end end
  if base ~= nil and st == 0 then
    for _, n in ipairs(uniq) do
      local r = S.vars[n]
      if r then r.zbase = base or nil end
    end
  end
  if justify ~= nil and st == 0 then
    for _, n in ipairs(uniq) do
      local r = S.vars[n]
      if r then
        local w = width or r.zwidth or 0
        if justify and w == 0 then
          w = #X.chars(S, r.v or "")
          if w == 0 then refuse(S, cmd .. " (deferred justification width)") end
        end
        r.zwidth = justify and w or nil
        r.zleft, r.zzero = justify and left, justify and zero
      end
    end
  end
  if isU ~= nil and st == 0 then for _, n in ipairs(uniq) do
    local r = S.vars[n]
    if r then
      r.U = isU or nil
      X.zuniq(r)
      if r.zpeer then
        if r.a then Z.syncarray(S, n, r) else Z.syncscalar(S, n, r) end
      end
    end
  end end
  return st
end
-- In sh emulation the -p output is a command that the emulated shell can read.
local function declarations(S, cmd, flags)
  local posix = opt(S, "posixbuiltins")
  local names = {}
  local attribute = cmd == "export" and "x" or "ro"
  for n, r in pairs(S.vars) do
    local builtin = X.RODYN[n] or n == "PPID" or n == "UID" or n == "EUID"
    local visible = not posix or not r.a and not r.A or r.a and find(flags, "a") or r.A and find(flags, "A")
    if r[attribute] and not builtin and visible and (r.v ~= nil or r.a or r.A or r.decl) then names[#names + 1] = n end
  end
  sort(names)
  for _, n in ipairs(names) do zprint(S, n, posix and cmd or "-p") end
  return 0
end
local function listing(S, a)
  return not a[3] and (a[2] == "-p" or opt(S, "posixbuiltins") and match(a[2] or "", "^%-[aA]?p$"))
end
B.export = function(S, a)
  if listing(S, a) then return declarations(S, "export", a[2]) end
  return BB.export(S, a)
end
B.readonly = function(S, a)
  if listing(S, a) then return declarations(S, "readonly", a[2]) end
  if opt(S, "posixbuiltins") or not a[2] or a[2] == "-f" then return BB.readonly(S, a) end
  return typeset(S, table.move(a, 2, #a, 3, {"typeset", "-r"}), "typeset")
end
B.typeset = function(S, a)
  if S.ztypesetoff and a[1] == "typeset" and not a.reserved then
    return bad(S, "typeset", "command not found", 127)
  end
  return typeset(S, a, "typeset")
end
B.declare = B.typeset
B["local"] = function(S, a) return typeset(S, a, "local") end
B.integer = function(S, a) local b = {"typeset", "-i"} for k = 2, #a do b[#b + 1] = a[k] end return typeset(S, b, "typeset") end
B.float = function(S, a) local b = {"typeset", "-E"} for k = 2, #a do b[#b + 1] = a[k] end return typeset(S, b, "typeset") end
-- Translate zsh options without rewriting letters inside a delimiter or a name.
B.read = function(S, a)
  local b = {"read"}
  local i, array, echo, query = 2
  while a[i] and match(a[i], "^%-.") do
    local x = a[i]
    i = i + 1
    if x == "--" then break end
    for j = 2, #x do
      local c = sub(x, j, j)
      if c == "A" then array = true
      elseif c == "e" or c == "E" then echo = c
      elseif c == "p" then
        if not S.zcoproc then return bad(S, "read", "-p: no coprocess") end
        b[#b + 1] = "-u"
        b[#b + 1] = tostring(S.zcoproc.r)
      elseif c == "q" then query = true
      elseif find("zlc", c, 1, true) then refuse(S, "read -" .. c)
      elseif find("dukt", c, 1, true) then
        local v = sub(x, j + 1)
        if v == "" then
          if c == "k" and not tonumber(a[i]) then v = "1"
          elseif c == "t" and not tonumber(a[i]) then v = "0"
          else v = a[i] i = i + 1 end
        end
        if not v then return bad(S, "read", "argument expected: -" .. c) end
        b[#b + 1] = c == "k" and "-N" or "-" .. c
        b[#b + 1] = v
        break
      else b[#b + 1] = "-" .. c end
    end
  end
  if query then b[#b + 1] = "-N1" end
  local names = table.move(a, i, #a, 1, {})
  local n, pr = match(names[1] or "", "^([^?]*)%?(.*)$")
  if n then
    if vp.isatty(0) then vp.write(2, pr) end
    names[1] = n ~= "" and n or (array and "reply" or "REPLY")
  end
  if array then
    b[#b + 1] = "-a"
    b[#b + 1] = names[1] or "reply"
  else
    b[#b + 1] = "--"
    for _, name in ipairs(names) do b[#b + 1] = name end
  end
  if echo or query then
    b.observe = function(line, prot, st)
      if query then
        if st ~= 0 then return 2 end
        local yes = line == "y" or line == "Y"
        X.assign(S, names[1] or "REPLY", nil, false, yes and "y" or "n")
        return yes and 0 or 1
      end
      if st == 0 or line ~= "" then
        local fields = array and X.ifssplit(S, line, nil, prot) or
          #names > 0 and X.ifssplit(S, line, #names, prot) or {line}
        for _, field in ipairs(fields) do vp.write(1, field .. "\n") end
      end
      if echo == "e" then return st end
    end
  end
  return BB.read(S, b)
end
R.need("zsh_whence")
R.need("zsh_stat")
R.need("zsh_zparseopts")
B.zmodload = function(S, a)
  local ok = {["zsh/datetime"] = true, ["zsh/parameter"] = true, ["zsh/zutil"] = true, ["zsh/system"] = false,
    ["zsh/regex"] = true, ["zsh/langinfo"] = false, ["zsh/mathfunc"] = true, ["zsh/stat"] = true,
    ["zsh/files"] = true, ["zsh/terminfo"] = false, ["zsh/termcap"] = false, ["zsh/zle"] = false,
    ["zsh/complete"] = false, ["zsh/complist"] = false, ["zsh/computil"] = false, ["zsh/net/tcp"] = false,
    ["zsh/zpty"] = false}
  local i = 2
  local flags = {}
  while a[i] and match(a[i], "^%-") do for c in sub(a[i], 2):gmatch(".") do flags[c] = true end i = i + 1 end
  if flags.u then return 0 end
  if not a[i] then return 0 end
  local st = 0
  -- (-F module features...: one module)
  for k = i, flags.F and i or #a do
    local m = a[k]
    if ok[m] == true then if m == "zsh/datetime" then S.vars.EPOCHSECONDS = S.vars.EPOCHSECONDS end
      S.zmods = S.zmods or {} S.zmods[m] = true
    elseif flags.e then st = 1
    -- (a module this shell lacks fails to load, as a missing one does in zsh; scripts test for that)
    else
      vp.write(2, X.prefix(S) .. R.need("hints").text("zsh", "zmodload " .. m, nil, S) .. "\n")
      st = 1
    end
  end
  return st
end
-- zsystem supports name: a question, answered no (zsh/system is not here); the rest is refused
B.zsystem = function(S, a)
  if a[2] == "supports" then return 1 end
  refuse(S, "zsystem " .. (a[2] or ""))
end
-- zsh/files: zf_mv and friends run the utilities of the same name
for _, n in ipairs{"chgrp", "chmod", "chown", "ln", "mkdir", "mv", "rm", "rmdir", "sync"} do
  B["zf_" .. n] = function(S, a) local b = {"command", n} for k = 2, #a do b[#b + 1] = a[k] end return R.exec(S, b) end
end
B.zstyle = R.need("zsh_style")
B.zformat = R.need("zsh_format")
B.strftime = function(S, a)
  local i, var, newline = 2, nil, true
  while a[i] and a[i]:match("^%-.") do
    local flag = a[i]
    i = i + 1
    if flag == "--" then break
    elseif flag == "-s" then
      var = a[i]
      i = i + 1
    elseif flag == "-n" then newline = false
    else return bad(S, "strftime", "unsupported option: " .. flag) end
  end
  local fmt = a[i]
  if not fmt then return bad(S, "strftime", "not enough arguments") end
  if a[i + 3] then return bad(S, "strftime", "too many arguments") end
  local function decimal(text)
    if text and text:match("^[+-]?%d+$") then return math.tointeger(tonumber(text)) end
  end
  local seconds = decimal(a[i + 1])
  local nanos = decimal(a[i + 2] or "0")
  if a[i + 1] and not seconds or not nanos or nanos < 0 or nanos >= 1000000000 then
    return bad(S, "strftime", "invalid time")
  end
  local s = R.need("zsh_prompt").date(S, fmt, seconds, nanos)
  -- zsh grows the result buffer up to 64 times the format length including room for the terminator.
  if #fmt > 0 and #s >= 64 * #fmt then
    return bad(S, "strftime", "bad/unsupported format: '" .. fmt .. "'")
  end
  if var then X.assign(S, var, nil, false, s) else out(S, s .. (newline and "\n" or "")) end
  return 0
end
-- noglob is a precommand modifier in zsh; its words were globbed by the time a builtin runs
B.noglob = function(S, a) refuse(S, "noglob") end
-- is-at-least min [version]: zsh's Misc function, the version (ZSH_VERSION by default) is min or later
function Z.versioncheck(S, a)
  if not a[1] then return 1 end
  local function parts(v) local o = {} for x in v:gmatch("[^.%-]+") do o[#o + 1] = tonumber(match(x, "^%d+")) or 0 end return o end
  local want, have = parts(a[1]), parts(a[2] or R.get(S, "ZSH_VERSION") or "")
  for i = 1, math.max(#want, #have) do
    local w, h = want[i] or 0, have[i] or 0
    if h > w then return 0 elseif h < w then return 1 end
  end
  return 0
end
for _, n in ipairs{"zle", "bindkey", "compdef", "compinit", "compctl", "compadd", "compset", "vared",
    "zcompile", "zregexparse", "sched", "ttyctl", "zpty", "zsocket", "ztcp", "echotc", "echoti", "zcurses",
    "promptinit", "prompt", "fc", "history", "r", "disable", "enable", "zcalc", "zargs", "zmv", "zed",
    "getln", "pushln", "zselect", "add-zle-hook-widget"} do
  if not B[n] then B[n] = function(S, a) refuse(S, n) end end
end
-- Named directories live independently of the executable cache.
local function dirhash(S, a)
  local i, flags = 2, ""
  while a[i] and match(a[i], "^%-.") do
    local x = a[i]
    i = i + 1
    if x == "--" then break end
    flags = flags .. sub(x, 2)
  end
  local remove = a[1] == "unhash"
  if not find(flags, "d") then
    if remove then refuse(S, "unhash") end
    return BB.hash(S, a)
  end
  if find(flags, "[^drLvm]") then refuse(S, a[1] .. " -" .. flags) end
  if find(flags, "r") then S.zdirs = {} return 0 end
  S.zdirs = S.zdirs or {}
  local dirs = S.zdirs
  local function show(name)
    local prefix = find(flags, "L") and "hash -d " or ""
    out(S, prefix .. quote(name, "+", S) .. "=" .. quote(dirs[name], "+", S) .. "\n")
  end
  local patterns = find(flags, "m")
  if not a[i] and remove then return 1 end
  if not a[i] or patterns then
    local names = {}
    for name in pairs(dirs) do names[#names + 1] = name end
    sort(names)
    local pats = {}
    for j = i, #a do pats[#pats + 1] = zp(S, a[j]) end
    for _, name in ipairs(names) do
      local hit = not patterns
      for _, p in ipairs(pats) do
        if pmatch(S, p, name) then hit = true break end
      end
      if hit then
        if remove then dirs[name] = nil else show(name) end
      end
    end
    return 0
  end
  local status = 0
  for j = i, #a do
    local name, path = match(a[j], "^([^=]+)=(.*)$")
    if remove then
      if not dirs[a[j]] then status = 1 end
      dirs[a[j]] = nil
    else
      if name then dirs[name] = path else name = a[j] end
      if not dirs[name] then status = 1
      elseif find(flags, "v") then show(name) end
    end
  end
  return status
end
B.hash = dirhash
B.unhash = dirhash

-- alias: zsh's listing, name=value quoted only when needed (-L: as alias commands); a name not found is status 1, silently
B.alias = function(S, a)
  local i, L, global, suffix, patterns = 2, false
  while a[i] and match(a[i], "^[-+].") do
    local x = a[i]
    if x == "--" then i = i + 1 break end
    for c in sub(x, 2):gmatch(".") do
      if c == "L" then L = true
      elseif c == "m" then patterns = true
      elseif c == "r" then global = false
      elseif c == "g" then global = true
      elseif c == "s" then suffix = true
      else return bad(S, "alias", "bad option: " .. sub(x, 1, 1) .. c) end
    end
    i = i + 1
  end
  if suffix and global ~= nil then return bad(S, "alias", "illegal combination of options") end
  local al = (suffix and S.zsuffix or not suffix and S.aliases) or {}
  local function visible(n)
    return global == nil or global == (S.zglobal and S.zglobal[n] or false)
  end
  local function show(n)
    if L and find(n, "=", 1, true) then
      say(S, "invalid alias '" .. n .. "' encountered while printing aliases")
      return
    end
    local prefix = L and (suffix and "alias -s " or S.zglobal and S.zglobal[n] and "alias -g " or "alias ") or ""
    if L and match(n, "^[-+]") then prefix = prefix .. "-- " end
    local key = find(n, "=", 1, true) and quote(n, 2, S) or quote(n, "+", S)
    vp.write(1, prefix .. key .. "=" .. quote(al[n], "+", S) .. "\n")
  end
  -- (alias -m pattern...: the matches of each pattern in turn, each sorted)
  if not a[i] or patterns then
    local pats = patterns and {} or {false}
    for k = i, patterns and #a or 0 do pats[#pats + 1] = J.zp(S, a[k]) end
    for _, p in ipairs(pats) do
      local ns = {}
      for n in pairs(al) do if visible(n) and (not p or J.pmatch(S, p, n)) then ns[#ns + 1] = n end end
      table.sort(ns)
      for _, n in ipairs(ns) do show(n) end
    end
    return 0
  end
  local st = 0
  for k = i, #a do
    local x = a[k]
    local n, v = match(x, "^([^=]+)=(.*)$")
    if n and suffix then
      S.zsuffix = al
      al[n] = v
      S.aliasgen = (S.aliasgen or 0) + 1
    elseif n then
      X.aliasdef(S, n, v, global)
      al = S.aliases
    elseif al[x] and visible(x) then show(x)
    else st = 1 end
  end
  return st
end
B.unalias = function(S, a)
  local i, all, suffix, patterns = 2, false, false, false
  while a[i] and match(a[i], "^%-[asm]+$") do
    all = all or find(a[i], "a", 1, true)
    suffix = suffix or find(a[i], "s", 1, true)
    patterns = patterns or find(a[i], "m", 1, true)
    i = i + 1
  end
  -- unalias -m pattern...: every alias whose name matches
  if patterns and not all then
    if a[i] == "--" then i = i + 1 end
    local al, names = (suffix and S.zsuffix or not suffix and S.aliases) or {}, {}
    for k = i, #a do
      local p = J.zp(S, a[k])
      for n in pairs(al) do if J.pmatch(S, p, n) then names[#names + 1] = n end end
    end
    if #names == 0 then return 0 end
    table.sort(names)
    if suffix then
      for _, n in ipairs(names) do al[n] = nil end
      S.aliasgen = (S.aliasgen or 0) + 1
      return 0
    end
    local b = {"unalias", "--"}
    for _, n in ipairs(names) do b[#b + 1] = n end
    return BB.unalias(S, b)
  end
  if not suffix then return BB.unalias(S, a) end
  S.aliasgen = (S.aliasgen or 0) + 1
  if all then S.zsuffix = nil return 0 end
  if a[i] == "--" then i = i + 1 end
  if not a[i] then return bad(S, "unalias", "not enough arguments") end
  local st = 0
  for k = i, #a do
    if S.zsuffix and S.zsuffix[a[k]] then S.zsuffix[a[k]] = nil
    else st = bad(S, "unalias", "no such hash table element: " .. a[k]) end
  end
  return st
end

B.functions = function(S, a)
  if a[3] and match(a[2], "^[-+][tT]+$") then return Z.tracefunctions(S, a) end
  if a[2] == "-M" or a[2] == "-Ms" or a[2] == "+M" then return X.zmathdef(S, a) end
  -- functions -u name: autoload name (-U, -k, -z as autoload takes them)
  if a[3] and match(a[2], "^%-[uUkz]+$") and find(a[2], "u", 1, true) then
    local flags = gsub(a[2], "u", "")
    local b = {"autoload"}
    if flags ~= "-" then b[2] = flags end
    for k = 3, #a do b[#b + 1] = a[k] end
    return B.autoload(S, b)
  end
  if a[2] == "-W" or a[2] == "+W" then
    if not a[3] then refuse(S, "functions " .. a[2] .. " listing") end
    S.zfwarn = S.zfwarn or {}
    local st = 0
    for i = 3, #a do
      if S.funcs[a[i]] then S.zfwarn[a[i]] = a[2] == "-W" or nil
      else st = 1 end
    end
    return st
  end
  if a[2] == "-c" then
    if #a ~= 4 then return bad(S, "functions", "-c needs two function names") end
    local src, dst = a[3], a[4]
    if S.funcs[dst] or (S.zauto and S.zauto[dst]) then return bad(S, "functions", dst .. ": function already exists") end
    if not S.funcs[src] and S.zauto and S.zauto[src] then Z.autoload(S, src) end
    if not S.funcs[src] then return bad(S, "functions", src .. ": no such function") end
    if match(dst, "^TRAP%u[%u%d]*$") then Z.trapfn(S, dst, true) end
    Z.install(S, dst, Z.definition(S, src))
    return 0
  end
  local i, indent = 2
  if a[i] and match(a[i], "^%-x") then
    local width = sub(a[i], 3)
    if width == "" then i = i + 1 width = a[i] end
    indent = tonumber(width)
    if not indent or not math.tointeger(indent) then
      return bad(S, "functions", "number expected after -x")
    end
    i = i + 1
  end
  return Z.listfunctions(S, a, i, indent)
end
-- An unresolved autoload also occupies a function name.
local function unsetfunctions(S, args, first)
  local status = BB.unset(S, args)
  if status ~= 0 then return status end
  for i = first, #args do
    local name = args[i]
    if not S.funcs[name] then Z.install(S, name, {}) end
  end
  return status
end
-- unset -m pattern...: the parameters (with -f the functions) whose names match
B.unset = function(S, a)
  local m, f, rest = false, false, {}
  local i = 2
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for k = 2, #a[i] do local c = sub(a[i], k, k) if c == "m" then m = true elseif c == "f" then f = true end end
    rest[#rest + 1] = gsub(a[i], "m", "") i = i + 1 end
  -- (unset 'a[i]' on an ordinary array: zsh empties that element (or slice), the others keep their places; on a
  -- scalar the characters go)
  if not m then
    local b, st = {}, 0
    for k = 1, #a do local n, ix = match(a[k], "^([%a_][%w_]*)%[(.+)%]$")
      local r = n and k >= i and not f and S.vars[n]
      local plain = r and (r.a or r.v ~= nil and not r.A and not r.n and not r.i and not r.F and not r.E)
      if n and k >= i and not f and (plain or not r and Z.TIED[n] or Z.TIED[n] and Z.istied(S, n))
          and not match(ix, "^%(") then
        if ix == "@" or ix == "*" then b[#b + 1] = a[k]
        else
          local cur = Z.get(S, n) or {} local lo = splitix(S, ix)
          if pos1(S, lo, #cur) <= #cur then st = Z.setsub(S, n, ix, {""}, false, false) end
        end
      elseif k >= i and not f and Z.TIED[a[k]] and Z.istied(S, a[k]) then b[#b + 1] = Z.TIED[a[k]]
      else
        local rec = k >= i and not f and S.vars[a[k]]
        if rec and rec.zpeer then b[#b + 1] = rec.zpeer end
        b[#b + 1] = a[k]
      end
    end
    if f then
      for k = i, #a do
        if match(a[k], "^TRAP%u[%u%d]*$") then Z.trapfn(S, a[k], false) end
      end
    end
    if #b < #a and #b < i then return st end
    if f then return unsetfunctions(S, b, a[i] == "--" and i + 1 or i) end
    return BB.unset(S, b)
  end
  if a[i] == "--" then i = i + 1 end
  local b = {"unset"} if f then b[2] = "-f" end
  for k = i, #a do local pat = zp(S, a[k])
    local names = {}
    for n in pairs(f and S.funcs or S.vars) do if pmatch(S, pat, n) then names[#names + 1] = n end end
    if f then
      for n in pairs(S.zauto or {}) do
        if not S.funcs[n] and pmatch(S, pat, n) then names[#names + 1] = n end
      end
    end
    table.sort(names)
    for _, n in ipairs(names) do b[#b + 1] = n end
  end
  if #b == (f and 2 or 1) then return 0 end
  if f then return unsetfunctions(S, b, 3) end
  return BB.unset(S, b)
end
-- set -A name words: an array; set +A name words: its first elements replaced
local bbset
B.set = function(S, a)
  local i = 2
  while (a[i] == "-o" or a[i] == "+o") and a[i + 1] do
    local n, v = optname(a[i + 1])
    if not n then return bad(S, "set", "no such option: " .. a[i + 1]) end
    applyoption(S, n, v == (a[i] == "-o"))
    i = i + 2
  end
  if i > #a and i > 2 then return 0 end
  if i > 2 then a = table.move(a, i, #a, 2, {"set"}) end
  if (a[2] == "-A" or a[2] == "+A") and a[3] then
    local n, vals = a[3], table.move(a, 4, #a, 1, {})
    if a[2] == "+A" then local cur = Z.get(S, n) if type(cur) == "table" then for k = #vals + 1, #cur do vals[k] = cur[k] end end end
    X.setarr(S, n, false, function() return vals end)
    return 0
  end
  if a[2] == "-A" or a[2] == "+A" then refuse(S, "set " .. a[2] .. " without a name") end
  bbset = bbset or BB.set or R.builtin.set
  return bbset(S, a)
end
-- shift [-p] [n] [name...]: remove from the front or, with -p, the back (the positional parameters when none is named)
B.shift = function(S, a)
  local pop = a[2] == "-p"
  local i, n = pop and 3 or 2, 1
  local function array(name)
    local v = Z.get(S, name)
    if type(v) == "table" and not v.keys and not v.special then return v end
  end
  local function fail(message)
    Z.callerror(S, message, S.cname and "zsh" or S.srcfile or S.file or "zsh", "shift")
    return 1
  end
  -- A scalar name in the first position is an arithmetic count.
  if a[i] and not array(a[i]) then
    n = X.aint(arith(S, a[i]))
    i = i + 1
  end
  if n < 0 then return fail("argument to shift must be non-negative") end
  local overflow = "shift count must be <= $#"
  if not a[i] then
    if n > #S.pos then return fail(overflow) end
    if not pop then return BB.shift(S, {"shift", tostring(n)}) end
    S.pos = table.move(S.pos, 1, #S.pos - n, 1, {})
    return 0
  end
  local status = 0
  for k = i, #a do
    local v = array(a[k])
    if v and n > #v then
      status = fail(overflow)
    elseif v then
      local o = table.move(v, pop and 1 or n + 1, pop and #v - n or #v, 1, {})
      X.setarr(S, a[k], false, function() return o end)
    end
  end
  return status
end
local chpwd = R.need("zsh_hooks")
-- cd with AUTO_PUSHD: the directory left goes on the stack (PUSHD_IGNORE_DUPS: no directory twice in it)
B.cd = function(S, a)
  local old = S.cwd or vp.getcwd()
  local quiet = a[2] == "-q"
  if quiet then a = table.move(a, 3, #a, 2, {"cd"}) end
  local st = BB.cd(S, a)
  if st == 0 and old and opt(S, "autopushd") and (S.cwd or vp.getcwd()) ~= old then
    local d = S.dirstack or {}
    local new = S.cwd or vp.getcwd()
    if opt(S, "pushdignoredups") then for k = #d, 1, -1 do if d[k] == old or d[k] == new then table.remove(d, k) end end end
    d[#d + 1] = old S.dirstack = d
  end
  if st == 0 and not quiet then chpwd(S) end
  return st
end
-- PUSHD_MINUS: +N and -N change places in pushd and popd
-- (-q, quiet, is what a script's pushd and popd are anyway)
local function pmswap(S, a)
  local b = {a[1]}
  local k = 2
  while a[k] == "-q" do k = k + 1 end
  local pm = opt(S, "pushdminus")
  for j = k, #a do local x = a[j] b[#b + 1] = pm and match(x, "^[+-]%d+$") and ((sub(x, 1, 1) == "+" and "-" or "+") .. sub(x, 2)) or x end
  return b
end
-- (PUSHD_IGNORE_DUPS: no directory twice in the stack, the working directory counted)
local function nodups(S)
  if not opt(S, "pushdignoredups") then return end
  local d, seen = S.dirstack or {}, {[S.cwd or vp.getcwd() or ""] = true}
  for k = #d, 1, -1 do if seen[d[k]] then table.remove(d, k) else seen[d[k]] = true end end
end
B.pushd = function(S, a)
  local args = pmswap(S, a)
  if not args[2] and opt(S, "pushdtohome") then
    local home = R.get(S, "HOME")
    if not home then return bad(S, "pushd", "HOME not set") end
    args[2], args[3] = "--", home
  end
  local st = BB.pushd(S, args)
  if st == 0 then
    nodups(S)
    if a[2] ~= "-q" and a[2] ~= "-n" then chpwd(S) end
  end
  return st
end
B.popd = function(S, a)
  local old = S.cwd
  local st = BB.popd(S, pmswap(S, a))
  if st == 0 and a[2] ~= "-q" and old ~= S.cwd then chpwd(S) end
  return st
end
-- pwd -r is pwd -P
B.pwd = function(S, a) local b = {} for k, x in ipairs(a) do b[k] = k > 1 and x == "-r" and "-P" or x end return BB.pwd(S, b) end
B.unfunction = function(S, a)
  local b = {"unset", "-f"}
  for k = 2, #a do
    b[#b + 1] = a[k]
    if match(a[k], "^TRAP%u[%u%d]*$") then Z.trapfn(S, a[k], false) end
  end
  if a[2] == "-m" then return B.unset(S, b) end
  return unsetfunctions(S, b, a[2] == "--" and 4 or 3)
end
-- Within zsh the status is the arithmetic result. Only the operating system
-- reduces an exiting process's status to eight bits.
B["return"] = function(S, a)
  local value = a[a[2] == "--" and 3 or 2]
  local status = S.st or 0
  if S.trapst and S.trapst[2] == S.depth then status = S.trapst[1] end
  if value then status = X.aint(X.arith(S, value)) end
  if value and S.zmath then S.zresult = status end
  if S.depth == 0 and (S.sourcing or 0) == 0 and (S.fsubdepth or 0) == 0 then
    error({k = "exit", n = status}, 0)
  end
  local frame = S.fstack and S.fstack[#S.fstack]
  if status ~= 0 and frame and frame.fn and not S.trapping then
    R.status(S, status)
  end
  error({k = "ret", n = status}, 0)
end

return J

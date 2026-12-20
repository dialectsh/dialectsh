-- SPDX-License-Identifier: MIT
-- rt/zsh_b.lua: the zsh dialect's builtins (Z.B: setopt, emulate, print, typeset, zparseopts, autoload ...), for
-- lib/rt/zsh.lua; the shared names go through J (rt/zsh_opts.lua). MIT
local J = R.need("zsh_opts")
local ALL, arith, B, BB, concat, emulate, escapes = J.ALL, J.arith, J.B, J.BB, J.concat, J.emulate, J.escapes
local find, format, gsub, match, opt, optname = J.find, J.format, J.gsub, J.match, J.opt, J.optname
local pmatch, pos1, quote, refuse, restore, say = J.pmatch, J.pos1, J.quote, J.refuse, J.restore, J.say
local setopt, snapshot, sort, splitix, stickyset, sub = J.setopt, J.snapshot, J.sort, J.splitix, J.stickyset, J.sub
local unpack, wayout, X, Z, ZDEF, zp = J.unpack, J.wayout, J.X, J.Z, J.ZDEF, J.zp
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
      operand("n", selector())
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
      if conv == "n" then f = BB.printf end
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
  for k = i + 1, last do
    local x, kd = a[k], kinds[(k - i - 1) % #kinds + 1]
    if kd == "q" then
      x = quote(x, 1, S)
    elseif kd ~= "s" and not match(x, "^['\"]") then
      local q = S.aquiet S.aquiet = true
      local ok, v = pcall(X.arith, S, x ~= "" and x or "0")
      S.aquiet = q
      if not ok then say(S, "bad math expression: " .. x) st = 1 v = 0 end
      x = kd == "n" and tostring(X.aint(v)) or format("%.17g", v + 0.0)
    end
    b[#b + 1] = x
  end
  local r = f(S, b)
  return r ~= 0 and r or st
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
      elseif c == "v" then local f = sub(x, k + 1) if f == "" then i = i + 1 f = a[i] end o.var = f k = #x
      elseif c == "C" then local f = sub(x, k + 1) if f == "" then i = i + 1 f = a[i] end o.cols = tonumber(f) k = #x
      elseif c == "P" then refuse(S, "print -P (prompt expansion)")
      elseif c == "s" or c == "S" or c == "z" then refuse(S, "print -" .. c .. " (history and line editor)")
      elseif c == "c" then refuse(S, "print -c (columns)")
      elseif c == "x" or c == "X" then refuse(S, "print -" .. c .. " (tab expansion)")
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
    if #kept == 0 then
      if o.fmt then return 0 end
      refuse(S, "print -m with no argument matching")
    end
    args = kept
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
  -- print -C n: n columns, filled down (across with -a); every column but the last padded to its widest plus two
  if o.cols and not o.fmt then
    local n, c = #args, math.max(o.cols, 1)
    if not o.r then for _, x in ipairs(args) do if find(x, "\\", 1, true) then refuse(S, "print -C with escapes") end end end
    local rows = math.ceil(n / c)
    local function at(r, k) if o.a then return (r - 1) * c + k end return (k - 1) * rows + r end
    local w = {}
    for k = 1, c do w[k] = 0 for r = 1, rows do local x = args[at(r, k)] if x and #x > w[k] then w[k] = #x end end end
    local out = {}
    for r = 1, rows do local line = {}
      for k = 1, c do local x = args[at(r, k)]
        if x then local more = k < c and (o.a or args[at(r, k + 1)]) line[#line + 1] = more and x .. string.rep(" ", w[k] + 2 - #x) or x end end
      out[#out + 1] = concat(line) .. "\n" end
    vp.write(o.fd or 1, concat(out))
    return 0
  end
  if o.fmt then
    local pa = {"printf", "--", o.fmt} for _, x in ipairs(args) do pa[#pa + 1] = x end
    if o.var then table.insert(pa, 2, "-v") table.insert(pa, 3, o.var) end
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
    for k, x in ipairs(args) do
      local h = R.get(S, "HOME")
      if h and h ~= "" and sub(x, 1, #h) == h and (sub(x, #h + 1, #h + 1) == "/" or #x == #h) then
        args[k] = "~" .. sub(x, #h + 1)
      end
    end
  end
  local sep = o.l and "\n" or o.N and "\0" or " "
  local text = concat(args, sep)
  if not o.n and not stopped then text = text .. (o.N and "\0" or "\n") elseif o.N and not stopped then text = text .. "\0" end
  if o.var then if not o.n and not stopped then text = sub(text, 1, -2) end X.assign(S, o.var, nil, false, text) return 0 end
  local ok, e, no = vp.write(o.fd or 1, text)
  if not ok then return X.wfail(S, "print", e, no) end
  return 0
end
local function optlist(S, on)
  local ks = {} for k in pairs(ALL) do ks[#ks + 1] = k end sort(ks)
  for _, k in ipairs(ks) do local v = opt(S, k) if v ~= (ZDEF[k] or false) then out(S, (v and "" or "no") .. k .. "\n") end end
  return 0
end
local function setopts(S, a, on)
  if #a == 1 then return optlist(S, on) end
  local i = 2
  while a[i] do
    local x = a[i]
    if x == "-m" then refuse(S, a[1] .. " -m") end
    if match(x, "^[-+]%a") and not optname(x) then
      for c in sub(x, 2):gmatch(".") do
        local m = ({e = "errexit", x = "xtrace", u = "unset", v = "verbose", n = "exec", f = "glob"})[c]
        if not m then return bad(S, a[1], "bad option: -" .. c) end
        local val = (sub(x, 1, 1) == "-") == on
        if c == "u" or c == "n" or c == "f" then val = not val end
        setopt(S, m, val)
      end
    else
      local n, v = optname(x)
      if not n then return bad(S, a[1], "no such option: " .. x) end
      if n == "localoptions" and S.zfopt and #S.zfopt > 0 then S.zfopt[#S.zfopt].loc = (v == on) or nil end
      setopt(S, n, v == on)
    end
    i = i + 1
  end
  return 0
end
B.setopt = function(S, a) return setopts(S, a, true) end
B.unsetopt = function(S, a) return setopts(S, a, false) end
B.emulate = function(S, a)
  local i, loc, how = 2, false, nil
  while a[i] do local x = a[i]
    if x == "-L" then loc = true elseif x == "-R" then elseif x == "-c" then return bad(S, "emulate", "-c needs a shell to emulate")
    elseif x == "-LR" or x == "-RL" then loc = true
    elseif match(x, "^%-") then return bad(S, "emulate", "bad option: " .. x)
    else how = x i = i + 1 break end
    i = i + 1 end
  if not how then out(S, "zsh\n") return 0 end
  if how ~= "zsh" and how ~= "sh" and how ~= "ksh" and how ~= "bash" then refuse(S, "emulate " .. how) end
  -- emulate mode [-o opt | +o opt]... -c command: the command runs under that emulation, the options come back after
  local sets, cmd = {}, nil
  while a[i] do
    local x = a[i]
    if x == "-c" and a[i + 1] then cmd = a[i + 1] i = i + 2
    elseif (x == "-o" or x == "+o") and a[i + 1] then sets[#sets + 1] = {a[i + 1], x == "-o"} i = i + 2
    else refuse(S, "emulate " .. how .. " " .. x) end
  end
  if cmd then
    local snap = snapshot(S)
    local st = {how = how, sets = {}}
    for _, o in ipairs(sets) do
      local n, pos = optname(o[1])
      if not n then return bad(S, "emulate", "no such option: " .. o[1]) end
      st.sets[#st.sets + 1] = {n, (pos and o[2]) or (not pos and not o[2])}
    end
    local ost = S.zsticky
    local ok, r = pcall(function() stickyset(S, st) S.zsticky = st return BB.eval(S, {"eval", cmd}) end)
    S.zsticky = ost
    restore(S, snap)
    if not ok then error(r, 0) end
    return r
  end
  if #sets > 0 then refuse(S, "emulate " .. how .. " -o without -c") end
  if loc and S.zfopt and #S.zfopt > 0 then S.zfopt[#S.zfopt].loc = true end
  emulate(S, how)
  -- -L: LOCAL_OPTIONS and LOCAL_TRAPS (and LOCAL_PATTERNS, which has nothing to keep here)
  if loc then setopt(S, "localoptions", true) setopt(S, "localtraps", true) end
  return 0
end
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
  S.zauto = S.zauto or {}
  local i = 2
  local now, resolve, strict, fallback
  while a[i] and match(a[i], "^[-+]") do local x = a[i]
    if x == "--" then i = i + 1 break end
    if find(x, "X") then now = sub(x, 1, 1) .. "X" end
    if find(x, "R") then strict = true end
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
    S.zauto[name] = file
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
    -- (a library function this shell has built in, is-at-least, is marked and runs built in; other builtins stay)
    if not S.funcs[n] and (Z.LIB[n] or not B[n]) then
      if not Z.LIB[n] and (resolve or fallback) then
        local found = Z.findautoload(S, n, file, fallback)
        if not found and strict then return bad(S, "autoload", n .. ": function definition file not found") end
        file = found or true
      end
      if file ~= true or not S.zauto[n] then S.zauto[n] = file end
      Z.fdef(S, n)
    end
    if now == "+X" then Z.autoload(S, n) if not S.funcs[n] and not Z.LIB[n] then return bad(S, "autoload", n .. ": function definition file not found") end end
    ::nextname::
  end
  return 0
end
-- zparseopts [-D -E -F -K -M] [-a array] [-A assoc] [-|--] spec...
-- spec: name, then + (each occurrence kept), then : (an argument), :- (an argument in the same element), :: (an optional
-- argument in the same word), then =array. A name -foo is the option --foo; \ escapes; the first character is taken as
-- it is. Later specs are tried first, as zsh scans them
local function zpospec(sp)
  local name, k = {}, 1
  local n = #sp
  while k <= n do
    local c = sub(sp, k, k)
    if c == "\\" and k < n then name[#name + 1] = sub(sp, k + 1, k + 1) k = k + 2
    elseif k > 1 and (c == "+" or c == ":" or c == "=") then break
    else name[#name + 1] = c k = k + 1 end
  end
  local s = {name = concat(name)}
  if sub(sp, k, k) == "+" then s.plus = true k = k + 1 end
  if sub(sp, k, k + 1) == "::" then s.arg = "opt" k = k + 2
  elseif sub(sp, k, k + 1) == ":-" then s.arg = "join" k = k + 2
  elseif sub(sp, k, k) == ":" then s.arg = "req" k = k + 1 end
  if sub(sp, k, k) == "=" then s.arr = sub(sp, k + 1) end
  s.opt = "-" .. s.name
  return s
end
B.zparseopts = function(S, a)
  local i = 2
  local o = {}
  while a[i] and match(a[i], "^%-") do
    local x = a[i]
    if x == "-" or x == "--" then i = i + 1 break end
    if x == "-a" or x == "-A" then o[sub(x, 2)] = a[i + 1] i = i + 2
    elseif match(x, "^%-[DEFKM]+$") then for c in sub(x, 2):gmatch(".") do o[c] = true end i = i + 1
    else break end
  end
  local specs = {}
  for k = i, #a do
    local s = zpospec(a[k])
    specs[#specs + 1] = s
  end
  local byname = {}
  for _, s in ipairs(specs) do byname[s.name] = byname[s.name] or s end
  -- (-M: =name maps the option onto that spec)
  local function target(s)
    if o.M and s.arr and byname[s.arr] and byname[s.arr] ~= s then return byname[s.arr] end
    return s
  end
  -- (the whole word, or for an option with an argument its start: the later spec first, as zsh scans)
  local function lookup(w)
    for k = #specs, 1, -1 do local s = specs[k]
      if s.opt == w then return s, true end
      if s.arg and #w > #s.opt and sub(w, 1, #s.opt) == s.opt then return s, false end
    end
  end
  local pos = S.pos
  local found = {}
  local keep, used = {}, {}
  local function add(s, val, arg)
    local t = target(s)
    if t ~= s then val[1] = t.opt .. sub(val[1], #s.opt + 1) end
    found[#found + 1] = {t = t, val = val, arg = arg}
  end
  local function fail(msg) vp.write(2, "zparseopts: " .. msg .. "\n") return 1 end
  local j = 1
  while j <= #pos do
    local w = pos[j]
    if w == "-" or w == "--" then if not o.E then used[j] = true end break end
    if sub(w, 1, 1) ~= "-" then
      if not o.E then break end
      j = j + 1
    else
      local s, whole = lookup(w)
      local consumed = {j}
      local ok = true
      if s and whole then
        if s.arg == "req" or s.arg == "join" then
          if not pos[j + 1] then return fail("missing argument for option: " .. w) end
          add(s, s.arg == "join" and {s.opt .. pos[j + 1]} or {s.opt, pos[j + 1]}, pos[j + 1]) consumed[2] = j + 1
        elseif s.arg == "opt" and pos[j + 1] and sub(pos[j + 1], 1, 1) ~= "-" then
          -- (an optional argument: the next word unless it starts with -, joined to the option)
          add(s, {s.opt .. pos[j + 1]}, pos[j + 1]) consumed[2] = j + 1
        else add(s, {s.opt}, "") end
      else
        if s then
          local rest = sub(w, #s.opt + 1)
          add(s, s.arg == "req" and {s.opt, rest} or {s.opt .. rest}, rest)
        else
          -- single letters run together, -ab1
          local k, n = 2, #w
          local got = {}
          while k <= n do
            local c = sub(w, k, k)
            local t
            for q = #specs, 1, -1 do if specs[q].name == c then t = specs[q] break end end
            if not t then ok = false break end
            if t.arg then
              local rest = sub(w, k + 1)
              if rest ~= "" then got[#got + 1] = {t, t.arg == "req" and {t.opt, rest} or {t.opt .. rest}, rest}
              elseif t.arg == "opt" and pos[j + 1] and sub(pos[j + 1], 1, 1) ~= "-" then
                got[#got + 1] = {t, {t.opt .. pos[j + 1]}, pos[j + 1]}
                consumed[2] = j + 1
              elseif t.arg == "opt" then got[#got + 1] = {t, {t.opt}, ""}
              else
                if not pos[j + 1] then return fail("missing argument for option: " .. t.opt) end
                got[#got + 1] = {t, t.arg == "join" and {t.opt .. pos[j + 1]} or {t.opt, pos[j + 1]}, pos[j + 1]} consumed[2] = j + 1
              end
              break
            end
            got[#got + 1] = {t, {t.opt}, ""}
            k = k + 1
          end
          if ok then for _, g in ipairs(got) do add(g[1], g[2], g[3]) end
          else
            if o.F then return fail("bad option: " .. (#got > 0 and "-" .. sub(w, #got + 2, #got + 2) or w)) end
            if not o.E then break end
          end
        end
      end
      if ok then for _, c in ipairs(consumed) do used[c] = true end end
      j = (consumed[2] or j) + 1
    end
  end
  -- what each option keeps: the last occurrence, or every one with +
  local per = {}
  local order = {}
  for _, f in ipairs(found) do
    local t = f.t
    if not per[t] then per[t] = {} order[#order + 1] = t end
    if t.plus then per[t][#per[t] + 1] = f else per[t] = {f} end
  end
  -- arrays: each spec's own, or the default one
  local arrs, anames = {}, {}
  local function arrof(t) return t.arr and not (o.M and byname[t.arr]) and t.arr or o.a end
  for _, s in ipairs(specs) do local n = arrof(s) if n and not arrs[n] then arrs[n] = {} anames[#anames + 1] = n end end
  -- (in the order found: each occurrence of a + option where it was; another option once, at its first place, with
  -- its last value)
  local placed = {}
  for _, f in ipairs(found) do
    local t = f.t
    local n = arrof(t)
    local g = t.plus and f or not placed[t] and per[t][1]
    if n and g then placed[t] = true for _, y in ipairs(g.val) do arrs[n][#arrs[n] + 1] = y end end
  end
  for _, n in ipairs(anames) do
    if #arrs[n] > 0 or not o.K then X.setarr(S, n, false, function() return arrs[n] end) end
  end
  if o.A then
    local e, have = {}, {}
    if o.K then
      local old = Z.get(S, o.A)
      if type(old) == "table" and old.keys then for k, key in ipairs(old.keys) do have[key] = #e + 2 e[#e + 1] = key e[#e + 1] = old[k] end end
    end
    for _, t in ipairs(order) do
      local vals = {} for _, f in ipairs(per[t]) do vals[#vals + 1] = f.arg end
      local v = concat(vals)
      if have[t.opt] then e[have[t.opt]] = v else e[#e + 1] = t.opt e[#e + 1] = v end
    end
    local r = S.vars[o.A]
    if not (r and r.A) then BB.typeset(S, {"typeset", "-gA", o.A}) end
    X.setarr(S, o.A, false, function() return e end, "A")
  end
  if o.D then
    local rest = {}
    for k = 1, #pos do if not used[k] then rest[#rest + 1] = pos[k] end end
    S.pos = rest
  end
  return 0
end
-- typeset and friends: zsh's flags made bash's; -U, -T, -F, -E, -L, -R, -Z refused or kept
-- typeset -p name: zsh's form, typeset -a a=( x 'y z' ), typeset -A h=( [k]=v ), export e=x
local function zprint(S, n, mode)
  local r = S.vars[n]
  local v = Z.get(S, n)
  if not r or v == nil and not r.a and not r.A then say(S, "no such variable: " .. n) return 1 end
  local q = function(x) return quote(x, "-") end
  local fl = (r.a and "a" or "") .. (r.A and "A" or "") .. (r.E and "E" or "") .. (r.F and "F" or "") ..
    (r.i and "i" or "") .. (r.lc and "l" or "") .. (r.ro and "r" or "") ..
    (r.uc and "u" or "") .. ((r.U or Z.TIED[n] and S.zuniq and S.zuniq[n]) and "U" or "")
  -- (an exported parameter is shown as export, with its other flags)
  local head = r.x and "export " .. (fl ~= "" and "-" .. fl .. " " or "") or "typeset " .. (fl ~= "" and "-" .. fl .. " " or "")
  if r.x and r.a then head = "typeset -" .. fl .. "x " end
  local kind = Z.ptype(S, n, v)
  local islocal = find(kind, "-local", 1, true)
  if mode == "+m" then
    local typ = match(kind, "^[^-]+")
    local label = typ == "scalar" and "" or typ .. " "
    if islocal then label = label .. "local " end
    vp.write(1, label .. n .. "\n")
    return 0
  elseif mode == "-m" then
    head = ""
  elseif not r.x and not islocal and #S.frames > 0 then
    head = "typeset -g " .. sub(head, 9)
  end
  local val
  if type(v) == "table" then
    local o = {}
    for i, x in ipairs(v) do
      local key = v.keys and "[" .. q(v.keys[i]) .. "]=" or ""
      o[i] = key .. q(x)
    end
    if mode == "-p1" then
      val = #o == 0 and "()" or "(\n  " .. concat(o, "\n  ") .. "\n)"
    else
      val = "( " .. concat(o, " ") .. (#o > 0 and " " or "") .. ")"
    end
  else val = q((r.i and (v == nil or v == "")) and "0" or v or "") end
  vp.write(1, head .. n .. "=" .. val .. "\n")
  return 0
end
local function typeset(S, a, cmd)
  local mode = a[2]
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
  local isA, isa, isg, isU, isx = false, false, false, nil, false
  -- (-F n, -E n: floating point, n digits (10 when 0 or none); fd: the letter, its digits, whether set)
  local fd
  while a[i] and match(a[i], "^[-+].") do
    local x = a[i]
    local on = sub(x, 1, 1) == "-"
    local keep = {}
    local fx = match(x, "^[-+]%a*[FE](%d+)$")
    if fx then x = sub(x, 1, -#fx - 1) end
    for c in sub(x, 2):gmatch(".") do
      if c == "U" then isU = on
      elseif c == "g" then if cmd ~= "local" then keep[#keep + 1] = c end isg = true
      elseif c == "h" or c == "H" then
      elseif c == "T" then refuse(S, cmd .. " -T (tied parameters)")
      elseif c == "F" or c == "E" then
        if not fx and match(a[i + 1] or "", "^%d+$") and sub(x, -1) == c then fx = a[i + 1] i = i + 1 end
        fd = {c, tonumber(fx or "0"), on}
      elseif c == "L" or c == "R" or c == "Z" then refuse(S, cmd .. " -" .. c .. " (justified parameters)")
      elseif c == "m" then refuse(S, cmd .. " -m")
      elseif c == "f" then keep[#keep + 1] = c
      elseif c == "A" then isA = true keep[#keep + 1] = c
      elseif c == "a" then isa = true keep[#keep + 1] = c
      elseif c == "l" then keep[#keep + 1] = "l" elseif c == "u" then keep[#keep + 1] = "u"
      elseif find("irxpnt", c, 1, true) then keep[#keep + 1] = c if c == "x" and on then isx = true end
      else return bad(S, cmd, "bad option: " .. sub(x, 1, 1) .. c) end
    end
    if #keep > 0 then o[#o + 1] = sub(x, 1, 1) .. concat(keep) end
    i = i + 1
  end
  -- (GLOBAL_EXPORT: typeset -x in a function makes the variable global)
  if cmd ~= "local" and isx and not isg and S.depth and S.depth > 0 and cmd ~= "export" then o[#o + 1] = "-g" isg = true end
  if cmd ~= "local" and S.depth and S.depth > 0 and not isg and cmd ~= "export" then o[1] = "local" end
  local tied, obase = {}, #o
  for k = i, #a do
    local x = a[k]
    local n = match(x, "^([%a_][%w_]*)")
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
  -- zsh: a new scalar named with no value is set, to the empty string
  if not isA and not isa then
    for _, n in ipairs(noval) do
      local r = S.vars[n]
      if r and r.v == nil and not r.a and not r.A and r.decl then
        r.v = ""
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
  if isU ~= nil and st == 0 then for _, n in ipairs(uniq) do
    local r = S.vars[n]
    if r then r.U = isU or nil X.zuniq(r) end
  end end
  return st
end
B.typeset = function(S, a) return typeset(S, a, "typeset") end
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
-- whence [-vcwpafsm] name...
B.whence = function(S, a)
  local i, o = 2, {}
  while a[i] and match(a[i], "^%-%a") do for c in sub(a[i], 2):gmatch(".") do o[c] = true end i = i + 1 end
  local st = 0
  for k = i, #a do
    local n = a[k]
    local kind, what
    if not o.p then
      if S.aliases and S.aliases[n] then kind, what = "alias", S.aliases[n]
      elseif S.funcs[n] or (S.zauto and S.zauto[n]) then kind = "function"
      elseif B[n] or BB[n] or R.builtin[n] then kind = "builtin"
      elseif R.frontend("bash").parse and (n == "if" or n == "then" or n == "for" or n == "while" or n == "do"
          or n == "done" or n == "fi" or n == "case" or n == "esac" or n == "repeat" or n == "function") then
        kind = "reserved"
      end
    end
    if not kind then local p = R.which(S, n) if p then kind, what = "command", p end end
    if not kind then st = 1 if o.v then out(S, n .. " not found\n") elseif o.w then out(S, n .. ": none\n") end
    elseif o.w then out(S, n .. ": " .. kind .. "\n")
    elseif o.v then
      local t = kind == "alias" and n .. " is an alias for " .. what
        or kind == "function" and n .. " is a shell function"
        or kind == "builtin" and n .. " is a shell builtin"
        or kind == "reserved" and n .. " is a reserved word"
        or n .. " is " .. what
      out(S, t .. "\n")
    else out(S, (kind == "command" and what or kind == "alias" and what or n) .. "\n") end
  end
  return st
end
B.where = function(S, a) local b = {"whence", "-va"} for k = 2, #a do b[#b + 1] = a[k] end return B.whence(S, b) end
B.zmodload = function(S, a)
  local ok = {["zsh/datetime"] = true, ["zsh/parameter"] = true, ["zsh/zutil"] = true, ["zsh/system"] = false,
    ["zsh/regex"] = true, ["zsh/langinfo"] = false, ["zsh/mathfunc"] = false, ["zsh/stat"] = false,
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
    else vp.write(2, X.prefix(S) .. "zmodload " .. m .. ": module not supported in zsh script mode (" .. wayout(m) .. ")\n") st = 1 end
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
B.strftime = function(S, a)
  local i = 2
  local var
  if a[i] == "-s" then var = a[i + 1] i = i + 2 end
  local fmt, t = a[i], tonumber(a[i + 1] or "") or os.time()
  if not fmt then return bad(S, "strftime", "not enough arguments") end
  -- (zsh's own %N and %3. and anything strftime(3) lacks: told, not a Lua error)
  local ok, s = pcall(os.date, fmt, t)
  if not ok then return bad(S, "strftime", "unsupported format: " .. fmt) end
  if var then X.assign(S, var, nil, false, s) else out(S, s .. "\n") end
  return 0
end
-- noglob is a precommand modifier in zsh; its words were globbed by the time a builtin runs
B.noglob = function(S, a) refuse(S, "noglob") end
-- is-at-least min [version]: zsh's Misc function, the version (ZSH_VERSION by default) is min or later
B["is-at-least"] = function(S, a)
  if not (S.zauto and S.zauto["is-at-least"]) then say(S, "command not found: is-at-least") return 127 end
  if not a[2] then return 1 end
  local function parts(v) local o = {} for x in v:gmatch("[^.%-]+") do o[#o + 1] = tonumber(match(x, "^%d+")) or 0 end return o end
  local want, have = parts(a[2]), parts(a[3] or R.get(S, "ZSH_VERSION") or "")
  for i = 1, math.max(#want, #have) do
    local w, h = want[i] or 0, have[i] or 0
    if h > w then return 0 elseif h < w then return 1 end
  end
  return 0
end
for _, n in ipairs{"zle", "bindkey", "compdef", "compinit", "compctl", "compadd", "compset", "zstyle", "vared",
    "zcompile", "zformat", "zregexparse", "sched", "ttyctl", "zpty", "zsocket", "ztcp", "echotc", "echoti", "zcurses",
    "promptinit", "prompt", "fc", "history", "r", "unhash", "disable", "enable", "zcalc", "zargs", "zmv", "zed",
    "getln", "pushln", "zselect", "add-zsh-hook", "add-zle-hook-widget"} do
  if not B[n] then B[n] = function(S, a) refuse(S, n) end end
end
-- alias: zsh's listing, name=value quoted only when needed (-L: as alias commands); a name not found is status 1, silently
B.alias = function(S, a)
  local i, L = 2, false
  while a[i] and match(a[i], "^[-+].") do local x = a[i]
    if x == "--" then i = i + 1 break end
    for k = 2, #x do local c = sub(x, k, k)
      if c == "L" then L = true elseif c == "r" then
      elseif c == "g" or c == "s" then refuse(S, "alias -" .. c .. " (global and suffix aliases)")
      else refuse(S, "alias " .. x) end end
    i = i + 1 end
  local al = S.aliases or {}
  local function show(n) vp.write(1, (L and "alias " or "") .. (match(n, "^%-") and "--" .. " " or "") .. quote(n, "-") .. "=" .. quote(al[n], "-") .. "\n") end
  if not a[i] then
    local ns = {} for n in pairs(al) do ns[#ns + 1] = n end table.sort(ns)
    for _, n in ipairs(ns) do show(n) end
    return 0
  end
  local st = 0
  for k = i, #a do local x = a[k]
    local n, v = match(x, "^([^=]+)=(.*)$")
    if n then X.aliasdef(S, n, v) al = S.aliases
    elseif al[x] then show(x) else st = 1 end
  end
  return st
end
B.functions = function(S, a)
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
  local b = {"declare", "-f"}
  for k = 2, #a do if match(a[k], "^%-") then if a[k] ~= "-x" then refuse(S, "functions " .. a[k]) end else b[#b + 1] = a[k] end end
  return BB.declare(S, b)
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
      else b[#b + 1] = a[k] end
    end
    if #b < #a and #b < i then return st end
    return BB.unset(S, b)
  end
  if a[i] == "--" then i = i + 1 end
  local b = {"unset"} if f then b[2] = "-f" end
  for k = i, #a do local pat = zp(S, a[k])
    local names = {}
    for n in pairs(f and S.funcs or S.vars) do if pmatch(S, pat, n) then names[#names + 1] = n end end
    table.sort(names)
    for _, n in ipairs(names) do b[#b + 1] = n end
  end
  if #b == (f and 2 or 1) then return 0 end
  return BB.unset(S, b)
end
-- set -A name words: an array; set +A name words: its first elements replaced
local bbset
B.set = function(S, a)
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
  local i, n = 2, 1
  local pop = a[i] == "-p"
  if pop then i = i + 1 end
  if a[i] and not match(a[i], "^[%a_][%w_]*$") then n = arith(S, a[i]) i = i + 1 end
  if not a[i] then
    if not pop then return BB.shift(S, {"shift", tostring(n)}) end
    if n < 0 or n > #S.pos then return bad(S, "shift", "shift count out of range") end
    S.pos = table.move(S.pos, 1, #S.pos - n, 1, {})
    return 0
  end
  for k = i, #a do
    local v = Z.get(S, a[k])
    if type(v) ~= "table" then say(S, "shift: " .. a[k] .. ": not an array") return 1 end
    if n < 0 or n > #v then say(S, "shift: shift count must be <= $#") return 1 end
    local o = table.move(v, pop and 1 or n + 1, pop and #v - n or #v, 1, {})
    X.setarr(S, a[k], false, function() return o end)
  end
  return 0
end
-- cd with AUTO_PUSHD: the directory left goes on the stack (PUSHD_IGNORE_DUPS: no directory twice in it)
B.cd = function(S, a)
  local old = S.cwd or vp.getcwd()
  local st = BB.cd(S, a)
  if st == 0 and old and opt(S, "autopushd") and (S.cwd or vp.getcwd()) ~= old then
    local d = S.dirstack or {}
    local new = S.cwd or vp.getcwd()
    if opt(S, "pushdignoredups") then for k = #d, 1, -1 do if d[k] == old or d[k] == new then table.remove(d, k) end end end
    d[#d + 1] = old S.dirstack = d
  end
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
B.pushd = function(S, a) local st = BB.pushd(S, pmswap(S, a)) if st == 0 then nodups(S) end return st end
B.popd = function(S, a) return BB.popd(S, pmswap(S, a)) end
-- pwd -r is pwd -P
B.pwd = function(S, a) local b = {} for k, x in ipairs(a) do b[k] = k > 1 and x == "-r" and "-P" or x end return BB.pwd(S, b) end
B.unfunction = function(S, a)
  local b = {"unset", "-f"}
  for k = 2, #a do
    b[#b + 1] = a[k]
    if match(a[k], "^TRAP%u[%u%d]*$") then Z.trapfn(S, a[k], false) end
  end
  return BB.unset(S, b)
end
B.add_zsh_hook = nil
return J

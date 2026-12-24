-- SPDX-License-Identifier: MIT
-- rt/bash_command.lua: control flow and command lookup.
local R, vp = R, vp
local X = R.need("bash")
local B, BB = R.builtin, X.BB
local concat = table.concat
local sub, find, match, gsub, format = string.sub, string.find, string.match, string.gsub, string.format
local tointeger = math.tointeger
local say, scalar, isname = X.say, X.scalar, X.isname
local Options = R.need("bash_options")
local pf = Options.pf
local toomany = Options.toomany
local noopts = Options.noopts
local out = Options.out
local opton = Options.opton

-- source, eval, return ------------------------------------------------------------------------------
local function findsrc(S, p, cmd)
  if find(p, "/", 1, true) then
    return p
  end
  if S.zsh and cmd == "source" and (vp.stat(p) or {}).type == "f" then return p end
  -- (nor with sourcepath off)
  if S.shopt.sourcepath ~= false then
    for d in ((scalar(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
      d = R.tildepath(S, d)
      local f = (d == "" and "." or d) .. "/" .. p
      local s = vp.stat(f)
      -- (any readable file that is no directory: /dev/null too, bash)
      if s and s.type ~= "d" and vp.access(f, "r") then
        return f
      end
    end
    if S.opts.posix or S.zsh then
      return nil
    end
    -- (posix mode: not from the working directory)
  elseif S.opts.posix then
    return nil
  end
  return p
end
BB.source = function(S, a)
  if S.evalee == S.depth then
    S.evalee = nil
    return X.noexempt(S, BB.source, S, a)
  end
  S.evalee = nil
  local i = 2
  local spath
  local use = a[1] .. ": usage: " .. a[1] .. " [-p path] filename [arguments]\n"
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    if a[i] == "-p" then
      if not a[i + 1] then
        say(S, a[1] .. ": -p: option requires an argument")
        vp.write(2, use)
        return pf(S, 2)
      end
      spath = a[i + 1]
      i = i + 2
    elseif sub(a[i], 1, 2) == "-p" then
      spath = sub(a[i], 3)
      i = i + 1
      -- (-pPATH)
    else
      say(S, a[1] .. ": " .. sub(a[i], 1, 2) .. ": invalid option")
      vp.write(2, use)
      return pf(S, 2)
    end
  end
  if a[i] == "--" then
    i = i + 1
  end
  local p = a[i]
  if not p then
    say(S, a[1] .. ": filename argument required")
    vp.write(2, use)
    return pf(S, 2)
  end
  local f
  if spath and not find(p, "/", 1, true) then
    -- -p: the file is looked for in PATH-like list given, nowhere else
    for d in (spath .. ":"):gmatch("([^:]*):") do
      local c = (d == "" and "." or d) .. "/" .. p
      local s = vp.stat(c)
      if s and s.type ~= "d" and vp.access(c, "r") then
        f = c
        break
      end
      -- (a device too: -p /dev null)
    end
    if not f then
      say(S, a[1] .. ": " .. p .. ": file not found")
      return pf(S, S.zsh and 127 or 1, true)
    end
  else
    f = findsrc(S, p, a[1])
    if not f then
      say(S, a[1] .. ": " .. p .. ": file not found")
      return pf(S, S.zsh and 127 or 1, true)
    end
  end
  local fs = vp.stat(f)
  -- (not fatal, posix mode too)
  if fs and fs.type == "d" then
    say(S, a[1] .. ": " .. p .. ": is a directory")
    return S.zsh and 127 or 1
  end
  local text, e = R.source(S, f)
  if not text then
    say(S, p .. ": " .. (type(e) == "string" and e ~= "" and e or "No such file or directory"))
    return pf(S, S.zsh and 127 or 1, true)
  end
  if find(text, "\0", 1, true) then
    -- (bash: more than 512 NUL bytes make the file binary; fewer are taken out, each one with the byte after it let
    -- through unlooked at, and a NUL so let through ends the text)
    local _, nn = gsub(text, "%z", "")
    if nn > 512 then
      say(S, a[1] .. ": " .. p .. ": cannot execute binary file")
      return pf(S, 126, true)
    end
    local o, i, n = {}, 1, #text
    while i <= n do
      local j = find(text, "\0", i, true)
      if not j then
        o[#o + 1] = sub(text, i)
        break
      end
      o[#o + 1] = sub(text, i, j - 1)
      o[#o + 1] = sub(text, j + 1, j + 1)
      i = j + 2
    end
    text = concat(o)
    local z = find(text, "\0", 1, true)
    if z then
      text = sub(text, 1, z - 1)
    end
  end
  local sp = S.pos
  if a[i + 1] then
    S.pos = table.move(a, i + 1, #a, 1, {})
  end
  -- (whether set changed them is this file's own business: a nested source given arguments keeps its set to itself)
  -- (one without arguments: a set -- before it counts as undone, one in it as done, bash)
  local np, ps0, d0 = S.pos, S.posset, S.depth
  if a[i + 1] then
    S.posset = 0
  else
    S.posset = S.posset and 0
  end
  local s = {}
  S.fstack = S.fstack or {}
  local stk = S.fstack
  local fdisp = X.fullsrc(S, f)
  stk[#stk + 1] = {name = "source", src = fdisp, line = S.line, av = not a[i + 1] and {f} or S.shopt.extdebug and S.pos or nil}
  if stk[#stk].av then
    S.argvbase = true
  end
  local osrc = S.srcfile
  S.srcfile = fdisp
  local line = S.line
  -- (break and continue in the file reach a loop around the source, as in bash)
  local loops = S.loops
  S.sourcing = (S.sourcing or 0) + 1
  -- (xtrace: a sourced file's commands one level deeper)
  S.xlev = (S.xlev or 0) + 1
  -- (the DEBUG trap reaches a sourced file's commands only with set -T)
  local dctx = S.dbgoff
  if not S.zsh and not S.opts.functrace then
    S.dbgoff = true
    X.dbgsync(S)
  end
  -- (return in the file, in a trap's commands too: $? as the file left it, not the status before the trap)
  -- (_ from its own words waits until it has completed: what sets a status in the file leaves _ as it was, bash)
  local ts0, pl0, pa0 = S.trapst, S.pendlast, S.pendarg
  S.trapst = nil
  S.pendlast = nil
  local bc0 = S.bashcmd
  local ehad = S.traps.ERR
  local ok, er = pcall(X.script, S, text, f, true)
  S.trapst = ts0
  S.pendlast, S.pendarg = pl0, pa0
  S.sourcing = S.sourcing - 1
  S.xlev = S.xlev - 1
  S.loops = loops
  -- (a file given arguments under extdebug: they stay in BASH_ARGV for its RETURN trap, its frame gone, bash)
  local rav = a[i + 1] and S.shopt.extdebug and stk[#stk].av
  stk[#stk] = nil
  S.srcfile = osrc
  S.line = line
  -- the RETURN trap runs when a sourced file finishes (not when it exits the shell), its frame gone (bash); a return
  -- there leaves what holds the source (the function), as it would anywhere
  -- (in a function: one it sees)
  local vis = S.curtraced == nil or S.curtraced or S.retgen ~= S.retgen0
  local tret
  if vis and (ok or (type(er) == "table" and er.k == "ret")) and S.traps.RETURN and S.traps.RETURN ~= "" and not S.inret then
    -- (return there without a number: the status before the trap)
    S.inret = true
    local sv, ots = S.st, S.trapst
    S.trapst = {sv, S.depth}
    local ora = S.retav
    if rav then
      S.retav = {av = rav, at = #stk}
    end
    -- (its $BASH_COMMAND: the source command itself, bash)
    local tp = S.trapping
    S.bashcmd = bc0
    S.trapping = true
    S.xlev = (S.xlev or 0) + 1
    local tok, te = pcall(R.eval, S, S.traps.RETURN, nil, "trap", S.line)
    S.xlev = S.xlev - 1
    S.inret = nil
    S.st = sv
    S.trapst = ots
    S.retav = ora
    S.trapping = tp
    if not tok and (R.isnomem(te) or type(te) == "table" and (te.k == "exit" or te.k == "sig")) then
      ok, er = false, te
    elseif not tok and type(te) == "table" and te.k == "ret" then
      tret = te
    end
  end
  if S.dbgoff ~= false then
    S.dbgoff = dctx
  end
  X.dbgsync(S)
  if a[i + 1] then
    if S.pos == np or S.posset == 0 or (d0 or 0) > 0 then
      S.pos = sp
    end
    S.posset = ps0 and 0
  end
  -- (the trap's return wins over one that ended the file)
  if tret then
    error(tret, 0)
  end
  -- (an ERR trap it set is not run for its own status, as eval's)
  if S.traps.ERR ~= nil and ehad == nil then
    S.noerrst = true
  end
  if not ok then
    if type(er) == "table" and er.k == "ret" then
      S.bashcmd = bc0
      S.st = er.n
      return er.n
    end
    error(er, 0)
  end
  return S.st
end
BB["."] = BB.source
-- f run with set -e in force, whatever tests the command it is in
function X.noexempt(S, f, ...)
  local ne = S.noerr
  S.noerr = 0
  local r = table.pack(pcall(f, ...))
  S.noerr = ne
  if not r[1] then
    error(r[2], 0)
  end
  return table.unpack(r, 2, r.n)
end
BB.eval = function(S, a)
  if S.evalee == S.depth then
    S.evalee = nil
    return X.noexempt(S, BB.eval, S, a)
  end
  S.evalee = nil
  local i = noopts(S, a, "eval", "eval [arg ...]")
  if not i then
    return 2
  end
  if not a[i] then
    return 0
  end
  local src = concat(a, " ", i)
  -- xtrace: eval's commands one level deeper
  S.xlev = (S.xlev or 0) + 1
  local l0, bc = S.line, S.bashcmd
  -- (tested: an ERR trap set before it is set again after it, whatever it did to it, bash)
  local oe = (S.noerr or 0) > 0 and S.traps.ERR
  local had = S.traps.ERR
  local ok, r = pcall(X.eval, S, src, "eval", S.line)
  S.xlev = S.xlev - 1
  if oe then
    S.traps.ERR = oe
  end
  if not ok then
    if S.zsh and type(r) == "table" and r.zunset then return r.n end
    error(r, 0)
  end
  -- (an ERR trap it set is not run for its own status: one is run for a command only when it was there as that
  -- command began, bash)
  if had == nil then
    S.noerrst = true
  end
  -- (done: the eval command's own line and text again, as its ERR trap sees them, bash)
  S.line = l0
  if not S.trapping then
    S.bashcmd = bc
  end
  return r
end
BB["return"] = function(S, a)
  local n = S.st
  -- (in a trap's own commands: the status before it)
  if S.trapst and S.trapst[2] == S.depth then
    n = S.trapst[1]
  end
  local i = a[2] == "--" and 3 or 2
  local outside = S.depth == 0 and (S.sourcing or 0) == 0 and (S.fsubdepth or 0) == 0
  if a[i] then
    n = X.decint(a[i])
    if not n then
      say(S, "return: " .. a[i] .. ": numeric argument required")
      n = 2
      -- (posix mode: a special builtin's error, see pf; through command it still returns)
      if S.opts.posix and not S.inter and (S.incmd or 0) == 0 then
        return pf(S, 2)
      end
    elseif a[i + 1] then
      toomany(S, "return")
    end
  end
  if outside then
    say(S, "return: can only `return' from a function or sourced script")
    return pf(S, 2)
  end
  error({k = "ret", n = n & 255}, 0)
end
-- break/continue N: N counts enclosing loops (at least 1); outside a loop nothing happens (posix mode: silently)
local function loopctl(S, a, k)
  local name = a[1]
  local i = a[2] == "--" and 3 or 2
  if (S.loops or 0) == 0 then
    if not S.opts.posix then
      say(S, name .. ": only meaningful in a `for', `while', or `until' loop")
    end
    return 0
  end
  local n = 1
  if a[i] then
    n = X.decint(a[i])
    if not n then
      say(S, name .. ": " .. a[i] .. ": numeric argument required")
      error({k = "exit", n = 2, err = true}, 0)
    end
    if a[i + 1] then
      -- (bash: the command is abandoned; under -c that ends the shell)
      say(S, name .. ": too many arguments")
      if S.script then
        error({k = "exit", n = 1, err = true}, 0)
      end
      error({k = "abort", n = 2, soft = true}, 0)
    end
    -- (bash then leaves every enclosing loop, which fails: R.loop)
    if n < 1 then
      say(S, name .. ": " .. a[i] .. ": loop count out of range")
      S.st = 1
      error({k = "break", n = S.loops, fail = true}, 0)
    end
  end
  S.st = 0
  R.throw(k, n)
end
BB["break"] = function(S, a)
  return loopctl(S, a, "break")
end
BB["continue"] = function(S, a)
  return loopctl(S, a, "cont")
end
-- times: the shell's user and system times, then its children's; milliseconds, with the locale's decimal point
function X.mins(S, x, p)
  local r = format("%dm%." .. (p or 3) .. "fs", math.floor(x / 60), x % 60)
  local rx = X.radix(S)
  if rx ~= "." then
    r = gsub(r, "%.", rx, 1)
  end
  return r
end
BB.times = function(S, a)
  if not noopts(S, a, "times", "times") then
    return 2
  end
  local u, s, cu, cs = vp.rusage()
  R.out(X.mins(S, u) .. " " .. X.mins(S, s) .. "\n" .. X.mins(S, cu) .. " " .. X.mins(S, cs) .. "\n")
  return 0
end
BB.exit = function(S, a)
  -- a signal that came before exit is taken first: its trap runs (and may exit itself), as it would have in bash
  if not S.intrap and not S.trapping then
    vp.settle()
    R.checksig(S)
  end
  -- a stopped job: said once, status 1, the shell goes on (bash; before the argument is looked at)
  if S.inter and R.stoppedjobs(S, S.loginsh and "logout\n" or "exit\n") then
    return 1
  end
  -- (in a trap's own commands the status before it; in a function the trap called, the last command's)
  local n = S.intrap or (S.trapst and S.trapst[2] == S.depth and S.trapst[1]) or S.st
  local i = a[2] == "--" and 3 or 2
  if a[i] then
    n = X.decint(a[i])
    if not n then
      say(S, "exit: " .. a[i] .. ": numeric argument required")
      n = 2
      -- (bash 5.3: outside posix mode the shell goes on, status 2; in it a special builtin's error, see pf)
      if not S.opts.posix then
        return 2
      elseif not S.inter then
        return pf(S, 2)
      end
    elseif a[i + 1] then
      toomany(S, "exit")
    end
  end
  if S.inter and (S.subdepth or 0) == 0 and not S.sub then
    vp.write(2, S.loginsh and "logout\n" or "exit\n")
  end
  -- a login shell's ~/.bash_logout, before the EXIT trap
  X.logout(S)
  -- bash runs the EXIT trap where exit is called: the trap still sees the active functions' locals
  -- (PIPESTATUS there: the last command's before exit, bash)
  if S.traps[0] and S.traps[0] ~= "" and not S.intrap then
    R.exitundo(S)
    S.pipestatus = S.pipestatus or {S.st}
    S.st = n & 255
    n = R.runexit(S)
  end
  error({k = "exit", n = n & 255}, 0)
end

-- type, command, caller -----------------------------------------------------------------------------
local KEYWORDS = {}
for w in ("if then else elif fi case esac for select while until do done in function time { } ! [[ ]] coproc"):gmatch("%S+") do
  KEYWORDS[w] = true
end
-- aliases count only while they are expanded (shopt expand_aliases, on in an interactive shell)
local function aliasvis(S)
  local sh = S.shopt
  return S.aliases and (sh.expand_aliases or (S.inter and sh.expand_aliases == nil))
end
-- A match in the current directory shadows the hashed path only for this lookup.
function X.checkdot(h, n)
  if h.chkdot and not h.set then
    local q = "./" .. n
    local s = vp.stat(q)
    if s and s.type == "f" and vp.access(q, "x") then
      return {p = q}
    end
  elseif h.rel and not h.set then
    local s = vp.stat(h.p)
    if not s or s.type ~= "f" or not vp.access(h.p, "x") then
      return nil
    end
  end
  return h
end
local function kindof(S, n, nofunc)
  if (not nofunc or nofunc == "f") and aliasvis(S) and S.aliases[n] then
    return "alias", S.aliases[n]
  end
  if KEYWORDS[n] then
    return "keyword"
  end
  if not nofunc and S.funcs[n] and not (S.opts.posix and (X.PSPECIAL[n] or find(n, "/", 1, true))) then
    return "function"
  end
  if (BB[n] or B[n]) and not (S.bdisabled and S.bdisabled[n]) then
    return "builtin"
  end
  local h = not find(n, "/", 1, true) and opton(S, "hashall") and S.hashed and S.hashed.A[n]
  if h then
    h.hits = h.hits + 1
    h = X.checkdot(h, n)
  end
  if h then
    return "file", X.hshow(h), true
  end
  if R.luacmd[n] or vp.isapplet(n) then
    local p = R.get(S, "PATH") == nil and X.bwhich(S, n) or R.which(S, n)
    if p then
      return "file", p
    end
  end
  local p = X.bwhich(S, n)
  if p then
    return "file", p
  end
end
BB.type = function(S, a)
  local i = 2
  local fl = {}
  -- (-type, -path and -all: the old long forms, which bash still takes)
  local long = {["-type"] = "t", ["-path"] = "p", ["-all"] = "a", ["--type"] = "t", ["--path"] = "p", ["--all"] = "a"}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    if long[a[i]] then
      local c = long[a[i]]
      if c == "t" then
        fl.p = nil
      elseif c == "p" then
        fl.t = nil
      end
      fl[c] = true
    else
      for c in sub(a[i], 2):gmatch(".") do
        if not find("afptP", c, 1, true) then
          say(S, "type: -" .. c .. ": invalid option")
          vp.write(2, "type: usage: type [-afptP] name [name ...]\n")
          return 2
        end
        -- (-t and -p/-P: the last counts; -P then -t: a file's kind)
        if c == "t" then
          fl.p = nil
        elseif c == "p" or c == "P" then
          fl.t = nil
        end
        fl[c] = true
      end
    end
    i = i + 1
  end
  if a[i] == "--" then
    i = i + 1
  end
  local st = 0
  local function show(n, k, v, hashed)
    if fl.t then
      out(k .. "\n")
    elseif fl.p or fl.P then
      if k == "file" then
        out(v .. "\n")
      end
    elseif k == "alias" then
      out(n .. " is aliased to `" .. v .. "'\n")
    elseif k == "keyword" then
      out(n .. " is a shell keyword\n")
    elseif k == "function" then
      out(n .. " is a function\n" .. X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n")
    elseif k == "builtin" then
      out(n .. " is a " .. ((S.opts.posix and X.PSPECIAL[n]) and "special " or "") .. "shell builtin\n")
    elseif hashed then
      out(n .. " is hashed (" .. v .. ")\n")
    elseif S.opts.posix and sub(v, 1, 1) ~= "/" and not find(n, "/", 1, true) then
      out(n .. " is " .. gsub((S.cwd or vp.getcwd()), "/$", "") .. "/" .. v .. "\n")
      -- (a relative PATH entry; so in posix mode)
    else
      out(n .. " is " .. v .. "\n")
    end
  end
  for j = i, #a do
    local n = a[j]
    local found = false
    if fl.a then
      -- every meaning: alias, keyword, function, builtin, then each executable on PATH
      if not fl.P then
        -- (-f leaves functions out, not aliases)
        if aliasvis(S) and S.aliases[n] then
          show(n, "alias", S.aliases[n])
          found = true
        end
        if KEYWORDS[n] then
          show(n, "keyword")
          found = true
        end
        -- (posix mode: a special builtin before a function, in the order a command is found, bash)
        local bi = (BB[n] or B[n]) and not (S.bdisabled and S.bdisabled[n])
        local sp = bi and S.opts.posix and X.PSPECIAL[n]
        if sp then
          show(n, "builtin")
          found = true
        end
        if not fl.f and S.funcs[n] then
          show(n, "function")
          found = true
        end
        if bi and not sp then
          show(n, "builtin")
          found = true
        end
      end
      -- (-P: the hashed one first)
      local h = fl.P and not find(n, "/", 1, true) and S.hashed and S.hashed.A[n]
      if h then
        h = X.checkdot(h, n)
      end
      -- (shown, then PATH's again; the status is PATH's)
      if h then
        show(n, "file", X.hshow(h))
      end
      for _, p in ipairs(X.pathall(S, n)) do
        show(n, "file", p)
        found = true
      end
    else
      local k, v, hashed = kindof(S, n, fl.f and "f")
      if fl.P and not hashed then
        local h = not find(n, "/", 1, true) and S.hashed and S.hashed.A[n]
        if h then
          h = X.checkdot(h, n)
        end
        k, v, hashed = "file", h and X.hshow(h) or X.bwhich(S, n), false
        if not v then
          k = nil
        end
      end
      if k then
        show(n, k, v, hashed)
        found = true
      end
    end
    if not found then
      if not fl.t and not fl.p and not fl.P then
        say(S, "type: " .. n .. ": not found")
      end
      st = 1
    end
  end
  return st
end
-- the command in a from its word i on, with what is known of its words (X.keyfields)
local function cmdfrom(a, i)
  local argv = table.move(a, i, #a, 1, {})
  if a.literalKeys then argv.literalKeys = table.move(a.literalKeys, i, #a, 1, {}) end
  return argv
end
BB.command = function(S, a)
  local v, V, p = false, false, false
  local opts, i = X.getopt(S, a, 2, "pvV", "command [-pVv] command [arg ...]")
  if not opts then
    return i
  end
  for _, o in ipairs(opts) do
    -- (the last of -v and -V counts)
    local c = o[1]
    if c == "v" then
      v, V = true, false
    elseif c == "V" then
      V, v = true, false
    else
      p = true
    end
  end
  -- -p: names are looked up in the standard PATH (glibc's confstr(_CS_PATH)); what runs keeps the shell's PATH
  local opath
  local function stdpath()
    opath = S.vars.PATH or false
    S.vars.PATH = {v = "/bin:/usr/bin", x = opath and opath.x}
  end
  local function back()
    if opath ~= nil then
      S.vars.PATH = opath or nil
      opath = nil
    end
  end
  if v or V then
    if p then
      stdpath()
      local ok, r = pcall(BB.command, S, {"command", V and "-V" or "-v", table.unpack(a, i)})
      back()
      if not ok then
        error(r, 0)
      end
      return r
    end
    -- success when any name is found
    local st, found = 0, false
    for j = i, #a do
      local n = a[j]
      local k, x, h = kindof(S, n)
      if k then
        found = true
      end
      if not k then
        st = 1
        if V then
          say(S, "command: " .. n .. ": not found")
        end
      elseif V then
        if k == "alias" then
          out(n .. " is aliased to `" .. x .. "'\n")
        elseif k == "keyword" then
          out(n .. " is a shell keyword\n")
        elseif k == "function" then
          out(n .. " is a function\n" .. X.fhead(n) .. ((S.ftext or {})[n] or "{ \n    :\n}") .. "\n")
          -- (with its text, as type shows it)
        elseif k == "builtin" then
          out(n .. " is a " .. ((S.opts.posix and X.PSPECIAL[n]) and "special " or "") .. "shell builtin\n")
        elseif h then
          out(n .. " is hashed (" .. x .. ")\n")
        elseif sub(x, 1, 1) ~= "/" and not find(n, "/", 1, true) then
          out(n .. " is " .. gsub((S.cwd or vp.getcwd()), "/$", "") .. "/" .. gsub(x, "^%./", "") .. "\n")
          -- found by a relative PATH entry
        else
          out(n .. " is " .. x .. "\n")
        end
      else
        if k == "alias" then
          out("alias " .. n .. "=" .. X.quote(x) .. "\n")
        elseif k == "file" then
          out(x .. "\n")
        else
          out(n .. "\n")
        end
      end
    end
    return found and 0 or st
  end
  if not a[i] then
    return 0
  end
  -- Bash treats repeated command prefixes as a single search. A nested
  -- query (-v or -V) still runs the builtin with its own lookup options.
  if p and not (S.bdisabled and S.bdisabled.command) then
    while a[i] == "command" and a[i+1] do
      if a[i+1] == "--" then
        i = i + 2
      elseif sub(a[i+1], 1, 1) ~= "-" then
        i = i + 1
      else
        break
      end
    end
    if not a[i] then return 0 end
  end
  local argv = cmdfrom(a, i)
  -- Native zsh command bypasses builtins as well as functions.
  local lookup = S.zsh and not X.Z.opt(S, "posixbuiltins") and "exec" or true
  if p and not find(argv[1], "/", 1, true) then
    -- (the standard PATH searched, the hash table not looked at, bash)
    local hs = S.hashed
    S.hashed = nil
    stdpath()
    local kind, impl, fc = R.resolve(S, argv[1], lookup)
    local path = X.bwhich(S, argv[1])
    back()
    -- (the host's copy under a collating locale: a hand-over the gate may refuse, as for a plain call; R.exec)
    if fc == "collate" and R.nohost(S, argv[1], argv, "collation") then
      return 2
    end
    -- (what it finds replaces what was hashed, bash)
    S.hashed = hs
    if hs and path and hs.A[argv[1]] then
      hs.A[argv[1]] = nil
      X.adel(hs, argv[1])
    end
    if kind == "external" and path then
      impl = path
    end
    if kind == "external" or (kind == "lua" or kind == "applet") and path then
      if a.jobtail then S.tail = true end
      return R.exec(S, argv, nil, true, {kind, impl, path, check = true, fallback = fc and true or nil})
    end
    -- (not found: command_not_found_handle, when there is one, runs for it, bash)
    if not kind and S.funcs.command_not_found_handle then
      stdpath()
      local ok, r = pcall(R.exec, S, argv, nil, "util")
      back()
      if not ok then
        error(r, 0)
      end
      return r
    end
    if not kind then
      say(S, (find(argv[1], "[%c\127]") and X.quote(argv[1]) or argv[1]) .. ": command not found")
      return 127
    end
  end
  -- below command, a syntax error of eval does not end a posix-mode shell (command eval 'eval ")"'); other errors do
  S.incmd = (S.incmd or 0) + 1
  -- (traced once, as command's own)
  S.xtdone = true
  if a.jobtail then S.tail = true end
  local ok, r = pcall(R.exec, S, argv, nil, lookup)
  S.incmd = S.incmd - 1
  if not ok then
    error(r, 0)
  end
  return r
end
BB.builtin = function(S, a)
  if a[2] == "--" then
    a = cmdfrom(a, 2)
    -- (a copy: argv is ours; its first word is not looked at)
  elseif a[2] and match(a[2], "^%-.") then
    say(S, "builtin: " .. sub(a[2], 1, 2) .. ": invalid option")
    vp.write(2, "builtin: usage: builtin [shell-builtin [arg ...]]\n")
    return 2
  end
  if not a[2] then
    return 0
  end
  -- a builtin disabled by enable -n is not one (bash as built by default; a build with DISABLED_BUILTINS runs it)
  local f = not (S.bdisabled and S.bdisabled[a[2]]) and (BB[a[2]] or B[a[2]])
  if not f then
    say(S, "builtin: " .. a[2] .. ": not a shell builtin")
    return 1
  end
  -- (eval or . reached so: set -e holds in what they run even when tested: evalee, bash)
  if a[2] == "eval" or a[2] == "." or a[2] == "source" then
    S.evalee = S.depth
  end
  return R.exec(S, cmdfrom(a, 2), nil, true, {"builtin", f})
  -- authorized as that builtin
end
-- unalias [-a] name ...: no name (nor -a) is a usage error
BB.unalias = function(S, a)
  local i, all = 2, false
  while a[i] and match(a[i], "^%-.") do
    if a[i] == "--" then
      i = i + 1
      break
    end
    for c in sub(a[i], 2):gmatch(".") do
      if c == "a" then
        all = true
      else
        say(S, "unalias: -" .. c .. ": invalid option")
        vp.write(2, "unalias: usage: unalias [-a] name [name ...]\n")
        return 2
      end
    end
    i = i + 1
  end
  if all then
    return B.unalias(S, {"unalias", "-a"})
  end
  if not a[i] then
    vp.write(2, "unalias: usage: unalias [-a] name [name ...]\n")
    return 2
  end
  return B.unalias(S, {"unalias", "--", table.unpack(a, i)})
end
-- getopts with a name that is no identifier: the options are still taken (OPTIND, OPTARG), then the name refused
BB.getopts = function(S, a)
  -- its own options: none (-- may stand before the optstring)
  if a[2] == "--" then
    a = {a[1], table.unpack(a, 3)}
  elseif a[2] and match(a[2], "^%-.") and a[2] ~= "--help" then
    say(S, "getopts: " .. sub(a[2], 1, 2) .. ": invalid option")
    vp.write(2, "getopts: usage: getopts optstring name [arg ...]\n")
    return 2
  end
  local n = a[3]
  if n and not isname(n) then
    local b = {"getopts", a[2], "_dsh_getopts_"}
    for k = 4, #a do
      b[#b + 1] = a[k]
    end
    local had = S.vars._dsh_getopts_
    S.vars._dsh_getopts_ = nil
    pcall(B.getopts, S, b)
    S.vars._dsh_getopts_ = had
    say(S, "getopts: `" .. n .. "': not a valid identifier")
    return 1
  end
  return B.getopts(S, a)
end
BB.caller = function(S, a)
  local s = S.fstack or {}
  -- (bash -c, a script on standard input: no frame, whatever the operand)
  if #s == 0 and S.nofile then
    return 1
  end
  local use = "caller: usage: caller [expr]\n"
  local i = a[2] == "--" and 3 or 2
  local x = a[i]
  if i == 2 and x and match(x, "^%-.") then
    say(S, "caller: " .. sub(x, 1, 2) .. ": invalid option")
    vp.write(2, use)
    return 2
  end
  local n = x and match(x, "^%s*[-+]?%d+%s*$") and tointeger(tonumber(x))
  if x and not n then
    say(S, "caller: " .. x .. ": invalid number")
    vp.write(2, use)
    return 2
  end
  local fnames = X.DYNA.FUNCNAME(S, true)
  local srcs = X.DYNA.BASH_SOURCE(S)
  local lines = X.DYNA.BASH_LINENO(S)
  if not n then
    -- (bash -c: nothing)
    if #s == 0 then
      if S.nofile then
        return 1
      end
      out("0 NULL\n")
      return 0
    end
    out(lines[1] .. " " .. (srcs[2] or "NULL") .. "\n")
    return 0
  end
  if n < 0 or n >= #lines - 1 then
    return 1
  end
  out(lines[n + 1] .. " " .. (fnames[n + 2] or "main") .. " " .. (srcs[n + 2] or "") .. "\n")
  return 0
end

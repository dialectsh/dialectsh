-- SPDX-License-Identifier: MIT
-- rt/builtins.lua: the special builtins (: true false eval . break continue return exit exec), cd, pwd, echo,
-- printf, export, readonly, local, unset, shift and set, with R.stoppedjobs, R.bslash and R.quote. lib/runtime.lua
-- loads it at start, where this code was, so every state has these builtins.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local B = R.builtin
local say, throw = R.say, R.throw
-- builtins -----------------------------------------------------------------------
B[":"] = function() return 0 end
B["true"] = B[":"]
B["false"] = function() return 1 end
-- xcrashb [segv|abort]: a builtin that crashes, for the crash report's test (t/crash.sh); DSH_TESTAPPLETS=1 builds only
if vp.xcrash then B.xcrashb = function(S, a) return vp.xcrash(a[2]) end end
-- ($? in the text: the status before eval)
B.eval = function(S, a)
  if a[2] == "--" then table.remove(a, 2) end
  if #a == 1 then return 0 end
  -- (a syntax error in the text is the special builtin's error: command eval goes on after it)
  local ok, n = pcall(R.eval, S, concat(a, " ", 2))
  if not ok then
    if type(n) == "table" and n.syn then n.err = true end
    error(n, 0)
  end
  if n == 0 then S.st = 0 end
  return S.st
end
B["."] = function(S, a)
  if a[2] == "--" then table.remove(a, 2) end
  local p = a[2]
  if not p then
    say(S, ".: filename argument required")
    return 2
  end
  if not p:find("/") then
    local hit
    for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
      local f = d == "" and p or d .. "/" .. p
      local fs = vp.access(f, "r") and vp.stat(f)
      if fs and fs.type == "f" then
        hit = f
        break
      end
    end
    -- Only the source extension falls back to the current directory.
    if not hit and a[1] == "source" and S.dialect == "sh" then
      if not S.opts.posix and vp.access(p, "r") and (vp.stat(p) or {}).type == "f" then
        hit = p
      else
        say(S, "source: " .. p .. ": not found")
        return 127
      end
    end
    if not hit then R.die(S, ".: " .. p .. ": not found", 2) end
    p = hit
  end
  local ds = vp.stat(p)
  if ds and ds.type == "d" then
    S.st = 0
    return 0
  end
  -- (a directory: nothing read, as dash)
  local t, e, _, no = R.source(S, p)
  if not t then
    say(S, p .. ": " .. tostring(e))
    if a[1] == "source" and S.dialect == "sh" then return no == 2 and 127 or 1 end
    error({k = "exit", n = 2, err = true}, 0)
  end
  local l = S.loops
  local saved = a[3] and S.pos
  if saved then S.pos = table.move(a, 3, #a, 1, {}) end
  local ok, er = pcall(R.eval, S, t, nil, p)
  S.loops = l
  if saved then S.pos = saved end
  if ok and er == 0 then S.st = 0 end
  if not ok then
    if type(er) == "table" and er.k == "ret" then
      S.st = er.n
      return er.n
    end
    error(er, 0)
  end
  return S.st
end
local function nn(S, a, d, limit)
  local x = a and math.tointeger(tonumber(a))
  if a and (not x or x < 0 or (limit and x > limit) or not a:match("^%d+$")) then
    say(S, "Illegal number: " .. a)
    error({k = "exit", n = 2, err = true}, 0)
  end
  return x or d
end
B["break"] = function(S, a)
  local n = nn(S, a[2], 1)
  if n < 1 then R.die(S, "break: Illegal number: " .. a[2], 2) end
  if (S.loops or 0) > 0 then
    S.st = 0
    throw("break", n)
  end
  if S.bash then say(S, "break: only meaningful in a `for', `while', or `until' loop") end
  return 0
end
B["continue"] = function(S, a)
  local n = nn(S, a[2], 1)
  if n < 1 then R.die(S, "continue: Illegal number: " .. a[2], 2) end
  if (S.loops or 0) > 0 then
    S.st = 0
    throw("cont", n)
  end
  if S.bash then say(S, "continue: only meaningful in a `for', `while', or `until' loop") end
  return 0
end
-- (return or exit with no number in a trap's own commands: the status before the trap)
B["return"] = function(S, a)
  local ts = S.trapst
  -- Preserve the function status within sh. Only process exit truncates it.
  local n = nn(S, a[2], ts and ts[2] == S.depth and ts[1] or S.st, S.dialect == "sh" and 2147483647)
  throw("ret", S.dialect == "sh" and n or (n & 255))
end
-- an interactive shell's exit (or end of input) with a job stopped: said once, and the shell goes on; the exit that
-- follows it (the next command, as bash's and dash's) ends the shell. S.jobwarn: 2 when said, 1 for the next command
-- (pre: written before the message, bash's "exit"; eof: bash's end of input, which ends the shell only right after
-- the exit or end of input that was said no to, not a command later)
function R.stoppedjobs(S, pre, eof)
  if (S.jobwarn and not (eof and S.jobwarn == 1)) or S.sub or (S.subdepth or 0) > 0 or not S.jobs then
    return false
  end
  for _, j in ipairs(S.jobs) do
    if not j.st and vp.stopped(j.id) then
      S.jobwarn = 2
      vp.write(2, (pre or "") .. (S.bash and "There are stopped jobs.\n" or "You have stopped jobs.\n"))
      return true
    end
  end
  return false
end
function R.jobwarnstep(S) S.jobwarn = S.jobwarn == 2 and 1 or nil end
B.exit = function(S, a)
  -- A signal received before exit can still be queued for delivery to
  -- this strand. Give its trap the same chance to run as in bash.
  if S.dialect == "sh" and not S.intrap and not S.trapping then
    vp.settle()
    R.checksig(S)
  end
  local ts = S.trapst
  if S.prompt and S.dialect == "sh" and R.stoppedjobs(S) then return 0 end
  throw("exit", nn(S, a[2], S.intrap or ts and ts[2] == S.depth and ts[1] or S.st) & 255)
end
-- exec CMD: the main shell becomes CMD when it can (vp.execve: no other strand live); else CMD runs and the shell
-- ends with its status. bash: -a NAME (argv[0]), -c (empty environment), -l (argv[0] with a leading dash)
B.exec = function(S, a)
  local i, o = 2, {}
  -- (bash: grouped options and -a's name attached or not, as getopt reads them)
  if S.bash then
    local opts, j = R.bx.getopt(S, a, 2, "a:cl", "exec [-cl] [-a name] [command [argument ...]] [redirection ...]")
    if not opts then
      S.pfatal = true
      return j
    end
    for _, p in ipairs(opts) do
      if p[1] == "a" then
        o.a = p[2]
      elseif p[1] == "c" then
        o.c = true
      else
        o.l = true
      end
    end
    i = j
  elseif a[i] == "--" then
    i = i + 1
  end
  if not a[i] then return 0 end
  local n = table.move(a, i, #a, 1, {})
  if o.a or o.l then o.a0 = (o.l and "-" or "") .. (o.a or n[1]) end
  S.execopt = o
  local xs
  if o.c then
    xs = {}
    for k, v in pairs(S.vars) do
      if v.x then xs[k] = v end
      v.x = nil
    end
    xs[0] = {S.fenv, S.fexp, S.inhunder, S.envraw}
    S.fenv = nil
    S.fexp = nil
    S.inhunder = nil
    S.envraw = nil
  end
  -- (the command was traced as exec's words: not again)
  S.execreal = true
  -- (does the shell go on when it fails?)
  S.execreturns = S.bash and (S.shopt.execfail and (S.subdepth or 0) == 0 and not S.sub or S.inter) or nil
  S.wsig = nil
  S.execmiss = nil
  if S.bash then S.xtdone = true end
  local ok, st = pcall(R.exec, S, n, nil, "exec")
  S.execreal = nil
  S.execopt = nil
  local returns = S.execreturns
  S.execreturns = nil
  if not ok then error(st, 0) end
  local miss = S.execmiss
  S.execmiss = nil
  if miss then vp.became(false) end
  if miss and xs then
    for _, v in pairs(xs) do
      if v.x == nil and v ~= xs[0] then v.x = true end
    end
    S.fenv, S.fexp, S.inhunder, S.envraw = xs[0][1], xs[0][2], xs[0][3], xs[0][4]
  end
  if miss and S.bash then
    if returns then
      S.execback = true
      return st
    end
    if miss == "nf" then
      if S.traps[0] and S.traps[0] ~= "" and not S.intrap then
        R.exitundo(S)
        S.st = st
        st = R.runexit(S)
      end
      error({k = "exit", n = st, exec = true}, 0)
    end
  end
  -- (execfail: the shell goes on; a name not found ends it as a shell ends, its EXIT trap
  -- run; a file that would not run ends it with no trap, as when the exec was tried)
  if S.bash or not miss then S.traps[0] = nil end
  -- relayed: dies of what the command died of, as the command itself would
  if S.wsig and S.wsig > 0 and st == 128 + S.wsig then error({k = "sig", n = S.wsig}, 0) end
  -- (exec: the shell is the command now; nothing of its own follows, time's report neither)
  error({k = "exit", n = st, exec = true}, 0)
end
-- bash names a directory with control characters in $'...' form
local function cdq(d)
  if R.bx.needc(d) then return R.bx.quote(d) end
  return d
end
-- (bash: a CDPATH candidate is looked at by its logical name, its .. taken off the text, unless -P)
local function cdlog(S, c, phys)
  if S.bash and not phys and c:sub(1, 1) == "/" then
    local o = {}
    for x in c:gmatch("[^/]+") do
      if x == ".." then
        o[#o] = nil
      elseif x ~= "." then
        o[#o + 1] = x
      end
    end
    return "/" .. table.concat(o, "/")
  end
  return c
end
-- (bash: what comes before a .. in it is a directory, as cd's own walk wants)
local function cdprefok(c)
  local o = {}
  for x in c:gmatch("[^/]+") do
    if x == ".." then
      if #o > 0 then
        local st = vp.stat("/" .. concat(o, "/"))
        if not st or st.type ~= "d" then return false end
      end
      o[#o] = nil
    elseif x ~= "." then
      o[#o + 1] = x
    end
  end
  return true
end
local function cddir(S, p) return (vp.stat(p) or {}).type == "d" and (not S.bash or vp.access(p, "x")) end
-- (what is missing under a path: a file where a directory should be is "Not a directory")
local function cdmiss(p)
  local q = ""
  for x in p:gmatch("[^/]+") do
    q = q .. "/" .. x
    local st = vp.stat(q)
    if not st then return "No such file or directory" end
    if st.type ~= "d" then return "Not a directory" end
  end
  return "No such file or directory"
end
B.cd = function(S, a, who)
  local phys, requirecwd = false, S.cde
  local i = 2
  while a[i] and a[i]:match("^%-[LPe]+$") do
    for option in a[i]:sub(2):gmatch(".") do
      if option == "e" then
        requirecwd = true
      else
        phys = option == "P"
      end
    end
    i = i + 1
  end
  if a[i] == "--" then i = i + 1 end
  if a[i + 1] then
    say(S, (who or "cd") .. ": too many arguments")
    return S.bash and 1 or 2
  end
  local d, sh = a[i], false
  if not d then
    d = R.get(S, "HOME")
    if not d then
      say(S, (who or "cd") .. ": HOME not set")
      return S.bash and 1 or 2
    end
  elseif d == "-" then
    d = R.get(S, "OLDPWD")
    if not d then
      say(S, (who or "cd") .. ": OLDPWD not set")
      return S.bash and 1 or 2
    end
    sh = not S.zsh and (S.bash and d or true)
  end
  -- (CDPATH: an empty entry is the working directory, and a directory found there is not printed)
  -- (bash: a directory there it cannot enter is passed over for the next)
  if d:sub(1, 1) ~= "/" and not d:match("^%.%.?/") and d ~= "." and d ~= ".." then
    local cp = R.get(S, "CDPATH")
    if S.zsh and cp then
      local entries = ":" .. cp .. ":"
      if not entries:find(":.:", 1, true) and not entries:find("::", 1, true) then cp = ":" .. cp end
    end
    if cp then
      for p in (cp .. ":"):gmatch("([^:]*):") do
        if p == "" then
          if (vp.stat(d) or {}).type == "d" then break end
        else
          p = R.tildep(S, p)
          local c = (p:sub(-1) == "/" and p or p .. "/") .. d
          local lc = cdlog(S, c, phys)
          -- (one whose logical name fails is gone into by the path as written, if that is a directory, bash; what is
          -- shown
          -- is the directory then entered, under -P the name it was found by)
          if cddir(S, lc) and (lc == c or cdprefok(c)) or S.bash and not S.opts.posix and lc ~= c and cddir(S, c) then
            d = c
            sh = not S.zsh and (phys and S.bash and lc or true)
            break
          end
        end
      end
    end
  end
  -- (bash: from a directory it no longer knows, gone from under it, a relative cd is told so; PWD is the name as
  -- given; ours then knows the directory by getcwd again, where bash keeps that name)
  if S.bash and not S.cwd and not vp.getcwd() then
    if d:sub(1, 1) == "/" then
      vp.write(
        2,
        "chdir: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n"
      )
    else
      local ok, e = vp.chdir(d)
      if not ok then
        say(S, (who or "cd") .. ": " .. cdq(d) .. ": " .. (e or "No such file or directory"))
        return 1
      end
      vp.write(
        2,
        "chdir: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n"
      )
      R.set(S, "OLDPWD", R.get(S, "PWD") or "")
      R.set(S, "PWD", d)
      return 0
    end
  end
  local old = S.cwd or vp.getcwd()
  local t = d
  local n0 = 0
  if t:sub(1, 1) ~= "/" then
    if old then
      for _ in old:gmatch("[^/]+") do n0 = n0 + 1 end
      t = (old:sub(-1) == "/" and old or old .. "/") .. t
    else
      -- A removed directory can still have a reachable parent.
      phys = true
    end
  end
  local raw = t
  -- bash: what comes before a .. must be a directory (nonexistent/.. does not cancel out); what $PWD gave is not looked
  -- at
  local physfb
  local o, fa = {}, {}
  for c in t:gmatch("[^/]+") do
    if c == ".." then
      if S.bash and not phys and #o > 0 and fa[#o] then
        local st = vp.stat("/" .. concat(o, "/"))
        if not st or st.type ~= "d" then
          -- (not in posix mode: the path as written is gone into then, the system's walk, and its failure is the one
          -- told)
          if not S.opts.posix then
            physfb = true
            break
          end
          say(S, (who or "cd") .. ": " .. cdq(d) .. ": " .. (st and "Not a directory" or cdmiss("/" .. concat(o, "/"))))
          return 1
        end
      end
      fa[#o] = nil
      o[#o] = nil
    elseif c ~= "." then
      o[#o + 1] = c
      fa[#o] = n0 <= 0 or nil
    end
    n0 = n0 - 1
  end
  t = "/" .. concat(o, "/")
  if physfb then t = raw end
  if S.bash and (raw:match("^//[^/]") or raw == "//") then t = "/" .. t end
  -- (bash: a leading // stays: POSIX leaves it to the system)
  -- a path too long for the system is gone into relative to where we are (the logical name is kept)
  -- Resolve -P from the open working directory even if its logical name now points elsewhere.
  -- (bash: a logical name with .. that is not there: the path as written, PWD then its physical name)
  local ok, e, no = vp.chdir(phys and d or t)
  if ok and physfb then t = vp.getcwd() or t end
  -- A rename can leave the logical base missing while the working directory is still open.
  if not ok and no == 2 and S.bash and not S.opts.posix and not phys and d:sub(1, 1) ~= "/" and old and not vp.stat(old) then
    if vp.chdir(d) then
      ok = true
      t = vp.getcwd() or t
    end
  end
  if not ok and S.bash and not phys and not S.opts.posix and (raw:find("/%.%./") or raw:find("/%.%.$"))
        and vp.chdir(raw) then
    ok = true
    t = vp.getcwd() or t
  end
  if not ok and not phys and no == 36 and d:sub(1, 1) ~= "/" then ok, e = vp.chdir(d) end
  if not ok then
    if S.bash then
      say(S, (who or "cd") .. ": " .. cdq(d) .. ": " .. (e or "No such file or directory"))
      return 1
    end
    say(S, (who or "cd") .. ": can't cd to " .. d)
    return 2
  end
  -- -P: the physical name; when it cannot be had (a path past PATH_MAX), the logical one stays, and with -e (bash) cd
  -- fails
  local st = 0
  if phys then
    local g = vp.getcwd()
    if g then
      t = g
    elseif not old and d:sub(1, 1) ~= "/" then
      t = nil
    elseif requirecwd then
      st = 1
    end
  end
  if S.bash then
    -- (bash: with PWD unset, OLDPWD is left with no value, its attributes kept; a readonly one is told and fails cd,
    -- which has gone there all the same; what -/CDPATH show is shown first)
    old = R.get(S, "PWD")
    S.cwd = t
    local function bset(n, v)
      local ok, e = pcall(R.set, S, n, v)
      if not ok then
        if type(e) == "table" and e.ro then
          st = 1
        else
          error(e, 0)
        end
      end
    end
    if old then
      bset("OLDPWD", old)
    else
      local r = S.vars.OLDPWD
      if r then
        if r.ro then
          say(S, "OLDPWD: readonly variable")
          st = 1
        else
          r.v = nil
        end
      else
        S.vars.OLDPWD = {x = S.opts.allexport or nil}
      end
    end
    if sh then R.out((type(sh) == "string" and sh or t) .. "\n") end
    bset("PWD", t)
    return st
  end
  if old then
    R.set(S, "OLDPWD", old)
    S.vars.OLDPWD.x = true
  else
    S.vars.OLDPWD = nil
  end
  -- (bash shows the name it went by: OLDPWD as it was, a CDPATH directory without its .., not the physical one)
  S.cwd = t
  -- A search that crossed a relative directory can have a new winner
  -- after cd, even if the cached executable was an absolute path.
  local cache = S.owncache
  if cache and cache.relative then
    for name, entry in pairs(cache.t) do
      if entry.relative then cache.t[name] = nil end
    end
    cache.relative = nil
  end
  R.set(S, "PWD", t)
  if sh and t then
    -- In interactive sh the destination is a courtesy announcement.
    -- Losing it must not make a successful directory change look undone.
    if S.inter and S.dialect == "sh" then
      vp.write(1, t .. "\n")
    else
      R.out(t .. "\n")
    end
  end
  return st
end
B.pwd = function(S, a)
  local d = a[2] == "-P" and vp.getcwd() or S.cwd or vp.getcwd()
  if not d then
    vp.write(
      2,
      "pwd: error retrieving current directory: getcwd: cannot access parent directories: No such file or directory\n"
    )
    return 1
  end
  R.out(d .. "\n")
  return 0
end
B.echo = function(S, a)
  -- In explicit POSIX mode keep the traditional -n form and pass other
  -- arguments through literally, including -e and backslashes.
  local literal = S.dialect == "sh" and S.opts.posix
  local i, n, escapes, extended = 2, false, not literal, false
  if literal and a[2] == "-n" then i, n = 3, true end
  while not literal and a[i] and a[i]:match("^%-[neE]+$") do
    for flag in a[i]:sub(2):gmatch(".") do
      if flag == "n" then
        n = true
      else
        escapes = flag == "e"
        extended = escapes
      end
    end
    i = i + 1
  end
  local t = concat(a, " ", i)
  if escapes and t:find("\\", 1, true) then
    local stop
    t, stop = R.bslash(t, extended and "echo" or "plain")
    if stop then n = true end
  end
  local ok, e, no = vp.write(1, n and t or t .. "\n")
  -- a failed write is told (dash: "echo: I/O error"), a closed pipe is not unless PIPE is ignored or trapped
  if not ok and not S.bash and R.wtold(S, no) then say(S, "echo: write error: " .. tostring(e)) end
  return ok and 0 or 1
end
local bs = {a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v", ["\\"] = "\\"}
local function codepoint(n)
  if n < 0 or n > 0x10ffff or n >= 0xd800 and n <= 0xdfff then n = 0xfffd end
  return utf8.char(n)
end
function R.bslash(t, mode)
  local stop
  local o, i = {}, 1
  while i <= #t do
    local c = t:sub(i, i)
    if c ~= "\\" then
      o[#o + 1] = c
      i = i + 1
    else
      local d = t:sub(i + 1, i + 1)
      if bs[d] then
        o[#o + 1] = bs[d]
        i = i + 2
      elseif (mode == "echo" or mode == "print" or mode == "printf") and d == "e" then
        o[#o + 1] = "\27"
        i = i + 2
      elseif (mode == "echo" or mode == "print") and d == "x" and t:match("^%x", i + 2) then
        local hex = t:match("^%x%x?", i + 2)
        o[#o + 1] = string.char(tonumber(hex, 16))
        i = i + 2 + #hex
      elseif mode == "print" and (d == "u" or d == "U") and t:match("^%x", i + 2) then
        local hex = t:sub(i + 2, i + (d == "u" and 5 or 9)):match("^%x+")
        o[#o + 1] = codepoint(tonumber(hex, 16))
        i = i + 2 + #hex
      elseif d == "c" then
        if mode ~= "print" then return concat(o), true end
        i = i + 2
        stop = true
      elseif d == "0" then
        local n = t:match("^[0-7]?[0-7]?[0-7]?", i + 2)
        o[#o + 1] = string.char((tonumber(n, 8) or 0) & 255)
        i = i + 2 + #n
      elseif mode == "printf" and d:match("[0-7]") then
        local n = t:match("^[0-7][0-7]?[0-7]?", i + 1)
        o[#o + 1] = string.char(tonumber(n, 8) & 255)
        i = i + 1 + #n
      else
        o[#o + 1] = "\\"
        i = i + 1
      end
    end
  end
  return concat(o), stop
end

-- Korn shell print. Unlike echo, -r passes its arguments literally and
-- backslash-c suppresses only the final newline.
function R.shprint(S, a)
  local i, raw, newline, fd, codes = 2, false, true, 1, false
  while a[i] and a[i]:match("^%-.") do
    local opts = a[i]
    i = i + 1
    if opts == "--" then break end
    for j = 2, #opts do
      local c = opts:sub(j, j)
      if c == "n" then
        newline = false
      elseif c == "A" then
        codes = true
      elseif c == "r" then
        raw = true
      elseif c == "u" then
        local dest = opts:sub(j + 1)
        if dest == "" then
          dest = a[i]
          i = i + 1
        end
        fd = dest and dest:match("^%d+$") and tonumber(dest)
        if not fd or fd >= 512 then
          say(S, "print: invalid file descriptor")
          return 2
        end
        break
      else
        say(S, "print: invalid option -" .. c)
        return 2
      end
    end
  end
  local text
  if codes then
    local bytes, mb = {}, R.bx.ismb(S)
    for j = i, #a do
      local arg = a[j]
      local n
      if arg:match("^[+-]?%d+$") or arg:match("^[+-]?0[xX]%x+$") or arg:match("^[+-]?%d+#[%w@_]+$") then
        n = R.arith(S, arg, 0, true)
      end
      if not n then
        say(S, "print: invalid character code: " .. arg)
        return 2
      end
      bytes[#bytes + 1] = mb and codepoint(n) or string.char(n & 255)
    end
    text = concat(bytes)
  else
    text = concat(a, " ", i)
  end
  if not codes and not raw and text:find("\\", 1, true) then
    local stop
    text, stop = R.bslash(text, "print")
    if stop then newline = false end
  end
  local ok, e, no = vp.write(fd, newline and text .. "\n" or text)
  if not ok and R.wtold(S, no) then say(S, "print: write error: " .. tostring(e)) end
  return ok and 0 or 1
end
B.printf = function(S, a)
  local f = a[2]
  if f == "--" then
    table.remove(a, 2)
    f = a[2]
  end
  if not f then
    say(S, "printf: usage")
    return 2
  end
  local ai, st = 3, 0
  local out = {}
  local stop = false
  -- an integer operand as strtoimax reads it (base 0): what a bad one starts with is used, and printf fails (08: 0).
  -- uns: %u %o %x %X, which take up to 2^64-1 (the integer wraps, and is written as unsigned)
  local function num(x, uns)
    if x == nil then return 0 end
    if x:match("^['\"]") then return x:byte(2) or 0 end
    local v = x:match("^%s*([-+]?0[xX]%x+)$") or x:match("^%s*([-+]?%d+)$")
    local r
    if v and v:match("^[-+]?0%d+$") and v:match("[89]") then v = nil end
    -- Check the magnitude before decimal conversion can round or hex and octal can wrap.
    if v and not uns and #v >= 18 then
      local neg = v:sub(1, 1) == "-"
      local digits = v:gsub("^[-+]", "")
      local bound = "9223372036854775808"
      if digits:match("^0[xX]") then
        digits = digits:sub(3)
        bound = "8000000000000000"
      elseif digits:sub(1, 1) == "0" then
        bound = "1000000000000000000000"
      end
      digits = digits:gsub("^0+", "")
      if #digits > #bound or #digits == #bound and (digits > bound or digits == bound and not neg) then
        say(S, "printf: " .. x .. ": Numerical result out of range")
        st = 1
        return neg and math.mininteger or math.maxinteger
      end
    end
    if v then
      if v:match("^[-+]?0[0-7]+$") then
        r = tonumber(v, 8)
      elseif uns and #v >= 19 and v:match("^[-+]?%d+$") then
        local d = v:gsub("^[-+]", "")
        if #d < 20 or #d == 20 and d <= "18446744073709551615" then
          r = 0
          for k = 1, #d do r = r * 10 + (d:byte(k) - 48) end
          if v:sub(1, 1) == "-" then r = -r end
        else
          say(S, "printf: " .. x .. ": Numerical result out of range")
          st = 1
          r = -1
        end
      else
        r = math.tointeger(tonumber(v))
        r = r or (v:sub(1, 1) == "-" and math.mininteger or math.maxinteger)
      end
    end
    if not r then
      local p = x:match("^%s*([-+]?0[xX]%x+)") or x:match("^%s*([-+]?0[0-7]*)") or x:match("^%s*([-+]?%d+)")
      say(S, "printf: " .. x .. (p and ": not completely converted" or ": expected numeric value"))
      st = 1
      r = p and (p:match("^[-+]?0[0-7]+$") and tonumber(p, 8) or math.tointeger(tonumber(p))) or 0
    end
    return r
  end
  -- a floating operand: a character constant ('A: 65), nan and inf, or a number; a bad one as num
  local function fnum(x)
    if x == nil or x == "" then return 0 end
    if x:match("^['\"]") then return x:byte(2) or 0 end
    local t = x:match("^%s*(.-)$")
    local sg, w = t:match("^([-+]?)(%a+)$")
    if w then
      w = w:lower()
      if w == "nan" then
        local n = math.abs(0 / 0)
        return sg == "-" and -n or n
      elseif w == "inf" or w == "infinity" then
        return sg == "-" and -math.huge or math.huge
      end
    end
    local r = tonumber(t)
    if r then return r end
    -- (%f[%D]: the digits before the point are taken whole, or a long line of them is cut into two at every place)
    local p = t:match("^[-+]?%d+%f[%D]%.?%d*[eE][-+]?%d+") or t:match("^[-+]?%.%d+[eE][-+]?%d+") or t:match("^[-+]?%d*%.?%d*")
    local v = p and tonumber(p)
    say(S, "printf: " .. x .. (v and ": not completely converted" or ": expected numeric value"))
    st = 1
    return v or 0
  end
  repeat
    local used = false
    local i = 1
    while i <= #f and not stop do
      local c = f:sub(i, i)
      if c == "\\" then
        local oct = f:match("^\\([0-7][0-7]?[0-7]?)", i)
        local hex = f:match("^\\x(%x%x?)", i)
        if hex then
          out[#out + 1] = string.char(tonumber(hex, 16))
          i = i + 2 + #hex
        elseif oct then
          out[#out + 1] = string.char(tonumber(oct, 8) & 255)
          i = i + 1 + #oct
        else
          local d = f:sub(i + 1, i + 1)
          out[#out + 1] = bs[d] or (d == "e" and "\27") or (d == '"' and '"') or (d == "'" and "'") or ("\\" .. d)
          i = i + 2
        end
      elseif c ~= "%" then
        local s = f:match("^[^%%\\]+", i)
        out[#out + 1] = s
        i = i + #s
      else
        local fl, w, p, cv = f:match("^%%([-+ #0]*)([%d%*]*)(%.?[%d%*]*)(.)", i)
        if not cv then
          say(S, "printf: bad format")
          return 2
        end
        local len = 1 + #fl + #w + #p + 1
        if cv == "%" then
          out[#out + 1] = "%"
        else
          used = true
          if w == "*" then
            w = tostring(num(a[ai]))
            ai = ai + 1
            if w:sub(1, 1) == "-" then
              fl = fl .. "-"
              w = w:sub(2)
            end
          end
          if p == ".*" then
            p = "." .. num(a[ai])
            ai = ai + 1
          end
          -- (a width or precision past INT_MAX: C's printf fails with EOVERFLOW, and bash says so; it was a Lua error)
          if (tonumber(w) or 0) > 2147483647 or (tonumber(p:sub(2)) or 0) > 2147483647 then
            say(S, "printf: Value too large for defined data type")
            st, stop = 1, true
            break
          end
          local x = a[ai]
          ai = ai + 1
          if cv == "s" or cv == "b" or cv == "c" then
            x = x or ""
            if cv == "b" then
              x, stop = R.bslash(x, "printf")
            elseif cv == "c" then
              x = x ~= "" and x:sub(1, 1) or "\0"
            end
            if cv ~= "c" and p ~= "" then x = x:sub(1, tonumber(p:sub(2)) or 0) end
            local wn = tonumber(w) or 0
            if #x < wn then
              x = fl:find("-", 1, true) and x .. (" "):rep(wn - #x) or (" "):rep(wn - #x) .. x
            end
            out[#out + 1] = x
          elseif cv:match("[diouxX]") then
            out[#out + 1] = vp.cfmt("%" .. fl .. w .. p .. cv, num(x, cv:match("[ouxX]")))
          elseif cv:match("[eEfFgGaA]") then
            out[#out + 1] = vp.cfmt("%" .. fl .. w .. p .. cv, fnum(x))
          else
            say(S, "printf: %" .. cv .. ": invalid directive")
            return 2
          end
        end
        i = i + len
      end
    end
  until stop or not used or ai > #a
  local ok, e, no = vp.write(1, concat(out))
  if ok then return st end
  if not S.bash and R.wtold(S, no) then say(S, "printf: write error: " .. tostring(e)) end
  return 1
end
B.export = function(S, a)
  if a[2] == "-p" then
    local k = {}
    for n, v in pairs(S.vars) do
      if v.x then k[#k + 1] = n end
    end
    table.sort(k)
    for _, n in ipairs(k) do
      R.out("export " .. n .. (S.vars[n].v and "=" .. R.quote(S.vars[n].v) or "") .. "\n")
    end
    return 0
  end
  local remove = a[2] == "-n"
  for i = remove and 3 or 2, #a do
    local n, v = a[i]:match("^([%a_][%w_]*)=(.*)$")
    if n then
      R.set(S, n, v)
    else
      n = a[i]
      if n ~= "--" and not n:match("^[%a_][%w_]*$") then
        say(S, "export: " .. n .. ": bad variable name")
        error({k = "exit", n = 2, err = true}, 0)
      end
    end
    if remove then
      if S.vars[n] then S.vars[n].x = nil end
    elseif n ~= "--" then
      S.vars[n] = S.vars[n] or {}
      S.vars[n].x = true
    end
  end
  return 0
end
B.readonly = function(S, a)
  if a[2] == "-p" or not a[2] then
    local k = {}
    for n, v in pairs(S.vars) do
      if v.ro then k[#k + 1] = n end
    end
    table.sort(k)
    for _, n in ipairs(k) do
      R.out("readonly " .. n .. (S.vars[n].v and "=" .. R.quote(S.vars[n].v) or "") .. "\n")
    end
    return 0
  end
  for i = 2, #a do
    local n, v = a[i]:match("^([%a_][%w_]*)=(.*)$")
    if n then
      R.set(S, n, v)
    else
      n = a[i]
      if n == "--" then goto nx end
      if not n:match("^[%a_][%w_]*$") then
        say(S, "readonly: " .. n:match("^[^=]*") .. ": bad variable name")
        error({k = "exit", n = 2, err = true}, 0)
      end
    end
    S.vars[n] = S.vars[n] or {}
    S.vars[n].ro = true
    ::nx::
  end
  return 0
end
B["local"] = function(S, a)
  local fr = S.frames[#S.frames]
  if not fr then
    say(S, "local: not in a function")
    return 1
  end
  for i = a[2] == "--" and 3 or 2, #a do
    local n, v = a[i]:match("^([%a_][%w_]*)=(.*)$")
    n = n or a[i]
    if S.dialect == "sh" and n ~= "-" and not n:match("^[%a_][%w_]*$") then
      R.die(S, "local: " .. n .. ": bad variable name")
    end
    if fr[n] == nil then
      fr[n] = S.vars[n] or false
      local o = S.vars[n]
      S.vars[n] = {x = o and o.x, v = o and o.v, ro = o and o.ro}
    end
    if v then R.set(S, n, v) end
  end
  return 0
end
B.unset = function(S, a)
  local i, m = 2, "v"
  while a[i] and a[i]:match("^%-.") do
    local opt = a[i]
    i = i + 1
    if opt == "--" then break end
    if not opt:match("^%-[fv]+$") then
      say(S, "unset: Illegal option " .. opt:sub(1, 2))
      error({k = "exit", n = 2, err = true}, 0)
    end
    m = opt:sub(-1)
  end
  for j = i, #a do
    local name, sub = a[j]:match("^([%a_][%w_]*)%[(.+)%]$")
    if m == "f" then
      S.funcs[a[j]] = nil
    elseif name and S.dialect == "sh" then
      R.sharrays.unset(S, name, sub)
    else
      if S.dialect == "sh" and not a[j]:match("^[%a_][%w_]*$") then
        R.die(S, "unset: " .. a[j] .. ": bad variable name")
      end
      local v = S.vars[a[j]]
      if v and v.ro then
        say(S, "unset: " .. a[j] .. ": is read only")
        error({k = "exit", n = 2, err = true}, 0)
      end
      -- Removing a function's typeset binding exposes the next enclosing
      -- variable. Ordinary local keeps its scope until the function returns.
      local n = a[j]
      S.vars[n] = nil
      if v and v.typesetlocal then
        for depth = #S.frames, 1, -1 do
          local frame = S.frames[depth]
          if frame[n] ~= nil then
            S.vars[n] = frame[n] or nil
            frame[n] = nil
            break
          end
        end
      end
      if n == "LINENO" and S.dialect == "sh" then
        S.undyn = S.undyn or {}
        S.undyn.LINENO = true
      end
      if n == "PATH" then S.owncache = nil end
    end
  end
  return 0
end
B.shift = function(S, a)
  local n = nn(S, a[2], 1)
  if n > #S.pos then
    say(S, "shift: can't shift that many")
    error({k = "exit", n = 2, err = true}, 0)
  end
  S.pos = table.move(S.pos, n + 1, #S.pos, 1, {})
  return 0
end
local optc = {
  e = "errexit", u = "nounset", f = "noglob", x = "xtrace", n = "noexec", a = "allexport", C = "noclobber",
  E = "errtrace", v = "verbose", b = "notify", m = "monitor", h = "hashall"
}
-- the names set -o takes in sh: dash's and bash's (a bash script run as sh keeps working), and the ones above
local SHOPTN = {}
for n in ("pipefail ignoreeof interactive stdin vi emacs nolog debug posix braceexpand errtrace functrace histexpand history interactive-comments keyword onecmd physical privileged"):gmatch(
      "%S+"
    ) do
  SHOPTN[n] = true
end
for _, v in pairs(optc) do SHOPTN[v] = true end
function R.quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function setargs(S, a, i)
  S.pos = table.move(a, i, #a, 1, {})
  -- The next implicit getopts starts on the new vector. Leave OPTIND
  -- visible until then, and preserve scans over explicit arguments.
  local go = S.dialect == "sh" and S.vars.OPTIND and S.vars.OPTIND.go
  if go and type(go.src) == "table" then go.restart = S.pos end
end
B.set = function(S, a)
  if #a == 1 then
    local k = {}
    for n in pairs(S.vars) do k[#k + 1] = n end
    if S.dialect == "sh" and not S.vars.PIPESTATUS then k[#k + 1] = "PIPESTATUS" end
    table.sort(k)
    for _, n in ipairs(k) do
      -- Escape carriage returns and other terminal controls. Preserve ordinary
      -- quoted newlines in the traditional sh listing.
      local value = S.vars[n] and S.vars[n].v
      if S.dialect == "sh" and (not S.vars[n] or S.vars[n].items) then
        R.sharrays.list(S, n)
      elseif value then
        local quoted = S.dialect == "sh" and value:find("[\1-\8\11-\31\127]") and R.bx.quote(value) or R.quote(value)
        R.out(n .. "=" .. quoted .. "\n")
      end
    end
    return 0
  end
  local i, sortargs = 2, false
  while a[i] do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    elseif x == "-" then
      S.opts.xtrace = nil
      S.opts.verbose = nil
      i = i + 1
      break
    elseif x == "+" then
      i = i + 1
      goto nextoption
    end
    local s, fl = x:match("^([-+])(.+)$")
    if not s then break end
    local on = s == "-"
    for pos, c in fl:gmatch("()(.)") do
      if c == "o" then
        local n = a[i + 1]
        if not n then
          local k = {}
          for name in pairs(SHOPTN) do k[#k + 1] = name end
          if S.opts.utf8 ~= nil then k[#k + 1] = "utf8" end
          table.sort(k)
          for _, v in ipairs(k) do
            R.out(on and string.format("%-16s%s\n", v, S.opts[v] and "on" or "off")
              or ("set " .. (S.opts[v] and "-o " or "+o ") .. v .. "\n"))
          end
        elseif S.dialect == "sh" and n == "utf8" then
          i = i + 1
          S.opts.utf8 = on
        else
          i = i + 1
          if not S.bash and not SHOPTN[n] then
            say(S, "set: Illegal option -o " .. n)
            error({k = "exit", n = 2, err = true}, 0)
          end
          S.opts[n] = on or nil
        end
      elseif c == "s" and S.dialect == "sh" then
        sortargs = on
      elseif c == "A" and S.dialect == "sh" and pos == #fl then
        -- The name ends option parsing. A following -- is optional,
        -- and the values can themselves begin with a dash.
        local start = a[i + 2] == "--" and i + 3 or i + 2
        local values = table.move(a, start, #a, 1, {})
        if sortargs then table.sort(values) end
        R.sharrays.assign(S, a[i + 1], values, false, s .. "A")
        return 0
      elseif c == "U" and S.dialect == "sh" then
        -- An explicit +U must override even a UTF-8 locale. Absence of
        -- the option leaves character handling under LC_CTYPE control.
        S.opts.utf8 = on
      elseif optc[c] then
        S.opts[optc[c]] = on or nil
      else
        say(S, "set: Illegal option -" .. c)
        error({k = "exit", n = 2, err = true}, 0)
      end
    end
    i = i + 1
    ::nextoption::
  end
  if i <= #a or a[i - 1] == "--" then
    setargs(S, a, i)
    if sortargs then table.sort(S.pos) end
  end
  return 0
end

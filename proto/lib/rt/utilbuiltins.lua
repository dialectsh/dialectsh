-- SPDX-License-Identifier: MIT
-- rt/utilbuiltins.lua: the regular builtins umask, read, command, type, alias, unalias, ulimit, hash, times, getopts,
-- test and [, the sh wrapper run without a child, and R.main (a login sh's profiles, then the script or the prompt).
-- lib/runtime.lua loads it at start, where this code was, so every state has these builtins.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local B = R.builtin
local say = R.say
B.let = function(S, a)
  local first = a[2] == "--" and 3 or 2
  if first > #a then
    say(S, "let: expression expected")
    return 1
  end
  local value, err
  for i = first, #a do
    value, err = R.arith(S, a[i], 0, true)
    if err then
      say(S, "let: " .. err)
      return 1
    end
  end
  return value == 0 and 1 or 0
end
B.umask = function(S, a)
  if a[2] == "-S" then
    local m = vp.umask()
    local function p(n)
      local x = 7 & ~(m >> n)
      return ((x & 4) > 0 and "r" or "") .. ((x & 2) > 0 and "w" or "") .. ((x & 1) > 0 and "x" or "")
    end
    R.out("u=" .. p(6) .. ",g=" .. p(3) .. ",o=" .. p(0) .. "\n")
    return 0
  end
  local mode = a[2]
  if S.dialect == "sh" and mode and mode:match("^%-") then
    if mode ~= "--" then
      say(S, "umask: invalid option: " .. mode)
      return 2
    end
    mode = a[3]
  end
  if mode then
    local n = tonumber(mode, 8)
    if not n or mode:match("[89]") then
      local m = (~vp.umask()) & 511
      local m0 = m
      if ("," .. mode .. ","):find(",,", 1, true) then
        say(S, "umask: Illegal mode: " .. mode)
        return 1
      end
      for cl in mode:gmatch("[^,]+") do
        local who, ops = cl:match("^([ugoa]*)([-+=].*)$")
        if not who then
          say(S, "umask: Illegal mode: " .. mode)
          return 2
        end
        if who == "" or who:find("a") then who = "ugo" end
        for op, pm in ops:gmatch("([-+=])([^-+=]*)") do
          local bits = 0
          for c in pm:gmatch(".") do
            local sh = {u = 6, g = 3, o = 0}
            if c == "r" then
              bits = bits | 4
            elseif c == "w" then
              bits = bits | 2
            elseif c == "x" or c == "X" then
              bits = bits | 1
            elseif sh[c] then
              bits = bits | ((m0 >> sh[c]) & 7)
            elseif c ~= "s" and c ~= "t" then
              say(S, "umask: Illegal mode: " .. mode)
              return 2
            end
          end
          for w in who:gmatch(".") do
            local sh = ({u = 6, g = 3, o = 0})[w]
            if op == "+" then
              m = m | (bits << sh)
            elseif op == "-" then
              m = m & ~(bits << sh)
            else
              m = (m & ~(7 << sh)) | (bits << sh)
            end
          end
        end
      end
      n = (~m) & 511
    end
    vp.umask(n)
  else
    R.out(string.format("%04o\n", vp.umask()))
  end
  return 0
end
B.read = function(S, a)
  B.read = R.need("sh_read").read
  return B.read(S, a)
end
-- a shipped utility is the file on PATH it stands in for (spec/01 "Finding a shipped utility on PATH"): type and
-- command -v name that file; with none there, ours is a builtin
local SHRES = {
  ["if"] = 1, ["then"] = 1, ["else"] = 1, ["elif"] = 1, fi = 1, ["do"] = 1, done = 1, case = 1, esac = 1, ["while"] = 1,
  ["until"] = 1, ["for"] = 1, ["{"] = 1, ["}"] = 1, ["!"] = 1, ["in"] = 1
}
local function kindof(S, name, verbose)
  local k, im = R.resolve(S, name)
  if not S.bash and (k == "applet" or k == "lua") then
    local p = R.ownpath(S, name)
    if p then k, im = "external", p end
  end
  if verbose and S.dialect == "sh" and k == "external" and im:sub(1, 2) == "./" and not name:find("/", 1, true) then
    local cwd = S.cwd or vp.getcwd()
    if cwd then im = (cwd == "/" and "" or cwd) .. "/" .. im end
  end
  if not k and not S.bash and SHRES[name] then return "keyword" end
  return k, im
end
local function cmdv(S, o, n)
  local k, im = kindof(S, n, o == "-V")
  if S.aliases and S.aliases[n] then
    R.out(o == "-v" and "alias " .. n .. "=" .. R.quote(S.aliases[n]) .. "\n"
      or n .. " is an alias for " .. S.aliases[n] .. "\n")
    return 0
  end
  if not k then
    if o == "-V" then say(S, n .. ": not found") end
    return S.dialect == "sh" and o == "-v" and 127 or 1
  end
  R.out((o == "-V" and (k == "external" and n .. " is " or "") or "") .. (k == "external" and im or n)
    .. (o == "-V" and k ~= "external"
        and " is a "
          .. (k == "special" and "special shell builtin" or k == "builtin" and "shell builtin"
            or k == "function" and "shell function" or k == "keyword" and "shell keyword" or k)
      or "")
    .. "\n")
  return 0
end
-- Korn whence prints alias text or the resolved command name. A failed
-- lookup ends the search; -p bypasses shell definitions.
function R.shwhence(S, a)
  local i, verbose, path = 2
  while a[i] and a[i]:match("^%-.") do
    local arg = a[i]
    i = i + 1
    if arg == "--" then break end
    if not arg:match("^%-[vp]+$") then
      say(S, "whence: invalid option: " .. arg)
      return 2
    end
    if arg:find("v") then verbose = true end
    if arg:find("p") then path = true end
  end
  if i > #a then return 1 end
  for j = i, #a do
    local name = a[j]
    if path then
      local p = R.which(S, name)
      if not p then return 1 end
      R.out((verbose and name .. " is " or "") .. p .. "\n")
    elseif not verbose and S.aliases and S.aliases[name] then
      R.out(S.aliases[name] .. "\n")
    elseif cmdv(S, verbose and "-V" or "-v", name) ~= 0 then
      return 1
    end
  end
  return 0
end
-- Bypass functions just as command does, but never run a PATH utility.
function R.shbuiltin(S, a)
  local i = a[2] == "--" and 3 or 2
  if not a[i] then return 0 end
  local kind = R.resolve(S, a[i], true)
  if kind ~= "builtin" and kind ~= "special" then
    say(S, "builtin: " .. a[i] .. ": not a shell builtin")
    return 1
  end
  return R.exec(S, table.move(a, i, #a, 1, {}), nil, true)
end
B.command = function(S, a)
  local i, dp, query = 2
  while a[i] and a[i]:match("^%-[pvV]+$") do
    for opt in a[i]:gmatch("[pvV]") do
      if opt == "p" then
        dp = true
      else
        query = "-" .. opt
      end
    end
    i = i + 1
  end
  if a[i] == "--" then i = i + 1 end
  if not a[i] then return 0 end
  -- command -p changes the search path only. The command keeps the caller's variables.
  local lookup = S
  if dp then
    local vars = setmetatable({PATH = {v = "/usr/bin:/bin"}}, {__index = S.vars})
    lookup = setmetatable({vars = vars}, {__index = S})
  end
  if query then
    local st = 0
    for j = i, #a do
      local r = cmdv(lookup, query, a[j])
      if r ~= 0 then st = r end
    end
    return st
  end
  local n = table.move(a, i, #a, 1, {})
  local ok, r = pcall(R.exec, S, n, nil, true, nil, lookup)
  if ok then return r end
  if type(r) == "table" and r.k == "exit" and r.err and R.special[n[1]] then return r.n end
  error(r, 0)
end
B.type = function(S, a)
  local st = 0
  for i = a[2] == "--" and 3 or 2, #a do
    local k, im = kindof(S, a[i], true)
    if S.aliases and S.aliases[a[i]] then
      R.out(a[i] .. " is an alias for " .. S.aliases[a[i]] .. "\n")
    elseif k then
      R.out(a[i] .. " is "
        .. (k == "external" and im
          or "a "
            .. (k == "special" and "special shell builtin"
              or (k == "builtin" or k == "lua" or k == "applet") and "shell builtin"
              or k == "function" and "shell function" or k == "keyword" and "shell keyword" or k))
        .. "\n")
    else
      R.out(a[i] .. ": not found\n")
      st = 127
    end
  end
  return st
end
B.alias = function(S, a)
  S.aliases = S.aliases or {}
  S.aliasgen = (S.aliasgen or 0) + 1
  local st = 0
  local i = 2
  local pf = S.bash and "alias " or ""
  local all = false
  -- (bash: options as getopt takes them: -p, repeated or not; another letter is refused with the usage)
  if S.bash then
    while a[i] and a[i]:sub(1, 1) == "-" and #a[i] > 1 and a[i] ~= "--" do
      local bad = a[i]:match("[^p]", 2)
      if bad then
        say(S, "alias: -" .. bad .. ": invalid option")
        vp.write(2, "alias: usage: alias [-p] [name[=value] ... ]\n")
        return 2
      end
      all = true
      i = i + 1
    end
    if not all and S.opts.posix then pf = "" end
  end
  if a[i] == "--" then i = i + 1 end
  -- (bash in posix mode: no "alias " but with -p)
  -- (bash: a name starting with - after "alias --"; a lone ' as \')
  local function show(n)
    local v = S.aliases[n]
    local q = (S.bash and v == "'") and "\\'" or R.quote(v)
    R.out(pf .. ((S.bash and pf ~= "" and n:sub(1, 1) == "-") and "-- " or "") .. n .. "=" .. q .. "\n")
  end
  -- (bash: by the first character as a signed char, then bytewise: é before B)
  if not a[i] or all then
    local k = {}
    for n in pairs(S.aliases) do k[#k + 1] = n end
    if S.bash then
      local function sg(c)
        c = c or 0
        return c > 127 and c - 256 or c
      end
      table.sort(k, function(x, y)
        local p, q = sg(x:byte(1)), sg(y:byte(1))
        if p ~= q then return p < q end
        for j = 2, math.max(#x, #y) do
          local u, v = x:byte(j) or -1, y:byte(j) or -1
          if u ~= v then return u < v end
        end
        return false
      end)
    else
      table.sort(k)
    end
    for _, n in ipairs(k) do show(n) end
    return 0
  end
  for j = i, #a do
    local n, v = a[j]:match("^([^=]+)=(.*)$")
    if n and S.bash and n:find("[%s;|&()<>'\"`\\%$/]") then
      say(S, "alias: `" .. n .. "': invalid alias name")
      st = 1
    elseif n then
      if S.bash then
        R.bx.aliasdef(S, n, v)
      else
        S.aliases[n] = v
      end
    elseif S.aliases[a[j]] then
      show(a[j])
    else
      say(S, "alias: " .. a[j] .. ": not found")
      st = 1
    end
  end
  return st
end
B.unalias = function(S, a)
  S.aliasgen = (S.aliasgen or 0) + 1
  if a[2] == "-a" then
    S.aliases = {}
    return 0
  end
  local st = 0
  for j = a[2] == "--" and 3 or 2, #a do
    if true then
      if S.aliases and S.aliases[a[j]] then
        S.aliases[a[j]] = nil
      else
        say(S, "unalias: " .. a[j] .. ": not found")
        st = 1
      end
    end
  end
  return st
end
B.ulimit = function(S, a)
  B.ulimit = R.need("ulimit").ulimit
  return B.ulimit(S, a)
end
B.hash = function(S, a)
  -- Reset and preloading names are separate forms. Reject an invalid reset
  -- before it discards the current search results.
  if S.dialect == "sh" and a[2] == "-r" then
    if a[3] and (a[3] ~= "--" or a[4]) then
      say(S, "hash: -r takes no operands")
      return 1
    end
    S.owncache = nil
    return 0
  end
  local first = a[2] == "--" and 3 or 2
  local cache = S.owncache
  if S.dialect ~= "sh" then
    S.owncache = nil
  elseif first > #a then
    if cache and cache.path == R.get(S, "PATH") then
      local paths = {}
      -- The private lookup cache also holds host paths that stand for
      -- shipped utilities. Only external commands belong in the listing.
      for name, entry in pairs(cache.t) do
        if entry.external or not entry[2] then paths[#paths + 1] = entry[1] end
      end
      table.sort(paths)
      for _, path in ipairs(paths) do R.out(path .. "\n") end
    end
    return 0
  end
  local st = 0
  for i = first, #a do
    local n = a[i]
    if cache then cache.t[n] = nil end
    if n ~= "-r" and not n:find("/", 1, true) and not R.resolve(S, n) then
      say(S, "hash: " .. n .. ": not found")
      st = 1
    end
  end
  return st
end
local function mins(t) return string.format("%dm%.6fs", t // 60, t % 60) end
B.times = function()
  local u, s, cu, cs = vp.rusage()
  R.out(mins(u) .. " " .. mins(s) .. "\n" .. mins(cu) .. " " .. mins(cs) .. "\n")
  return 0
end
B.getopts = function(S, a)
  B.getopts = R.need("getopts").getopts
  return B.getopts(S, a)
end
-- test
local un = {
  ["-a"] = function(x) return vp.stat(x) end,
  ["-e"] = function(x) return vp.stat(x) end,
  ["-f"] = function(x) return (vp.stat(x) or {}).type == "f" end,
  ["-d"] = function(x) return (vp.stat(x) or {}).type == "d" end,
  ["-h"] = function(x) return (vp.stat(x, true) or {}).type == "l" end,
  ["-p"] = function(x) return (vp.stat(x) or {}).type == "p" end,
  ["-S"] = function(x) return (vp.stat(x) or {}).type == "s" end,
  ["-b"] = function(x) return (vp.stat(x) or {}).type == "b" end,
  ["-c"] = function(x) return (vp.stat(x) or {}).type == "c" end,
  ["-s"] = function(x) return ((vp.stat(x) or {}).size or 0) > 0 end,
  ["-r"] = function(x) return vp.access(x, "r") end,
  ["-w"] = function(x) return vp.access(x, "w") end,
  ["-x"] = function(x) return vp.access(x, "x") end,
  ["-n"] = function(x) return x ~= "" end,
  ["-o"] = function(x) return R.cur and R.cur.opts[x] end,
  ["-z"] = function(x) return x == "" end,
  ["-u"] = function(x) return ((vp.stat(x) or {mode = 0}).mode & 2048) > 0 end,
  ["-g"] = function(x) return ((vp.stat(x) or {mode = 0}).mode & 1024) > 0 end,
  ["-k"] = function(x) return ((vp.stat(x) or {mode = 0}).mode & 512) > 0 end
}
un["-L"] = un["-h"]
un["-O"] = function(x) return (vp.stat(x) or {}).own end
un["-G"] = function(x) return (vp.stat(x) or {}).grp end
local function int(S, x)
  local v = x:match("^%s*([-+]?%d+)%s*$")
  if not v or not math.tointeger(tonumber(v)) then
    say(S, "test: Illegal number: " .. x)
    error({k = "test"}, 0)
  end
  return math.tointeger(tonumber(v))
end
un["-t"] = function(x, S)
  local fd = int(S, x)
  return fd >= 0 and fd <= 2147483647 and vp.isatty(fd)
end
local bi = {
  ["="] = function(S, a, c) return a == c end,
  ["=="] = function(S, a, c) return a == c end,
  ["!="] = function(S, a, c) return a ~= c end,
  ["<"] = function(S, a, c) return a < c end,
  [">"] = function(S, a, c) return a > c end,
  ["-eq"] = function(S, a, c) return int(S, a) == int(S, c) end,
  ["-ne"] = function(S, a, c) return int(S, a) ~= int(S, c) end,
  ["-lt"] = function(S, a, c) return int(S, a) < int(S, c) end,
  ["-le"] = function(S, a, c) return int(S, a) <= int(S, c) end,
  ["-gt"] = function(S, a, c) return int(S, a) > int(S, c) end,
  ["-ge"] = function(S, a, c) return int(S, a) >= int(S, c) end,
  ["-nt"] = function(S, a, c)
    local x, y = vp.stat(a), vp.stat(c)
    return x and (not y or x.mtime > y.mtime)
  end,
  ["-ot"] = function(S, a, c)
    local x, y = vp.stat(a), vp.stat(c)
    return y and (not x or x.mtime < y.mtime)
  end
}
bi["-ef"] = function(S, a, c)
  local x, y = vp.stat(a), vp.stat(c)
  return x and y and x.ino == y.ino and x.dev == y.dev
end
local function testx(S, t)
  local n = #t
  local function ev(l, h)
    local k = h - l + 1
    if k <= 0 then
      return false
    elseif k == 1 then
      return t[l] ~= ""
    end
    if k == 2 then
      if t[l] == "!" then return t[h] == "" end
      local u = un[t[l]]
      if u then return u(t[h], S) end
      say(S, "test: " .. t[l] .. ": unexpected operator")
      error({k = "test"}, 0)
    end
    if k == 3 then
      local o = bi[t[l + 1]]
      if o then return o(S, t[l], t[h]) end
      -- After a unary predicate a word like -a is its operand. Let the
      -- compound parser consume both words before looking for a connective.
      -- The connectives themselves can also stand for nonempty strings.
      local unary = S.dialect == "sh" and un[t[l]] and t[l] ~= "-a" and t[l] ~= "-o"
      if not unary and t[l + 1] == "-a" then
        return t[l] ~= "" and t[h] ~= ""
      elseif not unary and t[l + 1] == "-o" then
        return t[l] ~= "" or t[h] ~= ""
      end
      if t[l] == "!" then return not ev(l + 1, h) end
      if t[l] == "(" and t[h] == ")" then return ev(l + 1, h - 1) end
      if not unary then
        say(S, "test: unexpected operator")
        error({k = "test"}, 0)
      end
    end
    if k == 4 then
      if t[l] == "!" then return not ev(l + 1, h) end
      -- Apply the two-argument rules inside parentheses. In (! -e)
      -- the -e is a string operand and must not consume the closing ).
      if t[l] == "(" and t[h] == ")" then return ev(l + 1, h - 1) end
    end
    local i, orx = l
    local function prim()
      if i > h then return false end
      if t[i] == "!" then
        i = i + 1
        return not prim()
      end
      if t[i] == "(" then
        i = i + 1
        local r = orx()
        if t[i] ~= ")" then
          say(S, "test: missing )")
          error({k = "test"}, 0)
        end
        i = i + 1
        return r
      end
      if i + 2 <= h and bi[t[i + 1]] then
        local r = bi[t[i + 1]](S, t[i], t[i + 2])
        i = i + 3
        return r
      end
      if un[t[i]] and i + 1 <= h then
        local r = un[t[i]](t[i + 1], S)
        i = i + 2
        return r
      end
      local r = t[i] ~= ""
      i = i + 1
      return r
    end
    local function andx()
      local r = prim()
      while t[i] == "-a" and i <= h do
        i = i + 1
        local s = prim()
        r = r and s
      end
      return r
    end
    orx = function()
      local r = andx()
      while t[i] == "-o" and i <= h do
        i = i + 1
        local s = andx()
        r = r or s
      end
      return r
    end
    local r = orx()
    if i <= h then
      say(S, "test: syntax error")
      error({k = "test"}, 0)
    end
    return r
  end
  return ev(1, n)
end
-- (-eq ... -ge of two plain decimal numbers of at most 18 digits: as int would read them)
local ICMP = {
  ["-eq"] = function(x, y) return x == y end, ["-ne"] = function(x, y) return x ~= y end,
  ["-lt"] = function(x, y) return x < y end, ["-le"] = function(x, y) return x <= y end,
  ["-gt"] = function(x, y) return x > y end, ["-ge"] = function(x, y) return x >= y end
}
local function plainint(x) return #x <= 18 and x:find("^%-?%d+$") and tonumber(x) end
B.test = function(S, a)
  local n = #a
  if n == 4 then
    local f = bi[a[3]]
    if f and a[3]:byte() ~= 45 then return f(S, a[2], a[4]) and 0 or 1 end
    local c = ICMP[a[3]]
    local x, y = c and plainint(a[2]), c and plainint(a[4])
    if x and y then return c(x, y) and 0 or 1 end
  elseif n == 3 and un[a[2]] and a[2] ~= "-t" then
    return un[a[2]](a[3]) and 0 or 1
  elseif n == 2 then
    return a[2] ~= "" and 0 or 1
  end
  local ok, r = pcall(testx, S, table.move(a, 2, #a, 1, {}))
  if not ok then
    if type(r) == "table" and r.k == "test" then return 2 end
    error(r, 0)
  end
  return r and 0 or 1
end
B["["] = function(S, a)
  if a[#a] ~= "]" then
    say(S, "[: missing ]")
    return 2
  end
  local n = #a
  -- (the common forms without a copy: [ a op b ], [ -op a ], [ a ])
  if n == 5 then
    local f = bi[a[3]]
    if f and a[3]:byte() ~= 45 then return f(S, a[2], a[4]) and 0 or 1 end
    local c = ICMP[a[3]]
    local x, y = c and plainint(a[2]), c and plainint(a[4])
    if x and y then return c(x, y) and 0 or 1 end
  elseif n == 4 and un[a[2]] and a[2] ~= "-t" then
    return un[a[2]](a[3]) and 0 or 1
  elseif n == 3 then
    return a[2] ~= "" and 0 or 1
  end
  a = table.move(a, 1, n - 1, 1, {})
  return B.test(S, a)
end

-- utilities in Lua that start commands: no child needed for the wrapper itself
-- env and xargs moved to lib/cmd/{env,xargs}.lua
local function shc(S, a)
  if a[2] ~= "-c" then
    if not a[2] then return nil end
  end
end
-- Expose the search path R.which uses when PATH was absent at startup.
-- Keep it unexported and respect an explicitly empty path.
function R.shpath(S)
  if not S.vars.PATH then S.vars.PATH = {v = R.initialpath() or "/usr/bin:/bin"} end
end
-- a fresh state N as sh starts it over its environment, for sh -c, a script run by its name and awk's commands. ppid:
-- its parent's process number
function R.shstart(N, ppid)
  R.startvars(N)
  R.shpath(N)
  N.vars.PPID = {v = tostring(ppid)}
end
-- PPID: the caller as ps shows it (its parent when the caller has, as it were, exec'd sh)
R.luacmd.sh = function(S, a)
  if not S.shblock and R.bashsh(S) then
    return R.bx.bashcmd(S, a)
  end
  local aslast = S.aslast
  S.aslast = nil
  local N = R.envstate(S)
  N.dshauto = nil
  N.mkline = S.mkjob
  R.shstart(N, (select(S.asexec and 5 or 4, vp.self())))
  N.pid = S.pid
  -- a dsh sh { } block is part of the script: its $$ and $PPID are the script's (as a subshell's); a shell run as a
  -- command is a process of its own, with its strand's virtual pid
  if S.shblock then
    local b = S.shblock
    S.shblock = nil
    N.keeppid = true
    if b.ppid then N.vars.PPID = {v = b.ppid} end
  end
  -- bash reports a shell child that a signal killed, as it reports any other command
  local function waited(id)
    local st = R.waitfor(S, id)
    -- this process is the utility that ran it, or sh is the last command of a strand (a recipe's sh -c running sh -c):
    -- it dies so, as the shell it would have exec'd. Not when xargs ran it (S.quietsig): xargs takes its status, a
    -- signal's too (125), in a utility process as in a strand
    if (R.utilproc and not S.quietsig or aslast) and S.wsig and st == 128 + S.wsig then
      error({k = "sig", n = S.wsig}, 0)
    end
    -- make's job script (rt/make.lua, -j) runs each recipe line so: how the line ended, for make's message
    if S.mkline then R.set(S, "dsh_make_sig", S.wsig and st == 128 + S.wsig and R.sigdesc(S.wsig) or "") end
    if S.bash and S.wsig then R.bx.sigreport(S, id, S.wsig, S.wcore, S.bashcmd or concat(a, " ")) end
    return st
  end
  local nested = N.vars.DSH_UNTRUSTED and not N.keeppid and R.need("nestedshell")
  if nested and nested.asks(N) then
    local id = nested.start(S, "sh", table.move(a, 1, #a, 1, {}))
    return id and nested.wait(S, id, a, function(_, pid) return waited(pid) end) or 126
  end
  -- options before -c, which may be one word with it: sh -cu TEXT, sh -ec TEXT; -o NAME and +o NAME are two words.
  -- -s reads the script from standard input, the words after it are its arguments (curl ... | sh -s -- ARG); -i is
  -- interactive even with a pipe for input. A bad option is the child's status 2, not the caller's error
  local i, stdin, dd = 2
  local okp, pe = pcall(function()
    while a[i] and a[i]:match("^[-+]%a") and a[i] ~= "-c" do
      local x = a[i]
      if x:byte() == 45 and x:find("[si]", 2) then
        if x:find("s", 2, true) then stdin = true end
        if x:find("i", 2, true) then N.inter = true end
        x = x:gsub("[si]", "")
      end
      if x == "-" then
        i = i + 1
      elseif x:byte() == 45 and x:find("c", 2, true) then
        a = table.move(a, 1, #a, 1, {})
        local rest = x:gsub("c", "")
        if rest ~= "-" then B.set(N, {"set", rest}) end
        a[i] = "-c"
        break
      elseif (x == "-o" or x == "+o") and a[i + 1] and a[i + 1] ~= "-c" then
        B.set(N, {"set", x, a[i + 1]})
        i = i + 2
      else
        B.set(N, {"set", x})
        i = i + 1
      end
    end
  end)
  if not okp then
    if type(pe) == "table" and pe.k == "exit" then return pe.n end
    error(pe, 0)
  end
  if a[i] == "--" and a[i - 1] ~= "-c" then
    i = i + 1
    dd = true
  end
  if stdin then
    N.arg0 = a[1]
    N.pos = table.move(a, i, #a, 1, {})
    return waited(R.strand(N, R.worker("local S=... S.pid=select(4,vp.self()) R.main(S)", {"fe"})))
  end
  if a[i] == "-c" and not dd then
    if a[i + 1] == "-" or a[i + 1] == "--" then i = i + 1 end
    if not a[i + 1] then
      vp.write(2, "sh: 0: -c requires an argument\n")
      return 2
    end
    N.script = a[i + 1]
    N.arg0 = a[i + 2] or "sh"
    N.pos = table.move(a, i + 3, #a, 1, {})
    N.ctail = true
    return waited(
      R.strand(N, R.worker("local S=... if not S.keeppid then S.pid=select(4,vp.self()) end R.eval(S,S.script)", {"fe"}))
    )
  end
  N.file = a[i]
  N.arg0 = a[i] or "sh"
  N.pos = table.move(a, i + 1, #a, 1, {})
  return waited(R.strand(N, R.worker("local S=... S.pid=select(4,vp.self()) R.main(S)", {"fe"})))
end
-- a login sh (-l, or a name that starts with '-') first reads /etc/profile, then $HOME/.profile, as dash does; one not
-- there or not readable is passed over (B4 wave 6: su -, sudo -i, sshd)
-- an interactive sh then reads the file $ENV names (expanded; POSIX, dash), when its real and effective ids are the
-- same
local function sameids()
  local f = R.rawopen("/proc/self/status")
  if not f then return false end
  local t = f:read("a")
  f:close()
  local u1, u2 = t:match("\nUid:%s*(%d+)%s+(%d+)")
  local g1, g2 = t:match("\nGid:%s*(%d+)%s+(%d+)")
  return u1 ~= nil and u1 == u2 and g1 == g2
end
local function shprofiles(S)
  if S.dialect ~= "sh" then return end
  R.shpath(S)
  if S.shlogin then
    local h = R.get(S, "HOME")
    for _, f in ipairs{"/etc/profile", h and h ~= "" and h .. "/.profile" or nil} do
      local st = vp.stat(f)
      if st and st.type == "f" and vp.access(f, "r") then B["."](S, {".", f}) end
    end
  end
  local e = S.inter and R.get(S, "ENV")
  if e and e ~= "" and sameids() then
    local st = S.st
    local ok, f = pcall(R.word, S, e)
    S.st = st
    if not ok then R.nomem(f) end
    if ok and f ~= "" and vp.stat(f) and vp.access(f, "r") then B["."](S, {".", f}) end
  end
end
function R.main(S)
  if S.bash then return R.bx.main(S) end
  if S.prompt and not S.script and not S.file then
    -- (INT comes to __onsignal from here on, as at the prompt: lib/edit/session.lua M.run)
    if S.traps[2] == nil then vp.realtrap(2, "h") end
    R.need("idle").startfiles(S, shprofiles)
  else
    shprofiles(S)
  end
  local src
  if S.script then
    src = S.script
  elseif S.file then
    if S.dshauto and S.file:find("%.dsh$") and S.dialect == "sh" then S.dialect = "dsh" end
    local re, rd, errno
    src, re, rd, errno = R.source(S, S.file)
    if not src then
      vp.write(2, (S.self0 or "sh") .. ": " .. S.file .. ": "
        .. (rd and tostring(re) or "cannot open" .. (re and ": " .. tostring(re) or "")) .. "\n")
      local missing = S.dialect == "sh" and (errno == 2 or errno == 20)
      error({k = "exit", n = missing and 127 or 2, err = true}, 0)
    end
  elseif S.dialect == "python" and (S.interactive_flag or vp.isatty(0)) then
    S.python_repl = true
    src = ""
  elseif S.prompt then
    return R.need(S.dialect == "dsh" and "../dsh/prompt" or "../sh/prompt").run(S)
  else
    return R.stdin(S)
  end
  R.eval(S, src, nil, S.file)
end

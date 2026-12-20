-- SPDX-License-Identifier: MIT
-- rt/utilbuiltins.lua: the regular builtins umask, read, command, type, alias, unalias, ulimit, hash, times, getopts,
-- test and [, the sh wrapper run without a child, and R.main (a login sh's profiles, then the script or the prompt).
-- lib/runtime.lua loads it at start, where this code was, so every state has these builtins.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local B = R.builtin
local say, checksig, getv = R.say, R.checksig, R.getv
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
  if a[2] then
    local n = tonumber(a[2], 8)
    if not n or a[2]:match("[89]") then
      local m = (~vp.umask()) & 511
      local m0 = m
      if ("," .. a[2] .. ","):find(",,", 1, true) then
        say(S, "umask: Illegal mode: " .. a[2])
        return 1
      end
      for cl in a[2]:gmatch("[^,]+") do
        local who, ops = cl:match("^([ugoa]*)([-+=].*)$")
        if not who then
          say(S, "umask: Illegal mode: " .. a[2])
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
              say(S, "umask: Illegal mode: " .. a[2])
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
  local i, raw = 2, false
  while a[i] and a[i]:match("^%-") do
    if a[i] == "-r" then
      raw = true
    elseif a[i]:match("^%-r*[dnpt]") then
      return R.bx.BB.read(S, a)
    elseif a[i] == "--" then
      i = i + 1
      break
    else
      say(S, "read: unsupported option " .. a[i])
      return 2
    end
    i = i + 1
  end
  local names = table.move(a, i, #a, 1, {})
  if #names == 0 then names = {"REPLY"} end
  for _, n in ipairs(names) do
    if not n:match("^[%a_][%w_]*$") then
      say(S, "read: " .. n .. ": bad variable name")
      return 2
    end
  end
  -- q marks escaped byte positions in the assembled line; ordinary text stays in whole pieces.
  local buf, q = {}, {}
  local eof = false
  local len = 0
  -- NUL bytes are dropped, as dash and bash do: a value never holds one
  -- A regular file is read in blocks and sought back past the consumed newline. Pipes and terminals consume
  -- only the current line, so a following builtin or child can read the remaining input from the same fd.
  while true do
    local l, ok, why, no = vp.readdelim(0, "\n", false)
    if ok == nil and why and no ~= 4 then
      say(S, "read: " .. why)
      return no == 9 and 2 or 1
    end
    if not ok then
      eof = true
      checksig(S)
    end
    if l:find("\0", 1, true) then l = l:gsub("%z", "") end
    if raw or not l:find("\\", 1, true) then
      buf[#buf + 1] = l
      break
    end
    local k, cont = 1, false
    while k <= #l do
      local b = l:find("\\", k, true)
      local s = l:sub(k, b and b - 1 or -1)
      buf[#buf + 1] = s
      len = len + #s
      if not b then break end
      if b == #l then
        cont = ok
        break
      end
      buf[#buf + 1] = l:sub(b + 1, b + 1)
      len = len + 1
      q[len] = true
      k = b + 2
    end
    if not cont then break end
  end
  local line = concat(buf)
  if i > #a then
    R.set(S, "REPLY", line)
    return eof and 1 or 0
  end
  local ifs = getv(S, "IFS")
  if ifs == nil then ifs = " \t\n" end
  local function isw(k)
    local c = line:sub(k, k)
    return c ~= "" and not q[k] and ifs:find(c, 1, true) and (c == " " or c == "\t" or c == "\n")
  end
  local function iss(k)
    local c = line:sub(k, k)
    return c ~= "" and not q[k] and ifs:find(c, 1, true)
  end
  local p, n = 1, #line
  local cls = ifs ~= "" and "[" .. ifs:gsub("(%W)", "%%%1") .. "]"
  -- Find delimiters in C for ordinary text; an escaped delimiter is skipped by its byte position.
  local function nextsep(k)
    if not cls then return n + 1 end
    while k <= n do
      local d = line:find(cls, k)
      if not d then return n + 1 end
      if not q[d] then return d end
      k = d + 1
    end
    return n + 1
  end
  while isw(p) do
    p = p + 1
  end
  -- (the last name takes the rest, less trailing IFS whitespace; a final delimiter goes too when the rest holds no
  -- other one: "a:" is a, "a b:" stays a b:, bash and POSIX)
  for vi = 1, #names do
    local v
    if vi < #names then
      local s = p
      p = nextsep(p)
      v = line:sub(s, p - 1)
      while isw(p) do
        p = p + 1
      end
      if p <= n and iss(p) and not isw(p) then
        p = p + 1
        while isw(p) do
          p = p + 1
        end
      end
    else
      local e = n
      while e >= p and isw(e) do
        e = e - 1
      end
      if e >= p and iss(e) and not isw(e) then
        local t = e - 1
        while t >= p and isw(t) do
          t = t - 1
        end
        if nextsep(p) > t then e = t end
      end
      v = line:sub(p, e)
    end
    R.set(S, names[vi], v)
  end
  return eof and 1 or 0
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
    return 1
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
-- ulimit: the limits of the processes this shell starts (vp.rlimit: kept per strand and set in each child; the shell's
-- own process keeps its limits, as a low -v or -s would take the runtime's threads). Options and texts are bash's:
-- each option may take its value (the rest of its word, or the next word that is not an option), several options
-- or -a show descriptions, setting changes both limits unless -H or -S
-- letter = {resource, description, unit, factor}; -c and -f count 512-byte blocks in POSIX (sh), 1024 in bash
local ULIM = {
  R = {15, "real-time non-blocking time", "microseconds", 1},
  c = {4, "core file size", "blocks", 1024},
  d = {2, "data seg size", "kbytes", 1024},
  e = {13, "scheduling priority", nil, 1},
  f = {1, "file size", "blocks", 1024},
  i = {11, "pending signals", nil, 1},
  l = {8, "max locked memory", "kbytes", 1024},
  m = {5, "max memory size", "kbytes", 1024},
  n = {7, "open files", nil, 1},
  p = {nil, "pipe size", "512 bytes", 512},
  q = {12, "POSIX message queues", "bytes", 1},
  r = {14, "real-time priority", nil, 1},
  s = {3, "stack size", "kbytes", 1024},
  t = {0, "cpu time", "seconds", 1},
  u = {6, "max user processes", nil, 1},
  v = {9, "virtual memory", "kbytes", 1024},
  x = {10, "file locks", nil, 1}
}
local ULORD = {"R", "c", "d", "e", "f", "i", "l", "m", "n", "p", "q", "r", "s", "t", "u", "v", "x"}
B.ulimit = function(S, a)
  local function usage(o)
    say(S, "ulimit: " .. o .. ": invalid option")
    vp.write(2, "ulimit: usage: ulimit [-SHabcdefiklmnpqrstuvxPRT] [limit]\n")
    return 2
  end
  local hard, soft, all, ops = false, false, false, {}
  local i = 2
  while a[i] and a[i]:match("^%-.") do
    local w = a[i]
    i = i + 1
    if w == "--" then break end
    local j = 2
    while j <= #w do
      local c = w:sub(j, j)
      j = j + 1
      if c == "H" then
        hard = true
      elseif c == "S" then
        soft = true
      elseif c == "a" then
        all = true
      elseif ULIM[c] then
        local v
        if j <= #w then
          v = w:sub(j)
          j = #w + 1
        elseif a[i] and not a[i]:match("^%-") then
          v = a[i]
          i = i + 1
        end
        ops[#ops + 1] = {c, v}
      else
        return usage("-" .. c)
      end
    end
  end
  if not S.bash and a[i] and (all or a[i + 1] or (#ops > 0 and ops[#ops][2])) then
    say(S, "ulimit: too many arguments")
    return 2
  end
  if a[i] then
    if #ops == 0 then
      ops[1] = {"f", a[i]}
    elseif ops[#ops][2] == nil then
      ops[#ops][2] = a[i]
    end
  end
  if #ops == 0 and not all then ops[1] = {"f"} end
  local function fac(c)
    return (c == "c" or c == "f") and (not S.bash or S.opts.posix) and 512 or ULIM[c][4]
  end
  local function get(c)
    local u = ULIM[c]
    if not u[1] then return 8, 8 end
    local so, ha = vp.rlimit(u[1])
    return so, ha
  end
  -- limits are unsigned: -1 is unlimited, other negative integers are 2^63 and up
  local function ustr(v)
    if v >= 0 then return tostring(v) end
    local q = (v >> 1) // 5
    return tostring(q) .. tostring(v - q * 10)
  end
  local function udiv(v, f)
    local s = 0
    while f > 1 do
      f = f >> 1
      s = s + 1
    end
    return v >> s
  end
  -- (the units are powers of two)
  local function show(c, desc)
    local so, ha = get(c)
    local v = (hard and not soft) and ha or so
    local t = v == -1 and "unlimited" or ustr(c == "p" and v or udiv(v, fac(c)))
    if desc then
      local u = ULIM[c]
      local us = u[3] and "(" .. u[3] .. ", -" .. c .. ") " or "(-" .. c .. ") "
      t = string.format("%-20s %20s", u[2], us) .. t
    end
    R.out(t .. "\n")
  end
  if all then
    for _, c in ipairs(ULORD) do show(c, true) end
    return 0
  end
  local rc, many = 0, #ops > 1
  for _, o in ipairs(ops) do
    local c, v = o[1], o[2]
    local u = ULIM[c]
    if v == nil then
      show(c, many)
    else
      local n
      if v == "unlimited" then
        n = -1
      elseif v == "hard" or v == "soft" then
        local so, ha = get(c)
        n = v == "hard" and ha or so
      elseif v:match("^%d+$") then
        -- unsigned, times the unit; what does not fit (or is unlimited's value) is out of range
        n = 0
        for d in v:gmatch("%d") do
          local m = n * 10 + tonumber(d)
          if math.ult(0x1999999999999999, n) or (n ~= 0 and math.ult(m, n * 10)) then
            n = nil
            break
          end
          n = m
        end
        local f = fac(c)
        if n and c ~= "p" then
          local s = 0
          while f > 1 do
            f = f >> 1
            s = s + 1
          end
          if s > 0 and (n >> (64 - s)) ~= 0 then
            n = nil
          else
            n = n << s
          end
        end
        if not n and S.bash then
          say(S, "ulimit: " .. v .. ": limit out of range")
          rc = 1
          break
        end
      elseif v:match(S.bash and "^0x" or "^0[xX]") then
        say(S, "ulimit: " .. v .. ": invalid hex number")
        return 1
      elseif S.bash and v:match("^0%d") then
        say(S, "ulimit: " .. v .. ": invalid octal number")
        return 1
      else
        say(S, "ulimit: " .. v .. ": invalid number")
        return 1
      end
      local ok, e
      if not n then
        ok, e = nil, "Numerical result out of range"
      elseif not u[1] then
        ok, e = nil, "Invalid argument"
      else
        local so, ha = get(c)
        -- (bash: unlimited for the soft limit alone is as far as the hard one goes, except for root: EINVAL)
        if S.bash and n == -1 and soft and not hard and ha ~= -1 and R.get(S, "EUID") ~= "0" then n = ha end
        if hard or not soft then ha = n end
        if soft or not hard then so = n end
        ok, e = vp.rlimit(u[1], so, ha)
      end
      if not ok then
        say(S, "ulimit: " .. u[2] .. ": cannot modify limit: " .. e)
        rc = 1
        break
      end
    end
  end
  return rc
end
B.hash = function(S, a)
  S.owncache = nil
  local st = 0
  for i = 2, #a do
    local n = a[i]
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
  local spec, name = a[2], a[3]
  if not name then
    if S.bash then
      vp.write(2, "getopts: usage: getopts optstring name [arg ...]\n")
    else
      say(S, "getopts: usage")
    end
    return 2
  end
  if not S.bash and not name:match("^[%a_][%w_]*$") then
    say(S, "getopts: " .. name .. ": bad variable name")
    return 2
  end
  local args = a[4] and table.move(a, 4, #a, 1, {}) or S.pos
  local ov = R.get(S, "OPTIND")
  local ind = tonumber(ov or "1") or 1
  local orec = S.vars.OPTIND
  local go = orec and orec.go
  -- (bash: the index is read as atoi reads it, into a C int: its leading whole number, 0 for none, strtol's bound past
  -- 64 bits, then its low 32 bits; OPTIND that could not be set, readonly, leaves getopts at the place it reached,
  -- which
  -- it keeps for itself: go.failed, as the value it was left with may be none)
  if S.bash then
    local w = ov and (ov:match("^%s*([-+]?%d+)") or "0") or "1"
    ind = math.tointeger(tonumber(w)) or (w:sub(1, 1) == "-" and math.mininteger or math.maxinteger)
    ind = ((ind + 0x80000000) & 0xffffffff) - 0x80000000
    if go and go.failed and go.stuck == ov then ind = go.ind end
  end
  -- (bash: OPTIND below 1 or no whole number starts the parse again; OPTIND keeps its attributes and is set as any
  -- assignment sets it, so a readonly one is told and stays)
  if ind == 0 or S.bash and (math.tointeger(ind) == nil or ind < 1) then
    ind = 1
    go = nil
  end
  -- (new arguments: the place in a word starts again; bash keeps it while OPTIND is not assigned, whatever the words)
  local src = a[4] and table.concat(args, "\0") or S.pos
  local off = (go and go.ind == ind and (go.src == src or S.bash)) and go.off or 1
  local quiet = spec:sub(1, 1) == ":"
  -- sh exposes the next argument index even while scanning a group of flags.
  if not S.bash and off > 1 then ind = ind - 1 end
  local arg = args[ind]
  -- (a place past the end of a word that has changed under it: the word from its start)
  if S.bash and arg and off > #arg then off = 1 end
  -- (bash: inside a word, getopts goes on in it whatever OPTIND was set to since, but 1)
  if S.bash and go and go.src == src and go.word and go.off > 1 and ind <= #args then
    arg = go.word
    off = go.off
  end
  -- (bash: OPTARG unset keeps its attributes: declare -x OPTARG)
  -- (bash: unset as unset -v does it, a caller's local taken away and the one beneath shown)
  local function noarg()
    local r = S.vars.OPTARG
    if S.bash and r and r.ro then
      S.vars.OPTARG = nil
    elseif S.bash and r then
      R.bx.BB.unset(S, {"unset", r.n and "-n" or "-v", "OPTARG"})
    else
      S.vars.OPTARG = nil
    end
  end
  -- (bash: an option that takes no argument leaves OPTARG there with no value, its attributes kept)
  local function flagarg()
    if not S.bash then return noarg() end
    local r = S.vars.OPTARG
    if not r then
      S.vars.OPTARG = {x = S.opts.allexport or nil}
    elseif not r.a and not r.A and not r.ro then
      r.v = r.i and "0" or nil
    end
  end
  -- (bash: a readonly OPTARG is told, getopts goes on)
  local function optarg(v)
    local ok, e = pcall(R.set, S, "OPTARG", v)
    if not ok and not (S.bash and type(e) == "table" and e.k == "abort") then error(e, 0) end
  end
  -- getopt(3)'s wording under $0, silenced by OPTERR=0
  local function gomsg(msg)
    local oe = R.get(S, "OPTERR")
    if oe and oe ~= "" and (tonumber(oe:match("^%s*([-+]?%d*)")) or 0) == 0 then return end
    vp.write(2, (S.arg0 or S.dialect) .. ": " .. msg .. "\n")
  end
  local function fin(c, st)
    if not S.bash and off > 1 then ind = ind + 1 end
    local ok, e = pcall(R.set, S, name, c)
    local ok2, e2 = pcall(R.set, S, "OPTIND", tostring(ind))
    local rr = S.vars.OPTIND
    if rr then
      rr.go = {
        ind = ind, off = off, src = src, word = off > 1 and arg or nil, failed = not ok2 or nil,
        stuck = not ok2 and R.get(S, "OPTIND") or nil
      }
    end
    -- bash: a readonly name fails getopts (1 at the end of the options, else 2); a readonly OPTIND is only told
    if not ok2 and not (S.bash and type(e2) == "table" and e2.k == "abort") then error(e2, 0) end
    if not ok then
      if S.bash and type(e) == "table" and e.k == "abort" then return st == 1 and 1 or 2 end
      error(e, 0)
    end
    return st
  end
  local plus = S.zsh and arg and arg:sub(1, 1) == "+"
  if not arg or (off == 1 and (#arg < 2 or (not plus and arg:sub(1, 1) ~= "-"))) then
    noarg()
    if ind > #args + 1 then ind = S.bash and #args + 1 or 1 end
    return fin("?", 1)
  end
  if off == 1 and arg == "--" then
    ind = ind + 1
    noarg()
    return fin("?", 1)
  end
  if off == 1 then off = 2 end
  local c = arg:sub(off, off)
  off = off + 1
  local at = c ~= ":" and spec:find(c, 1, true)
  local rest = arg:sub(off)
  if off > #arg then
    ind = ind + 1
    off = 1
  end
  if not at then
    if quiet then
      optarg(c)
    else
      noarg()
      gomsg("illegal option -- " .. c)
    end
    return fin("?", 0)
  end
  if spec:sub(at + 1, at + 1) == ":" then
    if off ~= 1 then
      optarg(rest)
      ind = ind + 1
      off = 1
    else
      if rest == "" then
        local v = args[ind]
        if not v then
          ind = ind
          if quiet then
            optarg(c)
            return fin(":", 0)
          end
          noarg()
          gomsg("option requires an argument -- " .. c)
          return fin("?", 0)
        end
        ind = ind + 1
        optarg(v)
      else
        optarg(rest)
      end
    end
  else
    flagarg()
  end
  -- (bash: ? in the optstring is found, and then taken as the error it stands for: OPTARG ? when quiet, else unset)
  -- (one taking an argument keeps it)
  if S.bash and c == "?" and spec:sub(at + 1, at + 1) ~= ":" then
    if quiet then
      optarg("?")
    else
      noarg()
    end
  end
  return fin(plus and "+" .. c or c, 0)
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
      if t[l + 1] == "-a" then
        return t[l] ~= "" and t[h] ~= ""
      elseif t[l + 1] == "-o" then
        return t[l] ~= "" or t[h] ~= ""
      end
      if t[l] == "!" then return not ev(l + 1, h) end
      if t[l] == "(" and t[h] == ")" then return ev(l + 1, h - 1) end
      say(S, "test: unexpected operator")
      error({k = "test"}, 0)
    end
    if k == 4 and t[l] == "!" then return not ev(l + 1, h) end
    local i, orx = l
    local function prim()
      if t[i] == "!" then
        i = i + 1
        return not prim()
      end
      if t[i] == "(" then
        i = i + 1
        local r = orx()
        if t[i] == ")" then i = i + 1 end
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
B.test = function(S, a)
  local n = #a
  if n == 4 then
    local f = bi[a[3]]
    if f and a[3]:byte() ~= 45 then return f(S, a[2], a[4]) and 0 or 1 end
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
  a = table.move(a, 1, #a - 1, 1, {})
  return B.test(S, a)
end

-- utilities in Lua that start commands: no child needed for the wrapper itself
-- env and xargs moved to lib/cmd/{env,xargs}.lua
local function shc(S, a)
  if a[2] ~= "-c" then
    if not a[2] then return nil end
  end
end
-- PPID: the caller as ps shows it (its parent when the caller has, as it were, exec'd sh)
R.luacmd.sh = function(S, a)
  local aslast = S.aslast
  S.aslast = nil
  local N = R.envstate(S)
  N.dshauto = nil
  N.mkline = S.mkjob
  R.startvars(N)
  N.pid = S.pid
  N.vars.PPID = {v = tostring(select(S.asexec and 5 or 4, vp.self()))}
  -- a dsh sh { } block is part of the script: its $$ and $PPID are the script's (as a subshell's); a shell run as a
  -- command is a process of its own, with its strand's virtual pid
  if S.shblock then
    local b = S.shblock
    S.shblock = nil
    N.keeppid = true
    if b.ppid then N.vars.PPID = {v = b.ppid} end
  end
  -- options before -c, which may be one word with it: sh -cu TEXT, sh -ec TEXT; -o NAME and +o NAME are two words.
  -- -s reads the script from standard input, the words after it are its arguments (curl ... | sh -s -- ARG); -i is
  -- taken and does nothing in a shell run as a command. A bad option is the child's status 2, not the caller's error
  local i, stdin, dd = 2
  local okp, pe = pcall(function()
    while a[i] and a[i]:match("^[-+]%a") and a[i] ~= "-c" do
      local x = a[i]
      if x:byte() == 45 and x:find("[si]", 2) then
        if x:find("s", 2, true) then stdin = true end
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
  if stdin then
    N.arg0 = a[1]
    N.pos = table.move(a, i, #a, 1, {})
    return waited(R.strand(N, R.worker("local S=... S.pid=vp.self() R.main(S)", {"fe"})))
  end
  if a[i] == "-c" and not dd and not a[i + 1] then
    vp.write(2, "sh: 0: -c requires an argument\n")
    return 2
  end
  if a[i] == "-c" and not dd then
    N.script = a[i + 1]
    N.arg0 = a[i + 2] or "sh"
    N.pos = table.move(a, i + 3, #a, 1, {})
    N.ctail = true
    return waited(
      R.strand(N, R.worker("local S=... if not S.keeppid then S.pid=vp.self() end R.eval(S,S.script)", {"fe"}))
    )
  end
  N.file = a[i]
  N.arg0 = a[i] or "sh"
  N.pos = table.move(a, i + 1, #a, 1, {})
  return waited(R.strand(N, R.worker("local S=... S.pid=vp.self() R.main(S)", {"fe"})))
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
    if ok and f ~= "" and vp.stat(f) and vp.access(f, "r") then B["."](S, {".", f}) end
  end
end
function R.main(S)
  if S.bash then return R.bx.main(S) end
  shprofiles(S)
  local src
  if S.dialect == "dsh" and not S.prompt then vp.acct3() end
  if S.script then
    src = S.script
  elseif S.file then
    if S.dshauto and S.file:find("%.dsh$") and S.dialect == "sh" then S.dialect = "dsh" end
    if S.dialect == "dsh" then vp.acct3() end
    local re, rd
    src, re, rd = R.source(S, S.file)
    if not src then
      vp.write(2, (S.self0 or "sh") .. ": " .. S.file .. ": "
        .. (rd and tostring(re) or "cannot open" .. (re and ": " .. tostring(re) or "")) .. "\n")
      error({k = "exit", n = 2, err = true}, 0)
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

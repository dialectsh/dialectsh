-- SPDX-License-Identifier: MIT
-- rt/bash_complete.lua: programmable completion and enable.
local R, vp = R, vp
local X = R.need("bash")
local BB = X.BB
local concat, sort = table.concat, table.sort
local sub, find, match, gsub = string.sub, string.find, string.match, string.gsub
local say, scalar = X.say, X.scalar
local Options = R.need("bash_options")
local out = Options.out
local LONGO = Options.LONGO
local SHOPTS = Options.SHOPTS
local SIGN = R.need("bash_traps").SIGN

-- programmable completion's builtins: compgen generates what bash would (scripts use it to list functions,
-- variables, words), complete keeps specifications and prints them as bash does, compopt changes their options.
-- Nothing completes on TAB from them here: that is the interactive frontend's business
local CGBUILTINS, CGKEYWORDS = X.CGBUILTINS, X.CGKEYWORDS
-- the builtins by name (completion at the prompt)
function X.cgnames()
  local o = {}
  for _, n in ipairs(CGBUILTINS) do
    o[n] = "builtin"
  end
  return o
end
local CGHELP = {"!", "%", "(( ... ))", ".", ":", "[", "[[ ... ]]", "alias", "bg", "bind", "break", "builtin", "caller", "case",
  "cd", "command", "compgen", "complete", "compopt", "continue", "coproc", "declare", "dirs", "disown", "echo", "enable", "eval",
  "exec", "exit", "export", "false", "fc", "fg", "for", "for ((", "function", "getopts", "hash", "help", "history", "if", "jobs",
  "kill", "let", "local", "logout", "mapfile", "popd", "printf", "pushd", "pwd", "read", "readarray", "readonly", "return",
  "select", "set", "shift", "shopt", "source", "suspend", "test", "time", "times", "trap", "true", "type", "typeset", "ulimit",
  "umask", "unalias", "unset", "until", "variables", "wait", "while", "{ ... }"}
-- the actions: by letter, and every one in the order bash generates and (for those without a letter) prints them
local CGLETTER = {a = "alias", b = "builtin", c = "command", d = "directory", e = "export", f = "file", g = "group", j = "job",
  k = "keyword", s = "service", u = "user", v = "variable"}
local CGLETTERS = "abcdefgjksuv"
local CGACTIONS = {"alias", "arrayvar", "binding", "builtin", "command", "directory", "disabled", "enabled", "export", "file",
  "function", "group", "helptopic", "hostname", "job", "keyword", "running", "service", "setopt", "shopt", "signal", "stopped",
  "user", "variable"}
local CGACTION = {}
for _, n in ipairs(CGACTIONS) do
  CGACTION[n] = true
end
local CGOPTS = {"bashdefault", "default", "dirnames", "filenames", "noquote", "nosort", "nospace", "plusdirs"}
local CGOPT = {}
for _, n in ipairs(CGOPTS) do
  CGOPT[n] = true
end
-- -D, -E and -I are kept among the commands under names no command has (they list in the same table order)
local CGSPECIAL = {D = "_DefaultCmD_", E = "_EmptycmD_", I = "_InitialWorD_"}
local CGSHOWN = {_DefaultCmD_ = "-D", _EmptycmD_ = "-E", _InitialWorD_ = "-I"}

local function cgsignals()
  local o = {"EXIT"}
  for n = 1, 64 do
    if SIGN[n] then
      o[#o + 1] = "SIG" .. SIGN[n]
    elseif n == 32 or n == 33 then
      o[#o + 1] = "SIGJUNK(" .. n .. ")"
    end
  end
  o[#o + 1] = "DEBUG"
  o[#o + 1] = "ERR"
  o[#o + 1] = "RETURN"
  return o
end
-- the first field of each line of a file (comments and blank lines skipped); all of a hosts line's names
local function cgfile(path, all, sep)
  local o, text = {}, R.source(R.cur, path)
  if not text then
    return o
  end
  for l in text:gmatch("([^\n]*)\n?") do
    l = gsub(l, "#.*", "")
    if sep then
      local n = match(l, "^([^" .. sep .. "]+)")
      if n then
        o[#o + 1] = n
      end
    elseif all then
      local k = 0
      for w in l:gmatch("%S+") do
        k = k + 1
        if k > 1 or not find(w, "^%d") then
          o[#o + 1] = w
        end
      end
      -- (an address is passed over when it starts with a digit, as bash does: ::1 and ff02::1 are names to it)
    else
      local n = match(l, "^(%S+)")
      if n then
        o[#o + 1] = n
      end
    end
  end
  return o
end
local function sortedkeys(t, keep)
  local o = {}
  for k, v in pairs(t or {}) do
    if not keep or keep(k, v) then
      o[#o + 1] = k
    end
  end
  sort(o)
  return o
end
local function isset(r)
  return r and (r.v ~= nil or (r.a and next(r.a)) or (r.A and next(r.A))) and true or false
end
-- files (and with d only directories) matching word: in directory order, . and .. only for a word whose last part
-- starts with a dot, ~/ kept as written
local function cgfiles(S, word, d, exec)
  local shown, real = word, word
  if sub(word, 1, 2) == "~/" then
    local h = scalar(S, "HOME") or vp.homedir() or ""
    real = h .. sub(word, 2)
  end
  local dir, base = match(real, "^(.*/)([^/]*)$")
  if not dir then
    dir, base = "", real
  end
  local sdir = sub(shown, 1, #shown - #base)
  local cwd = S.cwd or vp.getcwd()
  local list = vp.readdir(dir == "" and cwd or (sub(dir, 1, 1) == "/" and dir or cwd .. "/" .. dir)) or {}
  local o = {}
  for _, n in ipairs(list) do
    if sub(n, 1, #base) == base and ((n ~= "." and n ~= "..") or sub(base, 1, 1) == ".") then
      local p = dir .. n
      if sub(p, 1, 1) ~= "/" then
        p = cwd .. "/" .. p
      end
      local st = vp.stat(p)
      local isd = st and st.type == "d"
      if (not d or isd) and (not exec or isd or vp.access(p, "x")) then
        o[#o + 1] = sdir .. n
      end
    end
  end
  return o
end
local function cgprefix(list, word)
  local o = {}
  for _, n in ipairs(list) do
    if sub(n, 1, #word) == word then
      o[#o + 1] = n
    end
  end
  return o
end
local CGGEN = {
  alias = function(S, w)
    return cgprefix(sortedkeys(S.aliases), w)
  end,
  arrayvar = function(S, w)
    return cgprefix(sortedkeys(S.vars, function(_, r)
      return (r.a or r.A) and (isset(r) or not r.decl)
    end), w)
  end,
  binding = function()
    return {}
  end,
  builtin = function(S, w)
    return cgprefix(CGBUILTINS, w)
  end,
  enabled = function(S, w)
    return cgprefix(CGBUILTINS, w)
  end,
  disabled = function()
    return {}
  end,
  directory = function(S, w)
    return cgfiles(S, w, true)
  end,
  export = function(S, w)
    return cgprefix(sortedkeys(S.vars, function(_, r)
      return r.x and isset(r)
    end), w)
  end,
  file = function(S, w)
    return cgfiles(S, w)
  end,
  ["function"] = function(S, w)
    return cgprefix(sortedkeys(S.funcs), w)
  end,
  group = function(S, w)
    return cgprefix(cgfile("/etc/group", false, ":"), w)
  end,
  user = function(S, w)
    return cgprefix(cgfile("/etc/passwd", false, ":"), w)
  end,
  helptopic = function(S, w)
    return cgprefix(CGHELP, w)
  end,
  hostname = function(S, w)
    local f = scalar(S, "HOSTFILE")
    return cgprefix(cgfile(f and f ~= "" and f or "/etc/hosts", true), w)
  end,
  keyword = function(S, w)
    return cgprefix(CGKEYWORDS, w)
  end,
  service = function(S, w)
    local f = vp.stat("/etc/services") and "/etc/services" or "/usr/etc/services"
    return cgprefix(cgfile(f), w)
  end,
  setopt = function(S, w)
    return cgprefix(LONGO, w)
  end,
  shopt = function(S, w)
    return cgprefix(SHOPTS, w)
  end,
  signal = function(S, w)
    return cgprefix(cgsignals(), w)
  end,
  variable = function(S, w)
    return X.varnames(S, w)
  end,
}
local function cgjobs(S, w, want)
  local o = {}
  for _, j in ipairs(S.jobs or {}) do
    local stopped = not j.st and vp.stopped(j.id)
    local done = j.st ~= nil
    if want == "job" or (want == "running" and not stopped and not done) or (want == "stopped" and stopped) then
      local n = match(j.text or "", "^%s*(%S+)")
      if n and sub(n, 1, #w) == w then
        o[#o + 1] = n
      end
    end
  end
  return o
end
CGGEN.job = function(S, w)
  return cgjobs(S, w, "job")
end
CGGEN.running = function(S, w)
  return cgjobs(S, w, "running")
end
CGGEN.stopped = function(S, w)
  return cgjobs(S, w, "stopped")
end
-- commands: aliases, keywords, functions, builtins, then each PATH directory's executables in directory order (a
-- name found twice is listed twice); a word with a slash: executables and directories by path
CGGEN.command = function(S, w)
  if find(w, "/", 1, true) then
    return cgfiles(S, w, false, true)
  end
  local o = {}
  for _, g in ipairs({"alias", "keyword", "function", "builtin"}) do
    for _, n in ipairs(CGGEN[g](S, w)) do
      if not (g == "builtin" and S.bdisabled and S.bdisabled[n]) then
        o[#o + 1] = n
      end
    end
  end
  for d in ((scalar(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
    d = R.tildepath(S, d)
    d = d == "" and "." or d
    for _, n in ipairs(vp.readdir(d) or {}) do
      if n ~= "." and n ~= ".." and sub(n, 1, #w) == w then
        local p = d .. "/" .. n
        local st = vp.stat(p)
        if st and st.type ~= "d" and vp.access(p, "x") then
          o[#o + 1] = n
        end
      end
    end
  end
  return o
end

-- the options complete and compgen share: a spec {opts = {}, acts = {}, G, W, P, S, X, F, C}
local function cgusage(S, name)
  if name == "compgen" then
    vp.write(2, "compgen: usage: compgen [-V varname] [-abcdefgjksuv] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [word]\n")
  else
    vp.write(2, "complete: usage: complete [-abcdefgjksuv] [-pr] [-DEI] [-o option] [-A action] [-G globpat] [-W wordlist] [-F function] [-C command] [-X filterpat] [-P prefix] [-S suffix] [name ...]\n")
  end
  return 2
end
local function cgparse(S, a, name)
  local sp, fl, i = {opts = {}, acts = {}}, {}, 2
  local takes = {o = true, A = true, G = true, W = true, F = true, C = true, X = true, P = true, S = true, V = name == "compgen"}
  local flags = name == "compgen" and "" or "prDEI"
  while a[i] and match(a[i], "^%-.") do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    end
    local k = 2
    while k <= #x do
      local c = sub(x, k, k)
      if takes[c] then
        local v = sub(x, k + 1)
        if v == "" then
          i = i + 1
          v = a[i]
        end
        if v == nil then
          say(S, name .. ": -" .. c .. ": option requires an argument")
          return nil, cgusage(S, name)
        end
        if c == "o" then
          if not CGOPT[v] then
            say(S, name .. ": " .. v .. ": invalid option name")
            return nil, 2
          end
          sp.opts[v] = true
        elseif c == "A" then
          if not CGACTION[v] then
            say(S, name .. ": " .. v .. ": invalid action name")
            return nil, 2
          end
          sp.acts[v] = true
        elseif c == "V" then
          fl.V = v
        else
          sp[c] = v
        end
        k = #x + 1
      elseif CGLETTER[c] then
        sp.acts[CGLETTER[c]] = true
        k = k + 1
      elseif find(flags, c, 1, true) then
        fl[c] = true
        k = k + 1
      else
        say(S, name .. ": -" .. c .. ": invalid option")
        return nil, cgusage(S, name)
      end
    end
    i = i + 1
  end
  return sp, fl, i
end
local function sq(s)
  return "'" .. gsub(s, "'", "'\\''") .. "'"
end
local function cgshow(name, sp)
  local o = {"complete"}
  for _, n in ipairs(CGOPTS) do
    if sp.opts[n] then
      o[#o + 1] = "-o " .. n
    end
  end
  for k = 1, #CGLETTERS do
    local c = sub(CGLETTERS, k, k)
    if sp.acts[CGLETTER[c]] then
      o[#o + 1] = "-" .. c
    end
  end
  for _, n in ipairs(CGACTIONS) do
    local lettered = false
    for _, v in pairs(CGLETTER) do
      if v == n then
        lettered = true
      end
    end
    if sp.acts[n] and not lettered then
      o[#o + 1] = "-A " .. n
    end
  end
  for _, c in ipairs({"G", "W", "P", "S", "X", "C"}) do
    if sp[c] then
      o[#o + 1] = "-" .. c .. " " .. sq(sp[c])
    end
  end
  if sp.F then
    o[#o + 1] = "-F " .. X.xq(sp.F)
  end
  o[#o + 1] = CGSHOWN[name] or X.xq(name)
  return concat(o, " ") .. "\n"
end
local function cgtable(S)
  local t = S.compspecs
  if not t then
    t = {A = {}, K = {}, Hnb = 512}
    S.compspecs = t
  end
  return t
end

BB.complete = function(S, a)
  local sp, fl, i = cgparse(S, a, "complete")
  if not sp then
    return fl
  end
  local names = {}
  for k = i, #a do
    names[#names + 1] = a[k]
  end
  for _, c in ipairs({"D", "E", "I"}) do
    if fl[c] then
      names = {CGSPECIAL[c]}
      break
    end
  end
  -- (bash: before any spec was ever made, -r of one is no error)
  local made = S.compspecs ~= nil
  local t, st = cgtable(S), 0
  local defines = next(sp.opts) or next(sp.acts) or sp.G or sp.W or sp.P or sp.S or sp.X or sp.F or sp.C
  -- (looking and removing make none)
  if not made and (fl.r or fl.p or #names == 0 and not defines) then
    S.compspecs = nil
  end
  if fl.r and not fl.p then
    -- (-p first)
    if #names == 0 then
      t.A, t.K, t.H = {}, {}, nil
      return 0
    end
    for _, n in ipairs(names) do
      if t.A[n] then
        X.aput(t.A, n, nil)
        X.adel(t, n)
      elseif made then
        say(S, "complete: " .. n .. ": no completion specification")
        st = 1
      end
    end
    return st
  end
  if fl.p or (#names == 0 and not defines) then
    if #names == 0 then
      for _, n in ipairs(X.aorder(t)) do
        out(cgshow(n, t.A[n]))
      end
      return 0
    end
    for _, n in ipairs(names) do
      if t.A[n] then
        out(cgshow(n, t.A[n]))
      else
        say(S, "complete: " .. n .. ": no completion specification")
        st = 1
      end
    end
    return st
  end
  if #names == 0 then
    return cgusage(S, "complete")
  end
  for _, n in ipairs(names) do
    X.aput(t.A, n, sp)
    X.akey(t, n)
  end
  return 0
end
BB.compopt = function(S, a)
  local i, on, off, fl = 2, {}, {}, {}
  while a[i] and match(a[i], "^[-+].") do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    end
    if x == "-o" or x == "+o" or match(x, "^[-+]o.") then
      -- (the name attached or apart)
      local v
      if #x > 2 then
        v = sub(x, 3)
        i = i + 1
      else
        v = a[i + 1]
        i = i + 2
      end
      if not v or not CGOPT[v] then
        say(S, "compopt: " .. tostring(v) .. ": invalid option name")
        return 2
      end
      if sub(x, 1, 1) == "-" then
        on[v] = true
      else
        off[v] = true
      end
    elseif CGSPECIAL[sub(x, 2)] and sub(x, 1, 1) == "-" then
      fl[sub(x, 2)] = true
      i = i + 1
    else
      say(S, "compopt: " .. x .. ": invalid option")
      say(S, "compopt: usage: compopt [-o|+o option] [-DEI] [name ...]")
      return 2
    end
  end
  -- -D, -E or -I (one, in that order) and no names; else the names
  local names = {}
  for _, c in ipairs({"D", "E", "I"}) do
    if fl[c] then
      names[1] = CGSPECIAL[c]
      break
    end
  end
  if #names == 0 then
    for k = i, #a do
      names[#names + 1] = a[k]
    end
  end
  if #names == 0 then
    say(S, "compopt: not currently executing completion function")
    return 1
  end
  local t, st = cgtable(S), 0
  for _, n in ipairs(names) do
    local sp = t.A[n]
    if not sp then
      say(S, "compopt: " .. n .. ": no completion specification")
      st = 1
    else
      local o = {}
      for k in pairs(sp.opts) do
        o[k] = true
      end
      for k in pairs(on) do
        o[k] = true
      end
      for k in pairs(off) do
        o[k] = nil
      end
      local c = {}
      for k, v in pairs(sp) do
        c[k] = v
      end
      c.opts = o
      X.aput(t.A, n, c)
    end
  end
  return st
end
-- -W's words: split at IFS characters outside quotes, then expanded as the words of a command are (braces, ~,
-- parameters, $( ), splitting), without pathname expansion, the shell's operators taken as text
local function cgwords(S, w)
  local ifs = scalar(S, "IFS")
  if ifs == nil then
    ifs = " \t\n"
  end
  local o, k, q = {}, 1, nil
  while k <= #w do
    local c = sub(w, k, k)
    if q == "'" then
      o[#o + 1] = c
      if c == "'" then
        q = nil
      end
    elseif c == "\\" then
      if k < #w then
        o[#o + 1] = sub(w, k, k + 1)
      end
      k = k + 1
    elseif q == '"' then
      o[#o + 1] = c
      if c == '"' then
        q = nil
      end
    elseif c == "'" or c == '"' then
      q = c
      o[#o + 1] = c
    elseif c == "$" and sub(w, k + 1, k + 1) == "(" then
      -- $( ... ) as written (its own quoting inside)
      local d, j = 0, k + 1
      while j <= #w do
        local e = sub(w, j, j)
        if e == "(" then
          d = d + 1
        elseif e == ")" then
          d = d - 1
          if d == 0 then
            break
          end
        end
        j = j + 1
      end
      o[#o + 1] = sub(w, k, j)
      k = j
    elseif ifs ~= "" and find(ifs, c, 1, true) then
      o[#o + 1] = " "
    elseif find(";&|<>() \t\n", c, 1, true) then
      o[#o + 1] = "\\" .. c
    else
      o[#o + 1] = c
    end
    k = k + 1
  end
  if q then
    o[#o + 1] = q
  end
  local nm = "__dsh_cgw"
  local ng = S.opts.noglob
  S.opts.noglob = true
  local ok, e = pcall(X.eval, S, nm .. "=(" .. concat(o) .. ")", "compgen", S.line)
  S.opts.noglob = ng
  local r = S.vars[nm]
  S.vars[nm] = nil
  if not ok then
    error(e, 0)
  end
  local l = {}
  if r and r.a then
    for _, ix in ipairs(X.akeys(r.a)) do
      l[#l + 1] = r.a[ix]
    end
  end
  return l
end
-- The initial quote introduces the completion word. Remove it first, then
-- dequote the remaining text without expansion or evaluation.
local function cgdequote(w)
  local first = sub(w, 1, 1)
  local r, q, i = {}, nil, (first == "'" or first == '"') and 2 or 1
  while i <= #w do
    local c = sub(w, i, i)
    if c == "\\" and q ~= "'" then
      local nextc = sub(w, i + 1, i + 1)
      if q == '"' and (nextc == "" or not find('$`"\\\n', nextc, 1, true)) then
        r[#r + 1] = c
      elseif i < #w then
        i = i + 1
        r[#r + 1] = nextc
      end
    elseif c == q then
      q = nil
    elseif not q and (c == "'" or c == '"') then
      q = c
    else
      r[#r + 1] = c
    end
    i = i + 1
  end
  return concat(r)
end
BB.compgen = function(S, a)
  local sp, fl, i = cgparse(S, a, "compgen")
  if not sp then
    return fl
  end
  local word = a[i] or ""
  local prefix = cgdequote(word)
  local gen = sp.G or sp.W or sp.F or sp.C or next(sp.acts) or next(sp.opts)
  local o = {}
  local function add(l)
    for _, n in ipairs(l) do
      o[#o + 1] = n
    end
  end
  for _, n in ipairs(CGACTIONS) do
    if sp.acts[n] then
      add(CGGEN[n](S, (n == "file" or n == "directory" or n == "command") and word or prefix))
    end
  end
  if sp.G then
    local dot = S.shopt.dotglob and "." or nil
    local g
    if X.needwalk(S, sp.G) then
      g = X.walkglob(S, sp.G, dot)
    else
      g = R.shellglob(S, sp.G, (dot or "") .. (X.ismb(S) and "" or "c"))
    end
    add(X.globpost(S, g, sp.G))
  end
  if sp.W then
    add(cgprefix(cgwords(S, sp.W), prefix))
  end
  if sp.F then
    say(S, "compgen: warning: -F option may not work as you expect")
    local f = S.funcs[sp.F]
    if f then
      local CV = {"COMP_LINE", "COMP_POINT", "COMP_CWORD", "COMP_KEY", "COMP_TYPE", "COMP_WORDS"}
      S.vars.COMP_LINE = {v = ""}
      S.vars.COMP_POINT = {v = "0"}
      S.vars.COMP_CWORD = {v = "-1"}
      S.vars.COMP_KEY = {v = "0"}
      S.vars.COMP_TYPE = {v = "0"}
      S.vars.COMP_WORDS = {a = {}}
      local ok, e = pcall(R.callfn, S, f, {sp.F, "compgen", word, ""})
      local fst = S.st
      for _, n in ipairs(CV) do
        S.vars[n] = nil
      end
      local r = S.vars.COMPREPLY
      S.vars.COMPREPLY = nil
      if not ok then
        error(e, 0)
      end
      if fst == 124 then
        r = nil
      end
      if r and r.a then
        for _, ix in ipairs(X.akeys(r.a)) do
          o[#o + 1] = r.a[ix]
        end
      elseif r and r.v then
        o[#o + 1] = r.v
      end
    end
  end
  if sp.C then
    say(S, "compgen: warning: -C option may not work as you expect")
    local nm = "__dsh_cgc"
    local ok, e = pcall(X.eval, S, nm .. "=$(COMP_LINE= COMP_POINT=0 " .. sp.C .. " compgen " .. X.quote(word) .. " '')", "compgen")
    local r = S.vars[nm]
    S.vars[nm] = nil
    if not ok then
      error(e, 0)
    end
    for l in ((r and r.v or "") .. "\n"):gmatch("([^\n]*)\n") do
      if l ~= "" then
        o[#o + 1] = l
      end
    end
  end
  if sp.X then
    local neg = sub(sp.X, 1, 1) == "!" and not (S.shopt.extglob and sub(sp.X, 1, 2) == "!(")
    local p = neg and sub(sp.X, 2) or sp.X
    -- (& is the word, \& an ampersand)
    p = gsub(p, "\\?&", function(m)
      return m == "&" and word or m
    end)
    local k = {}
    for _, n in ipairs(o) do
      local m = X.patmatch(S, p, n) and true or false
      if m == neg then
        k[#k + 1] = n
      end
    end
    o = k
  end
  if sp.P or sp.S then
    for x, n in ipairs(o) do
      o[x] = (sp.P or "") .. n .. (sp.S or "")
    end
  end
  if sp.opts.plusdirs then
    add(cgfiles(S, word, true))
  end
  if #o == 0 and sp.opts.dirnames then
    add(cgfiles(S, word, true))
  end
  if #o == 0 and sp.opts.default then
    add(cgfiles(S, word))
  end
  if fl.V and S.vars[fl.V] and S.vars[fl.V].ro then
    X.rosay(S, fl.V)
    return 1
  end
  if fl.V then
    local r = {a = {}}
    for x, n in ipairs(o) do
      r.a[x - 1] = n
    end
    S.vars[fl.V] = r
  else
    for _, n in ipairs(o) do
      out(n .. "\n")
    end
  end
  if not gen then
    return 0
  end
  return #o > 0 and 0 or 1
end
-- enable: bash's builtins can be disabled (the name then finds a function or a file); none are loaded from files
local CGSPECIALB = {}
for w in (". : break continue eval exec exit export readonly return set shift source times trap unset"):gmatch("%S+") do
  CGSPECIALB[w] = true
end
local CGISB = {}
for _, n in ipairs(CGBUILTINS) do
  CGISB[n] = true
end
BB.enable = function(S, a)
  local fl, i = {}, 2
  while a[i] and match(a[i], "^%-.") do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    end
    local k = 2
    while k <= #x do
      local c = sub(x, k, k)
      if c == "f" then
        local v = sub(x, k + 1)
        if v == "" then
          i = i + 1
          v = a[i]
        end
        if not v then
          say(S, "enable: -f: option requires an argument")
          return 2
        end
        -- (sleep, mkdir ...: the utilities that bash has as loadable builtins too)
        local known = a[i + 1] and vp.isapplet(a[i + 1])
        local m = R.need("hints").text("bash", "enable: -f", known and "enable: -f" or "enable: -f NAME", S)
        say(S, (m:gsub("NAME", known and a[i + 1] or "NAME")))
        return 1
      elseif find("adnps", c, 1, true) then
        fl[c] = true
        k = k + 1
      else
        say(S, "enable: -" .. c .. ": invalid option")
        vp.write(2, "enable: usage: enable [-a] [-nps] [name ...]\n")
        return 2
      end
    end
    i = i + 1
  end
  S.bdisabled = S.bdisabled or {}
  local off = S.bdisabled
  if not a[i] or fl.p then
    for _, n in ipairs(CGBUILTINS) do
      if (not fl.s or CGSPECIALB[n]) and (fl.a or (fl.n and off[n]) or (not fl.n and not off[n])) then
        out("enable " .. (off[n] and "-n " or "") .. n .. "\n")
      end
    end
    return 0
  end
  local st = 0
  for k = i, #a do
    local n = a[k]
    if fl.d then
      say(S, "enable: " .. n .. ": not dynamically loaded")
      st = 1
    elseif not CGISB[n] then
      say(S, "enable: " .. n .. ": not a shell builtin")
      st = 1
    elseif fl.n then
      off[n] = true
    else
      off[n] = nil
    end
  end
  return st
end
CGGEN.enabled = function(S, w)
  local off = S.bdisabled or {}
  local o = {}
  for _, n in ipairs(CGBUILTINS) do
    if not off[n] then
      o[#o + 1] = n
    end
  end
  return cgprefix(o, w)
end
CGGEN.disabled = function(S, w)
  local off = S.bdisabled or {}
  local o = {}
  for _, n in ipairs(CGBUILTINS) do
    if off[n] then
      o[#o + 1] = n
    end
  end
  return cgprefix(o, w)
end

return {
  sortedkeys = sortedkeys,
}

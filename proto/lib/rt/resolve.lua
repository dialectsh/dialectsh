-- SPDX-License-Identifier: MIT
-- rt/resolve.lua: what a command name is: the builtin table, the applet tables and what each built-in utility
-- accepts, the utilities written in Lua (lib/cmd/, loaded through the policy), R.which, R.ownpath and
-- R.resolve. lib/runtime.lua loads it at start, where this code was, so every state has these R functions.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local LIB, libload = DSH_LIB or ".", R.libload
local POL = R.need("policy")
local hooks, NOTMP = POL.hooks, POL.NOTMP
-- commands -----------------------------------------------------------------------
R.builtin = {}
local B = R.builtin
-- history and fc at a prompt (S.editorhist, lib/edit/session.lua). A strand has only the file of it (statecopy in
-- lib/rt/strands.lua), and reads it when the command runs
function R.histbuiltin(S, a)
  local H = R.need("../edit/history")
  local h = S.editorhist
  if getmetatable(h) ~= H then h = H.open(h.path or nil) end
  return h:command(a[1] == "fc" and table.concat(a, " ", 2) or (a[3] and " " or a[2] or ""), a[1] == "fc")
end
R.special = {
  [":"] = 1, ["."] = 1, ["break"] = 1, ["continue"] = 1, eval = 1, exec = 1, exit = 1, export = 1, readonly = 1,
  ["return"] = 1, set = 1, shift = 1, times = 1, trap = 1, unset = 1
}
R.isoall = DSH_CHILD and (not DSH_EMBED or os.getenv("DSH_ISOLATE") == "all")
-- the applet registry (lib/applets.lua; spec/03 "Applets in-process", spec/01 "Phasing out subprocesses"): name ->
-- {stage=, ev={token=true}}. An applet runs in this process, as a thread, only when its row's stage is thread (or test,
-- the runtime's own test applets); any other stage, or no row, runs it as a child: dsh --applet NAME
-- The text is read on first use (a strand reads it while it sets itself up: rt/strands.lua), and a row when its name is
-- first asked for. A read that fails (no memory) leaves nothing behind: the next one tries again
local rows
R.applets = setmetatable({}, {__index = function(t, n)
  rows = rows or assert(libload(LIB .. "/applets.lua", {}))()
  if type(n) ~= "string" or n == "" or n:find("[%s#]") then return nil end
  local st, ev = rows:match("\n[ \t]*" .. n:gsub("%W", "%%%0") .. "[ \t]+(%S+)[ \t]*([^\n]*)")
  if not st then return nil end
  local r = {stage = st, ev = {}}
  for w in ev:gmatch("%S+") do r.ev[w] = true end
  t[n] = r
  return r
end})
function R.inproc(name)
  local r = R.applets[name]
  return r ~= nil and (r.stage == "thread" or r.stage == "test")
end
-- demo applets are partial: argv they cannot honour goes to the real program, never silently ignored
local function noopts(a)
  for i = 2, #a do
    if a[i]:match("^%-.") then return false end
  end
  return true
end
local function only(pat, max)
  return function(a)
    local n = 0
    for i = 2, #a do
      if a[i]:match("^%-.") and not a[i]:match(pat) then
        return false
      elseif not a[i]:match("^%-.") then
        n = n + 1
      end
    end
    return n <= (max or 1e9)
  end
end
-- toybox option strings say what a utility understands (lib/rt/tbopts.lua); anything else goes to the real program
local function tbaccepts(a) return R.need("tbopts").accepts(a) end
-- toybox date keeps its zone to itself (core/tz.c: -u, TZ="..." and Z or +hh:mm in a date string change only its
-- own TZ). An option GNU date lacks too (toybox's -D) is refused by ours as GNU's (lib/rt/tbopts.lua GNUOPTS)
-- toybox sort keeps every line in memory and has no temporary files: -S (--buffer-size), the memory bound GNU sort
-- keeps by spilling to TMPDIR, goes to the host's sort (B5 wave 6; spec/01 rule 6); with none, ours sorts in memory
-- (R.ownok: a call ours can run when no other program of that name is there)
local function sortok(a)
  for i = 2, #a do
    local x = a[i]
    if x == "--" then break end
    if x:match("^%-%-b") or x:match("^%-[^-ktoTS]*S") then return false end
  end
  return true
end
-- the command's TZ (an assignment before it, or the shell's) is the process's: awk's time functions see that one
local function sametz(S, as)
  local tz = R.get(S, "TZ")
  if as then
    for i = 1, #as do
      if as[i][1] == "TZ" then tz = as[i][2] end
    end
  end
  return tz == os.getenv("TZ")
end
-- upstream toybox 0.8.15 bugs, confirmed with a pristine build: fold prints files twice, so lib/cmd/fold.lua stands in
-- (cut's line without a delimiter, printed again for each field, is fixed in our cut.c)
R.accepts = {
  cal = function(a) return false end,
  yes = function(a) return noopts(a) or R.helpcall(a) end,
  sort = function(a) return sortok(a) and tbaccepts(a) end,
  gzip = function(a)
    for i = 2, #a do
      if a[i] ~= "-d" and a[i] ~= "-c" and a[i] ~= "-dc" then return false end
    end
    return true
  end,
  gunzip = function(a) return #a == 1 end,
  zcat = function(a) return #a == 1 end,
  env = function(a) return not (a[2] or ""):match("^%-") end,
  xargs = function(a)
    local i = 2
    while a[i] and a[i]:match("^%-") do
      if a[i] == "-n" or a[i] == "-I" then
        i = i + 2
      else
        return false
      end
    end
    return true
  end
}
-- These utilities parse options outside toybox's option table. Check names
-- before launch, leaving operand syntax and missing values to the utility.
do
  local function names(s)
    local t = {}
    for n in s:gmatch("%S+") do t[n] = true end
    return t
  end
  local awkinfo = names("-version --version --help --usage")
  R.accepts.awk = function(a, as)
    if not DSH_CHILD and not sametz(R.cur, as) then return false end
    local i = 2
    while a[i] do
      local x = a[i]
      if not x:match("^%-.") or x == "--" or awkinfo[x] then break end
      if x:match("^%-[fFv]") then
        if #x == 2 then i = i + 1 end
      elseif x:match("^%-o") or x == "--pretty-print" or x:match("^%-%-pretty%-print=") then
        -- The optional filename is attached, never a separate argument.
      elseif x:match("^%-W") then
        local w = #x == 2 and a[i + 1] or x:sub(3)
        return w == "version" or w == "v" or w == "usage" or w == "help"
      elseif x == "--posix" or x == "--re-interval" or x == "-r" or x == "--lint" or x:match("^%-%-lint=") then
        -- gawk options core/mkawk_gawkopts.lua takes
      elseif x ~= "-b" and x ~= "--characters-as-bytes" and x ~= "--csv" and x ~= "-safe" and not x:match("^%-d%d*$") then
        return false
      end
      i = i + 1
    end
    return true
  end
  local findplain = names([[xdev mount follow delete depth d o or not true false a and noleaf print print0 empty
    nouser nogroup prune executable readable writable quit daystart ls]])
  local findarg = names([[name iname wholename iwholename path ipath lname ilname regextype regex iregex perm
    type xtype atime ctime mtime amin cmin mmin uid gid size links inum mindepth maxdepth user group newer samefile printf
    anewer cnewer]])
  local findexec = names("exec execdir ok okdir")
  R.accepts.find = function(a)
    local i = 2
    while a[i] and a[i]:match("^%-[HLP]+$") do
      i = i + 1
    end
    if a[i] == "--" then i = i + 1 end
    while a[i] do
      local n = a[i]:match("^%-(.+)")
      if n then
        if findarg[n] or n:match("^newer[Bmac][tBmac]$") then
          i = i + 1
        elseif findexec[n] then
          repeat
            i = i + 1
          until not a[i] or a[i] == ";" or a[i] == "+" and a[i - 1] == "{}"
        elseif not findplain[n] then
          return false
        end
      end
      i = i + 1
    end
    return true
  end
  local ddargs = names("bs ibs obs count if of seek skip")
  local ddflags = {
    conv = names("fsync noerror notrunc sync nocreat ucase lcase"),
    iflag = names("count_bytes direct skip_bytes fullblock"), oflag = names("append direct seek_bytes sync dsync")
  }
  R.accepts.dd = function(a)
    for i = 2, #a do
      local k, v = a[i]:match("^([^=]+)=(.*)$")
      if ddflags[k] then
        for flag in (v .. ","):gmatch("([^,]*),") do
          if not ddflags[k][flag] then return false end
        end
      elseif k == "status" then
        if v ~= "none" and v ~= "noxfer" and v ~= "progress" then return false end
      elseif not ddargs[k] and a[i] ~= "--" then
        return false
      end
    end
    return tbaccepts(a)
  end
end
setmetatable(R.accepts, {__index = function() return tbaccepts end})
R.ownok = {sort = tbaccepts}
-- not as threads
R.never = {sh = true, nohup = true, watch = true, chroot = true}
-- always a process of its own: nohup's command outlives the shell, which would take a strand along. Or for some calls:
-- awk with another TZ than this process's
R.ownproc = {nohup = function() return true end, awk = function(S, as) return not sametz(S, as) end}
-- with a policy, utilities written in Lua open files through the open record
-- (io.open by the open record: the file is opened with the mode's first letter, asked as a read and write when the
-- mode has +, then reopened through its descriptor with the mode itself)
local function xopen(p, m)
  m = m or "r"
  if type(m) ~= "string" or not m:match("^[rwa]%+?b*$") then
    error("bad argument #2 to 'open' (invalid mode)", 2)
  end
  local k = m:sub(1, 1)
  local h, e, no = R.open(R.cur, p, k, m:find("+", 1, true) and "<>" or nil)
  if not h then
    return nil, p .. ": " .. (e == true and "Permission denied" or tostring(e)), e == true and 13 or no
  end
  local f, e2, n2 = io.open("/proc/thread-self/fd/" .. h, m)
  vp.close(h)
  return f, e2, n2
end
-- (io.tmpfile: a new file without a name in TMPDIR, asked once as an exclusive write in that directory; R.opentmp)
local function xtmpfile()
  local d = R.get(R.cur, "TMPDIR")
  if not d or d == "" then d = "/tmp" end
  local h, e, no = R.opentmp(R.cur, d, true)
  if not h then
    if e == true then e, no = "Permission denied", 13 end
    return nil, "io.tmpfile: " .. (NOTMP[no] and e or d .. ": " .. tostring(e)), no
  end
  local f, e2, n2 = io.open("/proc/thread-self/fd/" .. h, "w+b")
  vp.close(h)
  return f, e2, n2
end
-- (io.input and io.output with a file name open it as io.open does; a file or nothing passes through)
local function xstd(fn, m)
  return function(x, ...)
    if type(x) ~= "string" then return fn(x, ...) end
    local f, e = xopen(x, m)
    if not f then error(e, 2) end
    return fn(f)
  end
end
-- (the "dfs" module, os.remove, os.rename and the modules R.need loads: lib/rt/cmdguard.lua). -> the chunk and the
-- R to call it with, or nil and why
local function cmdload(path)
  if #hooks == 0 then
    local f, e = libload(path)
    return f, f and R or e
  end
  -- (no utility of ours in Lua: nothing is loaded to say so)
  if not vp.libhas(path) then return nil end
  local G = R.need("cmdguard")
  local E
  E = setmetatable({
    os = G.os, require = G.require,
    vp = setmetatable({
      open = function(p, m)
        local h, e, no = R.open(R.cur, p, m)
        if e == true then return nil, "Permission denied", 13 end
        return h, e, no
      end,
      askreplace = function(p) return R.askreplace(R.cur, p) end
    }, {__index = vp}),
    io = setmetatable({
      open = xopen,
      tmpfile = xtmpfile,
      input = xstd(io.input, "r"),
      output = xstd(io.output, "w"),
      lines = function(p, ...)
        if p == nil then return io.lines(nil, ...) end
        local h, e = R.open(R.cur, p, "r")
        if not h then error(p .. ": " .. (e == true and "Permission denied" or tostring(e)), 2) end
        local ok, a, b, c, d = pcall(io.lines, "/proc/thread-self/fd/" .. h, ...)
        vp.close(h)
        if not ok then error(a, 2) end
        return a, b, c, d
      end
    }, {__index = io}),
    loadfile = function(p, m, e) return loadfile(p, m, e or E) end
  }, {__index = _G})
  E.R = G.runtime(E)
  local f, e = vp.libload(path, E)
  return f, f and E.R or e
end
-- utilities written in Lua: fn(S,argv)->status
R.luacmd = {}
-- A prepare-only module keeps native command resolution and isolation. Its
-- argument and descriptor changes run only inside the launched utility.
R.prepareapplet = {}
local ttyreader = {}
-- the utilities written in Lua that answer --help and --version themselves; every other one is answered here when
-- either is its first argument, as the GNU programs do, so neither is ever read as an operand (a file, a command)
local OWNHELP = {}
for n in ([[cmp cp cpio dialectsh-jq diff diff3 egrep envsubst fgrep grep gunzip gzexe gzip hexdump httpd iconv join
    jq more numfmt patch ps sdiff sed tar uncompress zcat zcmp zdiff zegrep zfgrep zforce zgrep zless zmore znew]]):gmatch("%S+") do
  OWNHELP[n] = true
end
-- -> whether the call a is NAME --help or NAME --version
function R.helpcall(a) return a[2] == "--help" or a[2] == "--version" end
local function generichelp(k, a)
  if a[2] == "--version" then
    vp.write(1, k .. " (dialectsh) " .. R.VERSION .. "\n")
  else
    vp.write(1, "Usage: " .. k .. " [OPTION]... [ARGUMENT]...\n" .. "dialectsh's " .. k .. " reads the options of the GNU or "
      .. "POSIX " .. k .. " that scripts use; one it does not support is refused with a message.\n")
  end
  return 0
end
do
  -- lazy: lib/cmd/NAME.lua returns {run=fn(S,argv)->status, accepts=fn(argv)->bool}; loaded on first use
  local none = {}
  setmetatable(R.luacmd, {
    __index = function(t, k)
      if none[k] or type(k) ~= "string" or not k:match("^[%w_%-]+$") then return nil end
      local path = LIB .. "/cmd/" .. k .. ".lua"
      local f, e = cmdload(path)
      if not f then
        if not vp.libhas(path) then
          none[k] = true
          return nil
        end
        -- ours, but broken: it fails loudly, never quietly replaced by another implementation
        local run = function()
          vp.write(2, "dialectsh: " .. k .. ": built-in utility cannot load: " .. tostring(e) .. "\n")
          return 126
        end
        rawset(t, k, run)
        return run
      end
      local m = f(e, k)
      if type(m) == "table" and m.prepare then R.prepareapplet[k] = m.prepare end
      if type(m) ~= "table" or not m.run then
        none[k] = true
        return nil
      end
      ttyreader[k] = m.ttyreader
      local run = m.run
      if not OWNHELP[k] then
        local own = run
        run = function(S, a)
          if R.helpcall(a) then return generichelp(k, a) end
          return own(S, a)
        end
      end
      if m.accepts then
        R.accepts[k] = m.accepts
        -- reached only when R.exec found no external program to hand an unsupported call to: fail loudly, never differ
        -- silently
        local own = run
        run = function(S, a)
          local ok, acc = pcall(m.accepts, a)
          if ok and not acc and not (R.helpcall(a) and not OWNHELP[k]) then
            vp.write(2, k .. ": option or input not supported by the built-in " .. k .. " (and no external " .. k
              .. " found)\n")
            return m.unsupported_status or 2
          end
          return own(S, a)
        end
      end
      -- an exit raised inside a command line is that command's status, not the shell's; an error of the utility's own
      -- (a string: damaged input it did not foresee) ends the utility with status 2 and a message, not the shell
      local inner = run
      run = function(S, a)
        local ok, r = pcall(inner, S, a)
        if ok then return r end
        if type(r) == "table" and r.k == "exit" and not r.lvl then return r.n end
        if type(r) ~= "table" then
          vp.write(2, k .. ": " .. tostring(r):gsub("^.-/lib/cmd/[%w_]+%.lua:%d+: ", "") .. "\n")
          return 2
        end
        error(r, 0)
      end
      run = R.need("utilout").checked(k, run)
      rawset(t, k, run)
      return run
    end
  })
end
-- -> the path, and (bash) whether an entry naming the working directory came before the one it was found in, and
-- whether that one does
-- (bash: EXECIGNORE's patterns, : between them, name files a search passes over)
function R.execignored(S, p)
  local xi = S.bash and R.get(S, "EXECIGNORE")
  if xi and xi ~= "" then
    for pt in (xi .. ":"):gmatch("([^:]*):") do
      if pt ~= "" and R.bx.patmatch(S, pt, p) then return true end
    end
  end
  return false
end
-- (bash: a PATH or CDPATH entry starting with ~ names a home directory, as when assigned unquoted)
function R.tildep(S, d)
  if not S.bash then return d end
  local u, rest = d:match("^~([^/]*)(.*)$")
  if not u then return d end
  local h = R.tilde(S, u)
  if h == nil or h == "~" .. u then return d end
  return h .. rest
end
-- (a PATH entry: not in posix mode, bash)
function R.tildepath(S, d)
  if S.opts.posix then return d end
  return R.tildep(S, d)
end
-- the binary this process runs, as stat sees it: a PATH entry with its device and inode is this program (a symlink or
-- a hard link to it)
function R.selfstat()
  local s = R.self
  if s == nil then
    s = vp.stat("/proc/self/exe") or false
    R.self = s
  end
  return s
end
function R.isself(p, st)
  local s, me = st or vp.stat(p), R.selfstat()
  return (s and me and s.ino == me.ino and s.dev == me.dev) or false
end
-- -> the path, (bash) the two working-directory flags below, whether the file is this program, and whether
-- the search crossed a relative directory. other: pass over
-- files that are this program (an implementation other than ours, to hand a call over to)
-- For sh execution, remember an unusable candidate for status 126 on a miss.
function R.which(S, name, other, diagnose)
  local denied
  if name:find("/", 1, true) then
    if vp.access(name, "f") then return name end
    if not S.zsh or not R.bx.Z.opt(S, "pathdirs") or name:match("^/") or name:match("^%.%.?/") then
      return false
    end
  end
  local dot, relative = false, false
  local function isdot(b)
    if b == "." then return true end
    local x, y = vp.stat(b), vp.stat(".")
    return (x and y and x.ino == y.ino and x.dev == y.dev) or false
  end
  local unset = R.get(S, "PATH") == nil
  local function ign(p) return R.execignored(S, p) end
  for d in ((R.get(S, "PATH") or (S.bash and "" or "/usr/bin:/bin")) .. ":"):gmatch("([^:]*):") do
    -- (bash: dir/ gives dir/name; with PATH unset the name itself, found in the working directory)
    d = R.tildepath(S, d)
    local b = d == "" and "." or d
    local p = (S.bash and unset) and name or b .. ((S.bash and b:sub(-1) == "/") and "" or "/") .. name
    if b:sub(1, 1) ~= "/" then relative = true end
    if vp.access(p, "x") or (#hooks == 0 and vp.access(p, "f") and R.need("noexec").script(p)) then
      local s = vp.stat(p)
      if s and s.type == "f" and not ign(p) then
        local me = R.selfstat()
        me = me and s.ino == me.ino and s.dev == me.dev
        if not (me and other) then return p, dot, S.bash and b:sub(1, 1) ~= "/" and isdot(b), me, relative end
      end
    end
    if diagnose and not denied and vp.access(p, "f") then denied = "Permission denied" end
    if S.bash and not dot and b:sub(1, 1) ~= "/" then dot = isdot(b) end
  end
  return nil, denied
end
-- a name quoted as GNU utilities quote it in messages: ‘x’ under a UTF-8 locale, else 'x'
function R.lquote(S, s)
  local l = (R.get(S, "LC_ALL") or R.get(S, "LC_MESSAGES") or R.get(S, "LANG") or ""):upper()
  if l:match("UTF%-?8") then return "\u{2018}" .. s .. "\u{2019}" end
  return "'" .. s .. "'"
end
-- why the system would not run the command c for a utility that starts one: the reason in its words and the status,
-- 126 for a file found that will not run and 127 for none; nil when it runs
function R.cannotrun(S, c)
  local kind, path = R.resolve(S, c, "util")
  if kind and kind ~= "external" then return nil end
  if kind then
    if type(path) ~= "string" then path = c end
    local st = vp.stat(path)
    if st and st.type == "f" and (vp.access(path, "x") or #hooks == 0 and R.need("noexec").script(path)) then
      local fd, _, _, _, head = vp.execrec(path)
      if fd then vp.close(fd) end
      local interp = head and head:match("^#![ \t]*([^%s%z]+)")
      if not interp or vp.stat(interp) or R.shebang(path, head, S) ~= "other" then return nil end
      return "No such file or directory", 127
    end
  end
  if c == "" then
    return "No such file or directory", 127
  elseif c:find("/", 1, true) then
    if vp.stat(c) then return "Permission denied", 126 end
    -- (a path through a file that is no directory)
    local q = c:sub(1, 1) == "/" and "" or "."
    for x in c:gmatch("[^/]+") do
      q = q .. "/" .. x
      local t = vp.stat(q)
      if not t then break end
      if t.type ~= "d" then return "Not a directory", 126 end
    end
  else
    for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
      if vp.stat((d == "" and "." or d) .. "/" .. c) then return "Permission denied", 126 end
    end
  end
  return "No such file or directory", 127
end
local function sysp(p) return p:match("^/usr/s?bin/+[^/]+$") ~= nil or p:match("^/s?bin/+[^/]+$") ~= nil end
-- (spec/01, "Finding a shipped utility on PATH") a name we ship a utility for: the first file of that name on PATH ->
-- its path, and
-- whether ours runs in its place (the file is this program, or the system's own copy in /usr/bin or /bin); nil: none
-- on PATH; third, whether it is this program. A bash hash entry h stands for the search; other shells keep the answer
-- per PATH value until a PATH change or hash -r. sh also remembers external commands found through
-- relative entries until cd.
function R.ownpath(S, name, h, diagnose)
  if h then
    if h.me == nil then
      local s, me = vp.stat(h.p), R.selfstat()
      h.me = (s and me and s.ino == me.ino and s.dev == me.dev) or false
    end
    return h.p, h.me or sysp(h.p), h.me
  end
  -- (bash: its hash table; nu has none and writes $env.PATH itself: searched each time, as nu does)
  if S.bash or S.bashpath or S.dialect == "nu" then
    local p, _, _, me = R.which(S, name)
    if not p then return nil end
    return p, me or sysp(p), me
  end
  local path = R.get(S, "PATH")
  local c = S.owncache
  if not c or c.path ~= path then
    c = {path = path, t = {}}
    S.owncache = c
  end
  local e = c.t[name]
  if e and S.dialect == "sh" then
    local st = vp.stat(e[1])
    if not st or st.type ~= "f" or not vp.access(e[1], "x") then
      c.t[name] = nil
      e = nil
    else
      -- A replacement at the cached path can change whether our utility runs.
      local me = R.isself(e[1], st)
      return e[1], me or sysp(e[1]), me
    end
  end
  if e then return e[1], e[2], e[3] end
  local p, denied, _, me, relative = R.which(S, name, false, diagnose)
  if not p then return nil, nil, nil, denied end
  e = {p, me or sysp(p), me, external = diagnose}
  if not relative then
    c.t[name] = e
  elseif diagnose then
    c.relative = true
    e.relative = true
    c.t[name] = e
  end
  return p, e[2], me
end
-- pluggable order. nofunc: no function; "exec": the exec builtin's (no function or builtin of the shell); "util": a
-- command a utility starts (env, nohup: as exec, and found on the PATH it has, never through the shell's hash table)
function R.resolve(S, name, nofunc, assigns)
  -- A NUL can be part of an in-memory zsh function name, never a path for lookup or autoload.
  if name:find("\0", 1, true) then
    if S.zsh and not nofunc and S.funcs[name] then return "function", S.funcs[name] end
    return nil
  end
  local util = nofunc == "util" or nofunc == "exec"
  local off = S.bash and S.bdisabled and S.bdisabled[name]
  -- env can build a separate state for the command, even an empty one with -i.
  if nofunc == "util" and S ~= R.cur and R.cur then S.bashpath = R.cur.bash or R.cur.bashpath end
  local bashlookup = S.bash or util and S.bashpath
  if bashlookup then
    if S.opts.posix and not util and not off and R.bx.PSPECIAL[name] and (R.bx.BB[name] or B[name]) then
      return "builtin", R.bx.BB[name] or B[name]
    end
    -- (zsh: a function marked for autoload is read from $fpath when first called; zsh's own builtins come first)
    if S.zsh and not nofunc and not S.funcs[name] and S.zauto and S.zauto[name] then
      R.bx.Z.autoload(S, name)
      -- (marked, and no file for it: told as zsh tells it, or refused for the completion and prompt systems)
      if not S.funcs[name] and S.zauto[name] and not R.bx.ZB[name] then return "builtin", R.bx.Z.nofile end
    end
    if not nofunc and S.funcs[name] and not (S.opts.posix and name:find("/", 1, true)) then
      return "function", S.funcs[name]
    end
    local bb = not util and not off and (S.zsh and R.bx.ZB[name] or R.bx.BB[name])
    if bb then return "builtin", bb end
    local h = S.hashed and nofunc ~= "util" and R.bx.optset(S, "hashall")
      and not (not util and not off and (B[name] or R.special[name])) and S.hashed.A[name]
    -- (bash: found after an entry naming the working directory, ./NAME is looked at again each time; found in
    -- one, and gone after a cd, it is searched for again)
    if h and not h.set then
      h = R.bx.checkdot(h, name)
      if not h then
        R.bx.aput(S.hashed.A, name, nil)
        R.bx.adel(S.hashed, name)
      end
    end
    if h and (S.shopt.checkhash or S.opts.posix) and not vp.access(h.p, "x") then
      R.bx.aput(S.hashed.A, name, nil)
      R.bx.adel(S.hashed, name)
      h = nil
    end
    -- (bash: a fresh bash state here, hashed or not, for the system's bash or a link to this program; one hash -p
    -- set goes to that program, as does a bash of another place first on PATH)
    if name == "bash" and not (h and h.set) and not os.getenv("DSH_REALBASH") then
      local p, ours = R.ownpath(S, name, h)
      if p then
        if ours then return "lua", R.bx.bashcmd end
        return "external", p
      end
    end
    local ship = R.luacmd[name] or vp.isapplet(name)
    if h and (h.set or not ship) then return "external", h.p end
    if name == "ps" then
      local p = R.which(S, "ps")
      if p and (p:match("^/usr/s?bin/ps$") or p:match("^/s?bin/ps$")) then
        return "lua", function(S, a) return R.bx.pscmd(S, a, p) end
      end
    end
    -- bash finds utilities on PATH: a built-in one stands in only for the system's own copy, or for a link to this
    -- program. A utility only (exec, env) is looked for so also when it is a builtin's name too
    -- (none on PATH: a file there that is not executable is the one named, and says why it does not run, bash)
    if ship and ((not R.special[name] and not B[name]) or off or util) then
      local p, ours, me = R.ownpath(S, name, h)
      if not p then
        p = R.bx.bwhich(S, name, "exec")
        return p and "external" or nil, p
      end
      if not ours then return "external", p end
      if not me and R.bx.collates(S, name, assigns) and (#hooks == 0 or POL.hostfallback()) then
        return "external", p, "collate"
      end
    end
  end
  if R.special[name] and not util and not off then return "special", B[name] end
  if not nofunc and S.funcs[name] and not (S.bash and S.opts.posix and name:find("/", 1, true)) then
    return "function", S.funcs[name]
  end
  if S.dialect == "sh" and not util then
    if name == "typeset" or name == "integer" then return "builtin", R.need("sh_typeset").typeset end
    if name == "print" then return "builtin", R.shprint end
    if name == "builtin" then return "builtin", R.shbuiltin end
    if name == "whence" then return "builtin", R.shwhence end
    if name == "source" then return "builtin", B["."] end
    if name == "chdir" then return "builtin", B.cd end
  end
  if B[name] and not util and not off then return "builtin", B[name] end
  -- history and fc of an input mode, in a pipeline or a $( ) too: the strand has the session's history file
  if S.editorhist and (name == "history" or name == "fc") and not util and not off then return "builtin", R.histbuiltin end
  -- without child mode a quarantined utility is not served
  local own = not os.getenv("DSH_NOAPPLET")
    and (R.luacmd[name] and "lua" or vp.isapplet(name) and (DSH_CHILD or R.inproc(name)) and "applet")
  if own then
    -- (bash decided above) a file of that name earlier on PATH than ours, and not this program, runs instead
    if not bashlookup then
      local p, ours = R.ownpath(S, name)
      if p and not ours then return "external", p end
    end
    if own == "lua" then return "lua", R.luacmd[name] end
    return "applet"
  end
  -- ours not served: a link to this program serves it no better (it would start itself again and again)
  local noself = name ~= "sh" and (R.luacmd[name] or vp.isapplet(name)) and true or nil
  -- Remember external commands by the same rules as shipped utilities.
  -- Utilities search their own environment and explicit paths bypass PATH.
  if S.dialect == "sh" and nofunc ~= "util" and not noself and name ~= "" and not name:find("/", 1, true) then
    local p, _, _, denied = R.ownpath(S, name, nil, true)
    if p then return "external", p end
    return nil, denied
  end
  local p, denied = R.which(S, name, noself, S.dialect == "sh" and not noself and name ~= "")
  if p then return "external", p end
  if denied then return nil, denied end
  if S.bash then
    p = R.bx.bwhich(S, name, "exec")
    if p and not (noself and R.isself(p)) then return "external", p end
  end
end
-- what lib/rt/exec.lua shares: the utilities' terminal readers, filled as each is loaded
return {ttyreader = ttyreader}

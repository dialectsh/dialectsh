-- rt/bash.lua - the bash runtime: what generated bash code calls as R.bx. SPDX-License-Identifier: MIT
-- Written from bash's documented behaviour and black-box comparison with GNU bash (never its sources).
local R, vp = R, vp
local X = {}
local B = R.builtin
local concat, sort, unpack = table.concat, table.sort, table.unpack
local sub, find, match, gsub, byte, char, format = string.sub, string.find, string.match, string.gsub, string.byte, string.char, string.format
local tointeger = math.tointeger
local VB = R.pure("vbuf")
X.BB = {}      -- bash builtins (looked up before the shared ones when S.bash)
local BB = X.BB

local function throw(k, n) error({k = k, n = n}, 0) end
X.throw = throw

-- messages: "$0: line N: text" as bash writes them
local function prefix(S)
  -- (zsh: "zsh:LINE: ", the script's name for a file)
  if S.zsh then local n = S.cname and "zsh" or S.srcfile and S.srcfile ~= "main" and S.srcfile or S.file or "zsh" return n .. ":" .. (S.line or 0) .. ": " end
  local n = S.arg0 or "bash"
  if S.inter then return (match(n, "[^/]*$")) .. ": " end
  if S.srcfile and S.srcfile ~= "main" then n = S.srcfile
  elseif S.file and S.mainsrc and S.mainsrc ~= S.file and S.mainsrc ~= "main" then n = S.mainsrc end -- (-O bash_source_fullpath)
  return n .. ": line " .. (S.line or 0) .. ": "
end
X.prefix = prefix
-- a file's first line (at most 256 bytes read), or nil
function X.headline(p) local f = R.open(R.cur, p, "r") if not f then return nil end local h = vp.read(f, 256) or "" vp.close(f) return (match(h, "^[^\n]*")) end
local function say(S, m) vp.write(2, prefix(S) .. m .. "\n") end
X.say = say
-- an expansion error: the message, then the rest of the current command line is dropped (status 1)
local function abort(S, m, st) say(S, m) error({k = "abort", n = st or 1}, 0) end
X.abort = abort
-- posix mode as POSIXLY_CORRECT says, set or not, once a binding of it came or went (bash)
function X.posixsync(S)
  local r = S.vars.POSIXLY_CORRECT
  local on = r ~= nil and r.v ~= nil
  if on ~= (S.opts.posix and true or false) then X.setopt(S, "posix", on) if not on then S.opts.posix = nil end end
end
-- a negative substring length: the command fails, the shell goes on (posix mode too)
function X.subneg(S, len) say(S, tostring(len) .. ": substring expression < 0") error({k = "abort", n = 1, soft = true}, 0) end
-- a fatal error of a non-interactive shell (unbound variable, ${x?}): status 127
-- (bash exits 127 under -c and 1 running a file; 1 either way with set -e)
-- running a file with an EXIT trap set, bash takes the trap's first DEBUG event while the failing
-- function's frames are still there (line 1 of the trap)
-- the shell ends now with status n, as exit does: the EXIT trap runs where it is, seeing the functions' locals (bash)
function X.exitnow(S, n, e)
  if S.traps[0] and S.traps[0] ~= "" and not S.intrap then R.exitundo(S) S.pipestatus = S.pipestatus or {S.st} S.st = n n = R.runexit(S) end
  e = e or {} e.k = "exit" e.n = n & 255 error(e, 0)
end
local function fatal(S, m, st)
  say(S, m)
  if not S.cname and S.traps[0] and S.traps[0] ~= "" and S.dbg and not S.indebug and X.debug then
    S.line = 1
    pcall(X.debug, S)
    S.skipdbg = true
  end
  -- (with set -e on, tested or not: an exit 1 where it happened, the EXIT trap seeing the locals there, bash)
  if S.opts.errexit and not st and not S.intrap then X.exitnow(S, 1, {err = true, fatal = true}) end
  -- (bash -c: 127 at the top or in a child for one simple command; in a subshell, a substitution, 1)
  local top = (S.subdepth or 0) == 0 or S.simpledepth == S.subdepth
  -- (in the EXIT trap: the status the shell was leaving with)
  error({k = "exit", n = st or S.intrap or (S.cname and not S.inter and top and 127 or 1), err = true, fatal = true}, 0)
end
X.fatal = fatal

-- variables -----------------------------------------------------------------------------
-- a record: {v=scalar} | {a={[i]=v}} indexed | {A={[k]=v},K={keys in order}} associative; attributes x ro i lc uc
local function isname(n) return match(n, "^[%a_][%w_]*$") ~= nil end
X.isname = isname

local function akeys(a) local k = {} for i in pairs(a) do k[#k + 1] = i end sort(k) return k end
X.akeys = akeys
-- the highest index of an indexed array (-1: none), remembered per table for a+=( ) in a loop. Checked on each use:
-- the element is still there and none follows it, so a write anywhere that extends the array in order is seen; a
-- write that leaves a gap above it forgets it (X.AMAX[t] = nil)
local AMAX = setmetatable({}, {__mode = "k"})
X.AMAX = AMAX
local function amax(a)
  local m = AMAX[a]
  if m == nil or a[m] == nil then m = -1 for i in pairs(a) do if i > m then m = i end end
  else while a[m + 1] ~= nil do m = m + 1 end end
  if m >= 0 then AMAX[a] = m else AMAX[a] = nil end
  return m
end
X.amax = amax
-- (zsh typeset -U: an array keeps the first of equal elements, after every change to it; the mark is the variable's
-- own, so it goes with a local's scope and with unset)
function X.zuniq(r)
  if not (r and r.U and r.a) then return end
  local seen, l, dup = {}, {}, false
  for _, k in ipairs(akeys(r.a)) do local v = r.a[k] if seen[v] then dup = true else seen[v] = true l[#l + 1] = v end end
  if not dup then return end
  local a = {} for k, v in ipairs(l) do a[k - 1] = v end r.a = a
end
-- the number of elements of an array's table (r.a or r.A), kept per table once it has been counted: every write of
-- an element into a table that is there already goes through aput, which keeps the count; a table made afresh is
-- counted on its first use (${#a[@]} in a loop that grows the array stays O(1))
local ACNT = setmetatable({}, {__mode = "k"})
local function aput(t, k, v)
  local c = ACNT[t]
  if c then local o = t[k] if o == nil then if v ~= nil then ACNT[t] = c + 1 end elseif v == nil then ACNT[t] = c - 1 end end
  t[k] = v
end
X.aput = aput
function X.acount(t) local c = ACNT[t] if c then return c end c = 0 for _ in pairs(t) do c = c + 1 end ACNT[t] = c return c end

-- the call stack, for FUNCNAME, BASH_SOURCE, BASH_LINENO and caller
local function stack(S) local s = S.fstack if not s then s = {} S.fstack = s end return s end
local DYNA = {}
-- (outside any function the variable is empty; caller still names the source frames: all)
DYNA.FUNCNAME = function(S, all)
  local s, o = stack(S), {}
  local fn = all or false for i = 1, #s do if s[i].fn then fn = true end end
  if not fn then return o end
  for i = #s, 1, -1 do o[#o + 1] = s[i].name end
  if not S.nofile then o[#o + 1] = "main" end
  return o
end
DYNA.BASH_SOURCE = function(S)
  local s, o = stack(S), {}
  -- under -c the commands have no file: their functions name $0, and there is no main entry
  for i = #s, 1, -1 do local src = s[i].src or "" if S.nofile and src == "main" then src = S.arg0 end o[#o + 1] = src end
  if not S.nofile then o[#o + 1] = S.mainsrc or "" end
  return o
end
DYNA.BASH_LINENO = function(S)
  local s, o = stack(S), {}
  for i = #s, 1, -1 do o[#o + 1] = tostring(s[i].line or 0) end
  if not S.nofile then o[#o + 1] = "0" end
  return o
end
-- a compound command that ran nothing: PIPESTATUS stays the last command's (none yet: still empty)
function X.keepps0(S) if not S.pipestatus and not S.nost then S.pipestatus = {S.st} end end
DYNA.PIPESTATUS = function(S)
  local p = S.pipestatus
  if not p then if S.nost then return {} end return {tostring(S.st)} end -- (empty until a command has completed)
  local o = {} for i = 1, #p do o[i] = tostring(p[i]) end return o
end
DYNA.BASH_VERSINFO = function() return {"5", "3", "0", "1", "release", "x86_64-pc-linux-gnu"} end
-- as bash builds it: the supplementary groups in getgroups order; the real group is put first, swapped with
-- the group there when it is in the list, else inserted in front
DYNA.GROUPS = function()
  local f = R.rawopen("/proc/self/status") if not f then return {} end local t = f:read("a") f:close()
  local o, at = {}, nil local g = match(t, "\nGid:%s*(%d+)")
  for x in (match(t, "\nGroups:([^\n]*)") or ""):gmatch("%d+") do o[#o + 1] = x if x == g and not at then at = #o end end
  if g and not at then table.insert(o, 1, g) elseif at then o[at], o[1] = o[1], o[at] end
  return o
end
local function dynarr(o, ro) local a = {} for i, v in ipairs(o) do a[i - 1] = v end return {a = a, ro = ro} end

local DYN = {}
-- a dynamic variable, unless it was unset
local function dyn(S, n) if S.undyn and S.undyn[n] then return nil end return DYN[n] end
DYN.RANDOM = function(S)
  local s = S.rseed or math.random(1, 2147483646)
  if s == 0 then s = 123459876 end
  -- (the state is a signed 32-bit number; the division truncates)
  local h = s >= 0 and s // 127773 or -((-s) // 127773) local t = 16807 * (s - 127773 * h) - 2836 * h
  if t < 0 then t = t + 0x7fffffff end
  S.rseed = t
  local v = ((t >> 16) ~ (t & 65535)) & 32767
  -- (never the value it gave last: the next one instead, bash)
  if v == S.rlast then S.rlast = nil return DYN.RANDOM(S) end
  S.rlast = v S.rcur = v
  return tostring(v)
end
DYN.SRANDOM = function(S) return tostring(math.random(0, 4294967295)) end
-- (the value read or assigned last is the one the listings show, bash)
DYN.SECONDS = function(S) local v = tostring(math.floor(vp.now() - (S.t0 or 0)) + (S.secbase or 0)) S.seclast = v S.secref = true return v end
DYN.EPOCHSECONDS = function() return tostring((vp.wall())) end
DYN.EPOCHREALTIME = function(S) local s, _, us = vp.wall() return format("%d", s) .. (X.radix and X.radix(S) or ".") .. format("%06d", us) end -- (the locale's decimal point)
DYN.LINENO = function(S) return tostring(S.line or 0) end
-- a subshell is a strand: its thread id names its own descriptor table under /proc, and kill maps it back
-- a subshell's pid is its strand's virtual one (above pid_max: no outside program can signal the whole process with
-- it); /proc/$BASHPID is that thread's entry for the shell's own file access (vp_vproc in core/vp.c)
function X.bashpid(S) local _, _, _, id = vp.self() if S.sub then return tostring(id) end return tostring(S.pid) end
DYN.BASHPID = X.bashpid
-- a bash started in-process is a strand: $$ and $BASHPID are its virtual pid (what ps shows), named for ps
function X.newpid(S, argv)
  local _, _, _, id = vp.self() S.pid = id
  local w = {} for i = 0, #argv do w[#w + 1] = argv[i] end vp.setname(table.concat(w, " "))
end
DYN.BASH_COMMAND = function(S) return S.bashcmd or "" end
DYN.BASH_SUBSHELL = function(S) return tostring(S.subdepth or 0) end
DYN.BASH_ARGV0 = function(S) return S.arg0 end
DYN.SHELLOPTS = function(S) return X.shellopts(S) end
DYN.BASHOPTS = function(S) return X.bashopts(S) end
DYN._ = function(S) return S.lastarg or "" end
DYN.FUNCNAME = function(S) local o = DYNA.FUNCNAME(S) return o[1] end
DYN.BASH_SOURCE = function(S) return DYNA.BASH_SOURCE(S)[1] end
DYN.BASH_LINENO = function(S) return DYNA.BASH_LINENO(S)[1] end
DYN.PIPESTATUS = function(S) return DYNA.PIPESTATUS(S)[1] end
DYN.BASH_VERSINFO = function() return "5" end
DYN.BASH_EXECUTION_STRING = function(S) if S.cname then return S.script end end
DYN.BASH_MONOSECONDS = function() return tostring(math.floor(vp.now())) end
DYN.HISTCMD = function(S) return tostring(S.hist and #S.hist + (S.histbase or 0) or 0) end -- (no history list in a script)
-- BASH_ARGC and BASH_ARGV: the arguments the shell began with (bash keeps the frames of functions and sourced
-- files only under extdebug, which is not done here)
-- the frames that keep theirs (av): a function's under extdebug, a sourced file's (its name when it was given none)
-- (the shell's own frame is there once they were looked at outside a function, or a file was sourced: bash makes it then)
local function argframes(S) local o = {} local s = S.fstack or {} local infn = false
  -- (retav: a sourced file's arguments kept for its RETURN trap, just above stack frame at)
  local ra = S.retav
  for k = #s, 1, -1 do if ra and k == ra.at then o[#o + 1] = ra.av end
    if s[k].av then o[#o + 1] = s[k].av end if s[k].fn then infn = true end end
  if ra and ra.at == 0 then o[#o + 1] = ra.av end
  if not infn then S.argvbase = true end
  if #o > 0 or S.argvbase then o[#o + 1] = S.argv0pos or {} end return o end
DYNA.BASH_ARGC = function(S) local o = {} for _, f in ipairs(argframes(S)) do o[#o + 1] = tostring(#f) end return o end
DYNA.BASH_ARGV = function(S) local o = {} for _, a in ipairs(argframes(S)) do for i = #a, 1, -1 do o[#o + 1] = a[i] end end return o end
DYNA.DIRSTACK = function(S) local o = {S.cwd or vp.getcwd()} local d = S.dirstack or {} for k = #d, 1, -1 do o[#o + 1] = d[k] end return o end
-- ~N, ~+N, ~-N: an entry of the directory stack as dirs +N / -N shows it (none: the text stays)
function X.tildedir(S, u)
  local sg, d = match(u, "^([+-]?)(%d+)$") local n = tointeger(tonumber(d)) if not n then return nil end
  local l = DYNA.DIRSTACK(S) if sg == "-" then n = #l - 1 - n end
  -- (the top is $PWD as it is: unset, the text stays, bash)
  if n == 0 then return X.scalar(S, "PWD") end
  return l[n + 1]
end
-- associative views: the aliases (bash's 64-bucket table, oldest first in a bucket) and the hash table
-- an array's $name is its first element
for _, n in ipairs({"GROUPS", "DIRSTACK", "BASH_ARGC", "BASH_ARGV"}) do DYN[n] = function(S) X.dynseen(S, n) return DYNA[n](S)[1] end end
local DYNAA = {}
DYNAA.BASH_ALIASES = function(S)
  local seq, ks = S.aliasseq or {}, {}
  for k in pairs(S.aliases or {}) do ks[#ks + 1] = k end
  table.sort(ks, function(a, b) local x, y = seq[a] or 0, seq[b] or 0 if x ~= y then return x < y end return a < b end)
  local r = {A = {}, K = ks, Hnb = 64, Hfifo = true} for _, k in ipairs(ks) do r.A[k] = S.aliases[k] end
  return r
end
DYNAA.BASH_CMDS = function(S)
  local t = S.hashed local r = {A = {}, K = {}, Hnb = 256}
  if t then for _, k in ipairs(t.K) do if t.A[k] and r.A[k] == nil then r.A[k] = t.A[k].p r.K[#r.K + 1] = k end end end
  return r
end
X.DYN, X.DYNA, X.DYNAA = DYN, DYNA, DYNAA
function X.aliasdef(S, n, v)
  S.aliases = S.aliases or {}
  if S.aliases[n] == nil then S.aliasseq = S.aliasseq or {} S.aliasn = (S.aliasn or 0) + 1 S.aliasseq[n] = S.aliasn end
  S.aliases[n] = v S.aliasgen = (S.aliasgen or 0) + 1
end
-- every set variable's name, the dynamic ones included (FUNCNAME only in a function)
-- declare -p of a dynamic scalar: its value with bash's attributes
-- (unset _ does not stop $_: the next command sets it again, bash)
function X.undyn(S, n) if n ~= "_" and (DYN[n] or DYNAA[n] or n == "LINENO") then S.undyn = S.undyn or {} S.undyn[n] = true end end
local DYNATTR = {RANDOM = {i = true}, SRANDOM = {i = true}, SECONDS = {i = true}, BASHPID = {i = true}, HISTCMD = {i = true},
  SHELLOPTS = {ro = true}, BASHOPTS = {ro = true}}
-- a dynamic variable's attributes, without reading it (RANDOM would move on)
function X.dynattrs(S, n) if not dyn(S, n) or DYNA[n] then return nil end local r = {} for k, x in pairs(DYNATTR[n] or {}) do r[k] = x end if S.dynx and S.dynx[n] then r.x = true end return r end
function X.dynv(S, n) local f = dyn(S, n) if f and not DYNA[n] then return f(S) end end
function X.dynrec(S, n)
  local f = dyn(S, n) if not f or DYNA[n] then return nil end
  local v = f(S) if v == nil then return nil end
  local r = {v = v} for k, x in pairs(DYNATTR[n] or {}) do r[k] = x end
  if S.dynx and S.dynx[n] then r.x = true end
  if n == "_" and S.inhunder then r.x = true end -- (exported while it is the one the shell inherited)
  return r
end
X.WORDBREAKS = " \t\n\"'@><=;|&(:"
-- declare's listing of the dynamic variables, as bash lists them: those whose value is made when it is read
-- (RANDOM, SECONDS, ...) without one; the arrays and the rest with theirs
local DYNSHOW = {BASHPID = {i = true}, BASH_ARGV0 = {}, BASH_COMMAND = {}, BASH_MONOSECONDS = {}, BASH_SUBSHELL = {},
  EPOCHREALTIME = {}, EPOCHSECONDS = {}, HISTCMD = {i = true}, LINENO = {}, RANDOM = {i = true}, SECONDS = {}, SRANDOM = {i = true}}
-- bash fills these arrays when they are first read: declare's listing shows them empty until then
local LAZYA = {DIRSTACK = "a", GROUPS = "a", BASH_ARGC = "a", BASH_ARGV = "a", BASH_ALIASES = "A", BASH_CMDS = "A"}
function X.dynseen(S, n) if LAZYA[n] then S.dynseen = S.dynseen or {} S.dynseen[n] = true end end
function X.dynlisted(S)
  local o, seen = {}, {} for n in pairs(S.dynseen or {}) do seen[n] = true end -- (as they were before the listing read them)
  for n in pairs(DYN) do if not S.vars[n] and not (S.undyn and S.undyn[n]) then
    local a = DYNSHOW[n]
    -- (RANDOM and SECONDS once read or assigned: with that value, bash)
    if n == "RANDOM" and S.rcur or n == "SECONDS" and S.seclast then o[n] = {i = true, v = tostring(n == "RANDOM" and S.rcur or S.seclast)}
    elseif a then local r = {decl = true} for k, x in pairs(a) do r[k] = x end o[n] = r
    elseif not DYNA[n] then local r = X.dynrec(S, n) if r then o[n] = r end end end end
  for n in pairs(DYNA) do if not S.vars[n] and not (S.undyn and S.undyn[n]) and not (n == "PIPESTATUS" and S.nost) then
    local r = X.rec(S, n) if (n == "FUNCNAME" or n == "PIPESTATUS") and not (r and r.a and next(r.a)) then r = {a = {}, decl = true} end
    if LAZYA[n] and not seen[n] then r = {a = {}} end
    if r then o[n] = r end end end
  for n in pairs(DYNAA) do if not S.vars[n] and not (S.undyn and S.undyn[n]) then local r = seen[n] and X.rec(S, n) or {A = {}, K = {}} if r then o[n] = r end end end
  return o
end
-- every set variable's name, the dynamic ones included (FUNCNAME only in a function)
function X.varnames(S, pre)
  pre = pre or ""
  local t = {}
  for k, r in pairs(S.vars) do if sub(k, 1, #pre) == pre and (r.v ~= nil or ((r.a or r.A) and not r.decl)) and not match(k, "^%z") then t[k] = true end end
  for k, f in pairs(DYN) do if sub(k, 1, #pre) == pre and not S.vars[k] and not (S.undyn and S.undyn[k]) and k ~= "_" and (k == "RANDOM" or k == "SRANDOM" or k == "SECONDS" or f(S) ~= nil) then t[k] = true end end
  for k, f in pairs(DYNA) do if sub(k, 1, #pre) == pre and not S.vars[k] and (k ~= "FUNCNAME" or #f(S) > 0) then t[k] = true end end
  for k in pairs(DYNAA) do if sub(k, 1, #pre) == pre and not S.vars[k] then t[k] = true end end
  if sub("_", 1, #pre) == pre then t._ = true end -- (_ is always there, even unset, bash)
  local o = {} for k in pairs(t) do o[#o + 1] = k end sort(o) return o
end

-- a name reference (declare -n) stands for the variable its value names: follow the chain.
-- Returns the final name and the subscript a reference like a[1] carries
local function deref(S, n)
  local ix
  local r = S.vars[n]
  if not (r and r.n) then return n end
  local seen, n0, hops = {[n] = true}, n, 0
  while true do
    r = S.vars[n]
    if not (r and r.n) or r.v == nil or r.v == "" then return n, ix end
    hops = hops + 1
    if hops > 8 then say(S, "warning: " .. n0 .. ": maximum nameref depth (8) exceeded") return "\0", nil end
    local t = r.v
    if r.up and t == n then t = r.up end
    local nn, ii = match(t, "^([%a_][%w_]*)%[(.*)%]$")
    if nn then t, ix = nn, ii end
    if seen[t] then say(S, "warning: " .. n0 .. ": circular name reference") return "\0", nil end
    seen[t] = true n = t
    -- (the subscript as text: whoever uses it expands it, once; its array's name may itself be a reference, bash)
    if ix then
      local rr = S.vars[n]
      while rr and rr.n and rr.v and rr.v ~= "" and isname(rr.v) and not seen[rr.v] and hops <= 8 do seen[rr.v] = true hops = hops + 1 n = rr.v rr = S.vars[n] end
      return n, ix
    end
  end
end
X.deref = deref
-- the record of a name (dynamic arrays are made on the spot)
local function rec(S, n)
  local ix n, ix = deref(S, n)
  local r = S.vars[n]
  if (ix == "@" or ix == "*") and r then return r end
  if ix then local v = X.elem(S, n, X.aindex(S, n, ix, true, true), true) return v ~= nil and dynarr({v}, true) or nil end
  if r then return r end
  if S.undyn and S.undyn[n] then return nil end -- (unset: an ordinary name from then on)
  local d = DYNA[n] if d then X.dynseen(S, n) return dynarr(d(S), n == "BASH_VERSINFO") end
  d = DYNAA[n] if d then X.dynseen(S, n) return d(S) end
  return nil
end
X.rec = rec
X.RODYN = {SHELLOPTS = true, BASHOPTS = true, BASH_VERSINFO = true} -- (bash's readonly variables of its own)

-- the scalar value of a name ($name, ${name}): element 0 of an array
local scalar
local function joinall(S, n, ix)
  local vals = X.values(S, n)
  local sep = " " if ix == "*" then local f = scalar(S, "IFS") sep = R.ifs1(S, f) end
  return #vals > 0 and concat(vals, sep) or nil
end
function scalar(S, n)
  local ix n, ix = deref(S, n)
  if ix == "@" or ix == "*" then return joinall(S, n, ix) end
  if ix then return X.elem(S, n, X.aindex(S, n, ix, true, true), true) end
  local r = S.vars[n]
  if r then
    if r.a then return r.a[0] end
    if r.A then return r.A["0"] end
    return r.v
  end
  local d = dyn(S, n) if d then return d(S) end
  return R.get(S, n)
end
X.scalar = scalar

-- bare: written $1 or $! (not braced): an unset one is told so ($1: unbound variable)
function X.sv(S, n, bare)
  -- (an unset variable a reference names is told by the reference's name, bash)
  local ix local n0 = n n, ix = deref(S, n)
  if ix == "@" or ix == "*" then local v = joinall(S, n, ix) if v ~= nil then return v end if S.opts.nounset then fatal(S, n .. "[" .. ix .. "]: unbound variable") end return "" end
  if ix then local v = X.elem(S, n, X.aindex(S, n, ix, true, true), true) if v ~= nil then return v end if S.opts.nounset then fatal(S, n0 .. ": unbound variable") end return "" end
  local r = S.vars[n]
  if r then
    local v = r.v
    if v ~= nil then return v end
    if r.a then v = r.a[0] elseif r.A then v = r.A["0"] end
    if v ~= nil then return v end
  else
    local d = dyn(S, n)
    local v
    if d then v = d(S) else v = R.get(S, n) end -- a dynamic one without a value (FUNCNAME at top) is unset
    if v ~= nil then return v end
  end
  if S.opts.nounset and n ~= "@" and n ~= "*" then fatal(S, (bare and "$" or "") .. n0 .. ": unbound variable") end
  return ""
end
-- the separator a quoted $* is joined with: IFS's first character (a space when IFS is unset)
local function starsep(S)
  local ifs = scalar(S, "IFS")
  if ifs == nil then return " " end
  return R.ifs1(S, ifs)
end
function X.star(S) return concat(S.pos, starsep(S)) end
-- a here document's body, expanded. Its $* (any, and ${name[*]} with an operator) is joined as bash joins it
-- when the document is done: where a list of $@ or ${name[@]} was expanded in it, before or after, by a space (by
-- nothing when IFS is empty), else by IFS's first character. Each one stands as a mark till then (S.hdj: its two
-- texts), a mark no value holds (\0)
function X.hd(S, f) local o, oj, oa = S.inhd, S.hdj, S.hdat S.inhd = 1 S.hdj = {} S.hdat = nil
  local ok, r = pcall(f)
  local j, at = S.hdj, S.hdat
  S.inhd, S.hdj, S.hdat = o, oj, oa
  if not ok then error(r, 0) end
  if #j > 0 then r = gsub(r, "%z\1(%d+)%z", function(k) return j[tonumber(k)][at and 2 or 1] end) end
  return r end
local function hdmark(S, a, b) local j = S.hdj j[#j + 1] = {a, b} return "\0\1" .. #j .. "\0" end
-- a $@ in a here document, plain
function X.hdpos(S) S.hdat = true return R.pos(S) end
function X.hs(S, f) return f() end
-- an expansion error in a redirection's word: in a command bash forks (one not a builtin or function, a
-- subshell) only that command fails, with the error's status; with no command, status 1; else it goes on as raised
local function rdcontained(e) return type(e) == "table" and e.inrd and (e.fatal or e.arith) end
-- (sp: a special builtin runs in the shell too)
local function forks(S, argv, sp)
  local i = 1
  while argv[i] == "command" do i = i + 1 while argv[i] and match(argv[i], "^%-.") and argv[i] ~= "--" do i = i + 1 end if argv[i] == "--" then i = i + 1 end end
  local n = argv[i] if not n then return false end
  local k = R.resolve(S, n, i > 1)
  return k ~= "builtin" and k ~= "function" and not (sp and k == "special")
end

-- arithmetic ------------------------------------------------------------------------------
local A = {}
X.A = A
local acache, zacache = {}, {}
-- (zsh: a floating point value as text: 17 digits, a point when there is none, Inf, NaN)
local function zfloat(v)
  if math.type(v) ~= "float" then return tostring(v) end
  if v ~= v then return "NaN" elseif v == math.huge then return "Inf" elseif v == -math.huge then return "-Inf" end
  local s = format("%.17g", v)
  if not find(s, "[.e]") then s = s .. "." end
  return s
end
X.zfloat = zfloat
local function aerr(S, expr, m, tokn)
  local t = tokn and (' (error token is "' .. tokn .. '")') or ""
  if S.aquiet then error({k = "abort", n = 1, arith = true}, 0) end
  say(S, (gsub((gsub((S.errpfx or "") .. (gsub(expr, "^[ \t]+", "")) .. ": " .. m .. t, "\1", "'")), "\2", "")))
  error({k = "abort", n = 1, arith = true}, 0)
end
-- tokens: numbers, names, operators
local OPS = {"<<=", ">>=", "**", "++", "--", "<<", ">>", "<=", ">=", "==", "!=", "&&", "||", "+=", "-=", "*=", "/=", "%=", "&=", "^=", "|=",
  "+", "-", "*", "/", "%", "<", ">", "&", "|", "^", "!", "~", "?", ":", "=", "(", ")", ",", "[", "]"}
-- (zf, zsh: a constant with a point or an exponent is floating point, 1.5 .5 1. 1e3)
local function alex(s, zf)
  local t, i, n = {}, 1, #s
  while i <= n do
    local c = sub(s, i, i)
    local fm = zf and (match(s, "^%d*%.%d*[eE][-+]?%d+", i) or match(s, "^%d+[eE][-+]?%d+", i) or match(s, "^%d+%.%d*", i) or match(s, "^%.%d+", i))
    if fm and not match(s, "^[%w_#@]", i + #fm) then t[#t + 1] = {k = "num", s = fm, at = i, f = true} i = i + #fm
    elseif c == " " or c == "\t" or c == "\n" then i = i + 1 -- (a carriage return, vertical tab or form feed is none)
    elseif c == "[" and t[#t] and t[#t].k == "name" and t[#t].at + #t[#t].s == i and (function()
        -- a name's subscript: the text to the matching ], whatever it holds (an associative key: app.log)
        local d, j = 0, i + 1
        -- (an expansion's text, between \2 marks, is not looked into; nor single-quoted text in (( )), between \1 marks)
        while j <= n do local cj = sub(s, j, j) if cj == "\2" or cj == "\1" then j = find(s, cj, j + 1, true) or n elseif cj == "[" then d = d + 1 elseif cj == "]" then if d == 0 then break end d = d - 1 end j = j + 1 end
        if j > n then return false end
        t[#t + 1] = {k = "op", s = "[", at = i} t[#t + 1] = {k = "ix", s = (gsub(sub(s, i + 1, j - 1), "^\2+$", "")), at = i + 1} t[#t + 1] = {k = "op", s = "]", at = j}
        i = j + 1 return true end)() then
    elseif match(c, "%d") then
      local m = match(s, "^[%w@_#]+", i)
      t[#t + 1] = {k = "num", s = m, at = i} i = i + #m
    elseif match(c, "[%a_]") then
      local m = match(s, "^[%w_]+", i)
      t[#t + 1] = {k = "name", s = m, at = i} i = i + #m
    else
      local op
      for _, o in ipairs(OPS) do if sub(s, i, i + #o - 1) == o then op = o break end end
      if op == "++" or op == "--" then
        local prev = t[#t]
        if not ((prev and (prev.k == "name" or prev.s == "]")) or match(s, "^%s*[%a_]", i + 2)) then op = sub(op, 1, 1) end -- a[i]++
      end
      if not op then
        -- where an operand belongs the character cannot start one; after an operand it is no operator
        local prev = t[#t]
        local after = prev and (prev.k ~= "op" or prev.s == "]" or ((prev.s == "++" or prev.s == "--") and t[#t - 1] and t[#t - 1].k == "name"))
        return nil, sub(s, i), not after
      end
      t[#t + 1] = {k = "op", s = op, at = i} i = i + #op
    end
  end
  return t
end
local function number(S, expr, s, at)
  -- (a constant's error names the expression up to that constant)
  local ex = expr and (at and sub(expr, 1, at + #s - 1) or gsub(expr, "%s+$", "")) or s
  local v
  local b, d = match(s, "^(%d+)#(.+)$")
  -- (a base is decimal: one with a leading 0 is read as octal, an 8 or 9 in it too great)
  local ob = match(s, "^(0%d*)#")
  if ob then aerr(S, ex, match(ob, "[89]") and "value too great for base" or "invalid number", s) end
  if match(s, "^0[xX]%x*#") then aerr(S, ex, "invalid number", s) end
  if b then
    -- (the base as a 64-bit integer, wrapping as bash's does)
    local bb = 0 for c in b:gmatch(".") do bb = bb * 10 + (byte(c) - 48) end b = bb
    if b < 2 or b > 64 then aerr(S, ex, "invalid arithmetic base", s) end
    v = 0
    for i, c in d:gmatch("()(.)") do
      local x
      if c == "#" then aerr(S, ex, i == 1 and "invalid integer constant" or "invalid number", s) end
      if match(c, "%d") then x = byte(c) - 48
      elseif match(c, "%l") then x = byte(c) - 87
      elseif match(c, "%u") then x = b <= 36 and byte(c) - 55 or byte(c) - 29
      elseif c == "@" then x = 62 elseif c == "_" then x = 63 end
      if not x or x >= b then aerr(S, ex, "value too great for base", s) end
      v = v * b + x
    end
    return v
  end
  if match(s, "^0[xX]%x*$") then
    v = 0 for c in sub(s, 3):gmatch(".") do v = v * 16 + tonumber(c, 16) end return v end
  -- (zsh: a leading 0 is decimal, OCTAL_ZEROES being off)
  if S and S.zsh and match(s, "^%d+$") then v = 0 for c in s:gmatch(".") do v = v * 10 + (byte(c) - 48) end return v end
  if match(s, "^0[0-7]*$") then v = 0 for c in s:gmatch(".") do v = v * 8 + (byte(c) - 48) end return v end
  if match(s, "^%d+#$") then local bb = 0 for c in sub(s, 1, -2):gmatch(".") do bb = bb * 10 + (byte(c) - 48) end
    aerr(S, ex, (bb < 2 or bb > 64) and "invalid arithmetic base" or "invalid integer constant", s) end
  if match(s, "^0") then aerr(S, ex, "value too great for base", s) end -- 08: octal
  if match(s, "^%d+$") then v = 0 for c in s:gmatch(".") do v = v * 10 + (byte(c) - 48) end return v end
  aerr(S, ex, match(s, "^%d") and "value too great for base" or "invalid number", s)
end
-- parse to a tree: precedence climbing (brush arithmetic.rs order)
local BIN = {
  ["||"] = 1, ["&&"] = 2, ["|"] = 3, ["^"] = 4, ["&"] = 5, ["=="] = 6, ["!="] = 6,
  ["<"] = 7, [">"] = 7, ["<="] = 7, [">="] = 7, ["<<"] = 8, [">>"] = 8, ["+"] = 9, ["-"] = 9,
  ["*"] = 10, ["/"] = 10, ["%"] = 10, ["**"] = 11}
local ASG = {["="] = true, ["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/", ["%="] = "%", ["<<="] = "<<", [">>="] = ">>",
  ["&="] = "&", ["^="] = "^", ["|="] = "|"}
local function aparse(S, expr)
  local t, bad, opnd = alex(expr, S.zsh)
  if not t then aerr(S, expr, "arithmetic syntax error: " .. (opnd and "operand expected" or "invalid arithmetic operator"), bad) end
  local p = 1
  local function peek() return t[p] end
  local function rest() local x = t[p] or t[p - 1] return x and sub(expr, x.at) or "" end
  -- (a name with its subscript is one token, bash)
  local function last() local k = p - 1 if t[k] and t[k].s == "]" and t[k - 1] and t[k - 1].k == "ix" and t[k - 3] and t[k - 3].k == "name" then k = k - 3 end
    local x = t[k] return x and sub(expr, x.at) or "" end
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
        local ix = t[p + 1].s p = p + 3
        return {k = "var", n = x.s, ix = ix}
      end
      return {k = "var", n = x.s}
    end
  end
  function unary()
    local x = t[p]
    if not x then aerr(S, expr, "arithmetic syntax error: operand expected", rest()) end
    if x.k == "op" then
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
    if x.k == "num" then p = p + 1 return {k = "num", v = x.f and tonumber(x.s) + 0.0 or number(S, expr, x.s, x.at)} end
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
      local pr = BIN[x.s]
      if not pr or pr < minp then break end
      p = p + 1
      local r
      local r0 = t[p] and sub(expr, t[p].at) or ""
      if x.s == "**" then r = binary(pr) else r = binary(pr + 1) end
      local et = (x.s == "/" or x.s == "%") and r0 or x.s == "**" and (t[p] and sub(expr, t[p].at) or last()) or last()
      if x.s == "&&" or x.s == "||" then l = {k = x.s, l = l, r = r} else l = {k = "bin", op = x.s, l = l, r = r, et = et} end
    end
    return l
  end
  function cond()
    local c = binary(1)
    local x = t[p]
    if x and x.s == "?" then
      p = p + 1
      if t[p] and t[p].s == ":" then aerr(S, expr, "expression expected", rest()) end -- (a branch left empty)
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
      if x and ASG[x.s] then p = p + 1 local r = assign() return {k = "asg", op = ASG[x.s], l = l, r = r, et = t[p] and sub(expr, t[p].at) or last()} end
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
  if t[p] and t[p].s == "[" then aerr(S, expr, "arithmetic syntax error: invalid arithmetic operator", rest()) end -- (h[a][b])
  if t[p] then aerr(S, expr, "arithmetic syntax error in expression", rest()) end
  return e
end
local function tdiv(S, expr, a, b, op, et)
  if b == 0 then aerr(S, expr, "division by 0", et) end
  if b == -1 then if op == "/" then return -a end return 0 end
  local q = a // b
  if q < 0 and q * b ~= a then q = q + 1 end
  if op == "/" then return q end
  return a - q * b
end
-- (zsh: a floating point value made an integer, toward 0, for an operator that takes integers)
local function aint(v)
  if math.type(v) ~= "float" then return v end
  return tointeger(v >= 0 and math.floor(v) or math.ceil(v)) or 0
end
X.aint = aint
local FINT = {["<<"] = true, [">>"] = true, ["&"] = true, ["|"] = true, ["^"] = true}
local function binop(S, expr, op, a, b, et)
  -- (zsh: floating point when either side is; % is fmod, / divides, ** is pow)
  if math.type(a) == "float" or math.type(b) == "float" then
    if FINT[op] then a, b = aint(a), aint(b)
    elseif op == "/" then return a / b elseif op == "%" then return math.fmod(a, b) elseif op == "**" then return (a + 0.0) ^ b end
  end
  if op == "+" then return a + b elseif op == "-" then return a - b elseif op == "*" then return a * b
  elseif op == "/" or op == "%" then return tdiv(S, expr, a, b, op, et)
  elseif op == "**" then
    if b < 0 then aerr(S, expr, "exponent less than 0", et) end
    -- (by squaring: the same wrapped product, in log b steps)
    local r = 1 while b > 0 do if b & 1 == 1 then r = r * a end a = a * a b = b >> 1 end return r
  elseif op == "<<" then return a << (b & 63) elseif op == ">>" then local c = b & 63 local r = a >> c if a < 0 and c > 0 then r = r | ~(-1 >> c) end return r
  elseif op == "&" then return a & b elseif op == "|" then return a | b elseif op == "^" then return a ~ b
  elseif op == "==" then return a == b and 1 or 0 elseif op == "!=" then return a ~= b and 1 or 0
  elseif op == "<" then return a < b and 1 or 0 elseif op == ">" then return a > b and 1 or 0
  elseif op == "<=" then return a <= b and 1 or 0 elseif op == ">=" then return a >= b and 1 or 0 end
end
local aeval
-- the value of a variable in arithmetic: its text evaluated as an expression in turn
-- (@ or * of an array that is not associative: no element, told at each use, BADK)
local BADK = {}
local function lkey(S, l)
  if l.ix == "@" or l.ix == "*" then local r = S.vars[deref(S, l.n)] if not (r and r.A) then return BADK end end
  return l.ix and X.aindex(S, l.n, l.ix, nil, (S.adepth or 0) > 0 or S.inlet) or nil end
local function avar(S, l, expr, key)
  local v
  -- (a[]: bash says it is a bad subscript, twice, and goes on with 0)
  if l.ix == "" then for _ = 1, 2 do say(S, l.n .. "[]: bad array subscript") end return 0 end
  -- (key: the subscript already evaluated, for an operator that reads and writes the element: a[i++]++)
  if l.ix then local k = key or lkey(S, l)
    if k == BADK then say(S, l.n .. "[" .. l.ix .. "]: bad array subscript") return 0 end
    v = X.elem(S, l.n, k) else v = scalar(S, l.n) end
  if v == nil then
    -- (an array without element 0, not one only declared: 0 even under set -u, bash)
    local rr = S.vars[deref(S, l.n)]
    -- (in arithmetic, a reference's unset variable is told by its own name, bash)
    local tn = not l.ix and deref(S, l.n) or l.n if tn == "\0" then tn = l.n end
    -- (a scalar with a value too: its missing element is 0)
    -- (one of the shell's arrays that is there now, PIPESTATUS: its missing element is 0 too)
    local dn = deref(S, l.n) local dy = not rr and l.ix and DYNA[dn] and DYNA[dn](S)
    -- (FUNCNAME outside a function is not there)
    if dy and dn == "FUNCNAME" and type(dy) == "table" and next(dy) == nil then dy = nil end
    if S.opts.nounset and not dy and not (rr and ((rr.a or rr.A) and not rr.decl or l.ix and rr.v ~= nil or rr == S.iself and not l.ix and not rr.a and not rr.A)) then fatal(S, tn .. ": unbound variable") end return 0 end
  if v == "" then return 0 end
  local i = tointeger(tonumber(v))
  if i and (match(v, "^[ \t\n]*%-?[1-9]%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?%d?[ \t\n]*$") or match(v, "^[ \t\n]*%-?0[ \t\n]*$")) then return i end -- (18 digits at most: a longer one wraps as bash's) -- 010 is octal, 09 an error: through X.arith
  S.adepth = (S.adepth or 0) + 1
  if S.adepth > 1024 then S.adepth = 0 aerr(S, v, "expression recursion level exceeded", v) end
  local ok, r = pcall(X.arith, S, v)
  S.adepth = S.adepth - 1
  if not ok then error(r, 0) end
  return r
end
-- an error of the arithmetic in a subscript or in an integer variable's assignment ends more than the command line
-- (bash): it is not caught by eval, source or a trap, but by the reader of the script (whose next line runs), and
-- under -c it ends the shell (status 1); a subshell ends
-- pfx: what the message starts with (a subscript's: nothing, not what the command around it reports under)
local function toparith(S, expr, pfx)
  local p = S.errpfx S.errpfx = pfx
  local ok, v = pcall(X.arith, S, expr)
  S.errpfx = p
  if ok then return aint(v) end
  if type(v) == "table" and v.k == "abort" and v.arith then v.top = true end
  error(v, 0)
end
X.toparith = toparith
-- an index of an indexed array: arithmetic; of an associative one: the text
-- an indexed array's subscript: arithmetic (010 is 8); a plain decimal is taken as is
-- the arithmetic text of the subscript just expanded, when it differs from its expanded text (see idxcode)
local function ixtext(S, ix)
  local xr = S.ixraw
  if xr then S.ixraw = nil if xr[1] == ix then return xr[2](S) end end
  return ix
end
function X.subint(S, ix)
  ix = ixtext(S, ix)
  if match(ix, "^[1-9]%d*$") or ix == "0" then local i = tointeger(tonumber(ix)) if i then return i end end
  return toparith(S, ix)
end
-- text: ix is a subscript's source text (from a name given at run time), expanded here for an associative array
local scache = {}
-- (lit: ix is a key an expansion gave, its bytes its own: no \1 or \2 marks of written text in it)
function X.aindex(S, n, ix, raw, text, lit)
  local r = S.vars[raw and n or deref(S, n)]
  if not r and DYNAA[raw and n or deref(S, n)] then r = {A = {}} end
  local tl = S.ixtl S.ixtl = nil
  local as = r and r.A and sub(ix, 1, 1) == "~"
  if text and (find(ix, "[$`'\"\\]") or as) then -- (an indexed one's is expanded, then evaluated)
    local key = X.lockey(S, ix) .. (as and "\0" .. ix or ix)
    local f = scache[key]
    if not f then local c = R.frontend("bash").subscript(ix, as) if c then f = load(c, "=subscript", "t", R.genv)() if #ix < 4096 then scache[key] = f end end end
    if f then ix = f(S) end
  elseif tl and tl[1] == ix and r and r.A then ix = tl[2](S)
  end
  if not lit and find(ix, "\2", 1, true) then ix = gsub(ix, "\2", "") end
  -- (a key written single-quoted in (( )), marked by \1: the quotes come off an associative array's, bash)
  if not lit and find(ix, "\1", 1, true) then ix = gsub(ix, "\1", r and r.A and "" or "'") end
  if r and r.A then S.ixraw = nil return ix end
  -- (zsh: indexed arrays count from 1, unless KSH_ARRAYS)
  if S.zsh and not X.Z.opt(S, "ksharrays") then
    local i = toparith(S, ixtext(S, ix))
    if i == 0 then say(S, n .. ": assignment to invalid subscript range") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
    return tostring(i > 0 and i - 1 or i)
  end
  return tostring(toparith(S, ixtext(S, ix)))
end
-- X.assignel(S, n, spell, key, append, v): assigns element key of n, whose subscript was written as spell (name[text]):
-- a bad one is told with that spelling, and a variable the assignment would have made is not left behind (bash)
function X.assignel(S, n, spell, key, append, v)
  local tn = deref(S, n) local had = tn and S.vars[tn] ~= nil
  local sp = S.ixspell S.ixspell = spell
  local ok, e = pcall(X.assign, S, n, key, append, v)
  S.ixspell = sp
  if not ok then
    if type(e) == "table" and e.badix and not had and tn and S.vars[tn] and S.vars[tn].v == nil and not S.vars[tn].a and not S.vars[tn].A then S.vars[tn] = nil end
    error(e, 0) end
end
local function aset(S, l, v, key)
  -- (an associative array's key that let expands to nothing: told, nothing assigned, the value goes on, bash)
  if l.ix and S.inlet then key = key or lkey(S, l) local r = S.vars[deref(S, l.n)]
    if key == "" and r and r.A then say(S, l.n .. "[" .. l.ix .. "]: bad array subscript") return end end
  -- (an empty subscript: no name to assign, told; nothing assigned, the value goes on, bash)
  if l.ix == "" and not S.inlet then say(S, (S.errpfx or "") .. "`" .. l.n .. "[]': not a valid identifier") return v end
  if l.ix then
    -- (a negative subscript before the start: told, and the expression goes on with the value, bash)
    -- (the message has the subscript as written; a variable it would have made is not left behind)
    local key = key or lkey(S, l)
    if key == BADK then say(S, l.n .. "[" .. l.ix .. "]: bad array subscript") return v end
    local ok, e = pcall(X.assignel, S, l.n, l.n .. "[" .. l.ix .. "]", key, false, zfloat(v))
    if not ok and not (type(e) == "table" and e.badix) then error(e, 0) end
  elseif S.vars[l.n] and S.vars[l.n].n then
    -- (a reference whose target is no name: told, nothing assigned, the value goes on, bash)
    local ok, e = pcall(X.assign, S, l.n, nil, false, tostring(v))
    if not ok and not (type(e) == "table" and e.badnm) then error(e, 0) end
  else
    -- (zsh: a variable first set here is typed by its value, an integer or a floating point one, typeset -F)
    local new = S.zsh and S.vars[l.n] == nil and scalar(S, l.n) == nil
    X.assign(S, l.n, nil, false, zfloat(v))
    local r = new and S.vars[l.n]
    if r and r.v ~= nil then if math.type(v) == "float" then r.F = 10 r.v = X.attrval(S, r, r.v) else r.i = true end end
  end
  return v
end
function aeval(S, e, expr)
  local k = e.k
  if k == "num" then return e.v end
  if k == "var" then return avar(S, e, expr) end
  if k == "bin" then return binop(S, expr, e.op, aeval(S, e.l, expr), aeval(S, e.r, expr), e.et) end
  if k == "un" then
    local v = aeval(S, e.e, expr)
    if e.op == "-" then return -v elseif e.op == "+" then return v elseif e.op == "!" then return v == 0 and 1 or 0 else return ~aint(v) end
  end
  if k == "&&" then if aeval(S, e.l, expr) == 0 then return 0 end return aeval(S, e.r, expr) ~= 0 and 1 or 0 end
  if k == "||" then if aeval(S, e.l, expr) ~= 0 then return 1 end return aeval(S, e.r, expr) ~= 0 and 1 or 0 end
  if k == "?" then if aeval(S, e.c, expr) ~= 0 then return aeval(S, e.a, expr) end return aeval(S, e.b, expr) end
  if k == "," then aeval(S, e.l, expr) return aeval(S, e.r, expr) end
  -- (the element's subscript is evaluated once; a compound assignment reads its left side before the right: x += x++)
  if k == "asg" then
    if e.l.ix == "" then local v = aeval(S, e.r, expr) say(S, (S.errpfx or "") .. "`" .. e.l.n .. "[]': not a valid identifier") return v end -- (bash: told, not assigned; the value stays)
    -- (a plain = evaluates its right side before the subscript: a[i]=++i, bash)
    if e.op == true then local v = aeval(S, e.r, expr) return aset(S, e.l, v, lkey(S, e.l)) end
    local key = lkey(S, e.l)
    local old = avar(S, e.l, expr, key)
    local v = binop(S, expr, e.op, old, aeval(S, e.r, expr), e.et)
    return aset(S, e.l, v, key)
  end
  if k == "pre" then local key = e.l.ix ~= "" and lkey(S, e.l) local v = avar(S, e.l, expr, key) + (e.op == "++" and 1 or -1) return aset(S, e.l, v, key) end
  if k == "post" then local key = e.l.ix ~= "" and lkey(S, e.l) local v = avar(S, e.l, expr, key) aset(S, e.l, v + (e.op == "++" and 1 or -1), key) return v end
  error("internal: arith node " .. tostring(k), 0)
end
-- where expr's top-level commas are (not inside parentheses, brackets or ? :)
local function acommas(expr)
  local o, d, q = {}, 0, 0
  for i = 1, #expr do local c = sub(expr, i, i)
    if c == "(" or c == "[" then d = d + 1 elseif c == ")" or c == "]" then d = d - 1
    elseif c == "?" and d == 0 then q = q + 1 elseif c == ":" and d == 0 and q > 0 then q = q - 1
    elseif c == "," and d == 0 and q == 0 then o[#o + 1] = i end
  end
  return o
end
function X.arith(S, expr)
  -- (zsh's trees apart: its constants may be floating point)
  local acache = S.zsh and zacache or acache
  local tree = acache[expr]
  if not tree and find(expr, ",", 1, true) then
    -- (bash evaluates while it parses: the comma operands before one that does not parse take effect first)
    local q = S.aquiet S.aquiet = true local ok, t = pcall(aparse, S, expr) S.aquiet = q
    if ok then tree = t if #expr < 200 then acache[expr] = tree end
    elseif type(t) == "table" and t.arith then
      local cs = acommas(expr)
      for k = #cs, 1, -1 do local p = sub(expr, 1, cs[k] - 1)
        S.aquiet = true local ok2, t2 = pcall(aparse, S, p) S.aquiet = q
        if ok2 then aeval(S, t2, expr) break end
      end
    end
  end
  if not tree then
    tree = aparse(S, expr)
    if #expr < 200 then acache[expr] = tree end
  end
  return aeval(S, tree, expr)
end
function X.arithx(S, fr)
  local s = R.str(S, fr)
  -- (zsh: [#16] and [##16] before the expression give the output base)
  if S.zsh and X.zabase and find(s, "^%s*%[#") then return X.zabase(S, s) end
  return zfloat(X.arith(S, s))
end
-- (an expansion in a subscript shown with its brackets escaped, bash; a for clause without its leading blanks)
local function xa(S, s, clause) if S.opts.xtrace then local t = clause and gsub(s, "^%s+", "") or s
    if find(t, "\2", 1, true) then t = gsub(t, "\2([^\2]*)\2", function(x) return (gsub(x, "[%[%]]", "\\%0")) end) end
    X.xt(S, "(( " .. t .. " ))") end return s end
-- arithmetic as a command ((( )), let, for (( ))): an error is reported under its name and the command fails (status 1)
local AFAIL = {} X.AFAIL = AFAIL
function X.asoft(S, pfx, s)
  local p = S.errpfx S.errpfx = pfx
  local ok, v = pcall(X.arith, S, s)
  S.errpfx = p
  if ok then return v end
  if type(v) == "table" and v.k == "abort" and (v.arith or v.ro) and not v.top then error(AFAIL, 0) end
  error(v, 0)
end
local function afail(S, ok, e) if ok then return e end if e == AFAIL then return X.kstatus(S, 1) end error(e, 0) end
function X.arithcmd(S, f)
  -- (PIPESTATUS as the last pipeline left it while the expression is read, bash)
  return afail(S, pcall(function() local v = X.asoft(S, "((: ", xa(S, X.strict(S, function() return f(S) end))) return X.kstatus(S, v ~= 0 and 0 or 1) end))
end
-- (an error in the header's arithmetic: status 1, without the ERR trap or set -e, bash)
local function aforfail(S, ok, e) if ok then return e end if e == AFAIL then S.pipestatus = nil S.st = 1 S.nost = nil return 1 end error(e, 0) end
function X.afor(S, init, cond, step, body, dt)
  local line = S.line
  return aforfail(S, pcall(function()
    if S.dbg and dt then X.debug(S, dt[1]) end
    -- (xtrace: a clause left out is traced as (( 1 )), bash)
    if init then X.asoft(S, "((: ", xa(S, X.strict(S, function() return init(S) end), true)) elseif S.opts.xtrace then xa(S, "1", true) end
    local ran = false -- the body sees $? as it was before the loop; no pass at all leaves 0
    local bst -- (the loop's status: its body's last, not what a $( ) in the header left)
    while true do
      if S.dbg and dt then X.debug(S, dt[2]) end
      if cond then local c = xa(S, X.strict(S, function() return cond(S) end), true) if X.asoft(S, "((: ", c) == 0 then break end elseif S.opts.xtrace then xa(S, "1", true) end
      ran = true
      if R.loop(S, body) then bst = nil break end
      bst = S.st
      S.line = line -- (the header's line again, after the body)
      if S.dbg and dt then X.debug(S, dt[3]) end
      if step then X.asoft(S, "((: ", xa(S, X.strict(S, function() return step(S) end), true)) elseif S.opts.xtrace then xa(S, "1", true) end
    end
    if not ran then X.keepps0(S) S.st = 0 elseif bst then S.st = bst end
  end))
end

-- arrays and assignment -----------------------------------------------------------------
-- the element n[ix]; ix is the index text after expansion (evaluated for indexed arrays)
function X.elem(S, n, ix, raw)
  local r
  -- raw: n is the base of a subscripted reference, taken as it is (a reference there has no elements)
  if raw then r = S.vars[n] if r and r.n then return nil end if not r then r = rec(S, n) end
  else n = deref(S, n) r = rec(S, n) end
  if not r then r = X.dynrec(S, n) end -- (a dynamic scalar: its element 0)
  if not r then if X.subint(S, ix) < 0 then say(S, n .. ": bad array subscript") end return nil end
  if r.A then return r.A[ix] end
  local i = X.subint(S, ix)
  if r.a then
    if i < 0 then
      local k = akeys(r.a) local m = k[#k]
      if not m then say(S, n .. ": bad array subscript") return nil end
      i = m + 1 + i
      if i < 0 then say(S, n .. ": bad array subscript") return nil end
    end
    return r.a[i]
  end
  if i == 0 or i == -1 then
    local v = r.v
    if v == nil and dyn(S, n) then v = dyn(S, n)(S) end
    return v
  end
  return nil
end
-- all values (and the keys) of n
function X.values(S, n)
  local r = rec(S, n)
  n = deref(S, n)
  if not r then
    local d = dyn(S, n) if d then return {d(S)}, {"0"} end
    return {}, {} end
  if r.a then local k = akeys(r.a) local o = {} for i, x in ipairs(k) do o[i] = r.a[x] k[i] = tostring(x) end return o, k end
  if r.A then local o, ks = {}, {} for _, x in ipairs(X.aorder(r)) do o[#o + 1] = r.A[x] ks[#ks + 1] = x end return o, ks end
  if r.v ~= nil then return {r.v}, {"0"} end
  local d = dyn(S, n) if d then return {d(S)}, {"0"} end
  return {}, {}
end
X.list = function(S, n) return (X.values(S, n)) end

-- attributes applied to a value being assigned
local ASGB = {declare = true, typeset = true, ["local"] = true, export = true, readonly = true, read = true, printf = true,
  mapfile = true, readarray = true, getopts = true} -- builtins that assign: an integer variable's error is told under their name
-- -l, -u, -c: a value made lower case, upper case, capitalized (a name reference's too)
local function casefold(S, r, v)
  if r.lc then v = vp.wcase(v, "l", X.ctypename(S)) elseif r.uc then v = vp.wcase(v, "u", X.ctypename(S))
  elseif r.cap and v ~= "" then local cs = X.chars(S, v) local first = table.remove(cs, 1)
    v = vp.wcase(first, "u", X.ctypename(S)) .. vp.wcase(concat(cs), "l", X.ctypename(S)) end
  return v
end
X.casefold = casefold
local attrval
function X.attrval(S, r, v, old) return attrval(S, r, v, old) end
attrval = function(S, r, v, old)
  -- (an integer's value is evaluated as let does: a subscript in it expanded, a[$i]; the old value first, n+=v)
  if r.i then local pf = ASGB[S.bltn] and S.bltn .. ": " or nil
    -- (S.iself: the variable assigned, unset as yet, is 0 in its own value under set -u, bash)
    local sl, si = S.inlet, S.iself S.inlet = true S.iself = r
    local ok, e = pcall(function() local o = old and X.toparith(S, old, pf) v = X.toparith(S, v, pf) if o then v = o + v end end)
    S.inlet = sl S.iself = si if not ok then error(e, 0) end return tostring(v) end
  -- (zsh's typeset -F n and -E n: the value evaluated, shown with n digits after the point, or n significant ones)
  if r.F or r.E then
    local sl = S.inlet S.inlet = true
    local ok, e = pcall(function() local x = X.arith(S, v ~= "" and v or "0") if old then x = X.arith(S, old ~= "" and old or "0") + x end return x + 0.0 end)
    S.inlet = sl if not ok then error(e, 0) end
    local d = r.F or r.E
    return format(r.F and "%." .. d .. "f" or "%." .. math.max(d - 1, 0) .. "e", e) end
  if old then v = old .. v end
  return casefold(S, r, v)
end
-- a command's n+=v: the value as the variable's attributes make it (an integer's sum)
function X.pfxapp(S, n, v) local r = S.vars[deref(S, n)] -- (set -u: an unset one appends to nothing, as x+=v does)
  local nu = S.opts.nounset S.opts.nounset = nil local ok, old = pcall(X.sv, S, n) S.opts.nounset = nu if not ok then error(old, 0) end
  if r and not r.n then return attrval(S, r, v, old) end return old .. v end
-- (set -e: a readonly variable's error ends the shell, wherever it is (bash); declare's and local's own do not)
function X.rosay(S, n) say(S, n .. ": readonly variable") if S.opts.errexit then X.exitnow(S, 1, {err = true}) end end
local function ronly(S, n) X.rosay(S, n) error({k = "abort", n = 1, ro = true}, 0) end
-- readonly: set so, or one of bash's own readonly dynamic ones (SHELLOPTS) while not unset
function X.isro(S, n) local r = S.vars[n] if r then return r.ro and true or false end return X.RODYN[n] and not (S.undyn and S.undyn[n]) and true or false end
-- n=v, n[ix]=v, n+=v; ix: nil, text, or a function returning text
function X.forset(S, n, v)
  local r = S.vars[n]
  -- (a reference takes each word as its target: a word that is no name, or a readonly reference, ends the loop with
  -- status 1, told, bash)
  if r and r.n then
    if r.ro then X.rosay(S, n) S.st = 1 return false end
    if not X.refname(v) then say(S, "`" .. v .. "': not a valid identifier") S.st = 1 return false end
    r.v = v r.decl = nil return
  end
  -- (a readonly name: told, the loop ends with status 1 and the list goes on, bash; false says so)
  if X.noasg(S, n) then S.st = 1 return false end
  local ok, e = pcall(X.assign, S, n, nil, false, v)
  if not ok then if type(e) == "table" and e.ro and not S.opts.posix then S.st = 1 return false end error(e, 0) end
end
local IGNASG = {GROUPS = true, FUNCNAME = true, BASH_SOURCE = true, BASH_LINENO = true, BASH_ARGV = true, BASH_ARGC = true}
X.IGNASG = IGNASG
-- (one of those the shell keeps: a builtin's assignment to it (read, printf -v, mapfile, for) fails, bash)
function X.noasg(S, n) return IGNASG[n] and not S.vars[n] and not (S.undyn and S.undyn[n]) end
-- dynamic ones an assignment leaves as they are (no error, bash)
local IGNDYN = {BASHPID = true, SRANDOM = true, EPOCHSECONDS = true, EPOCHREALTIME = true, BASH_COMMAND = true, BASH_MONOSECONDS = true, HISTCMD = true}
-- the frame a function's local name belongs to (nil: a global one)
local function ownframe(S, n) local fr = S.frames for k = #fr, 1, -1 do if fr[k][n] ~= nil then return k end end end
-- a function's local reference to its own name stands for the global variable of that name: its record (saved by
-- the outermost frame that hides it) is kept under a name of its own meanwhile, the alias returned, shared by such
-- references made later, and put back by the frame that made it when that returns (X.uprestore), bash
function X.upref(S, n)
  local fr = S.frames
  if not (fr and fr[#fr] and fr[#fr][n] ~= nil) then return nil end
  local j for k = 1, #fr do if fr[k][n] ~= nil then j = k break end end
  local a = "\0up\0" .. n
  if S.vars[a] ~= nil or S.upal and S.upal[n] then return a end
  S.vars[a] = fr[j][n] or nil fr[j][n] = false
  S.upal = S.upal or {} S.upal[n] = true
  local up = fr[#fr]["\0up"] if not up then up = {} fr[#fr]["\0up"] = up end
  up[n] = j
  return a
end
function X.uprestore(S, fr)
  local up = fr["\0up"] if not up then return end
  fr["\0up"] = nil
  for n, j in pairs(up) do local a = "\0up\0" .. n
    local t = j > #S.frames and fr or S.frames[j]
    t[n] = S.vars[a] or false S.vars[a] = nil S.upal[n] = nil end
end
-- f run with name t as it is seen from frame k: the record a later frame's local hides is put in place meanwhile
function X.atlevel(S, t, k, f, ...)
  local fr, at = S.frames, nil
  for j = k + 1, #fr do if fr[j][t] ~= nil then at = j break end end
  if not at then return f(...) end
  local cur = S.vars[t] S.vars[t] = fr[at][t] or nil
  local ok, e = pcall(f, ...)
  fr[at][t] = S.vars[t] or false S.vars[t] = cur
  if not ok then error(e, 0) end
  return e
end
-- an assignment through a function's local reference: its target as the reference's frame sees it, not as the
-- function running does (a local of the same name there is not it), bash
local function reflevel(S, n)
  local r = S.vars[n]
  if not (r and r.n and r.v and r.v ~= "" and S.frames and #S.frames > 0) then return end
  local t = match(r.v, "^[%a_][%w_]*") if not t or t == n then return end
  local k = ownframe(S, n) if not k or k == #S.frames then return end
  local tr = S.vars[t] if tr and tr.n then return end
  return t, k
end
local ZTIEDUP = {PATH = "path", CDPATH = "cdpath", MANPATH = "manpath"}
function X.assign(S, n, ix, append, v)
  -- (zsh: 0=value, for the function or file running)
  -- (zsh: for 2 in ...; a positional parameter by its number)
  -- (2+=x appends to $2)
  if S.zsh and match(n, "^[1-9]%d*$") then
    local k = tonumber(n)
    for q = #S.pos + 1, k - 1 do S.pos[q] = "" end
    local x = type(v) == "table" and table.concat(v, " ") or v
    S.pos[k] = append and (S.pos[k] or "") .. x or x
    return
  end
  -- (zsh: argv is the positional parameters; argv=word makes them that one word)
  if n == "argv" and S.zsh and not ix and not S.vars.argv then local o = append and table.move(S.pos, 1, #S.pos, 1, {}) or {} o[#o + 1] = type(v) == "table" and table.concat(v, " ") or v S.pos = o return end
  if n == "0" and S.zsh then S.zarg0 = {S.fstack and S.fstack[#S.fstack] or S, type(v) == "table" and table.concat(v, " ") or v} return end
  if type(ix) == "function" then ix = X.ixkey(S, n, ix(S)) end
  if not isname(n) then say(S, "`" .. n .. "': not a valid identifier") return end
  -- (an element through it: the target as the running function sees it, bash)
  local t, k if ix == nil then t, k = reflevel(S, n) end
  if t and not S.inref then S.inref = true local ok, e = pcall(X.atlevel, S, t, k, X.assign, S, n, ix, append, v) S.inref = nil if not ok then error(e, 0) end return e end
  do
    local r0 = S.vars[n]
    -- an unset reference takes the assigned name as its target
    if r0 and r0.n and (r0.v == nil or r0.v == "") and ix == nil then
      if r0.ro then ronly(S, n) end
      v = casefold(S, r0, v)
      -- (by a builtin, printf -v: told under its name, and that builtin fails)
      if not X.refname(v) then say(S, (S.errpfx or S.bltn and S.bltn .. ": " or "") .. "`" .. v .. "': not a valid identifier") error({k = "abort", n = 1, badnm = true}, 0) end
      r0.v = v r0.decl = nil return
    end
    local rix
    n, rix = deref(S, n)
    if n == "\0" then error({k = "abort", n = 1}, 0) end
    -- (a subscript on a reference to an element: its target is no name; a builtin fails, an assignment aborts)
    if rix and ix ~= nil then say(S, (S.errpfx or S.bltn and S.bltn .. ": " or "") .. "`" .. n .. "[" .. rix .. "]': not a valid identifier") error({k = "abort", n = 1, badix = true}, 0) end
    if rix then ix = X.aindex(S, n, rix, true, true) end
  end
  local r = S.vars[n]
  if r and r.ro or not r and X.RODYN[n] then ronly(S, n) end
  -- (one given for a command only: marked as assigned, R.exec)
  if r and r.tmp then r.tw = true end
  -- (bash: the shell keeps these; an assignment, to an element too, is lost)
  if not r and (IGNASG[n] or IGNDYN[n] and ix == nil) and not (S.undyn and S.undyn[n]) then return end
  -- (+=: RANDOM is an integer, its last value added to; SECONDS takes the text after its value, bash)
  if append and ix == nil and not r and (n == "RANDOM" or n == "SECONDS") and not (S.undyn and S.undyn[n]) then
    if n == "RANDOM" then v = tostring((S.rcur or 0) + (tointeger(X.arith(S, tostring(v))) or 0)) else v = DYN[n](S) .. tostring(v) end append = false end
  -- (BASH_SUBSHELL: the assignment sets the depth subshells count from, bash)
  -- (its leading decimal number, not evaluated)
  if n == "BASH_SUBSHELL" and ix == nil and not r and not (S.undyn and S.undyn[n]) then S.subdepth = tointeger(tonumber(match(tostring(v), "^%s*([-+]?%d+)") or "0")) or 0 return end
  if n == "RANDOM" and ix == nil and not (S.undyn and S.undyn[n]) and not r then local ok, x = pcall(X.arith, S, tostring(v)) x = ok and tointeger(x) or 0
    x = x & 0xffffffff if x >= 0x80000000 then x = x - 0x100000000 end S.rseed = x S.rcur = x S.rlast = nil return end
  -- (a local BASH_ARGV0 is a variable of the function's own)
  if n == "BASH_ARGV0" and not (S.undyn and S.undyn[n]) and not (S.frames and S.frames[1] and S.frames[#S.frames][n] ~= nil) then S.arg0 = tostring(v) end -- (it sets $0)
  if n == "PATH" then S.hashed = nil end
  if n == "BASH_XTRACEFD" and ix == nil then X.xtfd(S, append and ((r and r.v or "") .. tostring(v)) or tostring(v)) end
  if n == "OPTIND" and r and not ((tointeger(tonumber(v)) or 0) > 1) then r.go = nil end -- (1: getopts starts over)
  if n == "POSIXLY_CORRECT" and not S.opts.posix and not (r and r.ro) then X.setopt(S, "posix", true) end
  if ix ~= nil and not r and (n == "BASH_ALIASES" or n == "BASH_CMDS") then
    if n == "BASH_ALIASES" then
      -- (a name alias refuses is told and not made; += adds to the alias's text, bash)
      if find(ix, "[%s;|&()<>'\"`\\%$/]") or ix == "" then say(S, "`" .. ix .. "': invalid alias name") return end
      X.aliasdef(S, ix, append and (S.aliases and S.aliases[ix] or "") .. tostring(v) or v)
    else X.hashset(S, ix, v) end
    return
  end
  -- (an element of DIRSTACK past the first that is there: that directory of the stack replaced; others ignored)
  if ix ~= nil and not r and n == "DIRSTACK" and not (S.undyn and S.undyn[n]) then
    -- (its subscript arithmetic; += adds to the directory's name)
    local i, d = tointeger(tonumber(ix)) or tointeger(tonumber(X.aindex(S, n, ix, true, true))), S.dirstack
    -- (a negative one counts back from the stack's end, the working directory its first; past its start is a bad subscript)
    if i and i < 0 then local m = #(d or {}) + 1 + i if m < 0 then say(S, (S.ixspell or n .. "[" .. ix .. "]") .. ": bad array subscript") error({k = "abort", n = 1, badix = true}, 0) end i = m end
    if i and i >= 1 and d and i <= #d then local k = #d - i + 1 d[k] = append and d[k] .. tostring(v) or tostring(v) end
    return
  end
  -- (DIRSTACK=word: its element 0, the working directory, which an assignment does not change)
  if ix == nil and not r and n == "DIRSTACK" and not (S.undyn and S.undyn[n]) then return end
  -- (_ without a variable of its own: the assignment sets $_, which the next command replaces)
  if n == "_" and not r and ix == nil then S.lastarg = append and (S.lastarg or "") .. v or v return end
  if n == "LINENO" and not r and ix == nil and not (S.undyn and S.undyn[n]) then return end
  if n == "GLOBIGNORE" and ix == nil and v ~= "" then S.shopt.dotglob = true end -- (an empty one changes nothing)
  -- (SECONDS: a decimal number, blanks around it allowed, anything else 0; once it has been looked at, bash has made
  -- it an integer variable and the value is arithmetic)
  if n == "SECONDS" and not r and not (S.undyn and S.undyn[n]) then
    if S.secref then local ok, x = pcall(X.arith, S, tostring(v)) S.secbase = ok and tointeger(x) or 0
    else S.secbase = tointeger(tonumber(match(tostring(v), "^%s*([-+]?%d+)%s*$") or "0")) or 0 end S.t0 = vp.now() S.seclast = tostring(S.secbase) return end
  if not r and IGNASG[n] and not (S.undyn and S.undyn[n]) then return end -- (bash: the shell keeps these; an assignment is lost)
  -- (set -a: an array element made does not export its array, bash)
  if not r then r = {} S.vars[n] = r if S.opts.allexport and ix == nil then r.x = true end end
  local d0 = r.decl r.decl = nil
  if ix == nil then
    if (r.a or r.A) and S.opts.allexport then r.x = true end
    if r.a then aput(r.a, 0, attrval(S, r, v, append and r.a[0] or nil)) return end
    if r.A then aput(r.A, "0", attrval(S, r, v, append and r.A["0"] or nil)) X.akey(r, "0") return end
    -- (+= on a plain scalar: its pieces kept and joined when it is read, lib/pure/vbuf.lua)
    if not (append and not (r.i or r.F or r.E or r.lc or r.uc or r.cap or r.n) and VB.append(r, tostring(v))) then
      r.v = attrval(S, r, v, append and (r.v or "") or nil) end
    if S.opts.allexport then r.x = true end
    if n == "HISTTIMEFORMAT" then r.histassigned = true end
    -- (zsh: PATH and the others tied to an array made unique lose their repeated entries)
    if S.zsh and S.zuniq and ZTIEDUP[n] and S.zuniq[ZTIEDUP[n]] then
      local seen, o = {}, {} for d in (r.v .. ":"):gmatch("([^:]*):") do if not seen[d] then seen[d] = true o[#o + 1] = d end end
      if r.v ~= "" then r.v = concat(o, ":") end
    end
    return
  end
  if r.A then
    local old = append and r.A[ix] or nil
    r.decl = d0 local w = attrval(S, r, v, old) r.decl = nil
    aput(r.A, ix, w) X.akey(r, ix) return
  end
  -- indexed: a scalar becomes element 0 (not when its subscript is bad: it stays a scalar, bash)
  local i = X.subint(S, ix)
  if not r.a and i < 0 and not (r.v ~= nil and i == -1) then r.decl = d0 say(S, (S.ixspell or n .. "[" .. ix .. "]") .. ": bad array subscript") error({k = "abort", n = 1, badix = true}, 0) end
  if not r.a then local a = {} if r.v ~= nil then a[0] = r.v end r.a = a r.v = nil end
  if i < 0 then
    local k = akeys(r.a) local m = k[#k]
    if not m or m + 1 + i < 0 then r.decl = d0 say(S, (S.ixspell or n .. "[" .. ix .. "]") .. ": bad array subscript") error({k = "abort", n = 1, badix = true}, 0) end -- the rest of the command list is not run
    i = m + 1 + i
  end
  -- (an integer array only declared is unset in the element's own arithmetic, set -u, bash)
  r.decl = d0 local w = attrval(S, r, v, append and r.a[i] or nil) r.decl = nil
  aput(r.a, i, w) local m = AMAX[r.a] if m and i > m then AMAX[r.a] = i end
  if r.U then X.zuniq(r) end
end
-- the order bash lists an associative array in: its hash table's. 32-bit FNV-1 of the key over buckets that
-- start at 1024 and grow fourfold before an insert finds twice as many entries as buckets (the lists reversed by
-- the rehash); each bucket newest first. r.K (the keys in insertion order) stays the truth; r.H follows it lazily
-- and goes wherever the keys are replaced wholesale (an unset element drops its position: X.adel)
-- (each byte as a signed char, sign-extended, as bash's C does)
local function fnv1(k) local h = 2166136261 for i = 1, #k do local c = byte(k, i) if c > 127 then c = c | 0xffffff00 end h = ((h * 16777619) & 0xffffffff) ~ c end return h end
-- the keys as bash's table walks them: bucket by bucket (H.h: each key's hash, its bucket the low bits), in a bucket
-- newest first (Hfifo: oldest first). Placed by bucket counts, then each bucket's few keys ordered by position: O(n)
local function hwalk(H)
  local h, pos, nb, fifo = H.h, H.pos, H.nb, H.fifo
  local mask = nb - 1
  if H.n * 16 < nb then -- (few keys for the buckets: sorted)
    local o = {} for x in pairs(pos) do o[#o + 1] = x end
    sort(o, function(a, b) local x, y = h[a] & mask, h[b] & mask if x ~= y then return x < y end if fifo then return pos[a] < pos[b] end return pos[a] > pos[b] end)
    return o
  end
  local start = {} for b = 1, nb + 1 do start[b] = 0 end
  local o, n = {}, 0
  for x in pairs(pos) do local b = (h[x] & mask) + 2 start[b] = start[b] + 1 n = n + 1 o[n] = false end
  start[1] = 1 for b = 2, nb + 1 do start[b] = start[b] + start[b - 1] end
  local fill = table.move(start, 1, nb, 1, {})
  for x in pairs(pos) do local b = (h[x] & mask) + 1 local j = fill[b] fill[b] = j + 1
    local first, p = start[b], pos[x]
    while j > first and (fifo and pos[o[j - 1]] > p or not fifo and pos[o[j - 1]] < p) do o[j] = o[j - 1] j = j - 1 end
    o[j] = x end
  return o
end
function X.aorder(r)
  local H = r.H if not H then H = {nb = r.Hnb or 1024, n = 0, seq = 0, pos = {}, h = {}, fifo = r.Hfifo} r.H = H end
  if H.ord and H.at == #r.K and H.ord.k == r.K[#r.K] then local ok = true for _, k in ipairs(H.ord) do if r.A[k] == nil then ok = false break end end if ok then return H.ord end end
  for k in pairs(H.pos) do if r.A[k] == nil then X.adel(r, k) end end -- (removed some other way)
  for _, k in ipairs(r.K) do if r.A[k] ~= nil and not H.pos[k] then X.ains(r, k) end end
  local o = hwalk(H) o.k = r.K[#r.K] H.ord = o H.at = #r.K return o
end
-- a new key, at the head of its bucket (X.akey: at once, so growth sees the entries of the time)
function X.ains(r, k)
  local H = r.H if not H then H = {nb = r.Hnb or 1024, n = 0, seq = 0, pos = {}, h = {}} r.H = H end
  if H.pos[k] then return end
  if H.n >= 2 * H.nb then -- (grow: walk the table as it stands, each into the head of its new bucket)
    local cur = hwalk(H)
    H.nb = H.nb * 4 local pos = H.pos for i = 1, #cur do pos[cur[i]] = H.seq + i end H.seq = H.seq + #cur
  end
  H.seq = H.seq + 1 H.pos[k] = H.seq H.h[k] = fnv1(k) H.n = H.n + 1 H.ord = nil
end
-- an unset element: its key stays in r.K until half of r.K is such keys (then r.K is rebuilt: O(1) amortized)
function X.adel(r, k) local H = r.H if H and H.pos[k] then H.pos[k] = nil H.h[k] = nil H.n = H.n - 1 H.ord = nil end
  r.Kdead = (r.Kdead or 0) + 1
  if r.Kdead * 2 > #r.K then local K, seen = {}, {} for _, x in ipairs(r.K) do if r.A[x] ~= nil and not seen[x] then seen[x] = true K[#K + 1] = x end end r.K = K r.Kdead = 0 if H then H.ord = nil end end end
-- an associative array's key as declare -p and ${a[@]@K} show it: bare unless the shell would read it specially
function X.dqkey(k) return (k == "" or k == "@" or X.needc(k) or find(k, "[%s\"'\\$`%[%]%*%?!%^{}|&;<>()]") or find(k, "^[~#]") or find(k, "[=:]~")) and X.dqv(k) or k end
-- k into the keys (once): r.H, built from r.K when missing, answers whether it is there
function X.akey(r, k) local K = r.K
  if not r.H then r.H = {nb = r.Hnb or 1024, n = 0, seq = 0, pos = {}, h = {}} for i = 1, #K do X.ains(r, K[i]) end end
  if r.H.pos[k] then return end K[#K + 1] = k X.ains(r, k) end
-- a copy of a variable's record (local -I, a {var} redirection's undo): its appended pieces joined (lib/pure/vbuf.lua),
-- its tables copied, and an associative array's key index (r.H) copied too, so that a key added to one is not
-- taken to be in the other
function X.reccopy(r)
  local c = {}
  for k, v in pairs(VB.flat(r)) do
    if type(v) == "table" then local t = {} for k1, v1 in pairs(v) do t[k1] = v1 end v = t end
    c[k] = v end
  local H = c.H
  if H then local pos, h = {}, {} for k, x in pairs(H.pos) do pos[k] = x end for k, x in pairs(H.h) do h[k] = x end H.pos, H.h, H.ord = pos, h, nil end
  return c
end
-- n=( elements ) and n+=( elements ); elems: function(S) -> {value | {key,value,append}}
-- the elements of name=( ), expanded as for an associative array when name is one (or is made one)
local function arrelems(S, n, f, kind)
  local isA = kind == "A" do local n1 = deref(S, n) local r0 = n1 and S.vars[n1] if r0 and r0.A then isA = true end end
  local oa = S.akv S.akv = isA or nil
  local ok, e = pcall(f, S) S.akv = oa
  if not ok then error(e, 0) end
  return e
end
function X.setarr(S, n, append, f, kind)
  -- (a readonly variable refused before its elements expand, bash)
  do local n0, ix0 = deref(S, n) if n0 and n0 ~= "\0" and not ix0 and X.isro(S, n0) then ronly(S, n) end end
  local e = arrelems(S, n, f, kind)
  if S.zsh and n == "argv" and not S.vars.argv then
    local o = append and table.move(S.pos, 1, #S.pos, 1, {}) or {}
    for _, x in ipairs(e) do if type(x) ~= "table" then o[#o + 1] = x end end
    S.pos = o return
  end
  if S.zsh and n == "dirstack" and not S.vars.dirstack then
    local o = append and table.move(S.dirstack or {}, 1, #(S.dirstack or {}), 1, {}) or {}
    for _, x in ipairs(e) do if type(x) ~= "table" then table.insert(o, 1, x) end end
    S.dirstack = o return
  end
  -- (zsh: typeset -U keeps the first of equal elements)
  if S.zsh and X.Z.TIED[n] and X.Z.istied(S, n) then return X.Z.settied(S, n, append, e) end
  local n1, rix = deref(S, n)
  if n1 == "\0" then error({k = "abort", n = 1}, 0) end
  if rix then say(S, "`" .. n1 .. "[" .. rix .. "]': not a valid identifier") error({k = "abort", n = 1}, 0) end
  n = n1
  local r = S.vars[n]
  if X.isro(S, n) then ronly(S, n) end
  -- (a reference with no target: it stops being one and takes the list, told, bash)
  if r and r.n and (r.v == nil or r.v == "") then say(S, "warning: " .. n .. ": removing nameref attribute") r.n = nil r.v = nil end
  if not r and IGNASG[n] and not (S.undyn and S.undyn[n]) then return end
  -- (DIRSTACK=(...): each element replaces the directory of the stack at its index, those past the first that are there)
  if not r and n == "DIRSTACK" and not (S.undyn and S.undyn[n]) then
    local d, nx = S.dirstack, 0
    for _, x in ipairs(e) do local i, v, ap if type(x) == "table" then i, v, ap = X.subint(S, x[1]), x[2], x[3] else i, v = nx, x end
      -- (a negative index there is a bad subscript, bash)
      if i and i < 0 then say(S, "[" .. tostring(x[1]) .. "]=" .. tostring(v) .. ": bad array subscript") error({k = "abort", n = 1, badix = true}, 0) end
      if i then nx = i + 1 if d and i >= 1 and i <= #d then local k = #d - i + 1 d[k] = ap and d[k] .. v or v end end end
    return end
  -- (the alias and hash tables as arrays: a list assigned adds to them; after unset it is a variable again)
  if not r and (n == "BASH_ALIASES" or n == "BASH_CMDS") and not (S.undyn and S.undyn[n]) then
    local i = 1
    while i <= #e do local x = e[i]
      local k, v if type(x) == "table" then k, v, i = x[1], x[2], i + 1 else k, v, i = x, e[i + 1] or "", i + 2 end
      if n == "BASH_ALIASES" then X.aliasdef(S, k, v) else X.hashset(S, k, v) end
    end
    return
  end
  if not r then r = {} S.vars[n] = r end
  r.decl = nil
  if kind == "A" and not r.A then r.A, r.K, r.a, r.v, r.H = {}, {}, nil, nil, nil end
  if r.A then
    local oldA = r.A
    if not append then r.A, r.K, r.H = {}, {}, nil end
    local i = 1
    -- (a list whose first word is no [key]=value is one of keys and values: a [k]=v in it is that text, bash)
    local kvm = e[1] ~= nil and type(e[1]) ~= "table"
    while i <= #e do
      local x = e[i]
      if kvm and type(x) == "table" then x = "[" .. tostring(x[4] or x[1]) .. "]" .. (x[3] and "+=" or "=") .. tostring(x[2]) end
      if kvm and type(e[i + 1]) == "table" then local y = e[i + 1] e[i + 1] = "[" .. tostring(y[4] or y[1]) .. "]" .. (y[3] and "+=" or "=") .. tostring(y[2]) end
      if type(x) == "table" and x[4] then x = {x[4], x[2], x[3]} end
      if type(x) == "table" and x[1] == "" then -- (an empty key: bash refuses it, and the rest of the line)
        say(S, "['']=" .. X.quote(x[2]) .. ": bad array subscript") error({k = "abort", n = 1}, 0) end
      if type(x) == "table" then local old = x[3] and oldA[x[1]] or nil aput(r.A, x[1], attrval(S, r, x[2], old)) X.akey(r, x[1]) i = i + 1
      elseif type(e[1]) == "table" then
        say(S, n .. ": " .. X.quote(x) .. ": must use subscript when assigning associative array")
        if S.script then error({k = "exit", n = 1, err = true}, 0) end error({k = "abort", n = 1, soft = true}, 0)
      else
        -- key value pairs (bash 5.1); an empty key is told and its pair left out, the rest assigned (bash)
        local v = e[i + 1]
        if x == "" then say(S, "'': bad array subscript") if S.opts.errexit then X.exitnow(S, 1, {err = true, ee = true}) end else aput(r.A, x, attrval(S, r, v or "")) X.akey(r, x) end i = i + 2
      end
    end
    return
  end
  local function badix(S, t) say(S, t .. ": bad array subscript")
    if S.script then error({k = "exit", n = 1, err = true}, 0) end error({k = "abort", n = 1, soft = true}, 0) end
  local a
  if append then
    if r.a then a = r.a else a = {} if r.v ~= nil then a[0] = r.v end end
  else a = {} end
  local nx = amax(a) + 1
  -- (-i: each element's arithmetic sees the ones before it, in the array as it is being made, bash)
  if r.i then r.a, r.v = a, nil end
  for _, x in ipairs(e) do
    if type(x) == "table" then
      if x[1] == "" then say(S, "[]" .. (x[3] and "+=" or "=") .. x[2] .. ": bad array subscript") error({k = "abort", n = 1}, 0) end
      local i = X.subint(S, x[1])
      if i < 0 then i = amax(a) + 1 + i end
      -- (an index before the first: an assignment error, which ends a script)
      if i < 0 then badix(S, "[" .. x[1] .. "]" .. (x[3] and "+=" or "=") .. x[2]) end
      aput(a, i, attrval(S, r, x[2], x[3] and a[i] or nil)) nx = i + 1
      local m = AMAX[a] if m and i > m then AMAX[a] = i end
    else if nx < 0 then badix(S, n .. "[" .. nx .. "]") end aput(a, nx, attrval(S, r, x)) local m = AMAX[a] if m and nx > m then AMAX[a] = nx end nx = nx + 1 end
  end
  r.a, r.v = a, nil
  if r.U then X.zuniq(r) end
end
-- a declaration builtin's name=( ): kept aside for the builtin, which sees a marker word
-- xtrace -----------------------------------------------------------------------------------------
local function pwname(uid)
  local f = uid and io.open("/etc/passwd") if not f then return nil end
  for l in f:lines() do local n, u = match(l, "^([^:]*):[^:]*:(%d+):") if u == uid then f:close() return n end end
  f:close()
end
-- \w with PROMPT_DIRTRIM n > 0: past n components (after a leading ~), the first ones become ...
function X.dirtrim(S, p)
  local n = tointeger(tonumber(scalar(S, "PROMPT_DIRTRIM") or "")) or 0
  if n <= 0 then return p end
  local head, rest = match(p, "^(~/)(.*)$")
  if not head then head, rest = match(p, "^(/)(.*)$") end
  if not head then return p end
  local cs = {} for c in rest:gmatch("[^/]+") do cs[#cs + 1] = c end
  if #cs <= n then return p end
  return (head == "/" and "" or "~/") .. ".../" .. concat(cs, "/", #cs - n + 1, #cs)
end
-- a prompt string decoded and expanded; marks: \[ and \] become \1 and \2 (as readline's), for the line editor to give
-- what is between them no columns; else they are dropped
function X.prompt(S, v, marks)
  local pv = S.shopt.promptvars ~= false or S.opts.posix
  local o, i, n = {}, 1, #v
  local function lit(s) if pv then s = gsub(s, '[\\$`"]', "\\%0") end o[#o + 1] = s end -- (expanded as in double quotes: \" is a quote)
  local function host() local f = R.rawopen("/proc/sys/kernel/hostname") local h = f and f:read("l") or "localhost" if f then f:close() end return h end
  local function pwd() return R.get(S, "PWD") or S.cwd or vp.getcwd() or "" end
  local function tilde(d) local h = R.get(S, "HOME")
    if h and h ~= "" and h ~= "/" and (d == h or sub(d, 1, #h + 1) == h .. "/") then return "~" .. sub(d, #h + 1) end return d end
  local function date(f) -- (the C library's strftime, in the shell's LC_TIME and exported TZ, as printf's %(...)T)
    local function lv(k) local r = S.vars[k] return r and r.v ~= nil and r.v ~= "" and tostring(r.v) or nil end
    local zr = S.vars.TZ local zv = zr and zr.x and zr.v ~= nil and tostring(zr.v) or nil
    local zone if zv ~= os.getenv("TZ") then zone = zv or false end
    local ok, r = pcall(vp.strftime, f, os.time(), zone, lv("LC_ALL") or lv("LC_TIME") or lv("LANG"))
    return ok and r or "" end
  while i <= n do
    local c = sub(v, i, i)
    if c ~= "\\" or i == n then o[#o + 1] = c i = i + 1
    else
      local d = sub(v, i + 1, i + 1) i = i + 2
      if d == "a" then o[#o + 1] = "\a" elseif d == "e" then o[#o + 1] = "\27" elseif d == "n" then o[#o + 1] = "\n"
      elseif d == "r" then o[#o + 1] = "\r" elseif d == "\\" then o[#o + 1] = "\\" elseif d == "[" or d == "]" then if marks then o[#o + 1] = d == "[" and "\1" or "\2" end
      elseif d == "s" then lit(match(S.shname or S.arg0 or "bash", "[^/]*$")) -- (the shell's name: a script's is not)
      elseif d == "v" then lit("5.3") elseif d == "V" then lit("5.3.0")
      elseif d == "u" then lit(pwname(R.get(S, "UID")) or os.getenv("USER") or "")
      elseif d == "h" then lit((match(host(), "^[^.]*"))) elseif d == "H" then lit(host())
      elseif d == "w" then lit(X.dirtrim(S, tilde(pwd())))
      elseif d == "W" then local p = pwd() local t = tilde(p) lit(t == "~" and t or p == "/" and "/" or match(p, "[^/]*$"))
      elseif d == "$" then lit(R.get(S, "EUID") == "0" and "#" or "$")
      elseif d == "!" then lit(tostring((S.hist and #S.hist or 0) + (S.histbase or 0) + 1)) elseif d == "#" then lit(tostring(S.cmdno or 1))
      elseif d == "j" then local k = 0 for _, j in ipairs(S.jobs or {}) do if not j.st then k = k + 1 end end lit(tostring(k))
      elseif d == "l" then lit("tty")
      elseif d == "t" then lit(date("%H:%M:%S")) elseif d == "T" then lit(date("%I:%M:%S"))
      elseif d == "@" then lit(date("%I:%M %p")) elseif d == "A" then lit(date("%H:%M")) elseif d == "d" then lit(date("%a %b %d"))
      elseif d == "D" and sub(v, i, i) == "{" then local e = find(v, "}", i, true)
        local f = sub(v, i + 1, e and e - 1 or nil) lit(date(f == "" and "%X" or f)) i = e and e + 1 or n + 1 -- (unterminated: to the end)
      -- (three octal digits, no fewer: else the text stays, bash)
      elseif match(v, "^[0-7][0-7][0-7]", i - 1) then local m = sub(v, i - 1, i + 1) local c = tonumber(m, 8) & 255 if c > 0 then o[#o + 1] = string.char(c) end i = i + 2
      else o[#o + 1] = "\\" .. d end
    end
  end
  local s = concat(o)
  if not pv then return s end
  local xt, st, cs = S.opts.xtrace, S.st, S.csubst
  -- (off while it is expanded: $- has no x then, but SHELLOPTS still lists xtrace, bash)
  local xp = S.xtps4 S.opts.xtrace = nil S.xtps4 = xt
  local ok, r = pcall(X.wordexp, S, s, true)
  S.opts.xtrace, S.st, S.csubst, S.xtps4 = xt, st, cs, xp
  if not ok and type(r) == "table" and r.k == "syntax" then -- (a text that does not parse: said, shown as written)
    local b = find(tostring(r.m), "`", 1, true) and match(s, "`.*$")
    say(S, b and 'bad substitution: no closing "`" in ' .. b or s .. ": bad substitution")
  end
  return ok and r or s
end
-- PS4, expanded; its first character repeated once more per level of command substitution and eval
function X.ps4(S)
  local r = S.vars.PS4
  local ps = r and r.v or ""
  if find(ps, "[$`\\]") then -- (a prompt: its escapes decoded, then expanded; $? stays as it was)
    local ok, f = pcall(X.prompt, S, ps)
    S.opts.xtrace = true
    if ok then ps = f end
  end
  -- (the first character: a multibyte one whole in a multibyte locale)
  if ps ~= "" and (S.xlev or 0) > 0 then local c1 = sub(ps, 1, 1) if X.ismb(S) then c1 = X.mbpieces(sub(ps, 1, 4))[1][1] end ps = string.rep(c1, S.xlev) .. ps end
  return ps
end
-- BASH_XTRACEFD: looked at when it is given a value (a number of an open descriptor, else told and standard error);
-- emptied or unset, the descriptor it named is closed (bash); a value it got otherwise is looked at on first use
function X.xtfd(S, v, quiet)
  if v == nil or v == "" then if S.xtfd and not quiet then vp.close(S.xtfd) end S.xtfd, S.xtv = nil, v return end
  local n = tointeger(tonumber(match(v, "^%s*(%d+)%s*$") or ""))
  if n and n <= 2147483647 and vp.dup2(n, n) then S.xtfd = n else S.xtfd = nil
    if not quiet then say(S, "BASH_XTRACEFD: " .. v .. ": invalid value for trace file descriptor") end end
  S.xtv = v
end
function X.xt(S, text)
  local r = S.vars.BASH_XTRACEFD local v = r and r.v
  if v ~= S.xtv then X.xtfd(S, v, true) end
  -- (one closed since: the trace goes to the standard error again, bash)
  if S.xtfd and not vp.dup2(S.xtfd, S.xtfd) then S.xtfd = nil end
  vp.write(S.xtfd or 2, X.ps4(S) .. text .. "\n")
end
-- text expanded as bash expands a prompt or here-document body ($, `, \ and arithmetic); compiled once per text
local wcache = {}
-- dq: as the text of double quotes, without the quotes (\" is a quote: a prompt)
function X.wordexp(S, txt, dq)
  local k = (S.zsh and "z" or "") .. X.lockey(S, txt) .. (dq and "\0dq" .. txt or txt)
  local f = wcache[k]
  if not f then f = load(R.frontend("bash").word(txt, (dq or S.zsh) and {dq = dq, zsh = S.zsh} or nil), "=word", "t", R.genv)() if #txt < 4096 then wcache[k] = f end end
  return f(S)
end
-- a word as a trace shows it
-- (# and ~ are quoted only where they would mean something: # first, ~ first or after = or :)
local function xq(w)
  -- (characters beyond ASCII that print, in a multibyte locale, need no quotes)
  local a = w if find(w, "[\128-\255]") and X.mbcur() and not X.needc(w) then a = gsub(w, "[\128-\255]+", "x") end
  if match(a, "^[%w%%+,%-%./:=@_#~]+$") and not match(w, "^[#~]") and not find(w, "[=:]~") then return w end return X.quote(w) end
X.xq = xq
-- name=value assignments: traced, then made
-- a subscript just expanded: an associative array's key with its tilde expanded (see idxcode)
function X.ixkey(S, n, ix)
  local tl = S.ixtl S.ixtl = nil
  if tl and tl[1] == ix and (S.vars[deref(S, n)] or {}).A then return tl[2](S) end
  return ix
end
function X.tassign(S, n, ix, append, v, raw)
  -- (an indexed array's element written @ or *, not one an expansion gives: a bad subscript, the rest of the line not
  -- run, bash)
  local w = raw or type(ix) == "string" and ix
  if (w == "@" or w == "*") and not (S.vars[deref(S, n)] or {}).A then say(S, n .. "[" .. w .. "]: bad array subscript") error({k = "abort", n = 1, badix = true}, 0) end
  if type(ix) == "function" then ix = X.ixkey(S, n, ix(S)) end
  -- (zsh: a[(r)pat]=x, the element a search flag finds)
  if S.zsh and type(ix) == "string" and find(ix, "%([rRiI]+%)") then ix = X.Z.flagix(S, deref(S, n), ix) or ix end
  -- (zsh: functions[name]=body defines a function)
  if S.zsh and n == "functions" and not S.vars.functions and type(ix) == "string" and not append then return X.Z.setfunc(S, ix, type(v) == "table" and table.concat(v, " ") or v or "") end
  if S.zsh and n == "aliases" and not S.vars.aliases and type(ix) == "string" and not append then X.aliasdef(S, ix, type(v) == "table" and table.concat(v, " ") or v or "") return end
  -- (zsh: an element of path, cdpath or manpath while tied is written through its scalar; of argv, the positional
  -- parameters)
  if S.zsh and type(ix) == "string" and ix ~= "" and ix ~= "@" and ix ~= "*" and not match(ix, "^%(") and (X.Z.TIED[n] and X.Z.istied(S, n) or n == "argv" and not S.vars.argv) then
    return X.Z.settiedix(S, n, ix, type(v) == "table" and table.concat(v, " ") or v or "", append) end
  -- (zsh: ranges, a scalar's characters and indices before the start are zsh's own; otherwise counted from 1)
  if S.zsh and X.Z.wantsub(S, deref(S, n), ix, append) then return X.Z.setsub(S, deref(S, n), ix, {type(v) == "table" and table.concat(v, " ") or v or ""}, false, append) end
  -- (zsh: a+=word on an indexed array adds an element, unless KSH_ARRAYS)
  if S.zsh and append and (not ix or ix == "" or ix == "@" or ix == "*") and not X.Z.opt(S, "ksharrays") then
    if X.Z.TIED[n] and X.Z.istied(S, n) then return X.Z.settied(S, n, true, {type(v) == "table" and table.concat(v, " ") or v or ""}) end
    local r = S.vars[deref(S, n)]
    if r and r.a then return X.setarr(S, deref(S, n), true, function() return {type(v) == "table" and table.concat(v, " ") or v or ""} end) end
  end
  if S.zsh and ix and ix ~= "" and not (S.vars[deref(S, n)] or {}).A then ix = X.aindex(S, n, ix) end
  -- (no subscript written, or an associative array's empty key: bash refuses it, and the rest of the line)
  if raw and (raw == "" or ix == "" and (S.vars[deref(S, n)] or {}).A) then say(S, n .. "[" .. raw .. "]: bad array subscript") error({k = "abort", n = 1}, 0) end
  if S.opts.xtrace then X.xt(S, n .. (ix and "[" .. ix .. "]" or "") .. (append and "+=" or "=") .. (v == "" and "" or xq(v))) end
  -- (the arithmetic text handed over with the subscript is gone after it: an associative array's leaves it unused,
  -- and the state must not keep a function, which a strand cannot copy)
  local ok, e = pcall(X.assign, S, n, ix, append, v)
  S.ixraw = nil
  if not ok then error(e, 0) end
end
-- the values of an array assignment as declare's trace shows them: ('a' 'b c') or (['k']='v')
local function arrtext(e)
  local o = {}
  for _, x in ipairs(e) do
    if type(x) == "table" then o[#o + 1] = "[" .. X.quote(x[1]) .. "]" .. (x[3] and "+=" or "=") .. X.quote(x[2])
    else o[#o + 1] = X.quote(x) end
  end
  return "(" .. concat(o, " ") .. ")"
end
function X.listmember(S, t) say(S, t .. ": cannot assign list to array member") error({k = "abort", n = 1}, 0) end
function X.tsetarr(S, n, append, f, raw)
  if S.opts.xtrace then
    -- (its text as written is traced before its words are expanded, bash)
    if raw then X.xt(S, raw) return X.setarr(S, n, append, f) end
    local e = arrelems(S, n, f)
    X.xt(S, n .. (append and "+=" or "=") .. arrtext(e))
    return X.setarr(S, n, append, function() return e end)
  end
  return X.setarr(S, n, append, f)
end
-- [[ ]] primaries: traced with their expanded operands
local function cdisp(w) if w == "" then return "''" end return w end
function X.ct1(S, ng, op, w) S.clast = nil if S.opts.xtrace then X.xt(S, "[[ " .. ng .. op .. " " .. cdisp(w) .. " ]]") end return w end
function X.ct2(S, ng, op, l, r) S.clast = nil
  if S.opts.xtrace then X.xt(S, "[[ " .. ng .. cdisp(l) .. " " .. op .. " " .. cdisp(r) .. " ]]") end
  -- an arithmetic error in an operand makes this primary false; the rest of the expression goes on
  local ok, v = pcall(X.test2, S, op, l, r)
  if ok then return v end
  if type(v) == "table" and v.k == "cond1" then return false end
  error(v, 0)
end
-- (a pattern as traced: bash's escapes, not every one of ours; a glob's @ and +)
local function pdisp(p, keep) return (gsub(p, "\\(.)", function(c) if find(keep, c, 1, true) then return c end return "\\" .. c end)) end
function X.cmatch(S, ng, op, l, p) S.clast = nil if S.opts.xtrace then X.xt(S, "[[ " .. ng .. cdisp(l) .. " " .. op .. " " .. cdisp(pdisp(p, "@+")) .. " ]]") end return X.patmatch(S, p, l, true) end
function X.cregex(S, ng, l, p) S.clast = nil if S.opts.xtrace then X.xt(S, "[[ " .. ng .. cdisp(l) .. " =~ " .. cdisp(p) .. " ]]") end return X.regex(S, l, p) end
-- a command line: prefix assignments, then the words (declare's array values were traced already);
-- export and readonly also trace the assignments they make
function X.xtcmd(S, argv, assigns)
  if assigns then for _, a in ipairs(assigns) do X.xt(S, a[1] .. "=" .. ((a[2] or "") == "" and "" or xq(a[2]))) end end
  local o, later = {}, {}
  local c = 1 -- (under command and builtin too, and command's options)
  while argv[c] == "command" or argv[c] == "builtin" do c = c + 1 if argv[c - 1] == "command" then while argv[c] and match(argv[c], "^%-") do c = c + 1 end end end
  local decl = argv[c] == "export" or argv[c] == "readonly"
  for i = 1, #argv do
    local w = argv[i]
    local dn = match(w, "^([%a_][%w_]*)%+?=%zarr%d+$")
    if dn then o[#o + 1] = dn
    else
      o[#o + 1] = xq(w)
      if decl and i > c and match(w, "^[%a_][%w_]*%+?=") then later[#later + 1] = w end
    end
  end
  X.xt(S, concat(o, " "))
  -- (export and readonly trace their assignments as they make them: under their own redirections, bash)
  S.xtlater = #later > 0 and later or nil
end
function X.xtasg(S, n, v) X.xt(S, n .. "=" .. ((v or "") == "" and "" or xq(v))) end
function X.xtlater(S) local l = S.xtlater S.xtlater = nil
  if l and S.opts.xtrace then for _, w in ipairs(l) do local n, v = match(w, "^([^=]*=)(.*)$") X.xt(S, n .. (v == "" and "" or xq(v))) end end end
function X.darr(S, n, append, f, args)
  S.darr = S.darr or {}
  local id = #S.darr + 1
  if S.opts.xtrace then -- (traced now: expanded as for an associative array when an option before it says -A)
    local kind for i = 2, #(args or {}) do if match(args[i], "^%-%a*A") then kind = "A" end end
    local e = arrelems(S, n, f, kind) X.xt(S, n .. (append and "+=" or "=") .. arrtext(e)) f = function() return e end
  else -- (split by the IFS of the words' expansion, not one assigned before the command: IFS=: declare -a a=($x))
    local ifs, g = S.vars.IFS, f
    f = function(S) local cur = S.vars.IFS if cur == ifs then return g(S) end
      S.vars.IFS = ifs local ok, r = pcall(g, S) if S.vars.IFS == ifs then S.vars.IFS = cur end if not ok then error(r, 0) end return r end
  end
  S.darr[id] = {n = n, append = append, f = f}
  local mark = n .. (append and "+=" or "=") .. "\0arr" .. id
  -- (bash assigns a declaration's array operand as the words are expanded, with the options before it: the
  -- operands after it see the array, local a=("$@") n=${#a[@]}; the builtin then passes it over)
  local bn = args and args[1]
  if (bn == "declare" or bn == "typeset" or bn == "local" or bn == "readonly" or bn == "export") and not S.funcs[bn] and X.BB and X.BB[bn] then
    local a1 = {bn}
    for i = 2, #args do if match(args[i], "^[-+]") and args[i] ~= "-" and args[i] ~= "+" then a1[#a1 + 1] = args[i] end if args[i] == "--" then break end end
    a1[#a1 + 1] = mark
    -- (one that makes a local, declare in a function without -g, sees no variable of a caller's or global)
    local glob = false for i = 2, #a1 - 1 do if match(a1[i], "^%-%a*g") then glob = true end end
    local fr = S.frames and S.frames[#S.frames]
    local mklocal = bn == "local" or (bn == "declare" or bn == "typeset") and fr and not glob and fr[n] == nil
    -- (a readonly global it would shadow: told (under the function's name by local), then by the builtin, bash)
    if mklocal and fr and S.vars[n] and S.vars[n].ro then local g = true for k = 1, #S.frames do if S.frames[k][n] ~= nil then g = false end end
      if g then say(S, (bn == "local" and tostring(DYN.FUNCNAME(S)) .. ": " or "") .. n .. ": readonly variable") end end
    -- (a readonly one: an error of the expansion, the command not run, bash)
    if not mklocal and S.vars[n] and S.vars[n].ro then say(S, n .. ": readonly variable") error({k = "abort", n = 1}, 0) end
    -- (the elements are expanded before the variable is made: local a=("$a" x) takes the outer a)
    -- (an associative array's list, by -A, is expanded as key-value words)
    -- (by an associative array it assigns, without -A: expanded as an indexed one's, split, bash)
    local isA = false for i = 2, #a1 - 1 do if match(a1[i], "^%-%a*A") then isA = true end end
    local g = S.darr[id].f local oa = S.akv S.akv = isA or nil
    local okx, ev = pcall(function() return table.pack(g(S)) end) S.akv = oa
    if not okx then error(ev, 0) end
    S.darr[id].f = function() return table.unpack(ev, 1, ev.n) end
    local ob = S.bltn S.bltn = bn
    -- (zsh: its own typeset, which knows -U and the rest of zsh's options)
    local bf = S.zsh and X.ZB[bn] or X.BB[bn]
    local ok, st = pcall(bf, S, a1)
    S.bltn = ob
    if not ok then error(st, 0) end
    S.darr[id].done = true S.darr[id].st = st
  end
  return mark
end
-- (a command of assignments only: its process substitutions are closed once it is done, bash)
function X.astatus(S) if S.psubs then X.psubclose(S, S.clev or 0) end local st = S.csubst or 0 S.csubst = nil S.pipestatus = nil S.lastarg = nil local r = R.status(S, st) X.jumpnow(S) return r end
function X.jumpnow(S) local j = S.pendjump if j then S.pendjump = nil error(j, 0) end end -- (no words: $_ is empty after)

-- ${ } -------------------------------------------------------------------------------------
-- extglob operators are taken by the setting when the match runs (as bash); [[ ]] always takes them (always: true)
-- in a UTF-8 locale ? and [...] take a character: libc's fnmatch cannot be relied on to count them (glibc matches
-- a two-byte character by ? and by ?? alike), so each multibyte character of pattern and string is given one byte of
-- its own above 127, in code point order (ranges keep their sense), and they are matched as bytes; a [:class:] gets
-- the bytes of those in it. Not done where either is not valid UTF-8, or with more than 128 such characters
local CHP = "[\0-\127\194-\253][\128-\191]*"
local function mbmap(p, s)
  if not (find(p, "[\128-\255]") or find(s, "[\128-\255]")) or not utf8.len(p) or not utf8.len(s) then return p, s end
  local set, list = {}, {}
  for _, x in ipairs({p, s}) do for ch in x:gmatch(CHP) do if #ch > 1 and not set[ch] then set[ch] = true list[#list + 1] = ch end end end
  if #list == 0 or #list > 128 then return p, s end
  table.sort(list, function(a, b) return utf8.codepoint(a) < utf8.codepoint(b) end)
  local m = {} for i, ch in ipairs(list) do m[ch] = char(127 + i) end
  p = gsub(p, CHP, m)
  -- (a [:class:]: the bytes of the characters in it join it, each character asked of the library by itself, in
  -- the script's locale)
  if find(p, "[:", 1, true) then
    local lc = R.cur and X.ctypename(R.cur)
    p = gsub(p, "%[:(%a+):%]", function(c)
      local x = {} for _, ch in ipairs(list) do if vp.regex("^[[:" .. c .. ":]]$", ch, false, "", lc) then x[#x + 1] = m[ch] end end
      return "[:" .. c .. ":]" .. concat(x) end)
  end
  return p, (gsub(s, CHP, m))
end
-- the C library's extended patterns take \) \( \| inside a group as its end, a group or a separator: written as
-- the bracket [)] (as bash means them: the character), and so is \[. Inside a group a ( with no operator before it, its ), and a
-- [ with no ] to close it are characters too (bash), escaped for the library; so is a | in that ( )
-- a bracket expression with [:class:], [=c=] or [.sym.] items before other text: the items moved to its end (the
-- same set; a - that would then start a range moved to the front)
local function egbracket(b)
  local h = match(b, "^%[[!^]?%]?") local body = sub(b, #h + 1, -2)
  if not find(body, "%[[:=.].-[:=.]%].") then return b end
  local cls, rest, k, hy = {}, {}, 1, false
  while k <= #body do local ch = sub(body, k, k)
    local e = ch == "[" and match(body, "^%[([:=.])", k) and find(body, sub(body, k + 1, k + 1) .. "]", k + 2, true)
    if e then cls[#cls + 1] = sub(body, k, e + 1) k = e + 2
      -- (a - right after one is a character: kept, at the end where it starts no range)
      if sub(body, k, k) == "-" and k < #body then hy = true k = k + 1 end
    elseif ch == "\\" then rest[#rest + 1] = sub(body, k, k + 1) k = k + 2
    else rest[#rest + 1] = ch k = k + 1 end end
  local r = concat(rest)
  if sub(r, -1) == "-" and sub(r, -2, -2) ~= "\\" and not match(h, "%]$") then r = "-" .. sub(r, 1, -2) end
  return h .. r .. concat(cls) .. (hy and "-" or "") .. "]"
end
local function egesc(p)
  if not find(p, "[%[(\\]") then return p end
  local o, i, n, st = {}, 1, #p, {}
  while i <= n do local c = sub(p, i, i)
    if c == "\\" then local x = sub(p, i + 1, i + 1)
      if #st > 0 and (x == ")" or x == "(" or x == "|" or x == "[") then o[#o + 1] = "[" .. x .. "]" else o[#o + 1] = c .. x end i = i + 2
    elseif c == "[" then local j = i + 1 if sub(p, j, j) == "!" or sub(p, j, j) == "^" then j = j + 1 end if sub(p, j, j) == "]" then j = j + 1 end
      -- (a [:class:], [=c=] or [.sym.] inside is part of it)
      while j <= n and sub(p, j, j) ~= "]" do
        if sub(p, j, j) == "\\" then j = j + 1
        elseif match(p, "^%[[:=.]", j) then local k = sub(p, j + 1, j + 1) local e = find(p, k .. "]", j + 2, true) if e then j = e + 1 end end
        j = j + 1 end
      -- (in a group, its ( ) and | escaped, and its classes put last: the library would end the group there, or
      -- the bracket after a class)
      if j <= n then local b = sub(p, i, j) if #st > 0 then b = gsub(b, "[()|]", "\\%0") b = egbracket(b) end o[#o + 1] = b i = j + 1 else o[#o + 1] = #st > 0 and "[[]" or c i = i + 1 end
    elseif find("?*+@!", c, 1, true) and sub(p, i + 1, i + 1) == "(" then st[#st + 1] = true o[#o + 1] = c .. "(" i = i + 2
    elseif c == "(" and #st > 0 then st[#st + 1] = false o[#o + 1] = "[(]" i = i + 1
    elseif c == ")" and #st > 0 then o[#o + 1] = st[#st] and c or "[)]" st[#st] = nil i = i + 1
    -- (a | in such a ( ) is a character too, bash)
    elseif c == "|" and #st > 0 and st[#st] == false then o[#o + 1] = "[|]" i = i + 1
    else o[#o + 1] = c i = i + 1 end
  end
  return concat(o)
end
-- [:word:] and [:ascii:] (bash's) as the library's; a class of no known name is an empty set (bash: [[:foo:]x] is
-- x), written as the reversed range ~-!, which matches nothing
local CLASSES = {alnum = 1, alpha = 1, blank = 1, cntrl = 1, digit = 1, graph = 1, lower = 1, print = 1, punct = 1, space = 1, upper = 1, xdigit = 1}
local function bashclass(p)
  if not find(p, "[:", 1, true) then return p end
  local o, i, n, inb = {}, 1, #p, false
  while i <= n do local c = sub(p, i, i)
    if c == "\\" then o[#o + 1] = sub(p, i, i + 1) i = i + 2
    elseif not inb and c == "[" then inb = true o[#o + 1] = c i = i + 1
      local d = sub(p, i, i) if d == "!" or d == "^" then o[#o + 1] = d i = i + 1 end
      if sub(p, i, i) == "]" then o[#o + 1] = "]" i = i + 1 end
    elseif inb and c == "[" and match(p, "^%[[:=.]", i) then
      local k = sub(p, i + 1, i + 1) local e = find(p, k .. "]", i + 2, true)
      if not e then o[#o + 1] = c i = i + 1 else
        local t = sub(p, i, e + 1)
        o[#o + 1] = t == "[:word:]" and "_[:alnum:]" or t == "[:ascii:]" and "\1-\127" or k == ":" and not CLASSES[sub(t, 3, -3)] and "~-!" or t i = e + 2 end
    elseif inb and c == "]" then inb = false o[#o + 1] = c i = i + 1
    else o[#o + 1] = c i = i + 1 end
  end
  return concat(o)
end
local function patmatch(S, p, s, always, cs, xf)
  if X.zrx and S.zsh and find(p, "[\1-\5]") then return X.zrx(S, p, s) end
  local sh = S.shopt or {}
  p = bashclass(p)
  if always or sh.extglob then p = egesc(p) end
  local mbon = X.ismb(S)
  -- (nocasematch beyond ASCII: both sides in the locale's lower case first; not with a [:class:], which takes the
  -- characters as they are, bash)
  if mbon and sh.nocasematch and not cs and (find(p, "[\128-\255]") or find(s, "[\128-\255]")) and X.casemod and not find(p, "[:", 1, true) then
    p, s = X.casemod(S, p, ",,", "?"), X.casemod(S, s, ",,", "?") end
  if mbon then p, s = mbmap(p, s) end
  local r, e = vp.fnmatch(p, s, ((always or sh.extglob) and "e" or "") .. (sh.nocasematch and not cs and "i" or "") .. (mbon and "" or "c") .. (xf or "") .. "E")
  -- (a pattern nested too deeply or too costly for the matcher: an error of the command, never a quiet no match)
  if r == nil then abort(S, e, 2) end
  return r
end
X.patmatch = patmatch
-- characters are UTF-8 sequences when the script's locale (LC_ALL, LC_CTYPE, LANG) is a UTF-8 one, else bytes, as in
-- bash (none set: C); a string that is not valid UTF-8 counts bytes either way
-- (none set: the locale the shell started with, as bash goes back to it)
local MB0 do local n = os.getenv("LC_ALL") if not n or n == "" then n = os.getenv("LC_CTYPE") end if not n or n == "" then n = os.getenv("LANG") end
  MB0 = n ~= nil and find(n:lower(), "utf%-?8") ~= nil end
-- (a locale named: what the system says its character set is (hi_IN is UTF-8, en_US is not); one not installed is C)
local MBC = {}
-- (one not installed leaves the locale as it was, as bash's setlocale failing does: the last answer stands)
local function mbclass(n) local c = MBC[n] if c == nil then
    if vp.codeset then local cs = vp.codeset(n) if cs == nil then c = "none" else c = cs:upper() == "UTF-8" end else c = find(n:lower(), "utf%-?8") ~= nil end
    MBC[n] = c end
  return c end
local function mb(S) local n = X.ctypename(S) if n == nil then return MB0 end
  local c = mbclass(n)
  if c == "none" then if S.lastmb == nil then return MB0 end return S.lastmb end
  S.lastmb = c
  return c end
X.mb = mb
X.ismb = mb
-- ($'...' is decoded as it is read, in the locale of the moment: the parser asks; a text compiled and kept is
-- kept apart per kind of locale when it may hold \u or \U, X.lockey)
function X.lockey(S, src) if find(src, "\\[uU]") and not mb(S) then return "\0c" end return "" end
-- what mb(S) answers, without keeping it as the last answer (the compile cache's stamp looks, it does not set)
local function mbpeek(S) local n = X.ctypename(S) if n == nil then return MB0 end
  local c = mbclass(n)
  if c == "none" then if S.lastmb == nil then return MB0 end return S.lastmb end
  return c end
function X.nombnow() local S = R.cur return S and S.bash and not mbpeek(S) end
-- X.ccnomb: the answer a cached unit was parsed with, while it is parsed again (rt/ccache)
do local ok, F = pcall(R.frontend, "bash") if ok and type(F) == "table" and F.setnomb then F.setnomb(function() if X.ccnomb ~= nil then return X.ccnomb end local S = R.cur return S and S.bash and not mb(S) end) end end
-- characters in a multibyte locale: a UTF-8 sequence is one, and so is each byte that is part of none (bash)
local function mbchars(s) local o, i = {}, 1 while i <= #s do local c = R.chat(true, s, i) o[#o + 1] = c i = i + #c end return o end
local function utf8len(S, s) if not mb(S) then return #s end return utf8.len(s) or #mbchars(s) end
local function usub(S, s, i, j) -- characters i..j (1-based, inclusive)
  if not mb(S) then return sub(s, i, j) end
  if utf8.len(s) then
    local n = utf8.len(s)
    if j > n then j = n end
    if i > j then return "" end
    local a = utf8.offset(s, i)
    local b = utf8.offset(s, j + 1)
    return sub(s, a, (b or #s + 1) - 1)
  end
  return concat(mbchars(s), "", math.max(i, 1), math.min(j, #mbchars(s)))
end
local function chars(S, s) if mb(S) then return mbchars(s) end local o = {} for c in s:gmatch(".") do o[#o + 1] = c end return o end
X.chars = chars
-- the places a value may be cut: between characters (in a multibyte locale a character is a UTF-8 sequence; a byte
-- that starts none is one by itself)
local function cuts(S, v)
  local o = {0}
  if not (mb(S) and find(v, "[\128-\255]")) then for i = 1, #v do o[#o + 1] = i end return o end
  local i = 1
  while i <= #v do
    local m = match(v, "^[\194-\244][\128-\191]*", i)
    local n = m and #m or 1
    if m and (n < 2 or not utf8.len(sub(v, i, i + n - 1))) then n = 1 end
    i = i + n o[#o + 1] = i - 1
  end
  return o
end
-- a pattern that is plain text: the text (its \ escapes undone), else nil. Not with a byte beyond ASCII, nocasematch,
-- an extglob group, or a locale other than UTF-8 or C (the second byte of a character can be ASCII there)
local function litpat(S, p)
  local bare = find(p, "\\", 1, true) and gsub(p, "\\.", "") or p
  if find(bare, "[%*%?%[]") or find(p, "[\128-\255]") then return nil end
  local sh = S.shopt
  if sh and (sh.nocasematch or sh.extglob and find(bare, "[@!+]%(")) then return nil end
  local l = X.ctypename(S)
  if l and l ~= "C" and l ~= "POSIX" and not find(string.upper(l), "UTF%-?8") then return nil end
  if bare == p then return p end
  return (gsub(p, "\\(.)", "%1"))
end
local function trim(S, v, op, p)
  local lit = litpat(S, p)
  if lit then
    if op == "#" or op == "##" then if sub(v, 1, #lit) == lit then return sub(v, #lit + 1) end return v end
    if lit ~= "" and sub(v, -#lit) == lit then return sub(v, 1, #v - #lit) end return v
  end
  local c = cuts(S, v)
  if op == "#" then for k = 1, #c do local i = c[k] if patmatch(S, p, sub(v, 1, i), nil, true) then return sub(v, i + 1) end end
  elseif op == "##" then for k = #c, 1, -1 do local i = c[k] if patmatch(S, p, sub(v, 1, i), nil, true) then return sub(v, i + 1) end end
  elseif op == "%" then for k = #c, 1, -1 do local i = c[k] if patmatch(S, p, sub(v, i + 1), nil, true) then return sub(v, 1, i) end end
  elseif op == "%%" then for k = 1, #c do local i = c[k] if patmatch(S, p, sub(v, i + 1), nil, true) then return sub(v, 1, i) end end end
  return v
end
X.trim = trim
local function replace(S, v, op, p, rep)
  rep = rep or ""
  -- & in the replacement stands for the match (patsub_replacement); \& and \\ (quoted text, R.rep) for themselves
  local on = not (S.shopt and S.shopt.patsub_replacement == false)
  local plain = not on or not find(rep, "[\\&]") -- (off: R.rep left it as it is)
  local function r1(m)
    if plain then return rep end
    local o, i = {}, 1
    while i <= #rep do local c = sub(rep, i, i)
      local d = sub(rep, i + 1, i + 1)
      if c == "\\" and (d == "&" or d == "\\") then o[#o + 1] = d i = i + 2
      elseif c == "&" and on then o[#o + 1] = m i = i + 1
      else o[#o + 1] = c i = i + 1 end end
    return concat(o)
  end
  if p == "" then
    if op == "/#" then return r1("") .. v elseif op == "/%" then return v .. r1("") end
    return v
  end
  -- A single ASCII digit range has the same spelling in Lua and Bash.
  -- Pass a function so that replacement text keeps Bash's quoting rules.
  if (op == "/" or op == "//") and match(p, "^%[[0-9]%-[0-9]%]$") then
    return (gsub(v, p, r1, op == "/" and 1 or nil))
  end
  -- (in a multibyte locale a match starts and ends between characters)
  local cut
  if X.ismb(S) and find(v, "[\128-\255]") then cut = {[0] = true} local e = 0 for _, pc in ipairs(X.mbpieces(v)) do e = e + #pc[1] cut[e] = true end end
  local function at(j) return not cut or cut[j] end
  if op == "/#" then for j = #v, 0, -1 do if at(j) and patmatch(S, p, sub(v, 1, j)) then return r1(sub(v, 1, j)) .. sub(v, j + 1) end end return v end
  if op == "/%" then for j = 1, #v + 1 do if at(j - 1) and patmatch(S, p, sub(v, j)) then return sub(v, 1, j - 1) .. r1(sub(v, j)) end end return v end
  local lit = (op == "/" or op == "//") and litpat(S, p)
  if lit and lit ~= "" then local o, i = {}, 1
    while true do local a, b = find(v, lit, i, true)
      if not a then break end
      o[#o + 1] = sub(v, i, a - 1) o[#o + 1] = r1(lit) i = b + 1
      if op == "/" then break end end
    if i == 1 then return v end
    o[#o + 1] = sub(v, i) return concat(o) end
  local o, i = {}, 1
  local n = #v
  local empty = patmatch(S, p, "") -- (a pattern that matches nothing (?(z)): replaced before each character with no longer match)
  -- (an empty value: bash replaces it only for a pattern of stars or one *(...) group)
  if n == 0 then return empty and (match(p, "^%*+$") or match(p, "^%*%b()$")) and r1("") or v end
  local mbon = X.ismb(S)
  while i <= n do
    local hit
    for j = n, i, -1 do if at(j) and patmatch(S, p, sub(v, i, j)) then hit = j break end end
    if hit then
      o[#o + 1] = r1(sub(v, i, hit))
      i = hit + 1
      if op ~= "//" then o[#o + 1] = sub(v, i) return concat(o) end
    else
      if empty then o[#o + 1] = r1("") if op ~= "//" then o[#o + 1] = sub(v, i) return concat(o) end end
      local c = mbon and R.chat(true, v, i) or sub(v, i, i) o[#o + 1] = c i = i + #c end
  end
  return concat(o)
end
X.replace = replace
-- the locale for collation (ranges, [[ < ]]): LC_ALL, LC_COLLATE, LANG as the script has them now
function X.collname(S)
  local V = S.vars
  local r = V.LC_ALL if r and r.v and r.v ~= "" then return r.v end
  r = V.LC_COLLATE if r and r.v and r.v ~= "" then return r.v end
  r = V.LANG if r and r.v and r.v ~= "" then return r.v end
  return nil
end
-- the locale for character classes and case: LC_ALL, LC_CTYPE, LANG as the script has them now
function X.ctypename(S)
  local V = S.vars
  local r = V.LC_ALL if r and r.v and r.v ~= "" then return r.v end
  r = V.LC_CTYPE if r and r.v and r.v ~= "" then return r.v end
  r = V.LANG if r and r.v and r.v ~= "" then return r.v end
  return nil -- none set: the locale the shell started with
end
local casemod
function X.casemod(S, v, op, p) return casemod(S, v, op, p) end
casemod = function(S, v, op, p)
  if p == nil and (op == "^^" or op == ",,") and not find(v, "[\128-\255]") then return vp.wcase(v, op == "^^" and "u" or "l", X.ctypename(S)) end
  if p == nil then p = "?" elseif p == "" then return v end
  local cs = chars(S, v)
  for i, c in ipairs(cs) do
    if (op == "^" or op == "," or op == "~") and i > 1 then break end
    if patmatch(S, p, c, true, true) then -- (extended patterns whatever extglob says, bash)
      cs[i] = vp.wcase(c, (op == "~" or op == "~~") and "t" or (op == "^" or op == "^^") and "u" or "l", X.ctypename(S))
    end
  end
  return concat(cs)
end
-- does s need $'...': a control character, or bytes that are no UTF-8 character
local function mbcur() local S = R.cur return not S or not S.bash or X.ismb(S) end
X.mbcur = mbcur
-- in a multibyte locale: s's pieces beyond ASCII, each a character and whether it prints (a C1 control or a byte
-- of no character does not)
-- does code point cp print in the shell's locale? (C1 controls do not; the C library decides the rest)
function X.wprint(cp)
  if cp < 0xA0 then return false end
  local S = R.cur local nm = S and S.bash and X.ctypename(S)
  if nm then local r = vp.wprint(cp, nm) if r ~= nil then return r end end
  return true
end
local function mbpieces(s)
  local o, i, n = {}, 1, #s
  while i <= n do
    local c = byte(s, i)
    if c < 128 then o[#o + 1] = {char(c), true, true} i = i + 1
    else
      local l = (c >= 0xC2 and c <= 0xDF) and 2 or (c >= 0xE0 and c <= 0xEF) and 3 or (c >= 0xF0 and c <= 0xF4) and 4 or 0
      local ch = l > 0 and sub(s, i, i + l - 1)
      if ch and #ch == l and utf8.len(ch) == 1 then o[#o + 1] = {ch, X.wprint(utf8.codepoint(ch))} i = i + l
      else o[#o + 1] = {char(c), false} i = i + 1 end
    end
  end
  return o
end
function X.needc(s)
  if find(s, "[%c\127]") then return true end
  if not find(s, "[\128-\255]") then return false end
  if not mbcur() then return true end
  for _, p in ipairs(mbpieces(s)) do if not p[2] then return true end end
  return false
end
X.mbpieces = mbpieces
-- %q / ${x@Q}: quoted for reuse as input
function X.quote(s)
  if s == "" then return "''" end
  if s == "'" then return "\\'" end
  if X.needc(s) then
    local o = {}
    -- (in a multibyte locale a character that prints stays as it is; the rest, byte by byte, in octal)
    local ps = mbcur() and mbpieces(s)
    local bytes = {}
    if ps then for _, p in ipairs(ps) do if p[2] and not p[3] then bytes[#bytes + 1] = p[1] else for k = 1, #p[1] do bytes[#bytes + 1] = byte(p[1], k) end end end
    else for k = 1, #s do bytes[k] = byte(s, k) end end
    for _, c in ipairs(bytes) do
      if type(c) == "string" then o[#o + 1] = c goto nextc end
      local e = ({[7] = "\\a", [8] = "\\b", [9] = "\\t", [10] = "\\n", [11] = "\\v", [12] = "\\f", [13] = "\\r", [27] = "\\E", [39] = "\\'", [92] = "\\\\"})[c]
      if e then o[#o + 1] = e elseif c < 32 or c >= 127 then o[#o + 1] = format("\\%03o", c) else o[#o + 1] = char(c) end
      ::nextc::
    end
    return "$'" .. concat(o) .. "'"
  end
  return "'" .. gsub(s, "'", "'\\''") .. "'"
end
-- printf %q: backslashes before what the shell would read specially
function X.lvname(s)
  local n = match(s, "^[%a_][%w_]*")
  if not n then return false end
  if #n == #s then return true end
  if sub(s, #n + 1, #n + 1) ~= "[" then return false end
  local i, d = #n + 2, 1
  while i <= #s do
    local c = sub(s, i, i)
    if c == "\\" then i = i + 1
    elseif c == "'" then local e = find(s, "'", i + 1, true) if not e then return false end i = e
    elseif c == '"' then local j = i + 1 while j <= #s and sub(s, j, j) ~= '"' do if sub(s, j, j) == "\\" then j = j + 1 end j = j + 1 end if j > #s then return false end i = j
    elseif c == "$" and sub(s, i + 1, i + 1) == "(" then local pd, j = 0, i + 1
      while j <= #s do local cj = sub(s, j, j) if cj == "(" then pd = pd + 1 elseif cj == ")" then pd = pd - 1 if pd == 0 then break end end j = j + 1 end
      if j > #s then return false end i = j
    elseif c == "[" then d = d + 1
    elseif c == "]" then d = d - 1 if d == 0 then return i == #s and i > #n + 2 end end
    i = i + 1
  end
  return false
end
function X.bquote(s)
  if s == "" then return "''" end
  if X.needc(s) then return X.quote(s) end
  local o = {}
  for i = 1, #s do
    local c = sub(s, i, i)
    if find(c, "[ \t\"'\\|&;()<>!{}*%[%]?%^$`,]") or (c == "~" and (i == 1 or find(sub(s, i - 1, i - 1), "[=:]"))) or (c == "#" and i == 1) or (c == "=" and false) then o[#o + 1] = "\\" .. c
    else o[#o + 1] = c end
  end
  return concat(o)
end
-- the echo -e / printf %b escapes; returns text and whether \c was met
function X.escapes(t, isb)
  local o, i = {}, 1
  while i <= #t do
    local c = sub(t, i, i)
    if c ~= "\\" then
      local j = find(t, "\\", i, true) or #t + 1
      o[#o + 1] = sub(t, i, j - 1) i = j
    else
      local d = sub(t, i + 1, i + 1)
      local m = ({n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", e = "\27", E = "\27", ["\\"] = "\\"})[d]
      if m then o[#o + 1] = m i = i + 2
      elseif d == "c" then return concat(o), true
      elseif d == "0" then local h = match(t, "^[0-7]?[0-7]?[0-7]?", i + 2) o[#o + 1] = char(tonumber(h ~= "" and h or "0", 8) & 255) i = i + 2 + #h
      elseif match(d, "[1-7]") and isb then local h = match(t, "^[0-7][0-7]?[0-7]?", i + 1) o[#o + 1] = char(tonumber(h, 8) & 255) i = i + 1 + #h
      elseif d == "x" then local h = match(t, "^%x%x?", i + 2) if h then o[#o + 1] = char(tonumber(h, 16)) i = i + 2 + #h else o[#o + 1] = "\\x" i = i + 2 if isb and X.onxmiss then X.onxmiss() end end
      elseif d == "u" or d == "U" then local h = match(t, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?", i + 2)
        if h then local n = tonumber(h, 16)
          -- (not ASCII, in a locale without multibyte characters: written back as the escape, bash)
          if n > 127 and R.cur and R.cur.bash and not X.ismb(R.cur) then o[#o + 1] = format(n <= 0xFFFF and "\\u%04X" or "\\U%08X", n)
          else o[#o + 1] = n <= 0x7FFFFFFF and utf8.char(n) or "" end i = i + 2 + #h else o[#o + 1] = "\\" .. d i = i + 2 if isb and X.onumiss then X.onumiss(d) end end
      elseif d == "" then o[#o + 1] = "\\" i = i + 1
      else o[#o + 1] = "\\" .. d i = i + 2 end
    end
  end
  return concat(o), false
end
-- the declare -p form of a value
function X.dquote(s) return '"' .. gsub(s, '[\\"$`]', "\\%0") .. '"' end
-- a value as declare -p shows it: double quotes, or $'...' when it holds control characters
function X.dqv(s) if X.needc(s) then return X.quote(s) end return X.dquote(s) end
function X.attrs(r)
  local o = {}
  if r.a then o[#o + 1] = "a" end
  if r.A then o[#o + 1] = "A" end
  if r.i then o[#o + 1] = "i" end
  if r.n then o[#o + 1] = "n" end
  if r.ro then o[#o + 1] = "r" end
  if r.t then o[#o + 1] = "t" end
  if r.x then o[#o + 1] = "x" end
  if r.lc then o[#o + 1] = "l" end -- (bash's order: the case attributes last)
  if r.uc then o[#o + 1] = "u" end
  if r.cap then o[#o + 1] = "c" end
  return concat(o)
end
function X.declform(S, n, r)
  local fl = X.attrs(r)
  local head = "declare -" .. (fl == "" and "-" or fl) .. " " .. n
  if r.decl and r.v == nil and not (r.a and next(r.a)) and not (r.A and next(r.A)) then return head end
  if r.a then
    local o = {} for _, k in ipairs(akeys(r.a)) do o[#o + 1] = "[" .. k .. "]=" .. X.dqv(r.a[k]) end
    return head .. "=(" .. concat(o, " ") .. ")"
  end
  if r.A then
    local o = {} for _, k in ipairs(X.aorder(r)) do if r.A[k] ~= nil then o[#o + 1] = "[" .. X.dqkey(k) .. "]=" .. X.dqv(r.A[k]) .. " " end end
    return head .. "=(" .. concat(o) .. ")"
  end
  if r.v == nil then return head end
  return head .. "=" .. X.dqv(r.v)
end
local function transform(S, n, v, x, r, key)
  if v == nil then
    if x == "a" then return r and X.attrs(r) or "" end
    return nil end
  if x == "U" then return casemod(S, v, "^^", "?") elseif x == "L" then return casemod(S, v, ",,", "?") -- (the locale's case)
  elseif x == "u" then return casemod(S, v, "^", "?")
  elseif x == "Q" then return X.quote(v)
  elseif x == "E" then
    -- (\u and \U beyond ASCII in a locale without multibyte characters: written back as the escape, bash)
    if not X.ismb(S) and find(v, "\\[uU]") then
      v = gsub(v, "(\\+)([uU])(%x+)", function(bs, d, h)
        if #bs % 2 == 0 then return nil end
        local hx = match(h, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?") local n = tonumber(hx, 16)
        if n <= 127 then return nil end
        return sub(bs, 1, -2) .. "\\\\" .. format(n <= 0xFFFF and "u%04X" or "U%08X", n) .. sub(h, #hx + 1) end) end
    -- (\c\ is control-backslash, the backslash after it taken alone, not as \\ as in $'...', bash)
    if find(v, "\\c\\") then local o, i = {}, 1
      while i <= #v do local c = sub(v, i, i)
        if c ~= "\\" then o[#o + 1] = c i = i + 1
        elseif sub(v, i + 1, i + 2) == "c\\" then o[#o + 1] = "\28" i = i + 3
        else o[#o + 1] = sub(v, i, i + 1) i = i + 2 end end
      v = concat(o) end
    return (match(R.frontend("bash").ansidecode(v), "^[^%z]*")) -- ($'...''s escapes; a NUL ends it)
  elseif x == "P" then return X.prompt and X.prompt(S, v) or v
  elseif x == "A" then
    if not match(n, "^[%a_][%w_]*$") then return "" end -- (a positional or special parameter: nothing)
    n = deref(S, n) if n == "\0" then return "" end
    local fl = r and X.attrs(r) or "" -- (an array's element: the array's attributes, the element's value)
    -- (a local of the function running: declare, bash)
    if fl == "" then local fr = S.frames and S.frames[#S.frames] if fr and fr[n] ~= nil then return "declare " .. n .. "=" .. X.quote(v) end return n .. "=" .. X.quote(v) end
    return "declare -" .. fl .. " " .. n .. "=" .. X.quote(v)
  elseif x == "a" then return r and X.attrs(r) or ""
  elseif x == "K" or x == "k" then return X.quote(v)
  end
  return v
end

-- the general ${...}: returns fragments
-- flags: 1 quoted, 2 colon, 4 indirect, 8 star (for ${!x*} and keys)
-- (plain: ${name[*]} with no operator, joined as it is in a here document too)
local function listfrags(vals, q, star, S, pos, plain)
  if not star and S.inhd then S.hdat = true end
  if star then
    if q and S.inhd and not plain then local ifs = scalar(S, "IFS")
      return {{3, hdmark(S, concat(vals, starsep(S)), concat(vals, ifs == "" and "" or " "))}} end
    if q then return {{3, concat(vals, starsep(S))}} end
    return {{5, vals, true}}
  end
  return {{q and 4 or 5, vals}}
end
local function badsub(S, text) abort(S, text .. ": bad substitution", 1) end
-- a brace expression that makes too many words to expand when compiled (lib/bash/brace.lua MAXWORDS, MAXSIZE)
function X.bracemax(S, n) abort(S, "brace expansion: " .. n .. " words, too many (at most 100000 words, 2 MB, in a script): write a loop", 1) end
function X.bad(S, text) badsub(S, text) end
local pe0
-- (a list an operator made is marked: an assignment joins it with IFS; bash joins these, unquoted, with a space
-- as it does the plain list: replacement, case changes, substrings, the keys)
local PLAINOP = {["-"] = true, ["+"] = true, ["="] = true, ["?"] = true, len = true}
local UNQPLAIN = {["/"] = true, ["//"] = true, ["/#"] = true, ["/%"] = true, ["^"] = true, ["^^"] = true, [","] = true, [",,"] = true,
  ["~"] = true, ["~~"] = true, sub = true, keys = true}
function X.pe(S, n, op, ...)
  local r = pe0(S, n, op, ...)
  -- (${a[@]@A}: the declare command's words, joined with spaces; ${@@A}'s set command is a list as others)
  if op and not PLAINOP[op] and not (UNQPLAIN[op] and ((...) or 0) & 1 == 0) and not (op == "@" and select(3, ...) == "A" and n ~= "@" and n ~= "*") and type(r) == "table" then for _, f in ipairs(r) do if type(f) == "table" and (f[1] == 4 or f[1] == 5) then f.op = true end end end
  return r
end
pe0 = function(S, n, op, flags, idx, w, w2)
  local q, colon, ind = flags & 1 ~= 0, flags & 2 ~= 0, flags & 4 ~= 0
  if ind and not op and (n == "?" or n == "#") and S.opts.posix then
    op = n n = "!" ind = false flags = flags & ~4
    w = function() if op == "?" then return {} end return "" end
  end
  local tag = q and 3 or 2
  if op == "keys" then
    if S.vars[n] and S.vars[n].n and select(2, deref(S, n)) then return listfrags({}, q, flags & 8 ~= 0, S) end -- (a reference to an element: no keys)
    local _, ks = X.values(S, n)
    return listfrags(ks, q, flags & 8 ~= 0, S)
  end
  if op == "names" then
    return listfrags(X.varnames(S, n), q, flags & 8 ~= 0, S)
  end
  -- (a subscript that is an expansion is a key even when it gives @ or *)
  local dynidx = type(idx) == "function"
  -- (lit: a key from an expansion whose subscript has no single quotes or backslashes, which leave their \1 marks
  -- (S.ixraw): its bytes are its own, \001 and \002 among them)
  local lit
  if dynidx then S.ixraw = nil idx = idx(S) lit = S.ixraw == nil end
  -- ${!ref} of a name reference: the name it refers to
  -- (with an operator, the operator works on that name: ${!r@Q} is 'v')
  local refname
  if ind and not idx then local r = S.vars[n] if r and r.n and (not op or (r.v and r.v ~= "")) then
    local last = n
    if (r.v or "") == "" then say(S, n .. ": invalid indirect expansion") error({k = "abort", n = 1, soft = true}, 0) end -- (a reference to nothing)
    for _ = 1, 8 do local t = S.vars[last] local nx = S.vars[t.v or ""] if not (nx and nx.n and nx.v and nx.v ~= "") then break end last = t.v end
    if not op then return {{tag, S.vars[last].v or ""}} end
    refname = S.vars[last].v ind = false end end
  -- (a reference to an element, subscripted: nothing; [@] and [*] give no words, bash)
  if idx and not ind and S.vars[n] and S.vars[n].n then local _, rix = deref(S, n) if rix then n = "\0" if idx ~= "@" and idx ~= "*" or dynidx then idx = nil end end end
  if not idx and not ind and S.vars[n] and S.vars[n].n then local d, rix = deref(S, n) if rix == "@" or rix == "*" then n, idx = d, rix end end
  -- (${!ref}: the name ref refers to; a reference with none, an invalid indirect expansion)
  if ind and not idx and S.vars[n] and S.vars[n].n and (S.vars[n].v or "") == "" then say(S, n .. ": invalid indirect expansion") error({k = "abort", n = 1, soft = true}, 0) end
  if ind and not idx and S.vars[n] and S.vars[n].n then ind = false end
  -- ${!name}: the value of name names the parameter
  local itext -- idx is then text from that value (expanded when it is used)
  -- (a target unbound under set -u is named as written: !r, !a[@])
  local indname = ind and "!" .. n .. (idx and "[" .. tostring(idx) .. "]" or "") or nil
  if ind then
    local t
    if (idx == "@" or idx == "*") and not dynidx then
      -- (joined: [@] by spaces, "x y" no name; [*] by IFS's first character, which may make one)
      local vals = X.values(S, n) if #vals > 0 then t = concat(vals, idx == "*" and R.ifs1(S, R.get(S, "IFS")) or " ") end
    elseif idx then t = X.elem(S, n, X.aindex(S, n, idx, nil, nil, lit and not itext)) else t = scalar(S, n) end
    -- bash: an array without elements names nothing (a default applies; set -u: unbound); an unset reference is
    -- an invalid indirect expansion whatever follows, an empty one no name
    if t == nil and idx and idx ~= "@" and idx ~= "*" and not S.vars[n] and not X.rec(S, n) and not X.dynrec(S, n) and not DYNAA[n] then -- (no such variable)
      say(S, n .. "[" .. tostring(idx) .. "]: invalid indirect expansion") error({k = "abort", n = 1, soft = true}, 0)
    elseif t == nil and idx and idx ~= "@" and idx ~= "*" then n, idx = "\0", nil -- (an unset element: empty)
    elseif t == nil and (idx == "@" or idx == "*" or n == "@" or n == "*" or not idx and (match(n, "^%d+$") or match(n, "^[#%?%-%$!]$"))) then -- (as no positional parameters)
      if S.opts.nounset and not (op == "-" or op == "=" or op == "+" or op == "?") then fatal(S, indname .. ": unbound variable") end
      n, idx = "\0", nil
    elseif t == nil then say(S, n .. ": invalid indirect expansion") error({k = "abort", n = 1, soft = true}, 0) end -- (posix mode too: the shell goes on)
    local nn, ii = match(t or "", "^([%a_][%w_]*)%[(.*)%]$")
    if t == nil then
    -- (an element named: its subscript not empty; ${!p:=x} assigns no element)
    elseif nn and ii ~= "" then n, idx = nn, ii itext = true
    elseif isname(t) or match(t, "^%d+$") or match(t, "^[@%*#%?%-%$!]$") then n, idx = t, nil
    else say(S, t .. ": invalid variable name") error({k = "abort", n = 1, soft = true}, 0) end
  end
  local isarr, star, vals, v = false, false, nil, nil
  local r
  if n == "@" or n == "*" then isarr, star = true, n == "*" vals = table.move(S.pos, 1, #S.pos, 1, {})
  elseif (idx == "@" or idx == "*") and not dynidx then isarr, star = true, idx == "*"
    -- ${#a[@]}: the count alone, without the sorted keys (a loop that tests it as the array grows stays fast)
    local r = op == "len" and rec(S, n)
    local t = r and (r.a or r.A)
    if t then local c = X.acount(t) vals = {n = c} setmetatable(vals, {__len = function(x) return x.n end})
    else vals = X.values(S, n) end
  elseif idx then local k = X.aindex(S, n, idx, nil, itext, lit and not itext) v = X.elem(S, n, k)
    if k == "" and (S.vars[deref(S, n)] or {}).A then say(S, n .. ": bad array subscript") end -- (an empty key: told, and empty)
  elseif refname then v = refname
  else v = scalar(S, n) end
  local function unset() if isarr then return #vals == 0 end return v == nil end
  local function null()
    if isarr then
      if #vals == 0 then return true end
      if colon then local sep = " "
        if star and q then sep = starsep(S) end
        return concat(vals, sep) == "" end
      return false
    end
    return v == nil or (colon and v == "")
  end
  local function value()
    if isarr then return listfrags(vals, q, star, S, n == "*", not op and n ~= "*") end
    return {{tag, v or ""}}
  end
  local function nounset() if S.opts.nounset and unset() and not (isarr and (n == "@" or n == "*" or idx == "@" or idx == "*")) then
    local xs = S.ixsrc local ix = idx and xs and xs[1] == idx and xs[2] or idx
    fatal(S, (indname or idx and n .. "[" .. ix .. "]" or n) .. ": unbound variable") end end
  if op == nil then nounset() return value() end
  -- a quoted ${x-word} is one field even when word expands to nothing
  local function alt() local r = w(S) if q then table.insert(r, 1, {3, ""}) end return r end
  if op == "-" then if null() then return alt() end return value() end
  -- (name[@] with no elements, quoted: no word, as "$@" with none, whatever is next to it, bash)
  -- (one with elements, all null: an empty word that stays next to a "$@" with none, bash)
  if op == "+" then if null() then if q and isarr and not star and #vals == 0 then return listfrags({}, q, false, S, false) end
    if q and isarr and #vals > 0 and n ~= "@" and n ~= "*" then return {{4, {""}}} end
    return q and {{3, ""}} or {} end return alt() end
  if op == "=" then
    if null() then
      if isarr and (n == "@" or n == "*") then badsub(S, "$" .. n .. ": cannot assign in this way") end
      -- (${!p:=x}, p naming an element: no assignment)
      if itext and indname then say(S, n .. "[" .. tostring(idx) .. "]: invalid variable name") error({k = "abort", n = 1, soft = true}, 0) end
      local s = R.str(S, w(S))
      if not isname(n) then abort(S, "$" .. n .. ": cannot assign in this way", 1) end
      local k = idx and X.aindex(S, n, idx, nil, nil, lit) or nil
      -- (an empty key of an associative array: the shell ends, 1 at the top of bash -c, else 2; set -e: 1, told once, bash)
      if k == "" and (S.vars[deref(S, n)] or {}).A then
        if S.opts.errexit then X.exitnow(S, 1, {err = true, ee = true}) end
        local src = S.ixsrc and S.ixsrc[1] == idx and S.ixsrc[2] or idx
        say(S, n .. "[" .. tostring(src) .. "]: bad array subscript")
        error({k = "exit", n = (S.cname and (S.subdepth or 0) == 0) and 1 or 2, err = true, fatal = true}, 0)
      end
      X.assign(S, n, k, false, s)
      local nv if k then nv = X.elem(S, n, k) else nv = scalar(S, n) end
      return {{tag, nv or s}}
    end
    return value()
  end
  if op == "?" then
    if null() then
      local fr = w(S) local m -- (the word split into fields, unglobbed, joined by spaces)
      local ng = S.opts.noglob S.opts.noglob = true local ok, l = pcall(R.fields, S, {}, fr) S.opts.noglob = ng
      if ok then m = concat(l, " ") else m = R.str(S, fr) end
      fatal(S, (indname or idx and n .. "[" .. idx .. "]" or n) .. ": " .. (m ~= "" and m or (colon and "parameter null or not set" or "parameter not set")))
    end
    return value()
  end
  if op == "len" then
    if isarr then
      -- set -u: ${#a[@]} of an array never assigned (or only declared) is unbound; $@ never is
      if S.opts.nounset and n ~= "@" and n ~= "*" then local r = rec(S, n)
        if not r or r.decl or not r.a and not r.A then fatal(S, n .. ": unbound variable", (r and not r.decl) and 1 or nil) end
        -- (FUNCNAME outside any function is unset, status 1 as bash)
        if n == "FUNCNAME" and #vals == 0 then fatal(S, n .. ": unbound variable", 1) end end
      return {{tag, tostring(#vals)}} end
    -- (set -u: ${#a[i]} of an array's unset element is 0, bash; of a scalar or of nothing, unbound)
    do local r = idx and rec(S, n) if not (r and (r.a or r.A) and not r.decl) then nounset() end end
    return {{tag, tostring(utf8len(S, v or ""))}}
  end
  -- (set -u: ${x@a} of a variable that exists, with no value at the index, is its attributes)
  -- (@a of a set variable: no error; of an array's missing element, as any, bash)
  -- (an array without elements is unset to it: unbound, bash)
  local function hasany(r) local t = r.a or r.A return not t or next(t) ~= nil end
  if not (op == "@" and w == "a" and rec(S, n) and not rec(S, n).decl and hasany(rec(S, n)) and not (idx and idx ~= "@" and idx ~= "*")) then nounset() end
  local function each(f)
    if isarr then local o = {} for i, x in ipairs(vals) do o[i] = f(x) end return listfrags(o, q, star, S, n == "*") end
    if v == nil then return {{tag, ""}} end
    return {{tag, f(v)}}
  end
  -- (bash expands the pattern only when there is something to apply it to: a value, not empty but for /)
  local none = isarr and #vals == 0 or not isarr and v == nil
  if (none or not isarr and v == "") and (op == "#" or op == "##" or op == "%" or op == "%%") or none and (op == "^" or op == "^^" or op == "," or op == ",," or op == "~" or op == "~~") then return each(function(x) return x end) end
  -- (a list's values are read once the pattern and the replacement are expanded: what they assign is seen; a
  -- scalar's value was read before, bash)
  local function refetch()
    if n == "@" or n == "*" then vals = table.move(S.pos, 1, #S.pos, 1, {})
    elseif isarr and not dynidx then vals = X.values(S, n) end
  end
  if op == "#" or op == "##" or op == "%" or op == "%%" then local p = w(S) refetch() return each(function(x) return trim(S, x, op, p) end) end
  if op == "/" or op == "//" or op == "/#" or op == "/%" then
    if none then return each(function(x) return x end) end
    local p, anc = w(S) local rp = w2 and w2(S) or "" refetch()
    if op == "/" and anc then op = "/" .. anc p = sub(p, 2) end
    return each(function(x) return replace(S, x, op, p, rp) end)
  end
  if op == "^" or op == "^^" or op == "," or op == ",," or op == "~" or op == "~~" then local p, hq if w then local _ p, _, hq = w(S) refetch() end
    -- (a pattern that expands to nothing, nothing of it quoted: as no pattern, every character)
    if p == "" and not hq then p = nil end
    return each(function(x) return casemod(S, x, op, p) end) end
  if op == "@" then
    -- (a reference to an element: its value transformed, the subscript evaluated once; no attributes, bash)
    do local rr0 = not idx and S.vars[n] local _, rix = nil, nil
      if rr0 and rr0.n then _, rix = deref(S, n) end
      -- (a reference with no target: nothing to show, bash)
      if rr0 and rr0.n and (rr0.v == nil or rr0.v == "") and (w == "a" or w == "A") then return {{tag, ""}} end
      if rix and rix ~= "@" and rix ~= "*" then
        if w == "a" or w == "A" then return {{tag, ""}} end
        return each(function(x) return transform(S, n, x, w, nil) end) end end
    if w == "a" then
      local rr = rec(S, n) or X.dynattrs(S, n)
      -- (an array declared and never assigned: its attributes, one word; one assigned no elements: no word)
      if isarr and #vals == 0 and rr and rr.decl and n ~= "@" and n ~= "*" then return {{tag, X.attrs(rr)}} end
      if isarr then local o = {} for i = 1, #vals do o[i] = rr and X.attrs(rr) or "" end return listfrags(o, q, star, S, n == "*") end
      return {{tag, rr and X.attrs(rr) or ""}}
    end
    if (w == "K" or w == "k") and isarr and not (n == "@" or n == "*") and (function() local rr = rec(S, n) return rr and (rr.a or rr.A) end)() then
      local vs, ks = X.values(S, n)
      local rr = rec(S, n)
      local o = {}
      for i = 1, #vs do
        if w == "k" then o[#o + 1] = ks[i] o[#o + 1] = vs[i]
        else o[#o + 1] = (rr and rr.A and X.dqkey(ks[i]) or ks[i]) .. " " .. X.dqv(vs[i]) end -- (as declare -p has them)
      end
      if w == "K" and #o == 0 and not star then return listfrags({}, q, false, S, false) end -- (no elements: no word)
      if w == "K" then return {{tag, concat(o, " ") .. (rr and rr.A and #o > 0 and " " or "")}} end -- (bash ends an associative one with a space, as declare -p does)
      return listfrags(o, q, star, S, n == "*")
    end
    if w == "A" and isarr then
      if n == "@" or n == "*" then -- (the positional parameters: the set command that gives them)
        if #vals == 0 then if star then return {{tag, ""}} end return listfrags({}, q, false, S, false) end -- (no parameters: no word for @)
        local o = {} for i, x in ipairs(vals) do o[i] = X.quote(x) end
        if star and q then return {{tag, "set -- " .. concat(o, starsep(S))}} end
        -- (else a list, $* unquoted too: set and -- words of their own when IFS is unset or has a space, or is empty
        -- for $@; else one with the first, bash)
        local ifs = scalar(S, "IFS") local sp = ifs == nil or find(ifs, " ", 1, true) or ifs == "" and not star
        if sp then table.insert(o, 1, "--") table.insert(o, 1, "set") else o[1] = "set -- " .. o[1] end
        return listfrags(o, q, star, S, true) end
      local rr = rec(S, n)
      if rr and not rr.a and not rr.A and not rr.decl then return each(function(x) return transform(S, n, x, w, rr) end) end -- (a scalar as name[@]: as $name)
      if not rr and not star then return listfrags({}, q, false, S, false) end -- (unset: no word)
      local d = rr and X.declform(S, deref(S, n), rr) or ""
      -- (name[@]: three words, declare, its options, the assignment, bash)
      local d1, d2, d3 = match(d, "^(declare) (%-%S+) (.*)$")
      local ifs = scalar(S, "IFS") -- (as for set above)
      if not star and d1 and (rr.a or rr.A) and (ifs == nil or ifs == "" or find(ifs, " ", 1, true)) then return listfrags({d1, d2, d3}, q, false, S, false) end
      return {{tag, d}} end
    if w == "A" and v == nil then local rr = rec(S, n) -- (an array's missing element, a scalar declared with attributes: those alone)
      if rr and match(n, "^[%a_][%w_]*$") and (rr.a or rr.A or X.attrs(rr) ~= "") then return {{tag, "declare -" .. X.attrs(rr) .. " " .. deref(S, n)}} end
      local fr = S.frames and S.frames[#S.frames] if rr and match(n, "^[%a_][%w_]*$") and fr and fr[n] ~= nil then return {{tag, "declare " .. n}} end end
    -- (a dynamic one, RANDOM: its attributes too, bash)
    return each(function(x) return transform(S, n, x, w, rec(S, n) or w == "A" and X.dynattrs(S, n) or nil) end)
  end
  if op == "sub" then
    if not isarr and v == nil then return {{tag, ""}} end -- (bash: an unset variable's offset is not evaluated)
    if isarr and #vals == 0 and n ~= "@" and n ~= "*" then return listfrags({}, q, star, S, false) end
    -- (errors in offset and length name the parameter)
    local ep = S.errpfx
    S.errpfx = (ep or "") .. ((isarr and n ~= "@" and n ~= "*") and n .. (star and "[*]" or "[@]")
      or idx and n .. "[" .. tostring(idx) .. "]" or n) .. ": "
    local pfx = S.errpfx
    local ok, off = pcall(function() return X.arith(S, w(S)) end)
    S.errpfx = ep
    if not ok then if type(off) == "table" and off.k == "abort" then off.soft = true end error(off, 0) end -- (posix mode too: the command fails, the shell goes on)
    -- the length: evaluated only once the offset is found in range (bash)
    -- (a length below 0 is told by its text, bash)
    local len, lentext
    local function getlen() if not w2 then return nil end S.errpfx = pfx
      local ok2, l = pcall(function() lentext = w2(S) return X.arith(S, lentext) end) S.errpfx = ep
      if not ok2 then if type(l) == "table" and l.k == "abort" then l.soft = true end error(l, 0) end return l end
    if isarr and n ~= "@" and n ~= "*" then -- (a scalar as name[@]: its value's substring)
      local rr = rec(S, n)
      if not (rr and (rr.a or rr.A)) then local vs = X.values(S, n) if #vs <= 1 then isarr = false v = vs[1] if v == nil then return {{tag, ""}} end
        -- (an offset outside the value: no word for [@], as for an array's)
        local L0 = utf8len(S, v) local o2 = off < 0 and L0 + off or off
        if not star and (o2 < 0 or o2 > L0) then return listfrags({}, q, false, S, false) end end end
    end
    if isarr then
      local list, base = vals, 0
      if n == "@" or n == "*" then list = {S.arg0, table.unpack(S.pos)}
      else
        -- by index: elements with an index at or after the offset
        local vs, ks = X.values(S, n)
        local rr = rec(S, n)
        if rr and rr.a then
          local k = akeys(rr.a)
          if off < 0 then local m = k[#k] or -1 off = m + 1 + off if off < 0 then return listfrags({}, q, star, S, n == "*") end end
          local o = {}
          for _, i in ipairs(k) do if i >= off then o[#o + 1] = rr.a[i] end end
          if #o == 0 then return listfrags({}, q, star, S, n == "*") end
          len = getlen()
          if len then if len < 0 then X.subneg(S, lentext or len) end local o2 = {} for i = 1, math.min(len, #o) do o2[i] = o[i] end o = o2 end
          return listfrags(o, q, star, S, n == "*")
        end
        list = vs
        if #vs == 0 or rr and rr.A and off > #vs then return listfrags({}, q, star, S, n == "*") end -- (nothing: no length is checked)
        if rr and rr.A and off > 0 then off = off - 1 elseif rr and rr.A and off < 0 then off = #vs + 1 + off if off < 0 then off = #vs elseif off > 0 then off = off - 1 end end -- (bash: an associative array's offset counts from 1; 0 is 1)
      end
      local cnt = #list
      if off < 0 then off = cnt + off if off < 0 then return listfrags({}, q, star, S, n == "*") end end
      if off > cnt then return listfrags({}, q, star, S, n == "*") end
      local o = {}
      local last = cnt
      len = getlen()
      if len then if len < 0 then X.subneg(S, lentext or len) end last = len >= cnt and cnt or math.min(cnt, off + len) end
      for i = off + 1, last do o[#o + 1] = list[i] end
      return listfrags(o, q, star, S, n == "*")
    end
    local s = v or ""
    local L = utf8len(S, s)
    if off < 0 then off = L + off if off < 0 then return {{tag, ""}} end end
    if off > L then return {{tag, ""}} end
    local e
    len = getlen()
    if len then
      if len < 0 then e = L + len if e < off then X.subneg(S, lentext or len) end
      else e = len >= L and L or off + len end
    else e = L end
    return {{tag, usub(S, s, off + 1, e)}}
  end
  badsub(S, "${" .. n .. "}")
end

-- [[ ]] and test ------------------------------------------------------------------------------
local function st(p, l) return vp.stat(p, l) end
function X.test1(S, op, a, textix)
  if op == "-n" then return a ~= "" elseif op == "-z" then return a == "" end
  if op == "-v" then
    local n, ix = match(a, "^([%a_][%w_]*)%[(.*)%]$")
    if n then
      -- (@ and *: any element of an indexed array; of an associative array they are keys like any other)
      if (ix == "@" or ix == "*") and not (S.vars[deref(S, n)] or {}).A then return #X.values(S, n) > 0 end
      if ix == "@" or ix == "*" then return X.elem(S, n, ix) ~= nil end
      if ix == "" and not (S.vars[deref(S, n)] or {}).A then return false end
      return X.elem(S, n, X.aindex(S, n, ix, nil, textix)) ~= nil end
    do local d = match(a, "^%s*%+?(%d+)%s*$") if d then return tonumber(d) <= #S.pos end end
    if not match(a, "^[%a_][%w_]*$") then return false end -- (a variable's name: not a special parameter, not empty)
    local _, rix = deref(S, a) if rix then return false end -- (a reference to an element: bash looks for a variable of that name)
    return scalar(S, a) ~= nil
  end
  -- (zsh: its own options, any spelling)
  if op == "-o" and S.zsh then return X.Z.optis(S, a) end
  if op == "-o" then if a == "interactive-comments" then return S.shopt.interactive_comments ~= false end return X.optset(S, a) end
  if op == "-R" then local r = S.vars[a] return r ~= nil and r.n == true and r.v ~= nil end -- (a reference with no name: not set)
  if op == "-t" then local v = match(a, "^%s*([-+]?%d+)%s*$") local n = v and tointeger(tonumber(v))
    if not n then if S.incond then say(S, "[[: " .. a .. ": integer expected") S.clast = 2 return false end error({k = "cond2", m = a .. ": integer expected", cmd = true}, 0) end
    return n >= 0 and vp.isatty(n) or false end
  if a == "" then return false end
  if op == "-e" or op == "-a" then return st(a) ~= nil end
  if op == "-f" then local s = st(a) return s ~= nil and s.type == "f" end
  if op == "-d" then local s = st(a) return s ~= nil and s.type == "d" end
  if op == "-h" or op == "-L" then local s = st(a, true) return s ~= nil and s.type == "l" end
  if op == "-p" then local s = st(a) return s ~= nil and s.type == "p" end
  if op == "-S" then local s = st(a) return s ~= nil and s.type == "s" end
  if op == "-b" then local s = st(a) return s ~= nil and s.type == "b" end
  if op == "-c" then local s = st(a) return s ~= nil and s.type == "c" end
  if op == "-s" then local s = st(a) return s ~= nil and s.size > 0 end
  if op == "-r" then return vp.access(a, "r") end
  if op == "-w" then return vp.access(a, "w") end
  if op == "-x" then return vp.access(a, "x") end
  if op == "-u" then local s = st(a) return s ~= nil and s.mode & 2048 ~= 0 end
  if op == "-g" then local s = st(a) return s ~= nil and s.mode & 1024 ~= 0 end
  if op == "-k" then local s = st(a) return s ~= nil and s.mode & 512 ~= 0 end
  if op == "-O" then local s = st(a) return s ~= nil and s.own end -- owned by the effective user
  if op == "-G" then local s = st(a) return s ~= nil and s.grp end -- and group
  if op == "-N" then local s = st(a) return s ~= nil and s.atime < s.mtime end -- modified since last read
  error({k = "cond2", m = op .. ": unary operator expected"}, 0)
end
-- an operand of [[ -eq ]]: arithmetic; an error is reported under [[ and the test is false
local function anum(S, s)
  local p = S.errpfx S.errpfx = "[[: "
  local ok, v = pcall(X.arith, S, s)
  S.errpfx = p
  if ok then return v end
  if type(v) == "table" and v.k == "abort" and v.arith and not v.top then error({k = "cond1"}, 0) end
  error(v, 0)
end
-- [[ a < b ]] collates under the script's locale (test and [ compare bytes)
local function collate(S, a, b)
  local sh = S.shopt or {}
  if sh.compat31 or sh.compat32 or sh.compat40 then return a < b and -1 or a > b and 1 or 0 end
  local function ev(n) local r = S.vars[n] return r and r.v ~= "" and r.v or nil end
  local l = ev("LC_ALL") or ev("LC_COLLATE") or ev("LANG")
  if not l or l == "C" or l == "POSIX" or #l > 60 then return a < b and -1 or a > b and 1 or 0 end
  return vp.coll(a, b, l)
end
X.collate = collate
function X.test2(S, op, a, b)
  if op == "<" then return collate(S, a, b) < 0 elseif op == ">" then return collate(S, a, b) > 0 end
  if op == "-eq" then return anum(S, a) == anum(S, b) elseif op == "-ne" then return anum(S, a) ~= anum(S, b)
  elseif op == "-lt" then return anum(S, a) < anum(S, b) elseif op == "-le" then return anum(S, a) <= anum(S, b)
  elseif op == "-gt" then return anum(S, a) > anum(S, b) elseif op == "-ge" then return anum(S, a) >= anum(S, b) end
  if op == "-nt" or op == "-ot" then
    local x, y = st(a), st(b)
    if op == "-nt" then return x ~= nil and (y == nil or x.mtime > y.mtime) end
    return y ~= nil and (x == nil or x.mtime < y.mtime)
  end
  if op == "-ef" then local x, y = st(a), st(b) return x ~= nil and y ~= nil and x.ino == y.ino and x.dev == y.dev end
  error({k = "cond2", m = op .. ": binary operator expected"}, 0)
end
function X.match(S, s, p) return patmatch(S, p, s) end
-- the right side of =~: quoted parts match themselves (] and } with no escape: alone they are themselves, bash)
-- (st: whether an unquoted [ has opened a bracket expression, across the pieces)
function X.rpat(S, fr, st)
  st = st or {}
  local o = {}
  for _, f in ipairs(fr) do
    if f[1] == 6 then o[#o + 1] = X.rpat(S, f[2], st)
    else
      local v = f[1] >= 4 and concat(f[2], f[3] and R.ifs1(S, R.get(S, "IFS")) or " ") or f[2]
      if f[1] == 3 or f[1] == 4 then
        if not st.inb and not (S.shopt and S.shopt.compat31) then v = gsub(v, "[%.%[%(%)%*%+%?{|%^%$\\]", "\\%0") end
        if v ~= "" then st.first = false end
      else
        local i, n = 1, #v
        while i <= n do
          local c = sub(v, i, i)
          if not st.inb then
            if c == "\\" then i = i + 1 elseif c == "[" then st.inb, st.first = true, true if sub(v, i + 1, i + 1) == "^" then i = i + 1 end end
          else
            local nx = sub(v, i + 1, i + 1)
            if c == "[" and (nx == ":" or nx == "." or nx == "=") then local e = find(v, nx .. "]", i + 2, true) if e then i = e + 1 end
            elseif c == "]" and not st.first then st.inb = false end
            st.first = false
          end
          i = i + 1
        end
      end
      o[#o + 1] = v
    end
  end
  return concat(o)
end
function X.regex(S, s, re)
  -- (bytes unless the script's locale is a multibyte one, as its LC_ALL / LC_CTYPE / LANG are now)
  local m, e = vp.regex(re, s, S.shopt and S.shopt.nocasematch, X.ismb(S) and "" or "c", X.ctypename(S), X.collname(S))
  if m == nil then local msg = "invalid regular expression `" .. re .. "': " .. tostring(e)
    if S.incond then say(S, "[[: " .. msg) S.clast = 2 return false end
    error({k = "cond2", m = msg, cmd = true}, 0) end
  -- (zsh: $MATCH, and $match with the groups; $MBEGIN, $MEND, $mbegin, $mend where they are, in characters)
  if S.zsh then
    if m then S.vars.MATCH = {v = m[0] or ""} local a = {} for i = 1, #m do a[i - 1] = m[i] or "" end S.vars.match = {a = a}
      local mb = X.ismb(S)
      local function ch(k) if k < 0 or not mb then return tostring(k) end local _, c = gsub(sub(s, 1, k), "[^\128-\191]", "") return tostring(c) end
      if type(e) == "table" then
        S.vars.MBEGIN = {v = ch(e[1])} S.vars.MEND = {v = ch(e[2])}
        local b, d = {}, {} for i = 1, #m do b[i - 1] = ch(e[2 * i + 1]) d[i - 1] = ch(e[2 * i + 2]) end
        S.vars.mbegin = {a = b} S.vars.mend = {a = d}
      end
    end
    return m and true or false
  end
  local nm = "BASH_REMATCH"
  do local d = deref(S, nm) if d and d ~= "\0" then nm = d end end
  local r = S.vars[nm]
  if r and r.ro then say(S, nm .. ": readonly variable") return m and true or false end
  if r and r.A then say(S, "[[: " .. nm .. ": not an indexed array") return m and true or false end
  local a = {}
  if m then for i = 0, #m do a[i] = m[i] or "" end end
  if r and not r.n then r.v = nil r.A = nil r.a = a r.decl = nil else S.vars[nm] = {a = a} end
  return m and true or false
end
-- the status of [[ ]] or (( )): its ERR trap, and an EXIT trap set -e runs, still see the PIPESTATUS of before; it
-- is the command's own after them, bash
function X.kstatus(S, n)
  S.psfresh = true local r = R.status(S, n) S.psfresh = nil
  S.pipestatus = nil
  return r
end
local kstatus = X.kstatus
function X.condcmd(S, f, sl)
  local ic = S.incond S.incond = true
  local ok, r = pcall(f, S)
  -- (its operands read at the line it ends on; what it then says, and its ERR trap, at the line it starts on)
  if sl then S.line = sl end
  -- (PIPESTATUS as the last pipeline left it while the operands are read, bash)
  if ok then X.jumpnow(S) else S.pendjump = nil end
  S.incond = ic
  if ok and not r and S.clast == 2 then S.clast = nil return kstatus(S, 2) end
  S.clast = nil
  if not ok then
    if type(r) == "table" and r.k == "cond2" then if r.m then say(S, (r.cmd and "[[: " or "") .. r.m) end return kstatus(S, 2) end
    if type(r) == "table" and r.k == "cond1" then return kstatus(S, 1) end
    S.pipestatus = nil
    error(r, 0)
  end
  return kstatus(S, r and 0 or 1)
end

-- commands ---------------------------------------------------------------------------------------
-- {name}> redirections: a free descriptor from 10, its number assigned to name
-- the value of {var} or {arr[sub]}
function X.fdvar(S, n)
  local b, sb = match(n, "^([%a_][%w_]*)%[(.*)%]$")
  if b then return X.elem(S, b, X.aindex(S, b, sb, nil, true)) end
  return scalar(S, n)
end
local function fdvars0(S, rd)
  local any
  for i = 1, #rd do local f = rd[i][1] if type(f) == "string" or rd[i][2] == ">&>" or rd[i][2] == ">&?" then any = true break end end
  if not any then return rd end
  local o, taken = {}, nil
  for i = 1, #rd do
    local r = rd[i]
    if r[2] == ">&?" then
      local t, e = r[3] if type(t) == "function" then o[#o + 1] = {1, ">&?", t, r[4]} goto nx end -- (expanded in turn, see redir1)
      if t == nil then o[#o + 1] = {1, ">", function() return nil, e end} -- refused: redir1 reports it
      elseif match(t, "^%s*%d+%s*$") or match(t, "^%d+%-$") or t == "-" or t == "" then o[#o + 1] = {1, ">&", t, r[4]} -- (a number, blanks around it allowed; none: a bad descriptor)
      else o[#o + 1] = {1, ">", t} o[#o + 1] = {2, ">&", "1"} end
    elseif r[2] == ">&>" then
      o[#o + 1] = {1, ">", r[3]} o[#o + 1] = {2, ">&", "1"}
    elseif type(r[1]) == "string" then
      local n = match(r[1], "^{(.*)}$")
      -- (its word is expanded in its turn, after the redirections before it: a {var} one of them set too, bash; an
      -- ambiguous one is told by the variable's name)
      local t = r[3] if type(t) == "function" then
        local f = t t = function(S1) local v, m = f(S1) if v == nil then m = (m and match(m, ": ambiguous redirect$")) and n .. ": ambiguous redirect" or m end return v, m end end
      -- its descriptor in its turn too (redir1 asks once the word is expanded): a close takes the one the variable holds
      -- then; else one free then, not given to an earlier {var} or named by a redirection of this command (bash)
      local alloc
      local function fdof(S1, tv, r1)
        if (r[2] == ">&" or r[2] == "<&") and tv == "-" then
          local fd = tointeger(tonumber(match(X.fdvar(S1, n) or "", "^%s*%+?(%d+)%s*$") or ""))
          if not fd then return nil, n .. ": ambiguous redirect" end
          return fd
        end
        if not taken then taken = {} for _, x in ipairs(rd) do if type(x[1]) == "number" then taken[x[1]] = true end end end
        local fd
        for k = 10, 500 do if not taken[k] and not vp.dup2(k, k) then fd = k break end end
        if not fd then abort(S1, "cannot allocate a descriptor", 1) end
        taken[fd] = true alloc = fd r1.keep = true
        return fd
      end
      do
        local function after()
          if not alloc then return end
          local fd = alloc
          local b, sb = match(n, "^([%a_][%w_]*)%[(.*)%]$")
          local l = S.fdvtmp
          if l then local c = S.vars[b or n] local cp if c then cp = X.reccopy(c) end
            l[#l + 1] = {fd = fd, n = b or n, c = c, cp = cp} end
          -- (a variable it cannot be assigned to: the descriptor is closed again and the redirection fails, bash)
          -- (an associative array's key that expands to nothing is a bad subscript, bash)
          local ok, e = pcall(function() if b then local ix = X.aindex(S, b, sb, nil, true)
            if ix == "" and sb ~= "" and S.vars[deref(S, b)] and S.vars[deref(S, b)].A then say(S, n .. ": bad array subscript") error({k = "abort", n = 1}, 0) end
            X.assign(S, b, ix, false, tostring(fd)) else X.assign(S, n, nil, false, tostring(fd)) end end)
          if not ok then
            if type(e) == "table" and e.k == "abort" then vp.close(fd) if l then l[#l] = nil end return false, n .. ": cannot assign fd to variable" end
            error(e, 0)
          end
          S.keepfd = S.keepfd or {} S.keepfd[fd] = true
        end
        o[#o + 1] = {fdof, r[2], t, r[4], after = after, vn = n}
      end
    else o[#o + 1] = r end
    ::nx::
  end
  return o
end
local function fdvars(S, rd)
  local ok, r = pcall(fdvars0, S, rd)
  if not ok then if type(r) == "table" then r.inrd = true end error(r, 0) end -- (expanding a redirection's word: see R.redirs)
  return r
end
X.fdvars = fdvars
-- a command's {var} descriptors that are its own alone: closed once it is done; unless keepvar their variables are as
-- before too. (bash makes them in the child it forks for the command: a subshell, an external command, none at all;
-- varredir_close closes any but exec's)
function X.fdvtemp(S, keepvar, f, ...)
  local o, l = S.fdvtmp, {} S.fdvtmp = l
  local r = table.pack(pcall(f, ...))
  S.fdvtmp = o
  for i = #l, 1, -1 do local x = l[i] vp.close(x.fd)
    if not keepvar then local c = x.c if c then for k in pairs(VB.flat(c)) do c[k] = nil end for k, v in pairs(x.cp) do c[k] = v end end S.vars[x.n] = c end end
  if not r[1] then error(r[2], 0) end
  return table.unpack(r, 2, r.n)
end
local function hasfv(rd) for i = 1, #rd do if type(rd[i][1]) == "string" then return true end end return false end
X.hasfv = hasfv
-- (child: "sub" a subshell, "asg" a command of assignments only: an error made expanding a redirection is theirs)
function X.with(S, rd, f, child)
  local L = S.clev or 0
  -- (a ( )'s redirection that fails: its status is a child's, PIPESTATUS too, bash)
  local ran = false
  if child == "asg" then S.wordless = true end
  -- (a ( )'s status, its ERR trap and set -e with it, is given once its redirections are undone: subhold, bash)
  local g = child == "sub" and function(S1) ran = true S1.subhold = true S1.fdvtmp = nil return f(S1) end or f
  -- (bash makes the redirections of these in the child: a process substitution there is no $! of the shell's)
  local bang0 = S.bang
  local ok, e
  if hasfv(rd) and (child or S.shopt.varredir_close) then ok, e = pcall(X.fdvtemp, S, not child, X.with1, S, rd, g)
  else ok, e = pcall(X.with1, S, rd, g) end
  S.wordless = nil
  if child then S.bang = bang0 end
  local hs = S.heldst S.heldst = nil S.subhold = nil
  if S.psubs then X.psubclose(S, L) end
  if ok and child == "sub" and not ran then S.pipestatus = nil end
  -- (one of no words: _ is empty before an ERR trap runs, bash)
  if not ok and child and rdcontained(e) then if child == "sub" then S.pipestatus = nil else S.lastarg = nil S.pendlast = nil end return R.status(S, child == "sub" and e.fatal and e.n or 1) end
  if not ok then error(e, 0) end
  if hs then return R.status(S, hs) end
  return e
end
function X.with1(S, rd, f)
  rd = fdvars(S, rd)
  -- (descriptors named by {var} are made in their turn and stay open after the command: redir1 keeps no undo for them)
  local z = 0 for i = 1, #rd do if rd[i][1] == 0 then z = 1 end end
  -- (S.bgtop: the compound command is a job, whose own input this is: a job started in it takes /dev/null, as bash's does)
  local top = S.bgtop S.bgtop = nil
  -- A standalone background group owns its redirections through the job's EXIT trap.
  if top == "group" or top == "subshell" then
    if not R.redirs(S, rd) then return R.status(S, R.rdfail(S)) end
    if top == "subshell" and z == 1 then S.rd0 = (S.rd0 or 0) + 1 end
    return f(S)
  end
  if z == 0 or top then return R.with(S, rd, f) end
  S.rd0 = (S.rd0 or 0) + 1
  local ok, e = pcall(R.with, S, rd, f)
  S.rd0 = S.rd0 - 1
  if not ok then error(e, 0) end
  return e
end

-- process substitutions live until the command that expanded them is done
local function psubclose(S, L)
  local ps = S.psubs
  if not ps then return end
  local i = 1
  while ps[i] do if ps[i].lev >= L then vp.close(ps[i].fd) table.remove(ps, i) else i = i + 1 end end
end
X.psubclose = psubclose
function X.simple(S, argv, assigns, rd, line, neg)
  local L = S.clev or 0
  S.clev = L + 1
  local bang0 = S.bang
  local ok, e = pcall(X.simple1, S, argv, assigns, rd, line, neg)
  S.clev = L
  -- (a command bash forks for makes its redirections in that child: a process substitution there is no $!)
  if rd and S.bang ~= bang0 and (#argv == 0 or forks(S, argv, true)) then S.bang = bang0 end
  if S.psubs then psubclose(S, L) end
  if not ok and rdcontained(e) and (#argv == 0 or forks(S, argv, true)) then S.xtdone = nil return R.status(S, #argv > 0 and e.fatal and e.n or 1) end
  if not ok then error(e, 0) end
  return e
end
function X.simple1(S, argv, assigns, rd, line, neg)
  local one = S.oneshot S.oneshot = nil -- for R.exec only: not for what expanding this command runs
  S.darr = S.darr
  local fvtemp
  if rd then
    -- (with no words, a {var} redirection leaves status 0, not a substitution's: fdv, bash)
    local fv if #argv == 0 then for i = 1, #rd do if type(rd[i][1]) == "string" then fv = true end end end
    if hasfv(rd) then
      if #argv == 0 or forks(S, argv, true) then fvtemp = 1 elseif S.shopt.varredir_close and argv[1] ~= "exec" then fvtemp = 2 end end
    rd = fdvars(S, rd) -- ({var} descriptors in their turn: see X.with1)
    if fv then rd = table.move(rd, 1, #rd, 1, {}) rd.fdv = true end
  end
  local last = argv[#argv]
  -- (a declaration's array value: its name, bash)
  if last and find(last, "\0", 1, true) then last = match(last, "^([%a_][%w_]*)%+?=%zarr%d+$") or last end
  if X.tracef then X.tracef:write(format("%s %d %d %s %s\n", tostring(S.pid), S.line or 0, S.depth, (S.srcfile or S.mainsrc or "?"):match("[^/]*$"), concat(argv, " "):sub(1, 200))) X.tracef:flush() end
  -- _ takes the last argument once the command has completed: R.status sets it before an ERR trap runs (whose
  -- commands then leave theirs), a function's at its return; else here after the command
  S.cmdn = (S.cmdn or 0) + 1 local my = S.cmdn
  if S.funcs[argv[1]] then S.callid = my else S.pendlast = {my, last} end
  if assigns then
    local bad for i = 1, #assigns do if assigns[i][3] then bad = true break end end
    if bad then local o = {} for i = 1, #assigns do local a = assigns[i] if a[3] then say(S, "`" .. a[3] .. "': not a valid identifier") else o[#o + 1] = a end end assigns = #o > 0 and o or nil end
  end
  S.oneshot = one
  if S.darr and S.funcs[argv[1]] then -- (a function of a declaration builtin's name: an array value's operand is its name)
    argv = table.move(argv, 1, #argv, 1, {}) for i = 2, #argv do argv[i] = match(argv[i], "^([%a_][%w_]*)%+?=%zarr%d+$") or argv[i] end end
  local ok, e
  if fvtemp then ok, e = pcall(X.fdvtemp, S, fvtemp == 2, R.simple, S, argv, assigns, rd, line, neg) else ok, e = pcall(R.simple, S, argv, assigns, rd, line, neg) end
  -- (a substitution's status is the command's only when nothing ran: not the next empty command's)
  S.oneshot = nil S.csubst = nil
  S.darr = nil
  if ok then X.jumpnow(S) else S.pendjump = nil end
  -- (its status, even when it ran pipelines of its own: eval, a function; set -e ending the shell on it too)
  if ok or not (type(e) == "table" and e.k == "exit") or e.ee and S.st == e.n then S.pipestatus = nil end
  -- (break and continue have completed too: their last word is _, bash)
  if not ok and type(e) == "table" and (e.k == "break" or e.k == "cont") and S.errfor ~= my then S.lastarg = last S.pendlast = nil end
  if not ok then error(e, 0) end
  if S.errfor ~= my then S.lastarg = last end S.pendlast = nil S.inhunder = nil S.vars._ = nil -- (_ given attributes or made local: the next command's last word replaces it, as $_) -- (a command has completed: exec passes no inherited _ from now on)
  return e
end
function X.pipeline(S, stages, neg, ctext, texts, simple, lastsub, lines)
  if ctext and not S.trapping then S.bashcmd = ctext end
  -- (a pipeline that is a job itself: its stages are the job's children, one level down as the job is, bash)
  local lvl = 1 if S.bgpipe then S.bgpipe = nil lvl = 0 end
  S.subdepth = (S.subdepth or 0) + lvl
  local osc = S.sctx S.sctx = nil -- a stage is no string context (exit keeps its redirections for the EXIT trap)
  local ip0 = S.inparen
  -- lastpipe without job control: the last stage runs in this shell (its string context too)
  local inlast = S.shopt.lastpipe and not S.opts.monitor and #stages > 1 and function(f)
    -- the stage was compiled as a strand's end: here it must neither end the shell's descriptors nor keep its ERR rule
    local c, il, nt, ip = S.sctx, S.inlast, S.noerrt, S.inparen S.sctx = osc S.subdepth = S.subdepth - lvl S.inlast = true S.inparen = ip0
    local ok, e = pcall(f, S)
    S.sctx = c S.subdepth = S.subdepth + lvl S.inlast = il S.noerrt = nt S.inparen = ip
    if not ok then error(e, 0) end
  end or nil
  -- the DEBUG trap: in this shell, before each simple command among the stages (one run here: by itself)
  if S.dbg and simple and texts then
    for _, i in ipairs(simple) do if not (inlast and i == #stages) then
      if lines and lines[i] ~= 0 then S.line = lines[i] end
      -- (as the stage sees it: a simple command's is not a subshell deeper)
      S.subdepth = S.subdepth - lvl local ok, e = pcall(X.debug, S, texts[i]) S.subdepth = S.subdepth + lvl
      if not ok then S.sctx = osc S.subdepth = S.subdepth - lvl error(e, 0) end end end
    if ctext and not S.trapping then S.bashcmd = ctext end
  end
  S.pipekill = nil
  local ss, bs = S.simplest, S.bgstage S.simplest = nil S.bgstage = lvl == 0 or nil
  if simple then S.simplest = {} for _, i in ipairs(simple) do S.simplest[i] = true end end
  local ip = S.inparen S.inparen = nil
  -- A compound final stage can install traps for signals addressed to the job pid.
  if lvl == 0 and not (S.simplest and S.simplest[#stages]) then
    inlast = function(f)
      S.bgstage = nil
      local pin = S.pipein S.pipein = true
      -- Keep the job process available to combine statuses even if this stage calls exec.
      S.jobpipefail = S.opts.pipefail
      local ok, e = pcall(f, S)
      S.pipein = pin
      -- An explicit exit supplies this stage's status before pipefail is applied.
      if not ok then
        if type(e) ~= "table" or e.k ~= "exit" then error(e, 0) end
        S.st = e.n
      end
      -- (a group's EXIT trap does not run when a background pipeline's last stage ends, bash; a ( )'s does)
      if S.traps[0] then if lastsub then S.st = R.runexit(S) else S.traps[0] = nil end end
    end
  end
  local ok, e = pcall(R.pipeline, S, stages, neg, inlast, true)
  if lvl == 0 then S.jobpipefail = nil end
  S.simplest = ss S.bgstage = bs S.inparen = ip
  S.sctx = osc
  S.subdepth = S.subdepth - lvl
  if not ok then error(e, 0) end
  if lines and (lines[#lines] or 0) ~= 0 then S.line = lines[#lines] end
  -- a ( ) ending it failed: bash sets off the ERR trap once in this shell for it, then once for the pipeline
  -- (a pipeline that is a job itself: its status takes no ERR trap there, as a simple command's does not, bash)
  local nt = S.noerrt if lvl == 0 then S.noerrt = S.depth end
  if lastsub and not inlast and not neg and e ~= 0 then S.psfresh = true R.status(S, e) S.psfresh = nil end
  if not neg then S.psfresh = true e = R.status(S, e) S.psfresh = nil end
  S.noerrt = nt
  local k = S.pipekill S.pipekill = nil
  if k and texts then
    local n = #texts local sg = k.sgs[n][1]
    if sg == 15 then X.sigreport(S, k.ids[n], sg, false, concat(texts, " | "))
    elseif not (sg == 2 or sg == 13 or S.inter or S.incsub) then -- every process, with how each ended
      for i = 1, n do
        local g = k.sgs[i] local d = g and R.sigdesc(g[1]) or k.ps[i] == 0 and "Done" or "Exit " .. k.ps[i]
        local l = string.format("%5s %-27s", k.ids[i] or "", d) .. (g and g[2] and "(core dumped) " or "") .. (i > 1 and "| " or "") .. texts[i]
        if i == 1 then local ln = S.line S.line = S.frameline or ln X.say(S, l) S.line = ln else vp.write(2, "     " .. l .. "\n") end
      end
    end
  end
  return e
end
-- ! cmd: PIPESTATUS keeps the command's own status
-- a ( ) ending a pipeline: its failure sets off the ERR trap in the shell (lastpipe: where it ran), then once more
function X.lastsub(S, f)
  local ok, e = pcall(f, S)
  local st = ok and S.st or type(e) == "table" and e.k == "exit" and (e.n or S.st)
  local t = S.traps.ERR or S.ptraps and S.ptraps.ERR
  if st and st ~= 0 and t and S.noerr == 0 and not S.inerr then
    S.st = st S.inerr = true S.xlev = (S.xlev or 0) + 1
    local tok, te = pcall(R.eval, S, t, nil, "trap", S.line)
    S.xlev = S.xlev - 1 S.inerr = nil S.st = st
    if not tok then error(te, 0) end
  end
  if not ok then error(e, 0) end
  -- (set -e: the shell ends there, the pipeline's own status not taken again, bash)
  if st and st ~= 0 and S.opts.errexit and S.noerr == 0 then
    if S.bash and S.depth > 0 then st = X.errexittrap(S, st) end
    error({k = "exit", n = st, ee = true}, 0)
  end
end
-- (PIPESTATUS: a pipeline's inside the negated command stays, else the command's status)
function X.negstatus(S) S.pipestatus = S.pipestatus or {S.st} S.st = S.st == 0 and 1 or 0 return S.st end
-- a foreground command killed by a signal: bash (non-interactive, outside $( )) says so on stderr. SIGTERM as
-- "Terminated" and the text; others with where and the pid. SIGINT and SIGPIPE are not reported (SIGQUIT is).
-- The line is the frame's: where the running top-level command starts, or in a function where the function is defined
function X.bgnote(S)
  for _, j in ipairs(S.jobs or {}) do
    if j.untold then j.untold = nil
      if j.sig and j.sig > 0 and j.st == 128 + j.sig and j.sig ~= 15 then X.sigreport(S, j.id, j.sig, nil, (gsub(j.text or "", "%s*&$", ""))) end
    end
  end
end
function X.sigreport(S, pid, sg, core, text)
  -- (a command xargs of ours runs (S.quietsig): its child, not the shell's, so bash tells nothing)
  if not sg or sg == 2 or sg == 13 or S.inter or S.incsub or S.quietsig then return end
  local d = string.format("%-27s", R.sigdesc(sg))
  if sg == 15 then vp.write(2, d .. text .. "\n") else local l = S.line S.line = S.frameline or l X.say(S, string.format("%5d ", pid) .. d .. (core and "(core dumped) " or "") .. text) S.line = l end
end
-- el: the line it ends on, where the parent then is (its ERR trap: bash)
function X.subshell(S, f, k, el)
  k = k or 1
  local hold = S.subhold S.subhold = nil
  S.subdepth = (S.subdepth or 0) + k
  local osc = S.sctx S.sctx = nil -- no string context: exit keeps its redirections for the EXIT trap
  S.nojobs = true -- a ( ) subshell has no jobs, not even for `jobs`
  local ln, on = S.lastnoerr, S.noerr S.lastnoerr = nil if ln then S.noerr = ln end
  -- (exit in it takes $?, not the status before a trap it is in: bash; $( ) and a pipeline's stages keep that)
  S.droptrapst = true
  -- (S.inparen: in one, $( ) in it too, not a pipeline's stage or a job: exec there leaves SHLVL as it is, bash)
  local ip = S.inparen S.inparen = true
  local ok, e = pcall(R.strand, S, f) -- the strand copies the state: the parent's depth comes back at once
  S.droptrapst = nil S.noerr = on S.inparen = ip
  S.sctx = osc
  S.subdepth = S.subdepth - k
  if not ok then error(e, 0) end
  local st = R.waitfor(S, e)
  if S.wsig then X.sigreport(S, e, S.wsig, S.wcore, S.bashcmd or "( )") end
  S.pipestatus = nil
  if el then S.line = el end
  if hold then S.st = st S.heldst = st return st end
  return R.status(S, st)
end
-- own0: the job redirects standard input itself; else what a compound command (or a function's definition) around
-- it redirected counts (not a call's redirections; a subshell starts over)
-- (simple: one simple command, which bash runs in a child of its own: see S.simpledepth)
function X.bg(S, f, text, ew, own0, simple)
  local ps0 = DYNA.PIPESTATUS(S) -- (PIPESTATUS after it as before, bash)
  S.subdepth = (S.subdepth or 0) + 1
  -- without job control an asynchronous list ignores SIGINT and SIGQUIT (POSIX 2.11)
  -- (a launch inherits what is ignored: set it around the launch)
  local undo = R.bgignore(S)
  S.bgsimple = simple or nil
  local ip = S.inparen S.inparen = nil
  local ok, e = pcall(R.bg, S, f, text, ew, own0 or (S.rd0 or 0) > 0, simple and not ew)
  S.bgsimple = nil S.inparen = ip
  undo()
  S.subdepth = S.subdepth - 1
  if not ok then error(e, 0) end
  X.keepps(S, ps0)
  return e
end
-- a colon-separated pattern list; a colon inside a bracket expression ([[:alpha:]]) does not separate
function X.colonsplit(s)
  local o, cur, i, n = {}, {}, 1, #s
  while i <= n do
    local c = sub(s, i, i)
    if c == "\\" then cur[#cur + 1] = sub(s, i, i + 1) i = i + 2
    elseif c == "[" then
      -- the bracket expression up to its closing ], with [: :] [= =] [. .] inside
      local j = i + 1
      if sub(s, j, j) == "!" or sub(s, j, j) == "^" then j = j + 1 end
      if sub(s, j, j) == "]" then j = j + 1 end
      local close
      while j <= n do
        local d = sub(s, j, j)
        if d == "[" and match(sub(s, j + 1, j + 1), "[:=.]") then
          local k = find(s, sub(s, j + 1, j + 1) .. "]", j + 2, true) j = k and k + 2 or n + 1
        elseif d == "]" then close = j break
        else j = j + 1 end
      end
      if close then cur[#cur + 1] = sub(s, i, close) i = close + 1 else cur[#cur + 1] = c i = i + 1 end
    elseif c == ":" then o[#o + 1] = concat(cur) cur = {} i = i + 1
    else cur[#cur + 1] = c i = i + 1 end
  end
  o[#o + 1] = concat(cur)
  return o
end
-- pathname expansion that glibc's glob cannot do: extglob operators, ** under globstar, nocaseglob.
-- pat: the pattern with quoted characters escaped; dot: leading dots match wildcards (dotglob)
local function hasglob(c, ext)
  local i, n = 1, #c
  while i <= n do
    local ch = sub(c, i, i)
    if ch == "\\" then i = i + 2
    else
      if ch == "*" or ch == "?" or ch == "[" then return true end
      if ext and (ch == "+" or ch == "@" or ch == "!") and sub(c, i + 1, i + 1) == "(" then return true end
      i = i + 1
    end
  end
  return false
end
function X.needwalk(S, pat)
  local sh = S.shopt
  if sh.nocaseglob then return true end
  if sh.extglob and find(pat, "[%?%*%+@!]%(") then return true end
  if sh.globstar and find(pat, "**", 1, true) then return true end
  -- (glob(3) with leading dots matching finds nothing for a pattern with a slash: */ under dotglob; Bionic's glob
  -- cannot match leading dots at all: vp.GLOBDOT)
  if sh.dotglob and (find(pat, "/", 1, true) or not vp.GLOBDOT) then return true end
  if find(pat, "[%?%[]") and X.ismb(S) then return true end -- (? and [...] take characters: glob(3) is not to be trusted with them)
  -- (bash's own classes, and a quoted dot (dir/"."), glob(3) does not take as bash does)
  if find(pat, "[:word:]", 1, true) or find(pat, "[:ascii:]", 1, true) or find(pat, "\\.") then return true end
  return false
end
-- an extglob group's pattern with only its alternatives that start with a dot (nil: none), the rest after it kept
local function dotalts(c)
  local op, d, i, n, st, alts = sub(c, 1, 1), 0, 3, #c, 3, {}
  while i <= n do
    local ch = sub(c, i, i)
    if ch == "\\" then i = i + 1
    elseif ch == "(" then d = d + 1
    elseif ch == ")" then
      if d == 0 then
        alts[#alts + 1] = sub(c, st, i - 1)
        local keep = {} for _, a in ipairs(alts) do if sub(a, 1, 1) == "." or sub(a, 1, 2) == "\\." then keep[#keep + 1] = a end end
        if #keep == 0 then return nil end
        return op .. "(" .. concat(keep, "|") .. ")" .. sub(c, i + 1)
      end
      d = d - 1
    elseif ch == "|" and d == 0 then alts[#alts + 1] = sub(c, st, i - 1) st = i + 1 end
    i = i + 1
  end
end
function X.walkglob(S, pat, dot)
  local mbon = X.ismb(S)
  local sh = S.shopt
  local fl = (sh.extglob and "e" or "") .. (sh.nocaseglob and "i" or "")
  -- components, split at slashes outside ( )
  local comps, cur, depth, i, n = {}, {}, 0, 1, #pat
  while i <= n do
    local ch = sub(pat, i, i)
    if ch == "\\" then cur[#cur + 1] = sub(pat, i, i + 1) i = i + 2
    else
      if ch == "(" then depth = depth + 1 elseif ch == ")" and depth > 0 then depth = depth - 1 end
      if ch == "/" and depth == 0 then comps[#comps + 1] = concat(cur) cur = {} else cur[#cur + 1] = ch end
      i = i + 1
    end
  end
  comps[#comps + 1] = concat(cur)
  local out = {}
  -- (zsh, S.shopt.zglob: **/ never goes through a symbolic link, ***/ does; ** or *** not before a slash is *)
  local zs = sh.zglob
  local function isstar(k) local c = comps[k] if zs then return k < #comps and (c == "**" or c == "***") end return c == "**" and sh.globstar end
  -- (a ** at the end lists the directory before it as dir/ when all before it is plain text, src/**, else bare, bash)
  local globbed, any = {}, false
  for k = 1, #comps do globbed[k] = any if isstar(k) or hasglob(comps[k], sh.extglob) then any = true end end
  -- (a directory before a ** that another ** found does not count: **/**/x does not go through links, bash)
  local starb, sb = {}, false for k = 1, #comps do starb[k] = sb if isstar(k) then sb = true end end
  -- (a doubled slash in the pattern stays in the result: src//**, bash)
  local function join(p, name) if p == "" then return name elseif p == "/" then return p .. name end return p .. "/" .. name end
  -- (withdots: . and .. too, for a component with a leading dot when globskipdots is off)
  local function entries(p, withdots)
    local l = vp.readdir(p == "" and "." or p) or {}
    local o = {}
    for _, e in ipairs(l) do if withdots or e ~= "." and e ~= ".." then o[#o + 1] = e end end
    table.sort(o)
    return o
  end
  local function isdir(p, nolink)
    local st = vp.stat(p, nolink) return st and st.type == "d"
  end
  local function unesc(c) return (gsub(c, "\\(.)", "%1")) end
  local walk
  -- ** : zero or more directories. A symbolic link to a directory is not walked through; what follows the ** is
  -- matched in it when a directory came before the ** (src/**/*.txt, not **/*.txt), and **/ lists it (bash)
  -- (zsh's ***: through links too, never into a directory the walk is already in)
  local follow = zs and {}
  local function descend(p, i, last, based)
    local thru = zs and comps[i] == "***"
    for _, e in ipairs(entries(p)) do
      if dot or sub(e, 1, 1) ~= "." then
        local q = join(p, e)
        local real = isdir(q, true)
        local key
        if thru and not real then local st = vp.stat(q) if st and st.type == "d" then key = st.dev .. ":" .. st.ino real = not follow[key] end end
        if last then out[#out + 1] = q elseif real then walk(q, i + 1, true)
        elseif not zs and (based or i + 1 == #comps and comps[i + 1] == "") and isdir(q) then walk(q, i + 1, true, true) end
        if real then
          if key then follow[key] = true end
          descend(q, i, last, based)
          if key then follow[key] = nil end
        end
      end
    end
  end
  -- (linked: p is a symbolic link the walk went into; a ** there matches no directory below it, bash)
  function walk(p, i, gl, linked)
    if i > #comps then out[#out + 1] = p return end
    local c, last = comps[i], i == #comps
    if isstar(i) then
      -- (the directory itself only when it can be read, bash)
      if last then if p ~= "" and vp.readdir(p) then out[#out + 1] = (globbed[i] or sub(p, -1) == "/") and p or p .. "/" end if not linked then descend(p, i, true, p ~= "" and not starb[i]) end
      else if p == "" or vp.readdir(p) then walk(p, i + 1, gl, linked) end if not linked then descend(p, i, false, p ~= "" and not starb[i]) end end
    elseif not hasglob(c, sh.extglob) then
      local q = c == "" and (p == "" and "" or p .. "/") or join(p, unesc(c))
      if c == "" and p == "" and i == 1 then walk("/", i + 1) return end
      if c == "" and p == "" then return end
      if last then if vp.stat(q, true) then out[#out + 1] = q end
      elseif isdir(q) then walk(q, i + 1) end
    else
      local explicitdot = sub(unesc(c), 1, 1) == "."
      -- (a group first: a name with a leading dot matches only by the alternatives that start with one, bash)
      local grp = not explicitdot and sh.extglob and match(c, "^[@?*+!]%(")
      local dotc = grp and sub(c, 1, 1) ~= "!" and dotalts(c)
      local cc = bashclass(c) if sh.extglob then cc = egesc(cc) end
      local dc = dotc and (sh.extglob and egesc(bashclass(dotc)) or bashclass(dotc))
      for _, e in ipairs(entries(p, explicitdot and sh.globskipdots == false)) do
        local isdot = sub(e, 1, 1) == "."
        local pc = cc
        -- (a group's leading-dot names: by its dot alternatives only, none for !( ); none at all: no match)
        if isdot and not dot and not explicitdot and grp then pc = dc or nil end
        -- (any other pattern: a leading dot only when the component starts with one itself, bash)
        if isdot and not dot and not explicitdot and not grp then pc = nil end
        local mc, me = pc, e if mbon and pc then mc, me = mbmap(pc, e) end
        if pc and vp.fnmatch(mc, me, mbon and fl or fl .. "c") then
          local q = join(p, e)
          if last then out[#out + 1] = q elseif isdir(q) then walk(q, i + 1, true) end
        end
      end
    end
  end
  walk("", 1)
  table.sort(out)
  local u = {} for _, x in ipairs(out) do if x ~= u[#u] then u[#u + 1] = x end end
  return u
end
-- pathname expansion results, bash rules: . and .. skipped (globskipdots, dotglob), GLOBIGNORE, locale order
-- pat: what was expanded; a last component that is . or .. itself is no match to skip (/et[c]/.)
function X.globpost(S, g, pat)
  local sh = S.shopt
  local lit = pat and match(pat, "([^/]*)/*$") lit = lit and gsub(lit, "\\(.)", "%1") local pdot = lit and sub(lit, 1, 1) == "." lit = lit == "." or lit == ".."
  -- (glob(3) lets ? and [...] match a leading dot: a name starting with one is kept only where the pattern's
  -- component starts with one too, as bash matches; ** and extglob groups are walked, right already)
  local pcs
  if pat and not sh.dotglob and not find(pat, "**", 1, true) then
    pcs = {} for c in (pat .. "/"):gmatch("([^/]*)/") do pcs[#pcs + 1] = c end
  end
  -- (. or .. that a pattern matched before the last component: skipped as at the end, .*/x, bash)
  local mid
  -- (not past a **, which can stand for no directory: a/**/../x)
  if pat and sh.globskipdots ~= false and not (sh.globstar and find(pat, "**", 1, true)) then
    mid = {} for c in (pat .. "/"):gmatch("([^/]*)/") do mid[#mid + 1] = c end
  end
  local function middots(p)
    if not mid then return false end
    local i = 0
    for c in string.gmatch(p, "([^/]*)/") do i = i + 1
      local pc = mid[i] if not pc then return false end
      if (c == "." or c == "..") and find(pc, "[%*%?%[]") then return true end
    end
    return false
  end
  local function dotbad(p)
    if middots(p) then return true end
    if not pcs then return false end
    local i = 0
    for c in (p .. "/"):gmatch("([^/]*)/") do i = i + 1
      local pc = pcs[i] if not pc then return false end
      if sub(c, 1, 1) == "." and c ~= "." and c ~= ".." and sub(pc, 1, 1) ~= "." and sub(pc, 1, 2) ~= "\\." and not match(pc, "^[@?*+!]%(") and find(pc, "[%*%?%[]") then return true end
    end
    return false
  end
  local gi = S.vars.GLOBIGNORE and S.vars.GLOBIGNORE.v
  if gi == "" then gi = nil end
  -- A globstar walks through directories without selecting each as a result.
  local recursive = gi and sh.globstar and pat and find("/" .. pat .. "/", "/**/", 1, true)
  local gcs
  if gi and pat and not recursive then gcs = {} for c in (pat .. "/"):gmatch("([^/]*)/") do gcs[#gcs + 1] = c end end
  local o = {}
  for i = 1, #g do
    local p = g[i]
    local b = match(p, "([^/]*)/*$")
    local keep = not dotbad(p)
    -- (globskipdots off: . and .. stay when the pattern's own component starts with a dot; dotglob's * never gives them, bash)
    if (b == "." or b == "..") and (gi or not lit and (sh.globskipdots ~= false or sh.dotglob and not pdot)) then keep = false end
    -- (GLOBIGNORE: a pattern that matches the result or a directory leading to it that a glob found, build/* for
    -- build/a/b; not a directory named as it is, d for d/x, bash)
    if keep and gi then for _, gp in ipairs(X.colonsplit(gi)) do if gp ~= "" then
      local hit, at, k = false, 0, 0
      repeat local q = find(p, "/", at + 1, true) local part = q and sub(p, 1, q - 1) or p k = k + 1
        -- An ignore pattern ending in * can also exclude a whole subtree.
        local globbed = not q or recursive and sub(gp, -1) == "*" or
          gcs and gcs[k] and find(gcs[k], "[%*%?%[]")
        if part ~= "" and globbed and patmatch(S, gp, part, nil, true, "/" .. (sh.nocaseglob and "i" or "")) then hit = true end at = q
      until hit or not q
      if hit then keep = false break end end end end
    if keep then o[#o + 1] = p end
  end
  local l = S.vars.LC_ALL and S.vars.LC_ALL.v ~= "" and S.vars.LC_ALL.v or S.vars.LC_COLLATE and S.vars.LC_COLLATE.v ~= "" and S.vars.LC_COLLATE.v or S.vars.LANG and S.vars.LANG.v
  if l and l ~= "" and l ~= "C" and l ~= "POSIX" and #l <= 60 then
    table.sort(o, function(a, b) local c = vp.coll(a, b, l) if c == 0 then return a < b end return c < 0 end)
  end
  local gs = S.vars.GLOBSORT and S.vars.GLOBSORT.v
  if gs and gs ~= "" and #o > 1 then o = X.globsort(o, gs) end
  return o
end
-- GLOBSORT (bash 5.3): the order of pathname expansion's results by a key, name order among equals; a leading -
-- reverses the whole order, + is the default; blanks before it are skipped. Any other key is name order.
-- numeric: the names that are all digits first, by value, the others after them by name.
-- (nosort, the directory's own order, is not done: name order)
local GSTAT = {size = true, mtime = true, atime = true, ctime = true, blocks = true}
function X.globsort(o, gs)
  local sign, key = match(gs, "^%s*([-+]?)(.*)$")
  if key ~= "name" and key ~= "numeric" and not GSTAT[key] then return o end
  local rank = {} for i, p in ipairs(o) do rank[p] = i end
  local kv = {}
  for _, p in ipairs(o) do
    if key == "numeric" then kv[p] = match(p, "^%d+$") and tonumber(p) or false
    elseif key ~= "name" then local st = vp.stat(p) or vp.stat(p, true) kv[p] = st and st[key] or 0 end
  end
  local function less(a, b)
    local x, y = kv[a], kv[b]
    if key == "numeric" then if x and y then if x ~= y then return x < y end elseif x or y then return x and true or false end
    elseif key ~= "name" and x ~= y then return x < y end
    return rank[a] < rank[b]
  end
  local r = table.move(o, 1, #o, 1, {})
  table.sort(r, sign == "-" and function(a, b) return less(b, a) end or less)
  return r
end
-- $(...): errexit is not inherited unless inherit_errexit (or posix) is set
-- string contexts (-c, eval, source, $( ), subshells): an exit there undoes the redirections of the commands it is
-- in before the EXIT trap runs; at a script's top level or in a function body they stay (S.sctx: function depth)
local function insctx(S, fn, ...)
  local o = S.sctx S.sctx = #S.frames
  local r = table.pack(pcall(fn, ...))
  S.sctx = o
  if not r[1] then error(r[2], 0) end
  return table.unpack(r, 2, r.n)
end
X.insctx = insctx
-- (the commands of $( ) or ${ } in a here-document are no part of its text: "$*" there is as anywhere)
-- (nor is the trace of the command it is a word of, already made, its commands')
function X.csub(S, f) local h, xd, ic = S.inhd, S.xtdone, S.incond S.inhd = nil S.xtdone = nil S.incond = nil S.evalee = nil local ok, r = pcall(insctx, S, X.csub1, S, f) S.inhd = h S.xtdone = xd S.incond = ic if not ok then error(r, 0) end return r end
function X.csub1(S, f)
  local e = S.opts.errexit
  if e and not S.shopt.inherit_errexit then S.opts.errexit = false end
  -- (in a word expanded strictly, a case word, a for list, (( )): not tested, a set -e it runs later too, bash)
  local on, ox = S.noerr, S.xstrict if ox then S.noerr = 0 end S.xstrict = nil
  -- (a pipeline stage's or & command's own ERR trap is off; one inside a $( ) of its words is not, set -E, bash)
  local ont = S.noerrt S.noerrt = nil
  S.xlev = (S.xlev or 0) + 1 -- xtrace: one level deeper
  local oc = S.incsub S.incsub = true S.subdepth = (S.subdepth or 0) + 1 -- a subshell: BASH_SUBSHELL one deeper
  -- (PIPESTATUS after it as before: the command it is in sets it, bash)
  local ps0 = DYNA.PIPESTATUS(S)
  -- (-v is off in it: its text was read already, bash)
  -- (nor is it the stage's command a word of which it is: X.stagebump)
  local vb, sf = S.opts.verbose, S.stagefn S.opts.verbose = nil S.stagefn = nil
  local ok, v = pcall(R.csub, S, f) S.incsub = oc S.subdepth = S.subdepth - 1 S.opts.verbose = vb S.stagefn = sf
  if ok then X.keepps(S, ps0) end
  S.xlev = S.xlev - 1
  S.opts.errexit = e S.noerr = on S.xstrict = ox S.noerrt = ont
  if not ok then error(v, 0) end
  return v
end
function X.errexittrap(S, n)
  if not (S.traps[0] and S.traps[0] ~= "") or S.intrap then return n end
  -- (in a ( ) the trap sees the functions' locals still: that child ends where it is, bash)
  if not S.inparen then for i = #S.frames, 1, -1 do local fr = S.frames[i] for k, v in pairs(fr) do if k ~= "-" then S.vars[k] = v or nil fr[k] = nil end end end end
  R.exitundo(S, true) S.st = n
  return R.runexit(S)
end
function X.strict(S, f) local o = S.xstrict S.xstrict = true local ok, v = pcall(f) S.xstrict = o if not ok then error(v, 0) end return v end
-- ${ list; }: the list runs in this shell, as the body of a function without a name would (local, return), its
-- output is the value (trailing newlines dropped); the positional parameters stay the caller's. ${| list; }: the
-- output is not taken, the value is REPLY, local to the list
function X.fsub(S, f, rep)
  -- (PIPESTATUS after it as before: the command it is in sets it, bash)
  local ps0 = S.pipestatus
  S.frames[#S.frames + 1] = {}
  S.fsubdepth = (S.fsubdepth or 0) + 1
  local w, r, e0
  if rep then local fr = S.frames[#S.frames] fr.REPLY = S.vars.REPLY or false S.vars.REPLY = {decl = true, x = S.vars.REPLY and S.vars.REPLY.x or nil}
  else
    -- (a file without a name in TMPDIR, read through its own descriptor: no other process can fill it. An empty or
    -- unusable TMPDIR falls back to /tmp, as bash's)
    local dir = R.get(S, "TMPDIR") if not dir or dir == "" then dir = "/tmp" end
    w, r = R.tmpfds(dir) if not w and dir ~= "/tmp" then w, r = R.tmpfds("/tmp") end
    if not w then e0 = r end
    if not w then S.fsubdepth = S.fsubdepth - 1 table.remove(S.frames) abort(S, "cannot make a temporary file: " .. tostring(e0), 1) end
  end
  local ok, e
  local e_in = S.opts.errexit
  local ee = S.opts.errexit and not S.shopt.inherit_errexit if ee then S.opts.errexit = false end
  -- (xtrace: its commands one level deeper, as in $( ), bash)
  S.xlev = (S.xlev or 0) + 1 local hd0 = S.inhd S.inhd = nil
  if rep then ok, e = pcall(f, S) else ok, e = pcall(R.with, S, {{1, ">&", tostring(w)}}, f) end
  S.xlev = S.xlev - 1 S.inhd = hd0
  S.opts.errexit = e_in
  local st
  if not ok and type(e) == "table" and e.k == "ret" then st = e.n ok = true e = nil end
  -- (break or continue: the value is kept, and the jump made once the command it is in has run, bash)
  if not ok and type(e) == "table" and (e.k == "break" or e.k == "cont") then S.pendjump = e ok = true e = nil end
  st = st or S.st
  local v = ""
  if rep then v = scalar(S, "REPLY") or ""
  else vp.close(w) local t = {} while true do local d = vp.read(r, 65536) if not d or d == "" then break end t[#t + 1] = d end vp.close(r)
    v = concat(t)
    if find(v, "\0", 1, true) then say(S, "warning: command substitution: ignored null byte in input") v = gsub(v, "%z", "") end
    v = gsub(v, "\n+$", "") end
  S.fsubdepth = S.fsubdepth - 1
  local fr = table.remove(S.frames)
  X.uprestore(S, fr)
  local so = fr["-"] fr["-"] = nil
  if so then X.localrestore(S, so) end
  for k, x in pairs(fr) do S.vars[k] = x or nil end
  if not ok then error(e, 0) end
  S.pipestatus = ps0
  S.csubst = st if not (S.inasg and S.opts.posix) then S.st = st end
  return v
end
function X.psub(S, dir, f)
  S.subdepth = (S.subdepth or 0) + 1
  S.noptraps = true -- (bash: trap -p shows no trap of the shell's in a process substitution)
  -- (xtrace: its commands one level deeper, as in $( ); the command it is a word of being traced is not its own)
  S.xlev = (S.xlev or 0) + 1 local xd = S.xtdone S.xtdone = nil
  local vb, sf = S.opts.verbose, S.stagefn S.opts.verbose = nil S.stagefn = nil -- (-v off in it, as in $( ), bash)
  local ok, p, fd, id = pcall(R.psub, S, f, dir)
  S.opts.verbose = vb S.stagefn = sf S.noptraps = nil S.xlev = S.xlev - 1 S.xtdone = xd
  S.subdepth = S.subdepth - 1
  if not ok then error(p, 0) end
  S.psubs = S.psubs or {}
  S.psubs[#S.psubs + 1] = {fd = fd, id = id, lev = S.clev or 0}
  S.bang = id -- bash: $! is the last process substitution (wait $! waits for it)
  -- waitable by its pid, its status kept; one that has ended is dropped when the next starts (not the last)
  local pj = S.psubj or {} S.psubj = pj
  for k, j in pairs(pj) do if j ~= S.psublast then if not j.st then local st, _, sg = vp.wait(k, true) if st then j.st, j.sig = st, sg end end if j.st then pj[k] = nil end end end
  local j = {id = id, psub = true, chld = S.chldq ~= nil} pj[id] = j S.psublast = j
  return p
end
-- utilities whose order follows the locale's collation: the built-in ones compare bytes, so they stand
-- in only under the C locale (ls collates names itself with tb_collate)
local COLLATES = {comm = true, join = true, sort = true, uniq = true}
function X.collates(S, name, assigns)
  if not COLLATES[name] then return false end
  local function ev(n)
    for i = assigns and #assigns or 0, 1, -1 do
      local a = assigns[i]
      if a[1] == n then return a[2] ~= "" and a[2] or nil end
    end
    local r = S.vars[n] return r and r.x and r.v ~= "" and r.v or nil
  end
  local l = ev("LC_ALL") or ev("LC_COLLATE") or ev("LANG")
  return l ~= nil and l ~= "C" and l ~= "POSIX" and not l:match("^C%.")
end
-- PATH search: the first executable file, else the first plain file (running it then fails: not executable)
-- (strict: true for hash NAME, which takes only an executable file; "exec" for running the command, which in posix
-- mode too takes a file found but not executable, to fail with 126)
function X.bwhich(S, name, strict)
  local p = R.which(S, name)
  if R.get(S, "PATH") == nil and not find(name, "/", 1, true) then -- no PATH: the current directory, named in full when executable
    if p then local c = S.cwd or vp.getcwd() return (c == "/" and "" or c) .. "/" .. name end
    -- (a plain file not executable is no command found: only running it says why, bash)
    local st = not S.opts.posix and strict == "exec" and vp.stat(name) return st and st.type == "f" and name or nil end
  if find(name, "/", 1, true) then -- (a path names a command only when it is an executable file)
    local st = vp.stat(name) if not (st and st.type == "f" and vp.access(name, "x")) then return nil end return p end
  if p or (S.opts.posix and strict ~= "exec") or strict == true then return p end -- (otherwise a file found but not executable is named, as bash does)
  for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do d = R.tildepath(S, d)
    local q = d == "" and "./" .. name or sub(d, -1) == "/" and d .. name or d .. "/" .. name -- (dir/ gives dir/name)
    local st = vp.stat(q)
    if st and st.type == "f" and not R.execignored(S, q) then return q end
  end
end
function X.slurp(S, path)
  local keep = S.inasg and S.opts.posix -- (posix mode: $? in assignments stays the previous command's, as for $( ))
  X.keepps0(S) -- (PIPESTATUS stays the last pipeline's, bash)
  if type(path) == "function" then local p, m = path(S) if not p then say(S, m) S.csubst = 1 if not keep then S.st = 1 end return "" end path = p end
  local t, e = R.source(S, path)
  S.csubst = 0 if not keep then S.st = 0 end
  -- (a directory opens; reading it fails, and that is not told: nothing, bash)
  if not t then local st = vp.stat(path) if st and st.type == "d" then return "" end end
  if not t then say(S, path .. ": " .. (type(e) == "string" and e ~= "" and e or "No such file or directory")) S.csubst = 1 if not keep then S.st = 1 end return "" end
  if find(t, "\0", 1, true) then say(S, "warning: command substitution: ignored null byte in input") t = gsub(t, "%z", "") end
  return (gsub(t, "\n+$", ""))
end
-- PIPESTATUS as it was before a command that leaves it (a function definition, coproc): ps0 from DYNA.PIPESTATUS
-- eval name=( ... ): the word it gets, the elements expanded and joined by spaces (bash)
function X.evalarr(S, n, app, f)
  local o = {}
  for _, x in ipairs(f(S)) do if type(x) == "table" then o[#o + 1] = "[" .. x[1] .. "]" .. (x[3] and "+=" or "=") .. x[2] else o[#o + 1] = x end end
  return n .. (app and "+=(" or "=(") .. concat(o, " ") .. ")"
end
function X.keepps(S, ps0) local pn = {} for i = 1, #ps0 do pn[i] = tonumber(ps0[i]) end if #pn > 0 then S.pipestatus = pn end end
-- coproc: a job (a process) whose input and output are pipes to the shell: NAME[0] reads its output, NAME[1]
-- writes its input, NAME_PID. Command substitutions keep the shell's ends for redirections. When the job ends, the
-- variables go and the ends are closed (as bash does once it notices)
local function coprocgone(S, c)
  for _, fd in ipairs({c.r, c.w}) do if vp.dup2(fd, fd) then vp.close(fd) end end
  local cn = deref(S, c.name) local a = S.vars[cn] if a and a.coproc == c then S.vars[cn] = nil end
  local p = S.vars[c.name .. "_PID"] if p and p.coproc == c then S.vars[c.name .. "_PID"] = nil end
end
-- noticed (where the shell waits): ended; its variables go before the next simple command
function X.coprocnote(S)
  for _, c in ipairs(S.coprocs) do local j = c.job
    if not j.st then local st, _, sg = vp.wait(j.id, true) if st then j.st, j.sig = st, sg end end -- as jpoll: the status stays the job's
    if j.st then c.dead = true end end
end
function X.coprocpoll(S)
  local cs = S.coprocs local i = 1
  while cs[i] do local c = cs[i] if c.dead then coprocgone(S, c) table.remove(cs, i) else i = i + 1 end end
  if #cs == 0 then S.coprocs = nil end
end
-- (deep: its command is a ( ) subshell, one more deeper there, bash)
function X.coproc(S, name, f, text, deep)
  -- (a bad name fails it without set -e ending the shell, bash)
  if not isname(name) then say(S, "`" .. name .. "': not a valid identifier") S.noerr = S.noerr + 1 R.status(S, 1) S.noerr = S.noerr - 1 return 1 end
  if S.coprocs then X.coprocnote(S) X.coprocpoll(S) end
  -- (PIPESTATUS stays as the command before it left it)
  local ps0 = DYNA.PIPESTATUS(S)
  -- (bash's warning that one still runs is not printed by the bash we follow: none)
  local r1, w1 = vp.pipe() if not r1 then say(S, "coproc: pipe: " .. tostring(w1)) return R.status(S, 1) end
  local r2, w2 = vp.pipe() if not r2 then vp.close(r1) vp.close(w1) say(S, "coproc: pipe: " .. tostring(w2)) return R.status(S, 1) end
  -- bash's numbers: each the highest free at or below 63, in the order its read end, the child's write end, the
  -- child's read end, its write end (63 60 for the first)
  local function mv(fd) local t = R.hifd() vp.dup2(fd, t) vp.close(fd) return t end
  r1 = mv(r1) w1 = mv(w1) r2 = mv(r2) w2 = mv(w2) vp.hide(r1) vp.hide(w2)
  S.subdepth = (S.subdepth or 0) + (deep and 2 or 1)
  local ok, id = pcall(R.stage, S, f, r2, w1, true, true)
  S.subdepth = S.subdepth - (deep and 2 or 1)
  vp.close(r2) vp.close(w1)
  if not ok then vp.close(r1) vp.close(w2) error(id, 0) end
  local job = {id = id, pg = S.opts.monitor or nil, text = text}
  R.addjob(S, job) S.bang = id
  local c = {name = name, r = r1, w = w2, job = job}
  local r0 = S.vars[name]
  if r0 and r0.a and not r0.A and not r0.ro and not r0.n then
    X.assign(S, name, X.aindex(S, name, "0", nil, true), false, tostring(r1)) X.assign(S, name, X.aindex(S, name, "1", nil, true), false, tostring(w2))
  else
    -- (a fresh indexed array instead of an associative one; a scalar's attributes stay, as with name=(...))
    if r0 and r0.A and not r0.ro then S.vars[name] = nil end
    X.setarr(S, name, false, function() return {tostring(r1), tostring(w2)} end)
  end
  local ra = S.vars[deref(S, name)] if ra then ra.coproc = c end
  -- (a readonly NAME_PID is reported and kept; the coproc runs and the status is 0)
  local rp = S.vars[name .. "_PID"]
  if rp and rp.ro then say(S, name .. "_PID: readonly variable") else R.set(S, name .. "_PID", tostring(id)) S.vars[name .. "_PID"].coproc = c end
  S.coprocs = S.coprocs or {} S.coprocs[#S.coprocs + 1] = c
  local st = R.status(S, 0)
  X.keepps(S, ps0)
  return st
end
-- seconds as time shows them, p places, l: as minutes and seconds. As bash: the whole seconds are cut, not rounded;
-- the places are rounded from the microseconds, and a carry stays in the first place (.96 at one place: .:)
function X.tsecs(S, v, p, l)
  local sec = math.floor(v) local us = math.floor((v - sec) * 1e6 + 0.5) if us >= 1000000 then us = 999999 end
  local m if l then m = sec // 60 sec = sec % 60 end
  local t = tostring(sec)
  if p > 0 then
    local dv = 10 ^ (6 - p) // 1 local f = p < 6 and (us + dv // 2) // dv or us
    local dg = {} for i = p, 2, -1 do dg[i] = char(48 + f % 10) f = f // 10 end dg[1] = char(48 + f)
    t = t .. X.radix(S) .. concat(dg)
  end
  if l then t = m .. "m" .. t .. "s" end
  return t
end
function X.time(S, f, posix)
  local t0 = vp.now()
  local u0, s0, cu0, cs0 = vp.rusage()
  local ok, e = pcall(f, S)
  -- (a return out of the function: no times, bash; nor once exec made the shell the command, or a signal ends it)
  if not ok and type(e) == "table" and (e.k == "ret" or e.k == "sig" or e.exec) then error(e, 0) end
  local t1 = vp.now()
  local u1, s1, cu1, cs1 = vp.rusage()
  local function fmt(x) return X.mins(S, x) end
  -- (the locale's decimal point, as bash prints it)
  local function dp(t) local rx = X.radix(S) if rx ~= "." then t = gsub(t, "(%d)%.(%d)", "%1" .. rx .. "%2") end return t end
  local real, user, sys = t1 - t0, (u1 - u0) + (cu1 - cu0), (s1 - s0) + (cs1 - cs0)
  local tf = scalar(S, "TIMEFORMAT")
  -- (-p: two places, the locale's decimal point, bash)
  if posix then vp.write(2, "real " .. X.tsecs(S, real, 2) .. "\nuser " .. X.tsecs(S, user, 2) .. "\nsys " .. X.tsecs(S, sys, 2) .. "\n")
  elseif tf then
    -- (%[digit][l]R|U|S, %P (bare: two places), %%; precision at most 6; anything else is refused and nothing printed)
    local o, i, n, bad = {}, 1, #tf
    while i <= n do local c = sub(tf, i, i)
      if c ~= "%" or i == n then o[#o + 1] = c i = i + 1
      else i = i + 1 local d = match(tf, "^%d", i) if d then i = i + 1 end
        local l = sub(tf, i, i) == "l" if l then i = i + 1 end
        local k = sub(tf, i, i) i = i + 1
        if k == "%" and not d and not l then o[#o + 1] = "%"
        elseif k == "P" and not d and not l then o[#o + 1] = dp(format("%.2f", real > 0 and (user + sys) * 100 / real or 0))
        elseif k == "R" or k == "E" or k == "U" or k == "S" then
          local v = (k == "R" or k == "E") and real or k == "U" and user or sys local p = math.min(tonumber(d or 3), 6)
          o[#o + 1] = X.tsecs(S, v, p, l)
        else bad = k break end end end
    if bad then say(S, "TIMEFORMAT: `" .. bad .. "': invalid format character") o = {} end
    o = concat(o)
    if o ~= "" then vp.write(2, o .. "\n") end
  else vp.write(2, "\nreal\t" .. fmt(real) .. "\nuser\t" .. fmt(user) .. "\nsys\t" .. fmt(sys) .. "\n") end
  if not ok then error(e, 0) end
  return S.st
end
-- the menu as bash lays it out: columns W = the longest item + the widest number + 4 wide, as many as COLUMNS (80)
-- holds, filled down; one row or one column is a list one per line. Numbers are right-aligned to the widest one, in
-- the first column to the widest there; the gaps are tabs (every 8) then blanks
local WIDE = {0x1100, 0x115F, 0x2E80, 0x303E, 0x3040, 0xA4CF, 0xAC00, 0xD7A3, 0xF900, 0xFAFF, 0xFE30, 0xFE4F, 0xFF00, 0xFF60,
  0xFFE0, 0xFFE6, 0x1F300, 0x1F64F, 0x1F900, 0x1F9FF, 0x20000, 0x3FFFD}
-- the columns a text takes on a terminal: a control character, a combining mark or a byte that is no character in the
-- locale none, an East Asian wide character two
function X.dwidth(S, s)
  -- (all ASCII: its length, a tab one column too, bash)
  if not find(s, "[\128-\255]") then return #s end
  local w = 0
  if not mb(S) or not utf8.len(s) then
    for i = 1, #s do local b = byte(s, i) if b >= 32 and b < 127 then w = w + 1 end end
    return w
  end
  for _, c in utf8.codes(s) do
    if c < 32 or (c >= 127 and c < 160) or (c >= 0x300 and c <= 0x36F) or (c >= 0x200B and c <= 0x200F) then
    else
      local k = 1
      for j = 1, #WIDE, 2 do if c >= WIDE[j] and c <= WIDE[j + 1] then k = 2 break end end
      w = w + k
    end
  end
  return w
end
function X.selmenu(S, list)
  local n, ml = #list, 0
  for _, w in ipairs(list) do ml = math.max(ml, X.dwidth(S, w)) end
  local dl = #tostring(n)
  local W = ml + dl + 4
  local cols = tointeger(tonumber(scalar(S, "COLUMNS") or "")) or 0
  if cols <= 0 then cols = 80 end
  cols = cols // W if cols < 1 then cols = 1 end
  local rows = (n + cols - 1) // cols
  if rows == 1 or cols == 1 then
    local o = {} for i, w in ipairs(list) do o[i] = string.format("%" .. dl .. "d) %s\n", i, w) end
    return concat(o)
  end
  local d1, o = #tostring(rows), {}
  for r = 1, rows do
    local pos = 0
    for c = 0, cols - 1 do
      local i = r + c * rows
      if i > n then break end
      local e = string.format("%" .. (c == 0 and d1 or dl) .. "d) %s", i, list[i])
      o[#o + 1] = e pos = pos + X.dwidth(S, e)
      if r + (c + 1) * rows <= n then
        local to = (c + 1) * W
        while (pos // 8 + 1) * 8 <= to do o[#o + 1] = "\t" pos = (pos // 8 + 1) * 8 end
        if pos < to then o[#o + 1] = string.rep(" ", to - pos) pos = to end
      end
    end
    o[#o + 1] = "\n"
  end
  return concat(o)
end
function X.select(S, name, list)
  -- (no words, or the end of input: PIPESTATUS stays as the last pipeline left it, bash)
  if #list == 0 then X.keepps0(S) S.st = 0 return false end
  -- the menu shows before the first prompt and again after an empty line (which runs nothing); a line not ended by
  -- a newline is the end of input: status 1
  -- (the line is read as read reads one into REPLY: backslashes taken, TMOUT a timeout, blanks kept; the menu shows
  -- again whenever REPLY is empty, also when the body emptied it, bash)
  local l
  repeat
    -- (again when REPLY is set and empty: an unset one shows none, bash)
    if not list.menu or scalar(S, "REPLY") == "" then list.menu = true vp.write(2, X.selmenu(S, list)) end
    vp.write(2, scalar(S, "PS3") or "#? ")
    -- (its read error is told without read's name: selread, bash)
    local sr = S.selread S.selread = true
    local okr, st = pcall(X.BB.read, S, {"read"})
    S.selread = sr
    if not okr then error(st, 0) end
    if st ~= 0 then vp.write(1, "\n") X.keepps0(S) S.st = 1 return false end -- (that newline goes to standard output)
    l = scalar(S, "REPLY") or ""
  until l ~= ""
  local d = match(l, "^%s*%+?(%d+)%s*$")
  local n = d and tointeger(tonumber(d))
  -- (a readonly name: told, the loop ends with status 1 and the line goes on, as for's)
  local r = S.vars[name]
  if X.isro(S, name) and not (r and r.n) then X.rosay(S, name) S.st = 1 return false end
  X.assign(S, name, nil, false, n and list[n] or "")
  return true
end

-- functions and the call stack -------------------------------------------------------------------
-- the file of a redirection: its word must expand to one field
function X.rdword(S, a, raw) if #a ~= 1 then return nil, raw .. ": ambiguous redirect" end return a[1] end
function X.rdwordp(S, a, raw) if #a == 0 then return nil, raw .. ": ambiguous redirect" end return concat(a, " ") end
function X.rdword1(S, s, raw, quoted) if s == "" and not quoted then return nil, raw .. ": ambiguous redirect" end return s end
-- a warning the parser gave for line `line`
function X.pwarn(S, line, m) local l = S.line S.line = line say(S, "warning: " .. m) S.line = l end
local PSPECIAL = {}
for n in ("break : . source continue eval exec exit export readonly return set shift times trap unset"):gmatch("%S+") do PSPECIAL[n] = true end
X.PSPECIAL = PSPECIAL
-- a definition whose name was quoted or expanded: told when it runs, status 1
function X.badfn(S, name, line) S.line = line say(S, "`" .. name .. "': not a valid identifier")
  if S.opts.posix and not S.inter then R.throw("exit", 2) end -- (posix mode: fatal)
  R.status(S, 1) end
function X.defun(S, name, f, line, text, etext, eline, bline)
  -- (zsh: TRAPINT, TRAPZERR, TRAPEXIT... are traps as functions)
  if S.zsh and match(name, "^TRAP%u[%u%d]*$") then X.Z.trapfn(S, name, true) end
  if S.opts.posix and PSPECIAL[name] then S.line = eline or line or S.line say(S, "`" .. name .. "': is a special builtin")
    if not S.inter then R.throw("exit", 2) end return R.status(S, 2) end
  if S.funcs[name] and S.fro and S.fro[name] then S.line = eline or line or S.line say(S, name .. ": readonly function") return R.status(S, 1) end -- before any change
  S.ftext = S.ftext or {} S.ftext[name] = text
  if S.zsh then X.Z.fdef(S, name) end
  S.fetext = S.fetext or {} S.fetext[name] = etext
  local ps0 = DYNA.PIPESTATUS(S)
  R.defun(S, name, f) X.keepps(S, ps0)
  if S.opts.allexport then S.fexp = S.fexp or {} S.fexp[name] = true end
  S.fsrc = S.fsrc or {} S.fsrc[name] = X.fullsrc(S, S.srcfile or S.mainsrc)
  S.fline = S.fline or {} S.fline[name] = line
  -- (where its body opens: the line a run to the end leaves, f() then { on the next line, bash)
  S.fbline = S.fbline or {} S.fbline[name] = bline
  return S.st
end
-- (a pipeline stage that is one simple command: its words see no subshell deeper, what it runs does (a function,
-- eval, source, its EXIT trap); still a child for one simple command, as bash -c's statuses go)
function X.stagebump(S) if S.stagefn then S.stagefn = nil S.subdepth = (S.subdepth or 0) + 1 if S.simpledepth then S.simpledepth = S.simpledepth + 1 end end end
function X.callfn(S, f, argv)
  X.stagebump(S)
  S.depth = S.depth + 1
  -- (FUNCNEST: a decimal integer, blanks around it allowed; anything else is no limit. Going over it is taken back
  -- to the top: a script goes on with its next line, bash -c ends)
  local nest = tointeger(tonumber(match(scalar(S, "FUNCNEST") or "", "^%s*([-+]?%d+)%s*$") or "")) if nest and nest <= 0 then nest = nil end
  if nest and S.depth > nest and not S.inter then S.depth = S.depth - 1 say(S, argv[1] .. ": maximum function nesting level exceeded (" .. nest .. ")") error({k = "abort", n = 1, top = true}, 0) end
  -- (no FUNCNEST, or one above what fits: the call ends the same way where the nested C calls of the Lua state run
  -- short, about 900 deep, not as Lua's C stack overflow at the top; bash itself dies of SIGSEGV about 4000 deep)
  local cc, cmax = vp.ccalls()
  if cc > cmax - 250 then S.depth = S.depth - 1 say(S, argv[1] .. ": maximum function nesting level exceeded") error({k = "abort", n = 1, top = true}, 0) end
  local fn = R.fnload(f)
  local sp = S.pos S.pos = table.move(argv, 2, #argv, 1, {})
  S.frames[#S.frames + 1] = {}
  local l = S.loops S.loops = 0
  local s = stack(S)
  local name = argv[1]
  s[#s + 1] = {name = name, src = S.fsrc and S.fsrc[name] or S.srcfile, line = S.line, fn = true,
    av = S.shopt.extdebug and S.pos or nil} -- (BASH_ARGV: its arguments, kept under extdebug)
  local line = S.line
  -- ERR trap without set -E: the function has none of its own until it sets one, which it keeps; else the caller's
  -- comes back. The call's own status sets off the trap only when the caller had one
  -- (zsh: a function keeps the caller's)
  local oerr, eclr = S.traps.ERR, not S.opts.errtrace and not S.zsh
  if eclr then S.traps.ERR = nil end
  local osrc = S.srcfile
  local fsrc = S.fsrc and S.fsrc[name]
  if fsrc then S.srcfile = fsrc end
  -- the DEBUG trap reaches a function's commands only with set -T or declare -t
  local ctx, odbg = S.dbgoff, S.traps.DEBUG
  S.dbgoff = not (S.opts.functrace or (S.ftrace and S.ftrace[name]))
  local untr = S.dbgoff
  X.dbgsync(S)
  local ok, e = true, nil
  local traced = S.opts.functrace or (S.ftrace and S.ftrace[name])
  local rg = S.retgen
  -- (what . inside it sees: a RETURN trap of the caller only when the function is traced)
  local ort, org, ore = S.curtraced, S.retgen0, S.retent S.curtraced, S.retgen0, S.retent = traced or false, rg, S.traps.RETURN
  local callid = S.callid S.callid = nil
  if S.dbg and S.traps.DEBUG then S.line = S.fline and S.fline[name] or S.line ok, e = pcall(X.debug, S) end
  local ofl = S.frameline S.frameline = S.fline and S.fline[name] or S.frameline
  -- (zsh: options a function set with LOCAL_OPTIONS come back when it returns)
  local zd = S.zsh and X.Z.fenter(S, name)
  if ok then ok, e = pcall(fn, S) end
  local zexit = zd and X.Z.fleave(S, zd)
  S.curtraced, S.retgen0, S.retent = ort, org, ore
  S.frameline = ofl
  -- (a function called: positional parameters set before it in a file sourced with arguments count as unchanged)
  S.posset = S.posset and 0
  local st, viaret
  if not ok and type(e) == "table" and e.k == "ret" then st = e.n ok = true e = nil viaret = true
  elseif ok and S.fline and S.fline[name] then S.line = S.fbline and S.fbline[name] or S.fline[name] end -- (run to its end: LINENO is where it was defined)
  if ok then st = st or S.st end
  -- RETURN trap: a traced function sees the caller's; any function sees one it set itself
  -- exit unwinds without RETURN traps, as does an error that goes back to the top
  local exiting = not ok and type(e) == "table" and (e.k == "exit" or e.k == "sig" or e.k == "abort" and (e.top or e.arith))
  -- (not for a function the DEBUG trap runs, bash)
  if (traced or S.retgen ~= rg) and S.traps.RETURN and S.traps.RETURN ~= "" and not S.inret and not S.indebug and not exiting then
    -- ($? there: the status before return, not the one it gives)
    S.inret = true local sv, tp, ots = S.st, S.trapping, S.trapst S.trapping = true S.trapst = {sv, S.depth}
    -- (xtrace: a trap's commands one level deeper)
    -- (set -e holds there even when the call is tested, bash)
    local one = S.noerr S.noerr = 0
    S.xlev = (S.xlev or 0) + 1 local tok, te = pcall(R.eval, S, S.traps.RETURN, nil, "trap", S.line) S.xlev = S.xlev - 1
    S.noerr = one S.inret = nil S.st = sv S.trapping = tp S.trapst = ots
    -- exit (or a signal) in the handler ends the shell as it would anywhere; return there gives the function's status
    if not tok and type(te) == "table" and (te.k == "exit" or te.k == "sig") then ok, e = false, te
    elseif not tok and type(te) == "table" and te.k == "ret" and ok then st = te.n end
  end
  -- (an error ending a ( ) runs its EXIT trap before the locals go: that child ends where it is, bash)
  if exiting and e.k == "exit" and S.inparen and S.traps[0] and S.traps[0] ~= "" and not S.intrap then
    R.exitundo(S, true) S.st = e.n local n = R.runexit(S) if n ~= e.n then local c = {} for k, v in pairs(e) do c[k] = v end c.n = n e = c end
  end
  s[#s] = nil
  local fr = table.remove(S.frames)
  X.uprestore(S, fr)
  local so = fr["-"] fr["-"] = nil -- local -: the set options come back
  if so then
    X.localrestore(S, so)
    S.optoff = so.off X.dbgsync(S)
  end
  for k, v in pairs(fr) do S.vars[k] = v or nil end
  if fr.PATH ~= nil then S.hashed = nil end
  if fr.GLOBIGNORE ~= nil then local g = S.vars.GLOBIGNORE S.shopt.dotglob = (g and g.v ~= nil and g.v ~= "") or false end
  -- (posix mode follows POSIXLY_CORRECT as a local of it goes, bash)
  if fr.POSIXLY_CORRECT ~= nil then X.posixsync(S) end
  S.pos = sp S.depth = S.depth - 1 S.loops = l S.line = line S.srcfile = osrc
  -- (one not traced that set its own and then removed it: the caller's comes back, bash)
  if untr and S.traps.DEBUG == nil and odbg ~= nil then S.traps.DEBUG = odbg end
  S.dbgoff = ctx X.dbgsync(S)
  if eclr then if S.traps.ERR == nil then S.traps.ERR = oerr end end
  -- (an ERR trap there was none of as it was called is not run for its status, set -E too: one runs for a command only
  -- when it was there as the command began, bash)
  if oerr == nil then S.noerrst = true end
  -- (zsh: a failure that ended the function ran ZERR there already; an explicit return runs it for the call)
  if S.zsh and not viaret then S.noerrst = true end
  if zexit then st = X.Z.fexit(S, zexit, ok and st) or st end
  if not ok then error(e, 0) end
  if callid then S.pendlast = {callid, argv[#argv]} end
  S.st = st
  return st
end

-- traps --------------------------------------------------------------------------------------
-- shopt bash_source_fullpath: a file's name in BASH_SOURCE as its real path (not a device such as /dev/stdin)
function X.fullsrc(S, f)
  if not (S.shopt.bash_source_fullpath and f and f ~= "main" and f ~= "environment") then return f end
  if find(f, "^/dev/") or find(f, "^/proc/") then return f end
  return vp.realpath(f) or f
end
-- local -: the set options back as they were (leaving posix mode as set +o posix does), inherit_errexit with them
function X.localrestore(S, so)
  -- (posix mode back on or off with what goes with it: POSIXLY_CORRECT, expand_aliases)
  if S.opts.posix and not so.o.posix then X.setopt(S, "posix", false) elseif not S.opts.posix and so.o.posix then X.setopt(S, "posix", true) end
  -- (expand_aliases as it was, whatever posix mode did to it, bash)
  S.shopt.expand_aliases = so.ea
  for k in pairs(S.opts) do S.opts[k] = nil end for k, x in pairs(so.o) do S.opts[k] = x end
  S.optoff = so.off S.shopt.inherit_errexit = so.ie
  if so.ign ~= nil then S.shopt.interactive_comments = so.ic
    local r, l = S.vars.IGNOREEOF, S.vars.ignoreeof
    if so.ign ~= (r ~= nil and r.v ~= nil or l ~= nil and l.v ~= nil) then X.setopt(S, "ignoreeof", so.ign) end end
  X.dbgsync(S)
end
-- (set -n in a shell not interactive: the commands after it are read, not run; every command passes through here)
function X.dbgsync(S) local t = S.traps.DEBUG S.dbg = (t ~= nil and t ~= "" and not S.dbgoff) or (S.opts.noexec and not S.inter) or false end
function X.debug(S, text)
  if S.opts.noexec and not S.inter then return true end
  local t = S.traps.DEBUG
  if not t or t == "" or S.indebug then return end
  if S.skipdbg then S.skipdbg = nil return end
  S.indebug = true
  local sv, la, tp, ps = S.st, S.lastarg, S.trapping, S.pipestatus
  if text then S.bashcmd = text end
  S.trapping = true
  S.xlev = (S.xlev or 0) + 1 -- (xtrace: a trap's commands one level deeper)
  -- (set -e holds there even when the command is tested, bash)
  local one = S.noerr S.noerr = 0
  -- The pending input change belongs to the command being traced.
  local bgnull = S.bgnull S.bgnull = nil
  local ok, e = pcall(R.eval, S, t, nil, "trap", S.line)
  S.bgnull = bgnull
  S.noerr = one S.xlev = S.xlev - 1
  local tst = S.st
  S.indebug = nil S.st = sv S.trapping = tp S.pipestatus = ps -- (_ keeps what the trap's commands left, as in bash)
  if not ok then error(e, 0) end
  if S.shopt and S.shopt.extdebug and tst ~= 0 then
    if tst == 2 and (S.depth > 0 or (S.sourcing or 0) > 0) then error({k = "ret", n = 2}, 0) end
    return true
  end
end

-- eval: the text is compiled unit by unit; compiled units are kept by text
local ecache, ecount = {}, 0
-- a syntax error as bash reports it: the message, then (not at end of file) the offending line quoted
-- zsh's form of a parse error: "NAME:LINE: parse error near `X'" (zsh's words where bash's say the same thing)
local function zsynerr(S, pfx, e)
  local n = S.cname and "zsh" or S.srcfile and S.srcfile ~= "main" and S.srcfile or S.file or "zsh"
  local l = match(pfx, "line (%d+): $") or e.line or S.line or 0
  local function zm(m)
    m = tostring(m)
    local t = match(m, "^syntax error near unexpected token (.*)$")
    if t then return "parse error near " .. t end
    t = match(m, "^unexpected EOF while looking for matching `(.)'$")
    if t then return "unmatched " .. t end
    t = match(m, "^syntax error:? (.*)$")
    return "parse error: " .. (t or m)
  end
  local o = (e.pre and n .. ":" .. (e.preline or l) .. ": " .. zm(e.pre) .. "\n" or "")
  if not e.pre then o = n .. ":" .. l .. ": " .. zm(e.m) .. "\n" end
  vp.write(2, o)
end
local function synerr(pfx, e, src, first, S)
  if S and S.zsh then return zsynerr(S, pfx, e) end
  local ppfx = e.preline and (gsub(pfx, "line %d+: $", "line " .. e.preline .. ": ")) or pfx
  local o = (e.pre and ppfx .. e.pre .. "\n" or "") .. pfx .. tostring(e.m) .. "\n"
  if e.qline then o = o .. pfx .. e.qline .. "\n"
  elseif not e.eof and e.line then
    local k, t = (first or 1), nil
    for l in (src .. "\n"):gmatch("([^\n]*)\n") do if k == e.line then t = l break end k = k + 1 end
    if t then o = o .. pfx .. "`" .. t .. "'\n" end
  end
  vp.write(2, o)
end
function X.eval(S, src, name, line) return insctx(S, X.eval1, S, src, name, line) end
-- aliases are expanded while parsing under shopt expand_aliases (on in an interactive shell)
-- (zsh: the ALIASES option, on in scripts too)
local function aliason(S) if S.zsh then return X.Z.opt(S, "aliases") end local sh = S.shopt return sh and (sh.expand_aliases or (S.inter and sh.expand_aliases == nil)) end
-- $* in a here-document (bash): joined by IFS's first character (unset: a space); where $@ is in the document too,
-- split at blanks when IFS is empty or holds them all and joined by its first (a space when IFS has no blank)
local function hdstar(S, withat) local ifs = R.get(S, "IFS")
  if not withat then return concat(S.pos, R.ifs1(S, ifs)) end
  -- (IFS empty: each one's runs of spaces made one, joined by nothing. Else joined by a space, each run of IFS's
  -- blanks made one space and each of its other characters a space)
  if ifs == "" then local l = {} for k, p in ipairs(S.pos) do l[k] = gsub(p, " +", " ") end return concat(l) end
  ifs = ifs or " \t\n"
  local o, prevws = {}, false
  local isws, isnws = {}, {} for c in ifs:gmatch(".") do if c == " " or c == "\t" or c == "\n" then isws[c] = true else isnws[c] = true end end
  for c in concat(S.pos, " "):gmatch(".") do
    if isws[c] then if not prevws then o[#o + 1] = " " end prevws = true
    else prevws = false o[#o + 1] = isnws[c] and " " or c end
  end
  return concat(o) end
function X.hdstar(S) if not S.inhd then return hdstar(S) end return hdmark(S, hdstar(S), hdstar(S, true)) end
function X.extglobfn(S) return function() return S.shopt and S.shopt.extglob end end
function X.posixfn(S) return function() return S.opts.posix end end
function X.extquotefn(S) return function() return not (S.shopt and S.shopt.extquote == false) and not S.opts.posix end end
function X.aliasfn(S) local views = {} return function() if aliason(S) and S.aliases then return R.roview(S.aliases, views) end end end
-- the options a unit was parsed under: a cached unit is reused only under the same ones
local function pstamp(S) return (S.shopt.extglob and "g" or "-") .. (aliason(S) and "a" or "-") .. (X.extquotefn(S)() and "q" or "-") .. (S.opts.posix and "p" or "-") .. (S.aliasgen or 0) end
-- one unit at a time, each parsed after the one before has run (an alias or extglob set on one line applies to the
-- next, as in bash). The compiled units are cached with the options each was parsed under; from the first that
-- does not match, the text is parsed again
function X.eval1(S, src, name, line)
  local ofl = S.frameline
  local key = (S.zsh and "z" or "") .. X.lockey(S, src) .. (line or 1) .. "\0" .. src
  local fe = R.frontend("bash")
  local al = X.aliasfn(S)
  if aliason(S) and S.aliases and next(S.aliases) then key = nil end -- alias texts are not part of the stamp
  local list = key and ecache[key]
  local lazy, build
  local function compile()
    local ok, code, text = pcall(lazy)
    local u
    if not ok then
      if type(code) == "table" and code.k == "syntax" then code.src, code.first = src, line or 1 u = {err = code} else error(code, 0) end
    elseif not code then return nil
    else
      if R.dump then vp.write(2, code .. "\n") end
      local f, e = load(code, "=" .. (name or "eval"), "t", R.genv)
      u = f and (function() local a, b = f() return {f = a, wf = b} end)() or {err = {k = "syntax", m = "unsupported: " .. e}}
      u.text = text
    end
    u.stamp = pstamp(S)
    if build then build[#build + 1] = u end
    return u
  end
  -- parse from the start, skipping the first n units (they have run; done holds them)
  local function start(n, done)
    -- the text ends as if it had a newline (a token cut off by its end is cut off by that newline)
    local ok, nx = pcall(fe.units, X.endline(src), {line = line, aliases = al, extglob = X.extglobfn(S), extquote = X.extquotefn(S), posix = X.posixfn(S), zsh = S.zsh})
    if not ok then error(nx, 0) end
    lazy = nx
    build = key and #src < 65536 and {} or nil
    for i = 1, n do pcall(lazy) if build then build[i] = done[i] end end
  end
  local k = 0
  local ran = false -- the commands see $? as it was; when there are none, the status is 0
  if not list then start(0) end
  while true do
    local u
    if list then
      k = k + 1 u = list[k]
      if u and u.stamp ~= pstamp(S) then start(k - 1, list) list = nil u = compile() end
    else u = compile() end
    if not u then break end
    if u.err then
      local e = u.err
      if name == "fc" or name == "eval" and S.inter then vp.write(2, X.prefix(S) .. tostring(e.m) .. "\n") S.st = 2 return 2 end -- (as typed at the prompt)
      local el = e.line or S.line or 0
      if e.warn then for _, x in ipairs(e.warn) do X.pwarn(S, x.line or 0, x.m) end end
      synerr(name == "eval" and ((DYNA.BASH_SOURCE(S)[1] or S.arg0) .. ": eval: line " .. el .. ": ") or name == "command substitution" and (S.arg0 .. ": command substitution: line " .. (e.line or 0) .. ": ") or name == "compgen" and (S.arg0 .. ": line " .. (S.line or 0) .. ": ")
        or (S.arg0 .. ": line " .. (e.line or 0) .. ": "), e, e.src or "", e.first, S)
      if name == "eval" and S.opts.posix and not S.inter and not find(tostring(e.m), "while looking for matching", 1, true) and (S.incmd or 0) == 0 then S.pfatal = 2 end -- (even when tested; not through command)
      if name == "eval" and e.csx and not S.inter then R.throw("exit", S.cname and 127 or 1) end
      if name == "eval" and e.arreof then if S.opts.posix and not S.inter and (S.incmd or 0) == 0 then R.throw("exit", S.cname and 127 or 1) end S.st = 1 return 1 end
      if name == "eval" or name == "trap" or name == "command substitution" then S.st = 2 return 2 end
      -- (compgen -W: a word list that does not parse abandons the rest of the line, as an expansion error does)
      if name == "compgen" then S.st = 1 error({k = "abort", n = 1}, 0) end
      if e.eof and name ~= "eval" then end
      R.throw("exit", e.arreof and 1 or 2)
    end
    if S.opts.verbose and u.text then vp.write(2, (sub(u.text, -1) == "\n" or u.text == "") and u.text or u.text .. "\n") end -- set -v: the text as it is read
    if S.opts.noexec then if u.wf then u.wf(S) end goto nextunit end -- -n: parse to the end, run nothing (warnings said)
    ran = true
    do local ok, e = pcall(u.f, S)
    if not ok then
      if type(e) == "table" and e.k == "abort" then
        if e.top and not S.inter then error(e, 0) end
        S.st = e.n or 1
        if S.opts.posix and not S.inter and not e.soft then R.throw("exit", S.cname and 127 or S.st) end
        if S.opts.errexit and S.noerr == 0 and not e.ro and not e.arith and not e.noee then R.throw("exit", S.st) end
      elseif S.inter and type(e) == "table" and e.k == "exit" and e.err then S.st = e.n or 1 -- (interactive: as at the prompt)
      else error(e, 0) end
    end end
    ::nextunit::
    if u.err then break end
  end
  if build then
    ecount = ecount + 1
    if ecount > 4000 then ecache, ecount = {}, 0 end
    ecache[key] = build
  end
  S.frameline = ofl
  if not ran then S.st = 0 end
  return S.st
end

-- a script in the bash dialect: compiled and run unit by unit, so that a syntax error stops it there
-- more: a function giving the next line of the script when the parser needs it (a script on standard input)
function X.script(S, src, name, sourced, line0, more)
  if sourced or S.cname then return insctx(S, X.script1, S, src, name, sourced, line0, more) end
  return X.script1(S, src, name, sourced, line0, more)
end
function X.badloop(S, w)
  say(S, "`" .. w .. "': not a valid identifier")
  if S.opts.posix and not S.inter then error({k = "exit", n = 2, err = true}, 0) end
  S.st = 1
end
-- a text read without its final newline ends as if it had one; a backslash at its very end escapes nothing (it
-- stays a backslash, as bash keeps it)
function X.endline(src)
  if src == "" or sub(src, -1) == "\n" then return src end
  local b = #match(src, "\\*$")
  return src .. (b % 2 == 1 and "\\\n" or "\n")
end
-- the compile cache (rt/ccache) keeps a file's units with the options each was parsed under, as a stamp: a kept
-- unit is used where the stamp is the same as now. Aliases count by their text, with a copy of them to parse a
-- unit again as it was parsed
local asigm = setmetatable({}, {__mode = "k"})
local function asig(S)
  local A, m = S.aliases, asigm[S]
  if m and m.t == A and m.g == S.aliasgen then return m.s, m.c end
  local ks, c = {}, {} for k, v in pairs(A) do ks[#ks + 1] = k c[k] = v end
  sort(ks)
  local o = {} for i, k in ipairs(ks) do local v = tostring(A[k]) o[i] = #k .. ":" .. k .. #v .. ":" .. v end
  m = {t = A, g = S.aliasgen, s = concat(o), c = c} asigm[S] = m
  return m.s, m.c
end
-- extglob, extquote, posix, a locale that is not UTF-8 ($'\u..'), then the aliases when they are expanded
local function ccstamp(S)
  local s = (X.extglobfn(S)() and "g" or "-") .. (X.extquotefn(S)() and "q" or "-") .. (X.posixfn(S)() and "p" or "-") .. (X.nombnow() and "n" or "-") .. (S.zsh and "z" or "")
  if aliason(S) and S.aliases and next(S.aliases) then local a, c = asig(S) return s .. "a" .. a, c end
  return s
end
function X.script1(S, src, name, sourced, line0, more)
  -- a file read without its final newline ends as if it had one (line numbers of an unexpected end count it)
  src = X.endline(src)
  local ofl = S.frameline
  local fe = R.frontend("bash")
  local ran = false
  local inter = S.inter and more and more == X.imore
  -- a script (not -c, not a sourced file) tells of the background jobs a signal killed whose end was taken silently,
  -- before each command it reads and at its end (bash)
  local notify = not sourced and not S.cname and not S.inter and name ~= "eval" or nil
  -- a file (sourced, or the script itself) goes through the compile cache; not -c, eval or standard input
  local cc = not more and (sourced or not S.cname) and name ~= "eval" and not R.dump and R.need("ccache") or nil
  if cc and not cc.on(S, src) then cc = nil end
  -- list: the kept entry being followed; build: this run's units, kept at the end (fresh: some were compiled)
  local key, list, build, fresh, done
  if cc then key = cc.key((line0 or 1) .. (notify and "n" or "-") .. ccstamp(S), src) list = cc.get(key, name) build = {} end
  -- rp: a kept unit being parsed again; the options answer as they did for it
  local rp
  local al, xg, xq, xp = X.aliasfn(S), X.extglobfn(S), X.extquotefn(S), X.posixfn(S)
  local opts = {line = line0 or 1, more = more, notify = notify, tailend = S.cname and not sourced and name ~= "eval" or nil, zsh = S.zsh,
    aliases = function() if rp then return rp.a and R.roview(rp.a, {}) end return al() end,
    extglob = function() if rp then return sub(rp.s, 1, 1) == "g" end return xg() end,
    extquote = function() if rp then return sub(rp.s, 2, 2) == "q" end return xq() end,
    posix = function() if rp then return sub(rp.s, 3, 3) == "p" end return xp() end}
  local nx
  -- the next unit compiled: true, Lua code, its text, its function, its -n warnings (or the load error); false,
  -- the parse error; true, nil at the end
  local function live()
    local st, ac if build then st, ac = ccstamp(S) end
    local okc, code, text = pcall(nx)
    if not okc then
      if build and type(code) == "table" and code.k == "syntax" then build[#build + 1] = {s = st, a = ac, e = code} done = true fresh = true end
      return false, code
    end
    if not code then if build then done = true fresh = true end return true, nil end
    if R.dump then vp.write(2, code .. "\n") end
    local f, e = load(code, "=" .. (name or "script"), "t", R.genv)
    if not f then return true, code, text, nil, e end
    local a, w = f()
    if build then build[#build + 1] = {s = st, a = ac, c = code, x = text, f = a, w = w} fresh = true
      -- (an entry grown too large is not kept: the rest is compiled as without the cache)
      if cc.over(build, #code) then build, fresh = nil, nil end end
    return true, code, text, a, w
  end
  -- the next unit: a kept one while the stamps agree; past the first that does not (or the end of a run that
  -- stopped early), the units before are parsed again as they were and the text is compiled from there
  local k = 0
  local function nextu()
    if list then
      k = k + 1
      local u = list.u[k]
      local bad
      -- (a kept unit whose Lua does not load, a damaged entry, is passed over as one of another stamp is: the
      -- text is compiled afresh from there and the entry made again)
      if u and u.s == ccstamp(S) and not u.e and not u.f then local f = load(u.c, "=" .. (name or "script"), "t", R.genv) if f then u.f, u.w = f() else bad = true end end
      if u and not bad and u.s == ccstamp(S) then
        build[#build + 1] = u
        if u.e then return false, u.e end
        return true, u.c, u.x, u.f, u.w
      end
      if not u and list.done then return true, nil end
      for i = 1, k - 1 do
        local v = list.u[i] rp = v X.ccnomb = sub(v.s, 4, 4) == "n"
        local okc, _, text = pcall(nx)
        rp = nil X.ccnomb = nil
        if not okc or text ~= v.x then error("compile cache: " .. tostring(name) .. ": the text parsed differently", 0) end
      end
      list = nil
    end
    return live()
  end
  local function run()
  ::restart::
  local ok ok, nx = pcall(fe.units, src, opts)
  if not ok then error(nx, 0) end
  while true do
    local okc, code, text, fn, wf = nextu()
    if not okc then
      -- Ctrl-C while a line is typed: it is dropped, with what was read of the command, and a fresh prompt follows
      -- (the lines read of the command are kept in the history, as bash's)
      -- (an INT trap runs, as for the signal readline takes: $? 130 in it and after)
      if inter and type(code) == "table" and code.k == "sig" and code.n == 2 then if not code.typed then vp.write(2, "\n") end S.st = 130 src = "" X.histadd(S)
        if code.typed and S.traps[2] and S.traps[2] ~= "" then local q = S.trapq or {} q[#q + 1] = 2 S.trapq = q R.runtraps(S) end goto restart end
      if type(code) == "table" and code.k == "syntax" and inter then
        X.histadd(S)
        vp.write(2, X.prefix(S) .. tostring(code.m) .. "\n") S.st = 2 src = "" goto restart
      end
      if type(code) == "table" and code.k == "syntax" and S.inter and S.cname and not sourced and name ~= "eval" then
        vp.write(2, X.prefix(S) .. tostring(code.m) .. "\n")
        R.throw("exit", 2)
      end
      if type(code) == "table" and code.k == "syntax" then
        if code.warn then for _, x in ipairs(code.warn) do X.pwarn(S, x.line or 0, x.m) end end
        synerr((S.inter and sourced and X.prefix(S) or "") .. (name or S.arg0) .. ((S.cname and not sourced) and ": -c" or "") .. ": line " .. (code.line or 0) .. ": ", code, code.src or src, 1, S)
        if code.csx and S.cname and not S.inter then R.throw("exit", 127) end
        -- (not through command; an unended quoted text, `` or $(( ) is no reason, an unended $( ), ${ } or name=( ) is)
        local qe = code.qeof or match(tostring(code.m), "while looking for matching `[\"'`]'$")
        if sourced and S.opts.posix and not S.inter and not qe and (S.incmd or 0) == 0 then R.throw("exit", code.arreof and (S.cname and 127 or 1) or 2) end
        -- the source command fails; the shell goes on (an unended name=( list: 1, bash)
        if sourced then error({k = "ret", n = code.arreof and 1 or 2}, 0) end
        -- (an unended quoted text at the end: the last command's failure stands, bash)
        if qe and not code.arreof and (S.st or 0) ~= 0 then R.throw("exit", S.st) end
        R.throw("exit", code.arreof and 1 or 2)
      end
      error(code, 0)
    end
    if not code then if notify and S.jobs then S.frameline = (S.frameline or 0) + 1 X.bgnote(S) end break end
    if inter then X.histadd(S) S.cmdno = (S.cmdno or 1) + 1 R.jobwarnstep(S)
    elseif not sourced and name ~= "eval" and not S.cname then S.cmdno = (S.cmdno or 1) + 1 end -- (\# counts the commands a script read, from 2; -c: 1)
    -- set -o history in a script: what the shell reads is kept as it is (no HISTCONTROL or HISTIGNORE)
    if not inter and not sourced and name ~= "eval" then S.histline = nil end
    if not inter and S.opts.history and not sourced and name ~= "eval" and text then
      local ls = {} for l in string.gmatch(text, "[^\n]*\n?") do if l ~= "" and (#ls > 0 or find(l, "%S")) then ls[#ls + 1] = l end end
      local e = #ls > 0 and X.histjoin(ls) if e and find(e, "%S") then S.histline = X.histpush(S, e) end
    end
    if not fn then vp.write(2, (name or "bash") .. ": unsupported: " .. wf .. "\n") R.throw("exit", 2) end
    if S.opts.verbose and text then vp.write(2, (sub(text, -1) == "\n" or text == "") and text or text .. "\n") end -- set -v: the text as it is read
    -- -n: parse to the end, run nothing (warnings said)
    if S.opts.noexec then if wf then wf(S) end goto nextunit end
    ran = true
    do local okr, er = pcall(fn, S)
    if not okr then
      if type(er) == "table" and er.k == "abort" then
        if er.top and not S.inter and (sourced or name == "eval") then error(er, 0) end
        if er.top and not S.inter and S.cname then R.throw("exit", 1) end
        S.st = er.n or 1
        -- (posix mode: an expansion error ends the shell; an arithmetic one in a subscript or an integer assignment not)
        if S.opts.posix and not S.inter and not er.soft and not er.top then R.throw("exit", S.cname and 127 or S.st) end
        -- (set -e: not after an arithmetic error, which bash takes back to the top without a status to look at)
        if S.opts.errexit and S.noerr == 0 and not er.arith and not er.noee then R.throw("exit", S.st) end
      elseif S.inter and type(er) == "table" and er.k == "exit" and er.err then S.st = er.n or 1
      elseif inter and type(er) == "table" and er.k == "sig" and er.n == 2 then S.st = 130 vp.write(2, "\n") -- (the command is cancelled)
      else error(er, 0) end
    end end
    -- set -t: the shell ends after the command it read (the one that set it too); not under -c
    if S.opts.onecmd and not sourced and name ~= "eval" and not S.cname then R.throw("exit", S.st) end
    ::nextunit::
  end
  S.frameline = ofl
  if not ran then S.st = 0 end
  return S.st
  end
  if not cc then return run() end
  -- however the file ends (exit, return, an error), what was compiled is kept
  local okr, r = pcall(run)
  if fresh then cc.put(key, name, {done = done, u = build}) end
  if not okr then error(r, 0) end
  return r
end

-- startup ------------------------------------------------------------------------------------
-- functions exported by a parent bash: BASH_FUNC_name%%=() { body }; read once the options are set (extglob, -p:
-- none imported, bash)
-- the environment's SHELLOPTS and BASHOPTS: they turn on what they name, over the command line's options; not
-- under -p (bash)
local function importopts(S)
  local oe = S.optenv S.optenv = nil
  if not oe or S.opts.privileged then return end
  for _, n in ipairs({"SHELLOPTS", "BASHOPTS"}) do local v = oe[n]
    if v then for o in (v .. ":"):gmatch("([^:]*):") do if o ~= "" then
      if n == "BASHOPTS" then if X.SHOPTSET[o] and o ~= "login_shell" then S.shopt[o] = true end -- (that one is the shell's to say)
      elseif not X.setopt(S, o, true) then vp.write(2, (S.arg0 or "bash") .. ": line 0: " .. o .. ": invalid option name\n") end end end end end
end
function X.importfns(S)
  importopts(S)
  if S.opts.privileged then S.fenv = nil end
  -- (zsh takes in no functions: the variables pass on to children as they came)
  if S.fenv and not S.zsh then
    local fe = S.fenv S.fenv = nil
    for n, b in pairs(fe) do
      -- only a text whose first command is exactly a definition of that function is imported, and only that
      -- command is run; anything else is refused with bash's messages (never run: it would be a command)
      local def = match(b, "^%(%) ") and match(n, "^[^%s/$`'\"]+$") and X.onefunc(n, n .. " " .. b, S.shopt.extglob)
      if not match(b, "^%(%) ") then -- not a function's value: an ordinary variable for bash, here none
      elseif not def then
        vp.write(2, S.arg0 .. ": warning: " .. n .. ": ignoring function definition attempt\n")
        vp.write(2, S.arg0 .. ": error importing function definition for `" .. n .. "'\n")
      else
        local ok = pcall(X.eval, S, def, "import", 1)
        if ok and S.funcs[n] then S.fexp = S.fexp or {} S.fexp[n] = true
          S.fsrc = S.fsrc or {} S.fsrc[n] = "environment" S.fline = S.fline or {} S.fline[n] = 0 if S.fbline then S.fbline[n] = nil end end -- (bash: its source and line)
      end
    end
    S.st = 0
  end
end
function X.init(S)
  if not X.ctype then X.ctype = vp.ctype() end
  if not vp.libembedded() and os.getenv("DSH_BTRACE") and not X.tracef then X.tracef = io.open(os.getenv("DSH_BTRACE"), "a") end
  S.bash = true S.dialect = "bash"
  -- (its working directory by the name an inherited PWD gives it)
  R.bashpwd(S)
  S.shopt = S.shopt or {extquote = true, globskipdots = true, sourcepath = true, cmdhist = true, complete_fullquote = true, force_fignore = true,
    globasciiranges = true, hostcomplete = true, interactive_comments = true, patsub_replacement = true, progcomp = true,
    promptvars = true, checkwinsize = true, extglob = false}
  S.t0 = vp.now()
  local function setv(n, v, ro) if not S.vars[n] then S.vars[n] = {v = v, ro = ro} end end
  -- (exported still when they came so, bash)
  S.vars.BASH_VERSION = {v = "5.3.0(1)-release", x = S.vars.BASH_VERSION and S.vars.BASH_VERSION.x or nil}
  S.vars.BASH = {v = R.which(S, "bash") or "/bin/bash", x = S.vars.BASH and S.vars.BASH.x or nil}
  setv("OSTYPE", "linux-gnu") setv("HOSTTYPE", "x86_64") setv("MACHTYPE", "x86_64-pc-linux-gnu")
  setv("PS4", "+ ")
  -- (OPTIND and OPTERR start at 1 whatever the environment gave, an export kept, bash)
  for _, n in ipairs({"OPTIND", "OPTERR"}) do local r = S.vars[n] if r then r.v = "1" else S.vars[n] = {v = "1"} end end
  setv("PATH", "/usr/local/bin:/usr/bin:/bin:.")
  setv("IFS", " \t\n")
  setv("COMP_WORDBREAKS", X.WORDBREAKS)
  setv("TERM", "dumb")
  -- (exported, without a value until a cd; one inherited is kept only when it names a directory)
  do local o = S.vars.OLDPWD
    if o and o.v ~= nil and not o.a and not o.h then local st = vp.stat(tostring(o.v)) if not (st and st.type == "d") then o.v = nil end end
    if not o then S.vars.OLDPWD = {x = true} end end
  local f = R.rawopen("/proc/sys/kernel/hostname") if f then setv("HOSTNAME", (f:read("l") or "localhost")) f:close() end
  local u = R.rawopen("/proc/self/status")
  if u then local t = u:read("a") u:close() local uid, euid = match(t, "Uid:%s*(%d+)%s+(%d+)") if uid then setv("UID", uid, true) setv("EUID", euid, true) end
    local pp = S.ppid or match(t, "PPid:%s*(%d+)") if pp then S.vars.PPID = {v = pp, ro = true} end
    -- SHELL: the user's login shell from the password file
    if uid and not S.vars.SHELL then local sh = "/bin/sh" local pw = io.open("/etc/passwd")
      if pw then for l in pw:lines() do local u, s = match(l, "^[^:]*:[^:]*:(%d+):[^:]*:[^:]*:[^:]*:([^:]*)$") if u == uid then if s ~= "" then sh = s end break end end pw:close() end
      setv("SHELL", sh) end end
  S.vars.SHLVL = {v = R.shlvl(S.vars.SHLVL and S.vars.SHLVL.v, 1, function(m) vp.write(2, match(S.arg0 or "bash", "[^/]*$") .. ": " .. m .. "\n") end), x = true}
  S.vars.OPTIND = S.vars.OPTIND or {v = "1"} S.vars.OPTIND.i = true
  for _, n in ipairs({"SHELLOPTS", "BASHOPTS"}) do local r = S.vars[n]
    -- (applied once the command line's options are: X.importfns)
    if r and r.x and r.v ~= nil then S.vars[n] = nil S.optenv = S.optenv or {} S.optenv[n] = tostring(r.v)
      S.dynx = S.dynx or {} S.dynx[n] = true end end
  -- (the environment's value of one the shell keeps itself is dropped, the export kept, bash)
  for _, n in ipairs({"BASH_SUBSHELL", "BASHPID", "LINENO", "HISTCMD", "EPOCHSECONDS", "EPOCHREALTIME", "SRANDOM", "BASH_COMMAND"}) do
    local r = S.vars[n] if r and r.x then S.vars[n] = nil S.dynx = S.dynx or {} S.dynx[n] = true end end
  -- (BASH_ARGV0 from the environment: $0, unless the command line names one; X.args)
  do local r = S.vars.BASH_ARGV0 if r and r.x and r.v ~= nil then S.envargv0 = tostring(r.v) S.vars.BASH_ARGV0 = nil end end -- (not passed on)
  S.nost = true -- (no command has completed yet: PIPESTATUS is empty)
  for _, n in ipairs({"UID", "EUID", "PPID"}) do if S.vars[n] then S.vars[n].i = true end end -- (bash: -ir)
  if S.vars._ then S.lastarg = S.vars._.v S.inhunder = S.vars._.v S.vars._ = nil end

end

-- eg: extglob on (extended patterns read)
function X.onefunc(n, src, eg)
  -- like bash: the first complete command alone (what follows on later lines is not looked at)
  local P
  local ok, l = pcall(function() P = R.frontend("bash").parse.new(src, {line = 1, extglob = function() return eg end}) return P.one() end)
  if not ok or type(l) ~= "table" or #l ~= 1 then return nil end
  local it = l[1]
  while type(it) == "table" and it.t == "pipe" and #it.s == 1 and not it.neg and not it.time do it = it.s[1] end
  if type(it) ~= "table" or it.t ~= "func" or it.n ~= n then return nil end
  -- the text of that command alone, from the parser's own text (backslash-newlines are spliced out of it as it
  -- reads, so its offsets do not fit the original)
  return sub(P.src or src, 1, P.i - 1)
end
-- zsh (rt/zsh.lua): generated zsh code reaches it as R.bx.Z, loaded on first use; its builtins as X.ZB
X.Z = setmetatable({}, {__index = function(t, k) local m = R.need("zsh") setmetatable(t, {__index = m}) return m[k] end})
X.ZB = setmetatable({}, {__index = function(t, k) local m = R.need("zsh") setmetatable(t, {__index = m.B}) return m.B[k] end})
-- R.bx proxies the shared ABI: generated code reaches the bash runtime as R.bx
return X

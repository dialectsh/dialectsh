-- SPDX-License-Identifier: MIT
-- rt/zsh_opts.lua: the zsh dialect's messages, options and emulation (setopt, emulate, sticky functions, traps)
-- and its start-up, for lib/rt/zsh.lua. Its table J also carries the internals that zsh.lua shares with its other
-- parts (zsh_glob, zsh_b). MIT
local R, vp = R, vp
local J = {}
local X = R.need("bash")
R.need("bash_b")
local Z = {}
local B = {}
Z.B = B
local BB = X.BB
local concat, sort, unpack = table.concat, table.sort, table.unpack
local sub, find, match, gsub, byte, char, format, rep = string.sub, string.find, string.match, string.gsub, string.byte, string.char, string.format, string.rep
local tointeger = math.tointeger

-- messages --------------------------------------------------------------------------------------------------
local function say(S, m) vp.write(2, X.prefix(S) .. m .. "\n") end
Z.say = say
local function abort(S, m, st) say(S, m) error({k = "abort", n = st or 1}, 0) end
-- the way out a refusal names: interactive zsh (line editor, completion, prompts, history) belongs under a test of
-- -o interactive, which is false in script mode; floating point goes to awk; the rest to real zsh
local INTER = {"^zle", "^bindkey", "^comp", "^bashcompinit", "^zstyle", "^vared", "^sched", "^fc", "^history", "^r$",
  "^promptinit", "^prompt$", "^add%-zsh%-hook", "^add%-zle", "^echot", "^ttyctl", "^zcurses", "line editor",
  "completion", "zle"}
local function wayout(what)
  for _, p in ipairs(INTER) do
    if find(what, p) then return "dialectsh runs zsh scripts, not interactive zsh: put interactive setup under if [[ -o interactive ]]; then ... fi" end
  end
  if find(what, "float") then return "arithmetic in dialectsh's zsh is integer only: compute with awk, or run the script with zsh" end
  return "write it another way, or run the script with zsh"
end
Z.wayout = wayout
-- a feature dsh does not have: told where and what to do, never guessed at
local function refuse(S, what)
  vp.write(2, X.prefix(S) .. what .. ": not supported in zsh script mode (" .. wayout(what) .. ")\n")
  error({k = "exit", n = 1, err = true}, 0)
end
Z.refuse = refuse

function Z.callerror(S, msg, fallback, builtin)
  local frame = S.fstack and S.fstack[#S.fstack]
  local name, line = fallback, S.line or 0
  if frame and frame.fn and S.frameline then
    name, line = frame.name, line - S.frameline
  end
  if not name then return say(S, msg) end
  if builtin then name = name .. ":" .. builtin end
  vp.write(2, name .. (line > 0 and ":" .. line or "") .. ": " .. msg .. "\n")
end

function Z.opterror(S, flag, missing)
  local msg = missing and "argument expected after " .. flag .. " option" or "bad option: " .. flag
  Z.callerror(S, msg)
end

-- Justification applies on expansion. Keep the unpadded scalar for arithmetic and typeset.
function Z.render(S, r)
  local v, width = r.v, r.zwidth
  if r.i and r.zbase and r.zbase ~= 10 then
    v = X.zbasefmt(S, tonumber(v) or 0, r.zbase)
  end
  if not width then return v end
  if r.zleft then
    v = gsub(v, r.zzero and "^0+" or "^[ \t]+", "")
  end
  local chars = X.chars(S, v)
  local pad = width - #chars
  if pad <= 0 then
    local start = r.zleft and 1 or 1 - pad
    return concat(chars, "", start, start + width - 1)
  end
  if r.zleft then return v .. rep(" ", pad) end
  if r.zzero then
    local prefix = match(v, (r.i or r.F or r.E) and "^([+-]?)%d" or "^([ \t]*)%d")
    if r.i and r.zbase then prefix = match(v, "^-?%d+#") or match(v, "^-?0[xX]") or prefix end
    if prefix then return prefix .. rep("0", pad) .. sub(v, #prefix + 1) end
  end
  return rep(" ", pad) .. v
end

-- options ---------------------------------------------------------------------------------------------------
-- zsh's names, lower case without underscores; the defaults of zsh mode (emulate zsh, not interactive)
local ZDEF = {clobber = true, notify = true, histsavebycopy = true, aliases = true, nomatch = true, bareglobqual = true, shortloops = true, functionargzero = true, multifuncdef = true,
  globalexport = true, equals = true, glob = true, evallineno = true, flowcontrol = true, hashcmds = true, hashdirs = true,
  hashlistall = true, badpattern = true, bgnice = true, checkjobs = true, checkrunningjobs = true, autoremoveslash = true,
  autoparamslash = true, autolist = true, automenu = true, alwayslastprompt = true, listambiguous = true, listbeep = true,
  listtypes = true, beep = true, histbeep = true, hup = true, multibyte = true, multios = true, promptpercent = true,
  promptcr = true, promptsp = true, rcs = true, globalrcs = true, unset = true, exec = true, caseglob = true, casematch = true,
  appendhistory = true, autoparamkeys = true, debugbeforecmd = true, banghist = true, shinstdin = true}
local ALL = {}
for n in ("aliases aliasfuncdef allexport alwaystoend autocd autocontinue autonamedirs autopushd autoresume bareglobqual bashautolist " ..
  "bashrematch braceccl bsdecho cbases cdablevars cdsilent chasedots chaselinks clobber clobberempty combiningchars " ..
  "completealiases completeinword continueonerror correct correctall cprecedences cshjunkiehistory cshjunkieloops " ..
  "cshjunkiequotes cshnullcmd cshnullglob dvorak emacs errexit errreturn extendedglob extendedhistory forcefloat globassign " ..
  "globcomplete globdots globstarshort globsubst histallowclobber histexpiredupsfirst histfcntllock histfindnodups " ..
  "histignorealldups histignoredups histignorespace histlexwords histnofunctions histnostore histreduceblanks " ..
  "histsavebycopy histsavenodups histsubstpattern histverify ignorebraces ignoreclosebraces ignoreeof incappendhistory " ..
  "incappendhistorytime interactive interactivecomments ksharrays kshautoload kshglob kshoptionprint kshtypeset " ..
  "kshzerosubscript listpacked listrowsfirst localloops localoptions localpatterns localtraps login longlistjobs " ..
  "magicequalsubst mailwarning markdirs menucomplete monitor nullglob numericglobsort octalzeroes overstrike pathdirs " ..
  "pathscript pipefail posixaliases posixargzero posixbuiltins posixcd posixidentifiers posixjobs posixstrings " ..
  "posixtraps printeightbit printexitvalue privileged promptbang promptsubst pushdignoredups pushdminus pushdsilent " ..
  "pushdtohome rcexpandparam rcquotes recexact rematchpcre restricted rmstarsilent rmstarwait sharehistory shfileexpansion " ..
  "shglob shnullcmd shoptionletters shortrepeat shwordsplit singlecommand singlelinezle sourcetrace sunkeyboardhack transientrprompt " ..
  "trapsasync typesetsilent typesettounset verbose vi warncreateglobal warnnestedvar xtrace zle notify"):gmatch("%S+") do ALL[n] = true end
for n in pairs(ZDEF) do ALL[n] = true end
-- the zsh options the bash runtime keeps itself: set -e, -u, -x, -v, -n, -f, pipefail, allexport, noclobber
local TOBASH = {errexit = "errexit", xtrace = "xtrace", verbose = "verbose", allexport = "allexport", pipefail = "pipefail"}
-- zsh's other names for some options (for sh and ksh): the option each names, and whether it is the inverse
local OPTALIAS = {braceexpand = {"ignorebraces", true}, dotglob = {"globdots"}, hashall = {"hashcmds"},
  histappend = {"appendhistory"}, histexpand = {"banghist"}, log = {"histnofunctions", true},
  mailwarn = {"mailwarning"}, physical = {"chaselinks"}, promptvars = {"promptsubst"}, trackall = {"hashcmds"}}
local function optname(n)
  n = gsub(n:lower(), "[_%-]", "")
  if ALL[n] then return n, true end
  if sub(n, 1, 2) == "no" and ALL[sub(n, 3)] then return sub(n, 3), false end
  local on = true
  if not OPTALIAS[n] and sub(n, 1, 2) == "no" then n, on = sub(n, 3), false end
  local a = OPTALIAS[n]
  if a and ALL[a[1]] then return a[1], on ~= (a[2] or false) end
  return nil
end
-- whether option n (a canonical name) is on
local function opt(S, n)
  if n == "typesetbuiltin" then return S.ztypesetbuiltin end
  if n == "preexechook" then return S.funcs.preexec or S.vars.preexec_functions or S.zauto and S.zauto.preexec end
  local o = S.zo
  if n == "errexit" or n == "xtrace" or n == "verbose" or n == "allexport" then return S.opts[n] and true or false end
  if n == "pipefail" then return S.opts.pipefail and true or false end
  if n == "unset" then return not S.opts.nounset end
  if n == "glob" then return not S.opts.noglob end
  if n == "exec" then return not S.opts.noexec end
  if n == "clobber" then return not S.opts.noclobber end
  local v = o and o[n] if v == nil then v = ZDEF[n] or false end
  return v
end
Z.opt = opt

-- A multibyte letter can start or continue a native zsh parameter. Use the
-- same locale character classification as the pattern matcher.
function Z.name(s, i)
  i = i or 1
  local start = i
  local ascii = s:match("^[%a_][%w_]*", i)
  i = i + (ascii and #ascii or 0)
  while (s:byte(i) or 0) >= 128 do
    local c = s:match("^" .. utf8.charpattern, i)
    if not c or not utf8.len(c) or X.nombnow() or not vp.fnmatch("[[:alnum:]]", c, "") then break end
    i = i + #c
    i = i + #s:match("^[%w_]*", i)
  end
  if i > start then return s:sub(start, i - 1) end
end
function Z.equals(S, word, arg, expanded)
  if arg and not opt(S, "magicequalsubst") then return word end
  if not opt(S, "equals") or word == "=" then return word end
  -- SH_FILE_EXPANSION checks the command before parameter substitution.
  -- An expanded command name is therefore not eligible for lookup.
  if expanded and opt(S, "shfileexpansion") then
    if opt(S, "nomatch") then abort(S, sub(word, 2) .. " not found") end
    return word
  end
  local name = sub(word, 2)
  local file = R.which(S, name)
  if file then return file end
  if opt(S, "nomatch") then abort(S, name .. " not found") end
  return word
end
-- [[ -o name ]]: an option by any spelling, no... too
function Z.optis(S, name)
  local n, pos = optname(name)
  if not n then
    if S.incond and not opt(S, "posixbuiltins") then
      say(S, "no such option: " .. name)
      S.clast = 3
    end
    return false
  end
  local v = opt(S, n)
  if pos then return v end
  return not v
end
-- interactive features: refused when turned on
local NOSET = {zle = true, interactive = true, restricted = true, promptsubst = false, correct = true, correctall = true,
  cshjunkieloops = false, rematchpcre = true}
-- options that change what a script does and are not implemented: refused when set away from zsh's default
-- (the interactive ones, history, completion, prompts and the line editor, are accepted: a script does not see them)
local NOTDONE = {}
for n in ("chasedots cshjunkieloops cshjunkiequotes " ..
  "pathscript posixargzero " ..
  "posixcd posixtraps shoptionletters " ..
  "continueonerror evallineno " ..
  "multifuncdef posixjobs privileged singlecommand sourcetrace trapsasync"):gmatch("%S+") do NOTDONE[n] = true end
local function setopt(S, n, on)
  S.zo = S.zo or {}
  if on and NOSET[n] then refuse(S, "setopt " .. n) end
  if NOTDONE[n] and (on and true or false) ~= (ZDEF[n] or false) then refuse(S, (on and "setopt " or "unsetopt ") .. n) end
  if n == "errexit" or n == "xtrace" or n == "verbose" or n == "allexport" or n == "pipefail" then S.opts[n] = on or nil return end
  if n == "unset" then S.opts.nounset = (not on) or nil return end
  if n == "chaselinks" then S.opts.physical = on or nil end
  if n == "glob" then S.opts.noglob = (not on) or nil return end
  if n == "exec" then S.opts.noexec = (not on) or nil X.dbgsync(S) return end
  if n == "clobber" then S.opts.noclobber = (not on) or nil return end
  if n == "globdots" then S.shopt.dotglob = on end
  if n == "bsdecho" then S.shopt.xpg_echo = not on end
  if n == "nocasematch" then S.shopt.nocasematch = on end
  if n == "casematch" then S.shopt.nocasematch = not on end
  if n == "caseglob" then S.shopt.nocaseglob = not on end
  S.zo[n] = on
end
Z.setopt = setopt
-- every option zsh's emulate resets (its OPT_EMULATE ones), in all three stores: S.zo, and the S.opts and S.shopt
-- fields the bash runtime keeps; xtrace, verbose and noexec are not among them, as in zsh
local function emulate(S, how, reset)
  S.zdisabled = nil
  S.zmode = how == "bash" and "sh" or how
  S.shopt.lastpipe = S.zmode ~= "sh"
  local old = S.zo
  S.zo = {}
  if not reset then
    for _, key in ipairs{"banghist", "interactivecomments", "promptpercent", "promptsubst", "notify"} do
      S.zo[key] = old[key]
    end
  elseif S.zmode ~= "zsh" then
    S.zo.banghist = false
    S.zo.interactivecomments = true
    S.zo.promptpercent = false
    S.zo.promptsubst = true
    S.zo.notify = false
  end
  for _, k in ipairs{"physical", "nounset", "noglob", "errexit", "pipefail", "noclobber", "allexport"} do S.opts[k] = nil end
  S.shopt.dotglob = false S.shopt.nocaseglob = false S.shopt.nocasematch = false
  if how == "sh" or how == "ksh" or how == "bash" then
    S.zo.typesetsilent = true
    S.zo.shortloops = false
    for _, n in ipairs{"shwordsplit", "shglob", "globsubst", "ksharrays", "posixbuiltins", "nomatch", "bareglobqual",
        "functionargzero", "kshzerosubscript", "shnullcmd", "posixstrings", "posixidentifiers", "bsdecho",
        "shoptionletters"} do
      S.zo[n] = (n ~= "nomatch" and n ~= "bareglobqual" and n ~= "functionargzero") end
    if how == "sh" then S.zo.kshzerosubscript = false end
  end
  S.shopt.xpg_echo = not opt(S, "bsdecho")
  X.dbgsync(S)
end
-- (the options the bash runtime keeps, in S.opts and S.shopt, go with zsh's own)
local OPTKEYS = {"physical", "errexit", "xtrace", "verbose", "allexport", "pipefail", "nounset", "noglob", "noexec", "noclobber"}
local SHOPTKEYS = {"dotglob", "nocasematch", "xpg_echo", "nocaseglob", "lastpipe"}
local function snapshot(S) local o = {} for k, v in pairs(S.zo or {}) do o[k] = v end
  local so, sh = {}, {}
  for i, k in ipairs(OPTKEYS) do so[i] = S.opts[k] end
  for i, k in ipairs(SHOPTKEYS) do sh[i] = S.shopt[k] end
  return {zo = o, opts = so, shopt = sh, mode = S.zmode, disabled = S.zdisabled} end
local function restore(S, s) S.zo = s.zo
  S.zmode = s.mode
  S.zdisabled = s.disabled
  for i, k in ipairs(OPTKEYS) do S.opts[k] = s.opts[i] end
  for i, k in ipairs(SHOPTKEYS) do S.shopt[k] = s.shopt[i] end
  X.dbgsync(S) end
-- sticky emulation: emulate MODE [-o opt]... -c '...' makes {how = MODE, sets = {{name, on}...}} the one in effect
-- (S.zsticky) while it runs; a function defined or marked for autoload then keeps it (S.zfemu[name]), and a call of
-- it from where another one (or none) is in effect sets that mode and those options, and puts the caller's back
local function stickyset(S, st)
  emulate(S, st.how, st.reset)
  for _, o in ipairs(st.sets) do setopt(S, o[1], o[2]) end
end
local function stickysame(a, b)
  if a == b then return true end
  if not a or not b or a.how ~= b.how or a.reset ~= b.reset or #a.sets ~= #b.sets then return false end
  for k, o in ipairs(a.sets) do if o[1] ~= b.sets[k][1] or o[2] ~= b.sets[k][2] then return false end end
  return true
end
-- Only script assignments warn. A declaration and a temporary command
-- environment explicitly choose their scope and do not pass through here.
function Z.warnvar(S, n, kind, createonly)
  if not (S.zo.warncreateglobal or S.zo.warnnestedvar or S.zfwarn) then return end
  local fr = S.frames[#S.frames]
  local called = S.fstack and S.fstack[#S.fstack]
  if not (fr and called and called.fn) or fr[n] ~= nil then return end
  local what
  if S.vars[n] then
    if createonly or not (S.zo.warnnestedvar or S.zfwarn and S.zfwarn[called.name]) then return end
    what = "set in enclosing scope"
  else
    if not S.zo.warncreateglobal or Z.TIED[n] or not match(n, "^[%a_][%w_]*$") then return end
    what = "created globally"
  end
  local line = (S.line or 0) - (S.frameline or 0)
  local prefix = called.name .. (line > 0 and ":" .. line or "") .. ": "
  vp.write(2, prefix .. kind .. " parameter " .. n .. " " .. what .. " in function " .. called.name .. "\n")
end

-- (X.defun: a definition keeps the sticky emulation in effect, or none)
function Z.fdef(S, name, trace)
  if trace then
    S.ztrace = S.ztrace or {}
    S.ztrace[name] = {T = true}
  end
  if S.zfwarn then S.zfwarn[name] = nil end
  if S.zsticky then S.zfemu = S.zfemu or {} S.zfemu[name] = S.zsticky
  elseif S.zfemu then S.zfemu[name] = nil end
end
-- a function's start and end (X.callfn): LOCAL_OPTIONS, set in it (or by emulate -L), puts the options back
local bbtrap
function Z.fenter(S, name)
  S.zfopt = S.zfopt or {} local d = #S.zfopt + 1
  local f = {snap = snapshot(S), errbase = S.zerrbase}
  S.zfopt[d] = f
  S.zerrbase = S.noerr
  local st = name and S.zfemu and S.zfemu[name]
  if st and not stickysame(st, S.zsticky) then
    f.loc, f.stk, f.ostk = true, true, S.zsticky
    S.zsticky = st
    stickyset(S, st)
  end
  if not opt(S, "posixbuiltins") then
    local frame = S.frames[#S.frames]
    frame.OPTIND = S.vars.OPTIND or false
    S.vars.OPTIND = {v = "1", i = true, zimplicit = true}
  end
  -- -t propagates to callees. -T follows anonymous blocks only.
  local parent = S.zfopt[d - 1]
  local traced = S.ztrace and S.ztrace[name]
  local inherited = parent and parent.localtrace
  if inherited or traced then
    f.trace = true
    f.oldtrace = S.opts.xtrace
    f.localtrace = traced and traced.T and (not f.oldtrace or inherited) or not traced and inherited and name == "(anon)"
    S.opts.xtrace = traced and true or f.localtrace or nil
  end
  f.arg0 = S.zarg0
  if opt(S, "functionargzero") then
    S.zarg0 = {S.fstack[#S.fstack], name}
  elseif f.arg0 then
    S.zarg0 = {S.fstack[#S.fstack], f.arg0[2]}
  end
  return d
end
-- (a trap that had none: what LOCAL_TRAPS puts back is "-")
local NOTRAP = {}
local functionFields = {"funcs", "ftext", "fetext", "fsrc", "fline", "fbline", "zfemu", "zauto", "zfwarn", "zinit", "ztrace"}
function Z.definition(S, name)
  local def = {}
  for _, key in ipairs(functionFields) do
    if S[key] then def[key] = S[key][name] end
  end
  return def
end
function Z.install(S, name, def)
  for _, key in ipairs(functionFields) do
    if S[key] then S[key][name] = def[key] end
  end
end
-- returns the EXIT trap the function set, which X.callfn runs once the function's frame is gone
function Z.fleave(S, d)
  local f = S.zfopt and S.zfopt[d]
  if not f then return end
  for k = #S.zfopt, d, -1 do S.zfopt[k] = nil end
  S.zerrbase = f.errbase
  S.zarg0 = f.arg0
  if f.stk then S.zsticky = f.ostk end
  -- (LOCAL_TRAPS: each trap changed while it was set comes back as it was)
  if f.saved then
    bbtrap = bbtrap or BB.trap or R.builtin.trap
    for k, v in pairs(f.saved) do bbtrap(S, {"trap", v == NOTRAP and "-" or v, tostring(k)}) end
  end
  for n, def in pairs(f.tfns or {}) do Z.install(S, n, def) end
  if f.oldexit and type(f.exit) ~= "table" then Z.install(S, "TRAPEXIT", f.oldexit) end
  if not (f.stk or opt(S, "localpatterns")) then f.snap.disabled = S.zdisabled end
  if f.loc or opt(S, "localoptions") then restore(S, f.snap)
  else S.zdisabled = f.snap.disabled end
  if f.trace then S.opts.xtrace = f.oldtrace end
  return f.exit
end
-- (trap ... EXIT set in a function runs when it has returned: its status in $?, the caller's variables;
-- return there gives the function's status)
function Z.fexit(S, text, st)
  if st then S.st = st end
  local sv = S.st
  S.depth = S.depth + 1
  local saved = type(text) == "table" and text.old
  local ok, e = pcall(R.eval, S, saved and text.text or text, nil, "trap", S.line)
  if saved then Z.install(S, "TRAPEXIT", saved) end
  S.depth = S.depth - 1
  S.st = sv
  if ok then return nil end
  if type(e) == "table" and e.k == "ret" and S.depth == 0 then return e.n end
  error(e, 0)
end
-- a change to the traps; under LOCAL_TRAPS in a function, what each trap was is kept for its return
local function trapchange(S, run)
  local fr = (S.depth or 0) > 0 and opt(S, "localtraps") and S.zfopt and S.zfopt[#S.zfopt]
  if not fr then return run() end
  local old = {} for k, v in pairs(S.traps or {}) do old[k] = v end
  local r = run()
  local sv = fr.saved or {}
  fr.saved = sv
  for k, v in pairs(S.traps or {}) do if old[k] ~= v and sv[k] == nil then sv[k] = old[k] or NOTRAP end end
  for k, v in pairs(old) do if (S.traps or {})[k] == nil and sv[k] == nil then sv[k] = v end end
  return r
end
-- trap: ZERR is ERR; EXIT set inside a function belongs to that function
local ZSIG = {ZERR = "ERR", SIGZERR = "ERR", DEBUG = "DEBUG"}
local SIGNAME = {"HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "BUS", "FPE", "KILL", "USR1", "SEGV", "USR2", "PIPE", "ALRM",
  "TERM", "STKFLT", "CHLD", "CONT", "STOP", "TSTP", "TTIN", "TTOU", "URG", "XCPU", "XFSZ", "VTALRM", "PROF", "WINCH", "POLL",
  "PWR", "SYS"}
local SIGORDER = {[0] = 0, ERR = 99, DEBUG = 100}
B.trap = function(S, a)
  bbtrap = bbtrap or BB.trap or R.builtin.trap
  -- (the listing: zsh's names, INT and ZERR, in signal order)
  if not a[2] or a[2] == "--" and not a[3] then
    local ks = {} for k, v in pairs(S.traps or {}) do if v ~= nil then ks[#ks + 1] = k end end
    table.sort(ks, function(x, y) return (SIGORDER[x] or tonumber(x) or 98) < (SIGORDER[y] or tonumber(y) or 98) end)
    for _, k in ipairs(ks) do
      local nm = k == 0 and "EXIT" or k == "ERR" and "ZERR" or SIGNAME[tonumber(k) or 0] or tostring(k)
      local name = "TRAP" .. nm
      local body = S.traps[k] == name .. ' "$@"' and Z.functiontext(S, name)
      if body then
        vp.write(1, name .. " () {\n" .. body .. "\n}\n")
      else
        local qv = "'" .. gsub(S.traps[k], "'", "'\\''") .. "'" if sub(qv, -4) == "\\'''" then qv = sub(qv, 1, -3) end
        if match(S.traps[k], "^[%w_./-]+$") then qv = S.traps[k] end
        vp.write(1, "trap -- " .. qv .. " " .. nm .. "\n")
      end
    end
    return 0
  end
  if a[2] == "-" and not a[3] then
    local reset = {"trap", "-"}
    for k in pairs(S.traps or {}) do reset[#reset + 1] = tostring(k) end
    if not reset[3] then return 0 end
    a = reset
  end
  local b = {}
  for k, x in ipairs(a) do b[k] = k > 2 and ZSIG[x] or x end
  local fr = (S.depth or 0) > 0 and S.zfopt and S.zfopt[#S.zfopt]
  if fr and #b >= 3 and b[2] ~= "-p" and b[2] ~= "-l" then
    local o = {b[1], b[2]}
    for k = 3, #b do if b[k] == "EXIT" or b[k] == "0" then fr.exit = b[2] ~= "-" and b[2] ~= "" and b[2] or nil else o[#o + 1] = b[k] end end
    if #o == 2 then return 0 end
    b = o
  end
  local old = {}
  for k, action in pairs(S.traps or {}) do
    old[k] = match(action, '^(TRAP%u[%u%d]*) "%$@"$')
  end
  local status = trapchange(S, function() return bbtrap(S, b) end)
  for k, name in pairs(old) do
    if S.funcs[name] and (S.traps or {})[k] ~= name .. ' "$@"' then
      if fr and opt(S, "localtraps") then
        fr.tfns = fr.tfns or {}
        fr.tfns[name] = fr.tfns[name] or Z.definition(S, name)
      end
      Z.install(S, name, {})
    end
  end
  return status
end
-- TRAPNAL() { } is trap 'TRAPNAL' NAL; unfunction takes the trap away
function Z.trapfn(S, name, on)
  local sig = sub(name, 5)
  sig = ZSIG[sig] or sig
  bbtrap = bbtrap or BB.trap or R.builtin.trap
  -- (TRAPEXIT defined in a function is that function's EXIT trap: run as it returns, then gone)
  local fr = (S.depth or 0) > 0 and S.zfopt and S.zfopt[#S.zfopt]
  if fr and sig == "EXIT" then
    fr.oldexit = fr.oldexit or Z.definition(S, name)
    fr.exit = on and {text = "TRAPEXIT 0", old = fr.oldexit} or nil
    return
  end
  -- (one defined under LOCAL_TRAPS goes with the trap when the function returns)
  local lt = fr and opt(S, "localtraps")
  if lt then
    fr.tfns = fr.tfns or {}
    fr.tfns[name] = fr.tfns[name] or Z.definition(S, name)
  end
  trapchange(S, function() if on then bbtrap(S, {"trap", name .. ' "$@"', sig}) else bbtrap(S, {"trap", "-", sig}) end end)
end

-- start up ----------------------------------------------------------------------------------------------------
-- the command line: zsh's options, then what the bash runtime takes (-c, -e, -x, a script and its arguments)
function Z.cli(S, argv)
  S.zsh = true
  S.zo = {}
  local out = {[0] = argv[0]}
  local i = 1
  local zopts = {}
  while argv[i] do
    local x = argv[i]
    if x == "--version" then vp.write(1, R.version("zsh") .. "\n") return 0
    elseif x == "--help" then
      vp.write(1, "usage: dialectsh-zsh [-efnuvx] [-o option] [-c command [arg0 [arg...]] | script [arg...]]\n" ..
        "zsh script mode of dialectsh: non-interactive zsh scripts (see docs/frontends/zsh.md)\n")
      return 0
    elseif x == "--" or x == "-" then out[#out + 1] = x i = i + 1 break
    elseif x == "--emulate" then
      if argv[i + 1] ~= "zsh" then
        vp.write(2, "dialectsh-zsh: --emulate " .. tostring(argv[i + 1]) .. ": only zsh is supported\n")
        return 1
      end
      i = i + 2
    elseif match(x, "^%-%-") then
      local n, on = optname(sub(x, 3))
      if not n then vp.write(2, "dialectsh-zsh: no such option: " .. sub(x, 3) .. "\n") return 1 end
      zopts[#zopts + 1] = {n, on} i = i + 1
    elseif match(x, "^[-+].") then
      local on = sub(x, 1, 1) == "-"
      local keep = {}
      local k = 2
      while k <= #x do local c = sub(x, k, k)
        if c == "o" then
          local n, o2 = optname(argv[i + 1] or "")
          if not n then
            vp.write(2, "dialectsh-zsh: no such option: " .. tostring(argv[i + 1]) .. "\n")
            return 1
          end
          zopts[#zopts + 1] = {n, on == o2} i = i + 1
        elseif c == "c" or c == "e" or c == "x" or c == "v" or c == "n" or c == "u" or c == "s" then keep[#keep + 1] = c
        elseif c == "f" or c == "d" or c == "l" or c == "b" then
        elseif c == "i" or c == "m" then
          if on then
            vp.write(2, "dialectsh-zsh: interactive zsh (zle, completion, prompts) is not supported; " ..
              "dialectsh runs zsh scripts only\n")
            return 1
          end
        elseif c == "r" then zopts[#zopts + 1] = {"restricted", on}
        elseif c == "y" then zopts[#zopts + 1] = {"shwordsplit", on}
        elseif c == "N" then zopts[#zopts + 1] = {"nullglob", on}
        elseif c == "F" then zopts[#zopts + 1] = {"glob", not on}
        else vp.write(2, "dialectsh-zsh: bad option: " .. sub(x, 1, 1) .. c .. "\n") return 1 end
        k = k + 1
      end
      if #keep > 0 then out[#out + 1] = sub(x, 1, 1) .. concat(keep) end
      i = i + 1
    else break end
  end
  for k = i, #argv do out[#out + 1] = argv[k] end
  S.zcli = zopts
  -- no script and a terminal: that is an interactive shell, which this is not
  local hasc = false for k = 1, #out do if match(out[k], "^%-[^-]*c") then hasc = true end end
  if not hasc and not argv[i] and vp.isatty(0) then
    vp.write(2, "dialectsh-zsh: interactive zsh (zle, completion, prompts) is not supported; " ..
      "dialectsh runs zsh scripts only\n")
    return 1
  end
  return out
end
-- Only a single input file uses READNULLCMD. Here documents use NULLCMD.
function Z.nullcmd(S, input)
  local cmd = R.get(S, "NULLCMD")
  if opt(S, "cshnullcmd") then abort(S, "redirection with no command") end
  if opt(S, "shnullcmd") then return {} end
  if not cmd or cmd == "" then abort(S, "redirection with no command") end
  local read = input and R.get(S, "READNULLCMD")
  return {read and read ~= "" and read or cmd}
end

-- before the script runs (X.main): zsh's variables and options
function Z.setup(S)
  S.zsh = true
  S.zo = S.zo or {}
  S.shopt.extglob = true
  S.shopt.globstar = true
  S.shopt.xpg_echo = not opt(S, "bsdecho")
  -- (the last command of a pipeline runs in the shell itself: print x | read y sets y)
  S.shopt.lastpipe = true
  S.vars.ZSH_VERSION = {v = "5.9"}
  S.vars.TRY_BLOCK_ERROR = {v = "-1"}
  S.vars.IFS = {v = " \t\n\0"}
  -- (what the environment gives of these stays)
  for n, v in pairs({NULLCMD = "cat", READNULLCMD = "more", PS4 = "+%N:%i> "}) do
    if not (S.vars[n] and S.vars[n].x) then S.vars[n] = {v = v} end
  end
  S.vars.ZSH_NAME = {v = "zsh"}
  S.vars.ZSH_PATCHLEVEL = {v = "dialectsh"}
  -- (zsh's two built-in aliases)
  if not (S.aliases and S.aliases["run-help"]) then X.aliasdef(S, "run-help", "man") X.aliasdef(S, "which-command", "whence") end
  if not S.vars.fpath then
    local fp = {} local i = 0
    for d in ((R.get(S, "FPATH") or "") .. ":"):gmatch("([^:]*):") do if d ~= "" then fp[i] = d i = i + 1 end end
    S.vars.fpath = {a = fp}
  end
  for _, o in ipairs(S.zcli or {}) do setopt(S, o[1], o[2]) end
  S.zcli = nil
end
J.ALL, J.B, J.BB, J.byte, J.char, J.concat, J.find = ALL, B, BB, byte, char, concat, find
J.format, J.gsub, J.match, J.opt, J.optname, J.refuse, J.rep = format, gsub, match, opt, optname, refuse, rep
J.restore, J.say, J.setopt, J.snapshot, J.sort, J.stickysame = restore, say, setopt, snapshot, sort, stickysame
J.stickyset, J.sub, J.tointeger, J.unpack, J.wayout, J.X, J.Z = stickyset, sub, tointeger, unpack, wayout, X, Z
J.ZDEF = ZDEF
return J

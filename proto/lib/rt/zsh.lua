-- rt/zsh.lua - zsh script mode: the zsh dialect on the bash runtime (spec/17-zsh.md). SPDX-License-Identifier: MIT
-- Written from zsh's documentation (zshexpn, zshparam, zshoptions, zshbuiltins) and black-box comparison with
-- zsh 5.9. Generated zsh code reaches this module as R.bx.Z; its builtins are R.bx.ZB (looked up before bash's).
-- Values: a scalar is a string; an array a Lua list; an associative array a list of values with .keys
local R, vp = R, vp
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

-- options ---------------------------------------------------------------------------------------------------
-- zsh's names, lower case without underscores; the defaults of zsh mode (emulate zsh, not interactive)
local ZDEF = {aliases = true, nomatch = true, bareglobqual = true, shortloops = true, functionargzero = true, multifuncdef = true,
  globalexport = true, equals = true, glob = true, evallineno = true, flowcontrol = true, hashcmds = true, hashdirs = true,
  hashlistall = true, badpattern = true, bgnice = true, checkjobs = true, checkrunningjobs = true, autoremoveslash = true,
  autoparamslash = true, autolist = true, automenu = true, alwayslastprompt = true, listambiguous = true, listbeep = true,
  listtypes = true, beep = true, histbeep = true, hup = true, multibyte = true, multios = true, promptpercent = true,
  promptcr = true, promptsp = true, rcs = true, globalrcs = true, unset = true, exec = true, caseglob = true, casematch = true,
  appendhistory = true, autoparamkeys = true, debugbeforecmd = true, banghist = true, shinstdin = true}
local ALL = {}
for n in ("aliases allexport alwaystoend autocd autocontinue autonamedirs autopushd autoresume bareglobqual bashautolist " ..
  "bashrematch braceccl bsdecho cbases cdablevars cdsilent chasedots chaselinks clobber clobberempty combiningchars " ..
  "completealiases completeinword continueonerror correct correctall cprecedences cshjunkiehistory cshjunkieloops " ..
  "cshjunkiequotes cshnullcmd cshnullglob dvorak emacs errexit errreturn extendedglob extendedhistory globassign " ..
  "globcomplete globdots globstarshort globsubst histallowclobber histexpiredupsfirst histfcntllock histfindnodups " ..
  "histignorealldups histignoredups histignorespace histlexwords histnofunctions histnostore histreduceblanks " ..
  "histsavebycopy histsavenodups histsubstpattern histverify ignorebraces ignoreclosebraces ignoreeof incappendhistory " ..
  "incappendhistorytime interactive interactivecomments ksharrays kshautoload kshglob kshoptionprint kshtypeset " ..
  "kshzerosubscript listpacked listrowsfirst localloops localoptions localpatterns localtraps login longlistjobs " ..
  "magicequalsubst mailwarning markdirs menucomplete monitor nullglob numericglobsort octalzeroes overstrike pathdirs " ..
  "pathscript pipefail posixaliases posixargzero posixbuiltins posixcd posixidentifiers posixjobs posixstrings " ..
  "posixtraps printeightbit printexitvalue privileged promptbang promptsubst pushdignoredups pushdminus pushdsilent " ..
  "pushdtohome rcexpandparam rcquotes recexact rematchpcre restricted rmstarsilent rmstarwait sharehistory shfileexpansion " ..
  "shglob shnullcmd shoptionletters shwordsplit singlecommand singlelinezle sourcetrace sunkeyboardhack transientrprompt " ..
  "trapsasync typesetsilent typesettounset verbose vi warncreateglobal warnnestedvar xtrace zle notify"):gmatch("%S+") do ALL[n] = true end
for n in pairs(ZDEF) do ALL[n] = true end
-- the zsh options the bash runtime keeps itself: set -e, -u, -x, -v, -n, -f, pipefail, allexport, noclobber
local TOBASH = {errexit = "errexit", xtrace = "xtrace", verbose = "verbose", allexport = "allexport", pipefail = "pipefail"}
local function optname(n)
  n = gsub(n:lower(), "[_%-]", "")
  if ALL[n] then return n, true end
  if sub(n, 1, 2) == "no" and ALL[sub(n, 3)] then return sub(n, 3), false end
  return nil
end
-- whether option n (a canonical name) is on
local function opt(S, n)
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
-- [[ -o name ]]: an option by any spelling, no... too
function Z.optis(S, name)
  local n, pos = optname(name)
  if not n then return false end
  local v = opt(S, n)
  if pos then return v end
  return not v
end
-- interactive features: refused when turned on
local NOSET = {zle = true, interactive = true, restricted = true, promptsubst = false, correct = true, correctall = true, kshglob = true,
  shfileexpansion = true, rcexpandparam = true, cshjunkieloops = false, kshautoload = true, rematchpcre = true}
-- options that change what a script does and are not implemented: refused when set away from zsh's default
-- (the interactive ones, history, completion, prompts and the line editor, are accepted: a script does not see them)
local NOTDONE = {}
for n in ("braceccl cbases cdablevars chasedots chaselinks clobberempty cprecedences cshjunkieloops cshjunkiequotes " ..
  "cshnullcmd globassign globstarshort ignorebraces ignoreclosebraces kshoptionprint kshtypeset localloops localpatterns " ..
  "magicequalsubst markdirs octalzeroes pathdirs pathscript posixaliases posixargzero posixbuiltins " ..
  "posixcd posixidentifiers posixstrings posixtraps rcquotes shglob shnullcmd shoptionletters typesettounset pushdtohome " ..
  "equals globalexport multios multibyte bashrematch badpattern continueonerror debugbeforecmd evallineno " ..
  "multifuncdef posixjobs privileged shortloops singlecommand sourcetrace trapsasync typesetsilent warncreateglobal " ..
  "warnnestedvar"):gmatch("%S+") do NOTDONE[n] = true end
local function setopt(S, n, on)
  S.zo = S.zo or {}
  if on and NOSET[n] then refuse(S, "setopt " .. n) end
  if NOTDONE[n] and (on and true or false) ~= (ZDEF[n] or false) then refuse(S, (on and "setopt " or "unsetopt ") .. n) end
  if n == "errexit" or n == "xtrace" or n == "verbose" or n == "allexport" or n == "pipefail" then S.opts[n] = on or nil return end
  if n == "unset" then S.opts.nounset = (not on) or nil return end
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
local function emulate(S, how)
  S.zo = {}
  for _, k in ipairs{"nounset", "noglob", "errexit", "pipefail", "noclobber", "allexport"} do S.opts[k] = nil end
  S.shopt.dotglob = false S.shopt.nocaseglob = false S.shopt.nocasematch = false
  if how == "sh" or how == "ksh" or how == "bash" then
    for _, n in ipairs{"shwordsplit", "shglob", "globsubst", "ksharrays", "posixbuiltins", "nomatch", "bareglobqual", "functionargzero", "kshzerosubscript", "shnullcmd", "posixstrings", "posixidentifiers", "bsdecho", "shoptionletters"} do
      S.zo[n] = (n ~= "nomatch" and n ~= "bareglobqual" and n ~= "functionargzero") end
    if how == "sh" then S.zo.kshzerosubscript = false end
  end
  S.shopt.xpg_echo = not opt(S, "bsdecho")
  X.dbgsync(S)
end
-- (the options the bash runtime keeps, in S.opts and S.shopt, go with zsh's own)
local OPTKEYS = {"errexit", "xtrace", "verbose", "allexport", "pipefail", "nounset", "noglob", "noexec", "noclobber"}
local SHOPTKEYS = {"dotglob", "nocasematch", "xpg_echo", "nocaseglob"}
local function snapshot(S) local o = {} for k, v in pairs(S.zo or {}) do o[k] = v end
  local so, sh = {}, {}
  for i, k in ipairs(OPTKEYS) do so[i] = S.opts[k] end
  for i, k in ipairs(SHOPTKEYS) do sh[i] = S.shopt[k] end
  return {zo = o, opts = so, shopt = sh} end
local function restore(S, s) S.zo = s.zo
  for i, k in ipairs(OPTKEYS) do S.opts[k] = s.opts[i] end
  for i, k in ipairs(SHOPTKEYS) do S.shopt[k] = s.shopt[i] end
  X.dbgsync(S) end
-- sticky emulation: emulate MODE [-o opt]... -c '...' makes {how = MODE, sets = {{name, on}...}} the one in effect
-- (S.zsticky) while it runs; a function defined or marked for autoload then keeps it (S.zfemu[name]), and a call of
-- it from where another one (or none) is in effect sets that mode and those options, and puts the caller's back
local function stickyset(S, st)
  emulate(S, st.how)
  for _, o in ipairs(st.sets) do setopt(S, o[1], o[2]) end
end
local function stickysame(a, b)
  if a == b then return true end
  if not a or not b or a.how ~= b.how or #a.sets ~= #b.sets then return false end
  for k, o in ipairs(a.sets) do if o[1] ~= b.sets[k][1] or o[2] ~= b.sets[k][2] then return false end end
  return true
end
-- (X.defun: a definition keeps the sticky emulation in effect, or none)
function Z.fdef(S, name)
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
  return d
end
-- (a trap that had none: what LOCAL_TRAPS puts back is "-")
local NOTRAP = {}
-- returns the EXIT trap the function set, which X.callfn runs once the function's frame is gone
function Z.fleave(S, d)
  local f = S.zfopt and S.zfopt[d]
  if not f then return end
  for k = #S.zfopt, d, -1 do S.zfopt[k] = nil end
  S.zerrbase = f.errbase
  if f.stk then S.zsticky = f.ostk end
  -- (LOCAL_TRAPS: each trap changed while it was set comes back as it was)
  if f.saved then
    bbtrap = bbtrap or BB.trap or R.builtin.trap
    for k, v in pairs(f.saved) do bbtrap(S, {"trap", v == NOTRAP and "-" or v, tostring(k)}) end
  end
  for _, n in ipairs(f.tfns or {}) do BB.unset(S, {"unset", "-f", n}) end
  if f.loc or opt(S, "localoptions") then restore(S, f.snap) end
  return f.exit
end
-- (trap ... EXIT set in a function runs when it has returned: its status in $?, the caller's variables;
-- return there gives the function's status)
function Z.fexit(S, text, st)
  if st then S.st = st end
  local sv = S.st
  S.depth = S.depth + 1
  local ok, e = pcall(R.eval, S, text, nil, "trap", S.line)
  S.depth = S.depth - 1
  S.st = sv
  if ok then return nil end
  if type(e) == "table" and e.k == "ret" then return e.n end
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
      local qv = "'" .. gsub(S.traps[k], "'", "'\\''") .. "'" if sub(qv, -4) == "\\'''" then qv = sub(qv, 1, -3) end
      vp.write(1, "trap " .. "--" .. " " .. qv .. " " .. nm .. "\n")
    end
    return 0
  end
  local b = {}
  for k, x in ipairs(a) do b[k] = k > 1 and ZSIG[x] or x end
  local fr = (S.depth or 0) > 0 and S.zfopt and S.zfopt[#S.zfopt]
  if fr and #b >= 3 and b[2] ~= "-p" and b[2] ~= "-l" then
    local o = {b[1], b[2]}
    for k = 3, #b do if b[k] == "EXIT" or b[k] == "0" then fr.exit = b[2] ~= "-" and b[2] ~= "" and b[2] or nil else o[#o + 1] = b[k] end end
    if #o == 2 then return 0 end
    b = o
  end
  return trapchange(S, function() return bbtrap(S, b) end)
end
-- TRAPNAL() { } is trap 'TRAPNAL' NAL; unfunction takes the trap away
function Z.trapfn(S, name, on)
  local sig = sub(name, 5)
  sig = ZSIG[sig] or sig
  bbtrap = bbtrap or BB.trap or R.builtin.trap
  -- (TRAPEXIT defined in a function is that function's EXIT trap: run as it returns, then gone)
  local fr = (S.depth or 0) > 0 and S.zfopt and S.zfopt[#S.zfopt]
  if fr and sig == "EXIT" then fr.exit = on and "TRAPEXIT 0; unset -f TRAPEXIT" or nil return end
  -- (one defined under LOCAL_TRAPS goes with the trap when the function returns)
  local lt = fr and on and opt(S, "localtraps")
  if lt then fr.tfns = fr.tfns or {} fr.tfns[#fr.tfns + 1] = name end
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
    elseif x == "--help" then vp.write(1, "usage: dialectsh-zsh [-efnuvx] [-o option] [-c command [arg0 [arg...]] | script [arg...]]\nzsh script mode of dialectsh: non-interactive zsh scripts (see docs/frontends/zsh.md)\n") return 0
    elseif x == "--" or x == "-" then out[#out + 1] = x i = i + 1 break
    elseif x == "--emulate" then if argv[i + 1] ~= "zsh" then vp.write(2, "dialectsh-zsh: --emulate " .. tostring(argv[i + 1]) .. ": only zsh is supported\n") return 1 end i = i + 2
    elseif match(x, "^%-%-") then
      local n, on = optname(sub(x, 3))
      if not n then vp.write(2, "dialectsh-zsh: no such option: " .. sub(x, 3) .. "\n") return 1 end
      zopts[#zopts + 1] = {n, on} i = i + 1
    elseif match(x, "^[-+].") then
      local on = sub(x, 1, 1) == "-"
      local keep = {}
      local k = 2
      while k <= #x do local c = sub(x, k, k)
        if c == "o" then local n, o2 = optname(argv[i + 1] or "") if not n then vp.write(2, "dialectsh-zsh: no such option: " .. tostring(argv[i + 1]) .. "\n") return 1 end
          zopts[#zopts + 1] = {n, on == o2} i = i + 1
        elseif c == "c" or c == "e" or c == "x" or c == "v" or c == "n" or c == "u" or c == "s" then keep[#keep + 1] = c
        elseif c == "f" or c == "d" or c == "l" or c == "b" then
        elseif c == "i" or c == "m" then if on then vp.write(2, "dialectsh-zsh: interactive zsh (zle, completion, prompts) is not supported; dialectsh runs zsh scripts only\n") return 1 end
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
  if not hasc and not argv[i] and vp.isatty(0) then vp.write(2, "dialectsh-zsh: interactive zsh (zle, completion, prompts) is not supported; dialectsh runs zsh scripts only\n") return 1 end
  return out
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

-- values ------------------------------------------------------------------------------------------------------
local function ksh(S) return opt(S, "ksharrays") end
-- an indexed array's elements, dense (a gap is an empty element, as zsh has no gaps)
local function dense(a)
  local m = X.amax(a)
  local o = {}
  for i = 0, m do o[i + 1] = a[i] or "" end
  return o
end
local SPECIALA = {modules = true, commands = true, functions = true, aliases = true, parameters = true, builtins = true, options = true, galiases = true, saliases = true, reswords = true, dis_functions = true, termcap = false, terminfo = false, history = false, historywords = false, jobtexts = false, jobstates = false, widgets = false, keymaps = false}
-- the associative arrays of zsh/parameter: one key looked up
local function specialkey(S, n, k)
  if n == "commands" then
    if k == "" or find(k, "/", 1, true) then return nil end
    return R.which(S, k)
  elseif n == "functions" then return S.funcs[k] and (S.ftext and S.ftext[k] or "") or (S.zauto and S.zauto[k] and "builtin autoload -X") or nil
  elseif n == "aliases" then return S.aliases and S.aliases[k] or nil
  elseif n == "builtins" then return (BB[k] or R.builtin[k] or B[k]) and "defined" or nil
  elseif n == "parameters" then local v = Z.get(S, k) if v == nil then return nil end return Z.ptype(S, k, v)
  elseif n == "options" then local o = optname(k) if not o then return nil end return opt(S, o) and "on" or "off"
  elseif n == "reswords" then return nil
  elseif n == "modules" then return (S.zmods or {})[k] and "loaded" or nil
  end
  return nil
end
local function specialall(S, n)
  local keys = {}
  if n == "functions" then for k in pairs(S.funcs) do keys[#keys + 1] = k end
    -- (an autoloaded function not yet loaded is listed too)
    for k in pairs(S.zauto or {}) do if not S.funcs[k] then keys[#keys + 1] = k end end
  elseif n == "aliases" then for k in pairs(S.aliases or {}) do keys[#keys + 1] = k end
  elseif n == "options" then for k in pairs(ALL) do keys[#keys + 1] = k end
  elseif n == "modules" then for k in pairs(S.zmods or {}) do keys[#keys + 1] = k end
  elseif n == "parameters" then for k in pairs(S.vars) do keys[#keys + 1] = k end
  elseif n == "builtins" then for k in pairs(BB) do keys[#keys + 1] = k end for k in pairs(B) do keys[#keys + 1] = k end
  elseif n == "commands" then
    local seen = {}
    for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
      local l = vp.readdir and vp.readdir(d ~= "" and d or ".")
      if l then for _, f in ipairs(l) do if not seen[f] then seen[f] = true keys[#keys + 1] = f end end end
    end
  end
  sort(keys)
  local vals = {} for i, k in ipairs(keys) do vals[i] = specialkey(S, n, k) or "" end
  vals.keys = keys
  return vals
end
-- the value of a name: nil (unset), a string, or a list (.keys: an associative array)
function Z.get(S, n)
  if n == "" then return nil end
  if n == "pipestatus" and not S.vars.pipestatus then n = "PIPESTATUS" end
  if n == "ZSH_SUBSHELL" and not S.vars.ZSH_SUBSHELL then return tostring(S.subdepth or 0) end
  if n == "@" or n == "*" or n == "argv" then return table.move(S.pos, 1, #S.pos, 1, {}) end
  if n == "#" then return tostring(#S.pos) end
  -- (the directory stack without $PWD, the most recent first)
  if n == "dirstack" and not S.vars.dirstack then local d, o = S.dirstack or {}, {} for k = #d, 1, -1 do o[#o + 1] = d[k] end return o end
  -- (how the code was reached: toplevel, then file for each source and shfunc for each function call; eval,
  -- cmdsubst and the other contexts zsh tells are not told)
  if (n == "ZSH_EVAL_CONTEXT" or n == "zsh_eval_context") and not S.vars[n] then
    local o = {"toplevel"}
    for _, f in ipairs(S.fstack or {}) do if f.fn then o[#o + 1] = "shfunc" elseif f.src then o[#o + 1] = "file" end end
    if n == "zsh_eval_context" then return o end
    return concat(o, ":")
  end
  if n == "0" then
    local s = S.fstack and S.fstack[#S.fstack]
    if S.zarg0 and S.zarg0[1] == (s or S) then return S.zarg0[2] end
    -- (FUNCTION_ARGZERO: a function's name, or the file being sourced)
    if s and opt(S, "functionargzero") then if s.fn then return s.name elseif s.src then return s.src end end
    return S.arg0 or "zsh"
  end
  if SPECIALA[n] ~= nil and not S.vars[n] then
    if SPECIALA[n] == false then refuse(S, "$" .. n) end
    return {special = n}
  end
  if n == "path" or n == "fpath" and not S.vars.fpath or n == "cdpath" or n == "manpath" then
    local up = n == "path" and "PATH" or n == "fpath" and "FPATH" or n == "cdpath" and "CDPATH" or "MANPATH"
    if not S.vars[n] or S.vars[n].tied then
      local v = R.get(S, up) if v == nil then return nil end
      local o = {} for d in (v .. ":"):gmatch("([^:]*):") do o[#o + 1] = d end if v == "" then o = {} end return o
    end
  end
  local r = X.rec(S, n)
  if r and not r.n then
    if r.a then return dense(r.a) end
    if r.A then local keys = X.aorder(r) local o = {keys = {}} for i, k in ipairs(keys) do o[i] = r.A[k] o.keys[i] = k end return o end
    if r.v ~= nil then return r.v end
    if r.decl then return nil end
  end
  if match(n, "^%d+$") then local i = tointeger(tonumber(n)) return S.pos[i] end
  local v = X.scalar(S, n)
  if v == nil and n ~= "" and (n == "?" or n == "$" or n == "!" or n == "-") then v = X.sv(S, n) end
  return v
end
function Z.ptype(S, n, v)
  local r = S.vars[n]
  local t
  if type(v) == "table" then t = v.keys and "association" or "array" else t = r and (r.i and "integer" or (r.F or r.E) and "float") or "scalar" end
  if r then
    local loc = false for _, fr in ipairs(S.frames or {}) do if fr[n] ~= nil then loc = true end end
    if loc then t = t .. "-local" end
    if r.lc then t = t .. "-lower" end
    if r.uc then t = t .. "-upper" end
    if r.ro then t = t .. "-readonly" end
    if r.x then t = t .. "-export" end
    if r.U then t = t .. "-unique" end
  end
  return t
end
local function ifs1(S) local f = X.scalar(S, "IFS") if f == nil then return " " end return R.ifs1(S, f) end

-- characters: UTF-8 sequences when the text is valid UTF-8, else bytes
local function chars(s)
  local o = {}
  if utf8.len(s) then for _, c in utf8.codes(s) do o[#o + 1] = utf8.char(c) end
  else for i = 1, #s do o[i] = sub(s, i, i) end end
  return o
end
local function arith(S, e)
  e = match(e, "^%s*(.-)%s*$")
  if match(e, "^%-?%d+$") then return tointeger(tonumber(e)) end
  local v = X.arith(S, e)
  return tointeger(v) or math.floor(tonumber(v) or 0)
end
-- one index of n items, 1-based (KSH_ARRAYS: 0-based); a negative one counts from the end; nil: none there
local function pos1(S, i, n)
  if ksh(S) and i >= 0 then i = i + 1 end
  if i < 0 then i = n + 1 + i end
  return i
end
-- the subscript flags of [(r)pat] and friends, and the rest of the text
local function subflags(s, S)
  local f, rest = match(s, "^%(([^()]+)%)(.*)$")
  -- (flags start with a letter: [(1+1)] is arithmetic)
  if f and not match(f, "^%a") then f = nil end
  -- (b:n:, n:n:, s:sep: and the rest change the search: refused rather than guessed)
  if f and find(f, "[^rRiIekKw]") then refuse(S, "subscript flag (" .. f .. ")") end
  if f then return f, rest end
  return nil, s
end
-- a pattern as zsh writes it, for the bash matcher (Z.pat)
local zpat
local function pmatch(S, p, s) return X.patmatch(S, p, s, true) end
-- subscript s of value v. Returns the value, and whether it is an array still ([@], ranges, flags on arrays)
local function subscript(S, v, s, name, F)
  local fl, rest = subflags(s, S)
  if type(v) == "table" and v.special then
    if s == "@" or s == "*" then return specialall(S, v.special), true end
    -- (with subscript flags the special array is searched as any associative array)
    local all = fl and specialall(S, v.special)
    if not (type(all) == "table" and all.keys) then return specialkey(S, v.special, s), false end
    v = all
  end
  if type(v) == "table" and v.keys then
    if s == "@" or s == "*" then return v, true end
    if fl then
      local p = zpat(S, rest)
      local o = {}
      -- (r R: values matching, their keys with (k); i I: keys matching)
      local kk = F and F.k
      for i, k in ipairs(v.keys) do
        local hitk = pmatch(S, p, k) local hitv = pmatch(S, p, v[i])
        local rv = kk and k or v[i]
        if find(fl, "r", 1, true) and hitv then if find(fl, "R", 1, true) then o[#o + 1] = rv else return rv, false end
        elseif find(fl, "R", 1, true) and hitv then o[#o + 1] = rv
        elseif find(fl, "i", 1, true) and hitk then return k, false
        elseif find(fl, "I", 1, true) and hitk then o[#o + 1] = k
        elseif find(fl, "k", 1, true) and pmatch(S, k, rest) then return v[i], false
        elseif find(fl, "K", 1, true) and pmatch(S, k, rest) then o[#o + 1] = v[i]
        elseif find(fl, "e", 1, true) and k == rest then return v[i], false end
      end
      if find(fl, "[rik]") and not find(fl, "[RIK]") then return nil, false end
      return o, true
    end
    for i, k in ipairs(v.keys) do if k == s then return v[i], false end end
    return nil, false
  end
  local isarr = type(v) == "table"
  local list = isarr and v or (v and chars(v) or {})
  if s == "@" or s == "*" then if isarr then return v, true end return v, false end
  -- (a range with a search flag on either end, [(r)b,-1]: each end the index it finds, (r) as (i), (R) as (I))
  local ra, rb
  if find(s, ",", 1, true) and find(s, "%([rRiI]+%)") then ra, rb = Z.flagrange(S, v, s) end
  if fl and not ra then
    -- (r) the first element matching, (R) the last, (i) its index, (I) the last index; (e) exact text
    local p = find(fl, "e", 1, true) and nil or zpat(S, rest)
    local function hit(x) if p then return pmatch(S, p, x) end return x == rest end
    local n = #list
    if find(fl, "w", 1, true) and not isarr then
      local ws = {} for w in (v or ""):gmatch("%S+") do ws[#ws + 1] = w end
      local i = pos1(S, arith(S, rest), #ws) return ws[i], false
    end
    if find(fl, "r", 1, true) then for i = 1, n do if hit(list[i]) then return list[i], false end end return nil, false end
    if find(fl, "R", 1, true) then for i = n, 1, -1 do if hit(list[i]) then return list[i], false end end return nil, false end
    if find(fl, "i", 1, true) then for i = 1, n do if hit(list[i]) then return tostring(ksh(S) and i - 1 or i), false end end return tostring(ksh(S) and n or n + 1), false end
    if find(fl, "I", 1, true) then for i = n, 1, -1 do if hit(list[i]) then return tostring(ksh(S) and i - 1 or i), false end end return "0", false end
    refuse(S, "subscript flag (" .. fl .. ")")
  end
  local a, b = match(s, "^(.-),(.*)$")
  local n = #list
  if ra then a, b = ra, rb end
  if a then
    local i, j = math.type(a) and a or arith(S, a), math.type(b) and b or arith(S, b)
    i = pos1(S, i, n) j = pos1(S, j, n)
    if i < 1 then i = 1 end
    if j > n then j = n end
    local o = {} for k = i, j do o[#o + 1] = list[k] end
    if isarr then return o, true end
    return concat(o), false
  end
  local i = arith(S, s)
  if i == 0 and not ksh(S) then return isarr and nil or "", false end
  i = pos1(S, i, n)
  if isarr then return list[i], false end
  return list[i] or "", false
end

-- an assignment's subscript with search flags, a[(r)b]=x, a[(r)b,-1]=(...): the indices they find, as text (nil: none)
function Z.flagix(S, n, ix)
  if type(ix) ~= "string" or not find(ix, "%([rRiI]+%)") then return nil end
  local r = S.vars[n]
  if r and (r.A or r.K) then return nil end
  local v = Z.get(S, n)
  if type(v) ~= "table" and type(v) ~= "string" then v = {} end
  local a, b = Z.flagrange(S, v, ix)
  if a then return a .. "," .. b end
  local f, rest = match(ix, "^%(([rRiI]+)%)(.*)$")
  if not f then return nil end
  f = gsub(gsub(f, "r", "i"), "R", "I")
  return subscript(S, v, "(" .. f .. ")" .. rest)
end
-- the two ends of a range whose ends may have search flags, as numbers; nil when s is no such range
local function topcomma(s)
  local d = 0
  for k = 1, #s do local c = sub(s, k, k)
    if c == "(" or c == "[" then d = d + 1 elseif (c == ")" or c == "]") and d > 0 then d = d - 1
    elseif c == "," and d == 0 then return sub(s, 1, k - 1), sub(s, k + 1) end
  end
end
function Z.flagrange(S, v, s)
  local a, b = topcomma(s)
  if not a or not (match(a, "^%([rRiI]+%)") or match(b, "^%([rRiI]+%)")) then return nil end
  local function ix(t)
    local f, rest = match(t, "^%(([rRiI]+)%)(.*)$")
    if not f then return arith(S, t) end
    f = gsub(gsub(f, "r", "i"), "R", "I")
    return tointeger(tonumber((subscript(S, v, "(" .. f .. ")" .. rest)))) or 0
  end
  return ix(a), ix(b)
end

-- upper (u) or lower (l) case in the locale, non-ASCII letters too; C: each word capitalized, the rest lower case
function Z.case(S, s, how)
  local ct = X.ctypename(S)
  if how ~= "C" then return vp.wcase(s, how, ct) end
  local o, inw = {}, false
  for _, c in ipairs(chars(s)) do
    local w = match(c, "^[%w\128-\255]") ~= nil
    o[#o + 1] = vp.wcase(c, w and not inw and "u" or "l", ct) inw = w
  end
  return concat(o)
end

-- modifiers: :h :t :r :e :a :A :l :u :q :Q :s/l/r/
-- (:h and :t look at the path without its trailing slashes; the slashes inside it stay)
local function dirname(s, n)
  local t = gsub(s, "/+$", "")
  if t == "" and s ~= "" then return "/" end
  s = t
  if n then local parts = {} for p in s:gmatch("[^/]+") do parts[#parts + 1] = p end
    -- (the root counts as the first component)
    if sub(s, 1, 1) == "/" then return "/" .. concat(parts, "/", 1, math.min(n - 1, #parts)) end
    return concat(parts, "/", 1, math.min(n, #parts)) end
  if not find(s, "/", 1, true) then return "." end
  local d = match(s, "^(.-)/+[^/]*$")
  if d == "" then return "/" end
  return d
end
local function basename(s, n)
  s = gsub(s, "/+$", "")
  if n then
    local i = #s
    for k = 1, n do
      while i > 0 and sub(s, i, i) ~= "/" do i = i - 1 end
      if k < n then while i > 0 and sub(s, i, i) == "/" do i = i - 1 end end
    end
    return sub(s, i + 1)
  end
  return match(s, "([^/]*)$")
end
local function absolute(S, s)
  if sub(s, 1, 1) ~= "/" then s = (S.cwd or vp.getcwd()) .. "/" .. s end
  local o = {}
  for p in s:gmatch("[^/]+") do if p == ".." then o[#o] = nil elseif p ~= "." then o[#o + 1] = p end end
  return "/" .. concat(o, "/")
end
local function unquote(s)
  local o, i = {}, 1
  while i <= #s do local c = sub(s, i, i)
    if c == "\\" then o[#o + 1] = sub(s, i + 1, i + 1) i = i + 2
    elseif c == "'" then local e = find(s, "'", i + 1, true) or #s + 1 o[#o + 1] = sub(s, i + 1, e - 1) i = e + 1
    elseif c == '"' then i = i + 1 while i <= #s and sub(s, i, i) ~= '"' do local d = sub(s, i, i) if d == "\\" and find(sub(s, i + 1, i + 1), '[\\"$`]') then o[#o + 1] = sub(s, i + 1, i + 1) i = i + 2 else o[#o + 1] = d i = i + 1 end end i = i + 1
    elseif c == "$" and sub(s, i + 1, i + 1) == "'" then local e = i + 2 while e <= #s and sub(s, e, e) ~= "'" do if sub(s, e, e) == "\\" then e = e + 1 end e = e + 1 end o[#o + 1] = R.frontend("bash").ansidecode(sub(s, i + 2, e - 1)) i = e + 1
    else o[#o + 1] = c i = i + 1 end end
  return concat(o)
end
-- backslash quoting as (q) and :q give it
local function bsquote(s) return (gsub(s, "[^%w_%-%./,:@%%+=\128-\255]", "\\%0")) end
local function mod1(S, s, m)
  local c = m[1]
  if c == "h" then return dirname(s, m[2]) end
  if c == "t" then return basename(s, m[2]) end
  if c == "r" then local b = match(s, "^(.*)%.[^./]*$") return b or s end
  if c == "e" then return match(s, "%.([^./]*)$") or "" end
  if c == "a" then return absolute(S, s) end
  if c == "A" or c == "P" then local a = absolute(S, s) local r = vp.realpath and vp.realpath(a) return r or a end
  if c == "l" then return Z.case(S, s, "l") end
  if c == "u" then return Z.case(S, s, "u") end
  if c == "q" then return bsquote(s) end
  if c == "Q" then return unquote(s) end
  if c == "x" or c == "c" then refuse(S, ":" .. c .. " modifier") end
  -- (:& the last :s/l/r/ done, in this expansion or an earlier one; :g& everywhere)
  if c == "&" then local p = S.zlasts if not p then return s end return mod1(S, s, {"s", p[1], p[2], g = m.g}) end
  if c == "s" then
    local l, r = m[2], m[3] or ""
    S.zlasts = {l, r}
    if l == "" then return s end
    -- (a backslash quotes the next character on both sides; & in the replacement is the matched text)
    l = gsub(l, "\\(.)", "%1")
    local ro, i = {}, 1
    while i <= #r do local c = sub(r, i, i)
      if c == "\\" and i < #r then local d = sub(r, i + 1, i + 1) ro[#ro + 1] = d == "%" and "%%" or d i = i + 2
      elseif c == "&" then ro[#ro + 1] = "%0" i = i + 1
      else ro[#ro + 1] = c == "%" and "%%" or c i = i + 1 end
    end
    r = concat(ro)
    local lp = gsub(l, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    if m.g then return (gsub(s, lp, r)) end
    return (gsub(s, lp, r, 1))
  end
  return s
end
-- (:f before one: applied again until the value stops changing)
local function modf(S, x, m)
  if not m.f then return mod1(S, x, m) end
  for _ = 1, 10000 do local y = mod1(S, x, m) if y == x then break end x = y end
  return x
end
local function mods(S, v, ms)
  for _, m in ipairs(ms) do
    if type(v) == "table" then local o = {} for i, x in ipairs(v) do o[i] = modf(S, x, m) end v = o
    elseif v ~= nil then v = modf(S, v, m) end
  end
  return v
end

-- print's escapes (also the p flag's): \n \t \e \0NNN \xHH \uHHHH and friends; \c ends the output
local ESC = {n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v", e = "\27", E = "\27", ["\\"] = "\\"}
local function escapes(s, pr)
  if not find(s, "\\", 1, true) then return s, false end
  local o, i = {}, 1
  while i <= #s do
    local c = sub(s, i, i)
    if c ~= "\\" then local e = find(s, "\\", i, true) or #s + 1 o[#o + 1] = sub(s, i, e - 1) i = e
    else
      local d = sub(s, i + 1, i + 1)
      if ESC[d] then o[#o + 1] = ESC[d] i = i + 2
      elseif d == "c" then return concat(o), true
      elseif d == "0" then local h = match(s, "^[0-7]?[0-7]?[0-7]?", i + 2) o[#o + 1] = char(tonumber(h ~= "" and h or "0", 8) & 255) i = i + 2 + #h
      elseif match(d, "^[1-7]$") then local h = match(s, "^[0-7][0-7]?[0-7]?", i + 1) o[#o + 1] = char(tonumber(h, 8) & 255) i = i + 1 + #h
      elseif d == "x" then local h = match(s, "^%x%x?", i + 2) if h then o[#o + 1] = char(tonumber(h, 16)) i = i + 2 + #h else o[#o + 1] = pr and "\0" or "\\x" i = i + 2 end
      elseif d == "u" or d == "U" then local h = match(s, d == "u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?", i + 2) if h then o[#o + 1] = utf8.char(tonumber(h, 16)) i = i + 2 + #h else o[#o + 1] = pr and "\0" or "\\" .. d i = i + 2 end
      elseif d == "" then o[#o + 1] = "\\" i = i + 1
      -- (print drops the backslash of an escape it does not know)
      else o[#o + 1] = pr and d or "\\" .. d i = i + 2 end
    end
  end
  return concat(o), false
end
Z.escapes = escapes

-- quoting as (q), (qq), (qqq), (qqqq), (q-), (q+) give it
local function quote(s, lvl)
  if lvl == 1 then if s == "" then return "''" end return bsquote(s) end
  if lvl == 2 then return "'" .. gsub(s, "'", "'\\''") .. "'" end
  if lvl == 3 then return '"' .. gsub(s, '[\\"$`]', "\\%0") .. '"' end
  if lvl == 4 then local q = X.quote(s) if sub(q, 1, 2) == "$'" then return q end return "$'" .. gsub(gsub(s, "\\", "\\\\"), "'", "\\'") .. "'" end
  if lvl == "-" or lvl == "+" then if s ~= "" and not find(s, "[^%w_%-%./,:@%%+=]") then return s end return "'" .. gsub(s, "'", "'\\''") .. "'" end
  return s
end
-- (z): words as the shell would read them (quotes kept), separators as words of their own
local function zsplit(s)
  local o, i, n = {}, 1, #s
  while i <= n do
    local c = sub(s, i, i)
    if match(c, "%s") then i = i + 1
    elseif find(";&|<>()", c, 1, true) then local op = match(s, "^[;&|<>]+", i) or c o[#o + 1] = op i = i + #op
    else
      local j = i
      while j <= n do local d = sub(s, j, j)
        if match(d, "%s") or find(";&|<>()", d, 1, true) then break end
        if d == "\\" then j = j + 2
        elseif d == "'" then j = (find(s, "'", j + 1, true) or n) + 1
        elseif d == '"' then local k = j + 1 while k <= n and sub(s, k, k) ~= '"' do if sub(s, k, k) == "\\" then k = k + 1 end k = k + 1 end j = k + 1
        else j = j + 1 end
      end
      o[#o + 1] = sub(s, i, j - 1) i = j
    end
  end
  return o
end
local function splitby(s, sep)
  local o = {}
  if sep == "" then return chars(s) end
  local i = 1
  while true do local a, b = find(s, sep, i, true)
    if not a then o[#o + 1] = sub(s, i) break end
    o[#o + 1] = sub(s, i, a - 1) i = b + 1 end
  return o
end
-- (after p: print's escapes, or $name alone for that variable's value as it is)
local function flagarg(S, f, p)
  local a = f[2] or ""
  if not p then return a end
  local n = match(a, "^%$([%a_][%w_]*)$")
  if n then local v = X.scalar(S, n) return v or "" end
  return (escapes(a))
end
-- (n): runs of digits anywhere in the words compare as numbers, a6 < a17 < a117
local function numsort(a, b)
  local i, j = 1, 1
  while i <= #a and j <= #b do
    local da, db = match(a, "^%d+", i), match(b, "^%d+", j)
    if da and db then
      local ta, tb = gsub(da, "^0+", ""), gsub(db, "^0+", "")
      if #ta ~= #tb then return #ta < #tb end
      if ta ~= tb then return ta < tb end
      i, j = i + #da, j + #db
    else
      local ca, cb = sub(a, i, i), sub(b, j, j)
      if ca ~= cb then return ca < cb end
      i, j = i + 1, j + 1
    end
  end
  if #a - i ~= #b - j then return #a - i < #b - j end
  return a < b
end

-- the word of ${x-word} and friends: its fragments as a value (a list when it is one)
local function flatten(fr, o)
  o = o or {}
  for _, f in ipairs(fr) do if f[1] == 6 then flatten(f[2], o) else o[#o + 1] = f end end
  return o
end
local function wordval(S, fr)
  fr = flatten(fr)
  if #fr == 1 and (fr[1][1] == 4 or fr[1][1] == 5) then return table.move(fr[1][2], 1, #fr[1][2], 1, {}) end
  local a = {}
  local listy = false
  for _, f in ipairs(fr) do if f[1] == 4 or f[1] == 5 then listy = true end end
  if listy then R.fields(S, a, fr) return a end
  return R.str(S, fr)
end
local function isnull(v, colon)
  if v == nil then return true end
  if not colon then return false end
  if type(v) == "table" then return #v == 0 end
  return v == ""
end
local function perel(v, f) if type(v) == "table" then local o = {} for i, x in ipairs(v) do o[i] = f(x) end return o end if v == nil then return nil end return f(v) end

-- assignment from ${x=word}, ${(A)x=word}
local function assign(S, n, v, arr)
  if type(v) == "table" or arr then
    local l = type(v) == "table" and v or {v}
    X.setarr(S, n, false, function() return l end)
  else X.assign(S, n, nil, false, v) end
end

-- ${...}: the value, after flags, subscripts, operators and modifiers (q: in double quotes)
function Z.val(S, sp, q, inner)
  local F = {}
  local fl = sp.fl
  if fl then for _, f in ipairs(fl) do local c = f[1]
    if c == "q" then F.q = (F.q or 0) + 1
    elseif c == "-" or c == "+" then if F.q then F.q = c end
    elseif c == "o" or c == "O" or c == "i" or c == "n" or c == "a" then F[c] = true F.sort = true
    elseif c == "%" then refuse(S, "parameter flag (%), prompt expansion")
    elseif c == "Z" or c == "_" or c == "X" or c == "V" or c == "D" or c == "B" or c == "E" or c == "N" or c == "S" or c == "I" or c == "b" or c == "m" or c == "*" or c == "!" or c == "#" or c == "w" or c == "W" or c == "g" then
      if c == "X" or c == "V" or c == "D" or c == "b" or c == "m" or c == "w" or c == "W" or c == "#" then F[c] = true else refuse(S, "parameter flag (" .. c .. ")") end
    elseif find("@AfFkvjsplruUULCcQzPte0M", c, 1, true) then F[c] = f
    else refuse(S, "parameter flag (" .. c .. ")") end
  end end
  local v
  local name = sp.n
  if sp.inner then v = sp.inner(S)
  else v = Z.get(S, name) end
  -- (an unquoted nested $(cmd) is its output split at IFS, an array: ${$(md5sum f)[1]}; quoted it stays one string)
  if sp.csub and not q and type(v) == "string" then
    local w, ng = {}, S.opts.noglob
    S.opts.noglob = true
    local ok, e = pcall(R.fields, S, w, {{2, v}})
    S.opts.noglob = ng
    if not ok then error(e, 0) end
    v = w
  end
  local subs = sp.subs
  if F.P then
    -- (at the outer level the subscript comes first: ${(P)n[2]} is the parameter named by n's second character)
    if subs and not sp.inner then for _, f in ipairs(subs) do v = subscript(S, v, f(S), name, F) end subs = nil end
    if type(v) == "table" then refuse(S, "(P) on an array") end
    if v ~= nil then name = v v = Z.get(S, v) end
  end
  if sp.plus then
    if not subs then return v ~= nil and "1" or "0" end
  end
  if v == nil and S.opts.nounset and not sp.op and not sp.plus and name and name ~= "" then
    say(S, name .. ": parameter not set") X.exitnow(S, 1, {err = true})
  end
  -- (KSH_ARRAYS: $a is its first element)
  local at = false
  -- (the positional parameters whole, $@ $* $argv or with [@]: an offset ${@:n} counts $0 as the 0th)
  local posall = not sp.inner and (name == "@" or name == "*" or name == "argv")
  if posall and subs then for _, f in ipairs(subs) do local s = f(S) if s ~= "@" and s ~= "*" then posall = false end end end
  if type(v) == "table" and not v.special and not subs and not sp.inner and ksh(S) and name and name ~= "@" and name ~= "*" and name ~= "argv" and not v.keys then v = v[1] end
  if subs then
    for _, f in ipairs(subs) do
      local s = f(S)
      local isa
      v, isa = subscript(S, v, s, name, F)
      at = isa and s == "@"
      if not isa and type(v) == "table" and not v.keys then end
    end
    if sp.plus then return v ~= nil and "1" or "0" end
  end
  if type(v) == "table" and v.special then v = specialall(S, v.special) end
  if F.t then return v == nil and "" or Z.ptype(S, name, v), false end
  -- (a nested ${(P)n} that names an associative array: the array itself, for the enclosing subscript)
  if inner and type(v) == "table" and v.keys and not sp.op and not sp.len and not sp.mods then
    local only = true for c in pairs(F) do if c ~= "P" then only = false end end
    if only then return v end
  end
  -- associative arrays: values, keys or both
  if type(v) == "table" and v.keys then
    local k = F.k local vv = F.v
    if k and vv then local o = {} for i, key in ipairs(v.keys) do o[#o + 1] = key o[#o + 1] = v[i] end v = o
    elseif k then v = table.move(v.keys, 1, #v.keys, 1, {})
    else local o = {} for i = 1, #v do o[i] = v[i] end v = o end
  end
  if name == "@" then at = true end
  if F["@"] then at = true end
  -- double quotes: an array becomes one word, unless (@) or [@] keep it
  -- (a nested substitution's words are joined by the enclosing level, not here)
  -- (an offset ${a[*]:1:2} takes elements first, then the words are joined)
  local function qjoin() if q and not inner and type(v) == "table" and not at and not sp.len then v = concat(v, F.j and flagarg(S, F.j, F.p) or F.F and "\n" or ifs1(S)) end end
  if sp.op ~= "sub" then qjoin() end
  -- operators
  local op = sp.op
  if op == "-" then if isnull(v, sp.colon) then v = wordval(S, sp.w(S)) end
  elseif op == "+" then if isnull(v, sp.colon) then v = (type(v) == "table" or q) and {} or nil if q and not at then v = "" end else v = wordval(S, sp.w(S)) end
  elseif op == "=" then
    if (sp.colon == 2 and true) or isnull(v, sp.colon) then
      local w = wordval(S, sp.w(S))
      if F.A then if type(w) ~= "table" then w = {w} end assign(S, name, w, true) else if type(w) == "table" then w = concat(w, " ") end assign(S, name, w) end
      v = w
    end
  elseif op == "?" then
    if isnull(v, sp.colon) then
      local m = R.str(S, sp.w(S))
      say(S, (name or "") .. ": " .. (m ~= "" and m or "parameter null or not set"))
      X.exitnow(S, 1, {err = true})
    end
  elseif op == "#" or op == "##" or op == "%" or op == "%%" then
    local p = sp.w(S)
    if F.M then
      v = perel(v, function(x) local t = X.trim(S, x, op, p) if op == "#" or op == "##" then return sub(x, 1, #x - #t) end return sub(x, #t + 1) end)
    else v = perel(v, function(x) return X.trim(S, x, op, p) end) end
  elseif op == ":#" then
    local p = sp.w(S)
    local keep = F.M and true or false
    if type(v) == "table" then local o = {} for _, x in ipairs(v) do if pmatch(S, p, x) == keep then o[#o + 1] = x end end v = o
    elseif v ~= nil then if pmatch(S, p, v) ~= keep then v = "" end end
  elseif op == ":^" or op == ":^^" then
    -- (zip: one element of each in turn; :^^ repeats the shorter one)
    local other = Z.get(S, sp.w2n) if type(other) ~= "table" then other = other and {other} or {} end
    local mine = type(v) == "table" and v or (v and {v} or {})
    local n = op == ":^" and math.min(#mine, #other) or ((#mine == 0 or #other == 0) and 0 or math.max(#mine, #other))
    local o = {}
    for k = 1, n do o[#o + 1] = mine[(k - 1) % #mine + 1] o[#o + 1] = other[(k - 1) % #other + 1] end
    v = o
  elseif op == ":|" or op == ":*" then
    local other = Z.get(S, sp.w2n) if type(other) ~= "table" then other = other and {other} or {} end
    local set = {} for _, x in ipairs(other) do set[x] = true end
    local keep = op == ":*"
    if type(v) == "table" then local o = {} for _, x in ipairs(v) do if (set[x] or false) == keep then o[#o + 1] = x end end v = o
    elseif v ~= nil then if (set[v] or false) ~= keep then v = "" end end
  elseif op and sub(op, 1, 1) == "/" then
    local p = sp.w(S)
    local r = sp.w2 and sp.w2(S) or ""
    r = gsub(r, "[\\&]", "\\%0")
    local bop = op == "/" and "/" or op
    v = perel(v, function(x) return X.replace(S, x, bop, p, r) end)
  elseif op == "sub" then
    local off = arith(S, sp.off(S))
    local len = sp.len2 and arith(S, sp.len2(S))
    local function cut(list, n)
      local i = off >= 0 and off + 1 or n + 1 + off
      if i < 1 then i = 1 end
      local j = len and (len >= 0 and i + len - 1 or n + len) or n
      local o = {} for k = i, j do o[#o + 1] = list[k] end return o
    end
    if type(v) == "table" and posall then v = table.move(v, 1, #v, 2, {Z.get(S, "0")}) end
    if type(v) == "table" then v = cut(v, #v) qjoin()
    elseif v ~= nil then local cs = chars(v) v = concat(cut(cs, #cs)) end
  end
  if sp.mods then v = mods(S, v, sp.mods) end
  -- length
  if sp.len then
    if type(v) == "table" then
      if F.c then local n = 0 for _, x in ipairs(v) do n = n + #chars(x) end v = tostring(n + #v - 1 > 0 and n + #v - 1 or n)
      else v = tostring(#v) end
    elseif F.w or F.W then
      -- (w): words, split at IFS (or the (s) separator); (W) counts the empty ones between separators too
      local x = v or "" local n = 0
      if F.s then n = 0 for _, y in ipairs(splitby(x, flagarg(S, F.s, F.p))) do if y ~= "" or F.W then n = n + 1 end end
      else local ifs = Z.get(S, "IFS") if type(ifs) ~= "string" then ifs = " \t\n\0" end
        local cls = "[^" .. gsub(ifs, "[%]%%%^%-]", "%%%0") .. "]+" for _ in x:gmatch(cls) do n = n + 1 end end
      v = tostring(n)
    else v = tostring(#chars(v or "")) end
  end
  -- joining, then splitting
  -- (#): each value evaluated arithmetically, the character with that code
  if F["#"] then v = perel(v, function(x) local c = math.tointeger(X.arith(S, x)) or 0 return c >= 0 and c < 0x110000 and utf8.char(c) or "" end) end
  if F.j and type(v) == "table" then v = concat(v, flagarg(S, F.j, F.p)) end
  if F.F and type(v) == "table" then v = concat(v, "\n") end
  local split = false
  if F.s or F.f or F["0"] or F.z then
    local function sp1(x)
      if F.f then return splitby(x, "\n") elseif F["0"] then return splitby(x, "\0") elseif F.z then return zsplit(x) end
      return splitby(x, flagarg(S, F.s, F.p))
    end
    if type(v) == "table" then local o = {} for _, x in ipairs(v) do for _, y in ipairs(sp1(x)) do o[#o + 1] = y end end v = o
    elseif v ~= nil then v = sp1(v) end
    split = true
    -- (outside double quotes the empty words go at once: an enclosing subscript does not see them)
    if not q and type(v) == "table" then local o = {} for _, x in ipairs(v) do if x ~= "" then o[#o + 1] = x end end v = o end
    if q and not at then at = "split" end
  end
  -- case
  if F.U then v = perel(v, function(x) return Z.case(S, x, "u") end) elseif F.L then v = perel(v, function(x) return Z.case(S, x, "l") end)
  elseif F.C then v = perel(v, function(x) return Z.case(S, x, "C") end) end
  if F.e then v = perel(v, function(x) return X.wordexp(S, x) end) end
  if F.Q then v = perel(v, unquote) end
  if F.q then if v == nil then v = "" end v = perel(v, function(x) return quote(x, F.q) end) end
  -- type
  if F.t then v = v == nil and "" or Z.ptype(S, name, v) end
  -- ordering and uniqueness
  if (F.sort or F.n) and type(v) == "table" then
    local o = table.move(v, 1, #v, 1, {})
    if F.a then if F.O then local r2 = {} for i = #o, 1, -1 do r2[#r2 + 1] = o[i] end o = r2 end
    else
      local lt = F.n and numsort or function(a, b) return a < b end
      if F.i then local l0 = lt lt = function(a, b) local la, lb = a:lower(), b:lower() if la == lb then return l0(a, b) end return l0(la, lb) end end
      if F.O then local l1 = lt sort(o, function(a, b) return l1(b, a) end) else sort(o, lt) end
    end
    v = o
  end
  if F.u and type(v) == "table" then local seen, o = {}, {} for _, x in ipairs(v) do if not seen[x] then seen[x] = true o[#o + 1] = x end end v = o end
  -- padding
  if F.l or F.r then
    local f = F.l or F.r
    local n = arith(S, f[2] or "0")
    local fill1 = f[3] and escapes(f[3]) or " "
    if fill1 == "" then refuse(S, "padding with an empty fill string") end
    local fill2 = f[4] and escapes(f[4]) or ""
    v = perel(v, function(x)
      local cs = chars(x)
      if F.l then
        if #cs >= n then return concat(cs, "", #cs - n + 1, #cs) end
        local need = n - #cs
        local pre = sub(fill2, 1, need) need = need - #chars(pre)
        local pad = need > 0 and rep(fill1, need // #fill1 + 1) or ""
        return sub(pad, 1, need) .. pre .. x
      else
        if #cs >= n then return concat(cs, "", 1, n) end
        local need = n - #cs
        local post = sub(fill2, 1, need) need = need - #chars(post)
        local pad = need > 0 and rep(fill1, need // #fill1 + 1) or ""
        return x .. post .. sub(pad, 1, need)
      end
    end)
  end
  if q and type(v) == "table" and not at then v = concat(v, ifs1(S)) end
  -- (a nested ${=x} gives its words to the enclosing level: ${(u)${=x}})
  if inner and sp.split and type(v) == "string" then
    local o = {} for w in v:gmatch("[^ \t\n]+") do o[#o + 1] = w end v = o
  end
  return v, at
end

-- ${...} as fragments of a word
function Z.pe(S, sp, q)
  local v, at = Z.val(S, sp, q)
  if q then
    -- (an explicit ${=x} splits inside double quotes too: "a ${=x}b" is two words)
    if sp.split and v ~= nil then
      local ifs = X.scalar(S, "IFS") if ifs == nil then ifs = " \t\n" end
      local cls = "[" .. gsub(ifs, "[%%%]%[%^%-]", "%%%0") .. "]+"
      local o = {}
      for _, x in ipairs(type(v) == "table" and v or {v}) do
        if ifs == "" then o[#o + 1] = x else for w in gsub(x, cls, "\0"):gmatch("[^%z]+") do o[#o + 1] = w end end
      end
      return {{4, o}}
    end
    if type(v) == "table" then return {{4, v}} end
    return {{3, v or ""}}
  end
  local split = sp.split if split == nil then split = opt(S, "shwordsplit") end
  local glob = sp.glob if glob == nil then glob = opt(S, "globsubst") end
  -- (${^a}, RC_EXPAND_PARAM: the word is made once per element; Z.fields does it)
  local rc = sp.rc if rc == nil then rc = opt(S, "rcexpandparam") end
  if rc and type(v) == "table" and not split and not glob then
    local o = {} for _, x in ipairs(v) do if x ~= "" then o[#o + 1] = x end end
    return {{4, o, rc = true}}
  end
  if type(v) == "table" then
    if split then return {{5, v}} end
    local o = {} for _, x in ipairs(v) do if x ~= "" then o[#o + 1] = x end end
    if glob then local f = {} for i, x in ipairs(o) do if i > 1 then f[#f + 1] = {4, {"", ""}} end f[#f + 1] = {1, x} end
      return #f > 0 and f or {{4, {}}} end
    return {{4, o}}
  end
  if v == nil or v == "" then return {{4, {}}} end
  if split then return {{2, v}} end
  if glob then return {{1, v}} end
  return {{4, {v}}}
end

-- patterns -------------------------------------------------------------------------------------------------
-- zsh's pattern text for bash's matcher: a bare group (a|b) is @(a|b); with EXTENDED_GLOB, ^x is !(x), x# and x##
-- repeat; (#i) and (#I) turn case-insensitive matching on and off (letters made classes, [aA]); <a-b> is a group of
-- digit patterns; ~ outside globbing and the other glob flags are refused
-- (the digit patterns of the numbers lo..hi, all of n digits: lo and hi strings of that length)
local function samelen(lo, hi, o)
  if lo == hi then o[#o + 1] = lo return end
  local n = #lo
  if find(lo, "^0*$") and find(hi, "^9*$") then o[#o + 1] = rep("[0-9]", n) return end
  local a, b = sub(lo, 1, 1), sub(hi, 1, 1)
  if a == b then local t = {} samelen(sub(lo, 2), sub(hi, 2), t) for _, x in ipairs(t) do o[#o + 1] = a .. x end return end
  local rlo, rhi = sub(lo, 2), sub(hi, 2)
  local function cls(x, y) return x == y and x or "[" .. x .. "-" .. y .. "]" end
  if find(rlo, "^0*$") and find(rhi, "^9*$") then o[#o + 1] = cls(a, b) .. rep("[0-9]", n - 1) return end
  local t = {} samelen(rlo, rep("9", n - 1), t) for _, x in ipairs(t) do o[#o + 1] = a .. x end
  if byte(b) - byte(a) > 1 then o[#o + 1] = cls(char(byte(a) + 1), char(byte(b) - 1)) .. rep("[0-9]", n - 1) end
  t = {} samelen(rep("0", n - 1), rhi, t) for _, x in ipairs(t) do o[#o + 1] = b .. x end
end
-- <lo-hi> (either may be empty): a number in that range, leading zeros allowed, as zsh matches it
local function numrange(lo, hi)
  if lo == "" and hi == "" then return "+([0-9])" end
  local a = tonumber(lo ~= "" and lo or "0") or 0
  local b = hi ~= "" and tonumber(hi) or nil
  local o = {}
  local la = #tostring(a)
  local top = b and #tostring(b) or la
  if not b or a <= b then
    for d = la, top do
      local x = d == la and tostring(a) or "1" .. rep("0", d - 1)
      local y = (b and d == top) and tostring(b) or rep("9", d)
      samelen(x, y, o)
    end
  end
  if not b then o[#o + 1] = "[1-9]" .. rep("[0-9]", la) .. "*([0-9])" end
  if #o == 0 then return "!(*)" end
  return "*(0)@(" .. concat(o, "|") .. ")"
end
-- a bracket expression under (#i): each letter with its other case, a-z with A-Z
local function cibr(t)
  local o, i = {}, 1
  local h = match(t, "^%[[!^]?%]?") o[1] = h i = #h + 1
  while i <= #t do
    local cl = match(t, "^%[:%a+:%]", i)
    local r1, r2 = match(t, "^(%a)%-(%a)", i)
    if cl then o[#o + 1] = cl i = i + #cl
    elseif r1 then o[#o + 1] = r1 .. "-" .. r2
      if r1:lower() == r1 and r2:lower() == r2 then o[#o + 1] = r1:upper() .. "-" .. r2:upper()
      elseif r1:upper() == r1 and r2:upper() == r2 then o[#o + 1] = r1:lower() .. "-" .. r2:lower() end
      i = i + 3
    else local c = sub(t, i, i) o[#o + 1] = c
      if c ~= "]" and match(c, "%a") then o[#o + 1] = c:lower() == c and c:upper() or c:lower() end
      i = i + 1 end
  end
  return concat(o)
end
local function zp(S, s)
  if not find(s, "[(^#~<]") then return s end
  local eg = opt(S, "extendedglob")
  local o, i, n = {}, 1, #s
  local segstart = true
  local ci, cis = false, {}
  local function lit(x) if ci and match(x, "^%a$") then return "[" .. x:lower() .. x:upper() .. "]" end return x end
  while i <= n do
    local c = sub(s, i, i)
    if c == "\\" then local d = sub(s, i + 1, i + 1) o[#o + 1] = (ci and match(d, "^%a$")) and lit(d) or sub(s, i, i + 1) i = i + 2 segstart = false
    elseif c == "[" then local e = find(s, "]", i + 2, true) if e then o[#o + 1] = ci and cibr(sub(s, i, e)) or sub(s, i, e) i = e + 1 else o[#o + 1] = c i = i + 1 end segstart = false
    elseif c == "(" and eg and match(s, "^%(#[iI]%)", i) then ci = sub(s, i + 2, i + 2) == "i" i = i + 4
    elseif c == "(" then
      if eg and sub(s, i + 1, i + 1) == "#" then refuse(S, "glob flags " .. (match(s, "^%(#[^)]*%)", i) or "(#...)")) end
      local prev = o[#o]
      if not (prev and match(prev, "[@!%+%?%*]$") and not match(prev, "\\[@!%+%?%*]$")) or prev == "*" or prev == "?" then o[#o + 1] = "@" end
      cis[#cis + 1] = ci
      o[#o + 1] = c i = i + 1 segstart = false
    elseif c == ")" and #cis > 0 then ci = table.remove(cis) o[#o + 1] = c i = i + 1 segstart = false
    elseif c == "^" and eg and segstart then
      local e = find(s, "/", i + 1, true) or n + 1
      local inner = sub(s, i + 1, e - 1)
      if ci then inner = "(#i)" .. inner end
      o[#o + 1] = "!(" .. zp(S, inner) .. ")" i = e
    elseif c == "#" and eg and #o > 0 then
      local prev = table.remove(o)
      if sub(s, i + 1, i + 1) == "#" then o[#o + 1] = "+(" .. prev .. ")" i = i + 2 else o[#o + 1] = "*(" .. prev .. ")" i = i + 1 end
    elseif c == "~" and eg and i > 1 then refuse(S, "pattern exclusion (~) outside globbing")
    elseif c == "<" and match(s, "^<%d*%-%d*>", i) then
      local m, lo, hi = match(s, "^(<(%d*)%-(%d*)>)", i)
      o[#o + 1] = numrange(lo, hi) i = i + #m segstart = false
    else o[#o + 1] = lit(c) i = i + 1 segstart = c == "/" end
  end
  return concat(o)
end
zpat = zp
Z.zp = zp
-- a pattern word (case arms, [[ == ]], ${x#pat}): R.pat's text, translated
function Z.pat(S, fr, cs)
  local p, anc, hq = R.pat(S, fr, cs)
  return zp(S, p), anc, hq
end

-- globbing: qualifiers *(.) *(/) *(N) *(om[1]), **/, NOMATCH, NULL_GLOB ------------------------------------
local function quals(S, qs)
  -- (alts: the tests of each comma-separated part; a file is taken when all of one part's tests pass)
  local Q = {alts = {{}}, text = qs}
  local i, n = 1, #qs
  -- (^ negates every qualifier after it up to the next comma, N, D and n too)
  local neg = false
  local function test(f) local ng = neg local ts = Q.alts[#Q.alts] ts[#ts + 1] = function(p, st, lst) local r = f(p, st, lst) if ng then return not r end return r end end
  local function bit(b) test(function(_, st) return st ~= nil and st.mode & b ~= 0 end) end
  while i <= n do
    local c = sub(qs, i, i) i = i + 1
    if c == "^" then neg = not neg
    elseif c == "-" then Q.follow = not Q.follow
    elseif c == "N" then Q.null = not neg
    elseif c == "D" then Q.dots = not neg
    elseif c == "n" then Q.numeric = not neg
    elseif c == "." then test(function(_, st) return st and st.type == "f" end)
    elseif c == "/" then test(function(_, st) return st and st.type == "d" end)
    elseif c == "@" then test(function(_, _, lst) return lst and lst.type == "l" end)
    elseif c == "=" then test(function(_, st) return st and st.type == "s" end)
    elseif c == "p" then test(function(_, st) return st and st.type == "p" end)
    elseif c == "%" then local d = sub(qs, i, i) if d == "b" or d == "c" then i = i + 1 end test(function(_, st) return st and (st.type == "b" or st.type == "c") and (d ~= "b" or st.type == "b") and (d ~= "c" or st.type == "c") end)
    elseif c == "*" then test(function(p, st) return st and st.type == "f" and vp.access(p, "x") end)
    elseif c == "r" or c == "w" or c == "x" then test(function(p) return vp.access(p, c) end)
    elseif c == "F" then
      -- (a directory with any entry in it, dot files too)
      test(function(p, st)
        if not st or st.type ~= "d" then return false end
        for _, e in ipairs(vp.readdir(p) or {}) do if e ~= "." and e ~= ".." then return true end end
        return false
      end)
    elseif c == "U" then test(function(_, st) return st ~= nil and st.own end)
    elseif c == "G" then test(function(_, st) return st ~= nil and st.grp end)
    elseif c == "R" then bit(4) elseif c == "W" then bit(2) elseif c == "X" then bit(1)
    elseif c == "A" then bit(32) elseif c == "I" then bit(16) elseif c == "E" then bit(8)
    elseif c == "s" then bit(2048) elseif c == "S" then bit(1024) elseif c == "t" then bit(512)
    elseif c == "Y" then
      local num = match(qs, "^%d+", i) if not num then refuse(S, "glob qualifier Y without a number") end
      i = i + #num Q.limit = tonumber(num)
    elseif c == "o" or c == "O" then
      local k = sub(qs, i, i) i = i + 1
      if not find("nLmacdN", k, 1, true) then refuse(S, "glob qualifier o" .. k) end
      if k == "N" then Q.sort = nil else Q.sort = {k, c == "O"} end
    elseif c == "[" then
      local e = find(qs, "]", i, true) if not e then refuse(S, "glob qualifier [") end
      local a, b = match(sub(qs, i, e - 1), "^([^,]*),?(.*)$")
      Q.sel = {arith(S, a), b ~= "" and arith(S, b) or nil}
      i = e + 1
    elseif c == ":" then
      local ms = {}
      local rest = sub(qs, i - 1)
      for m in rest:gmatch(":(%a)") do ms[#ms + 1] = {m} end
      Q.mods = ms i = n + 1
    elseif c == "m" or c == "a" or c == "c" or c == "L" then
      -- (times: m, a, c in days, or M w h m s units; L size in bytes, or k m p: [-+]n, less or more than n, else exactly)
      local unit = match(sub(qs, i, i), c == "L" and "^[kKmMpP]$" or "^[Mwhms]$") if unit then i = i + 1 end
      local cmp = match(sub(qs, i, i), "^[-+]$") if cmp then i = i + 1 end
      local num = match(qs, "^%d+", i) if not num then refuse(S, "glob qualifier " .. c .. " without a number") end
      i = i + #num num = tonumber(num)
      local field = c == "m" and "mtime" or c == "a" and "atime" or c == "c" and "ctime" or "size"
      local div
      if c == "L" then div = ({k = 1024, K = 1024, m = 1048576, M = 1048576, p = 512, P = 512})[unit or ""] or 1
      else div = ({M = 2592000, w = 604800, h = 3600, m = 60, s = 1})[unit or ""] or 86400 end
      local now = os.time()
      test(function(_, st)
        if not st or not st[field] then return false end
        local x = c == "L" and st.size or (now - st[field])
        local q = c == "L" and math.ceil(x / div) or math.floor(x / div)
        if cmp == "-" then return q < num elseif cmp == "+" then return q > num end
        return q == num
      end)
    elseif c == "," then Q.alts[#Q.alts + 1] = {} neg = false
    else refuse(S, "glob qualifier " .. c) end
  end
  return Q
end
-- the trailing (...) of a glob word, as qualifiers: none with a | in it (that is a group), nor (#...)
local function qualsplit(s)
  if sub(s, -1) ~= ")" then return nil end
  local d, i = 0, #s
  while i >= 1 do local c = sub(s, i, i)
    if c == ")" then d = d + 1 elseif c == "(" then d = d - 1 if d == 0 then break end end
    i = i - 1 end
  if i < 1 then return nil end
  local inner = sub(s, i + 1, -2)
  if find(inner, "|", 1, true) or sub(inner, 1, 1) == "#" then return nil end
  if i > 1 and sub(s, i - 1, i - 1) == "\\" then return nil end
  return sub(s, 1, i - 1), inner
end
-- NUMERIC_GLOB_SORT's order: runs of digits compared as numbers
local function nless(a, b)
  local i, n = 1, math.min(#a, #b)
  while i <= n and byte(a, i) == byte(b, i) do i = i + 1 end
  if i > n then return #a < #b end
  while i > 1 and find(sub(a, i - 1, i - 1), "%d") do i = i - 1 end
  local da, db = match(a, "^%d+", i), match(b, "^%d+", i)
  if da and db then
    da, db = match(da, "^0*(.-)$"), match(db, "^0*(.-)$")
    if #da ~= #db then return #da < #db end
    if da ~= db then return da < db end
  end
  return a < b
end
-- the fields of one word, as zsh globs them
function Z.fields(S, out, fr)
  fr = flatten(fr)
  for k, f in ipairs(fr) do
    if f.rc then
      for _, x in ipairs(f[2]) do
        local one = {} for j, g in ipairs(fr) do one[j] = g end
        one[k] = {4, {x}}
        Z.fields(S, out, one)
      end
      return
    end
  end
  -- (brace expansion comes after parameter expansion in zsh: {1..$n}, {${#a}..1}; the ranges not seen at compile time)
  if not (S.optoff and S.optoff.braceexpand) then
    for k1, f in ipairs(fr) do
      local b1 = f[1] == 1 and find(f[2], "{[^{}]*$")
      if b1 then
        local mid = {sub(f[2], b1 + 1)}
        for k2 = k1 + 1, #fr do local g = fr[k2]
          local e2 = g[1] == 1 and find(g[2], "}", 1, true)
          if e2 then
            mid[#mid + 1] = sub(g[2], 1, e2 - 1)
            local a1, a2, st = match(concat(mid), "^(%-?%d+)%.%.(%-?%d+)%.?%.?(%-?%d*)$")
            if not a1 then break end
            a1, a2, st = tonumber(a1), tonumber(a2), math.abs(tonumber(st) or 1)
            if st == 0 then st = 1 end
            if math.abs(a2 - a1) / st > 100000 then break end
            local pre = {} for j = 1, k1 - 1 do pre[j] = fr[j] end pre[#pre + 1] = {1, sub(f[2], 1, b1 - 1)}
            local post = {{1, sub(g[2], e2 + 1)}} for j = k2 + 1, #fr do post[#post + 1] = fr[j] end
            for x = a1, a2, a1 <= a2 and st or -st do
              local one = {} for _, h in ipairs(pre) do one[#one + 1] = h end
              one[#one + 1] = {3, tostring(x)}
              for _, h in ipairs(post) do one[#one + 1] = h end
              Z.fields(S, out, one)
            end
            return
          end
          local v = g[2]
          if type(v) == "table" then if #v ~= 1 then break end v = v[1] end
          mid[#mid + 1] = v
        end
      end
    end
  end
  local Q
  local last = fr[#fr]
  if last and last[1] == 1 and opt(S, "bareglobqual") and not S.opts.noglob then
    local head, qs = qualsplit(last[2])
    if head then
      local pre = {} for k = 1, #fr - 1 do pre[k] = fr[k] end
      local pat = {} for _, f in ipairs(pre) do if f[1] == 1 then pat[#pat + 1] = f[2] end end pat[#pat + 1] = head
      if R.ispat(concat(pat), true) or qs == "N" or match(qs, "^[%.%/@=p%*rwxNDon%^%-%+%[%],:OLmacdkKMwhsP%d%%FUGRWXAIEStY]+$") then
        Q = quals(S, qs)
        fr = pre fr[#fr + 1] = {1, head}
      end
    end
  end
  -- (EXTENDED_GLOB: pat~excl, the matches of pat that excl does not match)
  local excl
  if opt(S, "extendedglob") then
    for k, f in ipairs(fr) do
      local t = f[1] == 1 and find(f[2], "~", 2, true)
      if t and not (k == 1 and t == 1) then
        local right = {sub(f[2], t + 1)}
        for j = k + 1, #fr do local g = fr[j] local v = type(g[2]) == "table" and concat(g[2], " ") or g[2] right[#right + 1] = g[1] == 1 and v or gsub(v, "[%*%?%[%]\\()|]", "\\%0") end
        local left = {} for j = 1, k - 1 do left[j] = fr[j] end
        if t > 1 then left[#left + 1] = {1, sub(f[2], 1, t - 1)} end
        fr = left excl = zp(S, concat(right))
        break
      end
    end
  end
  -- the pattern text: bare groups and EXTENDED_GLOB operators made bash's
  for k, f in ipairs(fr) do if f[1] == 1 and find(f[2], "[(^#~<]") then fr[k] = {1, zp(S, f[2])} end end
  local sh = S.shopt
  local snull, sfail, sdot, sstar, seg, szg = sh.nullglob, sh.failglob, sh.dotglob, sh.globstar, sh.extglob, sh.zglob
  sh.nullglob = true sh.failglob = false sh.globstar = true sh.extglob = true sh.zglob = true
  if Q and Q.dots then sh.dotglob = true end
  local got = {}
  local ok, e = pcall(R.fields, S, got, fr)
  sh.nullglob, sh.failglob, sh.dotglob, sh.globstar, sh.extglob, sh.zglob = snull, sfail, sdot, sstar, seg, szg
  if not ok then error(e, 0) end
  if excl then local o = {} for _, x in ipairs(got) do if not pmatch(S, excl, x) then o[#o + 1] = x end end got = o end
  if #got == 0 then
    -- a pattern that matched nothing: NOMATCH's error, (N) or NULL_GLOB's nothing, or the word itself
    local lit = {}
    sh.nullglob = false sh.failglob = false
    local ok2, e2 = pcall(R.fields, S, lit, fr)
    sh.nullglob, sh.failglob = snull, sfail
    if not ok2 then error(e2, 0) end
    if #lit > 0 and not S.opts.noglob then
      if (Q and Q.null) or opt(S, "nullglob") or opt(S, "cshnullglob") then return out end
      if opt(S, "nomatch") then
        local t = {} for _, f in ipairs(flatten(fr)) do t[#t + 1] = type(f[2]) == "table" and concat(f[2], " ") or f[2] end
        say(S, "no matches found: " .. gsub(concat(t), "@%(", "(") .. (Q and "(" .. Q.text .. ")" or ""))
        error({k = "exit", n = 1, err = true, zerr = true}, 0)
      end
      for _, x in ipairs(lit) do out[#out + 1] = x end
    end
    return out
  end
  local numeric = opt(S, "numericglobsort")
  if Q and Q.numeric ~= nil then numeric = Q.numeric end
  if Q then
    local o = {}
    for _, p in ipairs(got) do
      local lst = vp.stat(p, true)
      local st = lst
      if lst and lst.type == "l" then st = vp.stat(p) end
      if Q.follow and lst and lst.type == "l" then lst = st end
      -- (a link is what it is, unless - follows it)
      local cur = Q.follow and st or lst
      -- (a word with qualifiers names files that exist, globbed or not)
      local okq = false
      if lst then
        for _, ts in ipairs(Q.alts) do
          local all = true
          for _, t in ipairs(ts) do if not t(p, cur, lst) then all = false break end end
          if all then okq = true break end
        end
      end
      if okq then o[#o + 1] = p end
    end
    if Q.sort then
      local k, desc = Q.sort[1], Q.sort[2]
      local key = {}
      for _, p in ipairs(o) do local st = vp.stat(p) or {}
        if k == "n" then key[p] = p elseif k == "L" then key[p] = st.size or 0 elseif k == "m" then key[p] = -(st.mtime or 0)
        elseif k == "a" then key[p] = -(st.atime or 0) elseif k == "c" then key[p] = -(st.ctime or 0) elseif k == "d" then local _, dd = gsub(p, "/", "") key[p] = -dd end end
      local idx = {} for i2, p in ipairs(o) do idx[p] = i2 end
      local lt = (k == "n" and numeric) and nless or function(x, y) return x < y end
      sort(o, function(a, b) local ka, kb = key[a], key[b] if ka == kb then return idx[a] < idx[b] end if desc then return lt(kb, ka) end return lt(ka, kb) end)
    elseif numeric then sort(o, nless) end
    if Q.sel then
      local a, b = Q.sel[1], Q.sel[2] or Q.sel[1]
      local nn = #o
      if a < 0 then a = nn + 1 + a end if b < 0 then b = nn + 1 + b end
      local sel = {} for k2 = math.max(a, 1), math.min(b, nn) do sel[#sel + 1] = o[k2] end o = sel
    end
    if Q.limit then for k2 = #o, Q.limit + 1, -1 do o[k2] = nil end end
    if Q.mods then o = mods(S, o, Q.mods) end
    if #o == 0 and not Q.null and not opt(S, "nullglob") and opt(S, "nomatch") then
      local t = {} for _, f in ipairs(fr) do t[#t + 1] = type(f[2]) == "table" and concat(f[2], " ") or f[2] end
      say(S, "no matches found: " .. gsub(concat(t), "@%(", "(") .. "(" .. Q.text .. ")")
      error({k = "exit", n = 1, err = true, zerr = true}, 0)
    end
    for _, x in ipairs(o) do out[#out + 1] = x end
    return out
  end
  if numeric then sort(got, nless) end
  for _, x in ipairs(got) do out[#out + 1] = x end
  return out
end

-- commands of the grammar --------------------------------------------------------------------------------------
-- { try } always { finally }: the second runs however the first ends (an error, return, exit, a signal)
function Z.always(S, body, fin)
  local ok, e = pcall(body, S)
  -- (the always block sees the status the try block left, a return's too; TRY_BLOCK_ERROR says whether it ended in an
  -- error)
  if not ok and type(e) == "table" and (e.k == "ret" or e.k == "exit") and tointeger(e.n) then S.st = e.n end
  local err = not ok and type(e) == "table" and (e.k == "abort" or e.err) and "1" or "0"
  if not (S.vars.TRY_BLOCK_ERROR or {}).ro then S.vars.TRY_BLOCK_ERROR = {v = err} end
  local st = S.st
  local ok2, e2 = pcall(fin, S)
  if not ok2 then error(e2, 0) end
  if not ok then error(e, 0) end
  S.st = st
end
function Z.count(S, w)
  local n = arith(S, w)
  return n
end
-- () { body } args: run at once, as a function of no name
function Z.anon(S, def, args)
  local a = args(S)
  local old = S.funcs["(anon)"]
  def(S)
  table.insert(a, 1, "(anon)")
  local ok, e = pcall(R.exec, S, a)
  S.funcs["(anon)"] = old
  if not ok then error(e, 0) end
end
-- assignment to a subscript: a[i,j]=(list), a[i]=(list), s[i]=x on a scalar, an index off the start.
-- Negative indices count from the end; a range that ends before the start inserts there; past the end pads with ''
local function zrange(i, j, len)
  if i < 0 then i = len + 1 + i end
  if j < 0 then j = len + 1 + j end
  if i < 1 then if j < 1 then return 1, 0 end i = 1 end
  if j > len then j = len end
  return i, j
end
local function splitix(S, ix)
  local d, k = 0, 1
  for p = 1, #ix do local c = sub(ix, p, p)
    if c == "(" or c == "[" then d = d + 1 elseif c == ")" or c == "]" then d = d - 1
    elseif c == "," and d == 0 then return arith(S, sub(ix, 1, p - 1)), arith(S, sub(ix, p + 1)) end end
  local i = arith(S, ix)
  return i, i
end
-- whether X.tassign hands this one here: a range, a scalar's characters, an index before the start
function Z.wantsub(S, n, ix, append)
  if type(ix) ~= "string" or ix == "@" or ix == "*" or match(ix, "^%(") then return false end
  local r = S.vars[n]
  if r and (r.A or r.K) then return false end
  -- (s[i]+=x: inserted after i; a[i]+=x on an array adds to that element)
  if append then return type(Z.get(S, n)) ~= "table" or find(ix, ",", 1, true) ~= nil end
  if find(ix, ",", 1, true) then return true end
  local v = Z.get(S, n)
  if type(v) == "string" and r and r.v ~= nil then return true end
  if type(v) == "table" then local i = arith(S, ix) return i < 0 and -i > #v end
  return false
end
function Z.setsub(S, n, ix, vals, islist, append)
  local cur = Z.get(S, n)
  local i, j = splitix(S, ix)
  local function at(a, b, len) if append then local p = math.max(b, a - 1) + 1 if b < 1 and a == 1 then p = 1 end return p, p - 1 end return a, b end
  if type(cur) == "string" and S.vars[n] and S.vars[n].v ~= nil then
    if islist then say(S, n .. ": attempt to assign array value to non-array") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
    local cs = chars(cur)
    local a, b = at(zrange(i, j, #cs))
    -- (past the end: added at the end)
    if a > #cs + 1 then a = #cs + 1 end
    local o = concat(cs, "", 1, a - 1) .. (vals[1] or "") .. concat(cs, "", math.max(b + 1, a), #cs)
    X.assign(S, n, nil, false, o)
    return 0
  end
  local list = type(cur) == "table" and table.move(cur, 1, #cur, 1, {}) or {}
  if i == 0 and j == 0 and not find(ix, ",", 1, true) then say(S, n .. ": assignment to invalid subscript range") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
  local a, b = at(zrange(i, j, #list))
  local o = {}
  for k = 1, a - 1 do o[k] = list[k] or "" end
  for _, x in ipairs(vals) do o[#o + 1] = x end
  for k = math.max(b + 1, a), #list do o[#o + 1] = list[k] end
  X.setarr(S, n, false, function() return o end)
  return 0
end
function Z.slicearr(S, n, ix, append, arrfn)
  if type(ix) == "function" then ix = ix(S) end
  ix = Z.flagix(S, n, ix) or ix
  local r = S.vars[n]
  if r and (r.A or r.K) then say(S, n .. ": attempt to set slice of associative array") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
  local vals = {} for _, x in ipairs(arrfn(S)) do if type(x) ~= "table" then vals[#vals + 1] = x end end
  return Z.setsub(S, n, ix, vals, true, append)
end
-- path, cdpath, manpath: arrays tied to PATH, CDPATH, MANPATH; what is written to one is the other, joined by colons
Z.TIED = {path = "PATH", cdpath = "CDPATH", manpath = "MANPATH"}
-- (tied unless made a variable of its own: typeset -U path keeps the tie)
function Z.istied(S, n) local r = S.vars[n] return not r or r.tied or (r.a == nil and r.v == nil and not r.A) end
function Z.settied(S, n, append, e)
  local o = append and Z.get(S, n) or {}
  for _, x in ipairs(e) do if type(x) ~= "table" then o[#o + 1] = x end end
  if S.zuniq and S.zuniq[n] then local seen, u = {}, {} for _, x in ipairs(o) do if not seen[x] then u[#u + 1] = x seen[x] = true end end o = u end
  X.assign(S, Z.TIED[n], nil, false, concat(o, ":"))
end
-- path[i]=x, path[i,j]=x, path[i]+=x: the list changed and written back to PATH
function Z.settiedix(S, n, ix, v, append)
  if append and not find(ix, ",", 1, true) then
    local cur = Z.get(S, n) or {}
    local i = pos1(S, arith(S, ix), #cur)
    if i >= 1 then v = (cur[i] or "") .. v append = false end
  end
  return Z.setsub(S, n, ix, {v}, false, append)
end
-- functions[name]=body defines the function
function Z.setfunc(S, name, body)
  X.eval(S, name .. "() {\n" .. body .. "\n}", "functions", 0)
end
-- autoload: the function's file on $fpath is its body (zsh style), or defines it (a file that only defines it)
-- functions of zsh's library that this runtime has built in: there once autoloaded, as in zsh, and not before
Z.LIB = {["is-at-least"] = true}
-- an autoloaded function with no file on $fpath; zsh's completion and prompt systems are interactive
local NOLIB = {compinit = "the completion system", bashcompinit = "the completion system", compdef = "the completion system",
  promptinit = "prompt themes", compaudit = "the completion system"}
function Z.nofile(S, a)
  local name = a[1]
  if NOLIB[name] then refuse(S, name .. " (" .. NOLIB[name] .. ")") end
  vp.write(2, name .. ":1: " .. name .. ": function definition file not found\n")
  return 1
end
local zload
function Z.autoload(S, name)
  if Z.LIB[name] then return end
  -- (marked under a sticky emulation: loaded under it, and the function keeps it)
  local st = S.zfemu and S.zfemu[name]
  if not st or stickysame(st, S.zsticky) then zload(S, name) if st and S.funcs[name] then S.zfemu[name] = st end return end
  local snap, ost = snapshot(S), S.zsticky
  local ok, e = pcall(function() stickyset(S, st) S.zsticky = st zload(S, name) end)
  S.zsticky = ost
  restore(S, snap)
  if not ok then error(e, 0) end
  if S.funcs[name] then S.zfemu[name] = st end
end
function zload(S, name)
  local file = S.zauto[name]
  if file == true then
    local fp = Z.get(S, "fpath")
    if type(fp) ~= "table" then fp = {fp} end
    file = nil
    for _, d in ipairs(fp) do local p = d .. "/" .. name local st = vp.stat(p) if st and st.type == "f" then file = p break end end
  end
  if not file then return end
  local src = R.source(S, file)
  if not src then return end
  S.zauto[name] = nil
  -- (a file that holds only a definition of the function is run, which defines it; any other, a definition followed
  -- by a call of it too, is the function's body, run when it is called: loading never runs it, zsh)
  local body = src
  local defonly = (match(src, "^%s*" .. gsub(name, "%p", "%%%0") .. "%s*%(%)%s*{") or match(src, "^%s*function%s+" .. gsub(name, "%p", "%%%0") .. "%s"))
    and select(2, pcall(function()
      local p, n = R.frontend("bash").parse.new(src, {zsh = true}), {}
      while true do local l = p.one() if not l then break end for _, x in ipairs(l) do n[#n + 1] = x end if #n > 1 then return false end end
      return #n == 1 and n[1].t == "func" and n[1].n == name end)) == true
  if defonly then
    X.eval(S, src, file)
    if S.funcs[name] then return end
  end
  X.eval(S, name .. "() {\n" .. body .. "\n}", file, 0)
end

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
  if not fmt or find(fmt, "%%%d+%$") then return f(S, a) end
  -- (the kinds of the arguments one pass of the format takes: n an integer, d floating point, s text)
  local kinds = {}
  local j = 1
  while true do
    local p = find(fmt, "%", j, true) if not p then break end
    if sub(fmt, p + 1, p + 1) == "%" then j = p + 2 else
      local spec, conv = match(fmt, "^%%([-+ #0'I]*%*?%d*%.?%*?%d*[hlLqjzt]*)(.?)", p)
      for _ in spec:gmatch("%*") do kinds[#kinds + 1] = "n" end
      kinds[#kinds + 1] = find("diouxXc", conv, 1, true) and conv ~= "c" and conv ~= "" and "n" or find("eEfFgGaA", conv, 1, true) and conv ~= "" and "d" or "s"
      j = p + 1 + #spec + #conv
    end
  end
  if #kinds == 0 then return f(S, a) end
  local b, st = {}, 0
  for k = 1, i do b[k] = a[k] end
  for k = i + 1, #a do
    local x, kd = a[k], kinds[(k - i - 1) % #kinds + 1]
    if kd ~= "s" and not match(x, "^['\"]") then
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
      elseif c == "f" then local f = sub(x, k + 1) if f == "" then i = i + 1 f = a[i] end o.fmt = f k = #x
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
    -- (what zsh prints when none match is not settled here: refused rather than guessed)
    if #kept == 0 then refuse(S, "print -m with no argument matching") end
    args = kept
  end
  if o.R then o.r = not o.e end
  if o.o or o.O then local lt = function(x, y) if o.i then return x:lower() < y:lower() end return x < y end sort(args, lt) if o.O then local r2 = {} for k = #args, 1, -1 do r2[#r2 + 1] = args[k] end args = r2 end end
  -- print -C n: n columns, filled down (across with -a); every column but the last padded to its widest plus two
  if o.cols then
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
  if not o.r then for k, x in ipairs(args) do if not stopped then local s, c = escapes(x, true) args[k] = s if c then stopped = true for j = k + 1, #args do args[j] = nil end end end end end
  if o.D then for k, x in ipairs(args) do local h = R.get(S, "HOME") if h and h ~= "" and sub(x, 1, #h) == h and (sub(x, #h + 1, #h + 1) == "/" or #x == #h) then args[k] = "~" .. sub(x, #h + 1) end end end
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
    for _, o in ipairs(sets) do local n, pos = optname(o[1]) if not n then return bad(S, "emulate", "no such option: " .. o[1]) end st.sets[#st.sets + 1] = {n, (pos and o[2]) or (not pos and not o[2])} end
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
  local now = false
  while a[i] and match(a[i], "^[-+]") do local x = a[i]
    if x == "-X" or x == "+X" then now = x end
    if x == "--" then i = i + 1 break end
    i = i + 1 end
  if now == "-X" then
    local s = S.fstack and S.fstack[#S.fstack]
    local name = s and s.name
    if not name then return bad(S, "autoload", "-X: not in a function") end
    S.zauto[name] = true S.funcs[name] = nil Z.autoload(S, name)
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
    if not S.funcs[n] and (Z.LIB[n] or not B[n]) then S.zauto[n] = file Z.fdef(S, n) end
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
              elseif t.arg == "opt" and pos[j + 1] and sub(pos[j + 1], 1, 1) ~= "-" then got[#got + 1] = {t, {t.opt .. pos[j + 1]}, pos[j + 1]} consumed[2] = j + 1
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
local function zprint(S, n)
  local r = S.vars[n]
  local v = Z.get(S, n)
  if not r or v == nil and not r.a and not r.A then say(S, "no such variable: " .. n) return 1 end
  local q = function(x) return quote(x, "-") end
  local fl = (r.a and "a" or "") .. (r.A and "A" or "") .. (r.E and "E" or "") .. (r.F and "F" or "") .. (r.i and "i" or "") .. (r.lc and "l" or "") .. (r.ro and "r" or "") ..
    (r.uc and "u" or "") .. ((r.U or Z.TIED[n] and S.zuniq and S.zuniq[n]) and "U" or "")
  -- (an exported parameter is shown as export, with its other flags)
  local head = r.x and "export " .. (fl ~= "" and "-" .. fl .. " " or "") or "typeset " .. (fl ~= "" and "-" .. fl .. " " or "")
  if r.x and r.a then head = "typeset -" .. fl .. "x " end
  local val
  if type(v) == "table" and v.keys then
    local o = {} for i, k in ipairs(v.keys) do o[#o + 1] = "[" .. q(k) .. "]=" .. q(v[i]) end
    val = "( " .. concat(o, " ") .. (#o > 0 and " " or "") .. ")"
  elseif type(v) == "table" then
    local o = {} for _, x in ipairs(v) do o[#o + 1] = q(x) end
    val = "( " .. concat(o, " ") .. " )"
  else val = q((r.i and (v == nil or v == "")) and "0" or v or "") end
  vp.write(1, head .. n .. "=" .. val .. "\n")
  return 0
end
local function typeset(S, a, cmd)
  -- (typeset -p names: zsh's form; with no names, every parameter, which is not done)
  do local k, pf = 2, false
    while a[k] and match(a[k], "^%-%a+$") do if find(a[k], "p", 1, true) then pf = true end k = k + 1 end
    if pf then
      if not a[k] then refuse(S, cmd .. " -p with no names") end
      local st = 0 for j = k, #a do if zprint(S, a[j]) ~= 0 then st = 1 end end return st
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
  for _, n in ipairs(tied) do if isU ~= nil then S.zuniq = S.zuniq or {} S.zuniq[n] = isU or nil if isU then Z.settied(S, n, false, Z.get(S, n) or {}) end end end
  if #tied > 0 and #o == 1 or tied.loc and #o == obase then return 0 end
  if fd and (isA or isa) then refuse(S, cmd .. " -" .. fd[1] .. " with an array") end
  local st = BB.declare(S, o)
  -- zsh: a new scalar named with no value is set, to the empty string
  if not isA and not isa then for _, n in ipairs(noval) do local r = S.vars[n] if r and r.v == nil and not r.a and not r.A and r.decl then r.v = "" r.decl = nil end end end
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
-- read: -A array, -k n, -q, "name?prompt"
B.read = function(S, a)
  local b = {"read"}
  local i = 2
  while a[i] and match(a[i], "^%-.") do local x = a[i]
    if x == "--" then b[#b + 1] = x i = i + 1 break end
    local y = gsub(x, "A", "a")
    if find(y, "k", 1, true) then local nn = match(y, "k(%d*)") y = gsub(y, "k%d*", "") if y == "-" then y = nil end if y then b[#b + 1] = y end b[#b + 1] = "-n" b[#b + 1] = nn ~= "" and nn or "1"
    elseif find(y, "[qzlcE]") then refuse(S, "read " .. x)
    else b[#b + 1] = y end
    i = i + 1 end
  for k = i, #a do local x = a[k]
    local n, pr = match(x, "^([^?]*)%?(.*)$")
    if n and k == i then if vp.isatty(0) then vp.write(2, pr) end x = n ~= "" and n or "REPLY" end
    b[#b + 1] = x end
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
      elseif R.frontend("bash").parse and (n == "if" or n == "then" or n == "for" or n == "while" or n == "do" or n == "done" or n == "fi" or n == "case" or n == "esac" or n == "repeat" or n == "function") then kind = "reserved" end
    end
    if not kind then local p = R.which(S, n) if p then kind, what = "command", p end end
    if not kind then st = 1 if o.v then out(S, n .. " not found\n") elseif o.w then out(S, n .. ": none\n") end
    elseif o.w then out(S, n .. ": " .. kind .. "\n")
    elseif o.v then
      local t = kind == "alias" and n .. " is an alias for " .. what or kind == "function" and n .. " is a shell function" or kind == "builtin" and n .. " is a shell builtin" or kind == "reserved" and n .. " is a reserved word" or n .. " is " .. what
      out(S, t .. "\n")
    else out(S, (kind == "command" and what or kind == "alias" and what or n) .. "\n") end
  end
  return st
end
B.where = function(S, a) local b = {"whence", "-va"} for k = 2, #a do b[#b + 1] = a[k] end return B.whence(S, b) end
B.zmodload = function(S, a)
  local ok = {["zsh/datetime"] = true, ["zsh/parameter"] = true, ["zsh/zutil"] = true, ["zsh/system"] = false, ["zsh/regex"] = true, ["zsh/langinfo"] = false, ["zsh/mathfunc"] = false, ["zsh/stat"] = false, ["zsh/files"] = true, ["zsh/terminfo"] = false, ["zsh/termcap"] = false, ["zsh/zle"] = false, ["zsh/complete"] = false, ["zsh/complist"] = false, ["zsh/computil"] = false, ["zsh/net/tcp"] = false, ["zsh/zpty"] = false}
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
  local s = os.date(fmt, t)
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
for _, n in ipairs{"zle", "bindkey", "compdef", "compinit", "compctl", "compadd", "compset", "zstyle", "vared", "zcompile", "zformat", "zregexparse", "sched", "ttyctl", "zpty", "zsocket", "ztcp", "echotc", "echoti", "zcurses", "promptinit", "prompt", "fc", "history", "r", "unhash", "disable", "enable", "zcalc", "zargs", "zmv", "zed", "getln", "pushln", "zselect", "add-zsh-hook", "add-zle-hook-widget"} do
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
      if n and k >= i and not f and (r and (r.a or r.v ~= nil and not r.A and not r.n and not r.i and not r.F and not r.E) or not r and Z.TIED[n] or Z.TIED[n] and Z.istied(S, n)) and not match(ix, "^%(") then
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
-- shift [n] [name...]: the named arrays lose their first n elements (the positional parameters when none is named)
B.shift = function(S, a)
  local i, n = 2, 1
  if a[i] == "-p" then refuse(S, "shift -p") end
  if a[i] and not match(a[i], "^[%a_][%w_]*$") then n = arith(S, a[i]) i = i + 1 end
  if not a[i] then return BB.shift(S, {"shift", tostring(n)}) end
  for k = i, #a do
    local v = Z.get(S, a[k])
    if type(v) ~= "table" then say(S, "shift: " .. a[k] .. ": not an array") return 1 end
    if n > #v then say(S, "shift: shift count must be <= $#") return 1 end
    local o = table.move(v, n + 1, #v, 1, {})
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
B.unfunction = function(S, a) local b = {"unset", "-f"} for k = 2, #a do b[#b + 1] = a[k] if match(a[k], "^TRAP%u[%u%d]*$") then Z.trapfn(S, a[k], false) end end return BB.unset(S, b) end
B.add_zsh_hook = nil
return Z

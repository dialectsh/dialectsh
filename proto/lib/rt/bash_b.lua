-- rt/bash_b.lua - bash builtins and startup. SPDX-License-Identifier: MIT
-- Behaviour from the bash manual and black-box comparison with GNU bash (never its sources).
local R, vp = R, vp
local X = R.need("bash")
local B, BB = R.builtin, X.BB
local concat, sort = table.concat, table.sort
local sub, find, match, gsub = string.sub, string.find, string.match, string.gsub
local say, isname = X.say, X.isname

local Options = R.need("bash_options")
local toomany = Options.toomany
local out = Options.out
local setopt = Options.setopt
local SETO = Options.SETO
local SHOPTSET = Options.SHOPTSET

-- X.field1(S, out, k, v): R.fields(S, out, {{k, v}}) for one piece of kind 1 (an unquoted literal) or 2 (an
-- unquoted expansion), without the tables where R.fields's own short cut would add v as it is
function X.field1(S, out, k, v)
  local ifs = S.vars.IFS
  if v ~= "" and (k == 1 or ifs == nil or not ifs.n and (ifs.v == " \t\n" or ifs.v == nil))
        and not find(v, k == 1 and "[%*%?%[]" or "[%s%*%?%[]") and not (S.shopt.extglob and find(v, "[+@!]%(")) then
    out[#out + 1] = v
    return out
  end
  if v == "[" and not find(R.getv(S, "IFS") or "", "[", 1, true) then
    out[#out + 1] = v
    return out
  end
  return R.fields(S, out, {{k, v}})
end
-- X.field1v(S, out, n): an unquoted plain $n as a command's argument
function X.field1v(S, out, n)
  local r = S.vars[n]
  if r and type(r.v) == "string" and not r.n then return X.field1(S, out, 2, r.v) end
  return R.fields(S, out, {X.argvar(S, n, nil, 2)})
end
-- In command arguments "$ref" can supply several fields when ref names
-- array[@]. Braced references and scalar contexts still use the joined string.
function X.argvar(S, n, out, tag)
  local r = S.vars[n]
  if r and r.v and not r.n then
    if out then out[#out + 1] = r.v return end
    return {tag, r.v}
  end
  local v = X.sv(S, n, false, true)
  if out then
    if type(v) == "table" then table.move(v, 1, #v, #out + 1, out)
    else out[#out + 1] = v end
  elseif type(v) == "table" then
    return {tag == 3 and 4 or 5, v}
  else
    return {tag, v}
  end
end

-- Run DEBUG before expanding any words. A finished coprocess loses its variables
-- before those expansions, but only if DEBUG lets the command run.
function X.startcmd(S, line, text)
  S.line = line
  if text and not S.trapping then S.bashcmd = text end
  if text ~= false and S.dbg and X.debug(S) then return false end
  if S.coprocs then X.coprocpoll(S) end
  S.csubst = nil
  return true
end

-- A literal argument list has no expansions that need to wait for DEBUG.
function X.literalcmd(S, line, text, argv, neg)
  if X.startcmd(S, line, text) then
    return X.simple(S, argv, nil, nil, line, neg)
  end
end

function X.casehead(S, line, text)
  S.line = line
  if S.dbg then X.debug(S, text) end
  S.csubst = nil
  if not S.trapping then S.bashcmd = text end
  if S.opts.xtrace then X.xt(S, sub(text, 1, -2)) end
end

-- Assignment-only command without redirections.
function X.assigncmd(S, f)
  S.inasg = true
  local ok, e = pcall(f, S)
  S.inasg = nil
  if not ok then error(e, 0) end
  X.astatus(S)
end

-- The core precompiles bash_b alongside the parser. Compile each other group on first use.
-- Register every name now so that builtin lookup and enumeration also see unloaded groups.
-- Each module replaces its entries, so subsequent calls go directly to the functions.
X.later = {} -- builtin -> its module, while that is not loaded
local function defer(module, target, names)
  for name in names:gmatch("%S+") do
    if target == BB then X.later[name] = module end
    target[name] = function(...)
      R.need(module)
      return target[name](...)
    end
  end
end

defer("bash_printf", BB, "echo printf")
defer("bash_printf", X, "wfail qcode numname radix fmtesc")
defer("bash_read", BB, "read mapfile readarray")
defer("bash_read", X, "ifssplit arrtarget getopt")
defer("bash_declare", X, "arrayreadonly")
defer("bash_declare", BB, "declare typeset local export readonly shift let")
defer("bash_unset", BB, "unset")
defer("bash_traps", BB, "trap")
defer("bash_traps", X, "trapview")
defer("bash_command", BB, "source . eval return break continue times exit type command builtin unalias getopts caller")
defer("bash_command", X, "noexempt mins checkdot")
defer("bash_jobs", BB, "kill disown")
defer("bash_complete", BB, "complete compopt compgen enable")
defer("bash_complete", X, "cgnames")
defer("bash_hash", BB, "hash")
defer("bash_hash", X, "hashset hshow hashuse pathall")
defer("bash_history", BB, "history fc")
defer("bash_history", X, "histjoin histlimit histtrim histpush histread histreplace histappend histcut histload histsave histexp histadd")
defer("bash_help", BB, "help")
defer("bash_test", BB, "test [")
defer("bash_test", X, "rpat condcmd")
defer("bash_dirs", BB, "dirs pwd pushd popd wait umask")

-- builtins whose assignment to a readonly variable fails them, not the line (see R.exec)
X.ROSOFT = {export = true, printf = true, let = true, read = true, mapfile = true, readarray = true, getopts = true}

local CGBUILTINS = {".", ":", "[", "alias", "bg", "bind", "break", "builtin", "caller", "cd", "command", "compgen", "complete",
  "compopt", "continue", "declare", "dirs", "disown", "echo", "enable", "eval", "exec", "exit", "export", "false", "fc", "fg",
  "getopts", "hash", "help", "history", "jobs", "kill", "let", "local", "logout", "mapfile", "popd", "printf", "pushd", "pwd",
  "read", "readarray", "readonly", "return", "set", "shift", "shopt", "source", "suspend", "test", "times", "trap", "true",
  "type", "typeset", "ulimit", "umask", "unalias", "unset", "wait"}
X.CGBUILTINS = CGBUILTINS
local CGKEYWORDS = {"if", "then", "else", "elif", "fi", "case", "esac", "for", "select", "while", "until", "do", "done", "in",
  "function", "time", "{", "}", "!", "[[", "]]", "coproc"}
X.CGKEYWORDS = CGKEYWORDS

BB.bind = function(S, a)
  -- interactive: taken and kept to no effect (no readline, no ~/.inputrc here); stock start-up files (fzf's key
  -- bindings) bind keys, and bash takes them without a word. A key that runs a command (-x) or types a text (a
  -- macro) is behaviour, not appearance: refused, so that a start-up file that counts on it is told
  if S.inter then
    local opt = true
    for k = 2, #a do
      local x = a[k]
      if opt and x == "--" then
        opt = false
      elseif opt and match(x, "^%-%a") then
        if find(x, "x", 2, true) then
          say(S, R.need("hints").text("bash", "bind: -x", nil, S))
          return 1
        end
        if match(x, "^%-[mfqurx]$") then
          opt = "arg"
        end
      elseif opt == "arg" then
        opt = true
        -- Treat each escape as one key character so an escaped quote cannot end the sequence.
      elseif match((gsub(x, "\\.", "_")), '^%s*"[^"]*"%s*:%s*["\']') or match(x, '^%s*[^%s:"]+%s*:%s*["\']') then
        say(S, R.need("hints").text("bash", "bind: " .. x .. ": a key macro", "bind: a key macro", S))
        return 1
      end
    end
    return 0
  end
  say(S, "bind: warning: line editing not enabled")
  return 0
end
BB.suspend = function(S, a)
  -- (-f, then no operand: one more is a usage error that abandons the line)
  local opts, i = X.getopt(S, a, 2, "f", "suspend (unsupported)")
  if not opts then
    return i
  end
  if a[i] then
    toomany(S, "suspend")
  end
  if S.inter then
    say(S, R.need("hints").text("bash", "suspend", nil, S))
    return 1
  end
  say(S, "suspend: cannot suspend: no job control")
  return 1
end
-- cd: options -L -P -e (with -P: fail when the new directory's name cannot be had), one directory
BB.cd = function(S, a, who)
  who = who or "cd"
  -- (set -P: physical unless -L)
  local i, phys, e = 2, S.opts.physical or false, false
  while a[i] and match(a[i], "^%-.") and a[i] ~= "-" do
    if a[i] == "--" then
      i = i + 1
      break
    end
    for c in sub(a[i], 2):gmatch(".") do
      if c == "L" then
        phys = false
      elseif c == "P" then
        phys = true
      elseif c == "e" then
        e = true
      else
        say(S, who .. ": -" .. c .. ": invalid option")
        vp.write(2, who .. ": usage: cd [-L|[-P [-e]]] [-@] [dir]\n")
        return 2
      end
    end
    i = i + 1
  end
  if a[i + 1] then
    say(S, who .. ": too many arguments")
    return 2
  end
  if a[i] == "" then
    say(S, who .. ": null directory")
    return 1
  end
  S.cde = phys and e
  -- shopt cdable_vars: a name that is no directory here is a variable holding one (shown, as one found by CDPATH)
  local cv
  -- (only when CDPATH has none by that name either)
  local function incdpath(d)
    local cp = R.get(S, "CDPATH")
    if not cp then
      return false
    end
    for p in (cp .. ":"):gmatch("([^:]*):") do
      if p ~= "" and (vp.stat(p .. "/" .. d) or {}).type == "d" then
        return true
      end
    end
    return false
  end
  local zcd = S.zsh and X.Z.opt(S, "cdablevars")
  local dir = a[i]
  if (zcd or S.shopt.cdable_vars) and dir and (vp.stat(dir) or {}).type ~= "d" and not incdpath(dir) then
    local name, rest = dir, ""
    if zcd then name, rest = match(dir, "^([^/]+)(.*)$") end
    local v = name and zcd and S.zdirs and S.zdirs[name]
    if not v and name and isname(name) then v = R.get(S, name) end
    if v and v ~= "" and (not zcd or sub(v, 1, 1) == "/") and (vp.stat(v .. rest) or {}).type == "d" then
      a[i] = v .. rest
      cv = not zcd
    end
  end
  local ok, r = pcall(B.cd, S, {"cd", phys and "-P" or "-L", "--", a[i]}, who)
  if ok and r == 0 and cv then
    out((R.get(S, "PWD") or "") .. "\n")
  end
  S.cde = nil
  if not ok then
    error(r, 0)
  end
  return r
end
BB.logout = function(S, a)
  if not S.loginsh then
    say(S, "logout: not login shell: use `exit'")
    return 1
  end
  return BB.exit and BB.exit(S, {"exit", a[2]}) or B.exit(S, {"exit", a[2]})
end

-- startup --------------------------------------------------------------------------------------------
-- a compound value given as text (declare -a x='(1 2)'): parsed with the frontend; nil for a text that is none
function X.compoundfn(S, value)
  local fe = R.frontend("bash")
  local ok, code = pcall(fe.compound, value)
  if not ok then R.nomem(code) end
  if not ok or not code then
    return nil
  end
  local f = load(code, "=compound", "t", R.genv)
  return f and f()
end
-- bash [options] [file [args]] | bash -c string [name [args]]
local KNOWNLONG = {["--debug"] = 1, ["--debugger"] = 1, ["--dump-po-strings"] = 1, ["--dump-strings"] = 1,
  ["--pretty-print"] = 1, ["-D"] = 1}
-- --help: bash's usage, with what this bash leaves out
local BASHUSAGE = "Usage:\tbash [long option] [option] ...\
\tbash [long option] [option] script-file ...\
Long options:\
\t--dump TEXT  (print the Lua that TEXT compiles to)\
\t--init-file FILE\
\t--login\
\t--noediting\
\t--noprofile\
\t--norc\
\t--posix\
\t--rcfile FILE\
\t--verbose\
\t--version\
\t--help\
Shell options:\
\t-ils or -c command or -O shopt_option\t\t(invocation only)\
\t-abefhkmnptuvxBCEHPT or -o option\
Restricted mode (-r, --restricted) is partial. Unsupported: --debug, --debugger, --dump-strings,\
--dump-po-strings, --pretty-print and -D.\
More help: bash -c \"help set\" lists the shell options, bash -c help the builtin commands.\
docs/frontends/bash.md in the dialectsh source says what differs from GNU bash.\
"
-- (S given with -e on: status 1, no usage, bash)
function X.badopt(o, S)
  if KNOWNLONG[o] then
    vp.write(2, (X.shname or "bash") .. ": " .. R.need("hints").text("bash", o) .. "\n")
    return 2
  end
  if S and S.opts.errexit then
    vp.write(2, (X.shname or "bash") .. ": " .. o .. ": invalid option\n")
    return 1
  end
  vp.write(2, (X.shname or "bash") .. ": " .. o
    .. ": invalid option\nUsage: bash [long option] [option] ... [-c command [name [arg ...]] | script [arg ...]]\n")
  return 2
end
-- the long options bash takes, with - or --, before any short one
local LONGOPT = {norc = 1, noprofile = 1, noediting = 1, login = 1, posix = 1, verbose = 1, rcfile = 1, ["init-file"] = 1,
  version = 1, restricted = 1, dump = 1, debug = 1, debugger = 1, ["dump-po-strings"] = 1, ["dump-strings"] = 1, help = 1, ["pretty-print"] = 1}
function X.args(S, argv)
  X.init(S)
  if S.as_sh then setopt(S, "posix", true) end
  -- $BASH: the path this shell was started by
  local a0 = argv[0] or "bash"
  -- (as invoked: what the shell's own startup messages are told under)
  X.shname = a0
  -- ($_ with none inherited: the name the shell was started by)
  if S.lastarg == nil then
    S.lastarg = a0
  end
  -- a login shell: argv[0] starting with `-` (login(1), exec -l), or -l / --login
  if sub(a0, 1, 1) == "-" then
    S.loginsh = true
    a0 = sub(a0, 2)
    if a0 == "" then
      a0 = "bash"
    end
  end
  if not find(a0, "/", 1, true) then
    a0 = R.which(S, a0) or a0
  end
  if sub(a0, 1, 1) ~= "/" then
    a0 = (S.cwd or vp.getcwd()) .. "/" .. a0
  end
  S.vars.BASH = {v = a0, x = S.vars.BASH and S.vars.BASH.x or nil}
  local i, dashc, stdin = 1, false, false
  -- (a short option seen: no long one after it; -O and +O, applied after the others, bash)
  local short, shopts = false, {}
  while argv[i] do
    local x = argv[i]
    if x == "--" or x == "-" then
      i = i + 1
      break
    end
    -- (a lone + is passed over, bash)
    if x == "+" then
      i = i + 1
      goto nextopt
    end
    do
      local ln = not short and (match(x, "^%-%-(.+)$") or match(x, "^%-(%a[%w-]+)$"))
      if ln and LONGOPT[ln] then
        x = "--" .. ln
      elseif ln and sub(x, 2, 2) == "-" then
        return X.badopt(x, S)
      end
    end
    -- (after a short option: - is no option letter, bash)
    if short and match(x, "^%-%-.") then
      return X.badopt("--", S)
    end
    if x == "--restricted" then x = "-r" end
    if x == "--norc" or x == "--noprofile" or x == "--noediting" or x == "--login" or x == "--posix" then
      if x == "--posix" then
        setopt(S, "posix", true)
      elseif x == "--login" then
        S.loginsh = true
      elseif x == "--noprofile" then
        S.noprofile = true
      elseif x == "--norc" then
        S.norc = true
      elseif x == "--noediting" then
        S.noediting = true
      end
      i = i + 1
    elseif x == "--version" then
      out(R.version("bash") .. "\n")
      return 0
    elseif x == "--help" then
      out(R.version("bash") .. "\n" .. BASHUSAGE)
      return 0
    elseif (x == "--rcfile" or x == "--init-file" or x == "--dump") and argv[i + 1] == nil then
      vp.write(2, (X.shname or "bash") .. ": " .. sub(x, 3) .. ": option requires an argument\n")
      return 2
    elseif x == "--rcfile" or x == "--init-file" then
      S.rcfile = argv[i + 1]
      i = i + 2
    elseif x == "--dump" then
      local ok, c = pcall(R.compile, "bash", argv[i + 1], S)
      if not ok then
        if type(c) == "table" and c.k == "syntax" then
          vp.write(2, (X.shname or "bash") .. ": " .. tostring(c.m) .. "\n")
          return 2
        end
        error(c, 0)
      end
      R.out(c .. "\n")
      return 0
    elseif match(x, "^[-+].") and not match(x, "^%-%-.") or short and match(x, "^%-%-.") then
      local on = sub(x, 1, 1) == "-"
      short = true
      for c in sub(x, 2):gmatch(".") do
        if c == "c" then
          dashc = true
          -- (an unknown option name is refused, the shell does not start; none: the options listed, as set -o / +o)
        elseif c == "o" then
          local n = argv[i + 1]
          i = i + 1
          if n == nil then
            pcall(BB.set, S, {"set", on and "-o" or "+o"})
            -- (a write that fails is no startup error)
          elseif not setopt(S, n, on) then
            local a0 = X.shname or "bash"
            vp.write(2, a0 .. ": line 0: " .. a0 .. ": " .. n .. ": invalid option name\n")
            return 2
          end
        elseif c == "O" then
          local n = argv[i + 1]
          i = i + 1
          shopts[#shopts + 1] = {n, on}
        elseif c == "s" then
          stdin = true
          S.dashs = true
        elseif c == "l" then
          S.loginsh = true
        elseif c == "i" then
          if on then
            S.wantinter = true
          end
        elseif c == "r" then
          S.restricted = on
        elseif SETO[c] then
          setopt(S, SETO[c], on)
        else
          return X.badopt(sub(x, 1, 1) .. c, S)
        end
      end
      i = i + 1
    elseif x == "--verbose" then
      setopt(S, "verbose", true)
      i = i + 1
    elseif match(x, "^%-%-.") then
      return X.badopt(x, S)
    else
      break
    end
    ::nextopt::
  end
  -- (-O, +O: an unknown name is refused, the shell does not start; none: the options listed, as shopt / shopt -p;
  -- restricted_shell is the shell's to say)
  for _, o in ipairs(shopts) do
    local n, on = o[1], o[2]
    if n == nil then
      pcall(BB.shopt, S, on and {"shopt"} or {"shopt", "-p"})
    elseif not SHOPTSET[n] then
      vp.write(2, (X.shname or "bash") .. ": line 0: " .. n .. ": invalid shell option name\n")
      return 2
    elseif n ~= "restricted_shell" then
      S.shopt[n] = on
      if n == "assoc_expand_once" or n == "array_expand_once" then
        S.shopt.assoc_expand_once = on
        S.shopt.array_expand_once = on
      end
    end
  end
  if S.loginsh then
    S.shopt.login_shell = true
  end
  if S.vars.POSIXLY_CORRECT and not S.opts.posix then
    setopt(S, "posix", true)
  end
  if S.restricted then X.restrict(S) end
  X.importfns(S)
  if dashc then
    if not argv[i] then
      vp.write(2, (X.shname or "bash") .. ": -c: option requires an argument\n")
      return S.opts.errexit and 1 or 2
    end
    S.script = argv[i]
    S.arg0 = argv[i + 1] or S.envargv0 or argv[0] or "bash"
    local r = S.vars.BASH_EXECUTION_STRING
    -- (the environment's is replaced, bash)
    if r then
      r.v = argv[i]
    end
    S.pos = table.move(argv, i + 2, #argv, 1, {})
    S.mainsrc = "main"
    S.cname = true
    S.nofile = true
  elseif stdin or not argv[i] then
    S.pos = table.move(argv, i, #argv, 1, {})
    S.arg0 = S.envargv0 or argv[0] or "bash"
    S.forcestdin = true
  else
    S.file = argv[i]
    S.arg0 = argv[i]
    S.mainsrc = argv[i]
    S.shname = argv[0] or "bash"
    S.pos = table.move(argv, i + 1, #argv, 1, {})
  end
  -- (BASH_ARGC and BASH_ARGV: the arguments the shell began with)
  S.argv0pos = table.move(S.pos, 1, #S.pos, 1, {})
  return nil
end
-- BASH_ENV: a shell that is not interactive (nor in posix mode) first reads the file it names, its value expanded;
-- with the script's positional parameters. A missing file is passed over without a word (bash 5.2).
local function bashenv(S)
  if S.inter or S.opts.posix then
    return
  end
  local v = R.get(S, "BASH_ENV")
  if not v or v == "" then
    return
  end
  local ok, f = pcall(X.wordexp, S, v)
  if not ok then R.nomem(f) end
  if not ok or not f or f == "" then
    return
  end
  -- (a leading tilde too, bash)
  f = R.tildep(S, f)
  -- the name itself, not looked up on PATH
  if not find(f, "/", 1, true) then
    f = "./" .. f
  end
  if not R.source(S, f) then
    return
  end
  BB.source(S, {".", f})
end
-- a login shell first reads /etc/profile, then the first of ~/.bash_profile, ~/.bash_login, ~/.profile that is there
-- (not with --noprofile, nor in posix mode); its exit builtin reads ~/.bash_logout. Files not there are passed over
local function readable(f)
  local st = vp.stat(f)
  return st and st.type == "f" and vp.access(f, "r")
end
-- a fatal expansion error in one (an unbound variable under set -u, ${x?}) ends that file, not the shell: the next
-- file and the command still run (bash)
local function startup(S, f)
  if not readable(f) then
    return
  end
  local ok, e = pcall(BB.source, S, {".", f})
  if not ok then
    if type(e) == "table" and e.fatal and e.k == "exit" and not S.opts.errexit then
      S.st = 1
    else
      error(e, 0)
    end
  end
  return true
end
local function profiles(S)
  if not S.loginsh or S.noprofile or S.opts.posix then
    return
  end
  startup(S, "/etc/profile")
  local h = R.get(S, "HOME")
  if not h or h == "" then
    return
  end
  for _, n in ipairs{"/.bash_profile", "/.bash_login", "/.profile"} do
    if startup(S, h .. n) then
      break
    end
  end
end
-- run by sshd (SSH_CLIENT or SSH2_CLIENT set) or rshd (its input a connected socket): a top-level bash -c that is not
-- interactive, not a login shell and not --norc reads /etc/bash.bashrc and ~/.bashrc (or --rcfile's), as the bash of
-- Debian and openSUSE does (shell.c run_startup_files, SSH_SOURCE_BASHRC); remote `ssh host cmd` sees .bashrc's PATH
local function sshrc(S)
  if S.inter or S.norc or S.loginsh or not S.script or S.sub then
    return
  end
  if not (S.vars.SSH_CLIENT or S.vars.SSH2_CLIENT) then
    if not vp.isnetconn(0) then
      return
    end
    -- A sandbox can deny getpeername even for a pipe or a regular file.
    local input = vp.stat("/proc/thread-self/fd/0")
    if input and input.type ~= "s" then
      return
    end
  end
  if (tonumber(S.vars.SHLVL and S.vars.SHLVL.v) or 0) >= 2 then
    return
  end
  startup(S, "/etc/bash.bashrc")
  local f = S.rcfile
  if not f then
    local h = R.get(S, "HOME")
    f = h and h ~= "" and h .. "/.bashrc"
  end
  if f then
    startup(S, f)
  end
end
local function rcfiles(S)
  if not S.inter then
    return sshrc(S)
  end
  if S.opts.posix then
    local e = R.get(S, "ENV")
    if not e or e == "" then
      return
    end
    local ok, f = pcall(X.wordexp, S, e)
    if not ok then R.nomem(f) end
    if ok and f ~= "" then
      startup(S, f)
    end
    return
  end
  if S.loginsh or S.norc then
    return
  end
  -- the system's file first, where the distribution has one (Debian, openSUSE, Arch build bash to read it)
  startup(S, "/etc/bash.bashrc")
  if S.rcfile then
    startup(S, S.rcfile)
    return
  end
  local h = R.get(S, "HOME")
  if h and h ~= "" then
    startup(S, h .. "/.bashrc")
  end
end
function X.logout(S)
  -- (a nested bash is a strand: S.sub)
  if not S.loginsh or (S.subdepth or 0) > 0 or S.loggedout then
    return
  end
  S.loggedout = true
  local h = R.get(S, "HOME")
  if h and h ~= "" then
    startup(S, h .. "/.bash_logout")
  end
end
-- (zsh mode reads none of bash's start-up files)
local function startfiles(S)
  if S.zsh then return end
  profiles(S)
  rcfiles(S)
  bashenv(S)
end
function X.main(S)
  R.need("bash_locale").changed(S, "LC_ALL", true)
  if S.zsh then
    X.Z.setup(S)
  end
  X.dbgsync(S)
  -- no command and no script, standard input and error a terminal: interactive without -i too (bash; a login
  -- shell started by su, sudo -i, login)
  if not S.wantinter and not S.zsh and not S.sub and not S.script and not S.file and vp.isatty(0) and vp.isatty(2) then
    S.wantinter = true
  end
  if not S.wantinter and not S.zsh then R.need("inherited").noprompts(S) end
  -- -i: interactive. Input from a pipe or a file (or -c): PS1, PS2 and the line echoed as bash's editor would. From a
  -- terminal: its own line editing (the terminal's: erase, kill, word erase), job control as bash's
  if S.wantinter then
    if not S.script and not S.file and vp.isatty(0) and not S.sub then
      S.tty = true
    end
    S.inter = true
    -- (set -H, as bash's interactive shell)
    if not (S.optoff and S.optoff.histexpand) then
      S.opts.histexpand = true
    end
    if not S.vars.PS1 then
      S.vars.PS1 = {v = "\\s-\\v\\$ "}
    end
    if not S.vars.PS2 then
      S.vars.PS2 = {v = "> "}
    end
    -- at a terminal (not --noediting, not TERM=dumb): the line editor (lib/bash/prompt.lua). The history file of every
    -- interactive shell (also --noediting, or -i on a pipe) is ~/.bash_history unless HISTFILE is set (also empty: none),
    -- as bash's; start-up files may change it
    local term = R.get(S, "TERM")
    if S.tty and not S.noediting and term ~= "dumb" then
      S.editing = true
    end
    local h = R.get(S, "HOME")
    if S.vars.HISTFILE == nil and h and h ~= "" then
      S.vars.HISTFILE = {v = (gsub(h, "/$", "")) .. "/.bash_history"}
    end
    -- SIGTERM and SIGQUIT are caught and dropped, not ignored: a command started from here has them as they were
    if not S.sub then
      S.isig = true
      for _, n in ipairs{15, 3} do
        if not R.startign(S, n) then
          R.drop(n)
        end
      end
      -- a hangup ends it still, but through the runtime: its jobs hear it first (R.main's end)
      if not R.startign(S, 1) then
        vp.realtrap(1, "h")
      end
    end
  end
  -- at a terminal: Ctrl-C cancels the line being typed (R.drops), Ctrl-Z and a background read or write never stop
  -- the shell; commands have the terminal in turn, in groups of their own (vp.jobctl), and a stopped one is a job
  -- (with a pipe or a file as input an INT ends the line and not the shell, too)
  S.intline = S.inter and not S.sub and not S.cname and not S.script and not S.file
  if S.intline and not R.startign(S, 2) then
    vp.trapmask(2, true, false)
    vp.realtrap(2, "h")
  end
  if S.tty then
    for _, n in ipairs{20, 21, 22} do
      vp.realtrap(n, "i")
    end
    if vp.jobctl() then
      S.prompt = true
      if not (S.optoff and S.optoff.monitor) then
        S.opts.monitor = true
      end
    end
  end
  -- the main shell catches and drops SIGQUIT in any mode (bash; its subshells and commands have it as it was)
  if S.zsh and not S.sub and R.startign(S, 3) then S.traps[3] = "" end
  if not S.sub and not R.startign(S, 3) then
    S.qign = true
    R.drop(3)
  end
  -- job control (-i, -m) needs a controlling terminal: without one it is off, and said so (bash)
  if (S.inter or S.opts.monitor) and not S.nojc then
    local f = io.open("/dev/tty")
    if f then
      f:close()
    else
      local st = io.open("/proc/self/stat")
      local pg = st and match(st:read("a") or "", "%) %S+ %d+ (%d+)")
      if st then
        st:close()
      end
      local a0 = X.shname or "bash"
      -- (interactive: its base name)
      if S.inter then
        a0 = match(a0, "[^/]*$")
      end
      vp.write(2, a0 .. ": cannot set terminal process group ("
        .. (pg or "-1") .. "): Inappropriate ioctl for device\n"
        .. a0 .. ": no job control in this shell\n")
      S.opts.monitor = false
      S.nojc = true
    end
  end
  if S.inter and not S.script and not S.file then
    R.need("idle").startfiles(S, startfiles)
  else
    startfiles(S)
  end
  if S.script then
    S.mainsrc = S.mainsrc or "main"
    local okp, er = pcall(X.script, S, S.script, S.arg0, false)
    if not okp then
      error(er, 0)
    end
    return S.st
  end
  if S.file then
    -- a name without a slash that is not here is looked for on PATH ($0 stays as given)
    if not S.scripttext and not find(S.file, "/", 1, true) and not vp.stat(S.file) then
      for d in ((R.get(S, "PATH") or "") .. ":"):gmatch("([^:]*):") do
        d = R.tildepath(S, d)
        local q = (d == "" and "." or d) .. "/" .. S.file
        local st = vp.stat(q)
        if st and st.type ~= "d" and vp.access(q, "r") then
          S.file = q
          break
        end
        -- (a device too: PATH=/dev stdin)
      end
    end
    -- (a failure: 127 for a missing file, 126 for another reason; 1 under -e, bash)
    local function fail(e, n)
      vp.write(2, e)
      error({k = "exit", n = S.opts.errexit and 1 or n, err = true}, 0)
    end
    local s, se = nil, nil
    if not S.scripttext then
      s, se = vp.stat(S.file)
    end
    if s and s.type == "d" then
      fail(S.file .. ": " .. S.file .. ": Is a directory\n", 126)
    end
    -- a pipe or a device is read a line at a time, as standard input is: what follows is left to the script's reads
    if s and s.type ~= "f" and not S.scripttext then
      local fd, e = R.open(S, S.file, "r")
      if not fd then
        fail((X.shname or "bash") .. ": " .. S.file .. ": " .. tostring(e == true and "denied by policy" or e) .. "\n", 126)
      end
      local h = vp.save(fd)
      vp.close(fd)
      if not h then
        fail((X.shname or "bash") .. ": " .. S.file .. ": cannot open\n", 126)
      end
      S.mainsrc = X.fullsrc(S, S.file)
      return X.script(S, "", S.mainsrc, nil, nil, X.linesrc(S, R.rdkeep(S, {h})[1]))
    end
    local t, e, rf = S.scripttext, nil, nil
    if not t then
      t, e, rf = R.source(S, S.file)
    end
    S.scripttext = nil
    if not t then
      e = tostring(e or se or "No such file or directory")
      fail((rf and S.file or X.shname or "bash") .. ": " .. S.file .. ": " .. e .. "\n", e == "No such file or directory" and 127 or 126)
      -- (opened, then a read failed: the file names it)
    end
    -- a NUL in the first line, within its first 80 bytes, makes it a binary file; NULs elsewhere are dropped
    local z = find(t, "%z")
    if z then
      local nl = find(t, "\n", 1, true)
      if z <= 80 and (not nl or z < nl) then
        vp.write(2, S.file .. ": " .. S.file .. ": cannot execute binary file\n")
        error({k = "exit", n = 126, err = true}, 0)
      end
      t = gsub(t, "%z", "")
    end
    -- (-O bash_source_fullpath: its real path, $0 as given)
    S.mainsrc = X.fullsrc(S, S.file)
    return X.script(S, t, S.mainsrc)
  end
  -- standard input: a line at a time, each complete command run before the next line is read (bash), so that
  -- the script's own reads, and its children's, get the lines after it. A file is read a block at a time and
  -- the offset set back to just past the line; a pipe is read a byte at a time.
  S.mainsrc = "main"
  if not S.inter then
    S.nofile = true
  end
  if S.inter then
    return X.interact(S, X.linesrc(S, 0, true))
  end
  return X.script(S, "", S.arg0, nil, nil, X.linesrc(S, 0))
  -- the parser asks for each line as it needs it
end
-- the lines of a script read from fd (standard input, a pipe, a device), one at a time; raw: as read, for the
-- interactive reader
-- (fd: a number, or the entry of R.rdkeep that holds it, which a redirection of the script may move)
function X.linesrc(S, from, raw)
  local kept = type(from) == "table" and from
  local fd = kept and kept[2] or from
  local seekable = vp.seek(fd, 0, "cur") ~= nil
  local line
  if not raw then vp.nonblock(fd, false) end -- (as bash: a read waits for the script)
  -- a read a signal interrupted is tried again once its trap has run (an interactive shell catches TERM); a read
  -- that fails ends a script with the error, as bash's does (what came may end in half a command); the interactive
  -- reader takes it for the end
  local function rd(n)
    while true do
      if kept then fd = kept[2] end
      local d, e, no = vp.read(fd, n)
      if d or no ~= 4 then
        if not d and e and fd ~= 0 then
          vp.write(2, (X.shname or "bash") .. ": " .. tostring(e) .. "\n")
          error({k = "exit", n = 126, err = true}, 0)
        elseif not d and not raw then
          R.die(S, "script file read error: " .. tostring(e), 128)
        end
        return d, e
      end
      R.checksig(S)
    end
  end
  local function line1()
    if seekable then
      local d = rd(4096)
      if not d or d == "" then
        return nil
      end
      local e = find(d, "\n", 1, true)
      if not e then
        local more = line1()
        return more and d .. more or d
      end
      if e < #d then
        vp.seek(fd, e - #d, "cur")
        d = sub(d, 1, e)
      end
      return d
    end
    local o = {}
    while true do
      local c = rd(1)
      if not c or c == "" then
        break
      end
      o[#o + 1] = c
      if c == "\n" then
        break
      end
    end
    return #o > 0 and concat(o) or nil
  end
  -- NUL bytes are dropped
  line = function()
    local l = line1()
    return l and (gsub(l, "%z", ""))
  end
  if raw then
    return line
  end
  -- (a last line without its newline is read as a line: the parser sees it end as bash's reader gives it)
  return function()
    local l = line()
    if l and sub(l, -1) ~= "\n" and sub(l, -1) ~= "\\" then
      l = l .. "\n"
    end
    return l
  end
  -- (a backslash there stays one)
end
-- interactive input: PS1 where a command starts, PS2 for the rest. At a terminal with the line editor (S.editing) the
-- line is the editor's (lib/bash/prompt.lua), which draws the prompt; else the terminal's own line editing (canonical
-- mode: erase, kill, word erase) or a pipe or file, after the prompt is written; from a pipe or a file the line read is
-- echoed after the prompt as bash's line editor does (not with --noediting). Errors end the command, not the shell; at
-- the end of the input "exit". The history list is read from HISTFILE at the start and written to it at the end
function X.interact(S, line)
  -- (a terminal echoes what is typed itself)
  local echo, eof = not S.noediting and not S.tty, false
  local tty = S.tty and require("dtty")
  local histwords = R.need("bash_history").histwords
  local edit = S.editing and R.need("../bash/prompt").reader(S, {builtins = X.cgnames(), keywords = X.CGKEYWORDS}, histwords)
  local eofs = 0
  local function readline(fresh)
    if eof then
      return nil
    end
    -- (the terminal is the shell's: a Ctrl-C may have come between a command's start and the wait for it, R.fgwait)
    if S.prompt then vp.termfg() end
    if fresh and S.prompt and S.opts.monitor then R.tellended(S) end
    -- PROMPT_COMMAND (a string, or an array's elements in turn) before PS1; $? stays as it was
    local pc = fresh and S.vars.PROMPT_COMMAND
    if pc then
      local st = S.st
      local l = pc.a and {} or {pc.v}
      if pc.a then
        local ks = {}
        for k in pairs(pc.a) do
          ks[#ks + 1] = k
        end
        sort(ks)
        for _, k in ipairs(ks) do
          l[#l + 1] = pc.a[k]
        end
      end
      -- (each sees $? as it was)
      for _, c in ipairs(l) do
        if c and c ~= "" then
          S.st = st
          local okc, ec = pcall(X.eval, S, c, "trap")
          -- (no memory for it: told, and the prompt comes)
          if not okc and R.isnomem(ec) then R.uncaught(S, ec) end
        end
      end
      S.st = st
    end
    local ps = R.get(S, fresh and "PS1" or "PS2")
    -- (a program that ended may have left it in raw mode)
    if tty then
      tty.sane(0)
    end
    local l
    -- (the prompt expanded once: the editor draws it again as it is)
    if edit then
      l = edit(ps and ps ~= "" and X.prompt(S, ps, true) or "")
    else
      if ps and ps ~= "" then
        vp.write(2, X.prompt(S, ps))
      end
      l = line()
    end
    -- set -o ignoreeof (IGNOREEOF=N, 10 when not a number): an end of input where a command starts is ignored N times
    -- in a row, as bash
    if not l and fresh then
      local r = S.vars.IGNOREEOF or S.vars.ignoreeof
      if r and r.v ~= nil then
        local n = math.tointeger(tonumber(r.v)) or 10
        if eofs < n then
          eofs = eofs + 1
          vp.write(2, "Use \"exit\" to leave the shell.\n")
          return "\n"
        end
      end
    end
    -- (a stopped job: the end of input is an exit that is said no to once, as bash's)
    if not l and fresh and R.stoppedjobs(S, S.loginsh and "logout\n" or "exit\n", true) then
      return "\n"
    end
    if not l then
      eof = true
      return nil
    end
    eofs = 0
    if echo then
      vp.write(2, sub(l, -1) == "\n" and l or l .. "\n")
    end
    return l
  end
  local stack
  local function more(fresh, context, pending)
    if fresh or not stack then
      stack = {}
    end
    -- A comment or blank has no compiled command to finish its entry before the next pasted line or prompt.
    if edit and fresh and X.ibuf and (match(X.ibuf[1], "^%s*#") or not find(X.ibuf[1], "%S")) then
      X.histadd(S)
    end
    local l = pending and pending()
    if not l then
      pending = nil
      l = readline(fresh)
      if not l then
        return nil
      end
      -- Let the parser group pasted lines into complete history entries.
      if edit and find(l, "\n.+") then
        pending = l:gmatch("[^\n]*\n")
        l = pending()
      end
    end
    -- set -H: history expansion; the expanded line is shown, kept and run; one that fails is dropped whole
    if S.opts.histexpand and context ~= "here" and (#stack > 0 or find(l, "[!^]") or find(l, "$(", 1, true)) then
      local x, pr, ch = X.histexp(S, l, context, stack)
      if not x then
        vp.write(2, X.prefix(S) .. pr .. "\n")
        X.ibuf = nil
        S.st = 1
        return "\n"
      end
      if ch then
        vp.write(2, sub(x, -1) == "\n" and x or x .. "\n")
      end
      if pr then
        if X.histpush(S, (gsub(x, "\n$", ""))) then
          S.histnew = (S.histnew or 0) + 1
        end
        X.ibuf = nil
        return "\n", pending
      end
      l = x
    end
    local b = X.ibuf or {}
    X.ibuf = b
    -- Preserve the newlines inside a pasted command, including quotes and comments.
    if pending then
      b.paste = true
    end
    b[#b + 1] = l
    return l, pending
  end
  -- (not in S: strands copy S)
  X.imore = more
  S.hist = S.hist or {}
  if not (S.optoff and S.optoff.history) then
    S.opts.history = true
  end
  X.histload(S)
  -- the history is written however the shell ends: the end of the input, exit, a hangup
  local ok, e = pcall(X.script, S, "", S.arg0, nil, nil, more)
  if not ok then
    pcall(X.histsave, S)
    error(e, 0)
  end
  vp.write(2, S.loginsh and "logout\n" or "exit\n")
  X.logout(S)
  X.histsave(S)
  return S.st
end
-- a script file run as a new bash process would be (shebang)
function X.badshebang(o)
  return o ~= "--login" and o ~= "-login" and (not match(o, "^[-+][%a]+$") or match(o, "[ciosO]") or LONGOPT[sub(o, 2)])
end
function X.runfile(S)
  -- The kernel passes one option word. Keep the script and its arguments out of option parsing.
  local o = S.sbopt
  S.sbopt = nil
  if o and o ~= "" and o ~= "-" and o ~= "--" then
    if X.badshebang(o) then
      say(S, o .. ": shebang option not supported")
      return 2
    end
    local r = X.args(S, table.move(S.pos, 1, #S.pos, 4, {o, "--", S.file}))
    if r then
      return r
    end
  else
    X.init(S)
    if S.as_sh then setopt(S, "posix", true) end
    X.importfns(S)
    S.mainsrc = S.file
  end
  return R.main(S)
end
-- `bash ...` from bash: a fresh bash state in a strand
function X.bashcmd(S, a)
  -- (the environment a command would get: exported functions, an exported dynamic variable's value, a function's
  -- locals as they hide or not; then what a shell sets at startup)
  local N = R.envstate(S)
  R.startvars(N, S.cwd)
  -- the path it was invoked by, as bash passes it (R.exec)
  if S.cmdpath then
    N.vars._ = {v = S.cmdpath, x = true}
  end
  N.pid = S.pid
  N.ppid = X.bashpid(S)
  -- as typed: messages under -c name it, $BASH is found on PATH; or what exec -a / -l gave it (an exec in a strand,
  -- which runs it here)
  local argv = {[0] = S.execopt and S.execopt.a0 or a[1] or "bash"}
  for i = 2, #a do
    argv[#argv + 1] = a[i]
  end
  N.as_sh = a[1] == "sh"
  N.bargv = argv
  local nested = N.vars.DSH_UNTRUSTED and R.need("nestedshell")
  local own = nested and nested.asks(N)
  local id = own and nested.start(S, a[1] == "sh" and "sh" or "bash", table.move(argv, 1, #argv, 2, {argv[0]}), {_ = S.cmdpath})
  if own and not id then return 126 end
  id = id or R.strand(N, R.worker'local S=... R.bx.newpid(S, S.bargv) local r=R.bx.args(S,S.bargv) if r then S.st=r return r end S.bargv=nil return R.main(S)')
  local function waited()
    local st = R.waitfor(S, id)
    if S.wsig then
      X.sigreport(S, id, S.wsig, S.wcore, S.bashcmd or concat(a, " "))
    end
    return st
  end
  if own then return nested.wait(S, id, a, waited) end
  return waited()
end
X.pscmd = R.need("bash_ps").pscmd
return X

-- SPDX-License-Identifier: MIT
-- rt/entry.lua: the binary's entry, __main: the names argv[0] selects a frontend by, --dialect, --version, --help and
-- the usage texts, the utilities run as their own process, then the main shell's run and its end. lib/runtime.lua
-- keeps stubs of __main and R.usage that load this file (in the main state only: a strand never runs __main);
-- R.VERSION and R.version stay there.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local B = R.builtin
local checksig, toplevel, hasbashpath = R.checksig, R.toplevel, R.hasbashpath
-- each name this binary answers to that is another name of a frontend (the old dsh-NAME ones are kept as aliases)
local NAMES = {
  ["dialectsh-sh"] = "dsh-sh", ["dialectsh-bash"] = "bash", ["dialectsh-make"] = "make", ["dsh-make"] = "make",
  ["dialectsh-just"] = "just", ["dsh-just"] = "just", ["dialectsh-ninja"] = "ninja", ["dialectsh-task"] = "task",
  ["dialectsh-zsh"] = "zsh", ["dialectsh-nu"] = "nu", ["dialectsh-python"] = "dialectsh-python"
}
-- every name argv[0] selects a frontend by, after NAMES (a utility's name runs that utility)
local FRONTS = {
  dialectsh = true, dsh = true, ["dsh-sh"] = true, ["dsh-dsh"] = true, sh = true, bash = true, zsh = true, nu = true,
  make = true, just = true, ninja = true, task = true, ["dialectsh-python"] = true
}
-- the names --dialect takes (lua, the runtime's own, is not listed in the help)
local DIALECTS = {
  sh = true, dsh = true, bash = true, nu = true, make = true, just = true, ninja = true, task = true, python = true, lua = true
}
-- python (experimental, spec/20-python.md) ships in both builds. Decided once, when this file loads, by the library's
-- existence check (nothing is read): a library without fe_python.lua knows neither --dialect python nor the name
-- dialectsh-python, so both follow the rules for an unknown name. A plain `python` name is never ours: only
-- dialectsh-python and --dialect python select it
local HASPY = vp.libhas((DSH_LIB or ".") .. "/fe_python.lua")
if not HASPY then
  NAMES["dialectsh-python"], FRONTS["dialectsh-python"], DIALECTS.python = nil, nil, nil
end
-- --untrusted=3, in every language: nothing runs
function R.nolevel3()
  vp.write(2, "dialectsh: " .. R.level3gone("--untrusted=3", "--untrusted") .. "\n")
  return 2
end
function R.usage(own, base)
  if base == "dsh-dsh" then
    return "Usage: " .. own .. " [option...] [-c COMMAND [NAME [ARG...]] | FILE [ARG...]]\n" .. [[
Runs dialectsh script only. With no file or command, reads standard input or starts the prompt at a terminal.
  -c COMMAND             run COMMAND
  --untrusted            experimental restricted mode for cooperative scripts
  --check FILE...        check dialectsh script files without running them
  --version, --help
]]
  end
  if base == "nu" then
    return "Usage: " .. own
      .. " [option...] [-c COMMAND [ARG...] | FILE [ARG...]]\nthe ARGs go to the script's def main\n" .. R.version(base)
      .. "; dialectsh --help tells more\n"
  end
  if base == "dialectsh-python" then
    return "Usage: " .. own .. " [option...] [-c COMMAND [ARG...] | -m MODULE [ARG...] | FILE [ARG...]]\n" .. [[
Runs a subset of Python 3.13 (experimental). With no file or command, reads standard input or starts the prompt at
a terminal.
  -c COMMAND             run COMMAND
  -m MODULE              run MODULE, one of your own or one of those docs/frontends/python.md names
  -i                     prompt on standard input also when it is not a terminal
  -E                     ignore PYTHONPATH and PYTHONINTMAXSTRDIGITS
  -X int_max_str_digits=N
                         the longest decimal text converted to or from an integer (0: any)
  -q                     accepted: the prompt has no banner
  --check FILE...        compile the files without running them
  --version, --help
]] .. R.version(base) .. "; dialectsh --help tells more\n"
  end
  if base == "dsh-sh" or base == "sh" then
    return "Usage: " .. own .. " [option...] [-c COMMAND [NAME [ARG...]] | FILE [ARG...]]\n" .. R.version(base)
      .. "; dialectsh --help tells more\n"
  end
  return "Usage: " .. own .. " [option...] [-c COMMAND [NAME [ARG...]] | FILE [ARG...]]\n"
    .. (base == "dialectsh"
        and "Runs dialectsh script (.dsh files), a Kotlin-like shell script language; at a terminal, its prompt.\n"
      or "Runs POSIX sh, or dialectsh script for a .dsh file (dsh is an old name: dialectsh runs dialectsh script by default).\n")
    .. [[
  -c COMMAND             run COMMAND
  --dialect NAME         run another language: sh, dsh (dialectsh script), bash, zsh, nu, make,
                         just, ninja, task]] .. (HASPY and ", python (experimental Python 3.13 subset)" or "") .. [[

  --untrusted            experimental restricted mode for cooperative scripts; not a sandbox
  --check FILE...        compile supported script files without running them; print every error found
                         as FILE:LINE:COLUMN: MESSAGE; status 0 when there is none
  --dump TEXT            print the compiled Lua of TEXT without running it (put --dialect NAME
                         first for another language); TEXT is required, status 2 without it
  --list-frontends       print the dialectsh-NAME frontend names, one per line
  --install-links DIR [NAME...]
                         make the compatibility names (sh bash make just ninja jq task nu; zsh, which is early,
                         only when named) in DIR, as symbolic links to this binary; an entry that is not already one
                         is never replaced
  --version, --help
The frontends are the same binary under another name: dialectsh-sh, dialectsh-bash, dialectsh-make,
dialectsh-just, dialectsh-ninja, dialectsh-jq, dialectsh-task, dialectsh-nu, dialectsh-zsh]]
    .. (HASPY and ", dialectsh-python (experimental)" or "") .. ".\n"
    .. (vp.libembedded() and "Its Lua library is inside the binary (a release build); $DSH_LIB is not read.\n" or [[
Its Lua library is read from $DSH_LIB when set, else from ../lib beside the real binary (symbolic
links resolved), so a link to it in another directory still finds lib/.
]])
end
-- which pipe or socket a descriptor is, nil for anything else
local function channel(fd)
  local st = vp.stat("/proc/self/fd/" .. fd)
  if st and (st.type == "p" or st.type == "s") then return st.dev .. ":" .. st.ino end
end
function __main(argv)
  local S = R.newstate()
  R.cur = S
  S.pid = select(2, vp.self())
  R.importenv(S, vp.environ())
  -- self0: the name it was started by; a script that cannot be opened is told under it
  S.arg0 = argv[0]
  S.self0 = argv[0]

  -- a shipped utility as its own process: `dsh --applet NAME args`, or called by its name (argv[0]) from outside
  local util = {}
  for n in ("[ echo false kill printf pwd test true"):gmatch("%S+") do util[n] = B[n] end
  -- builtins that POSIX also wants as utilities
  local base = (argv[0] or ""):match("[^/]*$")
  if base:match("^%-.") then base = base:sub(2) end
  if __as then
    local name = __as:match("^(.*)%+job$")
    S.jobshell = name ~= nil
    base = name or __as
    __as = nil
  end
  local asked = __asked
  __asked = nil
  local as = (argv[1] == "--applet" or argv[1] == "--applet-c") and argv[2]
  -- Standalone env must see the inherited environment before shell startup replaces PWD and IFS.
  if (as or base) ~= "env" then
    R.startvars(S)
    S.vars.PPID = {v = tostring(select(5, vp.self()))}
  end
  -- the names (spec/00-naming.md): dialectsh-NAME and the old dsh-NAME are the frontend NAME; dsh-sh and dsh-dsh stay
  -- one-language input modes; plain dialectsh is the dialectsh script mode, dsh (old) the sh mode
  local own = base
  -- a text that is all of the program's output -> the exit status
  local function info(text)
    return R.need("utilout").checked(own, function() return vp.write(1, text) and 0 or 1 end)()
  end
  base = NAMES[base] or base
  if base:match("^dialectsh%-%d+%.%d+$") or base:match("^dialectsh%-%d+%.%d+%.%d+$") then base = "dialectsh" end
  if not FRONTS[base] and not (R.luacmd[base] or vp.isapplet(base) or util[base]) then
    vp.write(2, "dialectsh: " .. base .. ": not found\n")
    return 127
  end
  -- --untrusted (or --untrusted=2, the same) may come first: it is set as DSH_UNTRUSTED sets it, and a --dialect after
  -- it still selects the frontend (it refuses what cannot run untrusted)
  local lead = 1
  if base == "dialectsh" or base == "dsh" then
    while argv[lead] == "--untrusted" or argv[lead] == "--untrusted=2" do lead = lead + 1 end
    if argv[lead] == "--untrusted=3" then return R.nolevel3() end
  end
  -- Accept the multicall shell form used by portable suite drivers.
  if (base == "dialectsh" or base == "dsh") and argv[lead] == "sh" then
    table.insert(argv, lead, "--dialect")
  end
  -- --dialect=NAME is --dialect NAME
  if argv[lead] and argv[lead]:match("^%-%-dialect=") then
    local d = argv[lead]:sub(11)
    table.insert(argv, lead + 1, d)
    argv[lead] = "--dialect"
  end
  -- A leading --dialect on dialectsh selects the named frontend before it parses its options.
  -- The old dsh keeps its file-first form for build tools. Bash needs its own option and state initialization.
  local dialect = argv[lead + 1]
  -- Keep plain dsh --dialect bash on its original path below (it sets $0 to bash).
  local early = base == "dsh" and (lead == 1 and dialect == "zsh" or lead > 1 and dialect == "bash")
  if argv[lead] == "--dialect" and dialect and (base == "dialectsh" or early) then
    local name = "dialectsh-" .. dialect
    local front = NAMES[name]
    if dialect == "dsh" then name, front = "dialectsh", "dialectsh" end
    -- Keep --dump TEXT with the compiler option parser. Zsh has its own entry.
    if front and (argv[lead + 2] ~= "--dump" or front == "zsh") then
      if lead > 1 then vp.untrusted(true) end
      own, base = name, front
      argv = table.move(argv, lead + 2, #argv, 1, {[0] = argv[0]})
      -- make and ninja restart with argv[0] after rebuilding their input.
      if base == "ninja" then argv[0] = name end
      if base == "make" then
        local self = vp.realpath("/proc/self/exe") or argv[0]
        local link = self:gsub("[^/]+$", name)
        if R.isself(link) then
          argv[0] = link
        else
          argv.makecmd = R.quote(self) .. " --dialect make"
        end
      end
    end
  end
  -- only the old name dsh guesses the language from a .dsh suffix (spec/00-naming.md); sh, dialectsh-sh and a
  -- nested sh run sh, whatever the file is called
  if base == "dsh" then S.dshauto = true end
  if (base == "dialectsh" or base == "dsh") and argv[1] == "--list-frontends" then
    local names = {"dialectsh-jq"}
    for name in pairs(NAMES) do
      if name:match("^dialectsh%-") then names[#names + 1] = name end
    end
    table.sort(names)
    return info(table.concat(names, "\n") .. "\n")
  end
  if (base == "dialectsh" or base == "dsh") and argv[1] == "--install-links" then
    return R.need("install").run(table.move(argv, 2, #argv, 1, {}))
  end
  -- a frontend's command line: what it prints itself (--version, a list) is checked as a utility's output is
  local function cli(front, args, name)
    return R.need("utilout").checked(own, function(S, a) return R.need(front).cli(S, a, name) end)(S, args)
  end
  -- GNU make's command line (spec/11-make.md)
  if base == "make" then
    local r = cli("make", argv)
    if type(r) == "number" then return r end
    argv = r
    base = "dsh"
  end
  -- just 1.59's command line (spec/12-just.md)
  if base == "just" then
    local r = cli("just", argv)
    if type(r) == "number" then return r end
    argv = r
    base = "dsh"
  end
  -- ninja 1.13's command line (spec/13-ninja.md)
  if base == "ninja" then
    local r = cli("ninja", argv)
    if type(r) == "number" then return r end
    argv = r
    base = "dsh"
  end
  -- go-task 3's command line (spec/15-task.md)
  if base == "task" then
    local r = cli("task", argv)
    if type(r) == "number" then return r end
    argv = r
    base = "dsh"
  end
  -- zsh scripts (spec/17-zsh.md): the bash runtime with the zsh dialect
  if base == "zsh" then
    local r = cli("zsh", argv)
    if type(r) == "number" then return r end
    argv = r
    base = "bash"
  end
  -- nu 0.117's command line (lib/rt/nucli.lua): it sets the script, its arguments and the dialect itself
  local nucli
  if base == "nu" then
    local r = cli("nucli", argv, own)
    if r then return r end
    nucli = true
  end
  if not as and base ~= "sh" and (R.luacmd[base] or vp.isapplet(base) or util[base]) then as = base end
  if as then
    if not DSH_CHILD then
      vp.write(2, as .. ": this build runs its utilities only inside the shell\n")
      return 127
    end
    local av = as == base and argv[1] ~= "--applet" and argv[1] ~= "--applet-c"
        and table.move(argv, 1, #argv, 2, {base})
      or table.move(argv, 2, #argv, 1, {})
    S.bashpath = hasbashpath(vp.environ())
    -- we are the child already
    S.arg0 = as
    R.direct = true
    R.utilname = as
    vp.utilproc()
    -- the limits a shell's ulimit gave it are this utility's own now: it does not run without them
    local limited, why = vp.rlapply()
    if not limited then
      vp.write(2, as .. ": cannot set the limits it was given: " .. why .. "\n")
      return 126
    end
    R.utilproc = true
    -- the command this process is, by this very table: only that one may become what it starts (env, nice, nohup, stdbuf:
    -- R.isown). A command it starts has a list of its own, whatever its name (exec env xargs -n1 env CMD)
    R.ownargv = av
    if not (R.luacmd[as] or vp.isapplet(as) or util[as]) then
      vp.write(2, "dialectsh: " .. as .. ": no such utility\n")
      return 127
    end
    -- the program chosen is this one: its utility runs, not one found on PATH again (a call it does not support
    -- goes to another of that name). With ours turned off (DSH_NOAPPLET), another of that name runs, never this one
    local k
    if util[as] then
      k = {"builtin", util[as]}
    elseif os.getenv("DSH_NOAPPLET") then
      local p = R.which(S, as, true)
      if not p then
        vp.write(2, as .. ": the built-in " .. as .. " is turned off (DSH_NOAPPLET) and no other " .. as
          .. " is on PATH\n")
        return 127
      end
      k = {"external", p}
    else
      k = {R.luacmd[as] and "lua" or "applet", R.luacmd[as], check = true}
    end
    -- (one exec event for one start: the program of ours that started this one has raised it)
    k.asked = asked and k[1] ~= "external"
    return toplevel(S, function(S) S.st = R.exec(S, av, nil, true, k) end)
  end
  if (base == "sh" or own == "dialectsh-sh") and R.bashsh(S) then
    S.as_sh = true
    base = "bash"
  end
  if base ~= "bash" and (argv[1] == "--version" or argv[1] == "--help") then
    local v = R.version(base)
    if v then
      return info(argv[1] == "--help" and R.usage(own, base) or v .. "\n")
    end
  end
  R.dump = not vp.libembedded() and os.getenv("DSH_DUMP")
  -- (--dialect bash first: as if run as bash; its runtime sets up what the bash state needs. dsh-sh and dsh-dsh speak
  -- one dialect only, which the checks below hold them to)
  if base ~= "bash" and base ~= "dsh-sh" and base ~= "dsh-dsh" and argv[1] == "--dialect" and argv[2] == "bash" then
    base = "bash"
    argv = table.move(argv, 3, #argv, 1, {})
  end
  -- nu scripts: the nu dialect, as --dialect nu
  if base == "nu" then
    S.dialect = "nu"
  elseif base == "dialectsh-python" then
    S.dialect = "python"
  elseif base == "dialectsh" then
    S.dialect = "dsh"
  end
  if nucli then
  elseif base == "bash" then
    local r = R.bx.args(S, argv)
    if r then return r end
  else
    local i, dashc = 1, false
    -- an option set refuses (told by set): the shell does not start, status 2
    local d0 = S.dialect
    local clibad
    local function cliset(t)
      if clibad then return end
      local ok, r = pcall(B.set, S, t)
      if not ok then
        if type(r) == "table" and r.k == "exit" then
          clibad = 2
          return
        end
        error(r, 0)
      end
      if r and r ~= 0 then clibad = 2 end
    end
    -- --version or --help: by the frontend of a --dialect NAME before it
    local function about(x)
      local d = S.dialect
      local front = d ~= d0 and (d == "dsh" and "dialectsh" or d and NAMES["dialectsh-" .. d])
      if front and front ~= base and base ~= "dsh-sh" and base ~= "dsh-dsh" then
        __as = "dialectsh"
        return __main({[0] = argv[0], "--dialect", d, x})
      end
      return info(x == "--help" and R.usage(own, base) or (R.version(base) or R.version("dialectsh")) .. "\n")
    end
    while argv[i] do
      local x = argv[i]
      if dashc and S.dialect == "sh" and (x == "-" or x == "--") then
        i = i + 1
        break
      end
      if dashc and not x:match("^[-+][%a]") and x ~= "--" and x ~= "--dialect" and not x:match("^%-%-dialect=") then
        break
      end
      if x == "--untrusted" or x == "--untrusted=2" then
        vp.untrusted(true)
        i = i + 1
      elseif x == "--check" then
        S.check = true
        i = i + 1
      elseif x == "--untrusted=3" then
        return R.nolevel3()
      elseif x == "--dialect" then
        S.dialect = argv[i + 1]
        i = i + 2
      elseif x:match("^%-%-dialect=") then
        S.dialect = x:sub(11)
        i = i + 1
      elseif S.dialect == "python" and x == "-E" then
        S.python_ignore_env = true
        i = i+1
      elseif S.dialect == "python" and x:sub(1,2) == "-X" then
        if x == "-X" then
          i = i+1
          if not argv[i] or argv[i]:match("^%-%-untrusted") then
            vp.write(2, "python: -X requires an argument\n")
            return 2
          end
        end
        local options = S.python_xoptions or {}
        options[#options+1] = x == "-X" and argv[i] or x:sub(3)
        S.python_xoptions = options
        i = i+1
      elseif x == "-q" and S.dialect == "python" then
        -- The Python prompt already omits the startup banner.
        i = i + 1
      elseif S.dialect == "python" and x:find("^%-[ISOBWPVdRt]") then
        vp.write(2, own .. ": " .. R.need("hints").text("python", x:sub(1, 2), "option " .. x:sub(1, 2), S) .. "\n")
        return 2
      elseif x == "-m" and S.dialect == "python" then
        if not argv[i+1] then
          vp.write(2, "python: -m requires a module name\n")
          return 2
        end
        S.python_module = argv[i+1]
        argv[i+1] = ""
        dashc = true
        i = i+1
        break
      elseif x == "--dump" then
        break
      elseif x == "-" and S.dialect == "python" then
        -- the program comes from standard input, and what follows are its arguments
        S.python_dash, S.forcestdin = true, true
        i = i + 1
        break
      elseif x == "--" or x == "-" then
        i = i + 1
        if S.dialect == "python" and not dashc and argv[i] == "-" then
          S.python_dash, S.forcestdin = true, true
          i = i + 1
        end
        break
      elseif not x:match("^[-+].") then
        break
      elseif x == "--version" or x == "--help" then
        -- an option refused before it fails the start, as bash -Z --version does
        if clibad then return clibad end
        -- --dialect NAME before it: NAME's frontend answers, as dialectsh --dialect NAME --version does
        local d = S.dialect
        -- an unknown --dialect NAME is refused below, not answered with this binary's help
        if d ~= d0 and d and not DIALECTS[d] and not NAMES["dialectsh-" .. d] then break end
        return about(x)
      elseif x:match("^%-%-") then
        vp.write(2, own .. ": " .. x .. ": invalid option\n" .. R.usage(own, base))
        return 2
      else
        local on = x:sub(1, 1) == "-"
        local skip = false
        -- (Python's -c takes the rest of its word, if there is one, as the program)
        local flags, text = x:match("^(%-[bEhiqsuvx]*c)(.+)$")
        if flags and S.dialect == "python" then
          x = flags
          table.insert(argv, i + 1, text)
        end
        for c in x:sub(2):gmatch(".") do
          if c == "c" then
            dashc = true
          elseif c == "o" then
            cliset({"set", x:sub(1, 1) .. "o", argv[i + 1]})
            i = i + 1
          elseif c == "s" then
            S.forcestdin = true
          elseif c == "l" then
            if on then S.shlogin = true end
          elseif c == "i" then
            S.interactive_flag = on
          elseif c == "h" and on and (S.dialect == "dsh" or S.dialect == "python") then
            -- (-h is hashall in sh; neither dialectsh script nor Python has that option)
            if clibad then return clibad end
            return about("--help")
          else
            cliset({"set", x:sub(1, 1) .. c})
          end
        end
        i = i + (skip and 2 or 1)
      end
    end
    if clibad then return clibad end
    if S.dialect == "python" and HASPY and not vp.untrusted() and not R.need("python/cli")(S) then return 1 end
    if not DIALECTS[S.dialect]
        or S.dialect == "lua" and vp.libembedded() and not os.getenv("DSH_TEST_LUA") then
      -- lua is the runtime's own, for tests: a release build refuses it unless DSH_TEST_LUA is set (t/check.sh,
      -- t/release.sh)
      local d = S.dialect
      local why = d == nil and "--dialect needs a name" or d == "zsh" and "--dialect zsh must be the first option"
        or "unknown dialect '" .. d .. "'"
      vp.write(2, own .. ": " .. why
        .. "; the dialects are sh, dsh (dialectsh script), bash, zsh, nu, make, just, ninja"
        .. (HASPY and ", task and python" or " and task") .. "; jq is dialectsh-jq\n")
      return 2
    end
    if (argv[0] or ""):match("^%-") then S.shlogin = true end
    -- (what follows python's "-" are the program's arguments, a "--" too)
    if argv[i] == "--" and not (dashc and S.dialect == "sh") and not S.python_dash then i = i + 1 end
    -- input modes are exclusive: a prompt takes one language. Today only sh has one; `dsh-sh` is that mode and nothing
    -- else
    -- (before --check, which holds to them too)
    if base == "dsh-sh" and S.dialect ~= "sh" then
      vp.write(2, own .. ": this program speaks only sh\n")
      return 2
    end
    if base == "dsh-dsh" then
      if S.dialect ~= "sh" and S.dialect ~= "dsh" then
        vp.write(2, own .. ": this program speaks only dialectsh script\n")
        return 2
      end
      S.dialect = "dsh"
    end
    -- A later --dialect bash (after shell options) also needs the bash runtime state.
    if S.dialect == "bash" then R.bx.init(S) end
    -- --check takes files (dsh-dsh reads each as dialectsh script, as it runs one); -c text is not one
    if S.check then
      if dashc then
        vp.write(2, own .. ": --check takes files, not -c: put the code in a .dsh file\n")
        return 2
      end
      return R.check(S, table.move(argv, i, #argv, 1, {}))
    end
    if argv[i] == "--dump" then
      if argv[i + 1] == nil then
        vp.write(2, own .. ": --dump requires TEXT\n")
        return 2
      end
      local ok, c = pcall(R.compile, S.dialect, argv[i + 1], S)
      if not ok then
        if type(c) == "table" and c.k == "syntax" then
          R.report(S, c)
          return 2
        end
        error(c, 0)
      end
      io.write(c, "\n")
      return 0
    end
    if dashc then
      if not argv[i] then
        vp.write(2, "dialectsh: -c requires an argument\n")
        return 2
      end
      S.script = argv[i]
      if S.dialect == "python" then
        S.pos = table.move(argv, i + 1, #argv, 1, {})
      else
        if argv[i + 1] then S.arg0 = argv[i + 1] end
        S.pos = table.move(argv, i + 2, #argv, 1, {})
      end
    elseif S.forcestdin then
      S.pos = table.move(argv, i, #argv, 1, {})
    elseif argv[i] then
      S.file = argv[i]
      S.arg0 = argv[i]
      S.pos = table.move(argv, i + 1, #argv, 1, {})
    end
    if S.dialect == "sh" and S.interactive_flag then S.inter = true end
    if (S.dialect == "sh" or S.dialect == "dsh") and not S.script and not S.file and not S.forcestdin and vp.isatty(0)
          and vp.isatty(1) then
      S.prompt = true
      S.inter = true
    end
  end
  -- the pipes of standard output and error as the shell starts: what lib/rt/exitjobs.lua leaves open
  local ends = {channel = channel}
  if S.dialect == "sh" or S.bash then ends.out, ends.err = channel(1), channel(2) end
  local st = toplevel(S, R.main)
  -- the jobs hear the hangup: of the dsh prompt's on any end (sh's never, as dash's); of interactive bash when it hung
  -- up itself (its SIGHUP, or a terminal gone: a read failed, or the terminal of fds 0 and 2 answers no more, as the
  -- input may end before the signal is in), or a login shell that exits with huponexit set (a stopped one is continued
  -- to take it); disown -h keeps one out
  -- (the terminal's SIGHUP may come in meanwhile, in any call: it is what the shell dies of, then the jobs are told)
  local function hupall()
    local hung = S.bash and S.inter and not S.sub
      and (S.diedof == 1 or R.hungup or S.tty and not vp.isatty(0) and not vp.isatty(2))
    local hup = (S.prompt and not S.bash and S.dialect ~= "sh") or hung
      or (S.bash and S.inter and not S.sub and S.loginsh and S.shopt and S.shopt.huponexit)
    if hup then
      for _, j in ipairs(S.jobs) do
        if not j.st and not j.nohup and not j.hupd then
          vp.kill(j.id, 1)
          j.hupd = true
          if vp.stopped(j.id) then vp.kill(j.id, 18) end
        end
      end
    end
  end
  for _ = 1, 3 do
    local ok, e = pcall(hupall)
    if ok then break end
    if type(e) == "table" and e.k == "sig" then
      st = 128 + e.n
      S.diedof = S.diedof or e.n
      vp.died(e.n)
    else
      error(e, 0)
    end
  end
  -- (DSH_EXIT_JOBS=wait: so do the shell's own jobs, lib/rt/exitjobs.lua)
  ends.over = not (S.jobs[1] and R.need("exitjobs").waits(S))
  -- background strands live on until they end, as processes would; a signal meanwhile ends the shell.
  -- Once nothing runs, a pending trap runs once more and the shell ends: under a flood of a trapped signal the queue
  -- never stays empty
  local final
  while true do
    local done
    local ok, e = pcall(function()
      if S.trapq then R.runtraps(S) end
      done = (ends.over or not S.jobs[1] or R.need("exitjobs").step(S, ends)) and vp.drain()
      checksig(S)
    end)
    if not ok then
      if type(e) == "table" and e.k == "sig" then
        st = 128 + e.n
        vp.died(e.n)
        break
      elseif type(e) == "table" and e.k == "exit" and not e.err then
        st = e.n
        break
      elseif type(e) == "table" and e.k == "exit" then
        st = e.n
      end
    end
    if done and (final or not S.trapq) then break end
    final = done
  end
  if os.getenv("DSH_STATS") then
    local c = vp.counts()
    vp.write(2, string.format("[stats] children=%d strands=%d applets=%d\n", c.spawn, c.strand, c.applet))
  end
  return st
end
-- DSH_PROF=FILE (development builds): the main state's run sampled by rt/prof.lua, its report written at the end
if os.getenv("DSH_PROF") and not vp.libembedded() then
  local main0 = __main
  function __main(argv)
    local P = R.need("prof")
    P.start()
    local r = table.pack(pcall(main0, argv))
    debug.sethook()
    P.write()
    if not r[1] then error(r[2], 0) end
    return r[2]
  end
end

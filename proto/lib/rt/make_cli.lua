-- SPDX-License-Identifier: MIT
local R, vp = R, vp
local M = {output = R.need("make_output").new}
local find, match, sub, gsub, concat = string.find, string.match, string.sub, string.gsub, table.concat
-- GNU removes leading ./ components from file identities, but keeps ./ for the directory itself.
local function filename(s)
  while sub(s, 1, 2) == "./" do
    local rest = gsub(s, "^%./+", "")
    if rest == "" then return "./" end
    s = rest
  end
  return s end
-- Quote pairs of backslashes before a delimiter. An odd one protects the delimiter itself.
function M.rulecolon(text)
  local parts, start = {}, 1
  while true do
    local pos = find(text, ":", start, true)
    if not pos then
      if start == 1 then return text end
      parts[#parts + 1] = sub(text, start)
      return concat(parts)
    end
    local first = pos
    while first > start and sub(text, first - 1, first - 1) == "\\" do first = first - 1 end
    local count = pos - first
    parts[#parts + 1] = sub(text, start, first - 1) .. string.rep("\\", count // 2)
    if count % 2 == 0 then return concat(parts), sub(text, pos + 1) end
    parts[#parts + 1] = ":"
    start = pos + 1
  end
end

function M.rulewords(text)
  if not find(text, "\\", 1, true) then return text:gmatch("%S+") end
  -- NUL cannot occur in a filename. Protect quoted blanks while splitting words.
  local quoted = gsub(text, "(\\+)([ \t])", function(slashes, blank)
    local prefix = string.rep("\\", #slashes // 2)
    if #slashes % 2 == 0 then return prefix .. blank end
    return prefix .. "\0" .. (blank == " " and "s" or "t")
  end)
  local nextword = quoted:gmatch("%S+")
  return function()
    local word = nextword()
    if word then return (gsub(word, "%z([st])", {s = " ", t = "\t"})) end
  end
end

-- command line ------------------------------------------------------------------------------------------------------
local LETTER = {d = "d", L = "L", B = "B", e = "e", i = "i", k = "k", n = "n", q = "q", r = "r", R = "R", s = "s", S = "S", t = "t", w = "w"}
local LONG = {["check-symlink-times"] = "L",
  trace = "trace", ["always-make"] = "B", ["environment-overrides"] = "e", ["ignore-errors"] = "i", ["keep-going"] = "k", ["dry-run"] = "n",
  ["just-print"] = "n", recon = "n", ["no-builtin-rules"] = "r", ["no-builtin-variables"] = "R", silent = "s", quiet = "s",
  ["no-keep-going"] = "S", stop = "S", ["print-directory"] = "w", question = "q", touch = "t"}
local UNSUP = {p = "--print-data-base", o = "--old-file"}
local UNSUPLONG = {["print-data-base"] = 1, ["old-file"] = 1, ["assume-old"] = 1}
-- a refusal in the words of lib/rt/hints/make.lua
local function unsupported(what, key) return "unsupported: " .. R.need("hints").text("make", what, key) end
M.unsupported = unsupported
local function newopt() return {db = {}, f = {}, C = {}, I = {}, W = {}, goals = {}, vars = {}, eval = {}} end
-- GNU make's arguments -> opt (letters as keys); nil and a message for an unknown or unsupported one
-- the argument of -j as GNU make reads it: blanks, a sign and digits, nothing after; the number is taken as an unsigned 32 bit
-- value (more digits than fit give the largest), and 0 is refused; a number no run could use is as bare -j. nil: refused
local function jobsnum(v)
  local sg, d = match(v, "^%s*([-+]?)(%d+)$") if not d then return nil end
  d = match(d, "^0*(.*)$")
  local n = #d > 18 and 0xFFFFFFFF or (math.tointeger(tonumber(d == "" and "0" or d)) or 0) & 0xFFFFFFFF
  if #d > 18 then n = 0xFFFFFFFF elseif sg == "-" then n = (-n) & 0xFFFFFFFF end
  if n == 0 then return nil end
  return n > 65535 and math.huge or n end
-- GNU accepts comma-separated categories, using the first letter of each.
-- Preserve the spelling in MAKEFLAGS and merge categories from all origins.
local function adddebug(opt, arg)
  opt.debug = opt.debug or {}
  for _, value in ipairs(opt.debug) do if value == arg then return end end
  opt.debug[#opt.debug + 1] = arg
end

local function categories(opt)
  local flags = opt.d and {a = true} or {}
  for _, list in ipairs(opt.debug or {}) do
    for word in list:gmatch("[^, ]+") do
      local key = word:sub(1, 1):lower()
      if key == "n" then
        flags = {}
        opt.d = nil
      else flags[key] = true end
    end
  end
  if flags.a then
    for k in ("bivmjpw"):gmatch(".") do flags[k] = true end
  end
  if flags.i or flags.v or flags.m then flags.b = true end
  opt.db = flags
end

function M.startdebug(opt, out)
  categories(opt)
  if opt.db.b then
    out("dialectsh " .. R.VERSION .. " (GNU Make 4.4.1 compatible)\nReading makefiles...\n")
  end
end

function M.options(args, opt)
  opt = opt or newopt()
  -- false means an explicit cancellation (-S), distinct from the unset
  -- flag inherited from a parent make or assigned by a makefile.
  local function switch(key)
    if key == "S" then opt.k = false else opt[key] = true end
  end
  local i, n = 1, #args
  local function var(a) local k, op, v = match(a, "^([^%s=:+?!]+)%s*([:+?!]*=)(.*)$")
    if not k then return false end
    if op ~= "=" and op ~= ":=" and op ~= "::=" and op ~= ":::=" and op ~= "!=" and op ~= "+=" and op ~= "?=" then
      return nil, unsupported("the command-line assignment " .. a, "assignment") end
    opt.vars[#opt.vars + 1] = {k, op, (gsub(v, "^%s+", ""))} return true end
  while i <= n do
    local a = args[i]
    if a == "--" then for k = i + 1, n do local ok, e = var(args[k])
      if ok == nil then return nil, e end if not ok then opt.goals[#opt.goals + 1] = filename(args[k]) end end break
    elseif sub(a, 1, 2) == "--" then
      local name, val = match(a, "^%-%-([^=]+)=(.*)$") name = name or sub(a, 3)
      local function need() if val then return val end i = i + 1 if args[i] == nil then return nil end return args[i] end
      if LONG[name] then switch(LONG[name])
      elseif name == "output-sync" then opt.output = val or "target"
      elseif name == "sync-mutex" then opt.mutex = val
      elseif name == "debug" then
        val = val or "basic"
        for word in val:gmatch("[^, ]+") do
          if not word:match("^[aAbBiIjJmMnNpPvVwW]") then
            return nil, "unknown debug level specification '" .. word .. "'"
          end
        end
        adddebug(opt, val)
      -- (of -w and --no-print-directory the later one counts)
      elseif name == "no-print-directory" then opt.w = false
      elseif name == "what-if" or name == "new-file" or name == "assume-new" then
        local d = need()
        if not d then return nil, "option '--" .. name .. "' requires an argument" end
        opt.W[#opt.W + 1] = d
      elseif name == "warn-undefined-variables" then opt.warn = true
      elseif name == "shuffle" then
        if not val or val == "random" then val = tostring(math.random(1 << 30)) end
        if val ~= "reverse" and val ~= "none" and val ~= "identity" and not math.tointeger(val) then
          return nil, "invalid shuffle mode: " .. val
        end
        opt.shuffle = val
      elseif name == "no-silent" then opt.s = false
      elseif name == "directory" then local d = need() if not d then return nil, "option '--directory' requires an argument" end opt.C[#opt.C + 1] = d
        opt.cpos = opt.cpos or {} opt.cpos[#opt.cpos + 1] = {i, val and "--directory=" or ""}
      elseif name == "file" or name == "makefile" then
        local d = need() if not d then return nil, "option '--file' requires an argument" end opt.f[#opt.f + 1] = d
      elseif name == "include-dir" then local d = need() if not d then return nil, "option '--include-dir' requires an argument" end opt.I[#opt.I + 1] = d
      elseif name == "jobs" and val then
        opt.j = jobsnum(val)
        if not opt.j then return nil, "the -j option requires a positive integer argument" end
      elseif name == "jobs" then
        if args[i + 1] and match(args[i + 1], "^%d+$") then
          i = i + 1 opt.j = jobsnum(args[i]) if not opt.j then return nil, "the -j option requires a positive integer argument" end
        else opt.j = math.huge end
      elseif name == "load-average" or name == "max-load" then if not val and tonumber(args[i + 1] or "") then i = i + 1 val = args[i] end opt.l = val or false
      elseif name == "eval" then local d = need() if not d then return nil, "option '--eval' requires an argument" end opt.eval[#opt.eval + 1] = d
      elseif name == "jobserver-style" then
        local style = need()
        if style ~= "pipe" and style ~= "fifo" then opt.badstyle = style or "" else opt.style = style end
      elseif name == "jobserver-auth" or name == "jobserver-fds" then opt.js = val
      -- (a restart after remaking a makefile: the file that holds what was read from standard input)
      elseif name == "temp-stdin" then opt.resumeStdin = val or ""
      elseif name == "version" then opt.version = true
      elseif name == "help" then opt.help = true
      elseif UNSUPLONG[name] then return nil, unsupported("the option --" .. name)
      else return nil, "unrecognized option '" .. a .. "'" end
    elseif sub(a, 1, 1) == "-" and #a > 1 then
      local k = 2
      while k <= #a do
        local c = sub(a, k, k)
        if LETTER[c] then switch(c) k = k + 1
        elseif c == "O" then
          opt.output = k == #a and "target" or sub(a, k + 1)
          break
        elseif c == "b" or c == "m" then k = k + 1
        elseif c == "v" then opt.version = true k = k + 1
        elseif c == "h" then opt.help = true k = k + 1
        elseif c == "C" or c == "f" or c == "I" or c == "E" or c == "W" then
          local v = sub(a, k + 1) local pre = sub(a, 1, k) if v == "" then i = i + 1 v = args[i] pre = "" end
          if not v then return nil, "option requires an argument -- '" .. c .. "'" end
          if c == "C" then opt.cpos = opt.cpos or {} opt.cpos[#opt.cpos + 1] = {i, pre} end
          local l = c == "E" and opt.eval or opt[c] l[#l + 1] = v break
        elseif c == "j" or c == "l" then
          local v = sub(a, k + 1)
          if v == "" and (c == "j" and args[i + 1] and match(args[i + 1], "^%d+$") or c == "l" and tonumber(args[i + 1] or "")) then i = i + 1 v = args[i] end
          if c == "j" then if v == "" then opt.j = math.huge else opt.j = jobsnum(v)
            if not opt.j then return nil, "the -j option requires a positive integer argument" end end
          else opt.l = v ~= "" and v end
          break
        elseif UNSUP[c] then return nil, unsupported("the option -" .. c, "the option " .. UNSUP[c])
        else return nil, "invalid option -- '" .. c .. "'" end
      end
    else local ok, e = var(a) if ok == nil then return nil, e end if not ok then opt.goals[#opt.goals + 1] = filename(a) end end
    i = i + 1
  end
  if opt.output and not ({target = true, line = true, recurse = true, none = true})[opt.output] then
    return nil, "unknown output-sync type '" .. opt.output .. "'"
  end
  return opt end
-- MAKEFLAGS from the make above: "ks -- X=1", " -j4 --jobserver-auth=fifo:F", "n"
local function unescape(w) return (gsub(w, "\\(.)", "%1")) end
local function flagwords(s) local t, cur, i = {}, {}, 1
  while i <= #s do local c = sub(s, i, i)
    if c == "\\" and i < #s then cur[#cur + 1] = sub(s, i, i + 1) i = i + 2
    elseif c == " " or c == "\t" then if cur[1] then t[#t + 1] = concat(cur) cur = {} end i = i + 1
    else cur[#cur + 1] = c i = i + 1 end end
  if cur[1] then t[#t + 1] = concat(cur) end return t end
local function inherited(mf, opt)
  local ws = flagwords(mf or "")
  local args, vars = {}, false
  for k, w in ipairs(ws) do
    if vars then args[#args + 1] = gsub(unescape(w), "%$%$", "$")
    elseif find(w, "^%-%-eval=") then args[#args + 1] = gsub(unescape(w), "%$%$", "$")
    elseif w == "--" then vars = true args[#args + 1] = "--"
    elseif k == 1 and not find(w, "^%-") and not find(w, "=", 1, true) then args[#args + 1] = "-" .. w
    else args[#args + 1] = unescape(w) end end
  local saved = {f = opt.f, C = opt.C, goals = opt.goals}
  local o2 = newopt()
  local ok, e = M.options(args, o2)
  if not ok then return nil, e end
  for k, v in pairs(o2) do if k ~= "f" and k ~= "C" and k ~= "goals" and k ~= "vars" and k ~= "eval" and k ~= "I" and opt[k] == nil then opt[k] = v end end
  if o2.debug and opt.debug ~= o2.debug then
    for _, arg in ipairs(opt.debug) do adddebug(o2, arg) end
    opt.debug = o2.debug
  end
  -- Apply local arguments last so += sees the inherited definition with its original flavor.
  opt.eval = table.move(opt.eval, 1, #opt.eval, #o2.eval + 1, o2.eval)
  opt.vars = table.move(opt.vars, 1, #opt.vars, #o2.vars + 1, o2.vars)
  opt.f, opt.C, opt.goals = saved.f, saved.C, saved.goals
  for _, d in ipairs(o2.I) do opt.I[#opt.I + 1] = d end
  return opt end

-- `dsh-make ARGS` (or dsh called as make): options, -C, the makefile; the rest runs as the make dialect
-- make's own removals go through the session's policy as a write of the name (R.remove), as a utility's do:
-- true, or nil and the reason
local function premove(_, p) return R.remove(p) end
M.premove = premove

-- Only remove the file we created, even if a recipe replaced the name.
local function identity(st)
  if st and st.type == "f" then return st.dev .. ":" .. st.ino end
end

-- which strand this is, in every process: where strands are processes the first one of each may have the same number
function M.me()
  local id, pid = vp.self()
  return id .. ":" .. pid
end

function M.removeStdin(S, opt)
  local path = opt.tempstdin
  opt.tempstdin = nil
  if path and opt.stdinId and identity(vp.stat(path, true)) == opt.stdinId then
    premove(S, path)
  end
end

-- Copy standard input in bounded chunks. A read failure must not turn a
-- partial makefile into a successful build, even if it ended at a newline.
local function copyStdin(S, opt)
  local path = opt.tempstdin
  local fd = R.open(S, path, "x")
  if not fd then return false end
  opt.stdinId = identity(vp.stat("/proc/thread-self/fd/" .. fd))
  local complete = false
  while true do
    local chunk = vp.read(0, 65536)
    if chunk == "" then
      complete = true
      break
    end
    if not chunk or not vp.write(fd, chunk) then break end
  end
  if vp.close(fd) and complete and opt.stdinId then return true end
  M.removeStdin(S, opt)
  return false
end

function M.cli(S, argv)
  local prog = argv.makecmd and "dialectsh-make" or (argv[0] or "make"):match("[^/]*$") if prog == "" then prog = "make" end
  local args = table.move(argv, 1, #argv, 1, {})
  local opt, e = M.options(args)
  if not opt then vp.write(2, prog .. ": " .. e .. "\n")
    if not e:find("^unsupported") then vp.write(2, prog .. ": run '" .. prog .. " --help' for the options\n") end return 2 end
  local function printinfo(text)
    local ok, why = vp.write(1, text)
    if ok then return 0 end
    vp.write(2, prog .. ": write error: " .. why .. "\n")
    return 1
  end
  if opt.version then return printinfo(R.version("make") .. "\n") end
  -- make[N] in messages below the top make
  local function envv(n) local r = S.vars and S.vars[n] if r then return type(r) == "table" and r.v or r end return os.getenv(n) end
  local lvl = math.tointeger(tonumber(envv("MAKELEVEL") or "")) local who = (lvl and lvl > 0) and prog .. "[" .. lvl .. "]" or prog
  if opt.badstyle then
    vp.write(2, who .. ": *** unknown jobserver auth style '" .. opt.badstyle .. "'.  Stop.\n")
    return 2
  end
  if opt.help then return printinfo("Usage: " .. prog .. " [options] [target] ...\n"
    .. "Options: -B -C DIR -d --debug[=FLAGS] -e -f FILE -i -I DIR -W FILE -j [N] -k -n -O[MODE] -r -R -s -S -w --no-print-directory --eval=TEXT -v\n"
    .. "A subset of GNU make 4.4.1; see docs/frontends/make.md in the dialectsh source.\n") end
  opt.prog = argv[0] or "make" opt.name = prog
  -- Keep the frontend link name when a recursive make runs in another directory.
  local relative = not argv.makecmd and find(opt.prog, "/", 1, true) and sub(opt.prog, 1, 1) ~= "/"
  local savecaller = opt.C[1] and (opt.vars[1] or envv("MAKEFLAGS"))
  if relative or savecaller then
    local cwd = vp.getcwd()
    if not cwd then vp.write(2, who .. ": *** cannot determine the working directory.  Stop.\n") return 2 end
    if relative then opt.prog = cwd .. "/" .. opt.prog end
    if savecaller then opt.caller = cwd end end
  for _, d in ipairs(opt.C) do local ok, e = vp.chdir(d) if not ok then e = tostring(e or "No such file or directory")
    vp.write(2, who .. ": *** " .. d .. ": " .. (e:match("^.*: (.-)$") or e) .. ".  Stop.\n") return 2 end end
  if #opt.C > 0 then local cwd = vp.getcwd() S.cwd = cwd if S.vars.PWD then S.vars.PWD = {v = cwd, x = true} end end
  -- -f -: the makefile read from standard input goes to a temporary file, as GNU's, removed when make ends (a
  -- restart gets its name with --temp-stdin)
  local nstdin = 0 for _, f in ipairs(opt.f) do if f == "-" then nstdin = nstdin + 1 end end
  if nstdin > 1 then vp.write(2, who .. ": *** Makefile from standard input specified twice.  Stop.\n") return 2 end
  local prefix = (envv("MAKE_TMPDIR") or envv("TMPDIR") or "/tmp") .. "/GmDsh"
  if opt.resumeStdin then
    -- A private restart argument never grants cleanup rights on its own.
    local path, id = match(opt.resumeStdin, "^(.*):([%d%-]+:[%d%-]+)$")
    local restarts = tonumber(envv("MAKE_RESTARTS") or "") or 0
    if nstdin ~= 1 or restarts < 1 or not path or sub(path, 1, #prefix) ~= prefix
        or not match(sub(path, #prefix + 1), "^%d+%-%d+$") or identity(vp.stat(path, true)) ~= id then
      vp.write(2, who .. ": *** invalid --temp-stdin restart file.  Stop.\n")
      return 2
    end
    opt.tempstdin, opt.stdinId = path, id
  end
  if nstdin == 1 then
    if not opt.tempstdin then
      opt.tempstdin = prefix .. vp.self() .. "-" .. math.random(1 << 30)
      if not copyStdin(S, opt) then
        vp.write(2, who .. ": *** cannot store makefile from stdin to a temporary file.  Stop.\n")
        return 2
      end
    end
    for k, f in ipairs(opt.f) do
      if f == "-" then opt.f[k] = opt.tempstdin end
    end
  end
  local file = opt.f[1]
  -- A different -f operand can fail before the frontend registers its
  -- normal exit cleanup. Remove the stdin copy on these paths as well.
  local function fileError(message)
    M.removeStdin(S, opt)
    vp.write(2, who .. ": " .. message)
    return 2
  end
  if file and not vp.stat(file) then
    return fileError(file .. ": No such file or directory\n" .. who .. ": *** No rule to make target '" .. file .. "'.  Stop.\n")
  end
  if not file then for _, n in ipairs{"GNUmakefile", "makefile", "Makefile"} do if vp.stat(n) then file = n break end end end
  if file then
    local st = vp.stat(file)
    if st and st.type == "d" then return fileError("*** " .. file .. ": Is a directory.  Stop.\n") end
    if st and not vp.access(file, "r") then
      return fileError(file .. ": Permission denied\n" .. who .. ": *** No rule to make target '" .. file .. "'.  Stop.\n")
    end
  end
  -- Restart in the caller when assignments need its directory. Otherwise -C has already taken effect.
  opt.argv = table.move(args, 1, #args, 1, {})
  if not opt.caller then for _, c in ipairs(opt.cpos or {}) do opt.argv[c[1]] = c[2] .. "." end end
  if opt.tempstdin and not opt.resumeStdin then
    -- Insert before any -- that terminates the option list.
    table.insert(opt.argv, 1, "--temp-stdin=" .. opt.tempstdin .. ":" .. opt.stdinId)
  end
  -- A standalone binary needs the selector for both recursive make and a restart.
  if argv.makecmd then
    opt.argv0, opt.prog = argv[0], argv.makecmd
    table.insert(opt.argv, 1, "--dialect=make") end
  S.make = opt opt.owner = M.me()
  if file then return {[0] = argv[0], "--dialect", "make", file} end
  opt.nofile = true
  return {[0] = argv[0], "--dialect", "make", "-c", ""} end

function M.includedirs(opt)
  local dirs, defaults = {}, true
  local function includedir(path)
    local st = vp.stat(path)
    if st and st.type == "d" then dirs[#dirs + 1] = path end
  end
  for _, path in ipairs(opt.I) do
    if path == "-" then dirs, defaults = {}, false else includedir(path) end
  end
  if defaults then
    includedir("/usr/local/include")
    includedir("/usr/include")
  end
  return dirs
end

-- GNU's form: the letters, then -I dirs, -j, -l and long options, then the variables
-- (auth is the jobserver record once the server is ready)
function M.flagsvalue(opt, vars, cmdline, jobs, auth)
  local letters = ""
  for _, c in ipairs{"B", "d", "e", "i", "k", "L", "n", "q", "r", "R", "s", "S", "t", "w"} do
    if opt[c] or c == "S" and opt.k == false then letters = letters .. c end
  end
  local l, seen = {}, {}
  for _, d in ipairs(opt.I) do if not seen[d] then seen[d] = true l[#l + 1] = "-I" .. d end end
  if opt.j then
    l[#l + 1] = "-j" .. (jobs == math.huge and "" or jobs)
  end
  if opt.l then l[#l + 1] = "-l" .. opt.l end
  for _, text in ipairs(opt.eval) do
    local escaped = gsub(text, "([%s\\])", "\\%1")
    l[#l + 1] = "--eval=" .. gsub(escaped, "%$", "$$$$")
  end
  if opt.output then l[#l + 1] = "-O" .. opt.output end
  if auth then l[#l + 1] = "--jobserver-auth=" .. auth end
  if opt.mutex then l[#l + 1] = "--sync-mutex=" .. opt.mutex end
  if opt.s == false then l[#l + 1] = "--no-silent" end
  for _, arg in ipairs(opt.debug or {}) do l[#l + 1] = "--debug=" .. gsub(arg, " ", "\\ ") end
  if opt.trace then l[#l + 1] = "--trace" end
  if opt.w == false then l[#l + 1] = "--no-print-directory" end
  if opt.shuffle then l[#l + 1] = "--shuffle=" .. opt.shuffle end
  if opt.warn then l[#l + 1] = "--warn-undefined-variables" end
  local s = letters
  if #l > 0 then s = s .. " " .. concat(l, " ") end
  if vars.MAKEOVERRIDES and vars.MAKEOVERRIDES.v ~= "" and not cmdline.MAKEOVERRIDES then s = s .. " -- $(MAKEOVERRIDES)" end
  return s, (letters ~= "" and "-" .. letters or "") .. (#l > 0 and (letters ~= "" and " " or "") .. concat(l, " ") or "") end

function M.inherited(env0, opt)
  -- Each pass fills unset flags and prepends inherited assignments.
  for _, key in ipairs{"MAKEFLAGS", "GNUMAKEFLAGS"} do
    local ok, e = inherited(env0[key], opt)
    if not ok then
      vp.write(2, "make: " .. e .. "\n")
      error({k = "exit", n = 2, err = true}, 0)
    end
  end
end

M.filename, M.newopt = filename, newopt
M.flagwords, M.letters = flagwords, LETTER
-- With -L a link contributes its own time even if its destination is missing.
function M.linktime(path)
  local newest
  for _ = 1, 41 do
    local st = vp.stat(path, true)
    if not st then break end
    if not newest or st.mtime > newest then newest = st.mtime end
    if st.type ~= "l" then break end
    local dest = require("dfs").readlink(path)
    if not dest then break end
    if sub(dest, 1, 1) == "/" then path = dest
    else path = (match(path, "^.*/") or "") .. dest end
  end
  return newest
end

-- Shuffle scheduling lists only. Keep the original prerequisites for automatic variables.
function M.shuffle(names, opt, goals)
  local mode = opt.shuffle
  if mode == "none" or mode == "identity" then return names end
  local list, seen = {}, {}
  for _, name in ipairs(names) do
    if goals or not seen[name] then
      list[#list + 1] = name
      seen[name] = true
    end
  end
  if mode == "reverse" then
    for i = 1, #list // 2 do
      local j = #list + 1 - i
      list[i], list[j] = list[j], list[i]
    end
  elseif math.tointeger(mode) then
    local seed = opt.seed or math.tointeger(mode)
    for i = #list, 2, -1 do
      seed = (1664525 * seed + 1013904223) & 0xffffffff
      local j = 1 + ((seed * i) >> 32)
      list[i], list[j] = list[j], list[i]
    end
    opt.seed = seed
  end
  return list
end

-- The scheduler asks the gate only for jobs beyond the first.
function M.loadgate(S, limit, gate)
  local max = tonumber(limit)
  if not max or max < 0 then return gate end
  local function acquire()
    local sample = R.source(S, "/proc/loadavg")
    local load = sample and tonumber(match(sample, "^%S+"))
    if load and load >= max then return false end
    return not gate or gate.acquire()
  end
  return {acquire = acquire, release = function() if gate then gate.release() end end}
end
function M.initialflags(vars, cmdline, cmdnames, opt, flagsvalue)
  -- Forward each final assignment once, in reverse order of first definition.
  local vs = {} for k = #cmdnames, 1, -1 do local v = cmdline[cmdnames[k]]
    vs[#vs + 1] = v[1] .. v[2] .. gsub(v[3], "([%s\\])", "\\%1") end
  -- One doubling survives expansion of MAKEOVERRIDES, the other quotes dollars in MAKEFLAGS for the child.
  if #vs > 0 and not vars.MAKEOVERRIDES then vars.MAKEOVERRIDES = {f = "r", v = gsub(concat(vs, " "), "%$", "$$$$"), o = "default"} end
  local mf, mfl = flagsvalue(nil)
  -- (under -e a makefile cannot change it, as GNU)
  vars.MAKEFLAGS = {f = "r", v = mf, o = opt.e and "environment override" or "default", x = true}
  vars.MFLAGS = {f = "s", v = mfl, o = "default"}
end

function M.reparse(opt, fixed, text, stop)
  -- (the variables in it, after --, stay as they are)
  local t = {} for k, w in ipairs(flagwords(text)) do if w ~= "--" and not (find(w, "=", 1, true) and not find(w, "^%-")) then
    t[#t + 1] = (k == 1 and not find(w, "^%-") and not find(w, "=", 1, true)) and "-" .. w or w end end
  local o2, e = M.options(t, newopt()) if not o2 then stop(e) end
  for k in pairs(LETTER) do
    if o2[k] ~= nil and fixed[k] == nil then opt[k] = o2[k] end
  end
  for _, arg in ipairs(o2.debug or {}) do adddebug(opt, arg) end
  categories(opt)
  if o2.output and not opt.output then opt.output = o2.output end
  return o2
end

function M.wrap(m, who, cleanup, errw, failed_, QUESTION)
  local main = m.main
  m.main = R.need("utilout").main(who, function()
    local ok, e = pcall(main)
    if not ok and type(e) == "table" and e.k == "sig" then pcall(m.interrupted, e.n) end
    cleanup()
    if not ok then if failed_(e) then error({k = "exit", n = 2, err = true}, 0) end
      if e == QUESTION then error({k = "exit", n = 1, err = true}, 0) end
      if type(e) == "string" and not e:find("\n$") then errw(who .. ": *** " .. e .. ".  Stop.\n") error({k = "exit", n = 2, err = true}, 0) end
      error(e, 0) end end)
  -- a failure while reading ends the run as GNU make does
  local wrapped = {}
  for k, f in pairs(m) do if k ~= "main" and k ~= "interrupted" and type(f) == "function" then wrapped[k] = function(...)
      local ok, e = pcall(f, ...)
      if not ok then if failed_(e) then cleanup() error({k = "exit", n = 2, err = true}, 0) end error(e, 0) end
      return e end end end
  for k, f in pairs(wrapped) do m[k] = f end
end
return M

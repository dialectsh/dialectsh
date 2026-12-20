-- SPDX-License-Identifier: MIT
local R, vp = R, vp
local M = {}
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
local LETTER = {B = "B", e = "e", i = "i", k = "k", n = "n", q = "q", r = "r", R = "R", s = "s", S = "S", t = "t", w = "w"}
local LONG = {["always-make"] = "B", ["environment-overrides"] = "e", ["ignore-errors"] = "i", ["keep-going"] = "k", ["dry-run"] = "n",
  ["just-print"] = "n", recon = "n", ["no-builtin-rules"] = "r", ["no-builtin-variables"] = "R", silent = "s", quiet = "s",
  ["no-keep-going"] = "S", stop = "S", ["print-directory"] = "w", question = "q", touch = "t"}
local UNSUP = {d = "--debug", p = "--print-data-base", o = "--old-file", O = "--output-sync", L = "--check-symlink-times"}
local UNSUPLONG = {debug = 1, trace = 1, ["print-data-base"] = 1, ["old-file"] = 1, ["assume-old"] = 1,
  ["output-sync"] = 1, ["check-symlink-times"] = 1, ["shuffle"] = 1}
local function newopt() return {f = {}, C = {}, I = {}, W = {}, goals = {}, vars = {}, eval = {}} end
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
function M.options(args, opt)
  opt = opt or newopt()
  local i, n = 1, #args
  local function var(a) local k, op, v = match(a, "^([^%s=:+?!]+)%s*([:+?!]*=)(.*)$")
    if not k then return false end
    if op ~= "=" and op ~= ":=" and op ~= "::=" and op ~= ":::=" and op ~= "!=" and op ~= "+=" and op ~= "?=" then
      return nil, "unsupported: the command-line assignment " .. a end
    opt.vars[#opt.vars + 1] = {k, op, (gsub(v, "^%s+", ""))} return true end
  while i <= n do
    local a = args[i]
    if a == "--" then for k = i + 1, n do local ok, e = var(args[k])
      if ok == nil then return nil, e end if not ok then opt.goals[#opt.goals + 1] = filename(args[k]) end end break
    elseif sub(a, 1, 2) == "--" then
      local name, val = match(a, "^%-%-([^=]+)=(.*)$") name = name or sub(a, 3)
      local function need() if val then return val end i = i + 1 if args[i] == nil then return nil end return args[i] end
      if LONG[name] then opt[LONG[name]] = true if name == "no-keep-going" or name == "stop" then opt.k = nil end
      -- (of -w and --no-print-directory the later one counts)
      elseif name == "no-print-directory" then opt.w = false
      elseif name == "what-if" or name == "new-file" or name == "assume-new" then
        local d = need()
        if not d then return nil, "option '--" .. name .. "' requires an argument" end
        opt.W[#opt.W + 1] = d
      elseif name == "warn-undefined-variables" then opt.warn = true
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
      elseif name == "load-average" or name == "max-load" then if not val and tonumber(args[i + 1] or "") then i = i + 1 val = args[i] end opt.l = val or opt.l
      elseif name == "eval" then local d = need() if not d then return nil, "option '--eval' requires an argument" end opt.eval[#opt.eval + 1] = d
      elseif name == "jobserver-auth" or name == "jobserver-fds" then opt.js = val
      -- (a restart after remaking a makefile: the file that holds what was read from standard input)
      elseif name == "temp-stdin" then opt.tempstdin = val
      elseif name == "version" then opt.version = true
      elseif name == "help" then opt.help = true
      elseif UNSUPLONG[name] then return nil, "unsupported: the option --" .. name .. " is not in dialectsh-make"
      else return nil, "unrecognized option '" .. a .. "'" end
    elseif sub(a, 1, 1) == "-" and #a > 1 then
      local k = 2
      while k <= #a do
        local c = sub(a, k, k)
        if LETTER[c] then opt[c] = true if c == "S" then opt.k = nil end k = k + 1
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
          elseif v ~= "" then opt.l = v end
          break
        elseif UNSUP[c] then return nil, "unsupported: the option -" .. c .. " (" .. UNSUP[c] .. ") is not in dialectsh-make"
        else return nil, "invalid option -- '" .. c .. "'" end
      end
    else local ok, e = var(a) if ok == nil then return nil, e end if not ok then opt.goals[#opt.goals + 1] = filename(a) end end
    i = i + 1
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
  -- Apply local arguments last so += sees the inherited definition with its original flavor.
  opt.eval = table.move(opt.eval, 1, #opt.eval, #o2.eval + 1, o2.eval)
  opt.vars = table.move(opt.vars, 1, #opt.vars, #o2.vars + 1, o2.vars)
  opt.f, opt.C, opt.goals = saved.f, saved.C, saved.goals
  for _, d in ipairs(o2.I) do opt.I[#opt.I + 1] = d end
  return opt end

-- `dsh-make ARGS` (or dsh called as make): options, -C, the makefile; the rest runs as the make dialect
-- make's own removals go through the session's policy as a write of the name (R.askreplace), as a utility's do:
-- true, or nil and the reason
local function premove(S, p)
  local ok, e = R.askreplace(S, p) if not ok then return nil, e end
  return os.remove(p) end
M.premove = premove
function M.cli(S, argv)
  local prog = argv.makecmd and "dialectsh-make" or (argv[0] or "make"):match("[^/]*$") if prog == "" then prog = "make" end
  local args = table.move(argv, 1, #argv, 1, {})
  local opt, e = M.options(args)
  if not opt then vp.write(2, prog .. ": " .. e .. "\n")
    if not e:find("^unsupported") then vp.write(2, prog .. ": run '" .. prog .. " --help' for the options\n") end return 2 end
  if opt.version then vp.write(1, R.version("make") .. "\n") return 0 end
  -- make[N] in messages below the top make
  local function envv(n) local r = S.vars and S.vars[n] if r then return type(r) == "table" and r.v or r end return os.getenv(n) end
  local lvl = math.tointeger(tonumber(envv("MAKELEVEL") or "")) local who = (lvl and lvl > 0) and prog .. "[" .. lvl .. "]" or prog
  if opt.help then vp.write(1, "Usage: " .. prog .. " [options] [target] ...\n"
    .. "Options: -B -C DIR -e -f FILE -i -I DIR -W FILE -j [N] -k -n -r -R -s -S -w --no-print-directory --eval=TEXT -v\n"
    .. "A subset of GNU make 4.4.1; see docs/frontends/make.md in the dialectsh source.\n") return 0 end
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
  if nstdin == 1 then
    if not opt.tempstdin then
      local o = {} while true do local d = vp.read(0, 65536) if not d or d == "" then break end o[#o + 1] = d end
      opt.tempstdin = (envv("TMPDIR") or "/tmp") .. "/GmDsh" .. vp.self() .. "-" .. math.random(1 << 30)
      -- (a new file of its own, through the policy: never one that is there, nor a link)
      local fd = R.open(S, opt.tempstdin, "x")
      if not fd or not
        vp.write(fd, table.concat(o)) then if fd then vp.close(fd) premove(S, opt.tempstdin) end vp.write(2, who .. ": *** cannot store makefile from stdin to a temporary file.  Stop.\n") return 2 end
      vp.close(fd)
      args[#args + 1] = "--temp-stdin=" .. opt.tempstdin end
    for k, f in ipairs(opt.f) do if f == "-" then opt.f[k] = opt.tempstdin end end end
  local file = opt.f[1]
  if file and not vp.stat(file) then
    vp.write(2, who .. ": " .. file .. ": No such file or directory\n" .. who .. ": *** No rule to make target '" .. file .. "'.  Stop.\n") return 2 end
  if not file then for _, n in ipairs{"GNUmakefile", "makefile", "Makefile"} do if vp.stat(n) then file = n break end end end
  -- (one that cannot be read: GNU's words for it)
  if file then local st = vp.stat(file)
    if st and st.type == "d" then vp.write(2, who .. ": *** " .. file .. ": Is a directory.  Stop.\n") return 2 end
    if st and not vp.access(file, "r") then
      vp.write(2, who .. ": " .. file .. ": Permission denied\n" .. who .. ": *** No rule to make target '" .. file .. "'.  Stop.\n") return 2 end end
  -- Restart in the caller when assignments need its directory. Otherwise -C has already taken effect.
  opt.argv = table.move(args, 1, #args, 1, {})
  if not opt.caller then for _, c in ipairs(opt.cpos or {}) do opt.argv[c[1]] = c[2] .. "." end end
  -- A standalone binary needs the selector for both recursive make and a restart.
  if argv.makecmd then
    opt.argv0, opt.prog = argv[0], argv.makecmd
    table.insert(opt.argv, 1, "--dialect=make") end
  S.make = opt opt.owner = vp.self()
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
-- (curfifo: the jobserver fifo, once there is one)
function M.flagsvalue(opt, vars, cmdline, jobs, fifo)
  local letters = ""
  for _, c in ipairs{"B", "e", "i", "k", "n", "q", "r", "R", "s", "t", "w"} do if opt[c] then letters = letters .. c end end
  local l, seen = {}, {}
  for _, d in ipairs(opt.I) do if not seen[d] then seen[d] = true l[#l + 1] = "-I" .. d end end
  if jobs > 1 then l[#l + 1] = "-j" .. (jobs == math.huge and "" or jobs) if fifo then l[#l + 1] = "--jobserver-auth=fifo:" .. fifo end end
  if opt.l then l[#l + 1] = "-l" .. opt.l end
  for _, text in ipairs(opt.eval) do
    local escaped = gsub(text, "([%s\\])", "\\%1")
    l[#l + 1] = "--eval=" .. gsub(escaped, "%$", "$$$$")
  end
  if opt.s == false then l[#l + 1] = "--no-silent" end
  if opt.w == false then l[#l + 1] = "--no-print-directory" end
  if opt.warn then l[#l + 1] = "--warn-undefined-variables" end
  local s = letters
  if #l > 0 then s = s .. " " .. concat(l, " ") end
  if vars.MAKEOVERRIDES and not cmdline.MAKEOVERRIDES then s = s .. " -- $(MAKEOVERRIDES)" end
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
return M

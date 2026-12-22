-- SPDX-License-Identifier: MIT
-- runtime of the make frontend (lib/fe_make.lua): GNU make 4.4 semantics on the dsh task engine. MIT
-- Reading: variables (flavors, origins, target- and pattern-specific values), expansion and the function set,
-- conditionals, include, vpath, $(eval). Rules become tasks of lib/rt/dsh_task.lua: explicit, static pattern, double
-- colon, pattern and suffix rules (GNU's usual built-in ones too), searched when a name is first needed.
-- Recipes run line by line through dialectsh's own sh (each line its own `sh -c`), echoed unless silent.
-- What is not supported fails with a message that says so (spec/11-make.md).
local R, vp = R, vp
local M = R.need("make_cli")
local filename, newopt, inherited = M.filename, M.newopt, M.inherited
local premove = M.premove
M.untrusted = "level 2"                           -- under a policy as make { } in dsh: recipes run through sh (policed), includes through R.source
local find, match, sub, gsub, concat = string.find, string.match, string.sub, string.gsub, table.concat

local ar = R.need("make_archive")
local patternRules = R.need("make_patterns")
local jobserver = R.need("make_jobs")
local database = R.need("make_defaults")
local DEFAULTS, SUFFIXES = database.variables, database.suffixes
local FEATURES = "target-specific order-only else-if shortest-stem undefine oneshell nocomment notintermediate shell-export " ..
  "jobserver jobserver-fifo archives output-sync check-symlink"

local function words(s) local t = {} for w in s:gmatch("%S+") do t[#t + 1] = w end return t end
local function filenames(s) local t = words(s) for k, w in ipairs(t) do t[k] = filename(w) end return t end
local function trim(s) return (match(s, "^%s*(.-)%s*$")) end
local function join(t) return concat(t, " ") end

function M.environment(S, args, sh)
  local DE = R.need("dsh").environment(S, args, sh)
  local file = S.make and S.make.nofile and "" or S.arg0 or "Makefile"
  return {__m = M.bind(S, DE.__d, sh.environment(S, args), file, args, false)} end

local MAKEFAIL = setmetatable({k = "makefail"}, {__tostring = function() return "make: a recipe failed" end})
-- "*** ....  Stop.": the run ends, -k or not
local MAKESTOP = setmetatable({k = "makefail", fatal = true}, {__tostring = function() return "make: stopped" end})
local function failed_(e) return e == MAKEFAIL or e == MAKESTOP end
-- -q found a target that is not up to date: the run ends with status 1
local QUESTION = setmetatable({k = "makefail", fatal = true}, {__tostring = function() return "make: not up to date" end})

-- the rules of a Makefile on the task engine of the dsh environment d; embedded (a make { } block): no goals are run,
-- the rules are tasks of the script like its own
function M.bind(S, d, E, file, args, embedded)
  file = filename(file)
  local T = d.B.task
  local opt
  if embedded then opt = newopt() opt.name = "make"
  elseif S.make then opt = S.make
  else local e opt, e = M.options(args or {}) if not opt then error("make: " .. e, 0) end opt.name = "dsh-make" end
  local env0 = {} for _, kv in ipairs(vp.environ()) do local k, v = match(kv, "^([^=]*)=(.*)$") if k then env0[k] = v end end
  opt.forcedJobs = opt.j
  if not embedded then inherited(env0, opt) end
  -- -R means -r too
  if opt.R then opt.r = true end
  local level = embedded and 0 or (math.tointeger(tonumber(env0.MAKELEVEL or "")) or 0)
  local who = opt.name .. (level > 0 and "[" .. level .. "]" or "")
  local dry, silentall, keep, ignoreall, always = opt.n, opt.s, opt.k, opt.i, opt.B

  -- messages and failures ---------------------------------------------------------------------------------------
  -- where reading (or expanding) is
  local loc = {file = file, line = 0}
  -- MAKEFLAGS names the jobserver once established.
  local auth
  -- GNU says "Entering directory" only before its first output or command: pendingdir holds the line until then
  local pendingdir, sync
  local function flushdir() if not sync and pendingdir then local p = pendingdir pendingdir = nil E.io.stdout:write(p) end end
  local function out(s)
    if sync then return sync.write(1, s) end
    flushdir() E.io.stdout:write(s)
  end
  local function errw(s)
    if sync then return sync.write(2, s) end
    flushdir() E.io.stderr:write(s)
  end
  -- GNU: FILE:LINE: *** MESSAGE.  Stop.  (or make: *** …)
  local function stop(m, at)
    at = at or loc
    if embedded then error((at.file ~= "" and at.file .. ":" .. at.line .. ": " or "") .. m, 0) end
    errw(((at.file and at.file ~= "" and at.line and at.line > 0) and at.file .. ":" .. at.line .. ": " or who .. ": ") .. "*** " .. m .. ".  Stop.\n")
    error(MAKESTOP, 0) end
  local function stopmake(m) if embedded then error("make: " .. m, 0) end errw(who .. ": *** " .. m .. ".  Stop.\n") error(MAKESTOP, 0) end

  -- variables ---------------------------------------------------------------------------------------------------
  -- vars[name] = {f = "r" (recursive) | "s" (simple), v = value, o = origin, x = exported (true, false or nil)}
  local vars, removed = {}, {}
  local exportall, exportnames = false, {}
  local cmdline, cmdnames = {}, {}
  for k, v in pairs(env0) do if k ~= "SHELL" and k ~= "MAKEFLAGS" and k ~= "MAKELEVEL" and k ~= "MFLAGS" then vars[k] = {f = "r", v = v, o = "environment"} end end
  if not embedded and vars.GNUMAKEFLAGS then vars.GNUMAKEFLAGS.v = "" end
  local cwd = vp.getcwd()
  if opt.caller and not cwd then stopmake("cannot determine the working directory") end
  cwd = cwd or "."
  local function simple(name, v, o) vars[name] = {f = "s", v = v, o = o or "file"} end
  simple("MAKELEVEL", tostring(level), "environment") vars.MAKELEVEL.x = false
  simple("SHELL", "/bin/sh") simple(".SHELLFLAGS", "-c", "default") local shellflags0 = vars[".SHELLFLAGS"] simple("MAKE_VERSION", "4.4.1", "default") simple("DIALECTSH_VERSION", R.VERSION, "default") simple(".FEATURES", FEATURES, "default")
  simple(".LIBPATTERNS", "lib%.so lib%.a", "default")
  simple("MAKEFILE_LIST", "") simple(".DEFAULT_GOAL", "") simple("MAKECMDGOALS", join(opt.goals)) simple(".RECIPEPREFIX", "")
  simple("MAKE_COMMAND", opt.prog or "make", "default")
  if vars.MAKE_RESTARTS then vars.MAKE_RESTARTS.x = false end
  simple("MAKE", opt.prog or "make", "default")
  if embedded or not opt.prog then simple("MAKE", ((vp.realpath("/proc/self/exe") or "dialectsh"):gsub("[^/]*$", "dialectsh-make")), "default") end
  -- frames of $(call) and $(foreach): name -> value
  local locals = {}
  local expand, value
  local evalstack = {}

  -- the record in effect: target-specific values first
  local function rec(name, ctx)
    local g = vars[name]
    -- (a global private variable is not seen by any target)
    if g and g.p and ctx and ctx.target then g = nil end
    if not ctx or not ctx.tv then return g end
    local c = ctx.cache[name] if c ~= nil then return c or nil end
    local es = ctx.tv[name]
    if not es then ctx.cache[name] = g or false return g end
    local r = g
    for _, e in ipairs(es) do
      -- Assignment origins have already been resolved within each scope.
      -- A nearer scope shadows even an override in an outer one.
      local outer = r
      r = {f = e.f, v = e.v, o = e.o, x = e.x, at = e.at}
      if r.x == nil and outer then r.x = outer.x end
      if e.append then r.prefix = outer end
      if e.late then
        for _, text in ipairs(e.late) do
          ctx.cache[name] = r
          local v = expand(text, {tv = ctx.tv, cache = ctx.cache, target = ctx.target})
          r.v = r.v == "" and v or r.v .. " " .. v
        end
      end
    end
    ctx.cache[name] = r or false
    return r end
  local AUTO = {["@"] = 1, ["<"] = 1, ["^"] = 1, ["+"] = 1, ["?"] = 1, ["*"] = 1, ["|"] = 1, ["%"] = 1}
  local function auto(name, ctx)
    local a = ctx.auto
    local v = a[name] if v then return v end
    local base, part = match(name, "^([@<%^%+%?%*%%])([DF])$")
    if not base then return nil end
    local o = {}
    for _, w in ipairs(words(a[base] or "")) do
      if part == "D" then local dd = match(w, "^(.*)/[^/]*$") o[#o + 1] = dd and (dd == "" and "/" or dd) or "."
      else o[#o + 1] = match(w, "[^/]*$") end end
    v = join(o) a[name] = v return v end
  -- where the variables being expanded were set (GNU names that line for a bad function argument), and whether
  -- the environment of a $(shell) is being made
  local expanding, inenv = {}, false
  local function recordvalue(r, name, ctx)
    if not r then return "" end
    if r.f == "s" then return r.v end
    if r.busy then
      if inenv then return env0[name] or "" end
      stop("Recursive variable '" .. name .. "' references itself (eventually)", r.at)
    end
    expanding[#expanding + 1] = r.at or false
    r.busy = true
    local ok, v = pcall(function()
      local prefix = r.prefix and recordvalue(r.prefix, name, ctx) or ""
      local suffix = expand(r.v, ctx)
      return prefix == "" and suffix or prefix .. " " .. suffix
    end)
    r.busy = nil expanding[#expanding] = nil
    if not ok then error(v, 0) end
    return v
  end
  -- Built-in names may legitimately have no value in this invocation.
  local optional = {}
  for _, n in ipairs(words([[
    MAKE_RESTARTS GNUMAKEFLAGS MAKEFLAGS MFLAGS MAKEOVERRIDES -*-command-variables-*-
    -*-eval-flags-*- .LOADED MAKE_TERMOUT MAKE_TERMERR .DEFAULT SUFFIXES VPATH GPATH
  ]])) do optional[n] = true end
  function value(name, ctx, reference)
    for k = #locals, 1, -1 do local fr = locals[k] local v = fr[name] if v ~= nil then return v end
      if fr.call and find(name, "^%d+$") then return "" end end
    if ctx and ctx.auto then local v = AUTO[name] and ctx.auto[name] or (#name == 2 and auto(name, ctx)) if v then return v end end
    -- .VARIABLES: the names of all variables defined now (GNU lists them in its own hash order; here sorted)
    if name == ".VARIABLES" and not vars[name] then local t = {} for k in pairs(vars) do t[#t + 1] = k end table.sort(t) return join(t) end
    local r = rec(name, ctx)
    if reference and opt.warn and not r and not optional[name] then
      local prefix = loc.file ~= "" and loc.file .. ":" .. loc.line .. ": " or who .. ": "
      errw(prefix .. "warning: undefined variable '" .. name .. "'\n")
    end
    return recordvalue(r, name, ctx) end

  -- functions ---------------------------------------------------------------------------------------------------
  -- split a function's argument text at top-level commas, at most n parts (the last keeps the rest)
  local function split(s, n)
    local o, depth, a = {}, 0, 1
    for i = 1, #s do local c = sub(s, i, i)
      if c == "(" or c == "{" then depth = depth + 1 elseif c == ")" or c == "}" then depth = depth - 1
      elseif c == "," and depth == 0 and #o < n - 1 then o[#o + 1] = sub(s, a, i - 1) a = i + 1 end end
    o[#o + 1] = sub(s, a) return o end
  local pmatch, patsubst, filter, candidates, pparse = patternRules.bind(words, join)
  -- (the innermost variable that has a line: one from the command line or the environment has none)
  local function argstop(m) for k = #expanding, 1, -1 do if expanding[k] then stop(m, expanding[k]) end end stop(m) end
  -- GNU says "invalid" for word and wordlist, "non-numeric" for intcmp, and shows the text as written
  local function num(fn, s, which)
    local t = trim(s) local n = math.tointeger(tonumber(t))
    if not n or not find(t, "^[-+]?%d+$") then
      local what = (fn == "intcmp" and "non-numeric " or "invalid ") .. which .. " argument to '" .. fn .. "' function: "
      if t == "" then argstop(what .. "empty value") end
      if find(t, "^[-+]?%d+$") then argstop(what .. "'" .. t .. "' out of range") end
      argstop(what .. "'" .. s .. "'") end
    return n end
  -- the fewest arguments a function takes (GNU's table)
  local MINARGS = {subst = 3, patsubst = 3, findstring = 2, filter = 2, ["filter-out"] = 2, word = 2, wordlist = 3, addsuffix = 2, addprefix = 2, join = 2, ["if"] = 2, intcmp = 2}
  local function nargs(fn, a, n) if #a < n then argstop("insufficient number of arguments (" .. #a .. ") to function '" .. fn .. "'") end end
  -- an integer of any size, as text: its sign and digits without leading zeros (nil if it is not one)
  local function bigint(fn, s, which)
    local t = trim(s) local sign, d = match(t, "^([-+]?)(%d+)$")
    if not d then num(fn, s, which) end
    d = match(d, "^0*(%d.*)$")
    return (sign == "-" and d ~= "0") and "-" or "", d end
  local function bigcmp(as, ad, bs, bd)
    if as ~= bs then return as == "-" and -1 or 1 end
    local c = #ad ~= #bd and (#ad < #bd and -1 or 1) or (ad == bd and 0 or (ad < bd and -1 or 1))
    return as == "-" and -c or c end
  local function shellenv(ctx)
    local e = {} local was = inenv inenv = true
    for k in pairs(removed) do e[k] = false end
    for k, r in pairs(vars) do
      local x = r.x
      if r.p and ctx and ctx.target then x = false end
      if x == nil then x = exportnames[k] end
      if x == nil then x = exportall and r.o ~= "default" or r.o == "environment" or r.o == "environment override" or r.o == "command line" end
      -- a variable being expanded (its value runs $(shell)) passes on what the environment gave, as GNU
      if find(k, "^[%a_][%w_]*$") then if x and (r.busy or ((r.o == "environment" or r.o == "environment override") and r.f == "r" and r.v == env0[k] and not (ctx and ctx.tv and ctx.tv[k]))) then e[k] = env0[k] or false elseif x then e[k] = value(k, ctx) elseif env0[k] then e[k] = false end end end
    if ctx and ctx.tv then for k in pairs(ctx.tv) do local r = rec(k, ctx)
      local x = r and r.x
      if x == nil then x = exportnames[k] end
      if r and x ~= nil and find(k, "^[%a_][%w_]*$") then e[k] = x and value(k, ctx) or false end end end
    -- the environment's SHELL is not make's SHELL, but recipes and $(shell) children get it as it came, unless the makefile exports its own
    if env0.SHELL and not e.SHELL and not removed.SHELL then e.SHELL = env0.SHELL end
    e.MAKELEVEL = tostring(level + 1)
    e.MAKEFLAGS = vars.MAKEFLAGS and value("MAKEFLAGS", ctx) or nil
    -- variables the makefile put in MAKEOVERRIDES go down too
    local mo = vars.MAKEOVERRIDES and not cmdline.MAKEOVERRIDES and value("MAKEOVERRIDES", ctx) or ""
    if e.MAKEFLAGS and mo ~= "" and not find(e.MAKEFLAGS, " -- ", 1, true) then e.MAKEFLAGS = e.MAKEFLAGS .. " -- " .. mo end
    if e.MAKEFLAGS == "" then e.MAKEFLAGS = false end
    e.MFLAGS = nil inenv = was
    return e end
  -- In SHELL, single quotes and backslashes group arguments. Double quotes are literal.
  local function shellwords(sh)
    if sh == "" then return {} end
    if not find(sh, "[%s'\\]") then return {sh} end
    local argv, word, i = {}, {}, 1
    while i <= #sh do
      local c = sub(sh, i, i)
      if c == "'" then
        local j = find(sh, "'", i + 1, true)
        if not j then stop("unclosed quote in SHELL") end
        word[#word + 1] = sub(sh, i + 1, j - 1) i = j
      elseif find(c, "%s") then
        if word[1] then argv[#argv + 1] = concat(word) word = {} end
      elseif c == "\\" and i < #sh then
        i = i + 1 word[#word + 1] = sub(sh, i, i)
      else word[#word + 1] = c end
      i = i + 1
    end
    if word[1] then argv[#argv + 1] = concat(word) end
    return argv end
  -- $(SHELL) $(.SHELLFLAGS) text; /bin/sh is dialectsh's own sh
  local function shellargv(text, ctx, ignore)
    local argv = shellwords(value("SHELL", ctx)) local flags = value(".SHELLFLAGS", ctx)
    if ignore and flags == "-ec" and rec(".SHELLFLAGS", ctx) == shellflags0 then flags = "-c" end
    local sh = argv[1] or ""
    local own = sh == "/bin/sh" or sh == "sh" or sh == "/usr/bin/sh"
    argv[1] = own and "sh" or sh
    for _, f in ipairs(shellwords(flags)) do argv[#argv + 1] = f end argv[#argv + 1] = text
    -- $0 is the shell's name as make ran it
    if own and argv[#argv - 1] and find(argv[#argv - 1], "^%-%a*c$") then argv[#argv + 1] = sh end
    return argv end
  local function shellcmd(text, ctx, ignore)
    return E.sh.cmd(table.unpack(shellargv(text, ctx, ignore))):env(shellenv(ctx))
  end
  -- GNU runs a line with no shell syntax itself, without the shell: a command it cannot find or run is its own
  -- message (make: cc: No such file or directory, Error 127). Such a line still runs through sh here; only that
  -- failure is told in make's words
  local SHWORDS = {}
  for w in string.gmatch(": . [ alias bg break case cd command continue do done echo elif else esac eval exec exit export false fg for getopts hash if jobs kill printf pwd read readonly return set shift test then times trap true type ulimit umask unalias unset until wait while", "%S+") do SHWORDS[w] = true end
  local function cannotrun(text, ctx)
    local function ok(p) local st = vp.stat(p) return st and st.type == "f" and vp.access(p, "x") end
    -- (a SHELL that cannot run fails each line, as GNU's exec of it: status 127)
    local sh = value("SHELL", ctx)
    if sh ~= "/bin/sh" then local w = shellwords(sh)[1]
      if w and find(w, "/") then local st = vp.stat(w)
        if not st then return w .. ": No such file or directory" elseif not ok(w) then return w .. ": Permission denied" end
      elseif w then local found = false
        for d in string.gmatch(value("PATH", ctx) .. ":", "([^:]*):") do if ok((d == "" and "." or d) .. "/" .. w) then found = true break end end
        if not found then return w .. ": No such file or directory" end end
      return nil end
    if not find(text, "^[%w%s/._,:+@%%-]+$") then return nil end
    local w = match(text, "^%s*(%S+)") if not w or SHWORDS[w] then return nil end
    if find(w, "/") then local st = vp.stat(w)
      if not st then return w .. ": No such file or directory" elseif not ok(w) then return w .. ": Permission denied" end return nil end
    local denied = false
    for d in string.gmatch(value("PATH", ctx) .. ":", "([^:]*):") do
      local path = (d == "" and "." or d) .. "/" .. w
      if ok(path) then return nil end
      if vp.stat(path) then denied = true end
    end
    if denied then return w .. ": Permission denied" end
    return w .. ": No such file or directory" end
  local FN = {}
  local function ex(s, ctx) return expand(s, ctx) end
  FN.subst = function(a, ctx) a = split(a, 3) local f, t, s = ex(a[1], ctx), ex(a[2] or "", ctx), ex(a[3] or "", ctx)
    if f == "" then return s .. t end
    return (gsub(s, gsub(f, "%p", "%%%0"), (gsub(t, "%%", "%%%%")))) end
  FN.patsubst = function(a, ctx) a = split(a, 3) return patsubst(ex(a[1], ctx), ex(a[2] or "", ctx), ex(a[3] or "", ctx)) end
  FN.strip = function(a, ctx) return join(words(ex(a, ctx))) end
  FN.findstring = function(a, ctx) a = split(a, 2) local f = ex(a[1], ctx) return find(ex(a[2] or "", ctx), f, 1, true) and f or "" end
  FN.filter = function(a, ctx) a = split(a, 2) return filter(ex(a[1], ctx), ex(a[2] or "", ctx), true) end
  FN["filter-out"] = function(a, ctx) a = split(a, 2) return filter(ex(a[1], ctx), ex(a[2] or "", ctx), false) end
  -- GNU's order, whatever the locale: the first bytes compared as signed chars (so UTF-8 before ASCII), the rest as unsigned
  local function sortlt(x, y) local p, q = string.byte(x), string.byte(y)
    if p ~= q then return (p + 128) % 256 < (q + 128) % 256 end
    for k = 2, math.min(#x, #y) do p, q = string.byte(x, k), string.byte(y, k) if p ~= q then return p < q end end
    return #x < #y end
  FN.sort = function(a, ctx) local t, seen, o = words(ex(a, ctx)), {}, {} table.sort(t, sortlt) for _, w in ipairs(t) do if not seen[w] then seen[w] = true o[#o + 1] = w end end return join(o) end
  FN.word = function(a, ctx) a = split(a, 2) local n = num("word", ex(a[1], ctx), "first")
    if n < 1 then argstop("first argument to 'word' function must be greater than 0") end return words(ex(a[2] or "", ctx))[n] or "" end
  FN.wordlist = function(a, ctx) a = split(a, 3) local s, e = num("wordlist", ex(a[1], ctx), "first"), num("wordlist", ex(a[2] or "", ctx), "second")
    if s < 1 then argstop("invalid first argument to 'wordlist' function: '" .. s .. "'") end
    if e < 0 then argstop("invalid second argument to 'wordlist' function: '" .. e .. "'") end
    -- the text from word s to word e, the blanks between them as they were
    local t, k, from, to = ex(a[3] or "", ctx), 0, nil, nil
    for p, q in t:gmatch("()%S+()") do k = k + 1 if k == s then from = p end if k <= e then to = q - 1 end end
    if not from or e < s then return "" end
    return sub(t, from, to) end
  FN.words = function(a, ctx) return tostring(#words(ex(a, ctx))) end
  FN.firstword = function(a, ctx) return words(ex(a, ctx))[1] or "" end
  FN.lastword = function(a, ctx) local w = words(ex(a, ctx)) return w[#w] or "" end
  local function each(a, ctx, f) local o = {} for _, w in ipairs(words(ex(a, ctx))) do local r = f(w) if r then o[#o + 1] = r end end return join(o) end
  FN.dir = function(a, ctx) return each(a, ctx, function(w) return match(w, "^(.*/)") or "./" end) end
  FN.notdir = function(a, ctx) return each(a, ctx, function(w) return match(w, "[^/]*$") end) end
  FN.suffix = function(a, ctx) return each(a, ctx, function(w) return match(w, "(%.[^./]*)$") end) end
  FN.basename = function(a, ctx) return each(a, ctx, function(w) return match(w, "^(.*)%.[^./]*$") or w end) end
  FN.addsuffix = function(a, ctx) a = split(a, 2) local s = ex(a[1], ctx) return each(a[2] or "", ctx, function(w) return w .. s end) end
  FN.addprefix = function(a, ctx) a = split(a, 2) local s = ex(a[1], ctx) return each(a[2] or "", ctx, function(w) return s .. w end) end
  FN.join = function(a, ctx) a = split(a, 2) local x, y, o = words(ex(a[1], ctx)), words(ex(a[2] or "", ctx)), {}
    for k = 1, math.max(#x, #y) do o[k] = (x[k] or "") .. (y[k] or "") end return join(o) end
  -- a backslash before a blank keeps it in the word (glob takes the backslash away)
  FN.wildcard = function(a, ctx) local o, ps = {}, {}
    for w in gsub(ex(a, ctx), "\\ ", "\\\0"):gmatch("%S+") do ps[#ps + 1] = gsub(w, "%z", " ") end
    for _, p in ipairs(ps) do local g = vp.glob(p) table.sort(g) for _, f in ipairs(g) do o[#o + 1] = f end end return join(o) end
  FN.realpath = function(a, ctx) return each(a, ctx, function(w) return vp.realpath(w) end) end
  local function abspath(w)
    if sub(w, 1, 1) ~= "/" then
      if not vars.CURDIR then return "" end
      w = value("CURDIR") .. "/" .. w end
    local parts = {} for p in w:gmatch("[^/]+") do if p == ".." then parts[#parts] = nil elseif p ~= "." then parts[#parts + 1] = p end end
    return "/" .. concat(parts, "/") end
  FN.abspath = function(a, ctx) return each(a, ctx, abspath) end
  local function where() local l = evalstack[#evalstack] or loc return (l.file ~= "" and l.file .. ":" .. l.line .. ": " or "") end
  FN.error = function(a, ctx) stop(ex(a, ctx), evalstack[#evalstack]) end
  FN.warning = function(a, ctx) errw(where() .. ex(a, ctx) .. "\n") return "" end
  FN.info = function(a, ctx) out(ex(a, ctx) .. "\n") return "" end
  local recipeLines = R.need("make_recipe")
  local capture = recipeLines.capture(shellcmd, cannotrun, who, errw, vars)
  FN.shell = function(a, ctx) return capture(ex(a, ctx), ctx, true) end
  -- the automatic variables: $@ and the others are simple ones in a recipe (undefined elsewhere); $(@D) and the
  -- others are recursive ones defined everywhere, as GNU's text (made here by auto())
  local function derived(n) local b, p = match(n, "^([@<%^%+%?%*%%])([DF])$")
    if b then return p == "D" and "$(patsubst %/,%,$(dir $" .. b .. "))" or "$(notdir $" .. b .. ")" end end
  FN.origin = function(a, ctx) local n = ex(a, ctx)
    for k = #locals, 1, -1 do if locals[k][n] ~= nil then return "automatic" end end
    if (AUTO[n] and ctx and ctx.auto) or derived(n) then return "automatic" end
    local r = rec(n, ctx) return r and r.o or "undefined" end
  FN.flavor = function(a, ctx) local n = ex(a, ctx)
    for k = #locals, 1, -1 do if locals[k][n] ~= nil then return "simple" end end
    if AUTO[n] and ctx and ctx.auto then return "simple" elseif derived(n) then return "recursive" end
    local r = rec(n, ctx) return r and (r.f == "r" and "recursive" or "simple") or "undefined" end
  FN.value = function(a, ctx) local n = ex(a, ctx)
    for k = #locals, 1, -1 do local v = locals[k][n] if v ~= nil then return v end end
    if AUTO[n] and ctx and ctx.auto then return ctx.auto[n] or "" end
    local d = derived(n) if d then return d end
    local r = rec(n, ctx) return r and r.v or "" end
  -- a condition's text loses its outer blanks before it is expanded; what it expands to counts as is
  FN["if"] = function(a, ctx) a = split(a, 3) if ex(trim(a[1]), ctx) ~= "" then return ex(a[2] or "", ctx) end return a[3] and ex(a[3], ctx) or "" end
  FN["or"] = function(a, ctx) for _, x in ipairs(split(a, math.huge)) do local v = ex(trim(x), ctx) if v ~= "" then return v end end return "" end
  FN["and"] = function(a, ctx) local v = "" for _, x in ipairs(split(a, math.huge)) do v = ex(trim(x), ctx) if v == "" then return "" end end return v end
  FN.intcmp = function(a, ctx) a = split(a, 5)
    local xs, xd = bigint("intcmp", ex(a[1], ctx), "first")
    local ys, yd = bigint("intcmp", ex(a[2] or "", ctx), "second")
    local c = bigcmp(xs, xd, ys, yd)
    if not a[3] then return c == 0 and xs .. xd or "" end
    if c < 0 then return ex(a[3], ctx) elseif c == 0 then return a[4] and ex(a[4], ctx) or "" else return a[5] and ex(a[5], ctx) or (a[4] and ex(a[4], ctx) or "") end end
  FN.foreach = function(a, ctx) a = split(a, 3) nargs("foreach", a, 3) local name, o = trim(ex(a[1], ctx)), {}
    local fr = {} locals[#locals + 1] = fr
    for _, w in ipairs(words(ex(a[2] or "", ctx))) do fr[name] = w o[#o + 1] = ex(a[3] or "", ctx) end
    locals[#locals] = nil return join(o) end
  FN.let = function(a, ctx) a = split(a, 3) nargs("let", a, 3) local names, list = words(ex(a[1], ctx)), ex(a[2], ctx)
    -- the last name takes the rest of the list as it is written, its blanks kept
    local fr, pos = {}, 1
    for k, n in ipairs(names) do
      if k < #names then local p, q = find(list, "%S+", pos) fr[n] = p and sub(list, p, q) or "" pos = q and q + 1 or #list + 1
      else local p = find(list, "%S", pos) fr[n] = p and sub(list, p) or "" end end
    locals[#locals + 1] = fr local v = ex(a[3] or "", ctx) locals[#locals] = nil return v end
  FN.call = function(a, ctx) a = split(a, math.huge) local name = trim(ex(a[1], ctx))
    local fr = {call = true, ["0"] = name} for k = 2, #a do fr[tostring(k - 1)] = ex(a[k], ctx) end
    if FN[name] then local t = {} for k = 2, #a do t[#t + 1] = fr[tostring(k - 1)] end
      locals[#locals + 1] = {} local v = FN[name](concat(t, ","), ctx) locals[#locals] = nil return v end
    local r = rec(name, ctx) if not r then return "" end
    -- a call that calls itself without end (GNU make runs out of stack and crashes) ends the run
    if #locals >= 1000 then stop("Recursive call of '" .. name .. "' is too deep") end
    locals[#locals + 1] = fr
    local ok, v = pcall(function()
      local prefix = r.prefix and recordvalue(r.prefix, name, ctx) or ""
      local suffix = expand(r.v, ctx)
      return prefix == "" and suffix or prefix .. " " .. suffix
    end)
    locals[#locals] = nil
    if not ok then error(v, 0) end return v end
  FN.file = function(a, ctx) a = split(a, 2) local spec = trim(ex(a[1], ctx))
    local op, name = match(spec, "^(>>)%s*(.-)$")
    if not op then op, name = match(spec, "^([<>])%s*(.-)$") end
    if not op then stop("file: invalid file operation: " .. spec) end
    if name == "" then stop("file: missing filename") end
    if op == "<" then
      if a[2] then stop("file: too many arguments") end
      local t, e, reading, no = R.source(S, name)
      if no == 2 then return "" end
      if not t then stop((reading and "read: " or "open: ") .. name .. ": " .. tostring(e)) end
      return (gsub(t, "\n$", "")) end
    local t = a[2] and ex(a[2], ctx)
    if t and sub(t, -1) ~= "\n" then t = t .. "\n" end
    local fd, e = R.open(S, name, op == ">>" and "a" or "w")
    if not fd then stop("open: " .. name .. ": " .. (e == true and "denied by policy" or tostring(e))) end
    local wrote, we = true
    if t then wrote, we = vp.write(fd, t) end
    local closed, ce = vp.close(fd)
    if not wrote then stop("write: " .. name .. ": " .. tostring(we)) end
    if not closed then stop("close: " .. name .. ": " .. tostring(ce)) end
    return "" end
  FN.guile = function() stop("unsupported: the function 'guile' is not in dialectsh-make") end
  -- set below: $(eval TEXT)
  local evaltext
  FN.eval = function(a, ctx) evaltext(ex(a, ctx)) return "" end

  -- expansion ---------------------------------------------------------------------------------------------------
  local function ref(inner, ctx)
    local fname, rest = match(inner, "^([%w%-]+)%s+(.*)$")
    -- a function name needs a blank after it: $(dir) alone is the variable dir
    if fname and FN[fname] then local n = MINARGS[fname]
      if n then local c = #split(rest, n) if c < n then argstop("insufficient number of arguments (" .. c .. ") to function '" .. fname .. "'") end end
      return FN[fname](rest, ctx) end
    -- $(VAR:a=b): a substitution reference
    local c = find(inner, ":", 1, true)
    if c and find(inner, "$", 1, true) then local depth = 0 c = nil
      for k = 1, #inner do local ch = sub(inner, k, k) if ch == "(" or ch == "{" then depth = depth + 1 elseif ch == ")" or ch == "}" then depth = depth - 1 elseif ch == ":" and depth == 0 then c = k break end end end
    if c then local eq = find(inner, "=", c + 1, true)
      if eq then local v = value(expand(sub(inner, 1, c - 1), ctx), ctx, true)
        local p, r = expand(sub(inner, c + 1, eq - 1), ctx), expand(sub(inner, eq + 1), ctx)
        if not find(p, "%", 1, true) then p, r = "%" .. p, "%" .. r end
        return patsubst(p, r, v) end end
    return value(expand(inner, ctx), ctx, true) end
  function expand(s, ctx)
    if not find(s, "$", 1, true) then return s end
    local o, i, n = {}, 1, #s
    while true do
      local a = find(s, "$", i, true)
      if not a then o[#o + 1] = sub(s, i) break end
      if a > i then o[#o + 1] = sub(s, i, a - 1) end
      local c = sub(s, a + 1, a + 1)
      if c == "(" or c == "{" then
        local close = c == "(" and ")" or "}"
        local dd, j = 1, a + 2
        while j <= n do local x = sub(s, j, j) if x == c then dd = dd + 1 elseif x == close then dd = dd - 1 if dd == 0 then break end end j = j + 1 end
        if dd > 0 then
          local fname = match(s, "^([%w%-]+)%s", a + 2)
          if fname and FN[fname] then
            argstop("unterminated call to function '" .. fname .. "': missing '" .. close .. "'")
          end
          argstop("unterminated variable reference")
        end
        o[#o + 1] = ref(sub(s, a + 2, j - 1), ctx) i = j + 1
      elseif c == "$" then o[#o + 1] = "$" i = a + 2
      elseif c == "" then i = a + 1
      else o[#o + 1] = value(c, ctx, true) i = a + 2 end
    end
    return concat(o) end

  -- reading -----------------------------------------------------------------------------------------------------
  local m = {}
  -- name -> {name, rules = {…}, tv = {…}, phony, mentioned, …}
  local files = {}
  -- pattern rules; pattern-specific variables
  local patterns, ptv, ptvmap = {}, {}, {}
  -- ".c.o" -> rule (converted when reading ends)
  local suffixrules = {}
  -- (-r empties the list too)
  local suffixes = opt.r and {} or words(SUFFIXES)
  local special = {phony = {}, silent = {}, ignore = {}, precious = {}, secondary = {}, intermediate = {}, notintermediate = {}}
  -- .PRECIOUS and .NOTINTERMEDIATE also take patterns (%.o)
  local function marked(kind, n)
    local l = special[kind] if l[n] then return true end
    for p in pairs(l) do if find(p, "%", 1, true) and pmatch(p, n) then return true end end
    return false end
  local notintermediateall
  local silentall2, ignoreall2, oneshell, notparallel, deleteonerror, posix, secondaryall
  -- .NOTPARALLEL: t: the prerequisites of t are made one after another
  local serial = {}
  function m.posix() return posix end
  -- .SECONDEXPANSION seen: the prerequisites of later rules are expanded again with $@, $*, $^ … of the target
  local secondexp
  local defaultrule
  -- {pattern, {dirs}}
  local vpaths = {}
  -- the makefiles read and included, in order: {name, line, file, optional, missing}
  local mkfiles, preloading = {}, false
  -- the recipe the next recipe line goes to
  local cur = nil
  local conds = {}
  local function file_(n) local F = files[n] if not F then F = {name = n, rules = {}, tv = {}} files[n] = F end return F end
  local function at(l) if evalstack[1] then return end loc.line = l end
  local function active() local c = conds[#conds] return not c or c.on end
  local function test(kind, a, b)
    if kind == "ifdef" or kind == "ifndef" then local n = trim(expand(a)) local r = vars[n]
      local def = r ~= nil and r.v ~= "" return (kind == "ifdef") == def end
    local eq = expand(a) == expand(b) return (kind == "ifeq") == eq end
  function m.cond(l, kind, a, b) at(l) local outer = active() local on = outer and test(kind, a, b) conds[#conds + 1] = {on = on, done = on, outer = outer} end
  function m.elsecond(l, kind, a, b) at(l) local c = conds[#conds]
    if c.done or not c.outer then c.on = false else c.on = kind == nil or test(kind, a, b) c.done = c.on end end
  function m.endif() conds[#conds] = nil end
  local function guard(f) return function(...) if active() then return f(...) end end end
  -- export (true) or unexport (false) given with an assignment, or nil
  local function xflag(flags) if find(flags, "x", 1, true) then return true elseif find(flags, "u", 1, true) then return false end end
  function m.extra(l, directive)
    at(l)
    errw(where() .. "extraneous text after '" .. directive .. "' directive\n")
  end
  function m.err(l, msg) at(l) stop(msg) end
  function m.set(l, name, op, val, flags)
    at(l) cur = nil
    local cli = flags == "c"
    if not cli then name = trim(expand(name)) end
    if name == "" then stop("empty variable name") end
    -- (a name with a blank in it is not an assignment: GNU says so as for any line it cannot read)
    if find(name, "%s") then stop("missing separator") end
    local over = cli or find(flags, "o", 1, true) ~= nil
    local r = vars[name]
    -- under -e an environment variable the makefile tries to set keeps its value; GNU names that origin then
    if r and not over and opt.e and r.o == "environment" then r.o = "environment override" end
    -- export or unexport with the assignment: x true or false (nil: as it was)
    local xf = xflag(flags)
    -- (private, once given, stays with the variable; like export it marks a variable the line does not change)
    local pf = find(flags, "p", 1, true) and true or nil
    -- Immediate assignments run for their side effects even when a stronger definition wins.
    local immediate
    if op == "!=" then
      immediate = capture(expand(val))
    elseif op == ":=" or op == "::=" or op == ":::=" then
      immediate = expand(val)
    end
    if r and not over and (r.o == "command line" or r.o == "override" or (r.o == "environment override")) then
      if xf ~= nil then r.x = xf end r.p = r.p or pf return end
    local o = over and "override" or "file"
    local nr
    if op == "?=" then if r then if xf ~= nil then r.x = xf end r.p = r.p or pf return end nr = {f = "r", v = val, o = o}
    elseif op == "=" then nr = {f = "r", v = val, o = o}
    elseif op == ":=" or op == "::=" then nr = {f = "s", v = immediate, o = o}
    elseif op == ":::=" then nr = {f = "r", v = (gsub(immediate, "%$", "$$")), o = o}
    elseif op == "!=" then nr = {f = "r", v = immediate, o = o}
    elseif op == "+=" then
      if not r then nr = {f = "r", v = val, o = o}
      else
        local x = r.f == "s" and expand(val) or val
        local sep = x ~= "" and r.v ~= "" and " " or ""
        nr = {f = r.f, v = r.v .. sep .. x, o = (r.o == "default" or r.o:find("^environment")) and o or r.o}
      end
      if r and r.o == "environment" then nr.o = o end
      -- (override +=: the value is an override's from then on)
      if over then nr.o = "override" end
    end
    -- (a command-line variable is exported for its origin: the makefile's override is not)
    if r and r.o ~= "command line" then nr.x = r.x end
    if cli then nr.o, nr.x = "command line", true
    else nr.at = {file = loc.file, line = loc.line} end
    if r and r.o:find("^environment") and nr.x == nil then nr.x = true end
    if xf ~= nil then nr.x = xf end
    nr.p = pf or (r and r.p)
    vars[name] = nr
    if name == "MAKEFLAGS" and M.reflags then M.reflags(nr) end end
  function m.undefine(l, name, flags) at(l) cur = nil name = trim(expand(name))
    if name == "" then stop("empty variable name") end
    local r = vars[name]
    if r and opt.e and r.o == "environment" then r.o = "environment override" end
    if r and (r.o == "command line" or r.o == "override" or r.o == "environment override") and not find(flags, "o", 1, true) then return end
    if r and env0[name] then removed[name] = true end
    vars[name], exportnames[name] = nil, nil end
  function m.export(l, list, on) at(l) cur = nil
    -- (a bare unexport only ends export-all: what was exported by name stays so)
    if list == "" then exportall = on return end
    for _, n in ipairs(words(expand(list))) do exportnames[n] = on local r = vars[n]
      if not r and on then r = {f = "r", v = "", o = "file"} vars[n] = r end
      if r then r.x = on end end end
  function m.vpath(l, text) at(l) cur = nil
    local w = words(expand(text))
    if not w[1] then vpaths = {} return end
    if not w[2] then local keep = {} for _, v in ipairs(vpaths) do if v[1] ~= w[1] then keep[#keep + 1] = v end end vpaths = keep return end
    local dirs = {} for k = 2, #w do for dd in w[k]:gmatch("[^:]+") do dirs[#dirs + 1] = dd end end
    vpaths[#vpaths + 1] = {w[1], dirs} end
  local archive = ar.bind(S, opt.L)
  local function rulewords(text) return ar.words(M.rulewords, text) end
  local vsearch = patternRules.directory_search(vp, archive.exists, words, pmatch, value, who, errw, files, function() return vpaths end)

  -- Expand each wildcard word separately: a word with no matches keeps its literal name.
  local function hasglob(w) return find(w, "*", 1, true) or find(w, "?", 1, true) or find(w, "[", 1, true) end
  local function globnames(w)
    if hasglob(w) then
      local g = archive.glob(w)
      if g[1] then table.sort(g) for k, p in ipairs(g) do g[k] = filename(p) end return g end
    end
    return {filename(w)} end
  -- set below
  local readfile
  -- Count only active includes. A guarded include can revisit a file before it returns.
  local includes, dirs = {}, M.includedirs(opt)
  simple(".INCLUDE_DIRS", join(dirs), "default")
  function m.include(l, list, optional) at(l) cur = nil
    -- Expand the whole directive before reading any file, which may change the filesystem.
    local files = {}
    for _, w in ipairs(words(expand(list))) do for _, f in ipairs(globnames(w)) do files[#files + 1] = f end end
    for _, f in ipairs(files) do
      local path = f
      if not vp.stat(path) and sub(f, 1, 1) ~= "/" then
        for _, dd in ipairs(dirs) do if vp.stat(dd .. "/" .. f) then path = dd .. "/" .. f break end end end
      -- found in an -I directory, it goes by that path (a rule for its bare name does not remake it)
      local shown = f if vp.stat(path) then f = path end
      local x = {name = filename(f), file = loc.file, line = l, optional = optional}
      mkfiles[#mkfiles + 1] = x
      -- one that cannot be read is as one that is missing: make may know how to make it again
      if vp.stat(path) and vp.access(path, "r") then
        if #includes >= 128 then
          stop("include depth exceeds 128: ... -> " .. concat(includes, " -> ", #includes - 2) .. " -> " .. shown) end
        includes[#includes + 1] = shown
        readfile(path, shown)
        includes[#includes] = nil
      else x.missing = true if vp.stat(path) then x.why = "Permission denied" end end end end
  local waitdeps, waitfor, prereqs, stemdeps =
    patternRules.prerequisite_lists(rulewords, expand, hasglob, globnames, filename, pparse)
  local SPECIAL = {[".PHONY"] = "phony", [".SILENT"] = "silent", [".IGNORE"] = "ignore", [".PRECIOUS"] = "precious", [".SECONDARY"] = "secondary",
    [".INTERMEDIATE"] = "intermediate", [".NOTINTERMEDIATE"] = "notintermediate"}
  local building
  local function lateRule()
    -- A recipe carries its own source location. Secondary expansion
    -- happens outside a recipe, so loc there still names an earlier line.
    local msg = "prerequisites cannot be defined in recipes"
    for _, frame in ipairs(expanding) do
      if frame and (frame.sx or frame.file == "") then stopmake(msg) end
    end
    stop(msg)
  end
  local groupedRecipes = {}
  local function addrule(l, ts, dc, normal, order, recipe, staticpat, sx, grouped, waits)
    local rc = {lines = {}, has = recipe ~= nil, file = loc.file, line = l}
    if grouped then
      rc.grouped = ts
      groupedRecipes[#groupedRecipes + 1] = rc
    end
    if recipe then rc.lines[1] = {text = recipe, line = l, file = loc.file} end
    cur = rc
    for _, t in ipairs(ts) do
      local sp = SPECIAL[t]
      if sp then cur = nil
        if #normal == 0 then
          if sp == "silent" then silentall2 = true
          elseif sp == "ignore" then ignoreall2 = true
          elseif sp == "secondary" then secondaryall = true
          elseif sp == "notintermediate" then notintermediateall = true end
        end
        for _, p in ipairs(normal) do special[sp][p] = true end
      elseif t == ".SUFFIXES" then cur = nil if #normal == 0 then suffixes = {} else for _, p in ipairs(normal) do suffixes[#suffixes + 1] = p end end
      elseif t == ".DEFAULT" then defaultrule = rc
      elseif t == ".ONESHELL" then oneshell = true cur = nil
      elseif t == ".NOTPARALLEL" then cur = nil if #normal == 0 then notparallel = true else for _, p in ipairs(normal) do serial[p] = true end end
      elseif t == ".DELETE_ON_ERROR" then deleteonerror = true cur = nil
      elseif t == ".POSIX" then posix = true cur = nil
        -- POSIX's defaults where make's own still stand: c99 -O1, fort77 -O1, and a shell that stops at an error
        local defaults = {CC = "c99", CFLAGS = "-O1", FC = "fort77", FFLAGS = "-O1", SCCSGETFLAGS = "-s"}
        for k, v in pairs(defaults) do
          local r = vars[k]
          if not r or r.o == "default" then vars[k] = {f = "r", v = v, o = "default"} end
        end
        if vars[".SHELLFLAGS"] == shellflags0 then vars[".SHELLFLAGS"] = {f = "s", v = "-ec", o = "default"} shellflags0 = vars[".SHELLFLAGS"] end
      elseif t == ".EXPORT_ALL_VARIABLES" then exportall = true cur = nil
      elseif t == ".SECONDEXPANSION" then secondexp = true cur = nil
      elseif t == ".LOW_RESOLUTION_TIME" or t == ".KEEP_STATE" or t == ".EXTRA_PREREQS" then cur = nil
      elseif find(t, "%", 1, true) and not staticpat then
        -- (a pattern rule with the same targets and prerequisites as an earlier one replaces it, and one without a
        -- recipe cancels it, GNU; :: makes it terminal)
        local key = join(ts) .. "\0" .. join(normal) .. "\0" .. join(order) .. "\0" .. (sx or "")
        for k = #patterns, 1, -1 do if patterns[k].key == key then table.remove(patterns, k) end end
        patterns[#patterns + 1] = {targets = ts, prereqs = normal, order = order, recipe = rc, line = l, file = loc.file, sx = sx, waits = waits, key = key, terminal = dc} return
      else
        local F = file_(t)
        -- Colon kind is recorded even for an empty declaration with no stored rule.
        local kind = dc and "::" or ":"
        if F.kind and F.kind ~= kind then stop("target file '" .. t .. "' has both : and :: entries") end
        F.kind = kind
        F.target = true F.mentioned = true
        if dc then F.dc = F.dc or {} end
        local ps, ords, barriers = normal, order, waits
        if staticpat then local stem = pmatch(staticpat[1], t)
          if not stem then errw(loc.file .. ":" .. l .. ": target '" .. t .. "' doesn't match the target pattern\n") ps = {}
          else ps, ords, barriers = stemdeps(staticpat[2], order, waits, stem, "") end
          F.stem = stem end
        local r = {prereqs = ps, order = ords, recipe = rc, line = l, file = loc.file, dc = dc, sx = sx, static = staticpat and staticpat[1], waits = barriers}
        if staticpat then r.stem = F.stem end
        F.rules[#F.rules + 1] = r
        if sx then F.sx = true end
        for _, p in ipairs(ps) do file_(p).mentioned = true end
        for _, p in ipairs(ords) do file_(p).mentioned = true end
        if not preloading and vars[".DEFAULT_GOAL"].v == "" and (sub(t, 1, 1) ~= "." or find(t, "/", 1, true)) then
          vars[".DEFAULT_GOAL"] = {f = "s", v = t, o = "file"} end
        if sub(t, 1, 1) == "." and not find(t, "/", 1, true) then suffixrules[t] = r end
      end end end
  function m.rule(l, targets, dc, after, recipe, expanded)
    if building then lateRule() end
    at(l)
    local ts = {}
    local names, extra = M.rulecolon(expanded and targets or expand(targets))
    for w in rulewords(names) do
      for _, n in ipairs(globnames(w)) do ts[#ts + 1] = n end
    end
    -- grouped targets: a b &: c
    local grouped = false
    if ts[#ts] == "&" then ts[#ts] = nil grouped = true elseif ts[1] and sub(ts[#ts], -1) == "&" then ts[#ts] = sub(ts[#ts], 1, -2) grouped = true end
    -- a static pattern rule: targets: target-pattern: prereq-patterns; the second colon may come from a variable
    if not expanded then after, expanded = expand(after), true end
    if extra then after = extra .. ":" .. after end
    local rest
    after, rest = M.rulecolon(after)
    if rest then
      local tp = filename(trim(after))
      local normal, order, waits = prereqs(rest, expanded)
      if #ts == 0 then cur = {lines = {}} return end
      if find(tp, "%s") then stop("multiple target patterns") end
      if not select(2, pparse(tp)) then stop("target pattern contains no '%'") end
      for k, t in ipairs(ts) do
        local literal, post = pparse(t)
        if post then stop("mixed implicit and static pattern rules") end
        ts[k] = literal
      end
      if secondexp and find(rest, "$", 1, true) then addrule(l, ts, dc, {}, {}, recipe, {tp, {}}, rest) return end
      addrule(l, ts, dc, {}, order, recipe, {tp, normal}, nil, nil, waits) return end
    if #ts == 0 then cur = {lines = {}} return end
    -- special targets (.PHONY: …) take their prerequisites at once, second expansion or not
    -- Only retained dollar references need another expansion. Parse literal pattern
    -- prerequisites now so an adjacent | separates the stem from the order-only name.
    local deferred = secondexp and find(after, "$", 1, true)
    if deferred and not match(ts[1], "^%.[%u_]+$") then addrule(l, ts, dc, {}, {}, recipe, nil, after, grouped) return end
    local normal, order, waits = prereqs(after, expanded)
    addrule(l, ts, dc, normal, order, recipe, nil, nil, grouped, waits) end
  -- A literal empty declaration contributes membership and colon kind, but no
  -- prerequisites. Materialize its rule only if a recipe follows it.
  function m.literal(text)
    if building then lateRule() end
    -- Keep byte offsets stable when folding continuations. Source lines are
    -- counted only for a materialized rule, a diagnostic, or the final recipe.
    local folded = gsub(text, "\\\n", "  ")
    local line, counted, pending, pendingpos = 1, 1, nil, nil
    local function lineat(pos)
      local _, n = gsub(sub(text, counted, pos - 1), "\n", "")
      line, counted = line + n, pos
      return line
    end
    for pos, name, after in folded:gmatch("()([^%s:]+):([^\n]*)\n") do
      if not secondexp and (after == "" or not find(after, "%S"))
        and sub(name, 1, 1) ~= "." and sub(name, -1) ~= "&" then
        local F = files[name] or file_(name)
        if F.kind == "::" then at(lineat(pos)) stop("target file '" .. name .. "' has both : and :: entries") end
        if not F.kind then F.kind = ":" F.target = true F.mentioned = true end
        if not preloading and vars[".DEFAULT_GOAL"].v == "" then vars[".DEFAULT_GOAL"] = {f = "s", v = name, o = "file"} end
        pending, pendingpos = name, pos
      else
        m.rule(lineat(pos), name, false, after)
        pending = nil
      end
    end
    if pending then cur = {pending = {name = pending, line = lineat(pendingpos)}} end
  end
  function m.tvar(l, targets, name, op, val, flags)
    at(l) cur = nil
    local rawname = name
    if op == ":::=" then stop("unsupported: ':::=' in a target-specific variable") end
    local over, xf, pf = find(flags, "o", 1, true) ~= nil, xflag(flags), find(flags, "p", 1, true) ~= nil
    for _, t in ipairs(filenames(expand(targets))) do
      local tv
      local pattern = find(t, "%", 1, true) ~= nil
      if pattern then
        tv = ptvmap[t]
        if not tv then tv = {} ptvmap[t] = tv end
      else tv = file_(t).tv end
      local ctx = {tv = {}, cache = {}, definitions = tv}
      if not pattern then for n, e in pairs(tv) do ctx.tv[n] = {e} end end
      local name = trim(expand(rawname, ctx))
      if name == "" then stop("empty variable name") end
      local r, g = tv[name], vars[name]
      if op == "?=" and not r and g then
        if pf then g.p = true end if xf ~= nil then g.x = xf end
      else
        -- A replacing assignment ends inherited appending, even if its origin
        -- keeps the earlier text in this scope.
        if r and op ~= "+=" and op ~= "?=" then r.append = nil end
        local nr
        if r and r.o == "override" and not over or op == "?=" and r then nr = r
        elseif not over and g and (g.o == "command line" or g.o == "environment override") then
          nr = {f = pattern and "r" or g.f, v = g.v, o = g.o, x = g.x, at = g.at,
            append = pattern and op == "+="}
        elseif op == "=" or op == "?=" then nr = {f = "r", v = val}
        elseif op == ":=" or op == "::=" then nr = {f = "s", v = expand(val, ctx)}
        elseif op == "!=" and pattern then nr = {f = "r", shell = val, values = {}}
        elseif op == "!=" then nr = {f = "r", v = capture(expand(val, ctx), ctx)}
        elseif op == "+=" and pattern and r and r.f == "s" then
          local late = r.late and table.move(r.late, 1, #r.late, 1, {}) or {}
          late[#late + 1] = val
          nr = {f = "s", v = r.v, o = r.o, late = late}
        elseif op == "+=" and pattern then
          nr = {f = "r", v = val, append = true}
        elseif op == "+=" then
          local v = r and r.f == "s" and expand(val, ctx) or val
          nr = {f = r and r.f or "r", v = r and r.v ~= "" and r.v .. " " .. v or v,
            append = not r or r.append, o = r and r.o}
        end
        if nr ~= r then
          nr.o = over and "override" or nr.o or "file"
          nr.at = {file = loc.file, line = loc.line}
          if nr.x == nil and r then nr.x = r.x end
        end
        if xf ~= nil then nr.x = xf end
        nr.private = pf or r and r.private
        tv[name] = nr
        if pattern and nr ~= r then
          nr.conditional = op == "?="
          ptv[#ptv + 1] = {pat = t, name = name, record = nr}
        end
      end
    end
  end
  -- a line that only makes sense once expanded ($(eval …), $(info …), a rule from a variable)
  function m.line(l, text, recipe)
    at(l)
    local x = expand(text)
    if not find(x, "%S") then return end
    local c = find(x, ":", 1, true)
    if not c then stop("missing separator") end
    local dc = sub(x, c + 1, c + 1) == ":"
    m.rule(l, sub(x, 1, c - 1), dc, sub(x, c + (dc and 2 or 1)), recipe, true) end
  function m.T(l, text, alt)
    if cur and cur.pending then
      local p = cur.pending
      addrule(p.line, {p.name}, false, {}, {})
    end
    if cur then cur.has = true cur.lines[#cur.lines + 1] = {text = text, line = l, file = loc.file} return end
    if alt then return alt() end
    if find(text, "^%s*#") or not find(text, "%S") then return end
    at(l) stop("recipe commences before first target") end
  for _, k in ipairs{"set", "undefine", "export", "vpath", "include", "rule", "literal", "tvar", "line", "T", "extra", "err"} do m[k] = guard(m[k]) end

  -- run compiled make text with these reader functions; main() of an included file or eval does nothing
  local function runcode(code, name)
    code = gsub(code, "__m%.main%(%)%s*$", "")
    local sub_ = setmetatable({main = function() end}, {__index = m})
    local fn, e = load(code, "=" .. name, "t", {__m = sub_})
    if not fn then stop("cannot load " .. name .. ": " .. tostring(e)) end
    fn() end
  local function compile(text, name, line)
    -- the recipe prefix in effect carries into included files and $(eval)
    local rp = vars[".RECIPEPREFIX"] and value(".RECIPEPREFIX") or ""
    local ok, code = pcall(function() local o = {} for c in R.frontend("make").units(text, {prefix = rp ~= "" and sub(rp, 1, 1) or nil}) do o[#o + 1] = c end return concat(o, "\n") end)
    if not ok then if type(code) == "table" and code.k == "syntax" then stop(tostring(code.m), {file = name, line = line or code.line or 0}) end error(code, 0) end
    return code end
  function readfile(path, shown)
    if opt.db.v then out("Reading makefile '" .. shown .. "'...\n") end
    shown = filename(shown)
    local text = R.source(S, path)
    if not text then stop(shown .. ": cannot read") end
    local ml = vars.MAKEFILE_LIST ml.v = (ml.v == "" and "" or ml.v .. " ") .. shown
    local saved = {file = loc.file, line = loc.line, cur = cur, nconds = #conds}
    loc.file = shown cur = nil
    runcode(compile(text, shown), shown)
    loc.file, loc.line, cur = saved.file, saved.line, saved.cur end
  function evaltext(text)
    local l = evalstack[#evalstack] or {file = loc.file, line = loc.line}
    evalstack[#evalstack + 1] = l
    local ok, e = pcall(function() runcode(compile(text, l.file, l.line), l.file) end)
    evalstack[#evalstack] = nil
    if not ok then error(e, 0) end end
  -- The driver located the makefile under -C. Immediate arguments expand in
  -- the caller's directory before CURDIR and the compiler defaults are set.
  if opt.caller and not vp.chdir(opt.caller) then stopmake("cannot return to " .. opt.caller) end
  for _, v in ipairs(opt.vars) do local k = v[1]
    local ok, e = pcall(m.set, 0, k, v[2], v[3], "c")
    if not ok then if failed_(e) and not embedded then error({k = "exit", n = 2, err = true}, 0) end error(e, 0) end
    if not cmdline[k] then cmdnames[#cmdnames + 1] = k end
    cmdline[k] = v
    local r = vars[k]
    v[2], v[3] = r.f == "r" and "=" or ":=", r.v end
  if opt.caller and not vp.chdir(cwd) then stopmake("cannot return to " .. cwd) end
  if not cmdline.CURDIR then simple("CURDIR", cwd) end
  if not opt.R then for k, v in pairs(DEFAULTS) do
    if not vars[k] then vars[k] = {f = "r", v = v, o = "default"} end end end
  for _, t in ipairs(opt.eval) do loc.line = 0 local ok, e = pcall(evaltext, t)
    -- (a --eval text that stops make: its message is out, the run ends with status 2)
    if not ok then if failed_(e) and not embedded then error({k = "exit", n = 2, err = true}, 0) end error(e, 0) end end

  if not embedded then M.startdebug(opt, out) end
  -- MAKEFILES and their nested includes supply definitions but no implicit default goal.
  if not embedded and vars.MAKEFILES then
    preloading = true
    local ok, e = pcall(m.include, 0, "$(MAKEFILES)", true)
    preloading, cur = false, nil
    if not ok then
      if failed_(e) then error({k = "exit", n = 2, err = true}, 0) end
      error(e, 0)
    end
  end
  if file ~= "" then
    mkfiles[#mkfiles + 1] = {name = file}
    local ml = vars.MAKEFILE_LIST
    ml.v = ml.v == "" and file or ml.v .. " " .. file
  elseif opt.nofile then
    for _, name in ipairs{"GNUmakefile", "makefile", "Makefile"} do
      mkfiles[#mkfiles + 1] = {name = name, missing = true, optional = true}
    end
  end

  -- after reading -----------------------------------------------------------------------------------------------
  -- ".c.o" -> ".c", ".o"; ".c" -> ".c", ""
  local function suffixsplit(name)
    local known = {} for _, s in ipairs(suffixes) do known[s] = true end
    if known[name] then return name, "" end
    for _, s in ipairs(suffixes) do if sub(name, 1, #s) == s and known[sub(name, #s + 1)] then return s, sub(name, #s + 1) end end end
  -- the pattern rules in search order: {target pattern, prereqs, order, recipe}
  local implicit = {}
  -- set below: the variables in effect for a target
  local context
  local sxprereqs, prepare, expandRule = patternRules.expansion(words, join, expand, expanding, files, file_, globnames, waitdeps, waitfor, prereqs,
    function(...) return context(...) end)
  local function finish()
    for _, r in ipairs(files[".WAIT"] and files[".WAIT"].rules or {}) do
      local prefix = r.file .. ":" .. r.line .. ": .WAIT should not have "
      if r.prereqs[1] or r.order[1] then errw(prefix .. "prerequisites\n") end
      if r.recipe.has then errw(prefix .. "commands\n") end
    end
    for _, rc in ipairs(groupedRecipes) do
      if not rc.has then stop("grouped targets must provide a recipe", rc) end
    end
    if notintermediateall and secondaryall then
      stopmake(".NOTINTERMEDIATE and .SECONDARY are mutually exclusive")
    end
    for name in pairs(special.notintermediate) do
      for _, kind in ipairs{"intermediate", "secondary"} do
        if special[kind][name] then
          stopmake(name .. " cannot be both .NOTINTERMEDIATE and ." .. string.upper(kind))
        end
      end
    end
    -- -R (also from MAKEFLAGS in the makefile) means -r too, and drops the built-in variables
    if opt.R and not embedded then
      for k in pairs(DEFAULTS) do local r = vars[k] if r and r.o == "default" then vars[k] = nil end end
      opt.r = true
    end
    -- Rebuild after the last include. Clearing MAKEOVERRIDES removes
    -- the command-line assignment separator before recipes run.
    if not embedded and vars.MAKEFLAGS then
      vars.MAKEFLAGS.v = M.flags(auth)
    end
    for _, r in ipairs(patterns) do for _, tp in ipairs(r.targets) do implicit[#implicit + 1] = {tp = tp, prereqs = r.prereqs, order = r.order, recipe = r.recipe, line = r.line, file = r.file, sx = r.sx, waits = r.waits,
      group = #r.targets > 1 and r.targets or nil, terminal = r.terminal} end
      -- a prerequisite of a pattern rule without a % is named by the makefile: never an intermediate file
      for _, p in ipairs(r.prereqs) do if not find(p, "%", 1, true) then file_(p).named = true end end end
    -- suffix rules the makefile wrote, then the built-in ones
    local pos = {} for k, s in ipairs(suffixes) do pos[s] = pos[s] or k end
    local user = {}
    for name, r in pairs(suffixrules) do
      local from, to = suffixsplit(name)
      local deps = r.prereqs[1] or r.order[1]
      if from and deps and posix then
        suffixrules[name] = nil
      elseif from then
        if deps then
          errw(r.file .. ":" .. r.line .. ": warning: ignoring prerequisites on suffix rule definition\n")
        else
          files[name] = nil
        end
        user[#user + 1] = {from = from, to = to, recipe = r.recipe, line = r.line, name = name}
      end
    end
    table.sort(user, function(a, b) if a.line ~= b.line then return a.line < b.line end return a.name < b.name end)
    for _, u in ipairs(user) do implicit[#implicit + 1] = {tp = "%" .. u.to, prereqs = {"%" .. u.from}, order = {}, recipe = u.recipe, suffix = true, line = u.line} end
    if not opt.r then
      ar.builtin(implicit)
      local b = database.rules(pos, suffixrules, patterns)
      for _, y in ipairs(b) do local x = y[1] local lines = {} for k = 3, #x do lines[#lines + 1] = {text = x[k], line = 0, file = "builtin"} end
        implicit[#implicit + 1] = {tp = "%" .. x[2], prereqs = {"%" .. x[1]}, order = {}, recipe = {lines = lines, has = true}, builtin = true, suffix = true} end end
    -- one recipe per target; the last one wins, with GNU's warnings
    for _, F in pairs(files) do
      if F.dc then local list, any = {}, false for _, r in ipairs(F.rules) do list[#list + 1] = r any = any or r.recipe.has end F.dcrules = any and list or {}
      else
        local rr
        for _, r in ipairs(F.rules) do if r.recipe.has then
            if rr and rr.recipe ~= r.recipe and not F.multiwarned then
              -- (GNU names the recipes' first lines)
              local function rl(x) local f = x.recipe.lines[1] return f and f.file .. ":" .. f.line or x.file .. ":" .. x.line end
              errw(rl(r) .. ": warning: overriding recipe for target '" .. F.name .. "'\n")
              errw(rl(rr) .. ": warning: ignoring old recipe for target '" .. F.name .. "'\n") end
            rr = r end end
        F.recipe = rr end end
    for n in pairs(special.phony) do file_(n).phony = true end
  end

  -- implicit rule search ----------------------------------------------------------------------------------------
  local exists = archive.exists
  local function ought(n) local F = files[n] return (F and (F.mentioned or F.target)) or special.phony[n] end
  local function named(n) local F = files[n] return F and F.named end
  -- a file made through an implicit rule that may be deleted at the end
  local function mayinter(p)
    if notintermediateall then return false end
    return not ought(p) and not named(p) and not special.secondary[p] and not marked("precious", p) and not marked("notintermediate", p) end
  local search = patternRules.implicit_search(implicit, candidates, stemdeps, sxprereqs,
    exists, special, ought, vsearch, files)

  -- tasks -------------------------------------------------------------------------------------------------------
  -- name -> true when its recipe ran (or would, under -n)
  local made = {}
  -- name -> true when it was missing as its recipe started
  local created = {}
  -- recipe and members -> the task of a group of targets one recipe makes
  local groups = {}
  -- the group task of a pattern rule -> the members asked for so far
  local groupasked = {}
  -- the group task -> the member that made it (what its prerequisites are needed by)
  local groupof, membergroup = {}, {}
  -- the group task -> true once its recipe ran; a function that runs it for a member
  local groupran, grouprun = {}, {}
  -- recipes run so far
  local recipes = 0
  -- targets whose recipe had a line to run
  local lined = {}
  -- made through a chain, removed at the end
  local intermediates = {}
  local rebuilt = {}
  local function pathof(n) if rebuilt[n] or exists(n) then return n end return vsearch(n) or n end
  local assumed, remaking = {}, false
  for _, n in ipairs(opt.W) do assumed[filename(n)] = true end
  local function mtime(n)
    local path = pathof(n)
    if assumed[filename(path)] and not (remaking and env0.MAKE_RESTARTS) then return math.huge end
    local lib, member = ar.parts(path)
    if lib then return archive.time(lib, member) end
    if opt.L then return M.linktime(path) end
    local st = vp.stat(path)
    return st and st.mtime
  end
  -- the targets whose variables this one inherits, outermost first
  local function chain(name)
    local c, seen, n = {}, {}, name
    while n and not seen[n] do seen[n] = true local t = T.task and T.task(n) n = groupof[n] or n table.insert(c, 1, n) n = t and t.via or nil end
    return c end
  function context(name, F, auto)
    local ctx = {auto = auto, cache = {}, target = true}
    local tv = {}
    local cn = chain(name)
    for k, s in ipairs(cn) do
      -- (of the patterns that match, with a stem not empty, the ones with a longer stem first: the more specific ones
      -- are in effect, GNU)
      local hits = {} for i, p in ipairs(ptv) do local stem = pmatch(p.pat, s) if stem and stem ~= "" then hits[#hits + 1] = {p = p, n = #stem, i = i} end end
      table.sort(hits, function(x, y) if x.n ~= y.n then return x.n > y.n end return x.i < y.i end)
      local function add(scope)
        for n, e in pairs(scope) do if not (e.private and k < #cn) then
          local l = tv[n] or {} tv[n] = l l[#l + 1] = e
        end end
      end
      -- Equal specificity keeps declaration order, even for interleaved patterns.
      local matched = {}
      for _, h in ipairs(hits) do
        local n, e = h.p.name, h.p.record
        if not (e.conditional and matched[n]) then
          matched[n] = true
          if e.shell then
            add(recipeLines.patternCapture(e, s, n, tv, expand, capture))
          else
            add({[n] = e})
          end
        end
      end
      local G = files[s] if G then add(G.tv) end
    end
    if next(tv) then ctx.tv = tv end
    return ctx end
  local function steps(rc, ctx, F)
    recipeLines.trace(opt, rc, ctx, remaking, always, out)
    return recipeLines.steps(rc, ctx, loc, expand,
      silentall or silentall2 or special.silent[F.name],
      ignoreall or ignoreall2 or special.ignore[F.name],
      oneshell and function() return shellwords(value("SHELL", ctx))[1] end)
  end
  -- st: the exit status, or the description of the signal that killed the line (Terminated)
  local function failmsg(s, name, st, ignored)
    return who .. ": " .. (ignored and "" or "*** ") .. "[" .. (s.file == "builtin" and "<builtin>" or s.file .. ":" .. s.line) .. ": " .. name .. "] " .. (type(st) == "number" and "Error " .. st or st) .. (ignored and " (ignored)" or "") .. "\n" end
  -- the time of each target as its recipe started (false: missing); a group's members, by member
  local premt, alsomake = {}, {}
  local function deleteone(name, by)
    -- (a pattern in .PRECIOUS keeps only files a pattern rule makes; a target with its own recipe needs its name, GNU)
    local F = files[name] local own = F and (F.recipe or F.dcrules and F.dcrules[1])
    if deleteonerror and not special.phony[name] and not (own and special.precious[name] or not own and marked("precious", name)) then local st = vp.stat(name)
      -- (only a file the recipe changed: its time is not the one it had as the recipe started, GNU)
      if st and st.type == "f" and (premt[name] == nil or premt[name] ~= st.mtns) then
        -- (under a policy, as a write of the name: one it denies stays, and says so)
        local held <close>, er = R.dfs().hold(name, false)
        local okr = held
        if okr then okr, er = held:claim() end
        if not okr then errw(who .. ": *** " .. (by and "[" .. by .. "] " or "") .. "Not deleting file '" .. name .. "': " .. tostring(er) .. "\n") return end
        errw(who .. ": *** " .. (by and "[" .. by .. "] " or "") .. "Deleting file '" .. name .. "'\n") held:unlink() end end end
  local function deletetarget(name)
    deleteone(name)
    for _, m in ipairs(alsomake[name] or {}) do if m ~= name then deleteone(m, name) end end end
  -- makefiles being remade: true (an -include: its failure is quiet) or a text to write before the failure
  local quietfail, waiting = {}, false
  -- remaking an optional makefile (-include): a missing rule or a failure for what it needs says nothing
  local optrun = false
  -- remaking a missing makefile: GNU says it is missing before the first error (FILE:LINE: NAME: No such file …)
  local missingnote
  local function note() if missingnote then errw(missingnote) missingnote = nil end end
  -- the tasks whose recipe failed for an optional makefile: they are not tried again (a missing rule is)
  local optfailed = {}
  -- The running recipe that inherited stdin. Other recipes get an empty input until it ends.
  local stdin = {}
  local function runsteps(F, name, list, ctx)
    for _, s in ipairs(list) do
      if sync then sync.step(nil, s.plus) end
      if not s.silent or dry or opt.trace or opt.db.p then out(s.text .. "\n") end
      if not dry or s.plus then
        local why = cannotrun(s.text, ctx) local st, sig
        if why then errw(who .. ": " .. why .. "\n") st = 127
        elseif find(s.text, "^%s*:%s*$") then st = 0
        else flushdir() local cmd = shellcmd(s.text, ctx, s.ignore)
          if stdin.owner then cmd:input("") end
          if opt.db.j then out("Putting child (" .. name .. ") on the chain.\n") end
          if sync then st, sig = sync.call(nil, s.plus, cmd.outcome, cmd)
          else st, sig = jobserver.call(opt, s.plus, cmd.outcome, cmd) end
          if opt.db.j then out("Reaping child (" .. name .. "), status " .. st .. "\n") end end
        if sig then st = R.sigdesc(sig) end
        if st ~= 0 then
          if s.ignore then errw(failmsg(s, name, st, true))
          -- (-q: a + line's make that answered "out of date": the same answer, GNU)
          elseif opt.q and st == 1 then error(QUESTION, 0)
          else if not quietfail[name] and not optrun then note() errw(failmsg(s, name, st)) end deletetarget(name) error(MAKEFAIL, 0) end end end end end
  -- a recipe's lines for target name (key: its task); -t and -q run only its + lines ($(MAKE) ones too), then -t
  -- touches the target and -q ends the run with status 1 when there were others. A recipe that expands to nothing
  -- runs nothing: GNU still says the goal "is up to date"
  local function runrecipe(F, name, key, list, ctx)
    if opt.q or opt.t then
      local plus = {} for _, s in ipairs(list) do if s.plus then plus[#plus + 1] = s end end
      if plus[1] then recipes = recipes + 1 lined[key] = true end
      runsteps(F, name, plus, ctx)
      if opt.q and #plus < #list then error(QUESTION, 0) end
      if opt.t and not special.phony[name] then
        if not silentall then out("touch " .. name .. "\n") end
        if not dry then
          flushdir()
          E.sh.cmd("touch", name):status()
        end
        recipes = recipes + 1
        lined[key] = true
      end
      return end
    if list[1] then recipes = recipes + 1 lined[key] = true end
    runsteps(F, name, list, ctx) end
  -- a parallel job's failure note (see scripts): a file of its own, made here first (O_EXCL, 0600), so that a name
  -- someone put in a shared TMPDIR before (a link, a FIFO, a file) is never written through; it goes when the job
  -- ends, and what is left when the jobs have ended
  local marks = {}
  local function newmark()
    for _ = 1, 8 do local mk = (env0.TMPDIR or "/tmp") .. "/dsh-make-l" .. vp.self() .. "-" .. math.random(1 << 30)
      local fd = R.open(S, mk, "p") if fd then vp.close(fd) marks[mk] = true return mk end end end
  local function dropmark(mk) if mk and marks[mk] then marks[mk] = nil premove(S, mk) end end
  local define
  -- auto variables of a target about to be remade
  -- GPATH keeps the found directory for both implicit rule search and the recipe.
  local function buildpath(name)
    if vars.GPATH and not exists(name) then
      local path = pathof(name)
      local dir = path ~= name and match(path, "^(.*)/[^/]*$")
      if dir then
        for g in value("GPATH"):gmatch("[^%s:]+") do
          if gsub(g, "/+$", "") == dir then return path end
        end
      end
    end
    return name
  end
  local function autos(name, F, ps, ords, stem, tm)
    local uniq, seen, newer, nseen = {}, {}, {}, {}
    local full = {}
    for _, p in ipairs(ps) do local pp = ar.prerequisite(pathof(p)) full[#full + 1] = pp
      if not seen[pp] then seen[pp] = true uniq[#uniq + 1] = pp end
      local m2 = mtime(p)
      if m2 and ar.parts(name) then m2 = math.floor(m2) end
      if made[p] and ar.parts(p) == name then m2 = math.huge end
      -- (a prerequisite remade without changing its file is not newer, GNU; under -n a remade one counts, as it would be)
      if (always or not tm or (lined[p] and dry) or not m2 or m2 > tm) and not nseen[pp] then nseen[pp] = true newer[#newer + 1] = pp end end
    local ou, oseen = {}, {} for _, p in ipairs(ords) do local pp = pathof(p) if not oseen[pp] and not seen[pp] then oseen[pp] = true ou[#ou + 1] = pp end end
    if not stem then stem = "" for _, s in ipairs(suffixes) do if #name > #s and sub(name, -#s) == s then stem = sub(name, 1, -#s - 1) break end end end
    local at = buildpath(name)
    -- A local rebuild discards the VPATH hit even if the recipe creates no file.
    if at == name then rebuilt[name] = true end
    local lib, member = ar.parts(at)
    return {["@"] = lib or at, ["<"] = full[1] or "", ["^"] = join(uniq), ["+"] = join(full), ["?"] = join(newer), ["|"] = join(ou), ["*"] = stem, ["%"] = member or ""} end
  -- is the target out of date? (GNU: missing, a prerequisite newer (remade or not; under -n remade), -B, phony)
  local function stale(name, ps, F, tm0)
    if special.phony[name] then return true end
    local tm = mtime(name) if tm0 then tm = tm0[1] end
    if always then return true end
    if not tm then return true end
    for _, p in ipairs(ps) do
      -- (a prerequisite remade counts by its time now, as any: one its recipe left older is no cause, GNU; -n runs
      -- nothing, so there it counts as changed)
      -- A member recipe may defer the actual ar call to the library target.
      if made[p] and ar.parts(p) == name then return true end
      if special.phony[p] or lined[p] and dry then return true end
      local pm = mtime(p)
      if not pm then local P = files[p] if not (P and P.skipped) then return true end
      elseif pm > tm and (not ar.parts(name) or math.floor(pm) > tm) then return true end end
    return false end
  -- Extra prerequisites affect freshness but never the automatic variables.
  -- A member of the global list must not itself depend on that list.
  local function dependencies(name, F, ps)
    local key = ".EXTRA_PREREQS"
    if not (vars[key] or F.tv[key]) then return ps end
    local extra = prereqs(value(key, F.tv[key] and context(name, F) or nil), true)
    if not extra[1] then return ps end
    for _, n in ipairs(extra) do if n == name then return ps end end
    return table.move(extra, 1, #extra, #ps + 1, table.move(ps, 1, #ps, 1, {}))
  end
  local function aliaswarning(name, foundpath, rule)
    local line = rule.recipe.lines[1] or rule
    local at = line.file and line.file .. ":" .. line.line or who
    errw(at .. ": Recipe was specified for file '" .. name .. "' at " .. at .. ",\n")
    errw(at .. ": but '" .. name .. "' is now considered the same file as '" .. foundpath .. "'.\n")
    errw(at .. ": Recipe for '" .. name .. "' will be ignored in favor of the one for '" .. foundpath .. "'.\n")
  end
  -- a task for one name: what GNU make does when it first considers a target
  -- Extra tasks reached through a group or double-colon rule need their own
  -- expansion point. The serial and parallel schedulers both use resolver.
  local pendingRules, implicitRecipes = {}, {}
  function define(name, path)
    if opt.db.v and (not remaking or opt.db.m) then out("Considering target file '" .. name .. "'.\n") end
    local F = files[name] or {name = name, rules = {}, tv = {}, prereqs = {}, order = {}}
    -- A declared target in a search directory can supply the file even before it exists.
    local foundpath = not special.phony[name] and pathof(name)
    local found = foundpath and foundpath ~= name and files[foundpath]
    if found and found.target and (found.recipe or not F.target) then
      if F.recipe and found.recipe then aliaswarning(name, foundpath, F.recipe) end
      if not T.has(foundpath) and F.rules[1] then
        prepare(found)
        prepare(F)
        table.move(F.prereqs, 1, #F.prereqs, #found.prereqs + 1, found.prereqs)
        table.move(F.order, 1, #F.order, #found.order + 1, found.order)
      end
      T.add{name = name, deps = {foundpath}, inputs = {}, outputs = {}, quiet = true, native = true, mk = true,
        stale = function() return false end, body = function() end}
      return
    end
    local parent = path and path[#path]
    parent = groupof[parent] or parent
    if parent then parent = match(parent, "^[^%z]*") end -- (one of a target's :: rules: the target)
    if F.dc and F.dcrules and #F.dcrules > 0 then
      -- double colon: each rule its own task, run when its own prerequisites are newer
      -- (each rule against the target's time before any of them ran: one that ran first does not make the
      -- others up to date; its order-only prerequisites are made first too, GNU)
      local deps, tm0 = {}, nil
      local function register(sn, r)
        expandRule(F, r, {}, {})
        local rps, ords = r.prereqs, r.order or {}
        local inputs = dependencies(name, F, rps)
        local dl = {} for _, p in ipairs(inputs) do dl[#dl + 1] = p end for _, p in ipairs(ords) do dl[#dl + 1] = p end
        T.add{name = sn, deps = dl, waits = r.waits, inputs = {}, outputs = {}, quiet = true, native = true, mk = true,
          -- (a rule without a recipe only has its prerequisites made)
          stale = function()
            tm0 = tm0 or {mtime(name)}
            if not r.recipe.has or r.recipe.ran then return false end
            return #inputs == 0 or stale(name, inputs, F, tm0)
          end,
          body = function(t)
            if r.recipe.grouped then r.recipe.ran = true end
            made[name] = true
            local st0 = vp.stat(name)
            premt[name] = st0 and st0.mtns or false
            local ctx = context(name, F, autos(name, F, rps, ords, r.stem, tm0 and tm0[1]))
            runrecipe(F, name, name, steps(r.recipe, ctx, F), ctx) end}
      end
      for k, r in ipairs(F.dcrules) do
        local sn = name .. "\0" .. k
        deps[#deps + 1] = sn
        if r.sx then
          pendingRules[sn] = function() register(sn, r) end
        else
          register(sn, r)
        end
      end
      T.add{name = name, deps = deps, inputs = {}, outputs = {}, quiet = true, native = true, mk = true, stale = function() return false end, body = function() end}
      return end
    prepare(F)
    local ps, ords, rc, stem = F.prereqs or {}, F.order or {}, F.recipe and F.recipe.recipe, F.stem
    local inter
    local norule = false
    -- the targets one run of the recipe makes: a pattern rule's, or an explicit one's with &:
    local members = rc and rc.grouped
    -- a pattern rule's targets: only the ones asked for count when deciding whether to run it (GNU 4.4)
    local peers, pattern
    if not rc and not special.phony[name] then
      if opt.db.i and (not remaking or opt.db.m) then out("Looking for an implicit rule for '" .. name .. "'.\n") end
      local s = not F.terminalInput and (F.chainRule or search(buildpath(name), 0))
      if s then
        if opt.db.i and (not remaking or opt.db.m) then out("Found an implicit rule for '" .. name .. "'.\n") end
        implicitRecipes[name] = true
        -- Reuse the selected chain. Searching the same child again would
        -- repeat its deferred expressions and could select a different rule.
        for p, child in pairs(s.children) do
          local G = file_(p)
          G.chainRule = G.chainRule or child
        end
        -- A terminal rule may use an explicit prerequisite but cannot start another implicit chain.
        if s.r.terminal then
          for _, p in ipairs(s.prereqs) do file_(p).terminalInput = true end
          for _, p in ipairs(s.order) do file_(p).terminalInput = true end
        end
        if s.named then for p in pairs(s.named) do file_(p).named = true end end
        rc, stem, inter, pattern = s.r.recipe, s.stem, s.inter, s
        if s.r.group then local st = gsub(s.base, "%%", "%%%%") members = {} peers = s.r
          for _, tp in ipairs(s.r.group) do members[#members + 1] = s.dir .. gsub(tp, "%%", st, 1) end end
        local nps = {} for _, p in ipairs(s.prereqs) do nps[#nps + 1] = p end for _, p in ipairs(ps) do nps[#nps + 1] = p end
        local nos = {} for _, p in ipairs(s.order) do nos[#nos + 1] = p end for _, p in ipairs(ords) do nos[#nos + 1] = p end
        ps, ords = nps, nos
        -- (.SECONDARY: without prerequisites: every one is secondary, an intermediate file that is never deleted)
        for _, p in ipairs(inter) do if mayinter(p) then intermediates[p] = intermediates[p] or {exists = secondaryall or exists(p) and not created[p]} end end
        -- a prerequisite there only because this run made it (beside another target of its rule) is one too
        for _, p in ipairs(s.prereqs) do if created[p] and not intermediates[p] and mayinter(p) then intermediates[p] = {exists = secondaryall or false} end end
      elseif not F.target and not mtime(name) then
        if defaultrule and defaultrule.has then rc = defaultrule else norule = true end end end
    local inputs = (F.target or rc) and dependencies(name, F, ps) or ps
    -- a target named by .INTERMEDIATE is one too: made in this run, it goes at the end
    if special.intermediate[name] and not intermediates[name] then intermediates[name] = {exists = exists(name) and not created[name]} end
    -- (a .SECONDARY one is not remade when missing either, but stays: it is never deleted)
    if special.secondary[name] or secondaryall and F.target and not special.phony[name] then
      intermediates[name] = {exists = true}
    end
    if intermediates[name] and not exists(name) then
      -- a missing intermediate file is not remade when what needs it is newer than its own prerequisites, or than
      -- theirs when they are missing intermediates too (the time is the first real file's up the chain)
      local P = parent and files[parent]
      local pm = P and P.skipped and P.skiptime or (parent and mtime(parent))
      local function fine(list, depth)
        for _, p in ipairs(list) do local x = mtime(p)
          if x and parent and ar.parts(parent) then x = math.floor(x) end
          if x then if x > pm then return false end
          elseif not (intermediates[p] or not ought(p) and not named(p)) or depth > 4 then return false
          else local s = files[p] and files[p].chainRule or search(p, 0) if not s or not fine(s.prereqs, depth + 1) then return false end end end
        return true end
      if pm and fine(inputs, 0) then F.skipped = true F.skiptime = pm files[name] = F
        -- made after all when what needs it runs its recipe (another of its prerequisites was remade)
        F.force = function() local t = T.task(name) if t then t.body(t) end end end end
    local tname = name
    local asked
    if members and #members > 1 then
      local key = tostring(rc) .. "\0" .. join(members)
      local g = groups[key]
      -- the group's recipe is a task of its own; each member waits for it
      if g then
        membergroup[name] = g
        -- a pattern rule's target asked for after its run was decided: out of date, it runs the recipe (once)
        local st, body = function() return false end, function() end
        if peers then groupasked[g][name] = true
          st = function() return not groupran[g] and not F.skipped and stale(name, inputs, F) end
          body = function(t) if not groupran[g] then grouprun[g](name) end end end
        T.add{name = name, deps = {g}, inputs = {}, outputs = {}, quiet = true, native = true, mk = true, stale = st, body = body} return end
      g = "\0group " .. key groups[key] = g tname = g groupof[g] = name
      if peers then groupasked[g] = {[name] = true} asked = groupasked[g] end
    else members = nil end
    local deps, oo, waits = patternRules.sequence(name, F, ps, ords, inputs, intermediates, pattern, peers, members, files, prepare, serial, waitfor)
    -- Explicit grouped targets share one recipe but each also contributes
    -- its own prerequisites. Expand peers after visiting the requested one.
    if members and not peers then
      for _, m in ipairs(members) do
        local G = files[m]
        if m ~= name and G and G.recipe and G.recipe.recipe == rc then
          local sn = tname .. "\0" .. m
          deps[#deps + 1] = sn
          groupof[sn] = m
          pendingRules[sn] = function()
            prepare(G)
            local ps = dependencies(m, G, G.prereqs)
            local list, order, bars = patternRules.sequence(m, G, G.prereqs, G.order, ps, intermediates,
              nil, nil, nil, files, prepare, serial, waitfor)
            T.add{name = sn, deps = list, orderonly = order, waits = bars, native = true, mk = true,
              quiet = true, stale = function() return false end, body = function() end}
          end
        end
      end
    end
    if opt.shuffle and not notparallel and not waits and not serial[name] then
      deps = M.shuffle(deps, opt)
    end
    -- the target the recipe runs for: in a group, the first member found out of date
    local tg = name
    local function madeall() for _, m in ipairs(members or {name}) do local st = vp.stat(m) premt[m] = st and st.mtns or false alsomake[m] = members end
      for _, m in ipairs(members or {name}) do if not made[m] then made[m] = true if not exists(m) then created[m] = true
          end end end made[name] = true if members then groupran[tname] = true end end
    -- GNU warns when a pattern recipe updated the target it ran for and left another target of the rule missing
    local tgtime
    -- skipped intermediate prerequisites are made before this recipe runs
    local function unskip()
      for _, p in ipairs(inputs) do local P = files[p] if P and P.skipped and P.force then P.skipped = nil P.force() end end end
    -- A -l prerequisite may itself have a rule that builds the missing
    -- library. Its recipe still runs under the original name. Once done,
    -- let the dependent target see the newly available library path.
    local library = (F.recipe or pattern) and foundpath == name and match(name, "^%-l.") and not exists(name)
    local function peercheck()
      if library then
        rebuilt[name] = nil
        local alias = pathof(name)
        if alias ~= name and files[alias] and files[alias].recipe then
          aliaswarning(name, alias, F.recipe or pattern.r)
        end
      end
      if not peers or dry then return end
      local now = mtime(tg) if not now or now == tgtime then return end
      for k = #members, 1, -1 do local m = members[k] if not exists(m) then errw(peers.file .. ":" .. peers.line .. ": warning: pattern recipe did not update peer target '" .. m .. "'.\n") end end end
    T.add{name = tname, deps = deps, orderonly = oo, waits = waits, inputs = {}, outputs = {}, quiet = true, native = true, mk = true,
      stale = function(t)
        if norule or F.unreadable then return true end
        if F.skipped then for _, p in ipairs(ps) do if made[p] then F.skipped = nil return true end end return false end
        if library then rebuilt[name] = true end
        local s = stale(name, inputs, F)
        if members and not s then for _, m in ipairs(members) do if (not asked or asked[m]) and stale(m, inputs, F) then s = true tg = m break end end end
        if s and not rc then if not exists(name) or special.phony[name] then made[name] = true end return false end
        return s end,
      body = function(t)
        if norule then
          -- what an optional makefile needs and cannot have only means it is not remade
          if optrun then error(MAKEFAIL, 0) end note()
          -- needed by: what asked for it this time (it may have been asked for first by an optional makefile)
          local by = (t.via and files[t.via] and t.via) or parent
          local m2 = "No rule to make target '" .. name .. "'" .. (by and ", needed by '" .. by .. "'" or "")
          if keep and not embedded then errw(who .. ": *** " .. m2 .. ".\n") error(MAKEFAIL, 0) end
          stopmake(m2) end
        unskip()
        madeall() tgtime = mtime(tg)
        local ctx = context(tg, F, autos(tg, F, ps, ords, stem, tgtime))
        -- a recipe that expands to nothing runs nothing: GNU still says the goal "is up to date"
        local okr, er = pcall(runrecipe, F, tg, name, steps(rc, ctx, F), ctx)
        if sync then sync.flush() end
        if not okr then if optrun then optfailed[tname] = true end error(er, 0) end
        peercheck()
        if intermediates[name] then intermediates[name].made = true end end,
      done = function(t)
        if sync then sync.flush(t) end
        if stdin.owner == t then stdin.owner = nil end
        dropmark(t.mark) peercheck()
      end,
      start = (function() if not (T.jobs and T.jobs > 1) or opt.q or opt.t then return nil end
        return function(t)
          if norule then t.body(t) end
          unskip()
          madeall() tgtime = mtime(tg)
          local ctx = context(tg, F, autos(tg, F, ps, ords, stem, tgtime))
          if sync then sync.select(t) end
          local list = steps(rc, ctx, F) if list[1] then recipes = recipes + 1 lined[name] = true end
          t.mark = newmark()
          if intermediates[name] then intermediates[name].made = true end
          recipeLines.scripts(tg, list, t.mark or "/dev/null", ctx, shellargv, dry, failmsg, cannotrun, who)
          return recipeLines.parallel(t, list, shellenv(ctx), stdin, dry, opt, out, flushdir, E, sync) end end)(),
      failed = function(e, t, others)
        if sync then sync.select(t) end
        if stdin.owner == t then stdin.owner = nil end
        local mk = t and t.mark and R.source(S, t.mark) if mk == "" then mk = nil end
        if t then dropmark(t.mark) end
        local st = type(e) == "table" and e.status or "?"
        if mk and not quietfail[tg] and not optrun then local l, how, f = match(mk, "^(%d+)\n([^\n]*)\n(.-)\n?$") note()
          errw(failmsg({file = f, line = l}, tg, math.tointeger(tonumber(how)) or how or st)) end
        deletetarget(tg) if optrun then optfailed[tname] = true end
        if others and others > 0 and not T.keep and not waiting then
          waiting = true
          errw(who .. ": *** Waiting for unfinished jobs....\n")
        end
        if sync then sync.flush(t) end
        return MAKEFAIL end}
    if members then grouprun[tname] = function(m) local t = T.task(tname) tg = m t.body(t) end
      T.add{name = name, deps = {tname}, inputs = {}, outputs = {}, quiet = true, native = true, mk = true, stale = function() return false end, body = function() end} end end
  local function resolver(name, path)
    local pending = pendingRules[name]
    if pending then
      pendingRules[name] = nil
      return pending()
    end
    define(name, path) end
  T.resolver = resolver
  T.oncycle = function(name, from)
    local target = groupof[from] or match(from, "^[^%z]*")
    errw(who .. ": Circular " .. target .. " <- " .. name .. " dependency dropped.\n")
  end

  -- the makefiles are goals first: each one a rule can make is brought up to date; when
  -- one changed, make starts again from the beginning (MAKE_RESTARTS). A missing -include that cannot be made is
  -- dropped quietly, and so is the failure of its own recipe
  -- intermediate files made in this run go
  local function dropintermediates()
    local gone, requested = {}, {}
    for _, goal in ipairs(opt.goals) do requested[goal] = true end
    for n, x in pairs(intermediates) do
      if not requested[n] and (x.made or made[n]) and not x.exists and (dry or exists(n)) then
        gone[#gone + 1] = n
      end
    end
    patternRules.cleanupOrder(gone)
    if #gone > 0 then if not silentall then out("rm " .. join(gone) .. "\n") end if not dry then for _, n in ipairs(gone) do premove(S, n) end end end
    intermediates = {} end
  -- set below: what goes before a restart (the jobserver fifo)
  local onrestart
  local function runmakefile(name)
    if not opt.n and not opt.q then return pcall(T.run, {name}) end
    local saved, n, q = dry, opt.n, opt.q
    -- Omit -n and -q from the flags passed to sub-makes while updating makefiles.
    local mf, mfl = vars.MAKEFLAGS, vars.MFLAGS
    local flags, short = mf and mf.v, mfl and mfl.v
    opt.n, opt.q = false, false
    local v, vl = M.flags(auth)
    if mf then mf.v = v end
    if mfl then mfl.v = vl end
    -- When the makefile itself is a goal, only recursive and + lines run.
    for _, g in ipairs(opt.goals) do if g == name then dry, opt.q = n, q break end end
    local ok, e = pcall(T.run, {name})
    dry = saved
    opt.n, opt.q = n, q
    if mf then mf.v = flags end
    if mfl then mfl.v = short end
    return ok, e end
  local function remakefiles()
    local before, failed, changed = {}, false, false
    for _, x in ipairs(mkfiles) do before[x.name] = mtime(x.name) or false end
    local saved, savedB = dry, always dry = false
    -- after a restart -B no longer remakes the makefiles (it would every time)
    if env0.MAKE_RESTARTS then always = false end
    -- Group makefiles with the same failure policy so their prerequisites
    -- and recipes can use the same job slots as ordinary goals.
    local jobs = not (notparallel or opt.n or opt.q or opt.t) and opt.j or 1
    local batch, names = {}, {}
    local function flush()
      local x = batch[1]
      if not x then return end
      T.keep = keep or x.optional
      optrun = x.optional
      local ok, e
      if jobs > 1 then
        T.jobs = jobs
        ok, e = pcall(T.runpar, names, jobs, M.loadgate(S, opt.l, M.gate))
        for mk in pairs(marks) do dropmark(mk) end
      else
        ok, e = runmakefile(x.name)
      end
      optrun, missingnote = false, nil
      if not ok and e ~= MAKEFAIL and not (x.optional and e == MAKESTOP) then error(e, 0) end
      if x.optional then T.forget(optfailed)
      elseif not ok then failed = true
      else
        for _, item in ipairs(batch) do
          if T.failed(item.name) or optfailed[membergroup[item.name]] then
            failed = true
            if item.file then errw(item.file .. ":" .. item.line .. ": Failed to remake makefile '" .. item.name .. "'.\n") end
          end
        end
      end
      if failed and not keep then dry, always = saved, savedB error(MAKEFAIL, 0) end
      batch, names = {}, {}
    end
    for _, x in ipairs(mkfiles) do
      if batch[1] and (not not batch[1].optional) ~= (not not x.optional) then flush() end
      local F = files[x.name]
      -- a phony makefile, or a double-colon one without prerequisites, is not remade (it would be every time)
      if F and F.dc and not special.phony[x.name] then prepare(F) end
      local never = special.phony[x.name] or (F and F.dc and not F.prereqs[1])
      local can = not never and ((F and F.target) or search(x.name, 0))
      if never and x.missing and not x.optional then
        if x.file then errw(x.file .. ":" .. x.line .. ": " .. x.name .. ": No such file or directory\n") end error(MAKEFAIL, 0)
      elseif not can then
        if x.missing and not x.optional then
          if x.file then errw(x.file .. ":" .. x.line .. ": " .. x.name .. ": " .. (x.why or "No such file or directory") .. "\n") end
          stopmake("No rule to make target '" .. x.name .. "'") end
      else
        if x.optional then quietfail[x.name] = true
        elseif x.missing and x.file and not batch[1] then
          missingnote = x.file .. ":" .. x.line .. ": " .. x.name .. ": " .. (x.why or "No such file or directory") .. "\n"
        end
        -- one that cannot be read is made again, as a missing one
        if x.why and files[x.name] then files[x.name].unreadable = true end
        batch[#batch + 1], names[#names + 1] = x, x.name
        if jobs == 1 then flush() end
      end
    end
    flush()
    for _, x in ipairs(mkfiles) do
      -- (one that could not be read and now can, though its time is the same, is changed too)
      if (mtime(x.name) or false) ~= before[x.name] or x.why and vp.access(x.name, "r") then changed = true end end
    dry, always = saved, savedB
    if changed then
      pcall(function() E.io.stdout:flush() end)
      local env = {} for k, v in pairs(env0) do if k ~= "MAKE_RESTARTS" then env[#env + 1] = k .. "=" .. v end end
      env[#env + 1] = "MAKE_RESTARTS=" .. ((math.tointeger(tonumber(env0.MAKE_RESTARTS or "")) or 0) + 1)
      dropintermediates()
      if onrestart then onrestart() end
      local av = {opt.argv0 or opt.prog} for _, a in ipairs(opt.argv or {}) do av[#av + 1] = a end
      if opt.db.b then out("Re-executing: " .. join(av) .. "\n") E.io.stdout:flush() end
      if opt.caller and not vp.chdir(opt.caller) then stopmake("cannot return to " .. opt.caller) end
      -- (the copy of standard input is the new run's to remove: not at this one's exit)
      opt.owner = nil
      local _, e = vp.execve("/proc/self/exe", av, env)
      opt.owner = vp.self()
      -- The output spool was already closed before exec. Write directly
      -- and propagate the restart failure through the normal exit cleanup.
      vp.write(2, who .. ": " .. av[1] .. ": " .. tostring(e) .. "\n")
      error({k = "exit", n = 127, err = true}, 0)
    end
    if failed then error(MAKEFAIL, 0) end end
  function m.main()
    if not active() then end
    -- a further -f file that is missing is said at once, then made as a missing included one would be
    for k = 2, #opt.f do local x = {name = filename(opt.f[k])} mkfiles[#mkfiles + 1] = x
      if vp.stat(x.name) then readfile(opt.f[k], opt.f[k]) else x.missing = true errw(who .. ": " .. opt.f[k] .. ": No such file or directory\n") end end
    finish()
    if sync then sync.flush() end
    building = true
    if embedded then for _, x in ipairs(mkfiles) do if x.missing and not x.optional then
        local F = files[x.name]
        if (F and F.target) or search(x.name, 0) then error(x.file .. ":" .. x.line .. ": unsupported: remaking the included makefile '" .. x.name .. "' in make { }", 0) end
        error(x.file .. ":" .. x.line .. ": " .. x.name .. ": No such file or directory", 0) end end
    else
      if opt.db.b then out("Updating makefiles....\n") end
      remaking = true
      remakefiles()
      remaking = false
      if opt.db.b then out("Updating goal targets....\n") end
    end
    if embedded then
      -- Register the names for task listing without expanding unused rules.
      for n, F in pairs(files) do if F.target and not T.has(n) then
          if F.sx then T.add{name = n, resolve = define} else define(n, {}) end end end
      return end
    local goals = opt.goals
    if #goals == 0 then local g = vars[".DEFAULT_GOAL"] and value(".DEFAULT_GOAL") or "" goals = files[g] and files[g].target and {g} or filenames(g)
      if #goals > 1 then stopmake(".DEFAULT_GOAL contains more than one target") end end
    if #goals == 0 then stopmake(file == "" and "No targets specified and no makefile found" or "No targets") end
    if opt.shuffle and not notparallel then
      goals = M.shuffle(goals, opt, true)
    end
    local jobs = (notparallel and 1) or opt.j or 1
    T.keep = keep
    local failed = false
    local function report(g, before)
      if not T.failed(g) and recipes == before and not silentall and not silentall2 and not opt.q then
        local F = files[g]
        local hasrecipe = (F and (F.recipe or (F.dcrules and F.dcrules[1]))) or implicitRecipes[g]
        if hasrecipe and not special.phony[g] then out(who .. ": '" .. g .. "' is up to date.\n") else out(who .. ": Nothing to be done for '" .. g .. "'.\n") end end end
    if jobs > 1 then
      T.jobs = jobs
      local ok, e = pcall(T.runpar, goals, jobs, M.loadgate(S, opt.l, M.gate))
      for mk in pairs(marks) do dropmark(mk) end
      if not ok then if not failed_(e) then error(e, 0) end failed = true end
      for _, g in ipairs(goals) do if T.failed(g) then failed = true if keep and not opt.q and T.depfailed(g) then errw(who .. ": Target '" .. g .. "' not remade because of errors.\n") end end end
      -- a goal is reported when nothing under it ran a line
      local function ran(g, seen) if seen[g] then return false end seen[g] = true if lined[g] then return true end
        local t = T.task(g) if t then for _, d in ipairs(t.deps) do if ran(d, seen) then return true end end end return false end
      if not failed then for _, g in ipairs(goals) do if not ran(g, {}) then report(g, recipes) end end end
    else
      for _, g in ipairs(goals) do
        local before = recipes
        local ok, e = pcall(T.run, {g})
        if not ok then if not failed_(e) then error(e, 0) end failed = true break end
        if T.failed(g) then failed = true if not opt.q and T.depfailed(g) then errw(who .. ": Target '" .. g .. "' not remade because of errors.\n") end
        else report(g, before) end end end
    dropintermediates()
    if failed then error(MAKEFAIL, 0) end end

  local setupJobs, printdir
  local function refreshDirectory()
    if not printdir and (opt.w or (opt.w == nil and (level > 0 or #opt.C > 0) and not silentall)) then
      printdir = true
      if not env0.MAKE_RESTARTS then pendingdir = who .. ": Entering directory '" .. cwd .. "'\n" end
    elseif opt.w == false and pendingdir then
      pendingdir, printdir = nil, false
    end
  end
  -- MAKEFLAGS for the makes below, and $(MAKEFLAGS) here
  if not embedded then
    local jobs = opt.j or 1
    local function flagsvalue(info)
      return M.flagsvalue(opt, vars, cmdline, opt.j == 1 and 1 or jobs, info)
    end
    M.flags = flagsvalue
    M.initialflags(vars, cmdline, cmdnames, opt, flagsvalue)
    -- a makefile that sets MAKEFLAGS sets those options for this make too; the value becomes GNU's form again
    local fixed = {k = opt.k, s = opt.s, w = opt.w}
    function M.reflags(r)
      local o2 = M.reparse(opt, fixed, expand(r.v), stop)
      if o2.I[1] then
        for _, d in ipairs(o2.I) do opt.I[#opt.I + 1] = d end
        dirs = M.includedirs(opt)
        simple(".INCLUDE_DIRS", join(dirs), "default")
      end
      if o2.j and not opt.j then
        jobs, opt.j = o2.j, o2.j
        setupJobs()
      end
      if o2.trace then opt.trace = true end
      if o2.shuffle then opt.shuffle = o2.shuffle end
      if o2.warn then opt.warn = true end
      if o2.l then opt.l = o2.l end
      dry, silentall, keep, ignoreall, always = opt.n, opt.s, opt.k, opt.i, opt.B
      refreshDirectory()
      if opt.output then sync = M.output(sync, S, opt, who, cwd, printdir, env0) end
      local v, vl = flagsvalue(auth)
      vars.MAKEFLAGS = {f = "r", v = v, o = r.o, x = true, at = r.at}
      vars.MFLAGS = {f = "s", v = vl, o = "default"} end
  end
  local owned
  onrestart = function()
    if sync then sync.close() end
    if owned then premove(S, owned) end
    if opt.jobpipe and opt.jobpipe.inherited then jobserver.show(opt.jobpipe) end
  end
  function setupJobs()
    local function warn(msg) errw(who .. ": " .. msg .. "\n") end
    M.gate, owned = jobserver.setup(S, E, opt, env0, warn)
    auth = M.gate and M.gate.auth
    vars.MAKEFLAGS.v, vars.MFLAGS.v = M.flags(auth)
  end

  if not embedded then
    refreshDirectory()
    if opt.output then sync = M.output(sync, S, opt, who, cwd, printdir, env0) end
    setupJobs()
    local function leave() if pendingdir then pendingdir = nil else out(who .. ": Leaving directory '" .. cwd .. "'\n") end end
    local function cleanup()
      if owned then premove(S, owned) end
      M.removeStdin(S, opt)
      if sync then sync.close() sync = nil
      elseif printdir then leave() end
    end
    M.wrap(m, who, cleanup, errw, failed_, QUESTION)
  end
  return m end
return M

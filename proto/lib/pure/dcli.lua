-- SPDX-License-Identifier: MIT
-- the runtime of `cli(args) { … }` (spec/16 §6.5): GNU-style parsing of a script's arguments. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dcli")). The block (lib/dsh/cli.lua) gives the declarations;
-- run gives a record (class Options) with a field per declaration, or ends the script: -h/--help prints the help and
-- exits 0, --version (when declared) the version; a bad command line prints the error and the usage to stderr and
-- exits 2. No abbreviated long options; "did you mean" for an unknown one.
local type, getmetatable, concat, sub, find, match = type, getmetatable, table.concat, string.sub, string.find, string.match
return function(M)
  local fail, str, kind = M.fail, M.str, M.kind
  local WIDTH = 80
  -- the edit distance of two names (for "did you mean")
  local function dist(a, b)
    local prev = {} for j = 0, #b do prev[j] = j end
    for i = 1, #a do local cur = {[0] = i}
      for j = 1, #b do cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (sub(a, i, i) == sub(b, j, j) and 0 or 1)) end prev = cur end
    return prev[#b] end
  local function progname(spec) if spec.usage then local w = match(spec.usage, "^%S+") if w then return w end end
    local ok, f = pcall(M.hostscript) return ok and type(f) == "table" and f.name or "script" end
  local function posname(d) return d.meta .. (d.many and "..." or d.opt and "?" or "") end
  local function usage(spec)
    if spec.usage then return "Usage: " .. spec.usage end
    local t = {"Usage: " .. progname(spec)} if #spec.opts > 0 then t[#t + 1] = "[options]" else t[#t + 1] = "[-h]" end
    for _, d in ipairs(spec.pos) do t[#t + 1] = d.opt and "[" .. d.meta .. "]" or d.meta .. (d.many and "..." or "") end
    if spec.tasks then t[#t + 1] = "[TASK...]" end
    return concat(t, " ") end
  -- text wrapped to the width, the lines after the first indented by ind
  local function wrap(text, ind, first)
    local out, line = {}, "" local room = WIDTH - first
    for w in text:gmatch("%S+") do
      if line ~= "" and #line + 1 + #w > room then out[#out + 1] = line line, room = w, WIDTH - ind
      else line = line == "" and w or line .. " " .. w end end
    out[#out + 1] = line
    return concat(out, "\n" .. (" "):rep(ind)) end
  local function optname(d) return d.l and "--" .. d.l or d.s and "-" .. d.s or d.meta end
  -- a computed default (${ … }) runs when it is used, and must fit the type as a literal one does at compile time
  -- a file option or argument is a File (spec/16 §6.5); its default may be text or a File
  local function asfile(v) if v == nil then return nil end return M.ext("dfile").make(v) end
  local function isfile(v) local e = M.EXT.dfile return e ~= nil and getmetatable(v) == e.FILE end
  local function filedefault(d, v)
    local ok, f = pcall(asfile, v)
    if ok then return f end
    if type(f) ~= "string" or not d.line then error(f, 0) end
    M.failat(d.line, "cli: the default of " .. optname(d) .. ": " .. M.errval(f).v.message)
  end
  local function default(d)
    if not d.lazy then if d.t == "file" then return filedefault(d, d.def) end return d.def end
    local v, t, ok = d.def(), d.t
    if v == nil then ok = t ~= "bool"
    elseif t == "int" then ok = M.isint(v) and (not d.lo or (v >= d.lo and v <= d.hi))
    elseif t == "number" then ok = M.isnum(v)
    elseif t == "bool" then ok = type(v) == "boolean"
    elseif t == "choice" then ok = false for _, x in ipairs(d.ch) do if x == v then ok = true end end
    elseif t == "file" then ok = type(v) == "string" and v ~= "" or isfile(v)
    else ok = type(v) == "string" end
    if not ok then
      local msg = "cli: the default of " .. optname(d) .. " is " .. (v == nil and "null" or kind(v) .. " (" .. str(v) .. ")") .. ", not " ..
      (t == "int" and (d.lo and "an Int from " .. d.lo .. " to " .. d.hi or "an Int") or t == "number" and "a number" or t == "bool" and "true or false" or
       t == "choice" and "one of " .. concat(d.ch, ", ") or t == "file" and "a File or a path" or "a String")
      if d.line then M.failat(d.line, msg) end
      fail(msg)
    end
    if t == "file" then return filedefault(d, v) end
    return v end
  local function shown(v) if type(v) == "boolean" then return tostring(v) end return str(v) end
  local function extra(d)
    local t = {}
    if d.t == "int" and d.lo then t[#t + 1] = d.lo .. " to " .. d.hi end
    if d.t == "choice" then t[#t + 1] = "one of " .. concat(d.ch, ", ") end
    -- a computed default is not run for the help: it may make files, read the environment or fail
    if d.hasdef and d.lazy then t[#t + 1] = "default: computed"
    elseif d.hasdef then local v = default(d) if v ~= nil and not (d.t == "bool" and v == false) then t[#t + 1] = "default: " .. shown(v) end end
    if #t == 0 then return "" end return "(" .. concat(t, "; ") .. ")" end
  local function help(spec)
    local rows = {}
    local function row(left, d) local h = d.help or "" local x = extra(d) if x ~= "" then h = h == "" and x or h .. " " .. x end rows[#rows + 1] = {left, h} end
    local o = {usage(spec)}
    if spec.about then o[#o + 1] = "" o[#o + 1] = wrap(spec.about, 0, 0) end
    local posrows, optrows
    if #spec.pos > 0 then for _, d in ipairs(spec.pos) do row(posname(d), d) end posrows = rows rows = {} end
    for _, d in ipairs(spec.opts) do
      local l = (d.s and "-" .. d.s or "  ") .. (d.s and d.l and ", " or "  ") .. (d.l and "--" .. (d.neg and "[no-]" or "") .. d.l or "")
      if d.meta then l = l .. " " .. d.meta end row(l, d) end
    local hshort = true for _, d in ipairs(spec.opts) do if d.s == "h" then hshort = false end end
    row(hshort and "-h, --help" or "    --help", {help = "show this help and exit"})
    if spec.version then row("    --version", {help = "show the version and exit"}) end
    optrows = rows
    local w = 0 for _, r in ipairs(optrows) do w = math.max(w, #r[1]) end for _, r in ipairs(posrows or {}) do w = math.max(w, #r[1]) end
    w = math.min(w, 28) + 4
    local function block(title, rs) o[#o + 1] = "" o[#o + 1] = title
      for _, r in ipairs(rs) do local left = "  " .. r[1]
        if r[2] == "" then o[#o + 1] = left
        elseif #left + 2 > w then o[#o + 1] = left o[#o + 1] = (" "):rep(w) .. wrap(r[2], w, w)
        else o[#o + 1] = left .. (" "):rep(w - #left) .. wrap(r[2], w, w) end end end
    if posrows then block("Arguments:", posrows) end
    block("Options:", optrows)
    return concat(o, "\n") .. "\n" end
  -- a value of a type from its text, or nil and why
  local function convert(d, v)
    local t = d.t
    if t == "int" then
      local n = find(v, "^[+-]?%d+$") and tonumber(v)
      if not M.isint(n) then
        return nil, "'" .. v .. "' is not an integer" .. (n and " in dialectsh's 64 bits" or "")
      end
      if d.lo and (n < d.lo or n > d.hi) then return nil, v .. " is outside " .. d.lo .. " to " .. d.hi end return n
    elseif t == "number" then local n = M.parse(v) if not n then return nil, "'" .. v .. "' is not a number" end return n
    elseif t == "choice" then for _, x in ipairs(d.ch) do if x == v then return v end end return nil, "'" .. v .. "' is not one of " .. concat(d.ch, ", ")
    elseif t == "file" then
      if v == "" then return nil, "an empty file name" end
      if find(v, "\0", 1, true) then return nil, "a file name with a NUL byte" end
      local ok, f = pcall(asfile, v)
      if ok then return f end
      if type(f) ~= "string" then error(f, 0) end
      return nil, M.errval(f).v.message end
    return v end
  -- prefix: a task script's top-level cli; the options end at the first other word or --, which with the words after
  -- it are returned for the task runner
  -- a task script's --help: the options' help is printed here, and this word tells the task runner to list the
  -- tasks after it (a NUL byte: no command-line word holds one)
  local function helptasks()
    local l = M.newlist()
    l.n, l[1] = 1, "\0help"
    return l
  end
  local function run(spec, argv, print, eprint, exit, prefix)
    if not M.islist(argv) then fail("cli(args) takes a list of strings (the script's args), not " .. kind(argv)) end
    if prefix and #spec.pos > 0 then
      fail("cli: in a task script the top-level cli(args) takes options only; the task names come after them (positional arguments go in a cli(args) inside a task)")
    end
    local name = progname(spec)
    local function bad(msg)
      eprint(name .. ": " .. msg .. "\n" .. usage(spec) .. "\nTry '" .. name .. " --help' for more.") exit(2) error("cli: exit did not end the script", 0)
    end
    local byshort, bylong = {}, {}
    for _, d in ipairs(spec.opts) do if d.s then byshort[d.s] = d end if d.l then bylong[d.l] = d if d.neg then bylong["no-" .. d.l] = d end end end
    local vals, seen = {}, {}
    for _, d in ipairs(spec.opts) do
      if d.t == "count" then vals[d.f] = 0 elseif d.t == "list" then vals[d.f] = M.newlist()
      elseif d.t == "bool" and not d.hasdef then vals[d.f] = false end end
    local given = {}
    local function set(d, v, as)
      given[d.f] = true
      if d.t == "count" then vals[d.f] = vals[d.f] + 1 return end
      if d.t == "bool" then vals[d.f] = v return end
      local x, why = convert(d, v) if x == nil then bad("option " .. as .. ": " .. why) end
      if d.t == "list" then local l = vals[d.f] l.n = l.n + 1 l[l.n] = x return end
      if seen[d.f] then bad("option " .. as .. " is given twice") end
      seen[d.f] = true vals[d.f] = x end
    local function suggest(n)
      local best, bd
      -- an abbreviation (no option is taken by a prefix) counts as close
      for l in pairs(bylong) do local k = sub(l, 1, #n) == n and 1 or dist(n, l) if not bd or k < bd or (k == bd and l < best) then best, bd = l, k end end
      if best and bd <= math.max(2, #n // 3) then return "; did you mean '--" .. best .. "'?" end return "" end
    local pos, rest = {}, nil
    local i, n = 1, argv.n
    local only = false
    while i <= n do local a = argv[i]
      if type(a) ~= "string" then a = str(a) end
      if prefix and (a == "--" or a == "-" or sub(a, 1, 1) ~= "-" or a == "--tasks" and not bylong.tasks) then
        rest = M.newlist() for j = i, n do rest.n = rest.n + 1 rest[rest.n] = argv[j] end break end
      if only or a == "-" or sub(a, 1, 1) ~= "-" then pos[#pos + 1] = a
      elseif a == "--" then only = true
      elseif sub(a, 1, 2) == "--" then
        local nm, v = match(a, "^%-%-([^=]+)=(.*)$") nm = nm or sub(a, 3)
        if (nm == "help" or nm == "version" and spec.version) and v then bad("option --" .. nm .. " takes no value") end
        if nm == "help" and prefix then print(help(spec)) rest = helptasks() break end
        if nm == "help" then print(help(spec)) exit(0) return end
        if nm == "version" and spec.version then print(name .. " " .. spec.version .. "\n") exit(0) return end
        local d = bylong[nm]
        if not d then bad("unknown option '--" .. nm .. "'" .. suggest(nm)) end
        if d.t == "bool" or d.t == "count" then if v then bad("option --" .. nm .. " takes no value") end set(d, not (d.neg and nm ~= d.l), a)
      else
        if not v then
          i = i + 1
          if i > n then
            bad("option --" .. nm .. " needs a value (" .. d.meta .. ")")
          end v = argv[i]
          if type(v) ~= "string" then
            v = str(v)
          end
        end
          set(d, v, "--" .. nm) end
      else
        -- -abc: flags together; -j4 or -j 4: a value
        local k = 2
        while k <= #a do local c = sub(a, k, k)
          if c == "h" and not byshort.h and prefix then print(help(spec)) rest = helptasks() break end
          if c == "h" and not byshort.h then print(help(spec)) exit(0) return end
          local d = byshort[c]
          if not d then
            bad("unknown option '-" .. c .. "'" .. (#a > 2 and k == 2 and find(a, "^%-%a%a+") and bylong[sub(a,
                2)] and "; a long option has two dashes: --" .. sub(a, 2) or ""))
          end
          if d.t == "bool" or d.t == "count" then set(d, true, "-" .. c) k = k + 1
          else local v = sub(a, k + 1)
            if v == "" then
              i = i + 1
              if i > n then
                bad("option -" .. c .. " needs a value (" .. d.meta .. ")")
              end v = argv[i]
              if type(v) ~= "string" then
                v = str(v)
              end
            end
            set(d, v, "-" .. c) break end end end
      if rest then break end
      i = i + 1 end
    -- the defaults of the options not given
    for _, d in ipairs(spec.opts) do if d.hasdef and not given[d.f] then vals[d.f] = default(d) end end
    -- positionals: the required ones first, then the optional ones in order, the rest to NAME...
    local need, many = 0, nil
    for _, d in ipairs(spec.pos) do if d.many then many = d need = need + 1 elseif not d.opt then need = need + 1 end end
    if #pos < need then local k, missing = 0, nil
      for _, d in ipairs(spec.pos) do if not d.opt then k = k + 1 if k > #pos and not missing then missing = d end end end
      bad("missing " .. posname(missing)) end
    local spare = #pos - need
    local take = {}
    for j, d in ipairs(spec.pos) do
      if d.opt then
        if spare > 0 then
          take[j] = 1 spare = spare - 1
        else
          take[j] = 0
        end
      elseif not d.many then
        take[j] = 1
      end
    end
    if many then for j, d in ipairs(spec.pos) do if d == many then take[j] = 1 + spare end end spare = 0 end
    if spare > 0 then bad("unexpected argument '" .. pos[#pos - spare + 1] .. "'") end
    local at = 1
    for j, d in ipairs(spec.pos) do
      local function one(v) local x, why = convert(d, v) if x == nil then bad(d.meta .. ": " .. why) end return x end
      if d.many then local l = M.newlist() for _ = 1, take[j] do l.n = l.n + 1 l[l.n] = one(pos[at]) at = at + 1 end vals[d.f] = l
      elseif take[j] == 1 then vals[d.f] = one(pos[at]) at = at + 1
      elseif d.hasdef then vals[d.f] = default(d) end end
    -- the record: fields in the order of the declarations
    local keys = {} for _, d in ipairs(spec.opts) do keys[#keys + 1] = d.f end for _, d in ipairs(spec.pos) do keys[#keys + 1] = d.f end
    local vs = {} for k, f in ipairs(keys) do vs[k] = vals[f] end
    return M.D.rec("Options", "cli", "", keys, table.unpack(vs, 1, #keys)), prefix and (rest or M.newlist()) or nil end
  return {run = run, help = help}
end

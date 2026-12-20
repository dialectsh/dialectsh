-- SPDX-License-Identifier: MIT
-- rt/vtools.lua: nu built-ins that are classic tools (mkdir, rm, cp, mv, touch, mktemp, whoami) as thin wrappers
-- over the embedded utilities (toybox, in-process): nu's signature, nu's errors and return value, the utility's
-- work. kill, uname and hash md5/sha256 are small enough to be native. A flag a wrapper does not list is refused when the
-- script is compiled (nu/gen: "unsupported: flag ..."). MIT
local N = R.need("value")
local C = N.C
local NULL, throw, fail, rec, rset = N.NULL, N.throw, N.fail, N.rec, N.rset
local concat = table.concat

local function def(name, o, fn) o.name = name o.fn = fn o.ins = o.ins or "none" o.pos = o.pos or {} C[name] = o end

-- an embedded utility, run directly: never resolved as a command name (a shell builtin of that name, `cd`, is never
-- what runs), in this strand's descriptor table with its output and errors captured in spool files (no pipe to
-- fill). It goes through R.exec as a forced applet, so the policy sees it as {kind="exec", cmd="applet", argv}.
-- status, stdout, stderr
local function readall(fd)
  local t = {}
  vp.seek(fd, 0)
  while true do local d = vp.read(fd, 65536) if not d or d == "" then break end t[#t + 1] = d end
  vp.close(fd)
  return concat(t)
end
local function applet(S, argv)
  if not vp.isapplet(argv[1]) then throw("unsupported: "..argv[1].." (this build has no embedded "..argv[1]..")") end
  local dir = os.getenv("TMPDIR") or "/tmp"
  local w1, r1, no1 = R.tmpfds(dir)
  if not w1 then throw(argv[1]..": cannot capture its output: "..tostring(r1)) end
  local w2, r2 = R.tmpfds(dir)
  if not w2 then vp.close(w1) vp.close(r1) throw(argv[1]..": cannot capture its output: "..tostring(r2)) end
  local st
  local ok, e = pcall(R.with, S, {{1, ">&", tostring(w1)}, {2, ">&", tostring(w2)}}, function(S2) st = R.exec(S2, argv, nil, true, {"applet"}) end)
  vp.close(w1) vp.close(w2)
  local out, err = readall(r1), readall(r2)
  if not ok then error(e, 0) end
  return st or 1, out, err
end
-- run it; a failure is nu's generic error with the utility's message (without its "name: ")
local function run(S, argv)
  local st, out, err = applet(S, argv)
  if st ~= 0 then
    local m = err:match("^[^\n]*"):gsub("^"..argv[1]..": ", "")
    if m == "" then m = argv[1].." failed with status "..st end
    fail("nu::shell::error", m, m)
  end
  return out
end

-- paths ----------------------------------------------------------------------------------------------------------------
local function cwd(S) return S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd() end
local function abs(S, p) if p:sub(1, 1) == "/" then return p end local c = cwd(S) return (c == "/" and "" or c).."/"..p:gsub("^%./", "") end
local function exists(p) return vp.stat(p, true) ~= nil end
local function isglob(v) return type(v) == "table" and v.t == "glob" end
local function home(S) local h = S.vars.HOME return h and h.v or vp.homedir() or "~" end
-- a bare word's leading ~ (nu expands it for bare words only)
local function tilde(S, p)
  if p == "~" then return home(S) end
  if p:sub(1, 2) == "~/" then return home(S)..p:sub(2) end
  return p
end
local function argpath(S, v, who)
  if isglob(v) then return tilde(S, v.p) end
  if type(v) ~= "string" then N.noconv(v, "string") end
  return v
end
-- the arguments as paths: a bare word with pattern characters expands (hidden names only when named); nomatch(pat)
-- says what an empty expansion is. Each entry: {p=path, given=what was written}
local function expand(S, args, nomatch)
  local o = {}
  for _, v in ipairs(args) do
    local p = argpath(S, v)
    if isglob(v) and p:find("[%*%?%[]") then
      if p:find("**", 1, true) then throw("unsupported: the recursive glob ** in '"..p.."'") end
      local g = vp.glob(p)
      if #g == 0 then nomatch(p) end
      for _, x in ipairs(g) do
        local b = x:match("[^/]*$")
        if b ~= "." and b ~= ".." then o[#o + 1] = {p=x, given=p} end
      end
    else o[#o + 1] = {p=p, given=p} end
  end
  return o
end
local function notfound(S, p)
  fail("nu::shell::io::not_found", "Not found", "Not found", "'"..abs(S, p).."' does not exist")
end
local function missing(what) fail("nu::shell::missing_parameter", "Missing parameter: "..what..".", "missing parameter: "..what) end
local function paths(list) local o = {} for i, x in ipairs(list) do o[i] = x.p end return o end
local function push(argv, list) argv[#argv + 1] = "--" for _, p in ipairs(list) do argv[#argv + 1] = p end return argv end

-- mkdir: parents always (-p); --fail-if-exists refuses a path that is there --------------------------------------------
def("mkdir", {rest="glob", flags={["fail-if-exists"]={}}, out="none"}, function(S, inp, a, f)
  if #a == 0 then missing("requires directory paths") end
  local ps = {}
  for i, v in ipairs(a) do ps[i] = argpath(S, v) end
  if f["fail-if-exists"] then
    for _, p in ipairs(ps) do if exists(p) then local m = abs(S, p)..": File exists" fail("nu::shell::error", m, m) end end
  end
  run(S, push({"mkdir", "-p"}, ps))
  return NULL
end)

-- rm: -r, -f, -p (permanent: there is no trash here, so always). An empty directory goes without -r, as in nu ------
def("rm", {rest="glob", flags={recursive={short="r"}, force={short="f"}, permanent={short="p"}}, out="none"}, function(S, inp, a, f)
  if #a == 0 then missing("requires file paths") end
  local function nomatch(p) if not f.force then fail("nu::shell::error", "File(s) not found", "File(s) not found") end end
  local list = expand(S, a, nomatch)
  local keep, bad, dirs = {}, nil, false
  for _, x in ipairs(list) do
    local st = vp.stat(x.p, true)
    if not st then
      if not f.force and not bad then
        if x.given:find("[%*%?%[]") then bad = function() nomatch(x.given) end else bad = function() notfound(S, x.p) end end
      end
    else
      if st.type == "d" and not f.recursive then
        local n = 0
        for _, e in ipairs(vp.readdir(x.p) or {}) do if e ~= "." and e ~= ".." then n = n + 1 end end
        if n > 0 then fail("nu::shell::error", "Cannot remove "..abs(S, x.p)..". try --recursive", "cannot remove non-empty directory") end
        dirs = true
      end
      keep[#keep + 1] = x.p
    end
  end
  if #keep > 0 then run(S, push({"rm", "-f", (f.recursive or dirs) and "-r" or nil}, keep)) end
  if bad then bad() end
  return NULL
end)

-- cp and mv: sources (patterns expand) and a destination; several sources need a directory -----------------------------
local function srcdest(S, a, who, f)
  if #a == 0 then fail("nu::shell::error", "Missing file operand", "Missing file operand", "Please provide source and destination paths") end
  local dest = argpath(S, a[#a])
  local srcs = {}
  for i = 1, #a - 1 do srcs[i] = a[i] end
  local list = expand(S, srcs, function(p) fail("nu::shell::io::file_not_found", "File not found", "File not found", "'"..p.."' does not exist") end)
  if #a == 1 then
    local m = "Missing destination path operand after "..(who == "mv" and abs(S, dest) or dest)
    fail("nu::shell::error", "Missing destination path", m)
  end
  for _, x in ipairs(list) do
    local st = vp.stat(x.p, true)
    if not st then notfound(S, x.p) end
    if who == "cp" and st.type == "d" and not f.recursive then
      fail("nu::shell::error", "could_not_copy_directory", "resolves to a directory (not copied)", 'Directories must be copied using "--recursive"')
    end
  end
  if #list > 1 then
    local st = vp.stat(dest)
    if not st or st.type ~= "d" then
      fail("nu::shell::error", who.."-error-"..(who == "cp" and "target-not-directory" or "not-directory"),
          who.."-error-"..(who == "cp" and "target-not-directory" or "not-directory"))
    end
  end
  local ps = paths(list)
  ps[#ps + 1] = dest
  return ps
end
-- (a tree keeps its symbolic links, a link named as a source is followed, as in nu; -p is nu's progress bar, not
-- shown here)
def("cp", {rest="glob", flags={recursive={short="r"}, ["no-clobber"]={short="n"}, update={short="u"}, force={short="f"}, progress={short="p"}},
    out="none"}, function(S, inp, a, f)
  local ps = srcdest(S, a, "cp", f)
  local argv = {"cp"}
  if f.recursive then argv[#argv + 1] = "-r" end
  if f["no-clobber"] then argv[#argv + 1] = "-n" end
  if f.update then argv[#argv + 1] = "-u" end
  if f.force then argv[#argv + 1] = "-f" end
  run(S, push(argv, ps))
  return NULL
end)
def("mv", {rest="glob", flags={force={short="f"}, ["no-clobber"]={short="n"}}, out="none"}, function(S, inp, a, f)
  local ps = srcdest(S, a, "mv", f)
  local argv = {"mv"}
  if f["no-clobber"] then argv[#argv + 1] = "-n" else argv[#argv + 1] = "-f" end
  run(S, push(argv, ps))
  return NULL
end)

-- touch: -a, -m, -c, -s, -r FILE, -t DATETIME, -d DATE (only the forms the utility reads as nu does: an ISO date,
-- a date and a time with T, or with a space and no seconds, in local time unless a zone is given; or @seconds. nu
-- reads "YYYY-MM-DD HH:MM:SS" as UTC, the utility as local time: refused) ----------------------------------------------
local ISODATE = {"^%d%d%d%d%-%d%d%-%d%d$", "^%d%d%d%d%-%d%d%-%d%d[T ]%d%d:%d%d$", "^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d$",
  "^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d+$", "^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$",
  "^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d[+-]%d%d:%d%d$", "^@%d+$"}
def("touch", {rest="glob", flags={access={short="a"}, modified={short="m"}, ["no-create"]={short="c"}, ["no-deref"]={short="s"},
    reference={short="r", val="any"}, timestamp={short="t", val="any"}, date={short="d", val="any"}}, out="none"}, function(S, inp, a, f)
  if #a == 0 then missing("requires file paths") end
  local list = expand(S, a, function(p)
    fail("nu::shell::error", "No matches found for glob "..p, "No matches found for glob", "Use quotes if you want to create a file named "..p)
  end)
  local argv = {"touch"}
  if f.access then argv[#argv + 1] = "-a" end
  if f.modified then argv[#argv + 1] = "-m" end
  if f["no-create"] then argv[#argv + 1] = "-c" end
  if f["no-deref"] then argv[#argv + 1] = "-h" end
  local n = (f.reference ~= nil and 1 or 0) + (f.timestamp ~= nil and 1 or 0) + (f.date ~= nil and 1 or 0)
  if n > 1 then throw("unsupported: touch with more than one of --reference, --timestamp and --date") end
  if f.reference ~= nil then
    local r = argpath(S, f.reference)
    if not vp.stat(r) then notfound(S, r) end
    argv[#argv + 1] = "-r" argv[#argv + 1] = r
  elseif f.timestamp ~= nil then
    local d = f.timestamp
    if type(d) ~= "table" or d.t ~= "date" then N.noconv(d, "datetime") end
    argv[#argv + 1] = "-d" argv[#argv + 1] = string.format("@%d.%09d", d.s, d.ns or 0)
  elseif f.date ~= nil then
    local d = f.date
    if type(d) ~= "string" then N.noconv(d, "string") end
    local okd = false
    for _, pat in ipairs(ISODATE) do if d:find(pat) then okd = true end end
    if not okd then throw("unsupported: touch --date '"..d.."' (only YYYY-MM-DD[THH:MM[:SS[.frac]]] with an optional zone, YYYY-MM-DD HH:MM and @seconds)") end
    -- (the utility reads a time without seconds only after a space)
    if d:find("T%d%d:%d%d$") then d = d:gsub("T", " ") end
    argv[#argv + 1] = "-d" argv[#argv + 1] = d
  end
  run(S, push(argv, paths(list)))
  return NULL
end)

-- mktemp: the path it made, absolute; --dry makes none -----------------------------------------------------------------
def("mktemp", {pos={"any"}, flags={["tmpdir-path"]={short="p", val="any"}, tmpdir={short="t"}, directory={short="d"}, dry={}}, out="value"}, function(S,
    inp, a, f)
  local t = a[1]
  if t ~= nil and t ~= NULL then
    if type(t) ~= "string" then N.noconv(t, "string") end
    if t:find("/", 1, true) then local m = "invalid template, '"..t.."', contains directory separator" fail("nu::shell::error", m, m) end
    if not t:find("XXX", 1, true) then local m = "too few X's in template '"..t.."'" fail("nu::shell::error", m, m) end
    if not t:find("XXX$") then throw("unsupported: mktemp template '"..t.."' with text after its X's") end
  else t = nil end
  local argv = {"mktemp"}
  if f.directory then argv[#argv + 1] = "-d" end
  if f.dry then argv[#argv + 1] = "-u" end
  if f["tmpdir-path"] ~= nil then argv[#argv + 1] = "-p" argv[#argv + 1] = argpath(S, f["tmpdir-path"])
  elseif f.tmpdir then argv[#argv + 1] = "-t" end
  if t then argv[#argv + 1] = "--" argv[#argv + 1] = t end
  local p = run(S, argv):gsub("\n$", "")
  return abs(S, p)
end)

def("whoami", {out="value"}, function(S) return (run(S, {"whoami"}):gsub("\n$", "")) end)

-- kill: a signal to each process (kill(2); a strand id reaches the strand) ---------------------------------------------
def("kill", {rest="any", flags={force={short="f"}, quiet={short="q"}, signal={short="s", val="any"}}, out="value"}, function(S, inp, a, f)
  if #a == 0 then missing("pid") end
  if f.force and f.signal ~= nil then fail("nu::shell::incompatible_parameters", "Incompatible parameters.", "force") end
  local sig = f.force and 9 or 15
  if f.signal ~= nil then
    if math.type(f.signal) ~= "integer" then N.noconv(f.signal, "int") end
    sig = f.signal
  end
  for _, pid in ipairs(a) do
    if math.type(pid) ~= "integer" then N.noconv(pid, "int") end
    local ok, e = vp.kill(pid, sig)
    if not ok and not f.quiet then
      fail("nu::shell::error", "process didn't terminate successfully", "kill: sending signal to "..pid.." failed: "..tostring(e))
    end
  end
  return NULL
end)

-- uname: a record, from the kernel's own files ------------------------------------------------------------------------
local function kfile(n)
  local fd = vp.open("/proc/sys/kernel/"..n, "r")
  if not fd then return nil end
  local s = vp.read(fd, 4096) or ""
  vp.close(fd)
  return (s:gsub("\n$", ""))
end
def("uname", {out="value"}, function(S)
  local os_ = kfile("ostype") or "Linux"
  local machine = kfile("arch")
  if not machine then machine = run(S, {"uname", "-m"}):gsub("\n$", "") end
  local r = rec()
  rset(r, "kernel-name", os_)
  rset(r, "nodename", kfile("hostname") or "")
  rset(r, "kernel-release", kfile("osrelease") or "")
  rset(r, "kernel-version", kfile("version") or "")
  rset(r, "machine", machine)
  rset(r, "operating-system", os_)
  return r
end)

-- hash md5, hash sha256: a string or binary, or a list of strings or of binaries item by item (mbedtls' digests)
local dhash
local function hashcmd(alg)
  def("hash "..alg, {ins="stream", flags={binary={short="b"}}, out="value"}, function(S, inp, a, f)
    dhash = dhash or require("dhash")
    local function one(v)
      if type(v) == "table" and v.t == "bin" then v = v.s
      elseif type(v) ~= "string" then N.badinput(v, "string or binary") end
      local h = dhash.digest(alg, v)
      if f.binary then return N.bin(h) end
      return (h:gsub(".", function(c) return string.format("%02x", c:byte()) end))
    end
    if type(inp) == "table" and inp.t == "stream" then return N.map(inp, one) end
    if type(inp) == "table" and inp.t == "list" then
      local o, kind = N.list(), nil
      for i = 1, #inp do
        local k = type(inp[i]) == "string" and "s" or (type(inp[i]) == "table" and inp[i].t == "bin" and "b") or "x"
        if kind and k ~= kind then N.badinput(inp, "string or binary") end
        kind = k
        o[i] = one(inp[i])
      end
      return o
    end
    return one(inp)
  end)
end
hashcmd("md5")
hashcmd("sha256")

return C

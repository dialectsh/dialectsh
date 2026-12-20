-- SPDX-License-Identifier: MIT
-- File (spec/16 §3): path text with IO methods, Kotlin's java.io.File and kotlin.io.path. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dfile")), in the script's own state at level 3, where a File
-- crosses the bridge as a tagged string ({F = path}). The path methods are text work done here; every effect goes to
-- M.hostfs(op, …) (lib/rt/dsh_file.lua; at level 3 through the bridge), which answers plain values or nil, why,
-- message, errno: the IOFailure record is made here, so a catch sees it at both levels the same.
local type, select, getmetatable, setmetatable, pcall, error, concat, pack, unpack = type, select, getmetatable, setmetatable, pcall, error,
    table.concat, table.pack, table.unpack
return function(M)
  local fail, kind, str, isint, put, newlist, newmap = M.fail, M.kind, M.str, M.isint, M.put, M.newlist, M.newmap
  local FILE, WRITER = {__name = "File"}, {__name = "file writer"}
  local function isf(x) return getmetatable(x) == FILE end
  local function new(p)
    if isf(p) then return p end
    if type(p) ~= "string" then fail("File takes a path (a string or a File), not " .. kind(p)) end
    if p == "" then fail("File(\"\"): a path cannot be empty; the current directory is File(\".\")") end
    if p:find("\0", 1, true) then fail("File: a path cannot hold a NUL byte") end
    return setmetatable({p = p}, FILE) end
  -- a path the script gives (File(p), a method's path argument): a leading '~' is not expanded here, as it is not in
  -- Kotlin or Python, so File("~/x") would quietly name a directory called "~"; it is refused naming the home directory
  local function make(p)
    if type(p) == "string" and p:byte(1) == 126 then
      local rest = p:match("^~/+(.+)$")
      fail("File(\"" .. p .. "\"): '~' is not expanded in a path (this would name \"" .. (p:match("^[^/]*")) .. "\" in the current directory); write "
        .. (rest and "File(env.HOME) / \"" .. rest .. "\"" or "File(env.HOME)") .. " (for a name that starts with '~': File(\"./" .. p .. "\"))") end
    return new(p) end
  -- IOFailure (spec/16 §1): an Error with kind "io", why, errno, path; raised at the script's line
  local function iofail(why, msg, errno, path)
    local _, e = pcall(fail, msg)
    if type(e) ~= "string" then error(e, 0) end
    local r = M.errval(e, "io") r.cls = "IOFailure" put(r, "why", why or "other") put(r, "errno", errno) put(r, "path", path)
    error(setmetatable({value = r}, M.THROWN), 0) end
  -- bad compressed data in a file: a ParseFailure (format zstd or gzip) with path set, as in memory and as the document
  -- readers'
  local function badfail(format, msg, path)
    local ok, e = pcall(M.pfail, format, msg)
    if not ok and type(e) == "table" and getmetatable(e) == M.THROWN then put(e.value, "path", path) end
    error(e, 0) end
  -- an effect: its results, or the IOFailure it says
  local function fx(path, op, ...)
    local r = pack(M.hostfs(op, ...))
    if r[1] == nil and r[2] == "baddata" then badfail(r[4], r[3], path) end
    -- a write into a directory that is not there names it and mkdirs(), as copyTo does
    if r[1] == nil and r[2] == "missing" and (op == "write" or op == "wopen") then
      local dir = (path:gsub("/+$", "")):match("^(.+)/[^/]*$") or (path:sub(1, 1) == "/" and "/" or ".")
      if M.hostfs("test", dir, "dir") ~= true then
        iofail("missing", path .. ": the directory " .. dir .. " does not exist; make it first: File(\"" .. dir .. "\").mkdirs()", r[4], path)
      end
    end
    if r[1] == nil and r.n >= 2 then iofail(r[2], r[3], r[4], path) end
    return unpack(r, 1, r.n) end
  -- the arguments of a call: the positional ones, the options box (or an empty one), a trailing lambda
  local function args(name, npos, ...)
    local n = select("#", ...) local a = pack(...) local fn, box
    if n > 0 and type(a[n]) == "function" then fn = a[n] n = n - 1 end
    if n > 0 and getmetatable(a[n]) == M.NBOX then box = a[n] n = n - 1 end
    if n > npos then fail(name .. " takes " .. (npos == 0 and "no arguments" or npos == 1 and "one argument" or npos .. " arguments") .. ", not " .. n) end
    for i = n + 1, npos do a[i] = nil end
    return box or {}, fn, unpack(a, 1, npos) end
  local function nofn(name, fn) if fn then fail(name .. " takes no block") end end
  local function bool(v, what) if v ~= nil and type(v) ~= "boolean" then fail(what .. " is true or false, not " .. kind(v)) end return v end
  local function int(v, what, lo)
    if v ~= nil and (not isint(v) or (lo and v < lo)) then
      fail(what .. " is " .. (lo and "an integer, " .. lo .. " or more" or "an integer") .. ", not " .. str(v))
    end
    return v
  end
  local function text(v, what, need)
    if need and v == nil then
      fail(what .. " takes text, not null")
    end
    if v ~= nil and type(v) ~= "string" then
      fail(what .. " takes text, not " .. kind(v) .. (M.EXT.dbytes and getmetatable(v) == M.EXT.dbytes.BYTES and "; for bytes write writeBytes(b)" or ""))
    end
    return v
  end
  -- raw: a path below a File (resolve), where '~' is a name as with '/'
  local function pathof(x, what, raw)
    if isf(x) then
      return x.p
    end
    if type(x) == "string" then
      return (raw and new or make)(x).p
    end fail(what .. " takes a File or a path, not " .. kind(x))
  end
  -- a target that ends in '/' names a directory, never a file (as mv and cp read it): refused, whether the directory
  -- is there or not, so a copy or move never makes a file named like the directory
  local function target(t, what)
    if #t > 1 and t:sub(-1) == "/" then
      local d = t:gsub("/+$", "") if d == "" then d = "/" end
      if M.hostfs("test", t, "dir") == true then iofail("other", t .. ": is a directory; the target is a file path: File(\"" .. d .. "\") / f.name", 21, t) end
      iofail("notDirectory", what .. ": " .. t
          .. " ends in '/', so it names a directory, and there is none; make it first, then name the file in it: File(\"" .. d
          .. "\").mkdirs(), File(\"" .. d .. "\") / f.name", 20, t)
    end
    return t end
  -- path text -------------------------------------------------------------------------------------
  local function trimslash(p) local q = p:gsub("/+$", "") if q == "" and p:sub(1, 1) == "/" then return "/" end return q end
  local function nameof(p) p = trimslash(p) if p == "/" then return "" end return p:match("([^/]*)$") end
  local function parentof(p)
    p = trimslash(p)
    if p == "/" then
      return nil
    end
    local d = p:match("^(.*)/[^/]*$")
    if d == nil then
      return nil
    end
    if d == "" then
      return "/"
    end
    return trimslash(d)
  end
  local function comps(p) local o = {} for c in p:gmatch("[^/]+") do o[#o + 1] = c end return o, p:sub(1, 1) == "/" end
  local function normalize(p)
    local c, abs = comps(p) local o = {}
    for _, x in ipairs(c) do
      if x == ".." then if #o > 0 and o[#o] ~= ".." then o[#o] = nil elseif not abs then o[#o + 1] = ".." end
      elseif x ~= "." then o[#o + 1] = x end end
    local s = concat(o, "/") if abs then return "/" .. s end if s == "" then return "." end return s end
  local function join(a, b) if a:sub(-1) == "/" then return a .. b end return a .. "/" .. b end
  local function cwd() return fx(".", "cwd") end
  local function absolute(p) if p:sub(1, 1) == "/" then return normalize(p) end return normalize(join(cwd(), p)) end
  local function div(f, x)
    local b = isf(x) and x.p or type(x) == "string" and x or fail("'/' joins a File and a path (text or a File), not " .. kind(x))
    if b == "" then fail("'/' with an empty name") end
    if b:sub(1, 1) == "/" then
      fail("'/' with an absolute path on the right (" .. b .. ") would drop the left side; write File(\"" .. b .. "\"), or f.resolve(p) for Kotlin's rule")
    end
    return new(join(f.p, b)) end
  local m = {}
  local get = {path = function(f) return f.p end, name = function(f) return nameof(f.p) end,
    extension = function(f) local n = nameof(f.p) return n:match("%.([^.]*)$") or "" end,
    nameWithoutExtension = function(f) local n = nameof(f.p) return n:match("^(.*)%.[^.]*$") or n end,
    parent = function(f) local d = parentof(f.p) return d and new(d) or nil end,
    isAbsolute = function(f) return f.p:sub(1, 1) == "/" end}
  -- the facts are calls: f.size is f.size()
  local CALLS = {size = 1, exists = 1, isFile = 1, isDirectory = 1, isSymlink = 1, lastModified = 1, mode = 1, canRead = 1, canWrite = 1, realpath = 1,
      length = "size"}
  function m.resolve(f, x) local b = pathof(x, "resolve", true) if b:sub(1, 1) == "/" then return new(b) end return new(join(f.p, b)) end
  function m.resolveSibling(f, x)
    local b = pathof(x, "resolveSibling", true)
    if b:sub(1, 1) == "/" then
      return new(b)
    end
    local d = parentof(f.p)
    return new(d and join(d, b) or b)
  end
  function m.normalize(f) return new(normalize(f.p)) end
  function m.absolute(f) return new(absolute(f.p)) end
  -- realpath(): the file's absolute path with every symlink, '.' and '..' resolved; it must exist (a look event)
  function m.realpath(f, ...) args("realpath", 0, ...) return new(fx(f.p, "realpath", f.p)) end
  function m.relativeTo(f, base)
    local b = pathof(base, "relativeTo")
    local a, bb = normalize(f.p), normalize(b)
    if (a:sub(1, 1) == "/") ~= (bb:sub(1, 1) == "/") then
      fail("relativeTo: one path is absolute and the other is not (" .. f.p .. ", " .. b .. "); make both absolute: f.absolute().relativeTo(base.absolute())")
    end
    local ca, cb = comps(a), comps(bb) if a == "." then ca = {} end if bb == "." then cb = {} end
    local i = 1 while i <= #ca and i <= #cb and ca[i] == cb[i] do i = i + 1 end
    for k = i, #cb do if cb[k] == ".." then fail("relativeTo: the base " .. b .. " goes above where the path starts; make both absolute first") end end
    local o = {} for _ = i, #cb do o[#o + 1] = ".." end for k = i, #ca do o[#o + 1] = ca[k] end
    return new(#o == 0 and "." or concat(o, "/")) end
  function m.startsWith(f, x)
    local b = pathof(x, "startsWith")
    if (f.p:sub(1, 1) == "/") ~= (b:sub(1, 1) == "/") then return false end
    local ca, cb = comps(f.p), comps(b)
    if #cb > #ca then return false end
    for i = 1, #cb do if ca[i] ~= cb[i] then return false end end return true end
  -- reading ---------------------------------------------------------------------------------------
  local function readtext(f, name, ...) local o, fn = args(name, 0, ...) nofn(name, fn) return fx(f.p, "read", f.p, int(o.maxSize, "maxSize", 0)) end
  function m.readText(f, ...) return readtext(f, "readText", ...) end
  -- f.readJson() and the other document readers: readText, then the parser; a ParseFailure names the file (message
  -- "path: parseJson: line 3: …", and its path field), so three config files read in one script are told apart
  local function docread(f, name, parse, ...)
    local s = readtext(f, name, ...)
    local o = select("#", ...) > 0 and select(select("#", ...), ...) or nil if not (type(o) == "table" and getmetatable(o) == M.NBOX) then o = nil end
    local ok, e = pcall(M.SM[parse], s, o)
    if ok then return e end
    local v = type(e) == "table" and getmetatable(e) == M.THROWN and e.value
    if v and v.cls == "ParseFailure" then put(v, "message", f.p .. ": " .. tostring(v.v.message)) put(v, "path", f.p) end
    error(e, 0) end
  for r, p in pairs({readJson = "parseJson", readJsonLines = "parseJsonLines", readYaml = "parseYaml", readYamlAll = "parseYamlAll",
      readToml = "parseToml", readIni = "parseIni", readXml = "parseXml"}) do
    m[r] = function(f, ...) return docread(f, r, p, ...) end end
  function m.readBytes(f, ...) return M.ext("dbytes").new(readtext(f, "readBytes", ...)) end
  function m.readLines(f, ...) return M.SM.lines(readtext(f, "readLines", ...)) end
  function m.lines(f, ...) return M.SM.lines(readtext(f, "lines", ...)) end
  local function codecname(c, what)
    if c ~= nil and c ~= "zstd" and c ~= "gzip" then
      fail(what .. ": the codec is \"zstd\" or \"gzip\", not " .. (type(c) == "string" and "\"" .. c .. "\"" or str(c))
          .. " (nothing is decompressed by guessing)")
    end
    return c
  end
  -- lineSequence(codec): a Sequence of lines, read in blocks; the source is closed at its end or the script's
  -- blocks = true (the table readers, lib/pure/dtable.lua): the decoded text in pieces as read, line ends kept
  function m.lineSequence(f, ...)
    local o, fn, c = args("lineSequence", 1, ...) nofn("lineSequence", fn)
    c = codecname(c == nil and o.codec or c, "lineSequence")
    local id = fx(f.p, "lopen", f.p, c, o.blocks == true)
    local batch, i, done = nil, 0, false
    local S = M.ext("dseq")
    local function pull()
      if done then return nil end
      if batch and i < batch.n then i = i + 1 return true, batch[i] end
      local b = fx(f.p, "lnext", id)
      if b == nil or b.n == 0 then done = true return nil end
      batch, i = b, 1 return true, b[1] end
    return S.seq(S.source(pull, function() if not done then done = true M.hostfs("lclose", id) end end)) end
  -- writing ---------------------------------------------------------------------------------------
  local WM = {}
  local function wopts(o, name) return bool(o.atomic, name .. ": atomic"), bool(o.durable, name .. ": durable") end
  function m.writeText(f, ...)
    local o, fn, s = args("writeText", 1, ...) nofn("writeText", fn) text(s, "writeText", true)
    local a, d = wopts(o, "writeText") fx(f.p, "write", target(f.p, "writeText"), s, "w", a, d)
  end
  local function bytesof(b, what)
    local B = M.EXT.dbytes
    if not (B and getmetatable(b) == B.BYTES) then
      fail(what .. " takes Bytes, not " .. kind(b) .. (type(b) == "string" and "; for text write writeText(s)" or ""))
    end
    return b.s
  end
  function m.writeBytes(f, ...)
    local o, fn, b = args("writeBytes", 1, ...) nofn("writeBytes", fn)
    local a, d = wopts(o, "writeBytes") fx(f.p, "write", target(f.p, "writeBytes"), bytesof(b, "writeBytes"), "w", a, d)
  end
  function m.writeLines(f, ...) local o, fn, l = args("writeLines", 1, ...) nofn("writeLines", fn)
    -- a Sequence is written as it is read (a log filtered into a file keeps constant memory)
    if M.EXT.dseq and getmetatable(l) == M.EXT.dseq.SEQ then local a, d = wopts(o, "writeLines")
      return m.useWriter(f, setmetatable({atomic = a, durable = d}, M.NBOX), function(w) for _, x in M.EXT.dseq.each(l) do WM.println(w, x) end end) end
    if not M.islist(l) then fail("writeLines takes a list of lines or a Sequence, not " .. kind(l)) end
    local t = {} for i = 1, l.n do t[i] = M.shown(l[i]) end
    local a, d = wopts(o, "writeLines") fx(f.p, "write", target(f.p, "writeLines"), l.n > 0 and concat(t, "\n") .. "\n" or "", "w", a, d) end
  -- appendText: never atomic, one write(2)
  function m.appendText(f, ...)
    local _, fn, s = args("appendText", 1, ...) nofn("appendText", fn) text(s, "appendText", true) fx(f.p, "write", target(f.p, "appendText"), s, "a")
  end
  function m.appendBytes(f, ...)
    local _, fn, b = args("appendBytes", 1, ...) nofn("appendBytes", fn) fx(f.p, "write", target(f.p, "appendBytes"), bytesof(b, "appendBytes"), "a")
  end
  local function glevel(o, what)
    local l = int(o.level, what .. ": level")
    if l == nil then
      return 6
    end
    if l < 1 or l > 9 then
      fail(what .. ": gzip levels are 1 to 9, not " .. l)
    end
    return l
  end
  -- useWriter(codec) { w -> w.print(x); w.println(x); w.write(bytes) }: the file appears whole when the block ends
  -- well (atomic); after an error nothing is written. Writes gather in 64 KiB pieces
  function m.useWriter(f, ...)
    local o, fn, c = args("useWriter", 1, ...)
    if not fn then fail("useWriter needs a block: f.useWriter { w -> w.println(x) }") end
    if c ~= nil and o.codec ~= nil then fail("useWriter: the codec is given twice (as an argument and as codec =)") end
    c = codecname(c == nil and o.codec or c, "useWriter")
    local a, d = wopts(o, "useWriter") local lvl = int(o.level, "useWriter: level")
    if c == "gzip" then lvl = glevel(o, "useWriter") end
    -- append = true: added to the end in place, never atomic (as appendText); a compressed append adds a frame or member
    local ap = bool(o.append, "useWriter: append")
    if ap and a == true then fail("useWriter: append = true writes in place, so it cannot be atomic") end
    local id = fx(f.p, "wopen", target(f.p, "useWriter"), c, a, d, lvl, ap or nil)
    local w = setmetatable({buf = {}, n = 0, open = true, id = id, path = f.p}, WRITER)
    -- the block's value is useWriter's, as Kotlin's use { }
    local r = pack(M.tpcall(fn, w))
    local ok, e = r[1], r[2]
    if ok then local fok, fe = pcall(function() WRITER.flush(w) end) if not fok then ok, e = false, fe end end
    w.open = false
    if not ok then M.hostfs("wclose", id, false) error(e, 0) end
    fx(f.p, "wclose", id, true)
    return r[2] end
  function WRITER.flush(w) if w.n > 0 then local s = concat(w.buf) w.buf, w.n = {}, 0 fx(w.path, "wput", w.id, s) end end
  local function wadd(w, s) if not w.open then fail("the writer is closed: use it inside its useWriter { } block") end
    w.buf[#w.buf + 1] = s w.n = w.n + #s if w.n >= 65536 then WRITER.flush(w) end end
  function WM.print(w, ...) local t = {} for i = 1, select("#", ...) do t[i] = M.shown((select(i, ...))) end wadd(w, concat(t, " ")) end
  function WM.println(w, ...) local t = {} for i = 1, select("#", ...) do t[i] = M.shown((select(i, ...))) end wadd(w, concat(t, " ") .. "\n") end
  function WM.write(w, b) if type(b) == "string" then fail("write takes Bytes, not a string; for text write w.print(s)") end wadd(w, bytesof(b, "write")) end
  M.register(WRITER, {name = "file writer", m = WM, arity = {write = 1}, str = function(w) return "writer of " .. w.path end,
    hint = function(n) if n == "close" or n == "flush" then return "; the writer is closed when its useWriter { } block ends" end return "" end})
  -- facts -----------------------------------------------------------------------------------------
  local function stat(f, follow) return fx(f.p, "stat", f.p, follow) end
  function m.exists(f, ...) args("exists", 0, ...) return fx(f.p, "test", f.p, "exists") end
  function m.isFile(f, ...) args("isFile", 0, ...) return fx(f.p, "test", f.p, "file") end
  function m.isDirectory(f, ...) args("isDirectory", 0, ...) return fx(f.p, "test", f.p, "dir") end
  function m.isSymlink(f, ...) args("isSymlink", 0, ...) return fx(f.p, "test", f.p, "symlink") end
  function m.canRead(f, ...) args("canRead", 0, ...) return fx(f.p, "access", f.p, "read") end
  function m.canWrite(f, ...) args("canWrite", 0, ...) return fx(f.p, "access", f.p, "write") end
  function m.size(f, ...) args("size", 0, ...) return stat(f, true).v.size end
  -- exact seconds since 1970 (nanoseconds as a fraction)
  local function mtime(st) local s, ns = st.v.mtime, st.v.mtimeNs if ns == 0 then return s end return M.D.add(s, M.D.div(ns, 1000000000)) end
  function m.lastModified(f, ...) args("lastModified", 0, ...) return mtime(stat(f, true)) end
  function m.mode(f, ...) args("mode", 0, ...) return stat(f, true).v.mode end
  function m.stat(f, ...)
    local o = args("stat", 0, ...) local st = stat(f, bool(o.follow, "stat: follow") ~= false)
    local r = newmap() for _, k in ipairs{"type", "size", "mode"} do put(r, k, st.v[k]) end put(r, "mtime", mtime(st))
    -- mtimeNs: the nanoseconds since the epoch, exactly (DateTime's ns, setLastModified(ns = …))
    put(r, "mtimeNs", st.v.mtime * 1000000000 + st.v.mtimeNs)
    for _, k in ipairs{"uid", "gid", "ino", "dev", "nlink"} do put(r, k, st.v[k]) end
    r.cls = "Stat" return r end
  -- changes ---------------------------------------------------------------------------------------
  function m.delete(f, ...) local _, fn = args("delete", 0, ...) nofn("delete", fn) return fx(f.p, "delete", f.p) end
  -- kotlin.io.path's deleteIfExists: true when it deleted, false when nothing was there (no exists() first: no race)
  function m.deleteIfExists(f, ...) local _, fn = args("deleteIfExists", 0, ...) nofn("deleteIfExists", fn)
    local r = pack(M.hostfs("delete", f.p))
    if r[1] == nil and r.n >= 2 then if r[2] == "missing" then return false end iofail(r[2], r[3], r[4], f.p) end
    return true end
  function m.deleteRecursively(f, ...) local _, fn = args("deleteRecursively", 0, ...) nofn("deleteRecursively", fn) return fx(f.p, "rmtree", f.p) end
  function m.mkdir(f, ...) args("mkdir", 0, ...) return fx(f.p, "mkdir", f.p) end
  function m.mkdirs(f, ...) args("mkdirs", 0, ...) return fx(f.p, "mkdirs", f.p) end
  function m.touch(f, ...) args("touch", 0, ...) return fx(f.p, "touch", f.p) end
  local function modeof(s, what)
    if type(s) ~= "string" or not s:match("^[0-7]+$") or #s > 4 then
      fail(what .. " takes octal text such as \"644\", not " .. str(s) .. (isint(s) and "; write the digits as text: \"" .. s .. "\"" or ""))
    end
    return math.tointeger(tonumber(s, 8)) end
  function m.setMode(f, ...) local _, _, s = args("setMode", 1, ...) return fx(f.p, "chmod", f.p, modeof(s, "setMode")) end
  function m.setLastModified(f, ...) local o, _, t = args("setLastModified", 1, ...)
    if o.ns ~= nil then
      if t ~= nil then fail("setLastModified takes the seconds or ns = nanoseconds, not both") end
      if not isint(o.ns) then fail("setLastModified: ns is an integer count of nanoseconds since 1970, not " .. str(o.ns)) end
      return fx(f.p, "utime", f.p, o.ns // 1000000000, o.ns % 1000000000) end
    if not M.isnum(t) then fail("setLastModified takes seconds since 1970, not " .. kind(t)) end
    local s = M.D.m(t, "floorDiv", 1) local frac = M.D.sub(t, s) local ns = M.D.m(M.D.mul(frac, 1000000000), "floorDiv", 1)
    return fx(f.p, "utime", f.p, s, ns) end
  function m.createSymlink(f, ...) local _, _, t = args("createSymlink", 1, ...) return fx(f.p, "symlink", f.p, pathof(t, "createSymlink")) end
  function m.readSymlink(f, ...) args("readSymlink", 0, ...) return new(fx(f.p, "readlink", f.p)) end
  -- copy or move f to the path t; when it fails because of the target, the error says what about it: a directory there
  -- (the target is a file path), or no directory to put it in
  local function copyish(op, f, t, ow)
    local r = pack(M.hostfs(op, f.p, t, ow))
    if r[1] ~= nil or r.n < 2 then return end
    local isdir = M.hostfs("test", t, "dir") == true
    if isdir and f.p ~= t then iofail(r[2], t .. ": is a directory; the target is a file path: File(\"" .. t .. "\") / " .. "f.name", r[4], t) end
    if r[2] == "missing" and M.hostfs("test", f.p, "exists") == true then
      local dir = parentof(t) or "."
      if M.hostfs("test", dir, "dir") ~= true then
        iofail("missing", t .. ": the directory " .. dir .. " does not exist; make it first: File(\"" .. dir .. "\").mkdirs()", r[4], t)
      end
    end
    iofail(r[2], r[3], r[4], f.p) end
  function m.copyTo(f, ...) local o, fn, d = args("copyTo", 1, ...) nofn("copyTo", fn) local t = target(pathof(d, "copyTo"), "copyTo")
    copyish("copy", f, t, bool(o.overwrite, "copyTo: overwrite") == true) return new(t) end
  function m.moveTo(f, ...) local o, fn, d = args("moveTo", 1, ...) nofn("moveTo", fn) local t = target(pathof(d, "moveTo"), "moveTo")
    copyish("move", f, t, bool(o.overwrite, "moveTo: overwrite") == true) return new(t) end
  -- listing ---------------------------------------------------------------------------------------
  local function list(p) local l = fx(p, "list", p) local o = {} for i = 1, l.n do local n, t = l[i]:match("^(.*)%z(.)$") o[i] = {n, t} end return o end
  function m.listFiles(f, ...)
    local _, fn = args("listFiles", 0, ...) nofn("listFiles", fn)
    local l = list(f.p)
    local o = newlist(#l)
    for i, e in ipairs(l) do
      o[i] = new(join(f.p, e[1]))
    end
    return o
  end
  -- walk(maxDepth, followLinks, bottomUp, type) { dir -> Boolean }: the tree from f (f itself first), a Sequence;
  -- the block, when given, says whether to enter a directory (Kotlin's onEnter). A loop through links is an error
  function m.walk(f, ...)
    local o, prune = args("walk", 0, ...)
    local maxd = int(o.maxDepth, "walk: maxDepth", -1) or -1
    local follow, bottom = bool(o.followLinks, "walk: followLinks"), bool(o.bottomUp, "walk: bottomUp")
    local want = o.type if want ~= nil and want ~= "file" and want ~= "dir" then fail("walk: type is \"file\" or \"dir\", not " .. str(want)) end
    local S = M.ext("dseq")
    local root = f.p
    local st0 = stat(f, true)
    -- a frame: a directory being read: its path, depth, entries, next index, the (dev, ino) chain for loops
    local stack, started, out = {}, false, {}
    local function enter(p, depth, chain, loop)
      if prune and not M.D.b(prune(new(p))) then return false end
      -- checked once the block has said to enter, so a pruned loop is no error
      if loop then
        iofail("other", p .. ": walk: a symlink loop leads back to a directory above it; walk without followLinks, or prune it: walk(followLinks = true) { it.name != \"…\" }", 40, p)
      end
      local l = (maxd < 0 or depth < maxd) and list(p) or {}
      stack[#stack + 1] = {p = p, depth = depth, l = l, i = 0, chain = chain} return true end
    -- isdir also gives the entry's kind for type: "d", "f", or nil (a link is neither, unless followed: its target's)
    local function isdir(p, t, chain)
      if t == "d" then return true, nil, "d" end
      if t == "l" and follow then local ok, st = pcall(stat, new(p), true)
        if ok and st.v.type == "dir" then return true, st.v.dev .. ":" .. st.v.ino, "d" end
        if ok and st.v.type == "file" then return false, nil, "f" end end
      return false, nil, t == "f" and "f" or nil end
    -- type filters on the entry's own type (find -type): "file" a regular file, "dir" a directory
    local function yieldok(k) return want == nil or (want == "dir" and k == "d") or (want == "file" and k == "f") end
    local function pull()
      while true do
        if #out > 0 then return true, table.remove(out, 1) end
        if not started then started = true
          if st0.v.type ~= "dir" then if yieldok(st0.v.type == "file" and "f" or nil) then return true, new(root) end return nil end
          local chain = {[st0.v.dev .. ":" .. st0.v.ino] = true}
          if enter(root, 0, chain) then if not bottom and yieldok("d") then return true, new(root) end end
        else
          local fr = stack[#stack] if not fr then return nil end
          fr.i = fr.i + 1 local e = fr.l[fr.i]
          if not e then stack[#stack] = nil if bottom and yieldok("d") then return true, new(fr.p) end
          else
            local p = join(fr.p, e[1])
            local d, key, k = isdir(p, e[2], fr.chain)
            if d then local chain = fr.chain if key and not fr.chain[key] then chain = {} for k in pairs(fr.chain) do chain[k] = true end chain[key] = true end
              if enter(p, fr.depth + 1, chain, key and fr.chain[key]) then if not bottom and yieldok("d") then return true, new(p) end end
            elseif yieldok(k) then return true, new(p) end end end end end
    return S.seq(S.source(pull)) end
  -- glob("**/*.c"): the matching paths below f, sorted; * and ? stay within a name and take a character (a UTF-8
  -- sequence, a byte when it is not one); [...] is a set of characters, ranges and POSIX classes ([:digit:] and the
  -- others, ASCII), [!...] or [^...] the rest; \c is c itself; ** is any number of directories, and at the end
  -- everything below; a pattern that ends in / matches directories only. Dot files are not matched by * or ** (as
  -- sh); braces are refused
  local byte, char = string.byte, string.char
  local STAR, ANY = {}, {}
  local PCLS = {alpha = "%a", digit = "%d", alnum = "%w", upper = "%u", lower = "%l", space = "%s", blank = "[ \t]", punct = "%p",
    xdigit = "%x", cntrl = "%c", print = "[\32-\126]", graph = "[\33-\126]"}
  local function chlen(s, i) local c = byte(s, i) local n = c < 0xC2 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or c < 0xF5 and 4 or 1
    for k = 1, n - 1 do local d = byte(s, i + k) if not d or d < 0x80 or d > 0xBF then return 1 end end return n end
  local function cpof(ch) if #ch == 1 then return byte(ch) end local ok, c = pcall(utf8.codepoint, ch) if ok then return c end return byte(ch) end
  local function chars(s) local o, i = {}, 1 while i <= #s do local n = chlen(s, i) o[#o + 1] = s:sub(i, i + n - 1) i = i + n end return o end
  local function nobrace() fail("glob: braces are not expanded; give the patterns one by one, or several globs; \\{ is a literal brace") end
  -- the set that starts at s[i] ("["): the token and the index after it, or nil when there is no closing ]
  local function setof(s, i)
    local k, set = i + 1, {items = {}}
    local c = s:sub(k, k) if c == "!" or c == "^" then set.neg = true k = k + 1 end
    local first = true
    local function one() local c1 = s:sub(k, k)
      if c1 == "\\" and k < #s then k = k + 1 end
      local n = chlen(s, k) local ch = s:sub(k, k + n - 1) k = k + n return ch end
    while k <= #s do c = s:sub(k, k)
      if c == "]" and not first then return set, k + 1 end
      if c == "[" and s:sub(k + 1, k + 1) == ":" then
        local e = s:find(":]", k + 2, true)
        if e then local name = s:sub(k + 2, e - 1)
          if not PCLS[name] then
            fail("glob: [:" .. name .. ":] is not a class; the classes are alpha, digit, alnum, upper, lower, space, blank, punct, xdigit, cntrl, print and graph")
          end
          set.items[#set.items + 1] = {cls = PCLS[name]} k = e + 2 first = false goto next end end
      do local lo = one() local hi = lo
        if s:sub(k, k) == "-" and k < #s and s:sub(k + 1, k + 1) ~= "]" then k = k + 1 hi = one() end
        set.items[#set.items + 1] = {lo = cpof(lo), hi = cpof(hi)} first = false end
      ::next:: end
    return nil end
  -- a segment's tokens, and its text when it is literal (no wildcard: \a is a)
  local function segparse(s)
    local t, i, lit = {}, 1, true
    while i <= #s do local c = s:sub(i, i)
      if c == "*" then if t[#t] ~= STAR then t[#t + 1] = STAR end lit = false i = i + 1
      elseif c == "?" then t[#t + 1] = ANY lit = false i = i + 1
      elseif c == "{" or c == "}" then nobrace()
      elseif c == "\\" and i < #s then local n = chlen(s, i + 1) t[#t + 1] = s:sub(i + 1, i + n) i = i + 1 + n
      elseif c == "[" then local set, j = setof(s, i) if set then t[#t + 1] = set lit = false i = j else t[#t + 1] = "[" i = i + 1 end
      else local n = chlen(s, i) t[#t + 1] = s:sub(i, i + n - 1) i = i + n end end
    return t, lit and concat(t) or nil end
  local function inset(set, ch)
    local cp, hit = cpof(ch), false
    for _, it in ipairs(set.items) do
      if it.cls then if #ch == 1 and ch:find("^" .. it.cls .. "$") then hit = true break end
      elseif cp >= it.lo and cp <= it.hi then hit = true break end end
    return hit ~= (set.neg == true) end
  local function tmatch(t, ti, c, ci)
    while true do
      local k = t[ti]
      if k == nil then return ci > #c end
      if k == STAR then
        if ti == #t then return true end
        for j = ci, #c + 1 do if tmatch(t, ti + 1, c, j) then return true end end
        return false end
      local ch = c[ci] if ch == nil then return false end
      if k == ANY then elseif type(k) == "string" then if k ~= ch then return false end elseif not inset(k, ch) then return false end
      ti, ci = ti + 1, ci + 1 end end
  local function globin(base, pattern)
    if pattern == "" then fail("glob: an empty pattern") end
    if pattern:sub(1, 1) == "/" then fail("glob: the pattern is relative to the File; File(\"/\").glob(\"" .. pattern:sub(2) .. "\") for one from the root") end
    local dironly = pattern:sub(-1) == "/"
    local segs = {} for s in pattern:gmatch("[^/]+") do local t, lit = segparse(s) segs[#segs + 1] = {s = s, t = t, lit = lit} end
    local res = {}
    local function hidden(n) return n:sub(1, 1) == "." end
    -- a directory that is not there matches nothing (as sh); a denial or any other failure raises
    local function glist(dir)
      local ok, l = pcall(list, dir) if ok then return l, true end
      local w = type(l) == "table" and getmetatable(l) == M.THROWN and l.value.v and l.value.v.why
      if w == "missing" or w == "notDirectory" then return {} end
      error(l, 0) end
    local function isdirent(p, t) return t == "d" or (t == "l" and fx(p, "test", p, "dir") == true) end
    local function add(r, d) if dironly then if d then res[#res + 1] = r .. "/" end else res[#res + 1] = r end end
    local function go(dir, rel, k)
      local sg = segs[k]
      if sg.s == "**" then
        if k == #segs then
          -- at the end: everything below (directories only for **/), the directory itself as dir/ (as bash and Python)
          local function all(d, r)
            local entries, exists = glist(d)
            for _, e in ipairs(entries) do if not hidden(e[1]) then
              local p, r2 = join(d, e[1]), r and join(r, e[1]) or e[1]
              add(r2, e[2] == "d" or (e[2] == "l" and fx(p, "test", p, "dir") == true)) if e[2] == "d" then all(p, r2) end end end
            return exists end
          if all(dir, rel) and rel then res[#res + 1] = rel .. "/" end return end
        go(dir, rel, k + 1)
        for _, e in ipairs(glist(dir)) do if not hidden(e[1]) and e[2] == "d" then go(join(dir, e[1]), rel and join(rel, e[1]) or e[1], k) end end
        return end
      if sg.lit then
        local p, r = join(dir, sg.lit), rel and join(rel, sg.lit) or sg.lit
        if k == #segs then
          if dironly then if fx(p, "test", p, "dir") then res[#res + 1] = r .. "/" end
          elseif fx(p, "test", p, "symlink") or fx(p, "test", p, "exists") then res[#res + 1] = r end
        else go(p, r, k + 1) end return end
      local dots = sg.s:sub(1, 1) == "."
      for _, e in ipairs(glist(dir)) do
        if (dots or not hidden(e[1])) and tmatch(sg.t, 1, chars(e[1]), 1) then
          local p, r = join(dir, e[1]), rel and join(rel, e[1]) or e[1]
          if k == #segs then add(r, dironly and isdirent(p, e[2]))
          elseif isdirent(p, e[2]) then go(p, r, k + 1) end end end end
    go(base, nil, 1)
    table.sort(res) local o = newlist(#res) local seen, n = {}, 0
    for _, r in ipairs(res) do if not seen[r] then seen[r] = true n = n + 1 o[n] = r end end o.n = n return o end
  function m.glob(f, ...) local _, fn, p = args("glob", 1, ...) nofn("glob", fn) if type(p) ~= "string" then fail("glob takes a pattern, not " .. kind(p)) end
    -- the directory it looks in must be there (a mistyped one would match nothing quietly)
    if fx(f.p, "test", f.p, "dir") ~= true then
      if fx(f.p, "test", f.p, "exists") then iofail("notDirectory", f.p .. ": glob looks in a directory, and this is not one", 20, f.p) end
      iofail("missing", f.p .. ": glob looks in a directory, and there is none", 2, f.p) end
    local l = globin(f.p, p) for i = 1, l.n do l[i] = new(join(f.p, l[i])) end return l end
  -- copyRecursively(dst, overwrite): directories made, files copied (with their modes), symlinks copied as symlinks
  function m.copyRecursively(f, ...)
    local o, fn, d = args("copyRecursively", 1, ...) nofn("copyRecursively", fn)
    local t = pathof(d, "copyRecursively")
    local ow = bool(o.overwrite, "copyRecursively: overwrite") == true
    local st = stat(f, false)
    -- before anything is changed: the target must not be the source, nor (for a directory) lie inside it, compared by
    -- identity (device and inode), so a path through a symlink, '..' or a bind mount is caught too (e.g.
    -- a copy into its own subtree recursed without end; a link copied onto itself with overwrite deleted the source)
    local function ident(p, follow)
      local r = M.hostfs("stat", p, follow)
      if type(r) == "table" and r.v and r.v.ino ~= nil then
        return r.v.dev .. ":" .. r.v.ino
      end
    end
    local function refuse(how) iofail("other", f.p .. ": copyRecursively " .. how, 22, t) end
    local me = st.v.dev .. ":" .. st.v.ino
    if st.v.type ~= "dir" then
      target(t, "copyRecursively")
      if ident(t, false) == me or st.v.type ~= "symlink" and ident(t, true) == me then refuse("onto itself: " .. t .. " is the same file") end
    else
      local p = t
      while p and ident(p, true) == nil do p = parentof(p) end
      if p == nil and t:sub(1, 1) ~= "/" then p = "." end
      local rp = p and M.hostfs("realpath", p)
      while type(rp) == "string" do
        if ident(rp, true) == me then refuse("into itself: " .. t .. " is the directory or inside it") end
        rp = parentof(rp) end
    end
    local ok, w, msg, no, path = M.hostfs("copytree", f.p, t, st.v.type, ow, me)
    if not ok then iofail(w, msg, no, path or t) end
    return true end
  -- temporary files ---------------------------------------------------------------------------------
  function m.deleteOnExit(f, ...) local _, fn = args("deleteOnExit", 0, ...) nofn("deleteOnExit", fn) fx(f.p, "owndelete", f.p) end
  -- hashes and codecs -------------------------------------------------------------------------------
  -- the hashes of the file's bytes, streamed (any size), as String's and Bytes' (spec/16 §6.1)
  for _, h in ipairs{"md5", "sha1", "sha256", "sha512"} do m[h] = function(f, ...) args(h, 0, ...) return M.ext("dnet").hexof(h, f, h) end end
  function m.crc32(f, ...) args("crc32", 0, ...) return fx(f.p, "crc32", f.p) end
  local function zlevel(o, what)
    local l = int(o.level, what .. ": level") if l == nil then return 3 end
    if l > 19 and not (l <= 22 and o.ultra == true) then fail(what .. ": zstd levels go to 19; 20 to 22 need ultra = true") end
    if l < -131072 then fail(what .. ": the level " .. l .. " is too low") end return l end
  local function window(o, what)
    local w = int(o.maxWindow, what .. ": maxWindow")
    if w and (w < 10 or w > 31) then
      fail(what .. ": maxWindow is a log2 from 10 to 31, not " .. w)
    end
    return w
  end
  local function codecto(f, name, c, mode, ...)
    local o, fn, d = args(name, 1, ...) nofn(name, fn) local t = target(pathof(d, name), name)
    local lvl = mode == "c" and (c == "zstd" and zlevel(o, name) or glevel(o, name)) or nil
    return fx(f.p, "codec", f.p, t, c, mode, lvl, int(o.maxSize, name .. ": maxSize", 0), bool(o.overwrite, name .. ": overwrite") == true, window(o, name)) end
  function m.zstdTo(f, ...) return codecto(f, "zstdTo", "zstd", "c", ...) end
  function m.unzstdTo(f, ...) return codecto(f, "unzstdTo", "zstd", "d", ...) end
  function m.gzipTo(f, ...) return codecto(f, "gzipTo", "gzip", "c", ...) end
  function m.gunzipTo(f, ...) return codecto(f, "gunzipTo", "gzip", "d", ...) end
  -- x.zstd(level), x.gzip(level) on a String or Bytes; b.unzstd(maxSize), b.gunzip(maxSize) on Bytes
  local function raw(x, what) if type(x) == "string" then return x end return bytesof(x, what) end
  local function zpack(x, c, ...) local o = args(c, 0, ...) local l = c == "zstd" and zlevel(o, c) or glevel(o, c)
    local r = pack(M.hostfs("pack", c, raw(x, c), l)) if r[1] == nil then fail(r[3]) end return M.ext("dbytes").new(r[1]) end
  local function zunpack(b, c, ...) local un = c == "zstd" and "unzstd" or "gunzip" local o = args(un, 0, ...)
    local r = pack(M.hostfs("unpack", c, bytesof(b, un), int(o.maxSize, un .. ": maxSize", 0), window(o, un)))
    -- bad data in memory is a ParseFailure (format zstd or gzip); a cap passed (tooLarge) stays an IOFailure, as for files
    if r[1] == nil then if r[2] == "baddata" then M.pfail(c, r[3]) end iofail(r[2], r[3], nil, nil) end return M.ext("dbytes").new(r[1]) end
  -- methods a Kotlin or Java user reaches for, with the way here
  local REFUSED = {bufferedReader = "lineSequence()", inputStream = "readBytes() or lineSequence()", reader = "lineSequence()",
      outputStream = "useWriter { w -> w.write(bytes) }",
    printWriter = "useWriter { w -> w.println(x) }", bufferedWriter = "useWriter { w -> w.println(x) }", writer = "useWriter { w -> … }",
        useLines = "lineSequence() (a Sequence: filter, map, count…; it closes itself)",
    forEachLine = "for (line in f.lineSequence()) { … }", eachLine = "for (line in f.lineSequence()) { … }", getText = "readText()",
        getBytes = "readBytes()", toPath = "the File itself (dialectsh script has no Path)", toFile = "the File itself", list = "listFiles()",
        length = "size()", renameTo = "moveTo(dst)",
    createNewFile = "touch(), or writeText(\"\") (atomic)", readAllBytes = "readBytes()", readAllLines = "readLines()", isHidden = "f.name.startsWith(\".\")",
    getName = "f.name", getParent = "f.parent", getPath = "f.path", lastModifiedTime = "lastModified()", setExecutable = "setMode(\"755\")",
        setReadable = "setMode(\"644\")", setWritable = "setMode(\"644\")",
    toRealPath = "realpath()", canonicalPath = "realpath().path", canonicalFile = "realpath()", getCanonicalPath = "realpath().path",
        getCanonicalFile = "realpath()",
    walkTopDown = "walk()", walkBottomUp = "walk(bottomUp = true)", copyFile = "copyTo(dst)", read_text = "readText()", read_bytes = "readBytes()",
        write_text = "writeText(s)",
    write = "writeText(s) (atomic), or useWriter { w -> … }", append = "appendText(s)", remove = "delete()", unlink = "delete()",
        copy = "copyTo(dst)", open = "lineSequence() to read, useWriter { w -> … } to write",
    rename = "moveTo(dst)", getAbsolutePath = "absolute()", iterdir = "listFiles()", rglob = "glob(\"**/pat\")"}
  -- properties of java.io.File and pathlib
  local PROPWAY = {absolutePath = "f.absolute()", canonicalPath = "f.realpath().path", canonicalFile = "f.realpath()", absoluteFile = "f.absolute()",
      stem = "f.nameWithoutExtension", suffix = "f.extension (without the dot)", parentFile = "f.parent", parts = "f.path.split(\"/\")"}
  -- String methods that work on content: what the File has for them
  local CONTENT = {zstd = "zstdTo(dst)", gzip = "gzipTo(dst)", unzstd = "unzstdTo(dst)", gunzip = "gunzipTo(dst)", toBytes = "readBytes()",
      parseJsonLines = "readJsonLines()",
    toBase64 = "readBytes().toBase64()", toBase64Url = "readBytes().toBase64Url()", toHex = "readBytes().toHex()", byteLength = "size()",
        isZstd = "readBytes().isZstd()", isGzip = "readBytes().isGzip()"}
  -- tables (spec/16 §15.3): the File's readers live in lib/pure/dtable.lua, loaded on first use
  local TREAD = {readCsvTable = {"sep", "header", "columns", "types"}, readTsvTable = {"header", "columns", "types"}, readJsonLinesTable = {"columns"},
    csvStream = {"codec", "sep", "header", "columns", "types"}, tsvStream = {"codec", "header", "columns", "types"}, jsonLinesStream = {"codec", "columns"}}
  for k in pairs(TREAD) do m[k] = function(f, ...) return M.ext("dtable").FILEM[k](f, ...) end end
  M.register(FILE, {name = "File", m = m, get = get,
    any = function(f, n)
      if CALLS[n] then
        fail("File." .. n .. " touches the file system, so it is a call: f." .. (CALLS[n] == 1 and n or CALLS[n]) .. "()")
      end fail("File has no property '" .. n .. "'" .. (PROPWAY[n] and "; dialectsh script writes " .. PROPWAY[n] or ""))
    end,
    opts = {readText = {"maxSize"}, readJson = {"maxSize"}, readJsonLines = {"maxSize"}, readYaml = {"maxSize", "leadingZero"},
        readYamlAll = {"maxSize", "leadingZero"}, readToml = {"maxSize"}, readIni = {"maxSize"}, readXml = {"maxSize"}, readBytes = {"maxSize"},
        readLines = {"maxSize"}, lines = {"maxSize"}, lineSequence = {"codec"},
      readCsvTable = TREAD.readCsvTable, readTsvTable = TREAD.readTsvTable, readJsonLinesTable = TREAD.readJsonLinesTable, csvStream = TREAD.csvStream,
          tsvStream = TREAD.tsvStream, jsonLinesStream = TREAD.jsonLinesStream,
      writeText = {"atomic", "durable"}, writeBytes = {"atomic", "durable"}, writeLines = {"atomic", "durable"}, useWriter = {"atomic", "durable",
          "level", "codec", "append"},
      stat = {"follow"}, setLastModified = {"ns"}, copyTo = {"overwrite"}, moveTo = {"overwrite"}, copyRecursively = {"overwrite"}, walk = {"maxDepth",
          "followLinks", "bottomUp", "type"},
      zstdTo = {"level", "ultra", "overwrite"}, unzstdTo = {"maxSize", "maxWindow", "overwrite"}, gzipTo = {"level", "overwrite"},
          gunzipTo = {"maxSize", "overwrite"}},
    str = function(f) return f.p end, text = function(f) return f.p end,
    eq = function(a, b) return isf(b) and a.p == b.p end,
    div = div,
    hint = function(n) local r = REFUSED[n] if r then return "; dialectsh script writes " .. r end if CALLS[n] == "size" then return "; write size()" end
      if n == "text" or n == "json" then return "; dialectsh script writes f.read" .. (n == "text" and "Text" or "Json") .. "()" end
      -- a method on the file's content: the File form (never the path's text, which would give a plausible wrong answer)
      local c = CONTENT[n] or n:match("^parse(%u%a*)$") and M.SM and M.SM[n] and "read" .. n:sub(6) .. "()"
      if c then return "; a File is a path: for its content write f." .. c end
      -- a String method on a File (script.file was a String before): its text is f.path, its last part f.name
      if M.SM and M.SM[n] then return "; a File is a path, not text: its text is f.path, its last part f.name (f.path." .. n .. "(…))" end
      return "" end,
    json = "; write f.path for its text",
    cross = function(f) return {F = f.p} end})
  -- the File class: File(p), File.createTemp(prefix, suffix, dir), File.createTempDir(prefix), File.withTempDir { d -> }
  local function createTemp(isdir, name, ...)
    local o, fn, pre = args(name, 1, ...) nofn(name, fn)
    pre = pre or o.prefix or "tmp" text(pre, name .. ": prefix")
    local suf = o.suffix or "" text(suf, name .. ": suffix")
    if pre:find("/", 1, true) or suf:find("/", 1, true) then fail(name .. ": the prefix and suffix are names, without '/'; the directory is dir = …") end
    local dir = o.dir and pathof(o.dir, name .. ": dir")
    local p, id = fx(dir or "$TMPDIR", "temp", pre, suf, dir, isdir, name == "withTempDir")
    if id then return new(p), id end
    return new(p) end
  local CM = {}
  function CM.createTemp(_, ...) return createTemp(false, "createTemp", ...) end
  function CM.createTempDir(_, ...) return createTemp(true, "createTempDir", ...) end
  function CM.withTempDir(_, ...)
    local o, fn = args("withTempDir", 0, ...)
    if not fn then fail("withTempDir needs a block: File.withTempDir { d -> … }") end
    local d, id = createTemp(true, "withTempDir", o.prefix and M.D.N("prefix", o.prefix) or nil)
    local r = pack(M.tpcall(fn, d))
    local ok, e = pcall(fx, d.p, "tempclose", id)
    if not r[1] then error(r[2], 0) end
    if not ok then error(e, 0) end
    return unpack(r, 2, r.n) end
  return {FILE = FILE, new = new, make = make, isfile = isf, CM = CM, target = target, copts = {createTemp = {"prefix", "suffix", "dir"},
      createTempDir = {"prefix", "dir"}, withTempDir = {"prefix"}},
    pack = zpack, unpack = zunpack, iofail = iofail,
    lineblocks = function(f, codec) return m.lineSequence(f, codec, setmetatable({blocks = true}, M.NBOX)) end,
    -- the prelude's glob(p) with ** (spec/16 §3.1): paths as text, relative ones as the pattern is
    globtext = function(p)
      fx(p, "globask", p)
      if p:sub(1, 1) == "/" then
        local l = globin("/", p:gsub("^/+", ""))
        for i = 1, l.n do
          l[i] = "/" .. l[i]
        end
        return l
      end
      return globin(".", p)
    end}
end

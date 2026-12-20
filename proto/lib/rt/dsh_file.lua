-- SPDX-License-Identifier: MIT
-- the effects of the File API and the codecs of dialectsh scripts (spec/16 §3, §4): trusted Lua over core/mod_fs.c
-- (dfs), mod_zstd.c (dzs) and mod_gzc.c (dgzc). MIT
-- lib/pure/dfile.lua (the File kind, in the script's own state at level 3) calls fs(op, …) here; level 3 through the
-- bridge (lib/rt/dsh3.lua, O.fs). Arguments and results are plain: text, numbers, Booleans, dsh lists and maps.
-- A failure comes back as nil, why, message, errno (dfile raises the IOFailure in the script's state); why is one of
-- missing exists denied policy notDirectory notEmpty tooLarge crossDevice notAtomic other (spec/16 §14).
-- Every path is resolved once (dfs.hold: a held directory and a final name); the policy is asked about what it
-- resolved to (open, look, fs events, spec/16 §9) and the work is done on the held descriptor.
local R, vp = R, vp
local type, tostring, pcall, setmetatable, concat = type, tostring, pcall, setmetatable, table.concat
local byte = string.byte
local dfs = require("dfs")
local ENOENT, EEXIST, EACCES, EPERM, ENOTDIR, EISDIR, ENOTEMPTY, EXDEV, ETXTBSY, ENXIO, EINVAL, EBUSY, ELOOP, ENOSPC = 2, 17, 13, 1, 20, 21, 39, 18, 26,
    6, 22, 16, 40, 28
local ENAMETOOLONG = 36
local WHY = {[ENOENT] = "missing", [EEXIST] = "exists", [EACCES] = "denied", [EPERM] = "denied", [ENOTDIR] = "notDirectory", [ENOTEMPTY] = "notEmpty",
    [EXDEV] = "crossDevice"}
local BATCH = 65536
local CODECS = {zstd = "dzs", gzip = "dgzc"}
return function(M)
  local MAXSTR = M.MAXSTR
  local newmap, put, newlist = M.newmap, M.put, M.newlist
  local function S() return R.cur or R.newstate() end
  local ESTALE = 116
  local function bad(path, msg, no)
    if no == ESTALE then msg = "it was replaced while the policy was asked; nothing was done" end
    return nil, WHY[no] or "other", path .. ": " .. tostring(msg), no end
  local function why(w, path, msg, no) return nil, w, path .. ": " .. msg, no end
  -- the policy: nothing when the operation may go on, else why, message, errno
  local function ask(kind, ev, path)
    if R.eventmode(kind) == "allow" then return end
    ev.kind = kind
    local d = R.fileask(S(), ev)
    if d then return "policy", path .. ": " .. d, EACCES end end
  local function plain(kind) return R.eventmode(kind) == "allow" end
  -- a path that does not resolve (a missing directory, a file where a directory should be, a loop of links): the
  -- policy is asked about where it would lead (vp.lexreal: the longest prefix that resolves, then the rest as
  -- written) before the failure shows, so a denied tree reads as denied throughout, as for redirections, the
  -- utilities and sqlite.open. ev is the event the caller asks once the path is
  -- held; key is the field that gets the real path (real, or toReal for a move's target). Nothing, or the denial.
  -- vp.lexreal nil: the path names nothing (empty, too long), refused alike whatever exists; false: where it leads
  -- cannot be told, refused
  local function lexask(path, no, ev, key)
    if not ev or not (no == ENOENT or no == ENOTDIR or no == ELOOP or no == ENAMETOOLONG) or R.eventmode(ev.kind) == "allow" then return end
    local r = vp.lexreal(path) if r == nil then return end
    if r == false then return "policy", path .. ": denied by policy", EACCES end
    local e = {} for k, v in pairs(ev) do e[k] = v end
    e.path = e.path or path e[key or "real"] = r
    return ask(e.kind, e, path) end
  -- hold(path, follow, kind, ev): the held name, or the failure; a plain hold (nothing to ask about kind) is not
  -- resolved; ev, the event asked once it is held, is asked first when the path does not resolve (lexask)
  local function hold(path, follow, kind, ev)
    local h, msg, no = dfs.hold(path, follow, kind and plain(kind))
    if h then
      -- a trailing slash names a directory (POSIX path resolution): f/ on anything else is ENOTDIR for every
      -- operation, so File("f/").delete() never removes the file f; a missing d/ is only made as a directory
      if #path > 1 and byte(path, -1) == 47 then
        local st = h:stat(false)
        if st and st.type ~= "d" then h:close() return bad(path, "Not a directory", ENOTDIR) end
        if not st and ev and ev.kind == "open" and ev.mode ~= "<" then
          h:close()
          return why("other", path, "a path that ends in '/' names a directory, not a file to write", EISDIR)
        end
      end
      return h end
    local w, m, n = lexask(path, no, ev) if w then return nil, w, m, n end
    return bad(path, msg, no) end
  local function real(h) return (h:info()) end
  -- the library write budget (spec/16 §1): untrusted, every byte the library writes counts, in every strand
  local function budget(n, path)
    if not vp.untrusted() then return true end
    local ok, used = dfs.budget(n, R.writelimit())
    if ok then return true end
    return why("tooLarge", path, "the library write budget of " .. R.writelimit() .. " bytes is used up (" .. used
        .. " written so far; R.limits.write in the policy)", ENOSPC)
  end
  local function cap(max) local m = max or MAXSTR if vp.untrusted() and m > MAXSTR then m = MAXSTR end return m end
  local function codec(name, mode, arg)
    local mod = CODECS[name] if not mod then return nil, "the codec is \"zstd\" or \"gzip\", not " .. tostring(name) end
    local ok, c = pcall(require, mod) if not ok then return nil, tostring(c) end
    return c.new(mode, arg) end
  local function cwhy(cname, w, m, window)
    return w == "eof" and "the data ends inside a " .. (cname == "zstd" and "frame" or "member")
      or w == "format" and "not " .. cname .. " data (no " .. cname .. " magic; test it with is" .. (cname == "zstd" and "Zstd" or "Gzip") .. "())"
      or w == "window" and "the frame needs a window larger than 2^" .. (window or 27) .. " bytes; raise it: maxWindow = n (log2, at most 31)"
      or "corrupt data (" .. tostring(m) .. ")" end
  -- bad compressed data read from a file: "baddata", a ParseFailure in dfile as in memory; the place of
  -- the errno carries the codec's name (its format). A window too large is a limit, not bad data: an IOFailure
  local function cbad(cname, w, m, window, path)
    if w == "window" then return why("other", path, cname .. ": " .. cwhy(cname, w, m, window), nil) end
    return why("baddata", path, cname .. ": " .. cwhy(cname, w, m, window), cname) end
  local fs = {}
  -- facts -----------------------------------------------------------------------------------------
  local function statof(path, follow)
    local h, w, m, no = hold(path, follow, "look", {kind = "look", op = "stat"}) if not h then return nil, w, m, no end
    local w2, m2, n2 = ask("look", {op = "stat", path = path, real = real(h)}, path) if w2 then h:close() return nil, w2, m2, n2 end
    local st, msg, en = h:stat(not follow) h:close()
    if not st then return bad(path, msg, en) end return st end
  -- the facts the task engine and watch compare (lib/rt/dsh_task.lua), asked as stat is: mtime, mtns (integer nanoseconds,
  -- so two times a nanosecond apart differ, as make sees them; vp.stat has it too), size
  function fs.lookstat(path)
    local st, w, m, no = statof(path, true) if not st then return nil, w, m, no end
    return {mtime = st.mtime + st.mtime_ns / 1e9, mtns = st.mtime * 1000000000 + st.mtime_ns, size = st.size} end
  local T = {f = "file", d = "dir", l = "symlink", p = "fifo", c = "char", b = "block", s = "socket"}
  function fs.stat(path, follow)
    local st, w, m, no = statof(path, follow ~= false) if not st then return nil, w, m, no end
    local o = newmap()
    put(o, "type", T[st.type] or "other") put(o, "size", st.size) put(o, "mode", ("%o"):format(st.mode)) put(o, "mtime", st.mtime) put(o, "mtimeNs",
        st.mtime_ns)
    put(o, "uid", st.uid) put(o, "gid", st.gid) put(o, "ino", st.ino) put(o, "dev", st.dev) put(o, "nlink", st.nlink) return o end
  -- exists and the type tests: a missing file (a dangling link too) is false; other failures are failures
  function fs.test(path, what)
    local st, w, m, no = statof(path, what ~= "symlink")
    if not st then if no == ENOENT or no == ENOTDIR or (no == ELOOP and what ~= "symlink") then return false end return nil, w, m, no end
    if what == "exists" then return true end
    return st.type == (what == "file" and "f" or what == "dir" and "d" or "l") end
  function fs.access(path, how)
    local h, w, m, no = hold(path, true, "look", {kind = "look", op = "stat"})
    if not h then
      if no == ENOENT or no == ENOTDIR then
        return false
      end
      return nil, w, m, no
    end
    local w2, m2, n2 = ask("look", {op = "stat", path = path, real = real(h)}, path) if w2 then h:close() return nil, w2, m2, n2 end
    local ok = h:access(how == "read" and 4 or 2) h:close() return ok end
  -- realpath: the absolute path with every symlink, '.' and '..' resolved (the entry must be there); one look event,
  -- op stat, which names what it resolved to. The path is always resolved here, also when look is not asked
  function fs.realpath(path)
    local h, w, m, no = hold(path, true, false, {kind = "look", op = "stat"}) if not h then return nil, w, m, no end
    local w2, m2, n2 = ask("look", {op = "stat", path = path, real = real(h)}, path) if w2 then h:close() return nil, w2, m2, n2 end
    local st, msg2, en = h:stat(true) local r = real(h) h:close()
    if not st then return bad(path, msg2, en) end
    -- a trailing slash names a directory, as realpath(3) and the system's open say
    if path:match("[^/]/+$") and st.type ~= "d" then return bad(path, "Not a directory", ENOTDIR) end
    return r end
  function fs.cwd() local c, e = vp.getcwd() if not c then return nil, "other", "the current directory: " .. tostring(e) end return c end
  -- reading ---------------------------------------------------------------------------------------
  -- a descriptor for reading (one open event, mode <)
  -- the script's standard input is read through a buffer (stdin), so a descriptor path would skip what it holds:
  -- /dev/stdin and /dev/fd/N are refused for reading, naming stdin
  local function ropen(path, regular)
    if path == "/dev/stdin" or path:match("^/dev/fd/%d+$") or path:match("^/proc/self/fd/%d+$") then
      return why("other", path, "a descriptor path is not read as a file; the script's input is stdin: stdin.readText(), stdin.lineSequence()", nil) end
    local h, w, m, no = hold(path, true, nil, {kind = "open", mode = "<"}) if not h then return nil, w, m, no end
    local w2, m2, n2 = ask("open", {path = path, real = real(h), mode = "<"}, path) if w2 then h:close() return nil, w2, m2, n2 end
    if regular then
      local st, msg, en = h:stat(true)
      if not st then h:close() return bad(path, msg, en) end
      if st.type ~= "f" then h:close() return why("other", path, "copyRecursively accepts regular files, directories and symlinks", EINVAL) end end
    local fd, msg, en = h:open("r") h:close()
    if not fd then return bad(path, msg, en) end
    local st = dfs.fstat2(fd)
    if st and st.type == "d" then
      dfs.closefd(fd)
      return why("other", path, "is a directory; listFiles() or walk() read one", EISDIR)
    end
    return fd, st end
  function fs.read(path, max)
    local fd, w, m, no = ropen(path) if not fd then return nil, w, m, no end
    local lim = cap(max) local s, msg, en = dfs.readall(fd, lim) dfs.closefd(fd)
    if s == nil then
      if msg == "tooLarge" then
        return why("tooLarge", path, "the file is larger than " .. lim .. " bytes; read it as lines (lineSequence()), or raise the cap: maxSize = n", nil)
      end
      return bad(path, msg, en)
    end
    return s end
  -- readers: lineSequence's source, a batch of lines a call; each also an owned object of this side
  local readers, nr = {}, 0
  local function rclose(id) local r = readers[id] if not r then return end readers[id] = nil
    if r.reg then M.disown(r.reg, r) end if r.fd then dfs.closefd(r.fd) r.fd = nil end if r.ctx then r.ctx:close() r.ctx = nil end end
  -- raw: lnext gives the text as it comes (one piece a call, decoded), for a reader that finds its own line ends (CSV,
  -- where a quoted cell holds a CR or CRLF as it is)
  function fs.lopen(path, cname, raw)
    if cname ~= nil and not CODECS[cname] then return nil, "other", "lineSequence: the codec is \"zstd\" or \"gzip\", not " .. tostring(cname), nil end
    local fd, w, m, no = ropen(path) if not fd then return nil, w, m, no end
    local ctx if cname then local e ctx, e = codec(cname, "d") if not ctx then dfs.closefd(fd) return nil, "other", path .. ": " .. tostring(e) end end
    nr = nr + 1 local id = nr
    local r = {fd = fd, ctx = ctx, parts = {}, plen = 0, path = path, cname = cname, raw = raw == true}
    readers[id] = r r.reg = M.own(r, function() rclose(id) end)
    return id end
  -- more raw text (decoded when there is a codec), or nil and the failure; at the end "" and r.eof
  local function more(r)
    local raw
    if r.pend then raw, r.pend = r.pend, nil
    else local msg, en raw, msg, en = dfs.read(r.fd, BATCH) if raw == nil then return bad(r.path, msg, en) end
      if raw == "" then
        if r.ctx then local t, w, m = r.ctx:finish() r.ctx:close() r.ctx = nil
          if t == nil then return cbad(r.cname, w, m, nil, r.path) end raw = t end
        r.eof = true end end
    if r.ctx and raw ~= "" or (r.ctx and r.flush) then
      local t, used, m = r.ctx:feed(raw, BATCH * 4, true)
      if t == nil then return cbad(r.cname, used, m, nil, r.path) end
      r.flush = nil
      if used < #raw then r.pend = raw:sub(used + 1) elseif #t >= BATCH * 4 then r.pend, r.flush = "", true end
      raw = t end
    if r.skipnl and raw ~= "" then if raw:byte(1) == 10 then raw = raw:sub(2) end r.skipnl = nil end
    return raw end
  -- the next lines: a list (one line at least), or nil at the end; a line ends at LF, CRLF or CR, as in s.lines().
  -- Text without a line end waits in pieces (r.parts), so a long line costs its length once
  function fs.lnext(id)
    local r = readers[id] if not r then return nil, "other", "the line source is closed" end
    if r.raw then
      while true do
        if r.eof and not r.pend then rclose(id) return nil end
        local raw, w, m, no = more(r) if raw == nil then rclose(id) return nil, w, m, no end
        if raw ~= "" then local l = newlist(1) l.n = 1 l[1] = raw return l end end end
    while true do
      if r.eof and not r.pend then
        if r.plen == 0 then rclose(id) return nil end
        local b = concat(r.parts) r.parts, r.plen = {}, 0 return M.SM.lines(b) end
      local raw, w, m, no = more(r) if raw == nil then rclose(id) return nil, w, m, no end
      if raw:find("[\r\n]") then
        local last = #raw while true do local c = byte(raw, last) if c == 10 or c == 13 then break end last = last - 1 end
        local p = r.parts p[#p + 1] = raw:sub(1, last)
        local rest = raw:sub(last + 1) r.parts, r.plen = {rest}, #rest
        if last == #raw and byte(raw, last) == 13 then r.skipnl = true end
        return M.SM.lines(concat(p)) end
      if raw ~= "" then r.parts[#r.parts + 1] = raw r.plen = r.plen + #raw end
      if r.plen > MAXSTR then rclose(id) return why("tooLarge", r.path, "a line is longer than " .. MAXSTR .. " bytes", nil) end end end
  function fs.lclose(id) rclose(id) return true end
  -- writing ---------------------------------------------------------------------------------------
  -- /dev/stdout, /dev/stderr, /dev/fd/N: the strand's own descriptor, written in place
  local function devfd(path) if path == "/dev/stdout" then return 1 elseif path == "/dev/stderr" then return 2 end
    local n = path:match("^/dev/fd/(%d+)$") or path:match("^/proc/self/fd/(%d+)$") return n and math.tointeger(tonumber(n)) end
  -- a writer: begin, then put, then commit or abort. mode "w" (atomic unless atomic = false) or "a" (append).
  -- Every writer is an owned object from its first descriptor on, so an error anywhere leaves nothing open.
  -- o.prepaid: bytes of the write budget already taken for the text (a known size, taken before the target is touched)
  local W = {} W.__index = W
  local function notatomic(path, what) return why("notAtomic", path, what .. "; to write in place anyway: atomic = false", nil) end
  local function refund(n) if n > 0 and vp.untrusted() then dfs.budget(-n, -1) end end
  local function begin(path, mode, o)
    local w0 = setmetatable({path = path, n = 0, mode = o.mode, prepaid = o.prepaid or 0}, W)
    local function own() w0.reg = M.own(w0, function() w0:abort() end) end
    local function fail(a, b, c, d) w0:abort() return a, b, c, d end
    local excl = o.overwrite == false
    local dfd = not excl and not o.held and devfd(path)
    if dfd then
      -- a copy of the script's descriptor (0 to 511, open), asked about as what it is, before a byte goes to it
      local fd, ident, en = dfs.borrow(dfd) if not fd then return bad(path, ident, en) end
      w0.fd, w0.inplace = fd, true own()
      local w2, m2, n2 = ask("open", {path = path, real = ident, mode = mode == "a" and ">>" or ">"}, path) if w2 then return fail(nil, w2, m2, n2) end
      if M.hostflush then M.hostflush() end
      return w0 end
    local h, w, m, no = o.held
    if not h then
      h, w, m, no = hold(path, not excl, nil, {kind = "open", mode = mode == "a" and ">>" or ">", excl = excl or nil})
      if not h then return nil, w, m, no end end
    w0.h = h own()
    local w2, m2, n2 = ask("open", {path = path, real = real(h), mode = mode == "a" and ">>" or ">", excl = excl or nil}, path)
    if w2 then
      return fail(nil, w2, m2, n2)
    end
    if mode == "a" then local fd, msg, en = h:open("wac", 438) if not fd then return fail(bad(path, msg, en)) end w0.fd, w0.inplace = fd, true return w0 end
    if o.atomic == false then
      local fd, msg, en = h:open(excl and "wx" or "wct", 438)
      if not fd then
        return fail(bad(path, msg, en))
      end w0.fd, w0.inplace = fd, true
      return w0
    end
    -- atomic (spec/16 §3.3): the target is opened first, without truncating it: its errors are >'s. An exclusive
    -- write never opens what is there, a FIFO or device included (an open and close would end a FIFO's reader)
    if excl and h:stat(true) then return fail(bad(path, "File exists; to replace it: overwrite = true", EEXIST)) end
    local old, msg, en
    if excl then en = ENOENT else old, msg, en = h:open("wn") end
    local st
    if old then w0.old = old st = dfs.fstat2(old)
      if st.type == "c" or st.type == "p" or st.type == "s" then dfs.blocking(old) w0.fd, w0.old, w0.inplace = old, nil, true return w0 end
      if st.type == "d" then return fail(why("other", path, "is a directory", EISDIR)) end
    elseif en == ENXIO then
      local fd, msg2, en2 = h:open("w") if not fd then return fail(bad(path, msg2, en2)) end w0.fd, w0.inplace = fd, true return w0
    elseif en == ETXTBSY then old = h:open("r") if old then w0.old = old st = dfs.fstat2(old) end
    elseif en ~= ENOENT then return fail(bad(path, msg, en)) end
    if st and st.nlink > 1 then return fail(notatomic(path, "the file has " .. st.nlink .. " hard links, which a rename would break")) end
    local tfd, th, td = h:temp(old and 384 or 438)
    if not tfd then
      if old and (td == EACCES or td == EPERM) then
        return fail(notatomic(path, "the directory does not let a new file be made beside it (" .. tostring(th) .. "), though the file is writable"))
      end
      return fail(bad(path, th, td)) end
    w0.fd, w0.th, w0.td, w0.excl, w0.durable = tfd, th, td, excl, o.durable
    return w0 end
  function W:put(s)
    if #s == 0 then return true end
    local pre = self.prepaid if pre > #s then pre = #s end self.prepaid = self.prepaid - pre
    if #s > pre then local ok, w, m, no = budget(#s - pre, self.path) if not ok then refund(pre) return nil, w, m, no end end
    -- what was not written goes back to the budget
    local r, msg, en, done = dfs.write(self.fd, s) if not r then refund(#s - (done or 0)) return bad(self.path, msg, en) end
    self.n = self.n + #s return true end
  function W:abort()
    if self.reg then M.disown(self.reg, self) self.reg = nil end
    refund(self.prepaid) self.prepaid = 0
    if self.fd then dfs.closefd(self.fd) end self.fd = nil
    if self.old then dfs.closefd(self.old) self.old = nil end
    if self.th then self.th:unlink() self.th:close() self.th = nil end
    if self.td then self.td:unlink(true) self.td:close() self.td = nil end
    if self.h then self.h:close() self.h = nil end end
  function W:commit()
    local path = self.path
    refund(self.prepaid) self.prepaid = 0
    if self.inplace then
      if self.reg then M.disown(self.reg, self) self.reg = nil end
      local fd = self.fd self.fd = nil
      local ok, msg, en = true
      if fd then if self.mode and self.h then dfs.fchmod(fd, self.mode) end ok, msg, en = dfs.closefd(fd) end
      if self.h then self.h:close() self.h = nil end
      if not ok then return bad(path, msg, en) end return self.n end
    local function fail(w, m, no) self:abort() return nil, w, m, no end
    -- the replaced file's owner, extended attributes and mode (spec/16 §3.3 step 5), then the sync: the data and,
    -- durable, the metadata just set too
    if self.old then
      local k, kmsg = dfs.keepid(self.fd, self.old)
      if not k then
        local _, w, m = notatomic(path, kmsg)
        return fail(w, m)
      end dfs.closefd(self.old) self.old = nil
    end
    if self.mode then dfs.fchmod(self.fd, self.mode) end
    local ok, msg, en = (self.durable and dfs.fsync or dfs.fdatasync)(self.fd)
    if not ok then
      return fail(WHY[en] or "other", path .. ": " .. tostring(msg), en)
    end
    local fd = self.fd self.fd = nil ok, msg, en = dfs.closefd(fd) if not ok then return fail(WHY[en] or "other", path .. ": " .. tostring(msg), en) end
    if self.excl then
      ok, msg, en = dfs.renameh(self.th, self.h, true)
      if not ok and en == EINVAL then ok, msg, en = dfs.linkh(self.th, self.h)
        if ok then
          self.th:unlink()
        elseif en ~= EEXIST then
          local _, w, m = notatomic(path, "the file system can neither rename without replacing nor link (" .. tostring(msg) .. ")")
          return fail(w, m)
        end
      end
    else ok, msg, en = dfs.renameh(self.th, self.h, false) end
    if not ok then
      if en == EBUSY then local _, w, m = notatomic(path, "the file cannot be replaced by a rename (a bind mount?)") return fail(w, m) end
      if en == EEXIST then return fail("exists", path .. ": File exists; to replace it: overwrite = true", en) end
      return fail(WHY[en] or "other", path .. ": " .. tostring(msg), en) end
    if self.reg then M.disown(self.reg, self) self.reg = nil end
    self.th:close() self.th = nil
    self.td:unlink(true) self.td:close() self.td = nil
    -- durable: the rename is on disk only when the directory is synced; a failure there is said, not hidden
    if self.durable then ok, msg, en = self.h:fsyncdir()
      if not ok then
        self.h:close() self.h = nil
        return why("other", path, "it was replaced, but the directory could not be synced, so the change may not survive a crash (" .. tostring(msg) .. ")", en)
      end
    end
    self.h:close() self.h = nil
    return self.n end
  -- write(path, text, mode, atomic, durable, overwrite) -> bytes written. The budget for the text is taken first,
  -- before the target is opened (a truncating open included)
  function fs.write(path, s, mode, atomic, durable, overwrite)
    if type(s) ~= "string" then return nil, "other", path .. ": the text to write is " .. type(s) .. ", not text", nil end
    local ok0, a0, b0, c0 = budget(#s, path) if not ok0 then return nil, a0, b0, c0 end
    local w, a, b, c = begin(path, mode, {atomic = atomic, durable = durable, overwrite = overwrite, prepaid = #s})
    if not w then
      refund(#s)
      return nil, a, b, c
    end
    local ok, e1, e2, e3 = w:put(s) if not ok then w:abort() return nil, e1, e2, e3 end
    return w:commit() end
  -- useWriter: an open writer by number, through a codec or not
  local writers, nw = {}, 0
  function fs.wopen(path, cname, atomic, durable, level, append, overwrite)
    if cname ~= nil and not CODECS[cname] then return nil, "other", "useWriter: the codec is \"zstd\" or \"gzip\", not " .. tostring(cname), nil end
    local ctx if cname then local e ctx, e = codec(cname, "c", level) if not ctx then return nil, "other", path .. ": " .. tostring(e) end end
    local w, a, b, c = begin(path, append and "a" or "w", {atomic = atomic, durable = durable, overwrite = overwrite})
    if not w then
      if ctx then
        ctx:close()
      end
      return nil, a, b, c
    end
    nw = nw + 1 writers[nw] = {w = w, ctx = ctx, cname = cname, path = path} return nw end
  -- a failed write ends the writer: the target is left as it was, the codec closed
  local function wfail(id, x, ...) writers[id] = nil x.w:abort() if x.ctx then x.ctx:close() end return nil, ... end
  function fs.wput(id, s) local x = writers[id] if not x then return nil, "other", "the writer is closed" end
    if x.ctx then
      local t, w2, m2 = x.ctx:feed(s)
      if t == nil then
        return wfail(id, x, "other", x.path .. ": " .. x.cname .. ": " .. tostring(m2 or w2), nil)
      end s = t
    end
    local ok, a, b, c = x.w:put(s) if not ok then return wfail(id, x, a, b, c) end return true end
  function fs.wclose(id, commit) local x = writers[id] if not x then return true end writers[id] = nil
    if not commit then x.w:abort() if x.ctx then x.ctx:close() end return true end
    if x.ctx then
      local t, w2, m2 = x.ctx:finish() x.ctx:close()
      if t == nil then
        x.w:abort()
        return nil, "other", x.path .. ": " .. x.cname .. ": " .. tostring(m2 or w2), nil
      end
      local ok, a, b, c = x.w:put(t) if not ok then x.w:abort() return nil, a, b, c end end
    return x.w:commit() end
  -- from a file to a file, streamed; the target is written as any write is (atomic)
  local function stream(src, dst, o, fn)
    local fd, w, m, no = ropen(src, o.held ~= nil) if not fd then return nil, w, m, no end
    local wr, a, b, c = begin(dst, "w", o) if not wr then dfs.closefd(fd) return nil, a, b, c end
    local ok, e1, e2, e3 = fn(fd, wr)
    dfs.closefd(fd)
    if not ok then wr:abort() return nil, e1, e2, e3 end
    return wr:commit() end
  -- copyTo: the bytes and the mode (not times or owner)
  local function copy(src, dst, overwrite, held)
    local sst, w, m, no = statof(src, true) if not sst then return nil, w, m, no end
    if sst.type == "d" then return why("other", src, "is a directory; copyRecursively(dst) copies a tree", EISDIR) end
    return stream(src, dst, {overwrite = overwrite, mode = sst.mode, held = held}, function(fd, wr)
      if wr.inplace or vp.untrusted() then
        while true do local s, msg, en = dfs.read(fd, 1 << 17) if not s then return bad(src, msg, en) end if s == "" then return true end
          local ok, a, b, c = wr:put(s) if not ok then return nil, a, b, c end end end
      local n, msg, en = dfs.copy(fd, wr.fd) if not n then return bad(dst, msg, en) end wr.n = n
      return true end) end
  function fs.copy(src, dst, overwrite) return copy(src, dst, overwrite) end
  function fs.codec(src, dst, cname, mode, level, max, overwrite, window)
    local ctx, e = codec(cname, mode, mode == "d" and window or level) if not ctx then return nil, "other", src .. ": " .. tostring(e) end
    local lim = cap(max) local made = 0
    local r, a, b, c = stream(src, dst, {overwrite = overwrite}, function(fd, wr)
      while true do local s, msg, en = dfs.read(fd, 1 << 17) if not s then return bad(src, msg, en) end
        if s == "" then local t, w2, m2 = ctx:finish()
          if t == nil then return cbad(cname, w2, m2, window, src) end
          return wr:put(t) end
        local t, w2, m2 = ctx:feed(s, mode == "d" and lim - made or -1)
        if t == nil then
          if w2 == "tooLarge" then return why("tooLarge", src, "decompressed, it is larger than " .. lim .. " bytes; raise the cap: maxSize = n", nil) end
          return cbad(cname, w2, m2, window, src) end
        made = made + #t
        local ok, a1, b1, c1 = wr:put(t) if not ok then return nil, a1, b1, c1 end end end)
    ctx:close() return r, a, b, c end
  -- in memory: x.zstd(), x.gzip(), b.unzstd(maxSize), b.gunzip(maxSize); bad data is "baddata" (a ParseFailure in dfile)
  function fs.pack(cname, s, level)
    local ctx, e = codec(cname, "c", level) if not ctx then return nil, "other", tostring(e) end
    local a = ctx:feed(s) local b = ctx:finish() ctx:close()
    if #a + #b > MAXSTR then return nil, "tooLarge", cname .. ": the result would be longer than " .. MAXSTR .. " bytes" end
    return a .. b end
  function fs.unpack(cname, s, max, window)
    local un = cname == "zstd" and "unzstd" or "gunzip"
    local lim = cap(max)
    local ctx, e = codec(cname, "d", window) if not ctx then return nil, "other", tostring(e) end
    local t, w, m = ctx:feed(s, lim)
    if t == nil then ctx:close()
      if w == "tooLarge" then return nil, "tooLarge", un .. ": decompressed, the data is larger than " .. lim .. " bytes; raise the cap: maxSize = n" end
      return nil, w == "window" and "other" or "baddata", un .. ": " .. cwhy(cname, w, m, window) end
    local f, w2, m2 = ctx:finish() ctx:close()
    if f == nil then return nil, w2 == "window" and "other" or "baddata", un .. ": " .. cwhy(cname, w2, m2, window) end
    return t end
  -- changes ---------------------------------------------------------------------------------------
  local function change(path, op, follow, extra)
    local ev = {kind = "fs", op = op} for k, v in pairs(extra or {}) do ev[k] = v end
    local h, w, m, no = hold(path, follow, nil, ev) if not h then return nil, w, m, no end
    ev.path, ev.real = path, real(h)
    local w2, m2, n2 = ask("fs", ev, path) if w2 then h:close() return nil, w2, m2, n2 end
    return h end
  function fs.delete(path)
    local h, w, m, no = hold(path, false, nil, {kind = "fs", op = "unlink"}) if not h then return nil, w, m, no end
    local st, msg, en = h:stat(true) if not st then h:close() return bad(path, msg, en) end
    if st.type ~= "d" and byte(path, -1) == 47 then h:close() return bad(path, "Not a directory", ENOTDIR) end
    local op = st.type == "d" and "rmdir" or "unlink"
    local w2, m2, n2 = ask("fs", {op = op, path = path, real = real(h)}, path) if w2 then h:close() return nil, w2, m2, n2 end
    local ok ok, msg, en = h:unlink(op == "rmdir") h:close()
    if not ok then
      if en == ENOTEMPTY or en == EEXIST then
        return why("notEmpty", path, "the directory is not empty; deleteRecursively() removes a tree", ENOTEMPTY)
      end
      return bad(path, msg, en)
    end
    return true end
  -- deleteRecursively: never /, the cwd or one of its parents; false when there was nothing. rmheld removes what h
  -- holds (r: its real path), now or at the end (deleteOnExit), with the same guards
  local function rmheld(h, path, r)
    local st, msg, en = h:stat(true) if not st then if en == ENOENT then return false end return bad(path, msg, en) end
    if st.type ~= "d" and #path > 1 and byte(path, -1) == 47 then return bad(path, "Not a directory", ENOTDIR) end
    if st.type == "d" then
      local c = vp.getcwd() or ""
      if r == "/" or c == r or c:sub(1, #r + 1) == r .. "/" then
        return why("other", path, "deleteRecursively refuses " .. (r == "/" and "the root directory" or "the current directory and its parents"), nil)
      end
    end
    local n, msg2, en2, where = h:rmtree()
    if not n then if en2 == ENOENT and (where == nil or where == "") then return false end
      return why(en2 == EXDEV and "crossDevice" or WHY[en2] or "other", path, (where and where ~= "" and "at " .. where .. ": " or "")
          .. (en2 == ESTALE and "it was replaced while the policy was asked; nothing more was removed" or tostring(msg2))
          .. (en2 == EXDEV and "; deleteRecursively does not cross into another file system" or ""), en2)
    end
    return true end
  -- A final dot component resolves the preceding link before the entry can be held.
  local function rmhold(path)
    if path:find("/%.%.?/*$") then return why("other", path, "recursive deletion refuses a final '.' or '..'; name the entry itself", EINVAL) end
    return hold(path, false, nil, {kind = "fs", op = "rmtree"}) end
  function fs.rmtree(path)
    local h, w, m, no = rmhold(path) if not h then if no == ENOENT then return false end return nil, w, m, no end
    local r = real(h)
    if r == "/" then h:close() return why("other", path, "deleteRecursively refuses the root directory", nil) end
    local w2, m2, n2 = ask("fs", {op = "rmtree", path = path, real = r}, path) if w2 then h:close() return nil, w2, m2, n2 end
    local a, b, c, d = rmheld(h, path, r) h:close() return a, b, c, d end
  function fs.mkdir(path, mode)
    local h, w, m, no = change(path, "mkdir", false, {mode = mode and ("%o"):format(mode) or nil}) if not h then return nil, w, m, no end
    local ok, msg, en = h:mkdir(mode or 511) h:close() if not ok then return bad(path, msg, en) end return true end
  -- mkdirs: each missing directory from the top; one that is there already is fine
  function fs.mkdirs(path)
    local parts, acc = {}, path:sub(1, 1) == "/" and "/" or ""
    for seg in path:gmatch("[^/]+") do acc = (acc == "" or acc == "/") and acc .. seg or acc .. "/" .. seg parts[#parts + 1] = acc end
    for _, p in ipairs(parts) do
      local st, w, m, no = statof(p, true)
      if st and st.type ~= "d" then return why("notDirectory", p, "is not a directory", ENOTDIR) end
      if not st then if no ~= ENOENT then return nil, w, m, no end
        local ok, w2, m2, n2 = fs.mkdir(p) if not ok and n2 ~= EEXIST then return nil, w2, m2, n2 end end end
    return true end
  -- touch: a new empty file (an open event, exclusive), or a new time for one that is there (fs utime)
  function fs.touch(path)
    local st, w, m, no = statof(path, true)
    if not st then if no ~= ENOENT then return nil, w, m, no end
      local h, w2, m2, n2 = hold(path, true, nil, {kind = "open", mode = ">", excl = true}) if not h then return nil, w2, m2, n2 end
      local w3, m3, n3 = ask("open", {path = path, real = real(h), mode = ">", excl = true}, path) if w3 then h:close() return nil, w3, m3, n3 end
      local fd, msg, en = h:open("wx", 438) h:close()
      -- created meanwhile: as asked, never opened; it gets a new time instead
      if not fd then if en == EEXIST then return fs.utime(path) end return bad(path, msg, en) end dfs.closefd(fd) return true end
    return fs.utime(path) end
  function fs.utime(path, sec, ns)
    local h, w, m, no = change(path, "utime", true) if not h then return nil, w, m, no end
    local ok, msg, en = h:utime(sec, ns or 0) h:close() if not ok then return bad(path, msg, en) end return true end
  function fs.chmod(path, mode)
    local h, w, m, no = change(path, "chmod", true, {mode = ("%o"):format(mode)}) if not h then return nil, w, m, no end
    local ok, msg, en = h:chmod(mode) h:close() if not ok then return bad(path, msg, en) end return true end
  function fs.symlink(path, target)
    local h, w, m, no = change(path, "symlink", false, {to = target, toReal = target}) if not h then return nil, w, m, no end
    local ok, msg, en = h:symlink(target) h:close() if not ok then return bad(path, msg, en) end return true end
  function fs.readlink(path)
    local h, w, m, no = hold(path, false, "look", {kind = "look", op = "stat"}) if not h then return nil, w, m, no end
    local w2, m2, n2 = ask("look", {op = "stat", path = path, real = real(h)}, path) if w2 then h:close() return nil, w2, m2, n2 end
    local t, msg, en = h:readlink() h:close() if not t then return bad(path, msg, en) end return t end
  function fs.move(src, dst, overwrite)
    local a, w, m, no = hold(src, false, nil, {kind = "fs", op = "rename", to = dst}) if not a then return nil, w, m, no end
    local b, msg1, n1 = dfs.hold(dst, false)
    if not b then local w3, m3, n3 = lexask(dst, n1, {kind = "fs", op = "rename", path = src, real = real(a), to = dst}, "toReal") a:close()
      if w3 then return nil, w3, m3, n3 end return bad(dst, msg1, n1) end
    local w2, m2, n2 = ask("fs", {op = "rename", path = src, real = real(a), to = dst, toReal = real(b)}, src)
    if w2 then
      a:close() b:close()
      return nil, w2, m2, n2
    end
    local ok, msg, en = dfs.renameh(a, b, not overwrite)
    -- no RENAME_NOREPLACE here: a link and an unlink, which never replace (not for a directory)
    if not ok and not overwrite and en == EINVAL then
      ok, msg, en = dfs.linkh(a, b)
      if ok then a:unlink()
    elseif en ~= EEXIST then
      a:close() b:close()
      return why("other", src, "the file system cannot move without replacing (" .. tostring(msg) .. "); to replace: overwrite = true", en)
    end
  end
    a:close() b:close()
    if not ok then
      if en == EXDEV then
        return why("crossDevice", src, "moveTo cannot cross file systems; copy it, then delete it: f.copyTo(dst) and f.delete() (or write a temporary beside the target: File.createTemp(dir = target.parent))", EXDEV)
      end
      if en == EEXIST then return bad(dst, "File exists; to replace it: overwrite = true", EEXIST) end
      return bad(src, msg, en) end
    return true end
  -- the prelude's glob(p) with **: the look event of a glob (spec/16 §9.1), before any directory is read
  function fs.globask(p) local w, m, no = ask("look", {op = "glob", path = p}, "glob: " .. p) if w then return nil, w, m, no end return true end
  -- listing: the names of a directory in byte order, each "name\0type" (f d l p c b s); one look event, op dir
  function fs.list(path)
    local h, w, m, no = hold(path, true, "look", {kind = "look", op = "dir"}) if not h then return nil, w, m, no end
    local w2, m2, n2 = ask("look", {op = "dir", path = path, real = real(h)}, path) if w2 then h:close() return nil, w2, m2, n2 end
    local l, msg, en = h:list() h:close()
    if not l then return bad(path, msg, en) end
    local o = newlist(#l) for i, e in ipairs(l) do o[i] = e[1] .. "\0" .. e[2] end return o end
  -- A replacement link is staged beside the destination, after both policy decisions.
  local function copylink(src, dst, h, replace)
    local target, w, m, no = fs.readlink(src) if not target then return nil, w, m, no, src end
    if replace then
      w, m, no = ask("fs", {op = "unlink", path = dst, real = real(h)}, dst) if w then return nil, w, m, no end end
    w, m, no = ask("fs", {op = "symlink", path = dst, real = real(h), to = target, toReal = target}, dst)
    if w then return nil, w, m, no end
    local ok, msg, en
    if replace then
      local fd, th, td = h:temp(384) if not fd then return bad(dst, th, td) end
      local tmp = setmetatable({th = th, td = td, prepaid = 0}, W)
      tmp.reg = M.own(tmp, function() tmp:abort() end)
      ok, msg, en = dfs.closefd(fd)
      if ok then ok, msg, en = th:unlink() end
      if ok then ok, msg, en = th:symlink(target) end
      if ok then ok, msg, en = h:same() end
      if ok then ok, msg, en = dfs.renameh(th, h, false) end
      tmp:abort()
    else ok, msg, en = h:symlink(target) end
    if not ok then return bad(dst, msg, en) end return true end
  -- Hold each destination directory across its children. Only the root has a path to resolve.
  -- Below CPDEEP levels a directory lets go of its own while a subdirectory is copied, and that one hands it back,
  -- held again through ".." and checked to be the same directory: the descriptors in use stay bounded however deep.
  local CPDEEP = 16
  local box = {__close = function(b) if b.h then b.h:close() end end}
  function fs.copytree(src, dst, typ, overwrite, root)
    local function one(from, to, kind, parent, name, depth, pid)
      local entry, w, m, no
      if parent then
        entry, m, no = dfs.hold(name, false, false, parent)
        if not entry then return bad(to, m, no) end
        if pid then parent:close() end
      else
        -- A final /. must leave the copy root itself visible to the no-follow check.
        local path = to
        if kind == "dir" then
          while path:find("/%./*$") do path = path:gsub("/%./*$", "/") end end
        entry, w, m, no = hold(path, false, nil, {kind = "look", op = "stat"})
        if not entry then return nil, w, m, no end end
      local h <close> = entry
      w, m, no = ask("look", {op = "stat", path = to, real = real(h)}, to)
      if w then return nil, w, m, no end
      local st, msg, en = h:stat(true)
      if not st and en ~= ENOENT then return bad(to, msg, en) end
      if st and st.dev .. ":" .. st.ino == root then return why("other", to, "copyRecursively would replace its source", EINVAL) end
      if kind == "symlink" or kind == "l" then return copylink(from, to, h, overwrite and st and st.type == "l") end
      if st and st.type == "l" then return bad(to, "copyRecursively refuses a destination symlink", EEXIST) end
      if kind ~= "dir" and kind ~= "d" then return copy(from, to, overwrite, h) end
      if not st then
        w, m, no = ask("fs", {op = "mkdir", path = to, real = real(h)}, to) if w then return nil, w, m, no end
        local ok, e, n = h:mkdir(511, true) if not ok then return bad(to, e, n) end
      elseif st.type ~= "d" then return bad(to, "File exists", EEXIST) end
      -- Keep only the directory itself while visiting its children.
      local held, err, num = h:dir(true)
      if not held then return bad(to, err, num) end
      local dir <close> = setmetatable({h = held}, box)
      h:close()
      depth = depth or 0
      local me = depth >= CPDEEP and held:stat(true)
      local list, a, b, c = fs.list(from) if not list then return nil, a, b, c, from end
      for i = 1, list.n do
        local child, t = list[i]:match("^(.*)%z(.)$")
        local dest = to:gsub("/+$", "") .. "/" .. child
        local id = me and t == "d" and me or nil
        local ok, e, text, n, path = one(from:gsub("/+$", "") .. "/" .. child, dest, t, dir.h, child, depth + 1, id)
        if not ok then return nil, e, text, n, path or dest end
        if id then dir.h = e end end
      if pid then
        local up, e, n = dir.h:sub("..", pid.dev, pid.ino)
        if not up then return bad(to, "the directory above moved during the copy: " .. tostring(e), n) end
        return true, up end
      return true end
    return one(src, dst, typ) end
  -- temporary files and directories: owned objects of this side, removed however the script ends
  local function tmpdir() local v = R.cur and R.cur.vars.TMPDIR local t = v and v.x and v.v if type(t) ~= "string" or t == "" then t = "/tmp" end return t end
  local A = "abcdefghijklmnopqrstuvwxyz0123456789"
  local function rnd() local s = require("dsort").getrandom(8)
    local o = {} for i = 1, 8 do local b = s:byte(i) o[i] = A:sub(b % 36 + 1, b % 36 + 1) end return concat(o) end
  -- removed at the end: the entry held now (its directory and its identity), never the name looked up again
  local function owndelete(h, p) local r = real(h) M.own(h, function() rmheld(h, p, r) h:close() end) return true end
  -- deleteOnExit: asked now as the removal it will be (fs rmtree)
  function fs.owndelete(p)
    local h, w, m, no = rmhold(p) if not h then if no == ENOENT then return true end return nil, w, m, no end
    local w2, m2, n2 = ask("fs", {op = "rmtree", path = p, real = real(h)}, p) if w2 then h:close() return nil, w2, m2, n2 end
    local ok, msg, en = h:same()
    if not ok then h:close() if en == ESTALE or en == ENOENT then return true end return bad(p, msg, en) end
    return owndelete(h, p) end
  -- Keep the held directory on this side of the bridge until the block ends.
  local temps, nt = {}, 0
  function fs.tempclose(id)
    local t = temps[id] if not t then return true end
    local h, p = t.h, t.path
    local ok, msg, en = h:same()
    if ok then
      local w, m, no = ask("fs", {op = "rmtree", path = p, real = real(h)}, p) if w then return nil, w, m, no end
      local done, a, b, c = rmheld(h, p, real(h))
      if done == nil and c ~= ESTALE then return nil, a, b, c end
    elseif en ~= ENOENT and en ~= ESTALE then return bad(p, msg, en) end
    temps[id] = nil M.disown(t.reg, h) h:close()
    return true end
  function fs.temp(prefix, suffix, dir, isdir, scoped)
    dir = dir or tmpdir()
    for _ = 1, 50 do
      local p = dir .. "/" .. prefix .. rnd() .. suffix
      local h, w, m, no = hold(p, false, nil, isdir and {kind = "fs", op = "mkdir", mode = "700"} or {kind = "open", mode = ">", excl = true})
      if not h then
        return nil, w, m, no
      end
      local ok, msg, en, fd
      if isdir then
        local w2, m2, n2 = ask("fs", {op = "mkdir", path = p, real = real(h), mode = "700"}, p) if w2 then h:close() return nil, w2, m2, n2 end
        ok, msg, en = h:mkdir(448, true)
        if ok then
          if not scoped then owndelete(h, p) return p end
          nt = nt + 1 local id = nt
          local reg = M.own(h, function() temps[id] = nil rmheld(h, p, real(h)) h:close() end)
          temps[id] = {h = h, path = p, reg = reg}
          return p, id end
      else
        local w2, m2, n2 = ask("open", {path = p, real = real(h), mode = ">", excl = true}, p) if w2 then h:close() return nil, w2, m2, n2 end
        fd, msg, en = h:open("wx", 384) ok = fd ~= nil end
      h:close()
      if ok then
        -- held with its identity for the removal; a file is still open, so the hold must be the file made here
        local h2, w3, m3, n3 = hold(p, false) if not h2 then if fd then dfs.closefd(fd) end return nil, w3, m3, n3 end
        if fd then local a, b = dfs.fstat2(fd), h2:stat(true) dfs.closefd(fd)
          if not (a and b and a.ino == b.ino and a.dev == b.dev) then
            h2:close()
            return why("other", p, "the new temporary file was replaced before it was held; it is left there", ESTALE)
          end
        end
        owndelete(h2, p) return p end
      if en ~= EEXIST then return bad(p, msg, en) end end
    return why("other", dir, "no free name for a temporary file", EEXIST) end
  -- f.sha256(): the hex digest of the file's bytes
  function fs.sha256(path)
    local s, w, m, no = fs.digest(path, "sha256")
    if not s then
      return nil, w, m, no
    end
    return (s:gsub(".", function(c)
      return ("%02x"):format(c:byte())
    end))
  end
  -- digest(alg, File) and hmac's message (spec/16 §6.1): the file streamed through dhash, any size; the open is an
  -- open event (mode <) as for any read. -> raw bytes, or nil, why, message, errno
  function fs.digest(path, alg, key)
    local h, e = require("dhash").new(alg, key) if not h then return nil, "other", e end
    local fd, w, m, no = ropen(path) if not fd then return nil, w, m, no end
    while true do
      local s, msg, en = dfs.read(fd, 1 << 17)
      if not s then dfs.closefd(fd) return bad(path, msg, en) end
      if s == "" then break end
      h:update(s) end
    dfs.closefd(fd) return h:finish() end
  -- f.crc32(): the file streamed through zlib's crc32, any size -> an Int
  function fs.crc32(path)
    local fd, w, m, no = ropen(path) if not fd then return nil, w, m, no end
    local z, c = require("dgz"), 0
    while true do
      local s, msg, en = dfs.read(fd, 1 << 17)
      if not s then dfs.closefd(fd) return bad(path, msg, en) end
      if s == "" then break end
      c = z.crc32(s, c) end
    dfs.closefd(fd) return c end
  return function(op, ...) local f = fs[op] if not f then return nil, "other", "no such file operation: " .. tostring(op) end return f(...) end
end

-- SPDX-License-Identifier: MIT
-- Hold descriptors throughout, including when opening for update. Never
-- resolve a user path a second time.
local M = {}
local function path(fd)
  return "/proc/thread-self/fd/" .. fd
end
local function release(h)
  if h.fd then vp.close(h.fd) end
  h.fd = nil
  if h.cleanup then h.cleanup() h.cleanup=nil end
end
local guard = {__gc=release, __close=release}
M.release = release

function M.track(P,cleanup)
  local h = setmetatable({},guard)
  if not P.files then
    P.files = setmetatable({}, {__mode="k"})
    function P.close_files()
      for handle in pairs(P.files) do release(handle) end
    end
  end
  P.files[h] = true
  h.cleanup=cleanup
  return h
end

-- Gives the file that fd is open on the size n, through fd itself: what fd may not do fails, and a failure leaves the
-- file as it was. A policy was told ">>" for a descriptor that only appends: nothing that was there changes. Cutting or
-- extending the file is more than that, so it is asked as a write of its own. Every other writer was told as ">" or "<>"
-- at its open, and a descriptor for reading gets EINVAL. name: the file as the program knows it
function M.resize(P,fd,n,name)
  local function check(value,msg,num,file)
    if value then return value end
    local e = P.make_exception(P.builtins.OSError,{num,msg})
    e.attrs.errno,e.attrs.strerror,e.attrs.filename = num,msg,file or P.none
    e.file_error = true
    P.raise(e)
  end
  if n < 0 then check(nil,vp.strerror(22),22) end
  if R.eventmode("open") ~= "allow" then
    local info <close> = check(io.open("/proc/thread-self/fdinfo/"..fd,"r"))
    local flags = tonumber(info:read("*a"):match("flags:%s*(%d+)"),8)
    if flags & 1024 ~= 0 and flags & 3 == 1 then
      local real = check(require("dfs").readlink(path(fd)))
      if type(name) ~= "string" then name = real end
      local denied = R.fileask(R.cur,{kind="open",path=name,real=real,mode=">"})
      if denied then check(nil,denied,13,name) end
    end
  end
  check(R.need("python/restart")(P).call(vp.ftruncate,fd,n))
end

function M.attach(P,s,mode,plus,create)
  local restart = R.need("python/restart")(P)
  local function check(value,msg,num)
    if value then return value end
    num = num or 13
    if type(msg) ~= "string" then msg = "Permission denied" end
    if num == 32 and P.broken_pipe then P.broken_pipe() end
    local e = P.make_exception(P.builtins.OSError,{num,msg})
    e.attrs.errno, e.attrs.filename, e.attrs.strerror = num,s.filename or s.name,msg
    e.file_error = true
    P.raise(e)
  end
  local h = M.track(P)
  local name = create and "" or R.need("python/fsname").encode(P,s.name)
  if create then
    local shared
    h.fd,s.name,h.cleanup,shared=create()
    if shared then
      local owner,fd=h,h.fd
      owner.fd=nil
      function owner.cleanup()
        if P.tempfds[fd]==shared then
          P.tempfds[fd]=nil
          release(shared)
        end
      end
      s.owner=owner
      h=shared
    end
    s.fd=h.fd
  elseif plus then
    local flags = {r="rw",w="rwct",a="rac",x="rwx"}
    local plain = R.eventmode("open") == "allow"
    local entry <close> = check(require("dfs").hold(name,mode~="x",plain))
    -- (every mode with a + reads and writes)
    local denied = R.fileask(R.cur,{kind="open",path=name,real=entry:info(),mode="<>",excl=mode=="x" or nil})
    if denied then check(nil,denied,13) end
    h.fd = check(entry:open(flags[mode]))
  else
    h.fd = check(R.open(R.cur,name,mode))
  end
  local st = vp.stat(path(h.fd))
  if st and st.type == "d" then
    release(s.owner or h)
    check(nil,"Is a directory",21)
  end
  if mode == "a" then vp.seek(h.fd,0,"end") end

  s.fd = h.fd
  s.queue = {}
  h.python_file=true
  local function descriptor()
    if not h.fd then check(nil,vp.strerror(9),9) end
    return h.fd
  end
  function s.pull() return check(restart.read(descriptor(),8192)) end
  if not s.binary then
    function s.buffer_position() return check(vp.seek(descriptor(),0,"cur")) end
  end
  function s.tell()
    return check(vp.seek(descriptor(),0,"cur")) - (#s.buf-s.at+1)
  end
  function s.seek(offset,whence)
    local pos = check(vp.seek(descriptor(),offset,whence))
    s.buf,s.at = "",1
    return pos
  end
  function s.push(raw)
    if s.binary and s.at <= #s.buf then s.seek(s.tell(),"set") end
    s.buf,s.at = "",1
    check(restart.write(descriptor(),raw,s.queue))
  end
  function s.close() release(s.owner or h) end

  function s.truncate(n)
    -- (binary: what was read ahead is read again, at the position the program is at)
    if s.binary and s.at <= #s.buf then s.seek(s.tell(),"set") end
    M.resize(P,descriptor(),n,s.name)
    return n
  end
end

return M

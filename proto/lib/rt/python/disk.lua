-- SPDX-License-Identifier: MIT
-- Hold descriptors throughout, including when reopening for update or
-- truncation. Never resolve a user path a second time.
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

-- A policy was told ">>" for a descriptor that only appends: nothing that was there changes. Cutting or extending the
-- file is more than that, so it is asked as a write of its own. Every other writer was told as ">" or "<>" at its open
local function asktruncate(s,fd,check)
  if R.eventmode("open") == "allow" then return end
  local info <close> = check(io.open("/proc/thread-self/fdinfo/"..fd,"r"))
  local flags = tonumber(info:read("*a"):match("flags:%s*(%d+)"),8)
  if flags & 1024 == 0 or flags & 3 ~= 1 then return end
  local real = check(require("dfs").readlink(path(fd)))
  local name = type(s.name) == "string" and s.name or real
  local denied = R.fileask(R.cur,{kind="open",path=name,real=real,mode=">"})
  if denied then check(nil,denied,13) end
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
    if not st or st.type ~= "f" then P.fail("OSError", 22, "Invalid argument") end
    local pos = (s.buffer_position or s.tell)()
    local size = check(vp.seek(descriptor(),0,"end"))
    if s.binary then s.seek(pos,"set") else check(vp.seek(descriptor(),pos,"set")) end
    if size == n then return n end
    asktruncate(s,h.fd,check)
    local tmp <close> = setmetatable({},guard)
    local file = path(h.fd)
    if n > size then
      local entry <close> = check(require("dfs").hold(file,true,true))
      tmp.fd = check(entry:open("w"))
      check(vp.seek(tmp.fd,n-1))
      check(vp.write(tmp.fd,"\0"))
    else
      -- vp has no ftruncate. Preserve the prefix before opening for
      -- truncation. Bound memory and refuse short reads before modifying it.
      if n > 16777216 then P.fail("OSError","retained prefix exceeds 16 MiB") end
      local chunks = {}
      if n > 0 then
        tmp.fd = check(vp.open(file,"r"))
        local left = n
        while left > 0 do
          local chunk = check(vp.read(tmp.fd,math.min(left,65536)))
          if chunk == "" then P.fail("OSError","short read") end
          chunks[#chunks+1] = chunk
          left = left-#chunk
        end
        release(tmp)
      end
      tmp.fd = check(vp.open(file,"w"))
      for _,chunk in ipairs(chunks) do check(vp.write(tmp.fd,chunk)) end
    end
    return n
  end
end

return M

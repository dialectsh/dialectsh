-- SPDX-License-Identifier: MIT
-- socket installs buffered file methods over shared sockets during import.
local M = {}

function M.install(P,G,H,recv,sendall,release)
  local N,nativeMethod=P.none,P.native_method
  local lock=R.need("python/filelock")(P)
  local io={}
  G.SocketIO=H.class("SocketIO",io)
  local function live(f)
    if f.done then P.fail("ValueError","I/O operation on closed file.") end
    return f
  end
  local function fill(f)
    local s=recv(f.sock,65536)
    if s=="" then
      f.eof=true
      return false
    end
    f.buf=f.buf..s
    return true
  end
  local function take(f,n)
    local s=f.buf:sub(1,n)
    f.buf=f.buf:sub(n+1)
    return s
  end
  local function limit(v)
    v=H.optional(v,-1)
    if v==N then return -1 end
    return P.index(v)
  end
  io.read=nativeMethod(function(a)
    local f,n=live(a[1]),limit(a[2])
    while (n<0 or #f.buf<n) and not f.eof and fill(f) do end
    return P.bytes(take(f,n<0 and #f.buf or n))
  end)
  io.read1=nativeMethod(function(a)
    local f,n=live(a[1]),limit(a[2])
    if f.buf=="" and not f.eof then fill(f) end
    return P.bytes(take(f,n<0 and #f.buf or n))
  end)
  local function line(f,n)
    while true do
      local i=f.buf:find("\n",1,true)
      if i and (n<0 or i<=n) then return take(f,i) end
      if n>=0 and #f.buf>=n then return take(f,n) end
      if f.eof or not fill(f) then return take(f,#f.buf) end
    end
  end
  io.readline=nativeMethod(function(a) return P.bytes(line(live(a[1]),limit(a[2]))) end)
  io.readlines=nativeMethod(function(a)
    local f,out=live(a[1]),{}
    while true do
      local s=line(f,-1)
      if s=="" then return P.list(out) end
      out[#out+1]=P.bytes(s)
    end
  end)
  io.__iter__=nativeMethod(function(a) return live(a[1]) end)
  io.__next__=nativeMethod(function(a)
    local s=line(live(a[1]),-1)
    if s=="" then P.fail("StopIteration") end
    return P.bytes(s)
  end)
  io.write=nativeMethod(function(a)
    local f,s=live(a[1]),P.buffer(a[2])
    -- (one write of several threads at a time, as CPython's BufferedWriter)
    f.writer=f.writer or {}
    local held <close> = lock.hold(f.writer,function()
      return "<_io.BufferedWriter name="..(f.sock.handle.fd or -1)..">"
    end)
    sendall(f.sock,s)
    return #s
  end)
  io.flush=nativeMethod(function(a)
    live(a[1])
    return N
  end)
  io.readable=nativeMethod(function(a) return live(a[1]).reading end)
  io.writable=nativeMethod(function(a) return not live(a[1]).reading end)
  io.fileno=nativeMethod(function(a) return H.method(live(a[1]).sock,"fileno") end)
  io.close=nativeMethod(function(a)
    local f=a[1]
    if not f.done then
      f.done=true
      local x=f.sock
      x.refs=x.refs-1
      -- An open socket still owns the descriptor after its last file closes.
      if x.refs==0 and x.closed then release(x) end
    end
    return N
  end)
  io.closed=H.call(P.builtins.property,P.native(function(a) return a[1].done==true end))
  io.__enter__=nativeMethod(function(a) return a[1] end)
  io.__exit__=nativeMethod(function(a) return H.method(a[1],"close") end)
end
return M

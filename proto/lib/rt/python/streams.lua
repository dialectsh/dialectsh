-- SPDX-License-Identifier: MIT
-- Provide stream objects for builtin I/O and subprocess pipes.
local unit = R.need("python/codecs").unit
local M = {}

function M.install(P)
  if P.stream then return end
  local N, fail = P.none, P.fail
  local restart = R.need("python/restart")(P)
  local lock = R.need("python/filelock")(P)
  local ns = {}
  P.IOBase = P.class("IOBase", {}, {})
  local base = P.class("_IOBase", {P.IOBase}, ns)
  P.TextIOBase = P.class("TextIOBase", {base}, {})
  P.BufferedIOBase = P.class("BufferedIOBase", {base}, {})
  P.RawIOBase = P.class("RawIOBase", {base}, {})
  P.FileIO = P.class("FileIO", {P.RawIOBase}, {})
  P.Text = P.class("TextIOWrapper", {P.TextIOBase}, {__module__="_io"})
  P.Binary = P.class("BufferedRandom", {P.BufferedIOBase}, {})
  P.StringIO = P.class("StringIO", {P.TextIOBase}, {__module__="_io"})
  P.BytesIO = P.class("BytesIO", {P.BufferedIOBase}, {})
  P.StringIO.has_dict,P.BytesIO.has_dict=true,true
  P.UnsupportedOperation = P.class("UnsupportedOperation",{P.builtins.OSError,P.builtins.ValueError},{})
  function P.closed_message(obj, name)
    if obj.cls == P.StringIO then return "I/O operation on closed file" end
    if P.isinstance(obj, P.Binary) and (name == "read" or name == "write") then
      return name .. (name == "read" and " of" or " to") .. " closed file"
    end
    return "I/O operation on closed file."
  end
  local function method(name, min, max, body)
    ns[name] = P.native_method(function(args, kw)
      if #kw > 0 or #args < min+1 or #args > max+1 then P.bad_call(args, kw, min + 1, max + 1) end
      local obj = args[1]
      local s = type(obj) == "table" and obj.stream
      if s and s.uninitialized then
        if name == "close" then return N end
        fail("ValueError", "I/O operation on uninitialized object")
      end
      if not s then fail("TypeError", P.wrong_receiver(name, "_io._IOBase", args[1])) end
      if s.closed and name ~= "close" and name ~= "__exit__" then fail("ValueError", P.closed_message(obj, name)) end
      if s.collecting then P.settle_writes(s) end
      return body(s, table.unpack(args, 2))
    end)
  end

  local function track_newlines(s,obj)
    obj.attrs.newlines=N
    if not s.pull or s.newline and s.newline~="" then return end
    local pull,seek=s.pull,s.seek
    local seen,pending={},false
    if seek then
      s.seek=function(...)
        local pos=seek(...)
        pending=false
        return pos
      end
    end
    s.pull=function()
      local raw=pull()
      if pending or raw:find("[\r\n]") then
        local text=pending and "\r"..raw or raw
        pending=raw:sub(-1)=="\r"
        if pending then text=text:sub(1,-2) end
        local rest,count=text:gsub("\r\n","")
        if count>0 then seen["\r\n"]=true end
        if rest:find("\n",1,true) then seen["\n"]=true end
        if rest:find("\r",1,true) then seen["\r"]=true end
        local kinds={}
        for _,nl in ipairs({"\r","\n","\r\n"}) do
          if seen[nl] then kinds[#kinds+1]=nl end
        end
        obj.attrs.newlines=#kinds>1 and P.tuple(kinds) or kinds[1] or N
      end
      return raw
    end
  end

  function P.stream(s, cls)
    local obj = P.instance(cls or P.Text)
    obj.stream, s.obj = s, obj
    obj.attrs.closed = false
    obj.attrs.name, obj.attrs.mode = s.name, s.mode
    s.buf,s.at = "",1
    if not s.binary then
      obj.attrs.encoding = s.memory and N or s.encoding or "utf-8"
      obj.attrs.errors = s.errors or N
      if not s.memory then track_newlines(s,obj) end
    end
    return obj
  end

  local function value(s,raw)
    if s.binary then return P.bytes(raw) end
    return raw
  end
  local function length(s,raw)
    if s.binary then return #raw end
    return utf8.len(raw,1,-1,true)
  end
  local function unsupported(message)
    P.raise(P.make_exception(P.UnsupportedOperation,{message}))
  end
  -- Classify a buffer once. Mixed buffers still scan only as far as
  -- the first special byte, even on inputs with CR but no LF.
  local function buffered_line(s)
    local buf, first = s.buf, s.at
    if first > #buf then return end
    if s.plain == nil then
      s.plain = not buf:find("\r", 1, true) and utf8.len(buf) == #buf
    end
    local last
    if s.plain then last = buf:find("\n", first, true)
    else last = buf:find("[\r\n\128-\255]", first) end
    if last and (s.plain or buf:byte(last) == 10) then
      s.at = last + 1
      local line = buf:sub(first, last)
      -- Both searches rule out non-ASCII bytes through the LF.
      -- Keep one bounded hint for subsequent string operations.
      if #line <= 8192 then P.ascii_line = line end
      return line
    end
  end

  local function parse(s, size, line)
    local left = -1
    if size ~= nil and size ~= N then left = P.index(size) end
    local out = {}
    -- A whole-file read can decode once, even across a split UTF-8 unit.
    if left < 0 and not line then
      out[1] = s.buf:sub(s.at)
      s.buf,s.at = "",1
      while true do
        local chunk = s.pull()
        if chunk == "" then break end
        out[#out+1] = chunk
      end
      local raw = table.concat(out)
      if s.binary then return raw end
      if not s.memory and not s.decoded then raw = P.codec.decode(raw,s.encoding or "utf-8",s.errors) end
      if not s.newline then raw = raw:gsub("\r\n","\n"):gsub("\r","\n") end
      return raw
    end
    local function fill(n)
      while #s.buf - s.at + 1 < n do
        local chunk = s.pull()
        if chunk == "" then return false end
        s.buf, s.at, s.plain = s.buf:sub(s.at) .. chunk, 1, nil
      end
      return true
    end
    -- A complete ASCII line in the buffer needs neither decoding nor CR handling.
    if line and left < 0 and not s.newline then
      if not fill(1) then return "" end
      local raw = buffered_line(s)
      if raw then return raw end
      -- A plain buffer with no LF contributes its entire unread suffix.
      -- Join once, even for lines spanning many refills.
      while s.plain do
        out[#out+1] = s.buf:sub(s.at)
        s.at = #s.buf + 1
        if not fill(1) then return table.concat(out) end
        raw = buffered_line(s)
        if raw then
          out[#out+1] = raw
          return table.concat(out)
        end
      end
    end
    while left ~= 0 and fill(1) do
      local b = s.buf:byte(s.at)
      local c = string.char(b)
      if (s.encoding == "ascii" or s.latin1) and b >= 128 then
        s.at = s.at+1
        c = P.codec.decode(c,s.encoding,s.errors)
      elseif not s.binary and b >= 128 then
        local width, err = unit(s.buf, s.at, s.memory or s.decoded)
        while err == "unexpected end of data" and fill(width+1) do
          width, err = unit(s.buf, s.at, s.memory or s.decoded)
        end
        c = s.buf:sub(s.at,s.at+width-1)
        s.at = s.at + width
        if err and not s.memory and not s.decoded then c = P.codec.decode(c,"utf-8",s.errors) end
      else
        s.at = s.at + 1
      end
      local stop = c == "\n"
      if not s.binary then
        local nl = s.newline
        if nl == nil or nl == "" then
          if c == "\r" then
            stop = true
            if (not nl or left ~= 1) and fill(1) and s.buf:byte(s.at) == 10 then
              s.at = s.at+1
              if nl then
                c = "\r\n"
              end
            end
            if not nl then c = "\n" end
          end
        elseif nl == "\r" then stop = c == "\r"
        elseif nl == "\r\n" then stop = stop and out[#out] == "\r" end
      end
      out[#out+1] = c
      left = left-length(s,c)
      if line and stop then break end
    end
    return table.concat(out)
  end
  -- hold(s): s is this thread's to read until the result is closed
  local function hold(s)
    s.reader = s.reader or {}
    return lock.hold(s.reader,function()
      return "<_io.Buffered" .. (s.writable and "Random" or "Reader") .. " name=" .. P.repr(s.name or N) .. ">"
    end)
  end
  -- What one call reads stays together also when it waits for input several times
  local function read(s, size, line)
    if not s.readable then unsupported("not readable") end
    if s.memory or not s.reader and not restart.threads() then return parse(s, size, line) end
    local held <close> = hold(s)
    if s.closed then fail("ValueError", P.closed_message(s.obj, "read")) end
    return parse(s, size, line)
  end
  method("read",0,1,function(s,n) return value(s,read(s,n)) end)
  method("readline",0,1,function(s,n) return value(s,read(s,n,true)) end)
  method("readlines",0,1,function(s,hint)
    local limit = -1
    if hint ~= nil and hint ~= N then limit = P.index(hint) end
    local lines,total = {},0
    repeat
      local line = read(s,nil,true)
      if line == "" then break end
      lines[#lines+1] = value(s,line)
      total = total+length(s,line)
    until limit > 0 and total > limit
    return P.list(lines)
  end)
  method("__iter__",0,0,function(s) return s.obj end)
  method("__next__",0,0,function(s)
    local line = read(s,nil,true)
    if line == "" then fail("StopIteration") end
    return value(s,line)
  end)
  local stream_next = ns.__next__
  function P.stream_iterator(obj, fallback)
    return function()
      -- Reinitialization can replace the stream while the iterator is live.
      local s = obj.stream
      if s and not s.closed and s.readable and not s.newline and not s.binary and not (s.reader and s.reader.owner)
        and P.has_next_slot(obj, stream_next) then
        local line = buffered_line(s)
        if line then return line end
      end
      return fallback()
    end
  end

  local function write(s,item)
    local raw,text = P.encoded_write(s,item)
    s.push(raw)
    return length(s,text)
  end
  method("write",1,1,write)
  P.stream_write = ns.write
  method("writelines",1,1,P.write_lines)
  method("tell",0,0,function(s)
    if not s.tell then unsupported("not seekable") end
    return s.tell()
  end)
  method("seek",1,2,function(s,n,w)
    if not s.seek then unsupported("not seekable") end
    n = P.index(n)
    w = w == nil and 0 or P.index(w)
    if w < 0 or w > 2 then fail("ValueError", "invalid whence (" .. w .. ", should be 0, 1 or 2)") end
    if w ~= 0 and not s.binary and n ~= 0 then unsupported("nonzero relative seek") end
    if w == 0 and n < 0 then
      fail("ValueError", (s.name == nil and "Negative seek position " or "negative seek position ") .. n)
    end
    if w == 1 then n = s.tell()+n end
    return s.seek(n,w == 2 and "end" or "set")
  end)
  method("truncate",0,1,function(s,n)
    if not s.truncate or not s.writable then unsupported("truncate") end
    if s.queue and s.queue[1] then restart.drain(s.fd,s.queue) end
    if n == nil or n == N then n = (s.buffer_position or s.tell)() else n = P.index(n) end
    if n < 0 and s.memory then fail("ValueError", "Negative size value " .. n) end
    return s.truncate(n)
  end)
  method("fileno",0,0,function(s)
    if not s.fd then unsupported("fileno") end
    return s.fd
  end)
  -- (nothing is kept back, but another thread's write may still wait for room)
  local function flush(s)
    if s.queue and s.queue[1] then restart.drain(s.fd,s.queue) end
    return N
  end
  method("flush",0,0,flush)
  -- Another thread that reads or writes finishes first, as in CPython: its descriptor must not become another file's
  local function close(s)
    local held <close> = s.reader and s.reader.owner and hold(s) or nil
    if not s.closed then flush(s) end
    if not s.closed and s.close then s.close() end
    s.closed, s.obj.attrs.closed = true, true
    return N
  end
  method("close",0,0,close)
  method("__enter__",0,0,function(s) return s.obj end)
  method("__exit__",3,3,close)
  method("getvalue",0,0,function(s)
    if not s.value then P.missing_arguments(s, {"value"}, 1) end
    return value(s,s.value())
  end)
  for _,cls in ipairs({P.StringIO,P.BytesIO}) do cls.namespace.getvalue = ns.getvalue end
  ns.getvalue = nil

  P.BufferedReader = P.class("BufferedReader",{P.Binary},{__module__="_io"})
  P.BufferedWriter = P.class("BufferedWriter",{P.Binary},{__module__="_io"})
  local function standard(fd,name)
    local queue = fd == 1 and P.stdout_queue or fd == 2 and P.stderr_queue or {}
    local s = fd == 1 and P.stdout_stream or {fd=fd,name="<"..name..">",writable=fd~=0,queue=queue}
    s.mode,s.readable = fd==0 and "r" or "w",fd==0
    function s.pull()
      local data, msg, num = restart.read(fd,8192)
      if not data then fail("OSError",num,msg) end
      return data
    end
    s.push = s.push or function(text)
      local done, msg, num = restart.write(fd,text,queue)
      if not done then
        if num == 32 and P.broken_pipe then P.broken_pipe() end
        fail("OSError",num,msg)
      end
    end
    local obj = P.stream(s)
    local raw = {fd=fd,name=s.name,mode=s.mode.."b",binary=true,readable=s.readable,writable=s.writable,queue=queue}
    raw.pull = s.pull
    raw.push = s.push
    local buffer = P.stream(raw,fd == 0 and P.BufferedReader or P.BufferedWriter)
    obj.attrs.buffer = buffer
    function s.close() close(raw) end
    return obj
  end
  P.stdin, P.stdout, P.stderr = standard(0,"stdin"), standard(1,"stdout"), standard(2,"stderr")
end

return M

-- SPDX-License-Identifier: MIT
-- Implement child process control for subprocess.
local function new(P,G,H)
  local N,m = P.none,P.native_method
  local spawn = R.need("python/process_spawn")(P,G,H)
  local restart = R.need("python/restart")(P)
  local ns = {}
  G.Popen = H.class("Popen",ns)
  local function poll(p)
    local t = p.attrs
    if t.returncode == N then
      local rc,_,sig = vp.wait(t.pid,true)
      if rc then t.returncode = sig and -sig or rc end
    end
    return t.returncode
  end
  local function signal(p,sig)
    if poll(p) == N then vp.kill(p.attrs.pid,sig) end
    return N
  end
  local function close(obj)
    if obj ~= N and not obj.stream.closed then H.method(obj,"close") end
  end
  local function chunk(parts,partial)
    if not parts or partial and #parts == 0 then return N end
    return P.bytes(table.concat(parts))
  end
  local function wait(p,timeout,communicate)
    local t = p.attrs
    if timeout and timeout ~= N and type(timeout) ~= "number" then
      P.fail("TypeError", "unsupported operand type(s) for +: 'float' and '"..P.type_name(timeout).."'")
    end
    local deadline = timeout and timeout ~= N and vp.now()+timeout
    local function expired()
      local e = P.make_exception(G.TimeoutExpired,{t.args,timeout})
      local a = e.attrs
      a.cmd,a.timeout = t.args,timeout
      a.output = chunk(communicate and p.stdout,true)
      a.stdout,a.stderr = a.output,chunk(communicate and p.stderr,true)
      P.raise(e)
    end
    local pause = 0.0005 -- between two looks at the child while other threads run
    while true do
      local fds = {}
      if communicate then
        for _,name in ipairs({"stdin","stdout","stderr"}) do
          local obj = t[name]
          if obj ~= N and not obj.stream.closed then
            local w = name == "stdin"
            if w and p.sent == #p.data then close(obj)
            else
              fds[#fds+1] = {fd=obj.stream.fd,w=w,r=not w,name=name}
            end
          end
        end
      end
      local jobs = {}
      if #fds == 0 then
        if poll(p) ~= N then return t.returncode end
        jobs[1] = t.pid
      end
      local ms
      if deadline then
        ms = (deadline-vp.now())*1000
        if ms <= 0 then expired() end
      end
      local threads = restart.threads()
      if threads then
        -- the others run until something is ready or the child has ended; what it is, vp.waitset tells below
        if #fds > 0 then
          threads.waitfds(fds,ms and ms/1000)
          ms = 0
        else
          pause = math.min(pause*2,0.05)
          if threads.wait(function() return poll(p) ~= N end,ms and math.min(pause,ms/1000) or pause) then return t.returncode end
          goto continue
        end
      end
      local ready,_,why = vp.waitset{fds=fds,jobs=jobs,ms=ms}
      restart.interrupted()
      if why == "timeout" and threads then goto continue end
      if why == "timeout" then expired() end
      if not ready then P.fail("OSError", 5, "Input/output error") end
      for i in pairs(ready) do
        local f = fds[i]
        if f.w then
          local count,msg,num = vp.writesome(f.fd,p.data,p.sent)
          if count then p.sent = p.sent+count
          elseif num == 32 then close(t.stdin)
          else P.fail("OSError",msg) end
        else
          local data,msg = restart.read(f.fd,65536)
          if not data then P.fail("OSError",msg) end
          if data == "" then close(t[f.name])
          else table.insert(p[f.name],data) end
        end
      end
      ::continue::
    end
  end
  local function communicate(p,input,timeout)
    local t,o = p.attrs,p.options
    if input and input ~= N then
      if p.data then P.fail("ValueError","Cannot send input after starting communication") end
      if t.stdin ~= N then
        if o.text and type(input) ~= "string" then
          P.fail("TypeError", "a string is required, not '"..P.type_name(input).."'")
        end
        p.data = o.text and P.codec.encode(input,o.encoding,o.errors) or P.buffer(input)
      end
    end
    if not p.data then p.data = "" end
    if t.stdin ~= N and not t.stdin.stream.closed then vp.nonblock(t.stdin.stream.fd) end
    wait(p,timeout,true)
    local function result(parts)
      local data = chunk(parts)
      if data == N or not o.text then return data end
      local s = P.codec.decode(data.raw,o.encoding,o.errors)
      return (s:gsub("\r\n","\n"):gsub("\r","\n"))
    end
    return result(p.stdout),result(p.stderr)
  end
  local function finish(p)
    local t = p.attrs
    close(t.stdout)
    close(t.stderr)
    close(t.stdin)
    wait(p)
    return N
  end
  local allowed = {}
  local keys = "args stdin stdout stderr shell cwd env text universal_newlines encoding errors bufsize timeout input check capture_output"
  for key in keys:gmatch("%S+") do allowed[key] = true end
  local function start(p,o)
    for k in pairs(o) do
      if not allowed[k] then P.fail("TypeError","unexpected keyword argument "..P.repr(k)) end
    end
    for k,v in pairs(o) do
      if v == N then o[k] = nil end
    end
    if o.bufsize ~= nil and not P.isinstance(o.bufsize,P.builtins.int) then
      P.fail("TypeError", "bufsize must be an integer")
    end
    if o.text ~= nil and o.universal_newlines ~= nil and P.truth(o.text) ~= P.truth(o.universal_newlines) then
      P.raise(P.make_exception(G.SubprocessError,{"Cannot disambiguate when both text and universal_newlines are supplied but different."}))
    end
    o.text = P.truth(o.text or false) or P.truth(o.universal_newlines or false)
      or P.truth(o.encoding or false) or P.truth(o.errors or false)
    o.shell = P.truth(o.shell or false)
    o.encoding,o.errors = o.encoding or "utf-8",o.errors or "strict"
    if type(o.encoding) ~= "string" or type(o.errors) ~= "string" then
      P.fail("TypeError",
        P.must_be(type(o.encoding) ~= "string" and "encoding" or "errors", "str or None", type(o.encoding) ~= "string" and o.encoding or o.errors))
    end
    p.attrs.args,p.attrs.returncode = o.args,N
    p.attrs.text_mode = o.text
    p.attrs.encoding,p.attrs.errors = o.text and o.encoding or N,o.text and o.errors or N
    p.sent,p.options = 0,o
    spawn(p,o)
    for _,name in ipairs({"stdout","stderr"}) do
      if p.attrs[name] ~= N then p[name] = {} end
    end
  end
  ns.__init__ = m(function(a,k)
    local o = H.options(k)
    if #a > 2 or (#a == 2 and o.args ~= nil) then
      P.fail("TypeError",
        #a > 2 and "Popen.__init__() takes 2 positional arguments but " .. #a .. " were given" or "Popen.__init__() got multiple values for argument 'args'")
    end
    o.args = a[2] or o.args
    start(a[1],o)
    return N
  end)
  ns.__enter__ = m(function(a) return a[1] end)
  ns.__exit__ = m(function(a) return finish(a[1]) end)
  ns.poll = m(function(a) return poll(a[1]) end)
  ns.wait = m(function(a,k) return wait(a[1],a[2] or H.options(k).timeout) end)
  ns.kill = m(function(a) return signal(a[1],9) end)
  ns.terminate = m(function(a) return signal(a[1],15) end)
  ns.send_signal = m(function(a) return signal(a[1],P.index(a[2])) end)
  ns.communicate = m(function(a,k)
    local o = H.options(k)
    return P.tuple({communicate(a[1],a[2] or o.input,a[3] or o.timeout)})
  end)
  return function(o,only_wait)
    local p = P.instance(G.Popen)
    start(p,o)
    local function cleanup(_,err)
      if R.hungup then return end -- (CPython ends at once, and leaves the process)
      if err then signal(p,9) end
      finish(p)
    end
    local guard <close> = setmetatable({},{__close=cleanup})
    if only_wait then return wait(p,o.timeout) end
    local out,err = communicate(p,o.input,o.timeout)
    return p.attrs.returncode,out,err
  end
end
return new

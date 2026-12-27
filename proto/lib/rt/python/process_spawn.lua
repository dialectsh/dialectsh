-- SPDX-License-Identifier: MIT
-- Start child processes for the subprocess wait and communication routines.
local function new(P,G,H)
  local os = R.need("python/oshost").new(P,G)
  local disk = R.need("python/disk")
  local N = P.none
  local restart = R.need("python/restart")(P)
  local function environment(env)
    local entries,path = {}, "/bin:/usr/bin"
    local function add(k,v)
      if k:find("=",1,true) then P.fail("ValueError","illegal environment variable name") end
      if k == "PATH" then path = v end
      entries[#entries+1] = k.."="..v
    end
    if env then
      for key in P.iter(env) do add(os.path(key),os.path(P.get(env,key))) end
    else
      for key,var in pairs(R.cur.vars) do
        if var.x and type(var.v) == "string" then add(key,var.v) end
      end
    end
    return entries,path
  end
  -- Python ignores SIGPIPE and SIGXFSZ, the programs it starts do not (restore_signals of CPython's Popen).
  local function default_signals()
    local before = {}
    for _,n in ipairs(vp.ignored()) do
      if n == 13 or n == 25 then before[#before+1] = n end
    end
    for _,n in ipairs(before) do vp.trapmask(n,false,false) end
    return setmetatable({},{__close=function()
      for _,n in ipairs(before) do vp.trapmask(n,true,true) end
    end})
  end
  local function launch(av,env,path)
    local signals <close> = default_signals()
    local held <close> = P.hold_handlers and P.hold_handlers()
    local cmd = av[1]
    if #R.hooks > 0 then return os.check(cmd,nil,R.need("spawnask")(av,env,path)) end
    if cmd:find("/",1,true) then return os.check(cmd,nil,vp.spawn(cmd,av,env)) end
    local denied
    for dir in (path..":"):gmatch("(.-):") do
      local file = dir == "" and cmd or dir.."/"..cmd
      local pid,msg,num = vp.spawn(file,av,env)
      if pid then return pid end
      if num ~= 2 and num ~= 20 then denied = denied or num end
    end
    local num = denied or 2
    os.check(cmd,nil,nil,vp.strerror(num),num)
  end
  local function pipe(fd,write,o)
    local mode = write and "w" or "r"
    -- (a descriptor of the program's own: os.read, select and the others take its number)
    local h = disk.track(P)
    h.fd,h.python_file = fd,true
    local s = {name=fd,fd=fd,readable=not write,writable=write,queue={}}
    s.binary,s.mode = not o.text,mode..(o.text and "" or "b")
    s.errors = o.errors or "strict"
    local function descriptor()
      if not h.fd then os.check(nil,nil,nil,vp.strerror(9),9) end
      return h.fd
    end
    function s.close()
      disk.release(h)
      s.fd = nil
    end
    -- The stream reader handles UTF-8 across chunks. Other supported
    -- encodings are single-byte and can be converted on each read.
    local utf = o.encoding:lower():gsub("[^a-z0-9]","")
    local convert = o.text and utf ~= "utf8" and utf ~= "utf" and utf ~= "cp65001" and utf ~= "u8"
    function s.pull()
      local raw = os.check(nil,nil,restart.read(descriptor(),8192))
      if convert then return P.codec.decode(raw,o.encoding,o.errors) end
      return raw
    end
    if convert then
      function s.encode(text) return P.codec.encode(text,o.encoding,o.errors) end
    end
    function s.push(raw)
      os.check(nil,nil,restart.write(descriptor(),raw,s.queue))
    end
    local obj = P.stream(s,s.binary and P.Binary or P.Text)
    if o.text then obj.attrs.encoding = o.encoding end
    return obj
  end
  local function restore(tmp)
    for fd,old in pairs(tmp.saved) do
      if old then vp.dup2(old,fd) else vp.close(fd) end
    end
    if tmp.cwd then vp.fchdir(tmp.cwd) end
    for _,fd in ipairs(tmp.close) do vp.close(fd) end
    if not tmp.done then
      for _,stream in ipairs(tmp.streams) do stream.close() end
    end
  end
  return function(p,o)
    local args = o.args
    if not args then P.fail("TypeError","missing args") end
    local av = {}
    if P.kind(args) == "string" or P.kind(args) == "bytes" or H.get(args,"__fspath__") ~= N then
      av[1] = os.path(args)
    else
      for item in P.iter(args) do av[#av+1] = os.path(item) end
    end
    if o.shell then
      table.insert(av,1,"-c")
      -- (under a policy our own sh, which asks about each command)
      table.insert(av,1,#R.hooks > 0 and "sh" or "/bin/sh")
    end
    if not av[1] then P.fail("IndexError","list index out of range") end
    local env,path = environment(o.env)
    local cwd = o.cwd and os.path(o.cwd)
    R.need("python/streams").install(P)
    local tmp <close> = setmetatable({saved={},close={},streams={}},{__close=restore})
    local function hold(fd)
      tmp.close[#tmp.close+1] = fd
      return fd
    end
    local redirects = {}
    local function prepare(name,target)
      local value,fd = o[name]
      p.attrs[name] = N
      if not value then return end
      if value == G.PIPE then
        local r,w,num = vp.pipe()
        os.check(nil,nil,r,w,num)
        local input = target == 0
        fd = hold(input and r or w)
        local obj = pipe(input and w or r,input,o)
        tmp.streams[#tmp.streams+1] = obj.stream
        p.attrs[name] = obj
      elseif value == G.DEVNULL then
        fd = hold(os.check(nil,nil,vp.open("/dev/null",target == 0 and "r" or "w")))
      elseif value == G.STDOUT and target ~= 0 then
        if target ~= 2 then P.fail("ValueError","STDOUT can only be used for stderr") end
        fd = 1
      elseif type(value) == "number" then
        fd = P.index(value)
      else
        fd = P.index(H.method(value,"fileno"))
      end
      if value ~= G.STDOUT and redirects[fd] then
        fd = hold(os.check(nil,nil,vp.save(fd)))
      end
      redirects[target] = fd
    end
    prepare("stdin",0)
    prepare("stdout",1)
    prepare("stderr",2)
    local function redirect(target)
      local fd = redirects[target]
      if not fd then return end
      local old,msg,num = vp.save(target)
      if num ~= 9 then os.check(nil,nil,old,msg,num) end
      tmp.saved[target] = hold(old) or false
      os.check(nil,nil,vp.dup2(fd,target))
    end
    for target=0,2 do redirect(target) end
    if cwd then
      tmp.cwd = hold(os.check(nil,nil,vp.cwdfd()))
      os.check(o.cwd,nil,vp.chdir(cwd))
    end
    p.attrs.pid = launch(av,env,path)
    tmp.done = true
  end
end
return new

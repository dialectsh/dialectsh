-- SPDX-License-Identifier: MIT
-- Implement per-process queries for psutil.
return function(P,G,H)
  local N,B = P.none,P.builtins
  local bind,read,fs = H.bind,H.read,H.fs
  G.Error = P.class("Error",{B.Exception},{})
  for _,name in ipairs({"NoSuchProcess","AccessDenied","TimeoutExpired"}) do
    G[name] = P.class(name,{G.Error},{})
  end
  G.ZombieProcess = P.class("ZombieProcess",{G.NoSuchProcess},{})
  local function raise(cls,pid,seconds)
    local e = P.make_exception(cls,{cls.name.." (pid="..pid..")"})
    e.attrs.pid,e.attrs.name,e.attrs.seconds = pid,N,seconds or N
    P.raise(e)
  end
  local states = {R="running",S="sleeping",D="disk-sleep",Z="zombie",T="stopped",
    t="tracing-stop",X="dead",I="idle",W="waking",P="parked"}
  for _,name in pairs(states) do G["STATUS_"..name:upper():gsub("-","_")] = name end
  local function ids()
    local t = {}
    for _,row in ipairs(fs.readdir("/proc") or {}) do
      if row[1]:match("^%d+$") then t[#t+1] = tonumber(row[1]) end
    end
    table.sort(t)
    return t
  end
  G.pids = bind("",0,function() return P.list(ids()) end)
  G.pid_exists = bind("pid",1,function(pid)
    pid = P.index(pid)
    return pid > 0 and vp.stat("/proc/"..pid) ~= nil
  end)
  local function stat(pid)
    local s = read("/proc/"..pid.."/stat")
    if s then
      local name,tail = s:match("^%d+ %((.*)%) (.*)")
      local fields = H.words(tail)
      fields.name = name
      return fields
    end
  end
  local function check(p)
    local s = stat(p.id)
    if not s or s[20] ~= p.start then raise(G.NoSuchProcess,p.id) end
    return s
  end
  local function get(p,file,link)
    local data = (link and fs.readlink or read)(p.base..file)
    if data then return data end
    if check(p)[1] == "Z" then raise(G.ZombieProcess,p.id) end
    raise(G.AccessDenied,p.id)
  end
  local ns = {}
  G.Process = H.class("Process",ns)
  local function process(pid,s)
    if not s then
      if vp.stat("/proc/"..pid) then raise(G.AccessDenied,pid) end
      raise(G.NoSuchProcess,pid)
    end
    local p = P.instance(G.Process)
    p.id,p.base,p.start = pid,"/proc/"..pid.."/",s[20]
    return p
  end
  G.Process.constructor = bind("pid",0,function(pid)
    if pid == nil or pid == N then pid = select(2,vp.self()) end
    pid = P.index(pid)
    if pid < 0 then P.fail("ValueError","pid must be a positive integer") end
    return process(pid,stat(pid))
  end)
  ns.pid = H.call(B.property,P.native(function(a) return a[1].id end))
  local function method(name,args,fn,required)
    ns[name] = bind("self "..args,1+(required or 0),function(p,...)
      if not P.isinstance(p,G.Process) or not p.id then
        P.fail("TypeError", P.wrong_receiver(name,"Process",p))
      end
      return fn(p,...)
    end,true)
  end
  method("__eq__","other",function(p,other)
    if not P.isinstance(other,G.Process) then return P.notimpl end
    return p.id == other.id and p.start == other.start
  end,1)
  method("__hash__","",function(p) return H.call(B.hash,P.tuple({p.id,p.start})) end)
  local times = H.record("pcputimes","user system children_user children_system iowait")
  local mem = H.record("pmem","rss vms shared text lib data dirty")
  local function memory(p)
    local a = H.words(get(p,"statm"))
    return mem(a[2]*H.page,a[1]*H.page,a[3]*H.page,a[4]*H.page,a[5]*H.page,a[6]*H.page,a[7]*H.page)
  end
  local getters = {
    pid=function(p) return p.id end,
    name=function(p) return check(p).name end,
    exe=function(p) return get(p,"exe",true) end,
    cwd=function(p) return get(p,"cwd",true) end,
    status=function(p) return states[check(p)[1]] or "?" end,
    create_time=function(p) return H.boot()+p.start/H.ticks end,
    num_threads=function(p) return check(p)[18] end,
    ppid=function(p) return check(p)[2] end,
    memory_info=memory,
    cpu_times=function(p)
      local s = check(p)
      return times(s[12]/H.ticks,s[13]/H.ticks,s[14]/H.ticks,s[15]/H.ticks,(s[40] or 0)/H.ticks)
    end,
    username=function(p)
      local uid = get(p,"status"):match("Uid:%s*(%d+)")
      return fs.username(tonumber(uid)) or uid
    end,
    cmdline=function(p)
      local t = {}
      local data = get(p,"cmdline")
      if data == "" and check(p)[1] == "Z" then raise(G.ZombieProcess,p.id) end
      for word in data:gmatch("([^%z]*)%z") do t[#t+1] = word end
      return P.list(t)
    end,
    environ=function(p)
      local d = P.dict()
      for key,value in get(p,"environ"):gmatch("([^=%z]+)=([^%z]*)%z") do P.set(d,key,value) end
      return d
    end
  }
  local file = H.record("popenfile","path fd position mode flags")
  local function descriptors(p)
    local rows = fs.readdir(p.base.."fd")
    if not rows then
      check(p)
      raise(G.AccessDenied,p.id)
    end
    return rows
  end
  getters.open_files = function(p)
    local out = {}
    for _,row in ipairs(descriptors(p)) do
      local fd = row[1]
      local path = fs.readlink(p.base.."fd/"..fd)
      local st = path and path:sub(1,1) == "/" and vp.stat(path)
      local info = st and st.type == "f" and read(p.base.."fdinfo/"..fd)
      if info then
        local pos = tonumber(info:match("pos:%s*(%d+)"))
        local flags = tonumber(info:match("flags:%s*(%d+)"),8)
        local mode = (flags & 3) == 0 and "r" or (flags & 3) == 1 and "w" or "r+"
        if flags & 1024 ~= 0 then mode = mode == "w" and "a" or "a+" end
        out[#out+1] = file(path,tonumber(fd),pos,mode,flags)
      end
    end
    return P.list(out)
  end
  for k,fn in pairs(getters) do
    if k ~= "pid" then method(k,"",fn) end
  end
  method("is_running","",function(p)
    local s = stat(p.id)
    return s ~= nil and s[20] == p.start
  end)
  method("parent","",function(p)
    local pid = check(p)[2]
    local s = stat(pid)
    if s and s[20] <= p.start then return process(pid,s) end
    return N
  end)
  method("children","recursive",function(p,recursive)
    recursive = P.truth(H.optional(recursive,false))
    check(p)
    local children,t = {},{}
    for _,pid in ipairs(ids()) do
      local s = stat(pid)
      if s then
        local list = children[s[2]] or {}
        list[#list+1] = process(pid,s)
        children[s[2]] = list
      end
    end
    local function add(parent)
      for _,child in ipairs(children[parent.id] or {}) do
        if child.start >= parent.start then t[#t+1] = child end
      end
    end
    add(p)
    if recursive then for _,child in ipairs(t) do add(child) end end
    return P.list(t)
  end)
  local function nice(p,value)
    if value == nil or value == N then return check(p)[17] end
    value = P.index(value)
    if value < -20 or value > 19 then P.fail("ValueError", "niceness must be between -20 and 19") end
    check(p)
    local cmd = R.need("sh").P.cmd("/usr/bin/renice","-n",tostring(value),"-p",tostring(p.id))
    if not pcall(cmd.text,cmd) then raise(G.AccessDenied,p.id) end
    return N
  end
  getters.nice = nice
  method("nice","value",nice)
  local memoryFields = {rss=true,vms=true,shared=true,text=true,lib=true,data=true,dirty=true}
  local function percent(p,key)
    key = H.optional(key,"rss")
    if not memoryFields[key] then P.fail("ValueError", "invalid memtype "..P.repr(key)) end
    local value = P.attr(memory(p),key)
    return 100.0*value/H.total()
  end
  getters.memory_percent = percent
  method("memory_percent","memtype",percent)
  local function load(p,t)
    t = H.interval(t)
    local function sample()
      local s = check(p)
      return s[12]+s[13],vp.now()
    end
    local old,start = p.ticks,p.when
    if t > 0 then
      old,start = sample()
      vp.sleep(t)
    end
    p.ticks,p.when = sample()
    if not old then return 0.0 end
    return H.percent((p.ticks-old)/H.ticks,p.when-start)
  end
  getters.cpu_percent = load
  method("cpu_percent","interval",load)
  local function signal(p,sig)
    sig = P.index(sig)
    if sig < 0 or sig > 64 then P.fail("ValueError", "signal number out of range") end
    check(p)
    if p.id <= 0 then raise(G.AccessDenied,p.id) end
    if not vp.kill(p.id,sig) then
      check(p)
      raise(G.AccessDenied,p.id)
    end
    return N
  end
  method("send_signal","sig",signal,1)
  method("terminate","",function(p) return signal(p,15) end)
  method("kill","",function(p) return signal(p,9) end)
  method("wait","timeout",function(p,t)
    local limit = H.interval(t)
    local deadline = vp.now()+limit
    if p.exit ~= nil then return p.exit end
    while true do
      local s = stat(p.id)
      if s and s[20] ~= p.start then return N end
      local rc,reason,sig = vp.wait(p.id,true)
      if rc then
        p.exit = sig and -sig or rc
        return p.exit
      end
      if not s and reason ~= -2 then return N end
      if t ~= nil and t ~= N and vp.now() >= deadline then raise(G.TimeoutExpired,p.id,t) end
      vp.sleep(0.01)
    end
  end)
  local connections = R.need("python/psconnections")(P,H,descriptors)
  method("connections","kind",connections)
  method("net_connections","kind",connections)
  getters.net_connections = connections
  local function keys(attrs)
    local t = {}
    if attrs ~= nil and attrs ~= N then
      local kind = P.kind(attrs)
      if kind ~= "list" and kind ~= "tuple" and kind ~= "set" then
        P.fail("TypeError", "invalid attrs type "..P.repr(P.typeof(attrs)))
      end
      t = H.array(attrs)
      for _,k in ipairs(t) do
        if not getters[k] then P.fail("ValueError","invalid attr name") end
      end
    end
    if #t == 0 then for k in pairs(getters) do t[#t+1] = k end end
    return t
  end
  local function info(p,names,ad)
    local d = P.dict()
    for _,k in ipairs(names) do
      local ok,v = pcall(getters[k],p)
      if not ok then
        if not P.is_exception(v) or not (P.matches(v,G.AccessDenied) or P.matches(v,G.ZombieProcess)) then error(v,0) end
        v = H.optional(ad,N)
      end
      P.set(d,k,v)
    end
    return d
  end
  method("as_dict","attrs ad_value",function(p,attrs,ad) return info(p,keys(attrs),ad) end)
  G.process_iter = bind("attrs ad_value",0,function(attrs,ad)
    local names = attrs ~= nil and attrs ~= N and keys(attrs)
    local list,i = ids(),0
    return P.iterator(function()
      while i < #list do
        i = i+1
        local pid = list[i]
        local s = stat(pid)
        if s then
          local p = process(pid,s)
          if not names then return p end
          local ok,v = pcall(info,p,names,ad)
          if ok then
            P.write_attribute(p,"info",v)
            return p
          end
          if not P.is_exception(v) or not P.matches(v,G.NoSuchProcess) then error(v,0) end
        end
      end
    end)
  end)
end

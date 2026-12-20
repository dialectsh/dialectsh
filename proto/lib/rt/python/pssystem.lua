-- SPDX-License-Identifier: MIT
-- Implement system-wide queries for psutil.
return function(P,G,H)
  local read,bind,record = H.read,H.bind,H.record
  local N = P.none
  local cpu = record("scputimes","user nice system idle iowait irq softirq steal guest guest_nice")
  local function sample()
    local rows = {}
    for id,line in read("/proc/stat"):gmatch("cpu(%d*) +([^\n]+)") do
      rows[#rows+1] = H.words(line)
    end
    return rows
  end
  G.cpu_count = bind("logical",0,function(logical)
    if H.enabled(logical) then return #sample()-1 end
    local cores,n = {},0
    for block in (read("/proc/cpuinfo").."\n"):gmatch("(.-)\n\n") do
      local socket = block:match("physical id%s*:%s*(%d+)")
      local core = block:match("core id%s*:%s*(%d+)")
      if core then
        local key = (socket or "0")..":"..core
        if not cores[key] then cores[key],n = true,n+1 end
      end
    end
    return n > 0 and n or N
  end)
  local function report(rows,per,fn)
    if not per then return fn(rows[1],1) end
    local t = {}
    for i=2,#rows do t[i-1] = fn(rows[i],i) end
    return P.list(t)
  end
  G.cpu_times = bind("percpu",0,function(per)
    per = P.truth(H.optional(per,false))
    return report(sample(),per,function(row)
      for i=1,10 do row[i] = (row[i] or 0)/H.ticks end
      return cpu(table.unpack(row))
    end)
  end)
  local last = {}
  G.cpu_percent = bind("interval percpu",0,function(t,per)
    t,per = H.interval(t),P.truth(H.optional(per,false))
    local prev = last[per]
    if t > 0 then
      prev = sample()
      vp.sleep(t)
    end
    local now = sample()
    last[per] = now
    return report(now,per,function(row,i)
      if not prev or not prev[i] then return 0.0 end
      local total,busy = 0,0
      for j=1,8 do
        local delta = math.max(0,row[j]-prev[i][j])
        total = total+delta
        if j ~= 4 and j ~= 5 then busy = busy+delta end
      end
      return H.percent(busy,total)
    end)
  end)
  local function memory()
    local m = {}
    for k,v in read("/proc/meminfo"):gmatch("(%w+):%s*(%d+)") do m[k] = tonumber(v)*1024 end
    return m
  end
  function H.total() return memory().MemTotal end
  local vm = record("svmem","total available percent used free active inactive buffers cached shared slab")
  G.virtual_memory = bind("",0,function()
    local m = memory()
    local cached = m.Cached+(m.SReclaimable or 0)
    local used = m.MemTotal-m.MemFree-cached-m.Buffers
    local avail = m.MemAvailable or m.MemFree+cached
    return vm(m.MemTotal,avail,H.percent(m.MemTotal-avail,m.MemTotal),used,m.MemFree,
      m.Active,m.Inactive,m.Buffers,cached,m.Shmem,m.Slab)
  end)
  local swap = record("sswap","total used free percent sin sout")
  G.swap_memory = bind("",0,function()
    local m,s = memory(),read("/proc/vmstat")
    local used = m.SwapTotal-m.SwapFree
    return swap(m.SwapTotal,used,m.SwapFree,H.percent(used,m.SwapTotal),
      tonumber(s:match("pswpin (%d+)"))*H.page,tonumber(s:match("pswpout (%d+)"))*H.page)
  end)
  local usage = record("sdiskusage","total used free percent")
  G.disk_usage = bind("path",1,function(path)
    local d = H.method(P.import_name("shutil",nil,0),"disk_usage",path)
    local used,free = P.attr(d,"used"),P.attr(d,"free")
    return usage(P.attr(d,"total"),used,free,H.percent(used,used+free))
  end)
  local partition = record("sdiskpart","device mountpoint fstype opts")
  G.disk_partitions = bind("all",0,function(all)
    all = P.truth(H.optional(all,false))
    local physical,out = {},{}
    for line in read("/proc/filesystems"):gmatch("[^\n]+") do
      if not line:match("^nodev") then physical[line:match("%S+")] = true end
    end
    local function unescape(s)
      return (s:gsub("\\(%d%d%d)",function(o) return string.char(tonumber(o,8)) end))
    end
    for line in read("/proc/self/mounts"):gmatch("[^\n]+") do
      local dev,path,fs,opts = line:match("(%S+) (%S+) (%S+) (%S+)")
      if all or physical[fs] then out[#out+1] = partition(unescape(dev),unescape(path),fs,opts) end
    end
    return P.list(out)
  end)

  local function counters(file,parse,make)
    local previous,offset = {},{}
    return function(per,nowrap)
      per,nowrap = P.truth(H.optional(per,false)),H.enabled(nowrap)
      local out,sum = P.dict(),{}
      for line in read(file):gmatch("[^\n]+") do
        local key,t = parse(line,per)
        if key then
          local raw = {}
          for i,v in ipairs(t) do
            raw[i] = v
            if nowrap then
              offset[key] = offset[key] or {}
              local old = previous[key] and previous[key][i] or 0
              if v < old then offset[key][i] = (offset[key][i] or 0)+old end
              t[i] = v+(offset[key][i] or 0)
            end
            sum[i] = (sum[i] or 0)+t[i]
          end
          if nowrap then previous[key] = raw end
          if per then P.set(out,key,make(table.unpack(t))) end
        end
      end
      if per then return out end
      if #sum == 0 then return N end
      return make(table.unpack(sum))
    end
  end
  local disk = record("sdiskio","read_count write_count read_bytes write_bytes read_time write_time read_merged_count write_merged_count busy_time")
  G.disk_io_counters = bind("perdisk nowrap",0,counters("/proc/diskstats",function(line,per)
    local a = H.words(line)
    if #a < 14 or not per and vp.stat("/sys/class/block/"..a[3].."/partition") then return end
    return a[3],{a[4],a[8],a[6]*512,a[10]*512,a[7],a[11],a[5],a[9],a[13]}
  end,disk))
  local net = record("snetio","bytes_sent bytes_recv packets_sent packets_recv errin errout dropin dropout")
  G.net_io_counters = bind("pernic nowrap",0,counters("/proc/net/dev",function(line)
    local name,data = line:match("(%S+):%s*(.*)")
    if not name then return end
    local a = H.words(data)
    return name,{a[9],a[1],a[10],a[2],a[3],a[11],a[4],a[12]}
  end,net))
  G.AF_LINK = 17
  local addr = record("snicaddr","family address netmask broadcast ptp")
  -- Match host addresses to the most specific directly connected route.
  local function ipv4()
    local routes,out = {},{}
    local function dotted(n)
      return ("%d.%d.%d.%d"):format(n&255,n>>8&255,n>>16&255,n>>24&255)
    end
    for line in (read("/proc/net/route") or ""):gmatch("[^\n]+") do
      local words = {}
      for w in line:gmatch("%S+") do words[#words+1] = w end
      if words[3] == "00000000" and words[8] ~= "00000000" then
        routes[#routes+1] = {name=words[1],base=tonumber(words[2],16),mask=tonumber(words[8],16)}
      end
    end
    local seen = {}
    local trie = read("/proc/net/fib_trie") or ""
    for ip in trie:gmatch("%-%- ([%d.]+)%s+/32 host LOCAL") do
      if not seen[ip] then
        seen[ip] = true
        local n,shift = 0,0
        for octet in ip:gmatch("%d+") do
          n,shift = n | (tonumber(octet)<<shift),shift+8
        end
        local best
        for _,r in ipairs(routes) do
          if n & r.mask == r.base and (not best or r.mask & best.mask == best.mask) then best = r end
        end
        if best then
          local t = out[best.name] or {}
          t[#t+1] = addr(2,ip,dotted(best.mask),dotted(n | ~best.mask),N)
          out[best.name] = t
        end
      end
    end
    return out
  end
  G.net_if_addrs = bind("",0,function()
    local d = P.dict()
    local v4 = ipv4()
    local v6 = read("/proc/net/if_inet6") or ""
    for name in read("/proc/net/dev"):gmatch("(%S+):") do
      local t = v4[name] or {}
      if name == "lo" then t[1] = addr(2,"127.0.0.1","255.0.0.0",N,N) end
      for line in v6:gmatch("[^\n]+") do
        if line:match("%S+$") == name then
          local hex = line:match("^%x+")
          local parts = {}
          for w in hex:gmatch("%x%x%x%x") do parts[#parts+1] = ("%x"):format(tonumber(w,16)) end
          local ip = name == "lo" and "::1" or table.concat(parts,":")
          t[#t+1] = addr(10,ip,N,N,N)
        end
      end
      local mac = read("/sys/class/net/"..name.."/address")
      if mac then t[#t+1] = addr(17,mac:match("%S+"),N,N,N) end
      P.set(d,name,P.list(t))
    end
    return d
  end)
  local user = record("suser","name terminal host started pid")
  G.users = bind("",0,function()
    local t = {}
    local data = read("/run/utmp") or ""
    for i=1,#data-383,384 do
      if string.unpack("i2",data,i) == 7 then
        local function field(pos,n) return data:sub(i+pos,i+pos+n-1):match("^[^%z]*") end
        local host = field(76,256)
        local pid = string.unpack("i4",data,i+4)
        t[#t+1] = user(field(44,32),field(8,32),host ~= "" and host or N,string.unpack("i4",data,i+340)+0.0,pid)
      end
    end
    return P.list(t)
  end)
end

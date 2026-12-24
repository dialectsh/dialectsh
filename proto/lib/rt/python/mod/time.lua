-- SPDX-License-Identifier: MIT
-- Python imports time for clock access, calendar conversion and time formatting.
local expand = R.need("python/strftime").expand
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local N,B=P.none,P.builtins
  local function def(name,f,low,high)
    low=low or 0
    high=high or low
    G[name]=P.native(function(a,k)
      if #k>0 or #a<low or #a>high then P.bad_call(a, k, low, high) end
      return f(table.unpack(a))
    end)
  end
  local function wall()
    local s,_,us=vp.wall()
    return s*1000000000+us*1000
  end
  def("time_ns",wall)
  def("time",function() return wall()/1e9 end)
  local function cpu()
    local u,s=vp.rusage()
    return u+s
  end
  for key,f in pairs({monotonic=vp.now,perf_counter=vp.now,process_time=cpu}) do
    def(key,f)
    def(key.."_ns",function() return math.floor(f()*1e9) end)
  end
  local function thread_ns(...)
    if select("#",...)~=0 then
      P.fail("TypeError", "thread_time() takes no arguments ("..select("#",...).." given)")
    end
    local file <close> = io.open("/proc/thread-self/schedstat","r")
    local line=file and file:read("l")
    local ns=line and tonumber(line:match("^%d+"))
    if not ns then P.fail("OSError","thread scheduling statistics unavailable") end
    return ns
  end
  def("thread_time_ns",thread_ns)
  def("thread_time",function(...) return thread_ns(...)/1e9 end)
  def("get_clock_info",function(name)
    if type(name)~="string" then P.fail("TypeError", P.must_be("get_clock_info() argument 1","str",name)) end
    local wall=name=="time"
    if name=="thread_time" then
      local cls=P.attr(P.import_module("types",0),"SimpleNamespace")
      return P.call(cls,{},{{"implementation","/proc/thread-self/schedstat"},{"monotonic",true},{"adjustable",false},{"resolution",1e-9}})
    end
    local process=name=="process_time"
    if not wall and not process and name~="monotonic" and name~="perf_counter" then P.fail("ValueError","unknown clock") end
    local impl=process and "getrusage(RUSAGE_SELF)" or wall and "clock_gettime(CLOCK_REALTIME)" or "clock_gettime(CLOCK_MONOTONIC)"
    local cls=P.attr(P.import_module("types",0),"SimpleNamespace")
    return P.call(cls,{},{{"implementation",impl},{"monotonic",not wall},{"adjustable",wall},{"resolution",(wall or process) and 1e-6 or 1e-9}})
  end,1)
  def("sleep",function(t)
    if type(t)~="number" then
      P.fail("TypeError", "'"..P.type_name(t).."' object cannot be interpreted as an integer")
    end
    if t<0 then P.fail("ValueError","sleep length must be non-negative") end
    if t~=t then P.fail("ValueError","Invalid value NaN (not a number)") end
    if t>9223372036 then P.fail("OverflowError", "timestamp out of range for platform time_t") end
    if P.scheduler then P.scheduler.sleep(t); return N end
    -- a signal ends vp.sleep early: its Python handler runs now (KeyboardInterrupt ends the sleep), then the sleep
    -- goes on for the time left (PEP 475)
    local deadline=vp.now()+t
    repeat
      vp.sleep(math.max(0,math.min(deadline,P.alarm_deadline and P.alarm_deadline() or deadline)-vp.now()))
      if P.check_signals then P.check_signals(P.current_frame()) end
    until vp.now()>=deadline
    return N
  end,1)
  local now=vp.wall()
  local offset,zone=vp.localoff(now)
  local other,second=vp.localoff(now-15778800)
  if offset>other then offset,other,zone,second=other,offset,second,zone end
  G.timezone,G.altzone,G.daylight,G.tzname=-offset,-other,offset==other and 0 or 1,P.tuple({zone,second})
  local fields={"year","mon","mday","hour","min","sec","wday","yday","isdst"}
  local ns={__module__="time"}
  ns.__repr__=P.native_method(function(a)
    local values={}
    for i,key in ipairs(fields) do values[i]="tm_"..key.."="..P.repr(a[1].storage.data[i]) end
    return "time.struct_time("..table.concat(values,", ")..")"
  end)
  local cls=P.class("struct_time",{B.tuple},ns)
  G.struct_time=cls
  G._STRUCT_TM_ITEMS=11
  local function make(a,z,off)
    if #a<9 or #a>11 then P.bad_call(a, nil, 9) end
    local obj=P.instance(cls)
    obj.storage=P.tuple({table.unpack(a,1,9)})
    obj.zone=H.optional(a[10],H.optional(z,N))
    obj.off=H.optional(a[11],H.optional(off,N))
    return obj
  end
  cls.constructor=P.native(function(a,k)
    local v=H.bind(a,k,{"sequence","dict"})
    if v.sequence==nil or v.dict~=nil and P.kind(v.dict)~="dict" then
      P.fail("TypeError",
        v.sequence==nil and "time.struct_time() missing required argument 'iterable' (pos 1)" or "time.struct_time() takes a dict as second arg, if any")
    end
    local items=H.array(v.sequence)
    if not v.dict then return make(items) end
    return make(items,P.lookup(v.dict,"tm_zone"),P.lookup(v.dict,"tm_gmtoff"))
  end)
  ns.__reduce__=P.native_method(function(a)
    local obj=a[1]
    local attrs=P.dict()
    P.set(attrs,"tm_zone",obj.zone)
    P.set(attrs,"tm_gmtoff",obj.off)
    return P.tuple({cls,P.tuple({obj.storage,attrs})})
  end)
  ns.__reduce_ex__=ns.__reduce__
  for i,key in ipairs(fields) do
    ns["tm_"..key]=P.call(B.property,{P.native(function(a) return a[1].storage.data[i] end)},{})
  end
  for name,key in pairs({tm_zone="zone",tm_gmtoff="off"}) do
    ns[name]=P.call(B.property,{P.native(function(a) return a[1][key] end)},{})
  end
  local function date(t,utc)
    if t==nil or t==N then t=vp.wall() end
    t=H.timestamp(t)
    local ok,d=pcall(os.date,utc and "!*t" or "*t",t)
    -- (the year does not fit the C library's: EOVERFLOW)
    if not ok or not d then P.fail("OSError",75,"Value too large for defined data type") end
    local off,z=0,"GMT"
    if not utc then off,z=vp.localoff(t) end
    return make({d.year,d.month,d.day,d.hour,d.min,d.sec,(d.wday+5)%7,d.yday,d.isdst and 1 or 0},z,off)
  end
  def("gmtime",function(t) return date(t,true) end,0,1)
  def("localtime",function(t) return date(t,false) end,0,1)
  local function parts(obj,name)
    local a=P.payload(obj)
    if P.kind(a)~="tuple" or a.n~=9 then
      P.fail("TypeError",
        P.kind(a)~="tuple" and "Tuple or struct_time argument required" or name.."(): illegal time tuple argument")
    end
    local v={}
    for i=1,9 do
      v[i]=P.index(a.data[i])
      -- (each is a C int)
      if type(v[i])~="number" or v[i]<-2147483648 or v[i]>2147483647 then
        local low=P.ints.negative(v[i])
        P.fail("OverflowError",low and "signed integer is less than minimum" or "signed integer is greater than maximum")
      end
    end
    local d={year=v[1],month=v[2],day=v[3],hour=v[4],min=v[5],sec=v[6]}
    if v[9]>=0 then d.isdst=v[9]>0 end
    return d,v
  end
  local function mktime(d)
    local ok,t=pcall(os.time,d)
    if ok and t then return t end
    -- os.time refuses the last second before 1970, whose number is that of an error
    local before=os.date("*t",-1)
    if d.isdst~=nil and d.isdst~=before.isdst then return end
    for _,key in ipairs({"year","month","day","hour","min","sec"}) do
      if d[key]~=before[key] then return end
    end
    return -1
  end
  def("mktime",function(obj)
    local t=mktime((parts(obj,"mktime")))
    if not t then P.fail("OverflowError","mktime argument out of range") end
    return t*1.0
  end,1)
  local function stamp(d)
    local y,m=d.year,d.month
    if m<=2 then y,m=y-1,m+12 end
    local days=y*365+y//4-y//100+y//400+(153*(m-3)+2)//5+d.day-719469
    return ((days*24+d.hour)*60+d.min)*60+d.sec
  end
  local default="%a %b %d %H:%M:%S %Y"
  local function format(fmt,obj,name)
    if type(fmt)~="string" then P.fail("TypeError", P.must_be("strftime() argument 1","str",fmt)) end
    obj=obj or date()
    local d,v=parts(obj,name or "strftime")
    if d.year< -2147481748 or d.year>2147483647 then P.fail("OverflowError","year out of range") end
    for i,limit in ipairs({12,31,23,59,61}) do
      if v[i+1]<0 or v[i+1]>limit then P.fail("ValueError",fields[i+1].." out of range") end
    end
    if v[7]< -1 or v[8]<0 or v[8]>366 then P.fail("ValueError","day out of range") end
    d.month,d.day=math.max(1,d.month),math.max(1,d.day)
    d.wday,d.yday=(v[7]+1)%7,math.max(1,v[8])
    -- a tuple without them has the local zone's name and, as in CPython, the offset 0; with isdst -1 nothing is known
    d.zone,d.offset=H.optional(obj.zone,N),H.optional(obj.off,N)
    if d.zone==N then d.zone=v[9]>=0 and G.tzname.data[v[9]>0 and 2 or 1] or "" end
    if d.offset==N then d.offset=0 end
    if v[9]<0 then d.offset=nil end
    -- os.time changes the table it is given
    d.epoch=function()
      return mktime({year=d.year,month=d.month,day=d.day,hour=d.hour,min=d.min,sec=d.sec,isdst=d.isdst}) or -1
    end
    return expand(fmt,d)
  end
  def("strftime",format,1,2)
  def("asctime",function(obj) return format("%a %b %e %H:%M:%S %Y",obj,"asctime") end,0,1)
  def("ctime",function(t) return format("%a %b %e %H:%M:%S %Y",date(t)) end,0,1)
  def("strptime",function(s,fmt)
    fmt=fmt or default
    if type(s)~="string" or type(fmt)~="string" then
      P.fail("TypeError",
        P.must_be("strptime() argument "..(type(s)~="string" and 0 or 1),"<class 'str'>",type(s)~="string" and s or fmt))
    end
    local composite={c=default,x="%m/%d/%y",X="%H:%M:%S"}
    fmt=fmt:gsub("%%([cxX])",composite)
    local directives=fmt:gsub("%%%%","")
    if directives:match("%%$") or directives:match("%%[^aAbBcdHIjmMpSUwWxXyYZzfGuV]") then
      local e=P.make_exception(B.ValueError,{"invalid format directive"})
      e.suppressed=true
      P.raise(e)
    end
    if directives:find("%%d") and not directives:find("%%[yYG]") then
      local warn=P.attr(P.import_module("warnings",0),"warn")
      P.call(warn,{"Parsing a day of month without a year is ambiguous",B.DeprecationWarning},{})
    end
    local keys={}
    local patterns={Z="%a+",Y="%d%d%d%d",y="%d%d",a="%a+",A="%a+",b="%a+",B="%a+",p="%a+",j="%d%d?%d?",z="[+-]%d%d:?%d%d"}
    local pat=fmt:gsub("([^%% %w])","%%%1"):gsub("%%(%a)",function(c)
      keys[#keys+1]=c
      return "("..(patterns[c] or "%d%d?")..")"
    end):gsub(" ","%%s+")
    local vals={s:match("^"..pat.."$")}
    if not vals[1] then P.fail("ValueError","time data '"..s.."' does not match format '"..fmt.."'") end
    local v={}
    for i,k in ipairs(keys) do
      if k=="z" then v.z=vals[i] else v[k]=tonumber(vals[i]) or vals[i] end
    end
    if v.y then v.Y=v.y+(v.y<69 and 2000 or 1900) end
    if v.I then v.H=v.I%12+((v.p or ""):lower()=="pm" and 12 or 0) end
    if v.b or v.B then
      for i=1,12 do
        if os.date(v.b and "!%b" or "!%B",stamp{year=2000,month=i,day=1,hour=0,min=0,sec=0}):lower()==(v.b or v.B):lower() then v.m=i end
      end
      if not v.m then
        P.fail("ValueError", "time data "..P.repr(s).." does not match format "..P.repr(fmt))
      end
    end
    local d={year=v.Y or 1900,month=v.m or 1,day=v.d or 1,hour=v.H or 0,min=v.M or 0,sec=v.S or 0}
    local obj=date(stamp(d)+((v.j or 1)-1)*86400,true)
    local a=obj.storage.data
    if not v.j and (a[2]~=d.month or a[3]~=d.day or a[4]~=d.hour or a[5]~=d.min or a[6]~=d.sec) then
      P.fail("ValueError","day is out of range for month")
    end
    a[9]=-1
    obj.zone,obj.off=N,N
    if v.Z then
      local zone=v.Z:upper()
      if zone=="UTC" or zone=="GMT" or zone==G.tzname.data[1]:upper() then a[9]=0
      elseif zone==G.tzname.data[2]:upper() then a[9]=1
      else P.fail("ValueError","unknown timezone") end
      obj.zone=v.Z
    end
    if v.z then
      local sign,h,m=v.z:match("([+-])(%d%d):?(%d%d)")
      if tonumber(h)>23 or tonumber(m)>59 then
        P.fail("ValueError", "time data "..P.repr(s).." does not match format "..P.repr(fmt))
      end
      obj.off=(sign=="-" and -1 or 1)*(tonumber(h)*3600+tonumber(m)*60)
    end
    return obj
  end,1,2)
end
return M

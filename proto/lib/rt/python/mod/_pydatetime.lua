-- SPDX-License-Identifier: MIT
-- Python imports _pydatetime for date, time and timezone classes shared with the duration installer.
local M = {}
function M.init(P, G)
  local D,H=R.need("python/gregorian"),R.need("python/stdlib")(P)
  local N,fail,fmt=P.none,P.fail,string.format
  local T={H=H,D=D}
  function T.defineClassNamespace(name,base)
    local ns={__module__="datetime"}
    G[name]=P.class(name,{base},ns)
    G[name].native_name="datetime."..name
    return ns
  end
  -- The duration installer consumes this hook.
  T.class=T.defineClassNamespace
  function T.fields(ns,names)
    for k in names:gmatch("%w+") do
      ns[k]=H.call(P.builtins.property,P.native(function(a) return a[1][k] end))
    end
  end
  function T.func(names,f,max) return D.bind(P,names,f,false,max) end
  function T.bindMethod(names,f,max) return D.bind(P,names,f,true,max) end
  T.method=T.bindMethod
  function T.round(x)
    local i=math.floor(x)
    if x-i>0.5 or x-i==0.5 and i%2==1 then return i+1 end
    return i
  end
  function T.hash(x) return H.call(P.builtins.hash,x) end
  function T.compare(ns,cmp)
    for key,op in pairs({eq="==",ne="~=",lt="<",le="<=",gt=">",ge=">="}) do
      ns["__"..key.."__"]=T.bindMethod("self other",function(x,y)
        local c=cmp(x,y,op)
        if c==nil then return P.notimpl end
        if key=="eq" then return c==0 end
        if key=="ne" then return c~=0 end
        if key=="lt" then return c<0 end
        if key=="le" then return c<=0 end
        if key=="gt" then return c>0 end
        return c>=0
      end)
    end
  end
  R.need("python/duration")(P,G,T)
  local delta,total=T.delta,T.total
  local day=86400000000
  local date,time=T.defineClassNamespace("date"),T.defineClassNamespace("time")
  local dt=T.defineClassNamespace("datetime",G.date)
  T.date,T.time,T.dt=date,time,dt
  local tz=T.defineClassNamespace("tzinfo")
  local zone=T.defineClassNamespace("timezone",G.tzinfo)
  G.MINYEAR,G.MAXYEAR=1,9999
  local ymd="year month day"
  local hms="hour minute second microsecond tzinfo fold"
  local all=ymd.." "..hms
  T.fields(date,ymd)
  T.fields(time,hms)
  T.fields(dt,hms)
  local function value(msg) fail("ValueError",msg) end
  local function checkzone(z)
    if z~=N and not P.isinstance(z,G.tzinfo) then
      fail("TypeError","tzinfo argument must be None or of a tzinfo subclass, not type '"..P.typeof(z).name.."'")
    end
    return z
  end
  T.checkzone=checkzone
  local function range(n,key,max)
    if n==nil then return 0 end
    n=D.index(P,n)
    if n<0 or n>max then value(key.." must be in 0.."..max) end
    return n
  end
  local function clock(x,hour,minute,second,microsecond,tzinfo,fold)
    x.hour=range(hour,"hour",23)
    x.minute=range(minute,"minute",59)
    x.second=range(second,"second",59)
    x.microsecond=range(microsecond,"microsecond",999999)
    x.fold=fold==nil and 0 or D.index(P,fold)
    if x.fold~=0 and x.fold~=1 then value("fold must be either 0 or 1") end
    x.tzinfo=checkzone(tzinfo==nil and N or tzinfo)
    x.us=((x.hour*60+x.minute)*60+x.second)*1000000+x.microsecond
    return x
  end
  local function make(cls,year,month,day,...)
    for i,k in ipairs({"year","month","day"}) do
      if ({year,month,day})[i]==nil then fail("TypeError",fmt("function missing required argument '%s' (pos %d)",k,i)) end
    end
    year,month,day=D.index(P,year),D.index(P,month),D.index(P,day)
    if year<1 or year>9999 then value("year "..year.." is out of range") end
    if month<1 or month>12 then value("month must be in 1..12") end
    if day<1 or day>D.length(year,month) then value("day is out of range for month") end
    local x=P.instance(cls)
    x.year,x.month,x.day,x.ord=year,month,day,D.ordinal(year,month,day)
    if P.issubclass(cls,G.datetime) then return clock(x,...) end
    return x
  end
  local function tm(...) return clock(P.instance(G.time),...) end
  T.make,T.tm=make,tm
  local function construct(cls,names,size,max)
    local regular=T.func(names,function(...)
      if cls==G.time then return tm(...) end
      return make(cls,...)
    end,max)
    return P.native(function(a,k)
      if #k>0 or #a>(cls==G.date and 1 or 2) then return P.call(regular,a,k) end
      local raw
      if type(a[1])=="string" and utf8.len(a[1])==size then
        raw=P.buffer(H.method(a[1],"encode","latin1"))
      elseif P.kind(a[1])=="bytes" then raw=P.buffer(a[1]) end
      if not raw or #raw~=size then return P.call(regular,a,k) end
      local field=raw:byte(cls==G.time and 1 or 3)
      if cls~=G.date then field=field&127 end
      if cls==G.time and field>23 or cls~=G.time and (field<1 or field>12) then
        return P.call(regular,a,k)
      end
      local zoneArg=H.optional(a[2],N)
      if zoneArg~=N and not P.isinstance(zoneArg,G.tzinfo) then fail("TypeError","bad tzinfo state arg") end
      -- Pickles contain stored fields, including a fold bit in the hour or month.
      local x=P.instance(cls)
      if cls~=G.time then
        local y,m,d=string.unpack(">I2BB",raw)
        x.year,x.month,x.day=y,field,d
        x.ord=D.ordinal(y,field,d)
        if cls==G.date then return x end
        x.fold=m>>7
      end
      local h,b,s,u=string.unpack(">BBBI3",raw,size-5)
      if cls==G.time then x.fold,h=h>>7,field end
      x.hour,x.minute,x.second,x.microsecond=h,b,s,u
      x.tzinfo=zoneArg
      x.us=((h*60+b)*60+s)*1000000+u
      return x
    end)
  end
  G.date.constructor=construct(G.date,ymd,4)
  G.datetime.constructor=construct(G.datetime,all,10,8)
  G.time.constructor=construct(G.time,hms,6,5)
  for name,ns in pairs({date=date,time=time,datetime=dt,timedelta=G.timedelta.namespace}) do
    local base=G[name]
    ns.__new__=P.native(function(a,k)
      local cls=a[1]
      if P.kind(cls)~="class" or not P.issubclass(cls,base) then
        fail("TypeError", P.bad_allocation(name,cls))
      end
      local x=P.call(base.constructor,{table.unpack(a,2)},k)
      x.cls=cls
      return x
    end)
  end
  local function split(cls,n,u,z,fold)
    n=n+u//day
    if n<1 or n>3652059 then fail("OverflowError","date value out of range") end
    local y,m,d=D.parts(n)
    return make(cls,y,m,d,u//3600000000%24,u//60000000%60,u//1000000%60,u%1000000,z,fold)
  end
  T.split=split
  function T.offsetstr(u,sep)
    local sign=u<0 and "-" or "+"
    u=math.abs(u)
    local t=fmt("%s%02d%s%02d",sign,u//3600000000,sep,u//60000000%60)
    if u%60000000~=0 then t=t..fmt("%s%02d",sep,u//1000000%60) end
    if u%1000000~=0 then t=t..fmt(".%06d",u%1000000) end
    return t
  end
  local function fixed(off,name)
    if off==nil then fail("TypeError","timezone() missing required argument 'offset' (pos 1)") end
    if not P.isinstance(off,G.timedelta) then fail("TypeError","timezone() argument 1 must be datetime.timedelta, not "..P.typeof(off).name) end
    if name~=nil and type(name)~="string" then fail("TypeError","timezone() argument 2 must be str, not "..(name==N and "None" or P.typeof(name).name)) end
    if off.days< -1 or off.days>0 or total(off)==-day then
      value("offset must be a timedelta strictly between -timedelta(hours=24) and timedelta(hours=24), not "..P.repr(off)..".")
    end
    if not name and total(off)==0 and G.UTC then return G.UTC end
    local x=P.instance(G.timezone)
    x.off,x.label=off,name
    return x
  end
  T.fixed=fixed
  tz.__reduce__=T.bindMethod("self",function(x)
    local init=H.get(x,"__getinitargs__")
    local args=init==N and P.tuple({}) or H.call(init)
    return P.tuple({x.cls,args,H.instance_state(x)})
  end)
  zone.__reduce__ = P.native_method(function(a)
    return P.tuple({G.timezone,P.tuple({a[1].off,a[1].label})})
  end)
  for _,ns in ipairs({date,time,dt}) do
    local function reduce(x,proto)
      local high=proto>=4 and x.fold==1 and 128 or 0
      local raw=""
      if x.ord then raw=string.pack(">I2BB",x.year,x.month+high,x.day) end
      if x.us then
        raw=raw..string.pack(">BBBI3",x.hour+(x.ord and 0 or high),x.minute,x.second,x.microsecond)
      end
      local args={P.bytes(raw)}
      if x.tzinfo~=N then args[2]=x.tzinfo end
      return P.tuple({x.cls,P.tuple(args)})
    end
    ns.__reduce__=T.bindMethod("self",function(x) return reduce(x,2) end)
    ns.__reduce_ex__=T.bindMethod("self protocol",function(x,p) return reduce(x,P.index(p)) end)
  end
  G.timezone.constructor=T.func("offset name",fixed)
  G.UTC=fixed(delta(0,0))
  zone.utc=G.UTC
  zone.min,zone.max=fixed(delta(0,60000000-day)),fixed(delta(0,day-60000000))
  local function label(x)
    return x.label or (total(x.off)==0 and "UTC" or "UTC"..T.offsetstr(total(x.off),":"))
  end
  local bindMethod=T.bindMethod
  zone.__str__=bindMethod("self",label)
  zone.__repr__=bindMethod("self",function(x)
    if x==G.UTC then return "datetime.timezone.utc" end
    return "datetime.timezone("..P.repr(x.off)..(x.label and ", "..P.repr(x.label) or "")..")"
  end)
  zone.__eq__=bindMethod("self other",function(x,y)
    return P.isinstance(y,G.timezone) and total(x.off)==total(y.off)
  end)
  zone.__hash__=bindMethod("self",function(x) return T.hash(x.off) end)
  local function offset(x,key)
    if not x.tzinfo or x.tzinfo==N then return N end
    local v=H.method(x.tzinfo,key,x.ord and x or N)
    if v~=N and key~="tzname" then
      if not P.isinstance(v,G.timedelta) then fail("TypeError","tzinfo."..key.."() must return None or timedelta, not '"..P.typeof(v).name.."'") end
      if v.days< -1 or v.days>0 or total(v)==-day then value("offset must be a timedelta strictly between -timedelta(hours=24) and timedelta(hours=24).") end
    end
    return v
  end
  for _,key in ipairs({"utcoffset","dst","tzname"}) do
    tz[key]=bindMethod("self dt",function() fail("NotImplementedError","a tzinfo subclass must implement "..key.."()") end)
    zone[key]=bindMethod("self dt",function(x,d)
      if d~=N and not P.isinstance(d,G.datetime) then
        fail("TypeError",key.."(dt) argument must be a datetime instance or None, not "..P.typeof(d).name)
      end
      if key=="tzname" then return label(x) end
      return key=="dst" and N or x.off
    end)
    time[key]=bindMethod("self",function(x) return offset(x,key) end)
    dt[key]=time[key]
  end
  function T.off(x)
    local v=offset(x,"utcoffset")
    if v~=N then return total(v) end
  end
  local function shift(x,t,sign)
    if not P.isinstance(t,G.timedelta) or not t.days then fail("TypeError","expected timedelta") end
    local u=x.us and x.us+sign*(t.seconds*1000000+t.microseconds) or 0
    return split(x.cls,x.ord+sign*t.days,u,x.tzinfo)
  end
  for _,ns in ipairs({tz,zone}) do
    ns.fromutc=bindMethod("self dt",function(z,x)
      if not P.isinstance(x,G.datetime) then fail("TypeError","fromutc: argument must be a datetime") end
      if x.tzinfo~=z then value("fromutc: dt.tzinfo is not self") end
      if z.off then return shift(x,z.off,1) end
      local a,b=T.off(x),offset(x,"dst")
      if not a or b==N then value("fromutc: non-None utcoffset() and dst() results required") end
      local base=shift(x,delta(0,a-total(b)),1)
      return shift(base,offset(base,"dst"),1)
    end)
  end
  local function difference(x,y,op)
    local a,b
    if x.tzinfo~=y.tzinfo then
      a,b=T.off(x),T.off(y)
      if x.ord and (op=="==" or op=="~=") then
        for _,v in ipairs({x,y}) do
          if v.tzinfo and v.tzinfo~=N and not P.isinstance(v.tzinfo,G.timezone) then
            local other=P.call(P.attr(v,"replace"),{},{{"fold",1-v.fold}})
            if T.off(other)~=T.off(v) then return 1,0 end
          end
        end
      end
    end
    if (a==nil)~=(b==nil) then
      if op=="==" or op=="~=" then return 1,0 end
      fail("TypeError","can't "..(op and "compare" or "subtract").." offset-naive and offset-aware "..x.cls.name.."s")
    end
    return (x.ord or 0)-(y.ord or 0),(x.us or 0)-(y.us or 0)-(a or 0)+(b or 0)
  end
  local function compatible(x,y)
    if not x.ord then return P.isinstance(y,G.time) end
    return P.isinstance(y,G.date) and (x.us==nil)==(y.us==nil)
  end
  for _,ns in ipairs({date,dt,time}) do
    T.compare(ns,function(x,y,op)
      if not compatible(x,y) then
        if x.ord and P.isinstance(y,G.date) and op~="==" and op~="~=" then
          fail("TypeError",fmt("'%s' not supported between instances of 'datetime.%s' and 'datetime.%s'",op,x.cls.name,y.cls.name))
        end
        return
      end
      local d,u=difference(x,y,op)
      return d*day+u
    end)
    ns.__hash__=bindMethod("self",function(x)
      if x.fold==1 then x=P.call(P.attr(x,"replace"),{},{{"fold",0}}) end
      return T.hash((x.ord or 0)*day+(x.us or 0)-(T.off(x) or 0))
    end)
    ns.replace=P.native_method(function(a,k)
      local x=a[1]
      local names=ns==date and ymd or ns==time and hms or all
      local args,index={},{}
      for name in names:gmatch("%w+") do
        args[#args+1]=x[name]
        index[name]=#args
      end
      if #a>#args+1 then P.too_many(#a-1,0,#args) end
      for i=2,#a do args[i-1]=a[i] end
      for _,pair in ipairs(k) do
        local i=index[pair[1]]
        if not i then fail("TypeError","replace() got an unexpected keyword argument '"..pair[1].."'") end
        if i<#a then fail("TypeError", "replace() got multiple values for argument "..P.repr(pair[1])) end
        args[i]=pair[2]
      end
      if x.cls~=G.time and x.cls~=G.datetime and x.cls~=G.date then
        local kw={}
        if x.us then kw={{"fold",table.remove(args)}} end
        return P.call(x.cls,args,kw)
      end
      if ns==time then return clock(P.instance(x.cls),table.unpack(args)) end
      return make(x.cls,table.unpack(args))
    end)
    ns.__replace__=ns.replace
  end
  date.__add__=bindMethod("self other",function(x,y)
    if P.isinstance(y,G.timedelta) then return shift(x,y,1) end
    return P.notimpl
  end)
  date.__radd__=date.__add__
  date.__sub__=bindMethod("self other",function(x,y)
    if P.isinstance(y,G.timedelta) then return shift(x,y,-1) end
    if compatible(x,y) then return delta(difference(x,y)) end
    if P.isinstance(y,G.date) then
      fail("TypeError",fmt("unsupported operand type(s) for -: 'datetime.%s' and 'datetime.%s'",x.cls.name,y.cls.name))
    end
    return P.notimpl
  end)
  date.toordinal=bindMethod("self",function(x) return x.ord end)
  date.weekday=bindMethod("self",function(x) return (x.ord-1)%7 end)
  date.isoweekday=bindMethod("self",function(x) return (x.ord-1)%7+1 end)
  local iso={__module__="datetime"}
  local ic=P.class("IsoCalendarDate",{P.builtins.tuple},iso)
  T.fields(iso,"year week weekday")
  iso.__repr__=bindMethod("self",function(x)
    return fmt("datetime.IsoCalendarDate(year=%d, week=%d, weekday=%d)",x.year,x.week,x.weekday)
  end)
  iso.__str__=iso.__repr__
  iso.__reduce__=bindMethod("self",function(x)
    return P.tuple({P.builtins.tuple,P.tuple({x.storage})})
  end)
  date.isocalendar=bindMethod("self",function(x)
    local r=P.instance(ic)
    r.weekday=(x.ord-1)%7+1
    r.year=D.parts(x.ord+4-r.weekday)
    r.week=(x.ord-D.week1(r.year))//7+1
    r.storage=P.tuple({r.year,r.week,r.weekday})
    return r
  end)
  function T.week(y,w,d)
    if y<1 or y>9999 then value("Year is out of range: "..y) end
    local n=D.week1(y)+(w-1)*7
    if w<1 or w>53 or n>=D.week1(y+1) then value("Invalid week: "..w) end
    if d<1 or d>7 then value("Invalid weekday: "..d.." (range is [1, 7])") end
    return D.parts(n+d-1)
  end
  for ns,cls in pairs({[date]=G.date,[dt]=G.datetime}) do
    ns.fromordinal=T.func("n",function(n)
      n=D.index(P,n)
      if n<1 then value("ordinal must be >= 1") end
      if n>2147483647 then fail("OverflowError", "signed integer is greater than maximum") end
      return make(cls,D.parts(n))
    end)
    ns.fromisocalendar=T.func("year week day",function(y,w,d) return make(cls,T.week(D.index(P,y),D.index(P,w),D.index(P,d))) end)
    ns.min=make(cls,1,1,1)
    ns.max=make(cls,9999,12,31,23,59,59,999999)
    ns.resolution=ns==date and delta(1,0) or delta(0,1)
  end
  time.min,time.max,time.resolution=tm(),tm(23,59,59,999999),dt.resolution
  dt.date=bindMethod("self",function(x) return make(G.date,x.year,x.month,x.day) end)
  dt.time=bindMethod("self",function(x) return tm(x.hour,x.minute,x.second,x.microsecond,N,x.fold) end)
  dt.timetz=bindMethod("self",function(x) return tm(x.hour,x.minute,x.second,x.microsecond,x.tzinfo,x.fold) end)
  dt.combine=T.func("date time tzinfo",function(d,t,z)
    if d==nil or t==nil then
      fail("TypeError", "combine() missing required argument "..(d==nil and "'date' (pos 1)" or "'time' (pos 2)"))
    end
    if not P.isinstance(d,G.date) then fail("TypeError","combine() argument 1 must be datetime.date, not "..P.typeof(d).name) end
    if not P.isinstance(t,G.time) then fail("TypeError","combine() argument 2 must be datetime.time, not "..P.typeof(t).name) end
    return make(G.datetime,d.year,d.month,d.day,t.hour,t.minute,t.second,t.microsecond,z==nil and t.tzinfo or z,t.fold)
  end)
  R.need("python/datetime_clock")(P,G,T)
  R.need("python/datetime_format")(P,G,T)
  local factories={"fromordinal","fromisocalendar","fromisoformat","fromtimestamp","today",
    "now","utcnow","utcfromtimestamp","strptime","combine"}
  for ns,base in pairs({[date]=G.date,[time]=G.time,[dt]=G.datetime}) do
    for _,key in ipairs(factories) do
      local create=ns[key]
      if create then
        ns[key]=H.call(P.builtins.classmethod,P.native(function(a,k)
          local x=P.call(create,{table.unpack(a,2)},k)
          if a[1]==base then return x end
          local args,kw={},{}
          if x.ord then args={x.year,x.month,x.day} end
          if x.us then
            for _,v in ipairs({x.hour,x.minute,x.second,x.microsecond,x.tzinfo}) do args[#args+1]=v end
            if x.fold==1 then kw={{"fold",1}} end
          end
          return P.call(a[1],args,kw)
        end))
      end
    end
  end
end
return M

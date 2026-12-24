-- SPDX-License-Identifier: MIT
-- Install ISO and format-string conversions for the datetime module.
local expand = R.need("python/strftime").expand
return function(P, G, T)
  local D = T.D
  local JAN_1_1900 = 693596
  local date,time,dt=T.date,T.time,T.dt
  local fmt,method=string.format,T.method
  local function value_error(s) P.fail("ValueError",s) end
  local function day(x) return fmt("%04d-%02d-%02d",x.year,x.month,x.day) end
  local function clock(x,spec)
    local s=fmt("%02d:%02d:%02d",x.hour,x.minute,x.second)
    if not spec or spec=="auto" then spec=x.microsecond==0 and "seconds" or "microseconds" end
    if spec=="hours" then s=s:sub(1,2)
    elseif spec=="minutes" then s=s:sub(1,5)
    elseif spec=="milliseconds" then s=s..fmt(".%03d",x.microsecond//1000)
    elseif spec=="microseconds" then s=s..fmt(".%06d",x.microsecond)
    elseif spec~="seconds" then value_error("Unknown timespec value") end
    local off=T.off(x)
    return s..(off and T.offsetstr(off,":") or "")
  end
  date.isoformat=method("self",day)
  date.__str__=date.isoformat
  time.isoformat=method("self timespec",clock)
  time.__str__=time.isoformat
  dt.isoformat=method("self sep timespec",function(x,sep,spec)
    if sep~=nil and (type(sep)~="string" or utf8.len(sep,1,-1,true)~=1) then
      P.fail("TypeError","isoformat() argument 1 must be a unicode character, not "..P.typeof(sep).name)
    end
    return day(x)..(sep or "T")..clock(x,spec)
  end)
  dt.__str__=method("self",function(x) return day(x).." "..clock(x) end)
  local function repr(x)
    local args={}
    if x.ord then args={x.year,x.month,x.day} end
    if x.us then
      args[#args+1]=x.hour
      args[#args+1]=x.minute
      if x.second+x.microsecond>0 then args[#args+1]=x.second end
      if x.microsecond>0 then args[#args+1]=x.microsecond end
      if x.fold==1 then args[#args+1]="fold=1" end
      if x.tzinfo~=P.none then args[#args+1]="tzinfo="..P.repr(x.tzinfo) end
    end
    return "datetime."..x.cls.name.."("..table.concat(args,", ")..")"
  end
  date.__repr__=method("self",repr)
  time.__repr__=date.__repr__
  local function fraction(digits) return tonumber((digits.."000000"):sub(1,6)) end
  local function parts(s,bad)
    local main,frac=s:match("^(.-)[.,](%d+)$")
    s=main or s
    if not (s:match("^%d%d$") or s:match("^%d%d:?%d%d$") or s:match("^%d%d:%d%d:%d%d$") or s:match("^%d%d%d%d%d%d$")) then bad() end
    s=s:gsub(":","").."0000"
    return tonumber(s:sub(1,2)),tonumber(s:sub(3,4)),tonumber(s:sub(5,6)),fraction(frac or "")
  end
  local function zone(s,bad,name)
    if s=="Z" then return T.fixed(T.delta(0,0),name) end
    local h,m,b,u=parts(s:sub(2),bad)
    local sign=s:sub(1,1)=="-" and -1 or 1
    return T.fixed(T.delta(0, sign * (((h * 60 + m) * 60 + b) * D.US_PER_SECOND + u)), name)
  end
  local function parseclock(s,bad)
    local start=s:find("[Z+-]")
    local z
    if start then
      z=zone(s:sub(start),bad)
      s=s:sub(1,start-1)
    end
    local h,m,b,u=parts(s,bad)
    return h,m,b,u,z
  end
  local function parse(cls,s)
    if type(s)~="string" then P.fail("TypeError","fromisoformat: argument must be str") end
    local function bad() value_error("Invalid isoformat string: "..P.repr(s)) end
    if cls==G.time then return T.tm(parseclock((s:gsub("^T","")),bad)) end
    local y,m,d,rest=s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
    if not y then y,m,d,rest=s:match("^(%d%d%d%d)(%d%d)(%d%d)(.*)$") end
    if not y then
      local w
      y,w,d,rest=s:match("^(%d%d%d%d)%-W(%d%d)%-(%d)(.*)$")
      if not y then
        y,w,d,rest=s:match("^(%d%d%d%d)W(%d%d)(%d)(.*)$")
        -- A numeric separator may follow the week without a weekday.
        if y and #rest:match("^%d*")>0 and #rest:match("^%d*")%2==0 then
          rest,d=d..rest,nil
        end
      end
      if not y then y,w,rest=s:match("^(%d%d%d%d)%-?W(%d%d)(.*)$") end
      if not y then bad() end
      local ok,a,b,c=pcall(T.week,tonumber(y),tonumber(w),tonumber(d) or 1)
      if not ok then bad() end
      y,m,d=a,b,c
    end
    y,m,d=tonumber(y),tonumber(m),tonumber(d)
    if rest=="" then return T.make(cls,y,m,d) end
    if cls==G.date then bad() end
    return T.make(cls,y,m,d,parseclock(rest:sub(utf8.offset(rest,2) or #rest+1),bad))
  end
  local function format(x,f)
    if type(f)~="string" then P.fail("TypeError",P.must_be("strftime() argument 1","str",f)) end
    local ordinal = x.ord or JAN_1_1900
    local v = {year=x.year or 1900, month=x.month or 1, day=x.day or 1, hour=x.hour or 0, min=x.minute or 0,
      sec=x.second or 0, wday=ordinal % 7, yday=ordinal - D.ordinal(x.year or 1900, 1, 1) + 1}
    function v.epoch()
      local ok,t=pcall(os.time,{year=v.year,month=v.month,day=v.day,hour=v.hour,min=v.min,sec=v.sec})
      return ok and t or -1
    end
    local own = {f=function() return fmt("%06d",x.microsecond or 0) end}
    own.z = function(sep)
      local off=T.off(x)
      return off and T.offsetstr(off,sep or "") or ""
    end
    own[":z"] = function() return own.z(":") end
    function own.Z()
      if not x.us then return "" end
      local name=T.H.method(x,"tzname")
      if name~=P.none and type(name)~="string" then P.fail("TypeError","tzname must return a string or None") end
      return name~=P.none and name or ""
    end
    return expand(f,v,own)
  end
  date.ctime=method("self",function(x) return format(x,"%a %b %e %H:%M:%S ")..fmt("%04d",x.year) end)
  for ns,cls in pairs({[date]=G.date,[time]=G.time,[dt]=G.datetime}) do
    ns.fromisoformat=T.func("date_string",function(s) return parse(cls,s) end)
    ns.strftime=method("self format",format)
    ns.__format__=method("self format",function(x,f) return f=="" and P.show(x) or T.H.method(x,"strftime",f) end)
  end
  local patterns={Y="%d%d%d%d",G="%d%d%d%d",y="%d%d",a="%a+",A="%a+",b="%a+",B="%a+",p="%a*",Z="%a+",j="%d%d?%d?",d=" ?%d%d?"}
  patterns.f="%d%d?%d?%d?%d?%d?"
  patterns.z="[Z+-][%d:.]*"
  dt.strptime=T.func("date_string format",function(s,f)
    if type(s)~="string" or type(f)~="string" then
      P.fail("TypeError",
        P.must_be("strptime() argument "..(type(s)~="string" and 1 or 2),"str",type(s)~="string" and s or f))
    end
    local function bad() value_error("time data "..P.repr(s).." does not match format "..P.repr(f)) end
    local keys,pat={},{"^"}
    local composites={c="%a %b %d %H:%M:%S %Y",x="%m/%d/%y",X="%H:%M:%S"}
    f=f:gsub("%%(.)",function(k) return composites[k] or "%"..k end)
    local i=1
    while i<=#f do
      local c=f:sub(i,i)
      if c=="%" then
        i=i+1
        c=f:sub(i,i)
        if c=="%" then pat[#pat+1]="%%"
        else
          if not patterns[c] and not c:match("[mHIMSVuwWU]") then value_error("'"..c.."' is a bad directive in format "..P.repr(f)) end
          keys[#keys+1]=c
          pat[#pat+1]="("..(patterns[c] or "%d%d?")..")"
        end
      elseif c:match("%s") then
        pat[#pat+1]="%s+"
        while f:sub(i+1,i+1):match("%s") do i=i+1 end
      else pat[#pat+1]=c:gsub("(%W)","%%%1") end
      i=i+1
    end
    local seen={}
    for _,key in ipairs(keys) do seen[key]=true end
    if seen.d and not (seen.Y or seen.y or seen.G) then
      local msg="Parsing dates involving a day of month without a year is ambiguous"
      T.H.method(P.import_module("warnings",0),"warn",msg,P.builtins.DeprecationWarning)
    end
    local vals={s:match(table.concat(pat).."()")}
    if not vals[1] then bad() end
    if vals[#vals]<=#s then value_error("unconverted data remains: "..s:sub(vals[#vals])) end
    local v={}
    for j,k in ipairs(keys) do
      if k=="f" then v.f=fraction(vals[j])
      elseif k=="z" then v.z=vals[j]
      else v[k]=tonumber(vals[j]) or vals[j] end
    end
    if v.y then v.Y=v.y+(v.y<69 and 2000 or 1900) end
    if v.p and not v.p:lower():match("^[ap]m$") then bad() end
    if v.Z and v.Z:upper()~="UTC" and v.Z:upper()~="GMT" then bad() end
    if v.z and v.z~="Z" then
      local compact=v.z:gsub(":","")
      local digits=compact:match("^[+-](%d+)")
      if not digits or (#digits~=4 and #digits~=6) or tonumber(digits:sub(3,4))>59 then bad() end
      if #digits==6 and tonumber(digits:sub(5))>59 then bad() end
    end
    if v.I then
      if v.I<1 or v.I>12 then bad() end
      v.H=v.I%12+((v.p or ""):lower()=="pm" and 12 or 0)
    end
    if v.b or v.B then
      for month=1,12 do
        local ordinal = D.ordinal(2000, month, 1)
        local stamp = (ordinal - D.UNIX_EPOCH_ORDINAL) * D.SECONDS_PER_DAY
        local label = os.date(v.b and "!%b" or "!%B", stamp)
        if label:lower() == (v.b or v.B):lower() then v.m = month end
      end
      if not v.m then bad() end
    end
    local y,m,d=v.Y or 1900,v.m or 1,v.d or 1
    if m<1 or m>12 or d<1 or d>31 or (v.H or 0)>23 or (v.M or 0)>59 then bad() end
    local weekday=v.u or (v.w and (v.w+6)%7+1)
    if v.a or v.A then
      for n=1,7 do
        local label = os.date(v.a and "!%a" or "!%A", (n + 3) * D.SECONDS_PER_DAY)
        if label:lower() == (v.a or v.A):lower() then weekday = n end
      end
      if not weekday then bad() end
    end
    local suffix=" and a weekday directive ('%A', '%a', '%w', or '%u')."
    if v.G and not (v.V and weekday) then
      value_error("ISO year directive '%G' must be used with the ISO week directive '%V'"..suffix)
    elseif v.V and not (v.G and weekday) then
      if v.Y and weekday then value_error("ISO week directive '%V' is incompatible with the year directive '%Y'. Use the ISO year '%G' instead.") end
      value_error("ISO week directive '%V' must be used with the ISO year directive '%G'"..suffix)
    end
    if (v.W and v.W>53) or (v.U and v.U>53) then bad() end
    if v.j then
      if v.j<1 or v.j>366 then bad() end
      y,m,d=D.parts(D.ordinal(y,1,v.j))
    elseif v.G and v.V and weekday then
      y,m,d=T.week(v.G,v.V,weekday)
    elseif (v.W or v.U) and weekday then
      local jan=D.ordinal(y,1,1)
      local first=v.W and 1 or 7
      local week=v.W or v.U
      local start=jan-((jan-first)%7)
      if week>0 then start=jan+(first-jan)%7+(week-1)*7 end
      y,m,d=D.parts(start+(weekday-first)%7)
    end
    return T.make(G.datetime,y,m,d,v.H,v.M,v.S,v.f,v.z and zone(v.z,bad,v.Z))
  end)
end

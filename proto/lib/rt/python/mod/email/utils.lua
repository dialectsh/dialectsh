-- SPDX-License-Identifier: MIT
-- Python imports email.utils for address formatting, message IDs and date conversion.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local N=P.none
  local fn=R.need("python/nativeargs")(P)
  G.format_datetime=fn({"dt","usegmt"},1,function(dt,usegmt)
    local tz=P.attr(dt,"tzinfo")
    local zone=tz==N and "-0000" or H.method(dt,"strftime","%z")
    if P.truth(H.optional(usegmt,false)) then
      if not P.eq(tz,P.attr(P.import_module("datetime",0),"UTC")) then
        P.fail("ValueError","usegmt option requires a UTC datetime")
      end
      zone="GMT"
    end
    return H.method(dt,"strftime","%a, %d %b %Y %H:%M:%S ")..zone
  end)
  G.localtime=fn({"dt","isdst"},0,function(dt,isdst)
    if isdst~=nil and isdst~=-1 then
      local msg="The 'isdst' parameter to 'localtime' is deprecated and slated for removal in Python 3.14"
      H.method(P.import_module("warnings",0),"warn",msg,P.builtins.DeprecationWarning)
    end
    if dt==nil or dt==N then dt=H.method(P.attr(P.import_module("datetime",0),"datetime"),"now") end
    return H.method(dt,"astimezone")
  end)
  G.parsedate_to_datetime=P.native(function(a)
    local s=a[1]
    local day,month,year,h,min,sec,z=s:match("(%d+)[ %-](%a+)[ %-](%d+)%s+(%d+):(%d+):?(%d*)%s*([%w+-]*)")
    local idx=month and ("janfebmaraprmayjunjulaugsepoctnovdec"):find(month:lower(),1,true)
    if not idx then P.fail("ValueError","Invalid date value or format") end
    year=tonumber(year)
    if year<100 then year=year+(year<69 and 2000 or 1900) end
    local dt=P.import_module("datetime",0)
    local tz=N
    local sign,hr,m=z:match("^([+-])(%d%d)(%d%d)$")
    if z:match("^[+-]%d%d%d%d%d+") then P.fail("ValueError","Invalid timezone offset") end
    local delta=({GMT=0,UTC=0,UT=0,Z=0,EST=-300,EDT=-240,CST=-360,CDT=-300,MST=-420,MDT=-360,PST=-480,PDT=-420})[z:upper()]
    if sign and z~="-0000" then delta=(sign=="-" and -1 or 1)*(hr*60+tonumber(m)) end
    if delta then tz=H.method(dt,"timezone",H.method(dt,"timedelta",0,delta*60)) end
    return H.method(dt,"datetime",year,(idx-1)//3+1,tonumber(day),tonumber(h),tonumber(min),tonumber(sec) or 0,0,tz)
  end)
  G.formatdate=P.native(function(a,k)
    local o=H.options(k)
    local t=a[1] or o.timeval or N
    if t==N then t=vp.wall() end
    local localtime=P.truth(H.optional(a[2],o.localtime or false))
    local zone=P.truth(H.optional(a[3],o.usegmt or false)) and "GMT" or "-0000"
    if localtime then
      local offset=vp.localoff(math.floor(t))
      t=t+offset
      zone=string.format("%s%02d%02d",offset<0 and "-" or "+",math.abs(offset)//3600,math.abs(offset)//60%60)
    end
    local time=P.import_module("time",0)
    return H.method(time,"strftime","%a, %d %b %Y %H:%M:%S ",H.method(time,"gmtime",t))..zone
  end)
  G.parseaddr=P.native(function(a)
    local name,addr=a[1]:match('^%s*(.-)%s*<([^>]+)>')
    if not name then addr=a[1]:match("^%s*([^,%s]+)%s*$") or "" end
    return P.tuple({(name or ""):gsub('^"(.*)"$','%1'),addr})
  end)
  G.formataddr=P.native(function(a)
    local name,addr=P.get(a[1],0),P.get(a[1],1)
    if not P.truth(name) then return addr end
    if name:find("[\128-\255]") then
      name="=?utf-8?b?"..H.method(P.import_module("base64",0),"b64encode",P.bytes(name)).raw.."?="
    elseif name:find('[,;:"<>@%(%)%[%]]') then name='"'..name:gsub('(["\\])','\\%1')..'"' end
    return name.." <"..addr..">"
  end)
  local serial=0
  G.make_msgid=P.native(function(a,k)
    local id,host=a[1] or H.options(k).idstring or N,a[2] or H.options(k).domain or N
    if host==N then host=H.method(P.import_module("socket",0),"gethostname") end
    serial=serial+1
    return "<"..vp.wall().."."..select(2,vp.self()).."."..serial..(id==N and "" or "."..id).."@"..host..">"
  end)
end
return M

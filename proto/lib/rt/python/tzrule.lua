-- SPDX-License-Identifier: MIT
-- Recurring wall-clock rules in TZif v2+ footers.
local D=R.need("python/gregorian")

local function seconds(text,limit)
  local sign,h,tail=text:match("^([+-]?)(%d%d?%d?)(.*)$")
  assert(h and tonumber(h)<=limit)
  local m,s=0,0
  if tail~="" then
    m,s=tail:match("^:(%d%d):(%d%d)$")
    if not m then m=tail:match("^:(%d%d)$"); s=0 end
    assert(m and tonumber(m)<60 and tonumber(s)<60)
  end
  return (sign=="-" and -1 or 1)*(h*3600+m*60+tonumber(s))
end

local function dayrule(text)
  local day,time=text:match("^([^/]+)/(.+)$")
  local clock=time and seconds(time,167) or 7200
  day=day or text
  local m,w,d=day:match("^M(%d%d?)%.([1-5])%.([0-6])$")
  if m then
    m,w,d=tonumber(m),tonumber(w),tonumber(d)
    assert(m>=1 and m<=12)
    return function(y)
      local first=D.ordinal(y,m,1)
      local delta=(d-first)%7+7*(w-1)
      if delta>=D.length(y,m) then delta=delta-7 end
      return (first+delta-D.UNIX_EPOCH_ORDINAL)*86400+clock
    end
  end
  local julian,n=day:match("^(J?)(%d%d?%d?)$")
  n=tonumber(n)
  assert(n and n<=365 and (julian=="" or n>0))
  return function(y)
    local delta=n
    if julian=="J" and not (D.leap(y) and n>=60) then delta=n-1 end
    return (D.ordinal(y,1,1)+delta-D.UNIX_EPOCH_ORDINAL)*86400+clock
  end
end

return function(text)
  local function record(default)
    local name,tail=text:match("^<([%w+%-]+)>(.*)$")
    if not name then name,tail=text:match("^(%a+)(.*)$") end
    assert(name)
    local offset
    offset,text=tail:match("^([+%-:%d]*)(.*)$")
    return {name=name,off=offset=="" and default or -seconds(offset,24)}
  end
  local std=record(0)
  if text=="" then return {standard=std} end
  local dst=record(std.off+3600)
  dst.dst,dst.save=true,dst.off-std.off
  local a,b=text:match("^,([^,]+),([^,]+)$")
  local start,finish=dayrule(a),dayrule(b)
  local function lookup(stamp,utc,fold)
    local year=D.parts(stamp//86400+D.UNIX_EPOCH_ORDINAL)
    local last,active,ambiguous=-math.huge,std,false
    local function consider(at,old,new)
      at=at-old.off
      local boundary=at
      if not utc then
        boundary=at+(fold==0 and math.max(old.off,new.off) or math.min(old.off,new.off))
      end
      if stamp>=boundary and boundary>last then
        last,active=boundary,new
        ambiguous=stamp-at<old.off-new.off
      end
    end
    for y=year-2,year+1 do
      consider(start(y),std,dst)
      consider(finish(y),dst,std)
    end
    return active,ambiguous
  end
  return {standard=std,lookup=lookup}
end

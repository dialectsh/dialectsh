-- SPDX-License-Identifier: MIT
-- Python imports zoneinfo for time zone transitions and UTC offsets.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
local root="/usr/share/zoneinfo/"
local function decode(data)
  local function header(i)
    assert(data:sub(i,i+3)=="TZif")
    return string.unpack(">I4I4I4I4I4I4",data,i+20)
  end
  local ut,std,leaps,count,types,chars,pos=header(1)
  local width=4
  if data:byte(5)~=0 then
    pos=pos+ut+std+leaps*8+count*5+types*6+chars
    ut,std,leaps,count,types,chars,pos=header(pos)
    width=8
  end
  assert(count<=#data and types>0 and types<=256)
  local transitions,records={},{}
  for i=1,count do
    transitions[i]={at=string.unpack(">i"..width,data,pos)}
    pos=pos+width
  end
  local indices=pos
  pos=pos+count
  local names=pos+types*6
  for i=1,types do
    local off,dst,index=string.unpack(">i4BB",data,pos)
    local name=string.unpack("z",data,names+index)
    records[i]={off=off,dst=dst==1,name=name}
    pos=pos+6
  end
  transitions[0]={record=records[1]}
  for i,t in ipairs(transitions) do
    local r=assert(records[data:byte(indices+i-1)+1])
    local prev=transitions[i-1].record
    t.record=r
    if r.dst and not prev.dst and r.off~=prev.off then r.save=r.off-prev.off end
    if prev.dst and not prev.save and not r.dst then prev.save=prev.off-r.off end
  end
  return transitions
end

local function lookup(z,x,utc)
  local rows=z.rows
  local stamp=(x.ord-719163)*86400+x.us//1000000
  local lo,hi=0,#rows
  while lo<hi do
    local i=(lo+hi+1)//2
    local boundary=rows[i].at
    if not utc then
      local a,b=rows[i-1].record.off,rows[i].record.off
      boundary=boundary+(x.fold==0 and math.max(a,b) or math.min(a,b))
    end
    if stamp>=boundary then lo=i else hi=i-1 end
  end
  local t=rows[lo]
  local fold=lo>0 and stamp-t.at<rows[lo-1].record.off-t.record.off
  return t.record,fold
end

function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local dt=P.import_name("datetime",nil,0)
  local ns,cache={__module__="zoneinfo"},{}
  G.ZoneInfo=P.class("ZoneInfo",{P.attr(dt,"tzinfo")},ns)
  G.ZoneInfoNotFoundError=P.class("ZoneInfoNotFoundError",{P.builtins.KeyError},{__module__="zoneinfo._common"})
  ns.key=H.call(P.builtins.property,P.native(function(a) return a[1].key end))
  ns.__str__=P.native_method(function(a) return a[1].key end)
  ns.__repr__=P.native_method(function(a) return "zoneinfo.ZoneInfo(key="..P.repr(a[1].key)..")" end)
  local roots
  G.InvalidTZPathWarning=P.class("InvalidTZPathWarning",{P.builtins.RuntimeWarning},{__module__="zoneinfo._tzpath"})
  G.reset_tzpath=P.native(function(a,k)
    local to=a[1]
    for _,pair in ipairs(k) do
      if pair[1]~="to" or to~=nil then P.fail("TypeError") end
      to=pair[2]
    end
    local list={}
    if to==nil or to==P.none then
      list={root:sub(1,-2)}
    else
      if type(to)=="string" or P.kind(P.payload(to))=="bytes" then
        P.fail("TypeError","tzpaths must be a list or tuple, not "
          ..P.typeof(to).name..": "..P.repr(to))
      end
      for dir in P.iter(to) do
        if type(dir)~="string" or dir:sub(1,1)~="/" then P.fail("ValueError","tzpaths must be absolute paths, got: "..P.repr(dir)) end
        list[#list+1]=dir
      end
    end
    roots=list
    G.TZPATH=P.tuple(list)
    return P.none
  end)
  H.call(G.reset_tzpath)
  local function load(key)
    if type(key)~="string" then P.fail("TypeError") end
    if cache[key] then return cache[key] end
    if key:sub(1,1)=="/" then P.fail("ValueError","ZoneInfo keys may not be absolute paths, got: "..key) end
    for part in (key.."/"):gmatch("([^/]*)/") do
      if part==".." then P.fail("ValueError","ZoneInfo keys must refer to subdirectories of TZPATH, got: "..key) end
      if part=="" or part=="." or part:find("%z") then
        P.fail("ValueError","ZoneInfo keys must be normalized relative paths, got: "..key)
      end
    end
    local ok,file
    for _,dir in ipairs(roots) do
      ok,file=pcall(H.call,P.builtins.open,dir.."/"..key,"rb")
      if ok then break end
    end
    if not ok then raiseConstructed(P,H,G.ZoneInfoNotFoundError,"No time zone found with key "..key) end
    local data=H.method(file,"read",1048576)
    H.method(file,"close")
    local valid,rows=pcall(decode,data.raw)
    if not valid then P.fail("ValueError","Invalid TZif file: magic not found") end
    local z=P.instance(G.ZoneInfo)
    z.rows,z.key=rows,key
    cache[key]=z
    return z
  end
  G.ZoneInfo.constructor=R.need("python/gregorian").bind(P,"key",load)
  local function duration(seconds) return H.method(dt,"timedelta",0,seconds) end
  for _,k in ipairs({"tzname","utcoffset","dst"}) do
    ns[k]=P.native_method(function(a)
      local z,x=a[1],a[2]
      local r
      if x==P.none then
        if #z.rows>0 then return P.none end
        r=z.rows[0].record
      else
        if not P.isinstance(x,P.attr(dt,"datetime")) then P.fail("TypeError") end
        r=lookup(z,x,false)
      end
      if k=="tzname" then return r.name end
      if k=="dst" then return duration(r.dst and (r.save or 3600) or 0) end
      return duration(r.off)
    end)
  end
  ns.fromutc=P.native_method(function(a)
    local z,x=a[1],a[2]
    if not P.isinstance(x,P.attr(dt,"datetime")) then P.fail("TypeError","fromutc: argument must be a datetime") end
    if x.tzinfo~=z then P.fail("ValueError","fromutc: dt.tzinfo is not self") end
    local r,fold=lookup(z,x,true)
    local result=P.bin("Add",x,duration(r.off))
    if fold then result.fold=1 end
    return result
  end)
end
return M

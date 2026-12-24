-- SPDX-License-Identifier: MIT
-- Share Gregorian date calculations across calendar, datetime and zoneinfo.
local D = {
  UNIX_EPOCH_ORDINAL = 719163,
  SECONDS_PER_DAY = 86400,
  US_PER_SECOND = 1000000,
}

function D.leap(y)
  return y%4==0 and (y%100~=0 or y%400==0)
end
local lengths={31,28,31,30,31,30,31,31,30,31,30,31}
function D.length(y,m)
  return m==2 and D.leap(y) and 29 or lengths[m]
end
function D.leaps(y)
  y=y-1
  return y//4-y//100+y//400
end
function D.ordinal(y,m,d)
  local n=(y-1)*365+D.leaps(y)+d
  for i=1,m-1 do n=n+D.length(y,i) end
  return n
end
function D.parts(n)
  local y=(n-1)*400//146097+1
  while D.ordinal(y,1,1)>n do y=y-1 end
  while D.ordinal(y+1,1,1)<=n do y=y+1 end
  local m,d=1,n-D.ordinal(y,1,1)+1
  while d>D.length(y,m) do
    d=d-D.length(y,m)
    m=m+1
  end
  return y,m,d
end
function D.week1(y)
  local jan4=D.ordinal(y,1,4)
  return jan4-(jan4-1)%7
end
function D.index(P,v)
  if v==nil then P.fail("TypeError", "function missing a required argument") end
  if type(v)~="boolean" and not P.ints.isint(P.payload(v)) and not P.special(v,"__index__") then
    P.fail("TypeError", "'"..P.typeof(v).name.."' object cannot be interpreted as an integer")
  end
  return P.index(v)
end
function D.bind(P, names, f, method, max_positional)
  local fill_keywords = P.fill_keywords
  local keys, index = {}, {}
  for key in names:gmatch("%w+") do
    keys[#keys + 1] = key
    index[key] = #keys
  end
  return (method and P.native_method or P.native)(function(args, kw)
    if #args > (max_positional or #keys) then
      local kind = max_positional and " positional" or ""
      P.fail("TypeError", "function takes at most "..(max_positional or #keys)..kind.." arguments ("..#args.." given)")
    end
    fill_keywords(args, kw, function(name) return index[name] end)
    return f(table.unpack(args, 1, #keys))
  end)
end
return D

-- SPDX-License-Identifier: MIT
-- RFC 3492 Bootstring parameters for Punycode.
local M = {}
local digits = "abcdefghijklmnopqrstuvwxyz0123456789"

local function adapt(delta,count,first)
  delta = delta // (first and 700 or 2)
  delta = delta + delta//count
  local bias = 0
  while delta > 455 do
    delta = delta//35
    bias = bias+36
  end
  return bias + 36*delta//(delta+38)
end

local function threshold(k,bias)
  return math.min(26,math.max(1,k-bias))
end

function M.encode(text)
  local out,points = {},{}
  for _,cp in utf8.codes(text,true) do
    points[#points+1] = cp
    if cp < 128 then out[#out+1] = string.char(cp) end
  end
  local basic = #out
  if basic > 0 then out[#out+1] = "-" end
  local n,delta,bias,h = 128,0,72,basic
  while h < #points do
    local nextcp = 0x110000
    for _,cp in ipairs(points) do
      if cp >= n and cp < nextcp then nextcp = cp end
    end
    delta = delta+(nextcp-n)*(h+1)
    n = nextcp
    for _,cp in ipairs(points) do
      if cp < n then delta = delta+1 end
      if cp == n then
        local q,k = delta,36
        while true do
          local t = threshold(k,bias)
          if q < t then break end
          local d = t+(q-t)%(36-t)
          out[#out+1] = digits:sub(d+1,d+1)
          q,k = (q-t)//(36-t),k+36
        end
        out[#out+1] = digits:sub(q+1,q+1)
        bias = adapt(delta,h+1,h == basic)
        delta,h = 0,h+1
      end
    end
    delta,n = delta+1,n+1
  end
  return table.concat(out)
end

function M.decode(raw,fail)
  local out = {}
  local pos = raw:match("^.*%-()") or 1
  for i=1,pos-2 do
    if raw:byte(i) > 127 then fail("UnicodeError","invalid basic character") end
    out[i] = raw:sub(i,i)
  end
  local n,i,bias = 128,0,72
  while pos <= #raw do
    local old,w,k = i,1,36
    local count = #out+1
    local limit = (0x110000-n)*count-1
    while true do
      if pos > #raw then fail("UnicodeError","incomplete punycode string") end
      local digit = digits:find(raw:sub(pos,pos):lower(),1,true)
      if not digit or digit-1 > (limit-i)//w then fail("UnicodeError","invalid punycode") end
      pos,i = pos+1,i+(digit-1)*w
      local t = threshold(k,bias)
      if digit-1 < t then break end
      w,k = math.min(limit+1,w*(36-t)),k+36
    end
    bias = adapt(i-old,count,old == 0)
    n,i = n+i//count,i%count+1
    table.insert(out,i,utf8.char(n))
  end
  return table.concat(out)
end
return M

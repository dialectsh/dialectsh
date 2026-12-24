-- SPDX-License-Identifier: MIT
-- The text of a Cookie header as http.cookies reads it: pairs KEY=VALUE, each with its attributes. A header that is not
-- well formed gives no cookie at all, so that a part of it cannot pass for a cookie.
local M = {}
local key_char = "[%w_!#%%&'~`><@,:/$*+%-.^|)(?}{=]"
local value_chars = "^[%w_!#%%&'~`><@,:/$*+%-.^|)(?}{=%[%]]*()"
local blanks = "^[ \t\r\n\f\v]*()"
-- The position after what ends a cookie: blanks, a semicolon or the end of the text
local function ending(s,i)
  local stop = s:match(blanks,i)
  if s:sub(stop,stop) == ";" then return stop+1 end
  if stop > i or stop > #s then return stop end
end
-- "Wed, 01 Jan 2020 00:00:00 GMT", which has blanks, without quotes
local function date(s,i)
  local day = s:match("^[%w_]+",i)
  if not day or not (#day == 3 or #day >= 6 and #day <= 9 and day:sub(-3) == "day") then return nil end
  i = s:match("^,[ \t\r\n\f\v]()",i+#day)
  if not i then return nil end
  for n = 11,9,-1 do
    local stop = i+n
    if not s:sub(i,stop-1):find("[^%w_ \t\r\n\f\v-]") then
      stop = s:match("^[ \t\r\n\f\v][%d:][%d:][%d:][%d:][%d:][%d:][%d:][%d:][ \t\r\n\f\v]GMT()",stop)
      if stop then return stop end
    end
  end
end
local function quoted(s,i)
  if s:sub(i,i) ~= '"' then return nil end
  i = i+1
  while i <= #s do
    local c = s:sub(i,i)
    if c == '"' then return i+1 end
    if c == "\\" then
      i = i+1
      if s:sub(i,i) == "\n" then return nil end
    end
    i = i+1
  end
end
-- The value after a key: -> the position of the next cookie, the value
local function value(s,i)
  local equals = s:match(blanks,i)
  if s:sub(equals,equals) ~= "=" then return nil end
  local start = s:match(blanks,equals+1)
  for _,stop in ipairs({quoted(s,start) or 0,date(s,start) or 0,s:match(value_chars,start)}) do
    local after = stop > 0 and ending(s,stop)
    if after then return after,s:sub(start,stop-1) end
  end
  if start > equals+1 then return start,"" end
end
-- One cookie: -> the position after it, its key, its value (nil without "=")
local function cookie(s,i)
  i = s:match(blanks,i)
  local stop = i
  while s:find("^"..key_char,stop) do
    stop = stop+1
    local after,text = value(s,stop)
    after = after or ending(s,stop)
    if after then return after,s:sub(i,stop-1),text end
  end
end
-- The value without its quotes
function M.unquote(s)
  if #s < 2 or s:sub(1,1) ~= '"' or s:sub(-1) ~= '"' then return s end
  s = s:sub(2,-2)
  local out,i = {},1
  while true do
    local at = s:find("\\",i,true)
    if not at or at == #s then break end
    out[#out+1] = s:sub(i,at-1)
    local octal = s:match("^[0-3][0-7][0-7]",at+1)
    out[#out+1] = octal and utf8.char(tonumber(octal,8)) or s:sub(at+1,at+1)
    i = at+(octal and 4 or 2)
  end
  out[#out+1] = s:sub(i)
  return table.concat(out)
end
-- The value as a header can hold it
function M.quote(s)
  if s:find("^[%w!#$%%&'*+%-.^_`|~:]+$") then return s end
  local out = {}
  for _,cp in utf8.codes(s,true) do
    local c = utf8.char(cp)
    if c == '"' or c == "\\" then c = "\\"..c
    elseif cp < 256 and not c:find("[%w!#$%%&'*+%-.^_`|~: ()/<=>?@%[%]{}]") then c = string.format("\\%03o",cp) end
    out[#out+1] = c
  end
  return '"'..table.concat(out)..'"'
end
-- -> a list of {key=, value=, attribute=true or nil}; attributes: the reserved names, flags: those that need no value
function M.scan(s,attributes,flags)
  local list,pos,seen = {},1,false
  while pos <= #s do
    local after,key,text = cookie(s,pos)
    if not after then break end
    pos = after
    local lower = key:lower()
    if key:sub(1,1) == "$" then
      if seen then list[#list+1] = {attribute=true,key=key:sub(2),value=text} end
    elseif attributes[lower] then
      if not seen or text == nil and not flags[lower] then return {} end
      list[#list+1] = {attribute=true,key=key,value=text == nil or M.unquote(text)}
    elseif text == nil then return {}
    else
      seen = true
      list[#list+1] = {key=key,value=text}
    end
  end
  return list
end
return M

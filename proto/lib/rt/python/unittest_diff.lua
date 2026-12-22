-- SPDX-License-Identifier: MIT
-- Keep the first differing characters visible in long assertion messages.
return function(P,x,y)
  local left,right=P.repr(x),P.repr(y)
  local size=math.max(P.length(left),P.length(right))
  if size<=80 then return left.." != "..right end
  local common=0
  for i=1,math.min(#left,#right) do
    if left:byte(i)~=right:byte(i) then break end
    common=i
  end
  local function shorten(s,head,tail)
    local omitted=P.length(s)-head-tail
    if omitted<=12 then return s end
    return s:sub(1,utf8.offset(s,head+1)-1).."["..omitted.." chars]"..s:sub(utf8.offset(s,-tail))
  end
  local prefix=left:sub(1,utf8.offset(left,0,common+1)-1)
  local rest=size-P.length(prefix)
  local start=shorten(prefix,5,math.max(5,63-rest))
  return start..shorten(left:sub(#prefix+1),41,5).." != "..start..shorten(right:sub(#prefix+1),41,5)
end

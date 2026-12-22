-- SPDX-License-Identifier: MIT
-- Convert parser offsets to ElementTree's one-based line and zero-based column.
local M={}
function M.raise(P,G,H,msg,code,line,column)
  local error=H.call(G.ParseError,msg)
  error.attrs.code=code
  error.attrs.position=P.tuple({line,column})
  P.raise(error)
end

function M.document(P,G,H,parse,events,data)
  local offset=1
  local state={stack={},position=function(pos) offset=pos end}
  local ok,result=pcall(parse,data,events,state,true)
  if ok then return result end
  if not P.is_exception(result) or not P.matches(result,G.ParseError) then error(result,0) end
  local before=data:sub(1,offset-1)
  local _,lines=before:gsub("\n","")
  local tail=before:sub((before:match("^.*\n()") or 1))
  local column=utf8.len(tail) or #tail
  local errors=P.attr(P.import_module("pyexpat",0),"errors")
  local msg=P.show(result)
  local code=P.lookup(P.attr(errors,"codes"),msg) or 4
  if code==11 and state.dtd and state.dtd.undefined then msg=msg.." &"..state.dtd.undefined..";" end
  if code==4 then msg=P.get(P.attr(errors,"messages"),code) end
  M.raise(P,G,H,msg..": line "..(lines+1)..", column "..column,code,lines+1,column)
end
return M

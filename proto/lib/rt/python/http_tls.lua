-- SPDX-License-Identifier: MIT
-- Send an http.client HTTPS request through dsh_http and wrap the reply in an HTTPResponse.
local restart -- of the program that sends
local send=R.need("dsh_http")({
  MAXSTR=64<<20,
  newlist=function() return {n=0} end,
  hostcanwait=function() return false end,
  hostwait=function(w)
    local threads=restart.threads()
    if not threads then return vp.waitset(w) end
    -- (the other green threads run until something is ready, or one of them has finished this transfer)
    local fds=w.fds or {}
    threads.wait(function()
      local ready=vp.waitset{fds=fds,ms=0}
      return w.test and w.test() or ready~=nil and next(ready)~=nil
    end,w.ms and w.ms/1000,fds)
  end,
})
return function(P,G,H,x,req)
  restart=R.need("python/restart")(P)
  local host=P.attr(x,"host")
  if host:find(":") then host="["..host.."]" end
  local path=req.path
  if path:sub(1,1)~="/" then path="/"..path end
  local url="https://"..host..":"..P.attr(x,"port")..path
  local h={n=#req.lines}
  for i,pair in ipairs(req.lines) do h[i]=pair[1]..": "..pair[2] end
  local timeout=P.attr(x,"timeout")
  if timeout==P.none then timeout=nil end
  if timeout and type(timeout)~="number" then P.fail("TypeError", P.must_be("timeout","a number",timeout)) end
  local r={method=req.method,url=url,headers=h,timeout=timeout,follow=false,compressed=false,body=req.data}
  local keys={"method","url","headers","timeout","follow","compressed","body"}
  local status,lines,final,body,reason=send("send",{k=keys,v=r})
  if not status then P.fail(lines=="timeout" and "TimeoutError" or "OSError",final) end
  local obj=P.instance(G.HTTPResponse)
  local t=obj.attrs
  t.status,t.code,t.reason,t.version=status,status,reason,11
  t.headers=H.call(G.HTTPMessage)
  for _,pair in ipairs(lines) do P.set(t.headers,pair[1],pair[2]) end
  t.msg,t.chunked,t.closed,t.length,t.will_close=t.headers,false,false,#body,true
  t.fp=H.method(P.import_module("io",0),"BytesIO",P.bytes(body))
  return obj
end

-- SPDX-License-Identifier: MIT
-- Python imports urllib.error for URL and HTTP exception classes.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod=P.native_method
  local url,http={},{}
  G.URLError=P.class("URLError",{P.builtins.OSError},url)
  G.HTTPError=P.class("HTTPError",{G.URLError},http)
  url.__init__=nativeMethod(function(a)
    a[1].attrs.reason=a[2]
    a[1].attrs.args=P.tuple({a[2]})
    return P.none
  end)
  url.__str__=nativeMethod(function(a) return "<urlopen error "..P.show(a[1].attrs.reason)..">" end)
  http.__init__=nativeMethod(function(a)
    local t=a[1].attrs
    t.url,t.filename,t.code,t.status=a[2],a[2],a[3],a[3]
    t.reason,t.msg,t.headers,t.hdrs,t.fp=a[4],a[4],a[5],a[5],a[6]
    return P.none
  end)
  http.__str__=nativeMethod(function(a) return "HTTP Error "..a[1].attrs.code..": "..a[1].attrs.reason end)
  for _,key in ipairs({"read","readline","close"}) do
    http[key]=nativeMethod(function(a) return H.method(a[1].attrs.fp,key,table.unpack(a,2)) end)
  end
  http.getcode=nativeMethod(function(a) return a[1].attrs.code end)
  http.geturl=nativeMethod(function(a) return a[1].attrs.url end)
  http.info=nativeMethod(function(a) return a[1].attrs.headers end)
  http.__enter__=nativeMethod(function(a) return a[1] end)
  http.__exit__=nativeMethod(function(a) return H.method(a[1],"close") end)
end
return M

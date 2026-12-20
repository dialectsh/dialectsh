-- SPDX-License-Identifier: MIT
-- Python imports secrets for random tokens and digest comparison.
local M = {}
function M.init(P, G)
  local H,I=R.need("python/stdlib")(P),P.ints
  local os=P.import_name("os",nil,0)
  G.compare_digest=P.attr(P.import_name("hmac",nil,0),"compare_digest")
  G.DEFAULT_ENTROPY=32
  local function token(a,k)
    local n=P.bind_slots(a,k,1,{nbytes=1})[1]
    if n==nil or n==P.none then n=G.DEFAULT_ENTROPY end
    return H.method(os,"urandom",n)
  end
  G.token_bytes=P.native(token)
  G.token_hex=P.native(function(a,k) return H.method(token(a,k),"hex") end)
  G.token_urlsafe=P.native(function(a,k)
    local b=P.import_name("base64",nil,0)
    local data=H.method(b,"urlsafe_b64encode",token(a,k))
    return (P.buffer(data):gsub("=+$",""))
  end)
  local function bits(n)
    if n<0 then P.fail("ValueError","number of bits must be non-negative") end
    if n==0 then return 0 end
    local data=H.method(os,"urandom",(n-1)//8+1)
    return I.shift(H.method(P.builtins.int,"from_bytes",data,"big"),-n%8,false)
  end
  local function below(n)
    if I.cmp(n,1)<0 then P.fail("ValueError","Upper bound must be positive.") end
    local width=I.bit_length(n)
    repeat
      local x=bits(width)
      if I.cmp(x,n)<0 then return x end
    until false
  end
  G.randbits=P.native(function(a) return bits(P.index(a[1])) end)
  G.randbelow=P.native(function(a,k)
    return below(P.wide_index(P.bind_slots(a,k,1,{exclusive_upper_bound=1})[1]))
  end)
  G.choice=P.native(function(a)
    local n=P.length(a[1])
    if n==0 then P.fail("IndexError","Cannot choose from an empty sequence") end
    return P.get(a[1],below(n))
  end)
end
return M

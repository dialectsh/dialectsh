-- SPDX-License-Identifier: MIT
-- Python imports email.generator for serializing messages to text and byte streams.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod,N=P.native_method,P.none
  local ns={}
  G.Generator=H.class("Generator",ns)
  G.BytesGenerator=P.class("BytesGenerator",{G.Generator},{})
  ns._make_boundary=H.call(P.builtins.classmethod,P.native(function(a,k)
    local o=H.bind(a,k,{"cls","text"})
    local text=H.optional(o.text,N)
    if P.kind(text)=="bytes" then text=P.buffer(text) end
    if text~=N and type(text)~="string" then
      P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(text).."'")
    end
    local max=P.attr(P.import_module("sys",0),"maxsize")
    local token=H.method(P.import_module("random",0),"randrange",max)
    local base="==============="..string.format("%019d",token).."=="
    if text==N then return base end
    local used={}
    for line in text:gmatch("[^\r\n]+") do
      if line:sub(1,2)=="--" then used[line:sub(3):gsub("%-%-$","")]=true end
    end
    local candidate,i=base,0
    while used[candidate] do
      candidate=base.."."..i
      i=i+1
    end
    return candidate
  end))
  ns.__init__=nativeMethod(function(a,k)
    if #a>4 then P.bad_call(a, nil, 0, 4) end
    local o=H.bind(a,k,{"self","outfp","mangle_from_","maxheaderlen"},{policy=true})
    if o.outfp==nil then P.missing_arguments(o, {"outfp"}, 1) end
    local x=a[1]
    local policy=H.optional(o.policy,N)
    local mangle=o.mangle_from_
    if mangle==nil or mangle==N then mangle=policy==N or P.attr(policy,"mangle_from_") end
    x.file,x.mangle,x.limit=o.outfp,P.truth(mangle),H.optional(o.maxheaderlen,N)
    x.attrs.policy=policy
    return N
  end)
  ns.write=nativeMethod(function(a)
    local s=a[2]
    if P.isinstance(a[1],G.BytesGenerator) then s=H.method(s,"encode","utf-8","surrogateescape") end
    return H.method(a[1].file,"write",s)
  end)
  ns.flatten=nativeMethod(function(a,k)
    if #a>3 then P.bad_call(a, nil, 0, 3) end
    local o=H.bind(a,k,{"self","msg","unixfrom"},{linesep=true})
    if o.msg==nil then P.missing_arguments(o, {"msg"}, 1) end
    local x=a[1]
    local policy=x.attrs.policy
    if policy==N then policy=P.attr(o.msg,"policy") end
    if o.linesep~=nil and o.linesep~=N then
      if type(o.linesep)~="string" then P.fail("TypeError", P.must_be("linesep","str",o.linesep)) end
      policy=P.call(P.attr(policy,"clone"),{},{{"linesep",o.linesep}})
    end
    local s=P.call(P.attr(o.msg,"as_string"),{H.optional(o.unixfrom,false),x.limit},{{"policy",policy}})
    if x.mangle then s=s:gsub("\nFrom ","\n>From ") end
    H.method(x,"write",s)
    return N
  end)
end
return M

-- SPDX-License-Identifier: MIT
-- Support sequence comparisons and output generation in difflib.
return function(P,G,H,bind)
  local N=P.none
  G.IS_LINE_JUNK=P.native(function(a)
    if type(a[1])~="string" then
      P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(a[1]).."'")
    end
    local text=H.method(a[1],"strip")
    return text=="" or text=="#"
  end)
  G.IS_CHARACTER_JUNK=P.native(function(a)
    return (a[2] or " \t"):find(a[1],1,true)~=nil
  end)
  local ns={}
  G.Differ=H.class("Differ",ns)
  ns.__init__=P.native_method(function(a,k)
    local o=bind(a,k,"self linejunk charjunk",1)
    a[1].attrs.linejunk=H.optional(o.linejunk,N)
    a[1].attrs.charjunk=H.optional(o.charjunk,N)
    return N
  end)
  ns.compare=P.native_method(function(a,k)
    local o=bind(a,k,"self a b",3)
    return H.call(G.ndiff,o.a,o.b,o.self.attrs.linejunk,o.self.attrs.charjunk)
  end)
  G.diff_bytes=P.native(function(a,k)
    local o=bind(a,k,"dfunc a b fromfile tofile fromfiledate tofiledate n lineterm",3)
    local function decode(v,default)
      if v==nil then return default end
      if P.kind(v)~="bytes" then P.fail("TypeError","all arguments must be bytes, not "..P.typeof(v).name.." ("..P.repr(v)..")") end
      return H.method(v,"decode","latin1")
    end
    local function lines(seq)
      local result={}
      for item in P.iter(seq) do result[#result+1]=decode(item) end
      return P.list(result)
    end
    local result=H.call(o.dfunc,lines(o.a),lines(o.b),decode(o.fromfile,""),decode(o.tofile,""),
      decode(o.fromfiledate,""),decode(o.tofiledate,""),o.n or 3,decode(o.lineterm,"\n"))
    local out={}
    for line in P.iter(result) do out[#out+1]=H.method(line,"encode","latin1") end
    return H.call(P.builtins.iter,P.list(out))
  end)
end

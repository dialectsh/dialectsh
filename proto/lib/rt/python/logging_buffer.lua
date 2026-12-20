-- SPDX-License-Identifier: MIT
-- In-memory logging handlers.
return function(P,G,H,logging)
  local base=P.attr(logging,"Handler")
  local define=R.need("python/mod/native-helpers").defineDictClass
  local m,N=P.native_method,P.none
  local bind=R.need("python/testargs")(P)
  local buf,mem={},{}
  G.BufferingHandler=define(P,"BufferingHandler",{base},buf)
  G.MemoryHandler=define(P,"MemoryHandler",{G.BufferingHandler},mem)
  buf.__init__=m(function(a,k)
    local o=bind(a,k,"self capacity",2)
    H.call(P.attr(base,"__init__"),o.self)
    P.setattr(o.self,"capacity",o.capacity)
    P.setattr(o.self,"buffer",P.list({}))
    return N
  end)
  buf.shouldFlush=m(function(a)
    return P.compare("GtE",P.length(P.attr(a[1],"buffer")),P.attr(a[1],"capacity"))
  end)
  buf.emit=m(function(a,k)
    local o=bind(a,k,"self record",2)
    H.method(P.attr(o.self,"buffer"),"append",o.record)
    if P.truth(H.method(o.self,"shouldFlush",o.record)) then H.method(o.self,"flush") end
    return N
  end)
  buf.flush=m(function(a) return H.method(P.attr(a[1],"buffer"),"clear") end)
  buf.close=m(function(a)
    H.method(a[1],"flush")
    return H.call(P.attr(base,"close"),a[1])
  end)
  mem.__init__=m(function(a,k)
    local o=bind(a,k,"self capacity flushLevel target flushOnClose",2)
    H.call(buf.__init__,o.self,o.capacity)
    P.setattr(o.self,"target",H.optional(o.target,N))
    P.setattr(o.self,"flushLevel",H.optional(o.flushLevel,P.attr(logging,"ERROR")))
    P.setattr(o.self,"flushOnClose",H.optional(o.flushOnClose,true))
    return N
  end)
  mem.shouldFlush=m(function(a)
    return P.truth(H.call(buf.shouldFlush,a[1],a[2])) or P.compare("GtE",P.attr(a[2],"levelno"),P.attr(a[1],"flushLevel"))
  end)
  mem.setTarget=m(function(a,k)
    local o=bind(a,k,"self target",2)
    P.setattr(o.self,"target",o.target)
    return N
  end)
  mem.flush=m(function(a)
    local h=a[1]
    local target=P.attr(h,"target")
    if P.truth(target) then
      local records=P.attr(h,"buffer")
      for r in P.iter(records) do H.method(target,"handle",r) end
      H.method(records,"clear")
    end
    return N
  end)
  mem.close=m(function(a)
    if P.truth(P.attr(a[1],"flushOnClose")) then H.method(a[1],"flush") end
    P.setattr(a[1],"target",N)
    return H.call(buf.close,a[1])
  end)
end

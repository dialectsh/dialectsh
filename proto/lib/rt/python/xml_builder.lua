-- SPDX-License-Identifier: MIT
-- Build XML trees for ElementTree.
return function(P,G,H)
  local N,m=P.none,P.native_method
  G.Comment=P.native(function(a,k)
    local text=H.bind(a,k,{"text"}).text
    local e=H.call(G.Element,G.Comment)
    P.setattr(e,"text",H.optional(text,N))
    return e
  end)
  G.PI=P.native(function(a,k)
    local o=H.bind(a,k,{"target","text"})
    if o.target==nil then P.missing_arguments(o, {"target"}, 1) end
    local text=o.target
    if o.text~=nil and P.truth(o.text) then
      if type(text)~="string" or type(o.text)~="string" then
        P.fail("TypeError",
          "unsupported operand type(s) for +: '"..P.type_name(text).."' and '"..P.type_name(o.text).."'")
      end
      text=text.." "..o.text
    end
    local e=H.call(G.Element,G.PI)
    P.setattr(e,"text",text)
    return e
  end)
  G.ProcessingInstruction=G.PI
  local ns={}
  G.TreeBuilder=H.class("TreeBuilder",ns)
  ns.__init__=m(function(a,k)
    local o=H.bind(a,k,{"self","element_factory"},{comment_factory=true,pi_factory=true,insert_comments=true,insert_pis=true})
    local b=a[1]
    local function factory(f,default)
      if f==nil or f==N then return default end
      return f
    end
    b.element=factory(o.element_factory,G.Element)
    b.comment=factory(o.comment_factory,G.Comment)
    b.pi=factory(o.pi_factory,G.PI)
    b.comments=P.truth(H.optional(o.insert_comments,false))
    b.pis=P.truth(H.optional(o.insert_pis,false))
    b.stack,b.parts,b.last,b.root={}, {},nil,nil
    return N
  end)
  local function flush(b)
    if b.last and #b.parts>0 then
      P.setattr(b.last,b.tail and "tail" or "text",H.method("","join",P.list(b.parts)))
    end
    b.parts={}
  end
  ns.data=m(function(a,k)
    local o=H.bind(a,k,{"self","data"})
    if o.data==nil then P.missing_arguments(o, {"data"}, 1) end
    local parts=a[1].parts
    parts[#parts+1]=o.data
    return N
  end)
  ns.start=m(function(a,k)
    local o=H.bind(a,k,{"self","tag","attrs"})
    if o.tag==nil or o.attrs==nil then P.missing_arguments(o, {"tag", "attrs"}, 2) end
    local b=a[1]
    flush(b)
    local e=H.call(b.element,o.tag,o.attrs)
    local parent=b.stack[#b.stack]
    if parent then H.method(parent,"append",e)
    elseif not b.root then b.root=e end
    b.stack[#b.stack+1]=e
    b.last,b.tail=e,false
    return e
  end)
  ns["end"]=m(function(a,k)
    local o=H.bind(a,k,{"self","tag"})
    if o.tag==nil then P.missing_arguments(o, {"tag"}, 1) end
    local b=a[1]
    flush(b)
    local e=table.remove(b.stack)
    if not e or not P.truth(P.eq(P.attr(e,"tag"),o.tag)) then P.fail("AssertionError","end tag mismatch") end
    b.last,b.tail=e,true
    return e
  end)
  local function special(b,e,insert)
    if insert then
      flush(b)
      local parent=b.stack[#b.stack]
      if parent then H.method(parent,"append",e) end
      b.last,b.tail=e,true
    end
    return e
  end
  ns.comment=m(function(a,k)
    local o=H.bind(a,k,{"self","text"})
    if o.text==nil then P.missing_arguments(o, {"text"}, 1) end
    return special(a[1],H.call(a[1].comment,o.text),a[1].comments)
  end)
  ns.pi=m(function(a,k)
    local o=H.bind(a,k,{"self","target","text"})
    if o.target==nil then P.missing_arguments(o, {"target"}, 1) end
    return special(a[1],H.call(a[1].pi,o.target,H.optional(o.text,N)),a[1].pis)
  end)
  ns.close=m(function(a,k)
    H.bind(a,k,{"self"})
    if #a[1].stack>0 or not a[1].root then P.fail("AssertionError", "missing toplevel element") end
    return a[1].root
  end)
end

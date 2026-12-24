-- SPDX-License-Identifier: MIT
-- Install scanning operations for re.
return function(P,G,pn,compile,execute)
  local H=R.need("python/stdlib")(P)
  local N=P.none
  local cursor=H.class("SRE_Scanner",{})
  pn.scanner=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","string","pos","endpos"})
    local obj=P.instance(cursor)
    obj.attrs.pattern=a[1]
    local pos=o.pos or 0
    local done=false
    for _,mode in ipairs({"match","search"}) do
      obj.attrs[mode]=P.native(function(args,kw)
        if #args+#kw>0 then P.bad_call(args, kw, 0, 0) end
        if done then return N end
        local match=execute(mode,a[1],o.string,pos,o.endpos)
        if match==N then done=true
        else
          local span=match.cap[0]
          pos=span[2]+(span[1]==span[2] and 1 or 0)
          done=pos>match.attrs.endpos
        end
        return match
      end)
    end
    return obj
  end)
  local ns={}
  G.Scanner=H.class("Scanner",ns)
  ns.__init__=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","lexicon","flags"})
    local rules,parts={},{}
    for item in P.iter(o.lexicon) do
      local phrase,action=P.get(item,0),P.get(item,1)
      if type(phrase)~="string" then
        P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(phrase).."'")
      end
      if compile(phrase,o.flags).program.groups>0 then P.fail("ValueError","capturing groups are unsupported") end
      rules[#rules+1]=action
      parts[#parts+1]="("..phrase..")"
    end
    a[1].attrs.scanner=compile(table.concat(parts,"|"),o.flags)
    a[1].attrs.lexicon=o.lexicon
    a[1].rules=rules
    return N
  end)
  ns.scan=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","string"})
    local s,pos,out=o.string,0,{}
    local scanner=H.method(a[1].attrs.scanner,"scanner",s)
    while true do
      local match=H.method(scanner,"match")
      if match==N or match.cap[0][2]==pos then break end
      pos=match.cap[0][2]
      local action=a[1].rules[match.attrs.lastindex]
      if H.call(P.builtins.callable,action) then
        a[1].attrs.match=match
        action=H.call(action,a[1],H.method(match,"group"))
      end
      if action~=N then out[#out+1]=action end
    end
    return P.tuple({P.list(out),P.get(s,P.slice(pos,N,N))})
  end)
end

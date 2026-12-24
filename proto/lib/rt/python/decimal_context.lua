-- SPDX-License-Identifier: MIT
-- Manage arithmetic contexts and signals for decimal.
return function(P,G,D)
  local H,B,m,N=D.H,P.builtins,P.native_method,P.none
  local function exception(name,...)
    G[name]=P.class(name,{...},{__module__="decimal"})
  end
  exception("DecimalException",B.ArithmeticError)
  local signals={"InvalidOperation","FloatOperation","DivisionByZero","Overflow","Underflow","Subnormal","Inexact","Rounded","Clamped"}
  for _,name in ipairs({"InvalidOperation","Subnormal","Inexact","Rounded","Clamped"}) do exception(name,G.DecimalException) end
  exception("FloatOperation",G.DecimalException,B.TypeError)
  exception("DivisionByZero",G.DecimalException,B.ZeroDivisionError)
  exception("Overflow",G.Inexact,G.Rounded)
  exception("Underflow",G.Inexact,G.Rounded,G.Subnormal)
  exception("ConversionSyntax",G.InvalidOperation)
  exception("InvalidContext",G.InvalidOperation)
  exception("DivisionImpossible",G.InvalidOperation)
  exception("DivisionUndefined",G.InvalidOperation,B.ZeroDivisionError)
  local modes={}
  for name in ("UP DOWN CEILING FLOOR HALF_UP HALF_DOWN HALF_EVEN 05UP"):gmatch("%S+") do
    local key="ROUND_"..name
    G[key],modes[key]=key,true
  end
  local function check(ok,err,message)
    if not ok then P.fail(err,message) end
  end
  local BAD_ROUNDING="valid values for rounding are:\n  [ROUND_CEILING, ROUND_FLOOR, ROUND_UP, ROUND_DOWN,\n"
    .."   ROUND_HALF_UP, ROUND_HALF_DOWN, ROUND_HALF_EVEN,\n   ROUND_05UP]"
  local BAD_SIGNAL="valid values for signals are:\n  [InvalidOperation, FloatOperation, DivisionByZero,\n"
    .."   Overflow, Underflow, Subnormal, Inexact, Rounded,\n   Clamped]"
  D.check=check
  function D.mode(v)
    check(modes[v],"TypeError",BAD_ROUNDING)
    return v
  end
  function D.bind(a,k,names,required)
    local result,index={},{}
    for i,name in ipairs(names) do index[name]=i end
    if #a>#names then P.too_many(#a,required or 0,#names) end
    for i,v in ipairs(a) do result[i]=v end
    for _,pair in ipairs(k) do
      local i=index[pair[1]]
      if not i or result[i]~=nil then P.bad_keyword(pair[1],i~=nil) end
      result[i]=pair[2]
    end
    for i=1,required or 0 do
      if result[i]==nil then P.missing_arguments(result,names,required) end
    end
    return table.unpack(result,1,#names)
  end
  local ns={__module__="decimal"}
  D.ctx=ns
  local C=P.class("Context",{},ns)
  G.Context=C
  local names={"prec","rounding","Emin","Emax","capitals","clamp","flags","traps"}
  local default={prec=28,rounding=G.ROUND_HALF_EVEN,Emin=-999999,Emax=999999,capitals=1,clamp=0,
    flags=P.list({}),traps=P.list({G.InvalidOperation,G.DivisionByZero,G.Overflow})}
  local slots={__module__="decimal"}
  local SignalDict=P.class("SignalDict",{B.dict},slots)
  slots.__setitem__=m(function(a)
    local data,key=a[1].storage,a[2]
    check(P.has(data,key),"KeyError",BAD_SIGNAL)
    local enabled=P.truth(a[3])
    if key==G.InvalidOperation then a[1].position=nil end
    P.set(data,key,enabled)
    return N
  end)
  slots.__delitem__=m(function() P.fail("ValueError","signal keys cannot be deleted") end)
  local function mapping(v)
    local position=P.isinstance(v,SignalDict) and v.position or nil
    v=P.payload(v)
    local t=P.dict()
    for _,key in ipairs(signals) do P.set(t,G[key],false) end
    if P.kind(v)=="dict" then
      check(P.length(v)==#signals,"KeyError","invalid signal dict")
      for _,key in ipairs(signals) do P.set(t,G[key],P.truth(P.get(v,G[key]))) end
    else
      check(P.kind(v)=="list","TypeError","argument must be a signal dict")
      for _,key in ipairs(H.array(v)) do
        check(P.has(t,key),"KeyError",BAD_SIGNAL)
        P.set(t,key,true)
      end
    end
    local result=P.instance(SignalDict)
    result.storage,result.position=t,position
    return result
  end
  G.MAX_PREC,G.MAX_EMAX,G.MIN_EMIN=999999999999999999,999999999999999999,-999999999999999999
  G.MIN_ETINY=G.MIN_EMIN-G.MAX_PREC+1
  local function out_of_range(key)
    if key=="clamp" or key=="capitals" then return "valid values for "..key.." are 0 or 1" end
    return "valid range for "..key.." is "..({prec="[1, MAX_PREC]",Emin="[MIN_EMIN, 0]",Emax="[0, MAX_EMAX]"})[key]
  end
  local function assign(c,key,v)
    if key=="flags" or key=="traps" then v=mapping(v)
    elseif key=="rounding" then D.mode(v)
    else
      check(P.ints.isint(P.payload(v)) or type(v)=="boolean","TypeError","an integer is required")
      v=P.index(v)
      local lo=key=="prec" and 1 or key=="Emin" and G.MIN_EMIN or 0
      local hi=key=="Emin" and 0 or (key=="clamp" or key=="capitals") and 1 or G.MAX_PREC
      check(v>=lo and v<=hi,"ValueError",out_of_range(key))
    end
    c[key]=v
  end
  for _,name in ipairs(names) do
    ns[name]=H.call(B.property,P.native(function(a) return a[1][name] end),
      P.native(function(a)
        if name=="traps" or name=="flags" then check(P.kind(P.payload(a[2]))=="dict","TypeError","argument must be a signal dict") end
        assign(a[1],name,a[2])
        return N
      end))
  end
  local function create(base,a,k)
    local args={D.bind(a,k,names)}
    local c=P.instance(C)
    for i,name in ipairs(names) do
      local v=args[i]
      if v==nil or v==N then v=base[name] end
      assign(c,name,v)
    end
    return c
  end
  G.DefaultContext=create(default,{},{})
  G.BasicContext=create(default,{9,G.ROUND_HALF_UP},{{"traps",P.list({G.InvalidOperation,G.DivisionByZero,G.Overflow,G.Underflow,G.Clamped})}})
  G.ExtendedContext=create(default,{9},{{"traps",P.list({})}})
  C.constructor=P.native(function(a,k) return create(G.DefaultContext,a,k) end)
  ns.__init__=m(function(a,k)
    local data=create(G.DefaultContext,{table.unpack(a,2)},k)
    for _,key in ipairs(names) do a[1][key]=data[key] end
    return N
  end)
  ns.__reduce__=m(function(a,k)
    D.bind(a,k,{"self"},1)
    local args={}
    for i,key in ipairs(names) do
      local v=a[1][key]
      if key=="flags" or key=="traps" then
        local enabled={}
        for _,name in ipairs(signals) do
          if P.truth(P.get(v,G[name])) then enabled[#enabled+1]=G[name] end
        end
        v=P.list(enabled)
      end
      args[i]=v
    end
    return P.tuple({P.typeof(a[1]),P.tuple(args)})
  end)
  function D.context(c)
    if c==nil or c==N then
      if not D.current then
        D.current=create(G.DefaultContext,{},{})
        H.method(D.current,"clear_flags")
      end
      return D.current
    end
    check(P.isinstance(c,C),"TypeError","optional argument must be a context")
    return c
  end
  function D.signal(c,list,detail)
    local trapped={}
    for _,name in ipairs(list) do
      local key=G[name]
      -- The context repr prints InvalidOperation at the position of
      -- the earliest underlying condition, including conversion errors.
      if key==G.InvalidOperation then
        local pos=detail=="ConversionSyntax" and 2 or detail and 3 or 4
        if not P.get(c.flags.storage,key) then c.flags.position=pos
        else c.flags.position=math.min(c.flags.position or 2,pos) end
      end
      P.set(c.flags.storage,key,true)
      if P.truth(P.get(c.traps.storage,key)) then trapped[#trapped+1]=key end
    end
    if #trapped>0 then
      local cls=trapped[1]
      if detail then trapped[1]=G[detail] end
      P.raise(P.make_exception(cls,{P.list(trapped)}))
    end
  end
  local function clear(c,key)
    for _,name in ipairs(signals) do P.set(c[key].storage,G[name],false) end
    return N
  end
  for _,key in ipairs({"flags","traps"}) do
    ns["clear_"..key]=m(function(a,k)
      D.bind(a,k,{"self"},1)
      return clear(a[1],key)
    end)
  end
  ns.copy=m(function(a,k)
    D.bind(a,k,{"self"},1)
    return create(a[1],{},{})
  end)
  ns.Etiny=m(function(a) return a[1].Emin-a[1].prec+1 end)
  ns.Etop=m(function(a) return a[1].Emax-a[1].prec+1 end)
  ns.__repr__=m(function(a)
    local fields={}
    for i,name in ipairs(names) do
      local v=a[1][name]
      if i>=7 then
        local enabled={}
        local order={"Clamped","DivisionByZero","Inexact","FloatOperation","Overflow","Rounded","Subnormal","Underflow"}
        table.insert(order,v.position or 2,"InvalidOperation")
        for _,s in ipairs(order) do
          if P.truth(P.get(v,G[s])) then enabled[#enabled+1]=s end
        end
        v="["..table.concat(enabled,", ").."]"
      end
      fields[i]=name.."="..v
    end
    return "Context("..table.concat(fields,", ")..")"
  end)
  G.getcontext=P.native(function(a,k)
    D.bind(a,k,{})
    return D.context()
  end)
  G.setcontext=P.native(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    check(P.isinstance(a[1],C),"TypeError","argument must be a context")
    local c=a[1]
    if c==G.DefaultContext or c==G.BasicContext or c==G.ExtendedContext then
      c=create(c,{},{})
      clear(c,"flags")
    end
    D.current=c
    return N
  end)
  local manager=P.class("ContextManager",{},{
    __enter__=m(function(a)
      a[1].old,D.current=D.context(),a[1].new
      return D.current
    end),
    __exit__=m(function(a)
      D.current=a[1].old
      return false
    end)})
  G.localcontext=P.native(function(a,k)
    local opts={"ctx",table.unpack(names)}
    local base=D.bind(a,k,opts)
    if #a>1 then P.bad_call(a, nil, 0, 1) end
    local rest={}
    for _,p in ipairs(k) do
      if p[1]~="ctx" then rest[#rest+1]=p end
    end
    local obj=P.instance(manager)
    obj.new=create(D.context(base),{},rest)
    return obj
  end)
end

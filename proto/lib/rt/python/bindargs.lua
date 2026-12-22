-- SPDX-License-Identifier: MIT
-- Shared argument binding for calls and inspect.getcallargs.
return function(P)
  local function bad(fn,short,message)
    local name=not short and fn.qualname or fn.name or fn.code.name
    P.fail("TypeError",name.."() "..message)
  end

  local function plural(n)
    return n==1 and "argument" or "arguments"
  end

  local function surplus(fn,short,count,env)
    local max=fn.positional_count
    local min=max-(fn.defaults and P.payload(fn.defaults).n or 0)
    local expected=min<max and ("from "..min.." to "..max) or tostring(max)
    local keywords=0
    for i=max+1,#fn.names do
      if env[fn.names[i]]~=nil then keywords=keywords+1 end
    end
    local given=tostring(count)
    if keywords>0 then
      given=given.." positional "..plural(count).." (and "..keywords.." keyword-only "..plural(keywords)..")"
    end
    local verb=count==1 and keywords==0 and " was" or " were"
    bad(fn,short,"takes "..expected.." positional "..plural(max).." but "..given..verb.." given")
  end

  local function missing(fn,short,start,env)
    local positional=start<=fn.positional_count
    local names={}
    for i=start,positional and fn.positional_count or #fn.names do
      local name=fn.names[i]
      if env[name]==nil and P.default(fn,i,name)==nil then names[#names+1]=P.repr(name) end
    end
    local n=#names
    local last=table.remove(names)
    local items=last
    if n==2 then items=names[1].." and "..last
    elseif n>2 then items=table.concat(names,", ")..(short and " and " or ", and ")..last end
    local kind=positional and "positional" or "keyword-only"
    bad(fn,short,"missing "..n.." required "..kind.." "..plural(n)..": "..items)
  end

  return function(fn, args, kw, short)
    local env = {}
    if #kw == 0 and #args == fn.positional_count and #fn.names == fn.positional_count and not fn.vararg and not fn.kwarg then
      for i = 1, fn.positional_count do env[fn.names[i]] = args[i] end
      return env
    end
    for i = 1, math.min(#args, fn.positional_count) do env[fn.names[i]] = args[i] end
    if fn.vararg then
      local rest = {}
      for i = fn.positional_count + 1, #args do rest[#rest + 1] = args[i] end
      env[fn.vararg] = P.tuple(rest)
    end
    if fn.kwarg then env[fn.kwarg] = P.dict() end
    for _, entry in ipairs(kw) do
      local text, value, original_key = entry[1], entry[2], entry[3]
      local key = original_key or text
      local slot = fn.byname[key]
      -- A str subclass can override equality and must survive **kwargs forwarding.
      if original_key then
        for i = fn.posonly_count + 1, #fn.names do
          if P.truth(P.eq(fn.names[i], key)) then
            slot = i
            break
          end
        end
      end
      if slot and slot > fn.posonly_count then
        local name = fn.names[slot]
        if env[name] ~= nil then
          bad(fn,short,"got multiple values for argument "..P.repr(name))
        end
        env[name] = value
      elseif fn.kwarg then
        P.set(env[fn.kwarg], key, value)
      else
        local positional={}
        for i=1,fn.posonly_count do
          for _,pair in ipairs(kw) do
            if pair[1]==fn.names[i] then positional[#positional+1]=pair[1] end
          end
        end
        if #positional>0 then
          bad(fn,short,"got some positional-only arguments passed as keyword arguments: "..P.repr(table.concat(positional,", ")))
        end
        bad(fn,short,"got an unexpected keyword argument "..P.repr(text))
      end
    end
    if #args > fn.positional_count and not fn.vararg then surplus(fn,short,#args,env) end
    for i, name in ipairs(fn.names) do
      if env[name] == nil then env[name] = P.default(fn, i, name) end
      if env[name] == nil then missing(fn,short,i,env) end
    end
    return env
  end
end

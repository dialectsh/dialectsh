-- SPDX-License-Identifier: MIT
-- Resolve enum values and construct members in definition order.
return function(P,G,H,member,find,expose)
  local B,N,I=P.builtins,P.none,P.ints
  local function single(v)
    return v~=N and not I.negative(v) and I.bit_count(v)==1
  end
  local function resolver(cls,names)
    local flag=cls and P.issubclass(cls,G.Flag)
    local generated,history=false,{}
    local generator=cls and H.get(cls,"_generate_next_value_") or N
    local nextvalue = 1
    local function resolveAuto(key,token)
      local v=P.read_attribute(token,"value")
      if v~=nil then return v end
      if generator~=N then v=H.call(generator,key,1,P.length(names),P.list({table.unpack(history)}))
      elseif cls and P.issubclass(cls,G.StrEnum) then v=key:lower()
      elseif not flag and #history>0 then
        local ok,ordered=pcall(H.call,B.sorted,P.list({table.unpack(history)}))
        if not ok then P.fail("TypeError","unable to sort non-numeric values") end
        local highest=ordered.data[#ordered.data]
        ok,v=pcall(P.bin,"Add",highest,1)
        if not ok then P.fail("TypeError","unable to increment "..P.repr(highest)) end
      else v=nextvalue end
      generated=true
      P.write_attribute(token,"value",v)
      history[#history+1]=v
      if flag and I.isint(v) and I.cmp(v,nextvalue)>=0 then
        nextvalue=I.shift(1,I.bit_length(v),true)
      end
      return v
    end

    local function resolveValue(key,v)
      if P.isinstance(v,G.auto) then return resolveAuto(key,v) end
      local payload=P.payload(v)
      if P.kind(payload)=="tuple" then
        local items,changed={},false
        for i,item in ipairs(payload.data) do
          if P.isinstance(item,G.auto) then
            item=resolveAuto(key,item)
            changed=true
          end
          items[i]=item
        end
        if changed then
          if v==payload then return P.tuple(items) end
          return P.call(v.cls,items,{})
        end
      end
      history[#history+1]=v
      if flag and I.isint(v) and I.cmp(v,nextvalue)>=0 then
        nextvalue=I.shift(1,I.bit_length(v),true)
      end
      return v
    end

    return function(key,v)
      if key~="_generate_next_value_" then return resolveValue(key,v) end
      if generated then P.fail("TypeError","_generate_next_value_ must be defined before members") end
      generator=v
      return v
    end
  end
  local function memberBuilder(cls,mixin)
    local flag = P.issubclass(cls,G.Flag)
    local resolve=resolver(cls,cls.members)
    local function arguments(v)
      local data=P.payload(v)
      if mixin~=B.tuple and P.kind(data)=="tuple" then return data.data end
      return {v}
    end

    local function constructMember(v)
      local custom,supplied
      if cls.member_new then
        local args=arguments(v)
        cls.constructing=true
        custom=P.call(cls.member_new,{cls,table.unpack(args)},{})
        cls.constructing=nil
        if not P.isinstance(custom,cls) then P.fail("TypeError","invalid enum member") end
        supplied=P.read_attribute(custom,"_value_")
        if supplied~=nil then v=supplied end
      end
      return custom,supplied,v
    end

    local function registerMember(key,v,custom,raw)
      local obj=custom or member(cls,key,v)
      if custom then
        obj.label,obj.value=key,v
        P.write_attribute(obj,"_name_",key)
        P.write_attribute(obj,"_value_",v)
      end
      for _,base in ipairs(cls.mro) do
        if base==G.Enum or base==B.object then break end
        if base.namespace.__init__ then
          local args=arguments(raw)
          H.method(obj,"__init__",table.unpack(args))
          break
        end
      end
      local prior=find(cls,v)
      if prior then obj=prior
      else
        if not flag or single(v) then
          P.push(cls.canonical,obj)
          P.push(cls.namespace._member_names_,key)
        end
      end
      -- Aliases stay addressable by name. Only canonical members enter iteration.
      P.set(cls.members,key,obj)
      expose(cls,key,obj)
    end

    return function(key,v)
      v=resolve(key,v)
      if key=="_generate_next_value_" then return end
      local raw=v
      local custom,supplied
      custom,supplied,v=constructMember(v)
      if flag and v~=N then
        if not P.ints.isint(P.payload(v)) and type(v)~="boolean" then
          P.fail("TypeError","invalid flag value "..P.repr(v))
        end
        v=P.integer(v)
        cls.mask=I.bitwise("BitOr",cls.mask,v)
        local ns=cls.namespace
        ns._flag_mask_=cls.mask
        ns._all_bits_=I.sub(I.shift(1,I.bit_length(cls.mask),true),1)
        if single(v) then ns._singles_mask_=I.bitwise("BitOr",ns._singles_mask_,v) end
      end
      if supplied==nil and mixin~=B.object and not P.isinstance(v,mixin) then
        local args=arguments(v)
        if mixin==B.str and not custom then
          local strict=P.issubclass(cls,G.StrEnum)
          if strict and #args==1 and type(P.payload(args[1]))~="string" then
            P.fail("TypeError",P.repr(args[1]).." is not a string")
          end
          for i,name in ipairs({"encoding","errors"}) do
            local arg=args[i+1]
            if arg~=nil and type(P.payload(arg))~="string" then
              if strict then P.fail("TypeError",name.." must be a string, not "..P.repr(arg)) end
              P.fail("TypeError","argument '"..name.."' must be str, not "..P.typeof(arg).name)
            end
          end
        end
        local ok,value=pcall(P.call,mixin,args,{})
        if not ok then
          if not P.is_exception(value) then error(value,0) end
          P.raise(P.make_exception(B.TypeError,{"_value_ not set in __new__, unable to create it"}),value)
        end
        v=value
      end
      registerMember(key,v,custom,raw)
    end
  end

  return memberBuilder,resolver
end

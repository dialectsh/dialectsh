-- SPDX-License-Identifier: MIT
-- Share Python call and value adapters across native standard library modules.
local function helpers(P)
  local H = {}
  function H.optional(value,fallback)
    if value == nil then return fallback end
    return value
  end
  function H.enabled(value)
    return value == nil or P.truth(value)
  end
  function H.call(f,...)
    return P.call(f,{...},{})
  end
  function H.method(obj,key,...)
    return H.call(P.attr(obj,key),...)
  end
  function H.array(obj)
    local a = {}
    P.extend(a,obj)
    return a
  end
  function H.options(kw,opts)
    opts = opts or {}
    for _,pair in ipairs(kw) do opts[pair[1]] = pair[2] end
    return opts
  end
  function H.bind(args, kw, names, extra)
    if #args > #names then P.too_many(#args, 0, #names) end
    local opts = {}
    for i, v in ipairs(args) do opts[names[i]] = v end
    for _, pair in ipairs(kw) do
      local key = pair[1]
      local valid = extra and extra[key]
      for _, name in ipairs(names) do
        if key == name then valid = true end
      end
      if not valid or opts[key] ~= nil then P.bad_keyword(key, valid) end
      opts[key] = pair[2]
    end
    return opts
  end
  -- the whole seconds of a timestamp, rounded down, as CPython reads one for the C library's time_t
  function H.timestamp(t)
    if type(t) ~= "number" and not P.ints.isint(t) then
      P.fail("TypeError","'"..P.type_name(t).."' object cannot be interpreted as an integer")
    end
    if t ~= t then P.fail("ValueError","Invalid value NaN (not a number)") end
    -- (math.floor leaves a float that no 64-bit integer holds)
    local seconds = type(t) == "number" and math.floor(t)
    if math.type(seconds) ~= "integer" then P.fail("OverflowError","timestamp out of range for platform time_t") end
    return seconds
  end
  function H.get(obj,key)
    return H.call(P.builtins.getattr,obj,key,P.none)
  end
  function H.instance_state(x)
    local hook = H.get(x,"__getstate__")
    if hook ~= P.none then return H.call(hook) end
    local attrs = x.attributes or P.none
    if not x.slots then return attrs end
    local slots = P.dict()
    for _,base in ipairs(x.cls.mro) do
      for key,d in pairs(base.namespace) do
        if P.kind(d) == "instance" and d.index and x.slots[d.index] ~= nil then
          P.set(slots,key,x.slots[d.index])
        end
      end
    end
    return P.tuple({attrs,slots})
  end
  function H.class(name,ns)
    local cls = P.class(name,{},ns)
    cls.has_dict = true
    return cls
  end
  return H
end
return helpers

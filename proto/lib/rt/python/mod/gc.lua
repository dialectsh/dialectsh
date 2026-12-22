-- SPDX-License-Identifier: MIT
-- Python imports gc for garbage collection controls.
local M = {}
function M.init(P, G)
  local N = P.none
  -- Keep a weak inventory from the first import. Lua cannot enumerate
  -- pre-existing objects or expose generations, so age the inventory only
  -- on explicit Python collections.
  local tracked = P.gc_instances or setmetatable({}, {__mode="k"})
  P.gc_instances = tracked
  G.get_objects = P.native(function(a,k)
    local value = P.bind_slots(a,k,1,{generation=1})[1]
    local generation = -1
    if value ~= nil and value ~= N then
      if not P.ints.isint(P.payload(value)) and type(value) ~= "boolean"
          and P.special_raw(value, "__index__") == nil then
        local cls = P.typeof(value)
        P.fail("TypeError", "argument should be integer or None, not '" .. (cls.native_name or cls.name) .. "'")
      end
      generation = P.wide_index(value)
      if type(generation) == "table" then
        P.fail("OverflowError", "cannot fit '" .. P.typeof(value).name .. "' into an index-sized integer")
      end
    end
    if generation < -1 then P.fail("ValueError","generation parameter cannot be negative") end
    if generation > 2 then
      P.fail("ValueError","generation parameter must be less than the number of available generations (3)")
    end
    local objects = {}
    for obj, age in pairs(tracked) do
      if generation == -1 or age == generation then objects[#objects+1] = obj end
    end
    return P.list(objects)
  end)
  local enabled = true
  G.enable = P.native(function()
    enabled = true
    return N
  end)
  G.disable = P.native(function()
    enabled = false
    return N
  end)
  G.isenabled = P.native(function() return enabled end)
  G.collect = P.native(function(a,k)
    local value = P.bind_slots(a,k,1,{generation=1})[1]
    local generation = value == nil and 2 or P.wide_index(value)
    if type(generation) == "table" or generation < -2147483648 or generation > 2147483647 then
      P.fail("OverflowError", "Python int too large to convert to C int")
    end
    if generation < 0 or generation > 2 then P.fail("ValueError","invalid generation") end
    collectgarbage("collect")
    for obj, age in pairs(tracked) do
      if age <= generation then tracked[obj] = math.min(2, generation + 1) end
    end
    P.flush_gc_warnings()
    if P.collect_refs then P.collect_refs() end
    if P.run_finalizers then P.run_finalizers(false) end
    return 0
  end)
end
return M

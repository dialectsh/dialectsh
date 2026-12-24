-- SPDX-License-Identifier: MIT
-- Bind arguments for runtime installers and native modules. Only nil is absent.
-- Module helpers in order: fn, bind (fills its input), attr.
-- Runtime helpers: fill_keywords, bind_slots (may return its input), checked_method.
return function(P)
  local function fill_keywords(values, kw, resolve)
    for _, pair in ipairs(kw) do
      local index = resolve(pair[1])
      if not index or values[index] ~= nil then P.bad_keyword(pair[1], index) end
      values[index] = pair[2]
    end
  end

  -- Callers that only read the result can reuse the positional array.
  local function bind_slots(args, kw, max_positional, slots)
    if #args > max_positional then P.too_many(#args, 0, max_positional) end
    if #kw == 0 then return args end
    local values = table.move(args, 1, #args, 1, {})
    fill_keywords(values, kw, function(name) return slots[name] end)
    return values
  end

  -- Fill the caller's positional array and unpack even trailing optional slots.
  local function bind(args, kw, names, required, max_positional, posonly_count, resolve)
    if #args > (max_positional or #names) then P.too_many(#args, required, max_positional or #names) end
    if #kw > 0 then
      fill_keywords(args, kw, resolve or function(name)
        local index
        for i = (posonly_count or 0) + 1, #names do
          if names[i] == name then index = i end
        end
        return index
      end)
    end
    for i = 1, required do
      if args[i] == nil then P.missing_arguments(args, names, required) end
    end
    return table.unpack(args, 1, #names)
  end

  local function checked_method(total_arity, body, check_receiver)
    return P.native_method(function(args, kw)
      if #args ~= total_arity or #kw ~= 0 then P.bad_call(args, kw, total_arity, total_arity) end
      if check_receiver then check_receiver(args[1]) end
      return body(table.unpack(args))
    end)
  end

  local function fn(names, required, body, max_positional, posonly_count)
    return P.native(function(args, kw)
      return body(bind(args, kw, names, required, max_positional, posonly_count))
    end)
  end

  local function attr(obj, key, default)
    if default == nil then default = P.none end
    return P.call(P.builtins.getattr, {obj, key, default}, {})
  end
  return fn, bind, attr, fill_keywords, bind_slots, checked_method
end

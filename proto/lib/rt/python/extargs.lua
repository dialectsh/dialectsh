-- SPDX-License-Identifier: MIT
-- Precompute keyword positions for native extension functions and methods.
return function(P)
  local _, bind = R.need("python/nativeargs")(P)
  return function(names, required, fn, method)
    local index, parameters = {}, {}
    for name in names:gmatch("[%w_]+") do
      parameters[#parameters + 1] = name
      index[name] = #parameters
    end
    local function resolve(name)
      return index[name]
    end
    return (method and P.native_method or P.native)(function(args, kw)
      -- Default positional limit and no positional-only prefix.
      return fn(bind(args, kw, parameters, required, nil, nil, resolve))
    end)
  end
end

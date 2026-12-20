-- SPDX-License-Identifier: MIT
-- Native modules that need named fields get a fresh table keyed by parameter
-- name and specific diagnostics for missing, invalid or excess arguments.
return function(P)
  return function(args, kw, names, required, max_positional)
    local keys = {}
    for key in names:gmatch("%S+") do keys[#keys + 1] = key end
    if #args > (max_positional or #keys) then P.fail("TypeError", "too many positional arguments") end
    local out = {}
    for i, key in ipairs(keys) do out[key] = args[i] end
    for _, pair in ipairs(kw) do
      local key = pair[1]
      local known = false
      for _, name in ipairs(keys) do
        if key == name then known = true end
      end
      if not known or out[key] ~= nil then P.fail("TypeError", "invalid argument "..key) end
      out[key] = pair[2]
    end
    for i = 1, required do
      if out[keys[i]] == nil then P.fail("TypeError", "missing argument "..keys[i]) end
    end
    return out
  end
end

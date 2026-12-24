-- SPDX-License-Identifier: MIT
-- Line data is an alternating sequence of offsets and source lines,
-- ending with the exclusive byte offset of the end of the function.
local function legacy(lines)
  local bytes = {}
  for i = 3, #lines-1, 2 do
    local offset, delta = lines[i] - lines[i-2], lines[i+1] - lines[i-1]
    while offset > 255 do
      bytes[#bytes+1] = string.char(255, 0)
      offset = offset - 255
    end
    while delta < -128 or delta > 127 do
      local part = delta < 0 and -128 or 127
      bytes[#bytes+1] = string.char(offset, part & 255)
      offset, delta = 0, delta - part
    end
    bytes[#bytes+1] = string.char(offset, delta & 255)
  end
  return table.concat(bytes)
end

local function copy(t)
  local result = {}
  for key, value in pairs(t) do result[key] = value end
  return result
end

-- A constant-return body has no operations before the return, so binding
-- a new constant pool can replace its template without recompiling Lua.
local function replace(P, code)
  return P.native(function(args, kw)
    if #args > 0 then P.fail("TypeError", "replace() takes no positional arguments") end
    local result = copy(code)
    result.template = copy(code.template)
    result.info = copy(code.info)
    for _, pair in ipairs(kw) do
      local name, value = pair[1], pair[2]
      if name == "co_consts" then
        local constants = P.payload(value)
        if P.kind(constants) ~= "tuple" then P.fail("TypeError", "co_consts must be a tuple") end
        if not result.info.return_slot then
          P.fail("NotImplementedError", "replacing constants requires a constant-return body")
        end
        if result.info.return_slot > constants.n then P.fail("ValueError", "missing return constant") end
        result.info.constants, result.info.const_tuple = constants.data, value
        R.need("python/constant_body")(P, result)
      elseif name == "co_name" or name == "co_qualname" or name == "co_filename" then
        if type(P.payload(value)) ~= "string" then
          P.fail("TypeError", P.must_be("replace() argument '" .. name .. "'", "str", value))
        end
        result[name:sub(4)] = P.payload(value)
      else
        P.fail("TypeError", "unsupported code field: " .. name)
      end
    end
    return result
  end)
end

return function(P, code, name)
  if name:sub(1,3) ~= "co_" and name ~= "replace" then return end
  if type(code.info) == "function" then code.info = code.info() end
  local info = code.info
  if not info then return end
  if name == "replace" and code.template then return replace(P, code) end
  if name == "co_lines" then
    return P.native(function(args, kw)
      if #args + #kw ~= 0 then P.fail("TypeError", "code.co_lines() takes no arguments") end
      local lines, i = info.lines, 1
      return P.iterator(function()
        if i >= #lines then return end
        local span = P.tuple({lines[i], lines[i+2], lines[i+1]})
        i = i + 2
        return span
      end)
    end)
  elseif name == "co_lnotab" then
    return P.bytes(legacy(info.lines))
  elseif name == "co_code" then
    info.bytes = info.bytes or P.bytes(info.raw)
    return info.bytes
  elseif name == "co_consts" then
    info.const_tuple = info.const_tuple or P.tuple(info.constants)
    return info.const_tuple
  elseif name == "co_names" then
    info.name_tuple = info.name_tuple or P.tuple(info.names)
    return info.name_tuple
  end
end

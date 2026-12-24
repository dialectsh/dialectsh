-- SPDX-License-Identifier: MIT
-- ast.literal_eval: the literals of a syntax tree, read by the real parser, as values. Nothing is ever called.
return function(P, G)
  local B = P.builtins
  local function is(node, name) return P.isinstance(node, G[name]) end
  local function malformed(node)
    local line = P.optional_attr(node, "lineno")
    local place = line ~= nil and P.truth(line) and " on line " .. P.show(line) or ""
    P.fail("ValueError", "malformed node or string" .. place .. ": " .. P.repr(node))
  end
  local function number(node)
    if not is(node, "Constant") then malformed(node) end
    local value = P.attr(node, "value")
    local cls = P.typeof(value)
    if cls ~= B.int and cls ~= B.float and cls ~= B.complex then malformed(node) end
    return value
  end
  local function signed(node)
    if is(node, "UnaryOp") then
      local op = P.attr(node, "op")
      if is(op, "UAdd") then return P.unary("UAdd", number(P.attr(node, "operand"))) end
      if is(op, "USub") then return P.unary("USub", number(P.attr(node, "operand"))) end
    end
    return number(node)
  end
  -- a complex number is written as a sum: 1+2j
  local function sum(node)
    local op = P.attr(node, "op")
    local name = is(op, "Add") and "Add" or is(op, "Sub") and "Sub"
    if not name then malformed(node) end
    local left, right = signed(P.attr(node, "left")), number(P.attr(node, "right"))
    if P.typeof(left) == B.complex or P.typeof(right) ~= B.complex then malformed(node) end
    return P.bin(name, left, right)
  end

  local convert
  local function each(node, field)
    local values = {}
    for child in P.iter(P.attr(node, field)) do values[#values+1] = convert(child) end
    return values
  end
  local function dictionary(node)
    local keys, values = P.attr(node, "keys"), P.attr(node, "values")
    if P.length(keys) ~= P.length(values) then malformed(node) end
    local result, position = P.dict(), 0
    for key in P.iter(keys) do
      key = convert(key)
      P.set(result, key, convert(P.get(values, position)))
      position = position + 1
    end
    return result
  end
  local function empty_set(node)
    local func = P.attr(node, "func")
    return is(func, "Name") and P.attr(func, "id") == "set" and P.length(P.attr(node, "args")) == 0
      and P.length(P.attr(node, "keywords")) == 0
  end
  function convert(node)
    if is(node, "Constant") then return P.attr(node, "value") end
    if is(node, "Tuple") then return P.tuple(each(node, "elts")) end
    if is(node, "List") then return P.list(each(node, "elts")) end
    if is(node, "Set") then return P.setof(each(node, "elts")) end
    if is(node, "Dict") then return dictionary(node) end
    if is(node, "Call") and empty_set(node) then return P.setof({}) end
    if is(node, "BinOp") then return sum(node) end
    return signed(node)
  end

  return function(node)
    local text = P.payload(node)
    if type(text) == "string" then
      node = P.call(G.parse, {(text:gsub("^[ \t]+", ""))}, {{"mode", "eval"}})
    end
    if is(node, "Expression") then node = P.attr(node, "body") end
    return convert(node)
  end
end

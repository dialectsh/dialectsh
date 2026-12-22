-- SPDX-License-Identifier: MIT
-- Python imports ast for parsing, traversal and literal evaluation.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B = P.builtins
  local specs = R.need("python/astnodes")(P, G)
  local fn = R.need("python/nativeargs")(P)
  local N = P.none
  G.PyCF_ONLY_AST = 0x400
  G.parse = fn({"source", "filename", "mode", "type_comments", "feature_version", "optimize"}, 1,
    function(source, filename, mode, comments, version, optimize)
      if comments ~= nil and P.truth(comments) or version and version ~= N then P.fail("NotImplementedError") end
      return P.call(B.compile, {source, filename or "<unknown>", mode or "exec", G.PyCF_ONLY_AST, true, optimize or -1}, {})
    end, 3)

  local function isnode(value)
    return P.kind(value) == "instance" and specs[value.cls] ~= nil
  end
  local function fields(node, emit)
    if not isnode(node) then P.fail("TypeError", "expected AST node") end
    for key in P.iter(P.attr(node, "_fields")) do
      local item = P.optional_attr(node, key)
      if item ~= nil then emit(key, item) end
    end
  end
  local function children(node, target)
    fields(node, function(_, value)
      if isnode(value) then target[#target+1] = value
      elseif P.kind(value) == "list" then
        for _, child in ipairs(value.data) do
          if isnode(child) then target[#target+1] = child end
        end
      end
    end)
  end
  G.iter_fields = fn({"node"}, 1, function(node)
    local result = {}
    fields(node, function(key, value) result[#result+1] = P.tuple({key, value}) end)
    return P.iter_object(P.list(result))
  end)
  G.iter_child_nodes = fn({"node"}, 1, function(node)
    local result = {}
    children(node, result)
    return P.iter_object(P.list(result))
  end)
  G.walk = fn({"node"}, 1, function(node)
    local queue, index = {node}, 1
    return P.iterator(function()
      local current = queue[index]
      if current == nil then return end
      index = index + 1
      children(current, queue)
      return current
    end)
  end)
  G.dump = fn({"node", "annotate_fields", "include_attributes", "indent", "show_empty"}, 1,
    function(node, annotate, attrs, indent, show_empty)
      if attrs and P.truth(attrs) or indent ~= nil and indent ~= N then P.fail("NotImplementedError") end
      if not isnode(node) then P.fail("TypeError", "expected AST node") end
      local active = {}
      local function render(value)
        if active[value] then P.fail("RecursionError", "maximum recursion depth exceeded") end
        local result = {}
        if isnode(value) then
          active[value] = true
          local named = annotate == nil or P.truth(annotate)
          fields(value, function(key, child)
            local optional = specs[value.cls][key] == "?"
            if child == N and optional or P.kind(child) == "list" and child.n == 0 and not (show_empty and P.truth(show_empty)) then
              named = true
            else
              result[#result+1] = (named and key .. "=" or "") .. render(child)
            end
          end)
          active[value] = nil
          return value.cls.name .. "(" .. table.concat(result, ", ") .. ")"
        elseif P.kind(value) == "list" then
          active[value] = true
          for i, child in ipairs(value.data) do result[i] = render(child) end
          active[value] = nil
          return "[" .. table.concat(result, ", ") .. "]"
        end
        return P.repr(value)
      end
      return render(node)
    end, 3)
  G.literal_eval = P.native(function(a)
    local s = a[1]
    if type(s) == "string" then
      s = s:match("^%s*(.-)%s*$")
      if s == "True" then return true end
      if s == "False" then return false end
      if s == "None" then return P.none end
      if s:match("^[+-]?%d[%w_]*$") then
        local ok,value = pcall(H.call,B.int,s,0)
        if ok then return value end
      end
      if s:match("^[%d_eE.+%-]+$") then return H.call(B.float,s) end
    end
    P.fail("ValueError","malformed node or string")
  end)
end
return M

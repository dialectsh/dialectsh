-- SPDX-License-Identifier: MIT
-- Read the compiler's supported CPython 3.13 instruction layouts.
local M = {}
local symbols = {"+", "&", "//", "<<", "@", "*", "%", "|", "**", ">>", "-", "/", "^"}

local function argument(P, code, name, arg)
  local info = code.info
  if name == "LOAD_CONST" or name == "RETURN_CONST" then
    local value = info.constants[arg+1]
    return value, P.repr(value)
  elseif name == "STORE_NAME" or name == "STORE_GLOBAL" then
    local value = info.names[arg+1]
    return value, value
  elseif name == "LOAD_ATTR" or name == "LOAD_GLOBAL" then
    local value = info.names[(arg >> 1)+1]
    local suffix = name == "LOAD_ATTR" and " + NULL|self" or " + NULL"
    return value, value .. (arg % 2 == 1 and suffix or "")
  elseif name == "LOAD_FAST" or name == "STORE_FAST" then
    local value = code.fields.data[arg+1]
    return value, value
  elseif name == "LOAD_FAST_LOAD_FAST" or name == "STORE_FAST_LOAD_FAST" then
    local a, b = code.fields.data[(arg >> 4)+1], code.fields.data[(arg & 15)+1]
    return P.tuple({a, b}), a .. ", " .. b
  elseif name == "BINARY_OP" then
    return arg, symbols[arg+1]
  elseif name == "COMPARE_OP" then
    return "==", "bool(==)"
  end
  return arg, ""
end

function M.init(P, G)
  local named = P.attr(P.import_module("collections",0),"namedtuple")
  local n = P.none
  G.Positions = P.call(named,{"Positions","lineno end_lineno col_offset end_col_offset"},{{"defaults",P.tuple({n,n,n,n})}})
  local fields = "opname opcode arg argval argrepr offset start_offset starts_line line_number label positions cache_info"
  G.Instruction = P.call(named, {"Instruction", fields}, {})
  G.get_instructions = P.native(function(args, kw)
    local code, first = args[1]
    if #args > 1 then P.bad_call(args, nil, 0, 1) end
    for _, pair in ipairs(kw) do
      if pair[1] == "x" and code == nil then code = pair[2]
      elseif pair[1] == "first_line" then first = pair[2]
      elseif pair[1] ~= "adaptive" and pair[1] ~= "show_caches" then P.bad_keyword(pair[1],pair[1] == "x") end
    end
    if P.kind(code) == "bound" then code = code.fn end
    if P.kind(code) == "function" then code = code.code end
    if P.kind(code) ~= "code" then P.fail("TypeError", "expected code or function") end
    local raw = R.need("python/codeattrs")(P, code, "co_code")
    if not raw then P.fail("NotImplementedError", "unsupported instruction layout") end
    local operations = R.frontend("python").operations
    local lines, line, offset = code.info.lines, 1, 0
    local labels, count = {}, 0
    local delta = first and first ~= n and P.index(first) - code.firstline or 0
    return P.iterator(function()
      if offset >= #raw.raw then return end
      if offset == lines[line+2] then line = line + 2 end
      local opcode, arg = raw.raw:byte(offset+1, offset+2)
      local op = operations[opcode]
      if opcode < 44 then arg = n end
      local value, repr = argument(P, code, op.name, arg)
      if op.name == "POP_JUMP_IF_TRUE" then
        count = count + 1
        value = offset + op.size + arg * 2
        labels[value], repr = count, "to L" .. count
      end
      local number = lines[line+1] + delta
      local positions = P.call(G.Positions, {number, number, n, n}, {})
      local item = P.call(G.Instruction, {
        op.name, opcode, arg, value, repr, offset, offset, offset == lines[line], number, labels[offset] or n, positions, n,
      }, {})
      offset = offset + op.size
      return item
    end)
  end)
end
return M

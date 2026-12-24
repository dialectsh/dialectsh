-- SPDX-License-Identifier: MIT
-- Shared percent scanner. Text widths count Unicode code points, binary
-- widths count bytes. Binary %s uses %b and never encodes arbitrary text.
local M = {}
local bases = {o=8, x=16, X=16, d=10, i=10, u=10}
local place = 0 -- of the conversion character being looked at, for messages

local function unsupported(code)
  local value = utf8.len(code, 1, 1, true) and utf8.codepoint(code, 1, 1, true) or code:byte()
  return "unsupported format character '" .. (value > 31 and value < 127 and code or "?") .. "' (0x"
    .. string.format("%x", value) .. ") at index " .. place
end

function M.install(P)
  local kind, fail, I = P.kind, P.fail, P.ints
  local function char(value)
    local data = P.payload(value)
    if P.byte_kind(kind(data)) and #data.raw == 1 then return data.raw end
    if not I.isint(data) and type(data) ~= "boolean" and P.special_raw(value, "__index__") == nil then
      fail("TypeError", "%c requires an integer in range(256) or a single byte")
    end
    local n = P.clip_index(P.wide_index(value))
    if n < 0 or n > 255 then fail("OverflowError", "%c arg not in range(256)") end
    return string.char(n)
  end

  local function text(code, value)
    if code == "c" then return char(value) end
    if code == "r" or code == "a" then return P.format(value, string.byte("a"), "") end
    if code == "s" or code == "b" then
      if P.is_memoryview(value) then return P.view_bytes(value) end
      if P.byte_kind(kind(P.payload(value))) then return P.buffer(value) end
      local converted = P.bytes_hook(value)
      if converted then return P.buffer(converted) end
      fail("TypeError", "%b requires a bytes-like object, or an object that implements __bytes__, not '" ..
        P.typeof(value).name .. "'")
    end
    fail("ValueError", unsupported(code))
  end

  local function numeric(code, value, precision, alternate)
    local base = bases[code]
    if base then
      local number
      if base == 10 then
        if type(value) ~= "number" and type(value) ~= "boolean" and not P.special_raw(value, "__int__")
            and not P.special_raw(value, "__index__") and not I.isint(P.payload(value)) then
          fail("TypeError", "%" .. code .. " format: a real number is required, not " .. P.type_name(value))
        end
        number = P.call(P.builtins.int, {value}, {})
      else
        if math.type(value) ~= "integer" and not I.isint(P.payload(value)) and type(value) ~= "boolean"
            and not P.special_raw(value, "__index__") then
          fail("TypeError", "%" .. code .. " format: an integer is required, not " .. P.type_name(value))
        end
        number = P.wide_index(value)
      end
      local body = I.digits(number, base, code == "X")
      if precision and precision > #body then body = string.rep("0", precision - #body) .. body end
      local prefix = base ~= 10 and alternate and ("0" .. code) or ""
      return I.negative(number), prefix, body
    end
    if kind(P.payload(value)) ~= "number" and type(value) ~= "boolean"
        and not P.special_raw(value, "__float__") and not P.special_raw(value, "__index__") then
      fail("TypeError", "must be real number, not " .. P.type_name(value))
    end
    local spec = (alternate and "#" or "") .. (precision and "." .. precision or "") .. code
    local body = P.format(P.call(P.builtins.float, {value}, {}), -1, spec)
    if body:sub(1, 1) == "-" then return true, "", body:sub(2) end
    return false, "", body
  end

  local function character(value)
    local raw = P.payload(value)
    if type(raw) == "string" and P.length(raw) == 1 then return raw end
    if not I.isint(raw) and type(raw) ~= "boolean" and not P.special_raw(value, "__index__") then
      fail("TypeError", "%c requires int or char")
    end
    local n = P.clip_index(P.wide_index(value))
    if n < 0 or n > 0x10ffff then fail("OverflowError", "%c arg not in range(0x110000)") end
    return utf8.char(n)
  end

  local function unicode(code, value)
    if code == "c" then return character(value) end
    if code == "s" then return P.show(value) end
    if code == "r" then return P.repr(value) end
    if code == "a" then return P.format(value, string.byte("a"), "") end
    fail("ValueError", unsupported(code))
  end

  local function convert(code, value, flags, width, precision, binary)
    local prefix, body, zero = "", nil, false
    if bases[code] or code:match("[fFeEgG]") then
      local negative
      negative, prefix, body = numeric(code, value, precision, flags["#"])
      local sign = negative and "-" or (flags["+"] and "+" or (flags[" "] and " " or ""))
      prefix, zero = sign .. prefix, flags["0"]
    elseif binary then
      body = text(code, value)
      if precision and code ~= "c" then body = body:sub(1, precision) end
    else
      body = unicode(code, value)
      if precision and code ~= "c" and precision < P.length(body) then
        body = body:sub(1, utf8.offset(body, precision+1)-1)
      end
    end
    local fill = math.max(0, width - (binary and #body or P.length(body)) - #prefix)
    if flags["-"] then return prefix .. body .. string.rep(" ", fill) end
    if zero then return prefix .. string.rep("0", fill) .. body end
    return string.rep(" ", fill) .. prefix .. body
  end

  local function percent(raw, operand, binary)
    local pos, out = 1, {}
    local data = P.payload(operand)
    local tag = kind(data)
    local args = tag == "tuple" and data.data or {operand}
    local mapping = tag == "dict" or tag == "list" or tag == "range"
      or (not binary and P.byte_kind(tag))
      or (tag ~= "tuple" and tag ~= "string" and P.special_raw(operand, "__getitem__") ~= nil and not P.byte_kind(tag))
    local next_arg = 1
    local function take()
      if next_arg > #args then fail("TypeError", "not enough arguments for format string") end
      next_arg = next_arg + 1
      return args[next_arg - 1]
    end
    local function amount(label)
      local n
      if raw:sub(pos, pos) == "*" then
        n = P.integer(take())
        if type(n) == "table" then fail("OverflowError", "Python int too large to convert to C ssize_t") end
        pos = pos + 1
        if n < -0x7fffffff or n > 0x7fffffff then fail("MemoryError") end
      else
        local digits = raw:match("^%d*", pos)
        pos = pos + #digits
        n = tonumber(digits) or 0
        if math.type(n) ~= "integer" or n > 0x7fffffff then fail("ValueError", label .. " too big") end
      end
      return n
    end
    while true do
      local mark = raw:find("%", pos, true)
      if not mark then break end
      out[#out + 1] = raw:sub(pos, mark - 1)
      pos = mark + 1
      if raw:sub(pos, pos) == "%" then
        out[#out + 1] = "%"
        pos = pos + 1
      else
        local value, flags, precision = nil, {}, nil
        if raw:sub(pos, pos) == "(" then
          if not mapping then fail("TypeError", "format requires a mapping") end
          local field = raw:match("^%b()", pos)
          if not field then fail("ValueError", "incomplete format key") end
          pos = pos + #field
          local key = field:sub(2, -2)
          value = P.get(operand, binary and P.bytes(key) or key)
          next_arg = #args + 1
        end
        while raw:sub(pos, pos):match("[0#+ %-]") do
          flags[raw:sub(pos, pos)] = true
          pos = pos + 1
        end
        local width = amount("width")
        if width < 0 then flags["-"], width = true, -width end
        if raw:sub(pos, pos) == "." then
          pos = pos + 1
          precision = math.max(0, amount("prec"))
        end
        if raw:sub(pos, pos):match("[hlL]") then pos = pos + 1 end
        local code = raw:sub(pos, pos)
        if code == "" then fail("ValueError", "incomplete format") end
        if not code:match("[%a%%]") then
          if not binary then code = raw:sub(pos, (utf8.offset(raw, 2, pos) or pos + 1) - 1) end
        end
        if not code:match("^[diouxXeEfFgGcrsab%%]$") then
          place = binary and pos - 1 or P.length(raw:sub(1, pos - 1))
        end
        if value == nil then value = take() end
        out[#out + 1] = convert(code, value, flags, width, precision, binary)
        pos = pos + 1
      end
    end
    if next_arg <= #args and not mapping then
      fail("TypeError", "not all arguments converted during " .. (binary or "string") .. " formatting")
    end
    out[#out + 1] = raw:sub(pos)
    return table.concat(out)
  end
  P.percent_format = percent
  function P.byte_format(obj, operand)
    return P[obj.tag](percent(obj.raw, operand, obj.tag))
  end
end

return M

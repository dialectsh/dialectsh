-- SPDX-License-Identifier: MIT
-- Install binary and hexadecimal conversions for bytes and arbitrary precision integers.
local M = {}
local hex, inverted = {}, {}
for n = 0, 255 do
  local ch = string.char(n)
  hex[ch], inverted[ch] = string.format("%02x", n), string.char(255 - n)
end
local function unhex(pair) return string.char(tonumber(pair, 16)) end

function M.install(P)
  local kind, fail, B, I = P.kind, P.fail, P.builtins, P.ints
  local bind_slots = P.bind_slots
  local methods = P.method_tables.bytes

  methods.hex = function(obj, args, kw)
    local values = bind_slots(args, kw, 2, {sep=1, bytes_per_sep=2})
    local sep = P.payload(values[1])
    local span = values[2] == nil and 1 or P.index(values[2])
    if span < -2147483648 or span > 2147483647 then
      fail("OverflowError", "Python int too large to convert to C int")
    end
    if sep == nil then return (obj.raw:gsub(".", hex)) end
    if kind(sep) == "bytes" then sep = sep.raw end
    if type(sep) ~= "string" then fail("TypeError", "sep must be str or bytes.") end
    if #sep ~= 1 or sep:byte() > 127 then
      fail("ValueError", #sep ~= 1 and utf8.len(sep) ~= 1 and "sep must be length 1." or "sep must be ASCII.")
    end
    local raw, out = obj.raw, {}
    if span == 0 then return (raw:gsub(".", hex)) end
    for i = 1, #raw do
      local distance = span < 0 and i - 1 or #raw - i + 1
      if i > 1 and distance % span == 0 then out[#out + 1] = sep end
      out[#out + 1] = hex[raw:sub(i, i)]
    end
    return table.concat(out)
  end

  local function fromhex(args, kw)
    if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
    local cls, text = args[1], P.payload(args[2])
    if type(text) ~= "string" then fail("TypeError", P.must_be("fromhex() argument", "str", text)) end
    local out, pos = {}, 1
    while pos <= #text do
      local ch = text:sub(pos, pos)
      if ch:find("[ \t\r\n\v\f]") then
        pos = pos + 1
      else
        local pair = text:sub(pos, pos + 1)
        if not pair:match("^%x%x$") then
          local at = pair:match("^%x") and pos or pos - 1
          fail("ValueError", "non-hexadecimal number found in fromhex() arg at position " .. at)
        end
        out[#out + 1] = unhex(pair)
        pos = pos + 2
      end
    end
    return P.call(cls, {P.bytes(table.concat(out))}, {})
  end

  local function options(values, name)
    local order = P.payload(values[2])
    if order ~= nil and type(order) ~= "string" then
      fail("TypeError", P.must_be(name .. "() argument 'byteorder'", "str", order))
    end
    if order ~= nil and order ~= "big" and order ~= "little" then fail("ValueError", "byteorder must be either 'little' or 'big'") end
    return order == "little", values[3] ~= nil and P.truth(values[3])
  end
  -- Invert one's-complement magnitudes before packing negative values. This
  -- avoids constructing an extra 2**(8*length), even at the limb limit.
  P.method_tables.int.to_bytes = function(obj, args, kw)
    local values = bind_slots(args, kw, 2, {length=1, byteorder=2, signed=3})
    local size = values[1] == nil and 1 or P.index(values[1])
    local little, signed = options(values, "to_bytes")
    if size < 0 then fail("ValueError", "length argument must be non-negative") end
    if size > P.MAX_OUTPUT_BYTES then fail("MemoryError") end
    local value = P.integer(obj)
    if size == 0 and value == 0 then return P.bytes("") end
    local negative = I.negative(value)
    if negative then
      if not signed then fail("OverflowError", "can't convert negative int to unsigned") end
      value = I.sub(-1, value)
    end
    if I.bit_length(value) > size * 8 - (signed and 1 or 0) then fail("OverflowError", "int too big to convert") end
    local digits = I.digits(value, 16)
    if #digits % 2 == 1 then digits = "0" .. digits end
    local raw = digits:gsub("..", unhex)
    raw = string.rep("\0", size - #raw) .. raw
    if negative then raw = raw:gsub(".", inverted) end
    if little then raw = raw:reverse() end
    return P.bytes(raw)
  end

  local function from_bytes(cls, args, kw)
    local values = bind_slots(args, kw, 2, {bytes=1, byteorder=2, signed=3})
    local little, signed = options(values, "from_bytes")
    local source = values[1]
    if source == nil then fail("TypeError", "from_bytes() missing required argument 'bytes' (pos 1)") end
    source = P.bytes_hook(source) or source
    if type(P.payload(source)) == "string" then fail("TypeError", "cannot convert 'str' object to bytes") end
    local raw = P.collect_bytes(source)
    if little then raw = raw:reverse() end
    local negative = signed and #raw ~= 0 and raw:byte() >= 128
    if negative then raw = raw:gsub(".", inverted) end
    local digits = raw:gsub("^%z+", ""):gsub(".", hex)
    local value = I.parse(digits, 16, false)
    if negative then value = I.sub(-1, value) end
    if cls == B.int then return value end
    return P.call(cls, {value}, {})
  end

  function P.install_byte_conversions()
    local function class_method(fn) return P.call(B.classmethod, {P.native(fn)}, {}) end
    B.bytes.namespace.fromhex = class_method(fromhex)
    B.bytearray.namespace.fromhex = class_method(fromhex)
    B.int.namespace.from_bytes = class_method(function(args, kw)
      return from_bytes(args[1], table.move(args, 2, #args, 1, {}), kw)
    end)
  end
end

return M

-- SPDX-License-Identifier: MIT
-- Binary storage is an opaque Lua string behind a Python object. Replacing
-- bytearray storage preserves its identity and snapshots taken by bytes().
local codecs = R.need("python/codecs")
local M = {}

local escapes = {["\t"]="\\t", ["\n"]="\\n", ["\r"]="\\r", ["\\"]="\\\\"}
local function quote(raw, mutable)
  local mark = raw:find("'", 1, true) and not raw:find('"', 1, true) and '"' or "'"
  -- CPython 3.13 escapes apostrophes in bytearray repr even with double quotes.
  local special = mutable and "'" or mark
  local escaped = raw:gsub("[\\" .. special .. "%z\1-\31\127-\255]", function(c)
    if c == special then return "\\" .. special end
    return escapes[c] or string.format("\\x%02x", c:byte())
  end)
  return "b" .. mark .. escaped .. mark
end

function M.install(P)
  local kind, fail, B, N = P.kind, P.fail, P.builtins, P.none
  local codec = codecs.new(P)
  P.codec = codec
  local methods, mutable = {}, {}
  P.method_tables.bytes, P.method_tables.bytearray = methods, mutable

  local literals = {}
  function P.bytes_literal(raw)
    if not literals[raw] then literals[raw] = {tag="bytes", raw=raw} end
    return literals[raw]
  end
  function P.bytes(raw)
    if #raw <= 1 then return P.bytes_literal(raw) end
    return {tag="bytes", raw=raw}
  end
  function P.bytearray(raw) return {tag="bytearray", raw=raw} end
  function P.byte_kind(tag) return tag == "bytes" or tag == "bytearray" end
  function P.is_memoryview(obj) return kind(obj) == "instance" and obj.cls == B.memoryview end
  local function buffer(obj, exception)
    if P.pickle_buffer and kind(obj) == "instance" and obj.cls == P.pickle_buffer then obj = obj.view end
    if P.is_memoryview(obj) then return P.view_bytes(obj, exception or "BufferError") end
    local data = P.payload(obj)
    if not P.byte_kind(kind(data)) then fail("TypeError", "a bytes-like object is required, not '" .. P.type_name(obj) .. "'") end
    return data.raw
  end
  P.buffer = buffer

  function P.bytes_repr(v, name)
    local text = quote(v.raw, v.tag == "bytearray")
    if v.tag == "bytes" then return text end
    return (name or "bytearray") .. "(" .. text .. ")"
  end
  local function byte(value, one)
    local n = P.clip_index(P.wide_index(value))
    if n < 0 or n > 255 then fail("ValueError", (one or "byte") .. " must be in range(0, 256)") end
    return string.char(n)
  end
  function P.byte_needle(value)
    if P.byte_kind(kind(P.payload(value))) or P.is_memoryview(value) then return buffer(value) end
    if math.type(value) ~= "integer" and type(value) ~= "boolean" and not P.ints.isint(P.payload(value)) and not P.special_raw(value, "__index__") then
      fail("TypeError", "a bytes-like object is required, not '" .. P.type_name(value) .. "'")
    end
    return byte(value)
  end
  local function collect(source, one)
    if P.pickle_buffer and kind(source) == "instance" and source.cls == P.pickle_buffer then return buffer(source) end
    if P.is_memoryview(source) then return P.view_bytes(source) end
    if P.byte_kind(kind(P.payload(source))) then return buffer(source) end
    P.check_materialize(source)
    local parts = {}
    for value in P.iter(source) do parts[#parts + 1] = byte(value, one) end
    return table.concat(parts)
  end
  P.collect_bytes = collect

  local bind_slots = P.bind_slots
  P.byte_args = bind_slots
  local function from_hook(source)
    local hook = P.special(source, "__bytes__")
    if hook == nil then return nil end
    local result = P.call(hook, {}, {})
    if kind(P.payload(result)) ~= "bytes" then fail("TypeError", "__bytes__ returned non-bytes") end
    return result
  end
  P.bytes_hook = from_hook
  local function construct(tag, args, kw)
    local values = bind_slots(args, kw, 3, {source=1, encoding=2, errors=3})
    local source, encoding, errors = values[1], values[2], values[3]
    local value = P.payload(source)
    if encoding ~= nil or errors ~= nil then
      if type(value) ~= "string" or encoding == nil then
        fail("TypeError",
          type(value) ~= "string" and "encoding without a string argument" or "string argument without an encoding")
      end
      return P[tag](codec.encode(value, encoding, errors))
    end
    if source == nil then return P[tag]("") end
    if tag == "bytes" then
      if kind(source) == "bytes" then return source end
      local result = from_hook(source)
      if result ~= nil then return result end
    end
    if P.ints.isint(value) or type(value) == "boolean" or P.special_raw(source, "__index__") ~= nil then
      local size = P.index(source)
      if size < 0 then fail("ValueError", "negative count") end
      if size > P.MAX_OUTPUT_BYTES then fail("MemoryError") end
      return P[tag](string.rep("\0", size))
    end
    if type(value) == "string" then fail("TypeError", "string argument without an encoding") end
    if not P.iterable(source) and not (P.pickle_buffer and P.isinstance(source, P.pickle_buffer)) then
      fail("TypeError", "cannot convert '" .. P.type_name(source) .. "' object to " .. tag)
    end
    return P[tag](collect(source, tag == "bytes" and "bytes" or nil))
  end
  B.bytes = P.native(function(args, kw) return construct("bytes", args, kw) end)
  B.bytearray = P.native(function(args, kw) return construct("bytearray", args, kw) end)
  function P.require_resizable(obj)
    if not obj.exports or not next(obj.exports) then return end
    -- A temporary view can die between statements. Only collect on an
    -- apparent resize conflict, then distinguish dead keys from live exports.
    collectgarbage("collect")
    if next(obj.exports) then
      fail("BufferError", "Existing exports of data: object cannot be re-sized")
    end
  end
  local function update(obj, raw)
    if #raw ~= #obj.raw then P.require_resizable(obj) end
    obj.raw = raw
  end
  mutable.__init__ = function(obj, args, kw)
    update(obj, "")
    update(obj, construct("bytearray", args, kw).raw)
    return N
  end
  B.str = P.native(function(args, kw)
    local values = bind_slots(args, kw, 3, {object=1, encoding=2, errors=3})
    local obj = values[1]
    if values[2] ~= nil or values[3] ~= nil then
      return codec.decode(obj == nil and "" or buffer(obj, "TypeError"), values[2], values[3])
    end
    if obj == nil then return "" end
    return P.str_object(obj)
  end)
  P.method_tables.string.encode = function(text, args, kw)
    local values = bind_slots(args, kw, 2, {encoding=1, errors=2})
    return P.bytes(codec.encode(text, codec.controls("encode", values[1], values[2])))
  end
  methods.decode = function(obj, args, kw)
    local values = bind_slots(args, kw, 2, {encoding=1, errors=2})
    return codec.decode(obj.raw, codec.controls("decode", values[1], values[2]))
  end

  -- Slice bounds can invoke Python. Both conversion of the replacement and
  -- bounds normalization must finish before modifying the object.
  function P.replace_bytes(obj, key, value)
    if kind(key) ~= "slice" then
      local index = P.wide_index(key)
      if type(index) == "table" then fail("IndexError", "cannot fit 'int' into an index-sized integer") end
      local replacement = value == nil and "" or byte(value)
      local pos = P.position(obj, index, "bytearray index out of range")
      update(obj, obj.raw:sub(1, pos - 1) .. replacement .. obj.raw:sub(pos + 1))
      return
    end
    local start, stop, step = P.unpack_slice(key)
    if type(P.payload(value)) == "string" then
      fail("TypeError", "can assign only bytes, buffers, or iterables of ints in range(0, 256)")
    end
    local replacement = value == nil and "" or collect(value)
    local raw = obj.raw
    local lo, hi = P.slice_bounds(#raw, start, stop, step)
    step = P.clip_index(step)
    if step == 1 then
      update(obj, raw:sub(1, lo) .. replacement .. raw:sub(math.max(lo, hi) + 1))
      return
    end
    local positions, size = {}, 0
    for i = lo, hi - (step > 0 and 1 or -1), step do
      size = size + 1
      positions[i + 1] = replacement:sub(size, size)
    end
    if #replacement ~= 0 and size ~= #replacement then
      fail("ValueError", "attempt to assign bytes of size " .. #replacement .. " to extended slice of size " .. size)
    end
    local result = {}
    for i = 1, #raw do result[i] = positions[i] or raw:sub(i, i) end
    update(obj, table.concat(result))
  end

  local fixed = P.fixed_method
  mutable.append = fixed(1, 1, function(obj, value)
    local part = byte(value)
    update(obj, obj.raw .. part)
    return N
  end)
  mutable.extend = fixed(1, 1, function(obj, source)
    local part = P.is_memoryview(source) and buffer(source, "TypeError") or collect(source)
    update(obj, obj.raw .. part)
    return N
  end)
  mutable.insert = fixed(2, 2, function(obj, index, value)
    local pos, part = P.index(index), byte(value)
    if pos < 0 then pos = math.max(0, #obj.raw + pos) end
    pos = math.min(pos, #obj.raw)
    update(obj, obj.raw:sub(1, pos) .. part .. obj.raw:sub(pos + 1))
    return N
  end)
  mutable.pop = fixed(0, 1, function(obj, index)
    local pos = P.position(obj, index == nil and -1 or P.index(index), #obj.raw == 0 and "pop from empty bytearray" or "pop index out of range")
    local value = obj.raw:byte(pos)
    update(obj, obj.raw:sub(1, pos - 1) .. obj.raw:sub(pos + 1))
    return value
  end)
  mutable.remove = fixed(1, 1, function(obj, value)
    local part = byte(value)
    local pos = obj.raw:find(part, 1, true)
    if not pos then fail("ValueError", "value not found in bytearray") end
    update(obj, obj.raw:sub(1, pos - 1) .. obj.raw:sub(pos + 1))
    return N
  end)
  mutable.reverse = fixed(0, 0, function(obj)
    obj.raw = obj.raw:reverse()
    return N
  end)
  mutable.clear = fixed(0, 0, function(obj)
    update(obj, "")
    return N
  end)
  mutable.copy = fixed(0, 0, function(obj) return P.bytearray(obj.raw) end)
  mutable.__setitem__ = fixed(2, 2, function(obj, key, value)
    P.replace_bytes(obj, key, value)
    return N
  end)
  mutable.__delitem__ = fixed(1, 1, function(obj, key)
    P.replace_bytes(obj, key, nil)
    return N
  end)

  function P.install_bytes(promote, simple, unwrap, sequence)
    for name, body in pairs(methods) do mutable[name] = body end
    methods.__bytes__ = fixed(0, 0, function(obj) return obj end)
    local bytes = promote("bytes", "bytes")
    local array = promote("bytearray", "bytearray", function() return P.bytearray("") end)
    bytes.namespace.maketrans = P.call(P.builtins.staticmethod, {P.native(P.byte_maketrans)}, {})
    array.namespace.maketrans = P.call(P.builtins.staticmethod, {P.native(P.byte_maketrans)}, {})
    sequence(bytes)
    sequence(array)
    simple(bytes,"__str__",0,P.repr)
    array.namespace.__str__=P.native_method(function(a,k)
      if #a~=1 or #k~=0 then P.bad_call(a, k, 1, 1) end
      local raw=unwrap(array,a[1])
      return P.bytes_repr(raw,P.typeof(a[1]).name)
    end)
    simple(bytes, "__mod__", 1, P.byte_format)
    simple(array, "__mod__", 1, P.byte_format)
    simple(bytes, "__hash__", 0, function(obj) return P.call(B.hash, {obj}, {}) end)
    array.namespace.__hash__ = N
    for op, key in pairs({Add="__iadd__", Mult="__imul__"}) do
      array.namespace[key] = P.native_method(function(args, kw)
        if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
        local obj = unwrap(array, args[1])
        P.inplace(op, obj, args[2])
        return args[1]
      end)
    end
  end
end

return M

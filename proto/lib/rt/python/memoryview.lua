-- SPDX-License-Identifier: MIT
-- A memoryview retains the original exporter and describes
-- positions in its current byte storage. Slicing never copies the exporter.
local M = {}

function M.install(P)
  local bind_slots = P.bind_slots
  local B, N, kind, fail = P.builtins, P.none, P.kind, P.fail
  local ns = {}
  local View = P.class("memoryview", {B.object}, ns)
  B.memoryview, View.layout = View, View
  local function check(view)
    if not view.data then fail("ValueError", "operation forbidden on released memoryview object") end
    return view
  end
  -- Each view consists of possibly strided rows. The tail dimensions
  -- remain densely packed because only the leading axis can be sliced.
  local formats = {b="b", B="B", c="c1", ["?"]="B", h="h", H="H", i="i", I="I",
    l="l", L="L", q="i8", Q="I8", n="j", N="J", P="J", e="H", f="f", d="d"}
  local function byte(code) return code == "B" or code == "b" or code == "c" end
  local function contiguous(view)
    if view.stride == view.row then return true end
    if #view.shape == 1 and view.size == 0 then return false end
    return view.size <= 1
  end
  local function fortran(view)
    if not contiguous(view) then return false end
    if view.nbytes == 0 then return true end
    local used = 0
    for _, n in ipairs(view.shape) do
      if n > 1 then used = used + 1 end
    end
    return used < 2
  end

  local function unpack_f16(u)
    local sign = (u >> 15) ~= 0
    local exp = (u >> 10) & 0x1f
    local frac = u & 0x3ff
    local val
    if exp == 0 then
      val = frac == 0 and 0.0 or frac * (2.0 ^ -24)
    elseif exp == 31 then
      val = frac == 0 and math.huge or math.abs(0.0 / 0.0)
    else
      val = (1.0 + frac / 1024.0) * (2.0 ^ (exp - 15))
    end
    return sign and -val or val
  end

  local function pack_f16(x)
    local bits = string.unpack("I8", string.pack("d", x))
    local sign = ((bits >> 63) & 1) << 15
    if x ~= x then return sign | 0x7e00 end
    local ax = math.abs(x)
    if ax == math.huge then return sign | 0x7c00 end
    if ax == 0 then return sign end
    if ax >= 65520.0 then fail("ValueError", "float too large to pack with e format") end
    local exp_bits = (bits >> 52) & 0x7ff
    local frac = bits & 0xfffffffffffff
    local exp = exp_bits - 1023
    if exp < -14 then
      if exp < -25 then return sign end
      local shift = 28 - exp
      local full = (1 << 52) | frac
      local hfrac = full >> shift
      local rem = full & ((1 << shift) - 1)
      local half = 1 << (shift - 1)
      if rem > half or (rem == half and (hfrac & 1) == 1) then hfrac = hfrac + 1 end
      if hfrac >= 1024 then return sign | (1 << 10) end
      return sign | hfrac
    end
    local hfrac = frac >> 42
    local rem = frac & ((1 << 42) - 1)
    local half = 1 << 41
    if rem > half or (rem == half and (hfrac & 1) == 1) then hfrac = hfrac + 1 end
    if hfrac >= 1024 then hfrac, exp = 0, exp + 1 end
    if exp > 15 then fail("ValueError", "float too large to pack with e format") end
    return sign | ((exp + 15) << 10) | hfrac
  end

  P.pack_f16, P.unpack_f16 = pack_f16, unpack_f16

  -- A derived view has its own export. Explicit release removes it immediately.
  -- Weak keys let Lua reclaim unreachable views without retaining the exporter
  -- solely through a global registry, including cycles involving subclasses.
  local function make(owner, offset, stride, size, format, readonly, dimensions)
    local view = P.instance(View)
    local data = P.payload(owner)
    view.owner, view.data = owner, data
    view.offset, view.size = offset, size
    view.shape = dimensions or {size}
    view.strides = {}
    view.format, view.code, view.readonly = format, format:sub(-1), readonly
    view.width = view.code == "w" and 4 or string.packsize(formats[view.code])
    local step = view.width
    for i = #view.shape, 2, -1 do
      view.strides[i] = step
      step = step * view.shape[i]
    end
    view.row, view.stride, view.nbytes = step, stride or step, step * size
    if #view.shape > 0 then view.strides[1] = view.stride end
    if data.tag == "bytearray" then
      if not data.exports then data.exports = setmetatable({}, {__mode="k"}) end
      data.exports[view] = true
    end
    return view
  end
  local function release(view)
    local data = view.data
    if data and data.exports then data.exports[view] = nil end
    view.owner, view.data = nil, nil
    return N
  end
  local function copy(view, readonly)
    check(view)
    return make(view.owner, view.offset, view.stride, view.size, view.format, readonly or view.readonly, view.shape)
  end

  View.constructor = P.native(function(args, kw)
    local source = bind_slots(args, kw, 1, {object=1})[1]
    if source == nil then P.missing_arguments({}, {"object"}, 1) end
    if P.pickle_buffer and kind(source) == "instance" and source.cls == P.pickle_buffer then source = source.view end
    if P.is_memoryview(source) then return copy(source) end
    local data = P.payload(source)
    if not P.byte_kind(kind(data)) then fail("TypeError", "memoryview: a bytes-like object is required, not '" .. P.type_name(source) .. "'") end
    if data.array_format then return make(source, 1, nil, #data.raw // data.width, data.array_format, false) end
    return make(source, 1, 1, #data.raw, "B", data.tag == "bytes")
  end)
  ns.__new__ = P.native(function(args, kw)
    if args[1] ~= View then fail("TypeError", P.bad_allocation("memoryview", args[1])) end
    return P.call(View.constructor, table.move(args, 2, #args, 1, {}), kw)
  end)
  ns.__init_subclass__ = P.native(function() fail("TypeError", "memoryview is not an acceptable base type") end)

  local function method(name, body)
    ns[name] = P.native_method(function(args, kw)
      if not P.is_memoryview(args[1]) then
        fail("TypeError", P.wrong_receiver(name, "memoryview", args[1]))
      end
      return body(args[1], table.move(args, 2, #args, 1, {}), kw)
    end)
  end
  local function register_fixed(name, arity, body)
    method(name, P.fixed_method(arity, arity, body))
  end
  local function attribute(name, body)
    local getter = P.native(function(args)
      if not P.is_memoryview(args[1]) then
        fail("TypeError", P.wrong_receiver(name, "memoryview", args[1]))
      end
      return body(check(args[1]))
    end)
    ns[name] = P.call(B.property, {getter}, {})
  end
  local function read_only(_, name)
    fail("AttributeError", "'memoryview' object has no attribute " .. P.repr(name)
      .. " and no __dict__ for setting new attributes")
  end
  register_fixed("__setattr__", 2, read_only)
  register_fixed("__delattr__", 1, read_only)
  register_fixed("release", 0, release)
  register_fixed("__enter__", 0, check)
  register_fixed("__exit__", 3, release)
  register_fixed("toreadonly", 0, function(view) return copy(view, true) end)
  register_fixed("__repr__", 0, function(view)
    local prefix = view.data and "<memory at " or "<released memory at "
    return prefix .. string.format("0x%x>", P.object_id(view))
  end)
  register_fixed("__len__", 0, function(view)
    if #check(view).shape == 0 then fail("TypeError", "0-dim memory has no length") end
    return view.size
  end)
  attribute("obj", function(view) return view.owner end)
  attribute("nbytes", function(view) return view.nbytes end)
  attribute("itemsize", function(view) return view.width end)
  attribute("ndim", function(view) return #view.shape end)
  attribute("shape", function(view) return P.tuple(view.shape) end)
  attribute("strides", function(view) return P.tuple(view.strides) end)
  attribute("suboffsets", function() return P.tuple({}) end)
  attribute("format", function(view) return view.format end)
  attribute("readonly", function(view) return view.readonly end)
  attribute("contiguous", contiguous)
  attribute("c_contiguous", contiguous)
  attribute("f_contiguous", fortran)

  -- Consumers of a contiguous buffer can request the appropriate Python
  -- exception. Copying operations also accept strided views.
  function P.view_bytes(view, exception)
    if exception == "TypeError" and not view.data then
      fail("TypeError", "operation forbidden on released memoryview object")
    end
    local raw = check(view).data.raw
    if exception and not contiguous(view) then fail(exception, "memoryview: underlying buffer is not C-contiguous") end
    -- A zero-length range has no valid byte address. Lua interprets
    -- a negative string.sub endpoint relative to the end of the string.
    if view.nbytes == 0 then return "" end
    if contiguous(view) then return raw:sub(view.offset, view.offset + view.nbytes - 1) end
    local out, pos = {}, view.offset
    for i = 1, view.size do
      out[i] = raw:sub(pos, pos + view.row - 1)
      pos = pos + view.stride
    end
    return table.concat(out)
  end
  method("tobytes", function(view, args, kw)
    local order = bind_slots(args, kw, 1, {order=1})[1]
    if order ~= nil and order ~= N then
      if type(order) ~= "string" then
        fail("TypeError", P.must_be("tobytes() argument 'order'", "str or None", order))
      end
      if order ~= "C" and order ~= "F" and order ~= "A" then
        fail("ValueError", "order must be 'C', 'F' or 'A'")
      end
    end
    if order == "F" and #check(view).shape > 1 then
      local parts, raw = {}, view.data.raw
      local function visit(axis, pos)
        if axis == 0 then
          parts[#parts+1] = raw:sub(pos, pos + view.width - 1)
          return
        end
        for i = 1, view.shape[axis] do
          visit(axis - 1, pos)
          pos = pos + view.strides[axis]
        end
      end
      if view.nbytes > 0 then visit(#view.shape, view.offset) end
      return P.bytes(table.concat(parts))
    end
    return P.bytes(P.view_bytes(view))
  end)
  method("hex", function(view, args, kw)
    return P.method_tables.bytes.hex(P.bytes(P.view_bytes(view)), args, kw)
  end)
  method("cast", function(view, args, kw)
    local params = bind_slots(args, kw, 2, {format=1, shape=2})
    local format, shape = P.payload(params[1]), P.payload(params[2])
    if not contiguous(check(view)) then fail("TypeError", "casts are restricted to C-contiguous views") end
    if type(format) ~= "string" then
      fail("TypeError",
        format == nil and "cast() missing required argument 'format' (pos 1)" or P.must_be("cast() argument 'format'", "str", format))
    end
    local code = format:match("^@?([a-zA-Z?])$")
    if not formats[code] then fail("ValueError", "expected a native single character format") end
    if not byte(view.code) and not byte(code) then fail("TypeError", "cannot cast between two non-byte formats") end
    local width = string.packsize(formats[code])
    if view.nbytes % width ~= 0 then fail("TypeError", "length is not a multiple of itemsize") end
    local count = view.nbytes // width
    local dims = {count}
    if count == 0 and (shape ~= nil or #view.shape ~= 1) then
      fail("TypeError", "memoryview: cannot cast view with zeros in shape or strides")
    end
    if shape ~= nil then
      if kind(shape) ~= "list" and kind(shape) ~= "tuple" then
        fail("TypeError", "shape must be a list or a tuple")
      end
      if shape.n > 64 then fail("ValueError", "too many dimensions") end
      if #view.shape ~= 1 and shape.n ~= 1 then
        fail("TypeError", "memoryview: cast must be 1D -> ND or ND -> 1D")
      end
      dims = {}
      -- Divide to validate before multiplying dimensions or constructing
      -- strides. This also rejects products that would overflow a Lua int.
      local remaining = count
      for i = 1, shape.n do
        local value = P.payload(shape.data[i])
        if not P.ints.isint(value) and type(value) ~= "boolean" then
          fail("TypeError", "memoryview.cast(): elements of shape must be integers")
        end
        local dim = P.index(value)
        if dim <= 0 then fail("ValueError", "memoryview.cast(): elements of shape must be integers > 0") end
        if remaining % dim ~= 0 then fail("TypeError", "shape does not match buffer size") end
        remaining, dims[i] = remaining // dim, dim
      end
      if remaining ~= 1 then fail("TypeError", "shape does not match buffer size") end
    end
    return make(check(view).owner, view.offset, nil, dims[1] or 1, format, view.readonly, dims)
  end)

  local function read_at(view, pos)
    local code, raw = view.code, check(view).data.raw
    if code == "w" then fail("NotImplementedError", "memoryview: format w not supported") end
    if code == "B" then return raw:byte(pos) end
    if code == "c" then return P.bytes(raw:sub(pos, pos)) end
    if code == "?" then return raw:byte(pos) ~= 0 end
    local n = string.unpack(formats[code], raw, pos)
    if code == "e" then n = unpack_f16(n) end
    if n ~= n then return P.read_float(n) end
    if n < 0 and code:match("^[QLNP]$") then return P.ints.add(P.ints.shift(1, 64, true), n) end
    return n
  end
  local function item(view, index)
    return read_at(view, view.offset + index * view.stride)
  end
  local iterator_type = {tag="type", name="memory_iterator"}
  register_fixed("__iter__", 0, function(view)
    if #check(view).shape == 0 then fail("TypeError", "invalid indexing of 0-dim memory") end
    if #view.shape > 1 then fail("NotImplementedError", "multi-dimensional sub-views are not implemented") end
    local pos = 0
    local it = P.iterator(function()
      if not view then return nil end
      if pos >= check(view).size then
        view = nil
        return nil
      end
      pos = pos + 1
      return item(view, pos - 1)
    end)
    it.cls = iterator_type
    return it
  end)
  register_fixed("tolist", 0, function(view)
    local function collect(axis, pos)
      if axis > #view.shape then return read_at(view, pos) end
      local values = {}
      for i = 1, view.shape[axis] do
        values[i] = collect(axis + 1, pos)
        pos = pos + view.strides[axis]
      end
      return P.list(values)
    end
    return collect(1, check(view).offset)
  end)

  local function slice(view, key)
    local start, stop, step = P.slice_bounds(view.size, P.unpack_slice(key))
    check(view)
    step = math.max(-math.maxinteger, P.clip_index(step))
    local size = 0
    if step > 0 and stop > start then size = (stop - start - 1) // step + 1 end
    if step < 0 and stop < start then size = (start - stop - 1) // -step + 1 end
    local offset = size == 0 and view.offset or view.offset + start * view.stride
    return offset, view.stride * step, size
  end
  local function indexable(value)
    return P.ints.isint(P.payload(value)) or type(value) == "boolean" or P.special_raw(value, "__index__") ~= nil
  end
  local function position(view, key)
    local dims = #view.shape
    if kind(P.payload(key)) == "tuple" then key = P.payload(key) end
    if dims == 0 then
      if kind(key) == "ellipsis" or (kind(key) == "tuple" and key.n == 0) then return view.offset end
      fail("TypeError", "invalid indexing of 0-dim memory")
    end
    if kind(key) ~= "tuple" then
      if not indexable(key) then fail("TypeError", "memoryview: invalid slice key") end
      if dims > 1 then fail("NotImplementedError", "multi-dimensional sub-views are not implemented") end
      return view.offset + (P.position(view, key, "index out of bounds on dimension 1") - 1) * view.stride
    end
    local slices = 0
    for _, index in ipairs(key.data) do
      if kind(index) == "slice" then slices = slices + 1
      elseif not indexable(index) then fail("TypeError", "memoryview: invalid slice key") end
    end
    if slices > 0 and slices ~= key.n then fail("TypeError", "memoryview: invalid slice key") end
    if slices > 0 or key.n < dims then
      fail("NotImplementedError",
        slices > 0 and "multi-dimensional slicing is not implemented" or "sub-views are not implemented")
    end
    if key.n > dims then
      fail("TypeError", "cannot index " .. dims .. "-dimension view with " .. key.n .. "-element tuple")
    end
    local pos = view.offset
    for i, index in ipairs(key.data) do
      local k, n = P.clip_index(P.wide_index(index)), view.shape[i]
      if k < 0 then k = k + n end
      if k < 0 or k >= n then fail("IndexError", "index out of bounds on dimension " .. i) end
      pos = pos + k * view.strides[i]
    end
    return pos
  end
  register_fixed("__getitem__", 1, function(view, key)
    check(view)
    if #view.shape == 0 and kind(key) == "ellipsis" then return view end
    if #view.shape > 0 and kind(key) == "slice" then
      local offset, stride, size = slice(view, key)
      local dims = {table.unpack(view.shape)}
      dims[1] = size
      return make(view.owner, offset, stride, size, view.format, view.readonly, dims)
    end
    return read_at(view, position(view, key))
  end)

  local function pack(view, value)
    local code = view.code
    if code == "c" then
      local data = P.payload(value)
      if kind(data) ~= "bytes" then fail("TypeError", "memoryview: invalid type for format 'c'") end
      if #data.raw ~= 1 then fail("ValueError", "invalid value for memoryview format") end
      return data.raw
    end
    if code == "w" then fail("NotImplementedError", "memoryview: format w not supported") end
    if code == "?" then return P.truth(value) and "\1" or "\0" end
    if code == "d" or code == "f" or code == "e" then
      if math.type(value) ~= "float" and not indexable(value)
        and P.special_raw(value, "__float__") == nil then fail("TypeError", "memoryview: invalid type for format '" .. code .. "'") end
      local x = P.call(B.float, {value}, {})
      if code == "e" then return string.pack("H", pack_f16(x)) end
      return string.pack(formats[code], P.write_float(x))
    end
    local n, I = P.wide_index(value), P.ints
    local signed = code:match("^%l$") ~= nil
    local limit = I.shift(1, 8 * view.width - (signed and 1 or 0), true)
    local low = signed and I.sub(0, limit) or 0
    if I.cmp(n, low) < 0 or I.cmp(n, limit) >= 0 then fail("ValueError", "invalid value for memoryview format") end
    if type(n) == "table" then n = I.sub(n, limit) end
    return string.pack(formats[code], n)
  end
  register_fixed("__delitem__", 1, function(view)
    check(view)
    fail("TypeError", "cannot delete memory")
  end)
  register_fixed("__setitem__", 2, function(view, key, value)
    if check(view).readonly then fail("TypeError", "cannot modify read-only memory") end
    local offset, stride, size, bytes
    if kind(key) == "slice" and #view.shape > 0 then
      if #view.shape ~= 1 then
        fail("NotImplementedError", "memoryview slice assignments are currently restricted to ndim = 1")
      end
      offset, stride, size = slice(view, key)
      local code = "B"
      if P.is_memoryview(value) then
        if #check(value).shape ~= 1 then
          fail("ValueError", "memoryview assignment: lvalue and rvalue have different structures")
        end
        bytes, code = P.view_bytes(value), value.code
      else
        bytes = P.buffer(value)
        code = P.payload(value).array_format or code
      end
      if size * view.width ~= #bytes or code ~= view.code then fail("ValueError", "memoryview assignment: different structures") end
    else
      offset = position(view, key)
      stride, size, bytes = view.width, 1, pack(view, value)
    end
    -- Read all source bytes before updating overlapping views. Recheck release
    -- after __index__ or __bool__, which can invalidate the destination.
    local data = check(view).data
    local raw = data.raw
    if size == 0 then return N end
    if stride == view.width then
      data.raw = raw:sub(1, offset - 1) .. bytes .. raw:sub(offset + #bytes)
    else
      local out = {}
      for i = 1, #raw do out[i] = raw:sub(i, i) end
      for i = 1, size do
        for j = 0, view.width - 1 do
          local k = (i - 1) * view.width + 1 + j
          out[offset+j] = bytes:sub(k, k)
        end
        offset = offset + stride
      end
      data.raw = table.concat(out)
    end
    return N
  end)

  local function equal(view, other)
    -- Live float views compare elementwise even to themselves (NaN).
    if not view.data then return view == other end
    local storage = P.payload(other)
    if kind(storage) == "bytearray" and storage.array_format then
      other = make(other, 1, nil, #storage.raw // storage.width, storage.array_format, false)
    end
    if P.is_memoryview(other) then
      if not other.data or #view.shape ~= #other.shape then return false end
      for i, n in ipairs(view.shape) do
        if other.shape[i] ~= n then return false end
        if n == 0 then return true end
      end
      if view.code == other.code and not view.code:match("[?efd]") then
        return P.view_bytes(view) == P.view_bytes(other)
      end
      for i = 0, view.size - 1 do
        local left, right = view.offset + i * view.stride, other.offset + i * other.stride
        for j = 0, view.row // view.width - 1 do
          if not P.eq(read_at(view, left + j * view.width), read_at(other, right + j * other.width)) then return false end
        end
      end
    else
      local data = P.payload(other)
      if not P.byte_kind(kind(data)) then return P.notimpl end
      if #view.shape ~= 1 or view.size ~= #data.raw then return false end
      if view.code == "B" then return P.view_bytes(view) == data.raw end
      for i = 0, view.size - 1 do
        if not P.eq(item(view, i), data.raw:byte(i + 1)) then return false end
      end
    end
    return true
  end
  register_fixed("__eq__", 1, equal)
  register_fixed("__ne__", 1, function(view, other)
    local result = equal(view, other)
    if result == P.notimpl then return result end
    return not result
  end)
  register_fixed("__hash__", 0, function(view)
    if view.hash then return view.hash end
    if not check(view).readonly or not byte(view.code) then
      fail("ValueError",
        not check(view).readonly and "cannot hash writable memoryview object" or "memoryview: hashing is restricted to formats 'B', 'b' or 'c'")
    end
    P.call(B.hash, {view.owner}, {})
    view.hash = P.call(B.hash, {P.bytes(P.view_bytes(view))}, {})
    return view.hash
  end)
end

return M

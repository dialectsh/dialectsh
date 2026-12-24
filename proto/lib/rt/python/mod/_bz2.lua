-- SPDX-License-Identifier: MIT
-- BZ2Compressor and BZ2Decompressor on the vendored libbzip2 (core/mod_bz2.c, Lua module dbz2), as CPython's _bz2.
local M = {}
function M.init(P,G)
  local H = R.need("python/stdlib")(P)
  local dbz2 = require("dbz2")
  local fail = P.fail
  -- the C side answers an error as nil, exception name, message
  local function checked(out,kind,msg)
    if out == nil then
      if kind == "MemoryError" and msg == "" then fail(kind) end
      fail(kind,msg)
    end
    return out
  end
  local function unpicklable(name)
    return P.native_method(function() fail("TypeError","cannot pickle '_bz2."..name.."' object") end)
  end
  local function property(get)
    return P.call(P.builtins.property,{P.native(function(a)
      if #a ~= 1 then P.bad_call(a, nil, 1, 1) end
      return get(a[1])
    end)},{})
  end

  local cn = {__module__="_bz2"}
  G.BZ2Compressor = P.class("BZ2Compressor",{},cn)
  G.BZ2Compressor.constructor = P.native(function(a,k)
    local v = H.bind(a,k,{"compresslevel"})
    local level = v.compresslevel == nil and 9 or P.index(v.compresslevel)
    if level < 1 or level > 9 then fail("ValueError","compresslevel must be between 1 and 9") end
    local obj = P.instance(G.BZ2Compressor)
    obj.bz = checked(dbz2.compressor(level))
    return obj
  end)
  local function compressor(obj)
    if not obj.bz then obj.bz = checked(dbz2.compressor(9)) end
    return obj.bz
  end
  cn.compress = P.native_method(function(a,k)
    local v = H.bind(a,k,{"self","data"})
    if v.data == nil then P.missing_arguments(v, {"data"}, 1) end
    return P.bytes(checked(compressor(v.self):compress(P.buffer(v.data))))
  end)
  cn.flush = P.native_method(function(a,k)
    local v = H.bind(a,k,{"self"})
    return P.bytes(checked(compressor(v.self):flush()))
  end)
  cn.__reduce_ex__ = unpicklable("BZ2Compressor")
  cn.__reduce__ = cn.__reduce_ex__

  local dn = {__module__="_bz2"}
  G.BZ2Decompressor = P.class("BZ2Decompressor",{},dn)
  G.BZ2Decompressor.constructor = P.native(function(a,k)
    if #a ~= 0 or #k ~= 0 then fail("TypeError","BZ2Decompressor() takes no arguments") end
    local obj = P.instance(G.BZ2Decompressor)
    obj.bz = checked(dbz2.decompressor())
    return obj
  end)
  -- an object made by BZ2Decompressor.__new__ alone gets its stream on first use
  local function decompressor(obj)
    if not obj.bz then obj.bz = checked(dbz2.decompressor()) end
    return obj.bz
  end
  dn.decompress = P.native_method(function(a,k)
    local v = H.bind(a,k,{"self","data","max_length"})
    if v.data == nil then P.missing_arguments(v, {"data"}, 1) end
    local limit = v.max_length == nil and -1 or P.index(v.max_length)
    if limit < 0 then limit = -1 end
    return P.bytes(checked(decompressor(v.self):decompress(P.buffer(v.data),limit)))
  end)
  dn.eof = property(function(obj) return (decompressor(obj):state()) end)
  dn.needs_input = property(function(obj) return select(2,decompressor(obj):state()) end)
  dn.unused_data = property(function(obj) return P.bytes(select(3,decompressor(obj):state())) end)
  dn.__reduce_ex__ = unpicklable("BZ2Decompressor")
  dn.__reduce__ = dn.__reduce_ex__
end
return M

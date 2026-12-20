-- SPDX-License-Identifier: MIT
-- Python imports sys for interpreter state, arguments and standard streams.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}

function M.init(P, G, mapping, context)
  local H=R.need("python/stdlib")(P)
  local B, N = P.builtins, P.none
  P.sys = context.globals
  G.get_int_max_str_digits=P.native(function(a,k)
    checkPositional(P, a, k, 0)
    return P.ints.digit_limit
  end)
  local fn=R.need("python/nativeargs")(P)
  G.set_int_max_str_digits=fn({"maxdigits"},1,function(n)
    n=P.index(n)
    if n>2147483647 or n< -2147483648 then P.fail("OverflowError") end
    if n~=0 and n<640 then P.fail("ValueError","maxdigits must be 0 or larger than 640") end
    P.ints.digit_limit=n
    return N
  end)
  G.audit=P.native(function(a)
    if type(a[1])~="string" then P.fail("TypeError") end
    return N
  end)
  G.modules, G.argv, G.path = P.modules, P.list(P.argv), P.path
  G.warnoptions = P.list({})
  G.platform, G.maxsize = "linux", math.maxinteger
  G.intern = P.native(function(a)
    if type(a[1]) ~= "string" then P.fail("TypeError") end
    return a[1]
  end)
  G.byteorder = string.pack("I2", 1):byte() == 1 and "little" or "big"
  G.version = "3.13.0 (dialectsh)"
  local fields = {major=3, minor=13, micro=0, releaselevel="final", serial=0}
  local info = P.instance(P.class("version_info", {B.tuple}, fields))
  info.storage = P.tuple({3,13,0,"final",0})
  G.version_info = info
  G.float_repr_style = "short"
  G.flags = P.instance(P.class("flags",{},{optimize=0,debug=0,verbose=0,interactive=0,isolated=0,dev_mode=false,utf8_mode=0}))
  local function record(name,keys,values)
    local attrs,i = {},1
    for key in keys:gmatch("%S+") do
      attrs[key] = values[i]
      i = i+1
    end
    local obj = P.instance(P.class(name,{B.tuple},attrs))
    obj.storage = P.tuple(values)
    G[name] = obj
  end
  record("float_info","max max_exp max_10_exp min min_exp min_10_exp dig mant_dig epsilon radix rounds",
    {0x1.fffffffffffffp1023,1024,308,0x1p-1022,-1021,-307,15,53,0x1p-52,2,1})
  record("int_info","bits_per_digit sizeof_digit default_max_str_digits str_digits_check_threshold",{30,4,4300,640})
  record("hash_info","width modulus inf nan imag algorithm hash_bits seed_bits cutoff",
    {64,0x1fffffffffffffff,314159,0,1000003,"siphash13",64,128,0})
  local implementation = P.instance(P.class("implementation", {}, {
    __repr__=P.native_method(function(a)
      local attrs = a[1].attrs
      return "namespace(name="..P.repr(attrs.name)..", version="..P.repr(attrs.version)..")"
    end)
  }))
  implementation.attrs.name = "dialectsh"
  implementation.attrs.version = info
  G.implementation = implementation
  local function define(name, low, high, fn)
    G[name] = P.native(function(a, kw)
      if #kw > 0 or #a < low or #a > high then P.fail("TypeError") end
      return fn(a[1])
    end)
  end
  define("_getframe", 0, 1, function(depth)
    local frame = P.current_frame()
    if depth == nil then depth = 0 end
    depth = P.index(depth)
    while frame and depth > 0 do
      frame = frame.parent or frame.caller
      depth = depth - 1
    end
    if not frame then P.fail("ValueError", "call stack is not deep enough") end
    return frame
  end)
  define("exit", 0, 1, function(code)
    if code == N then code = nil end
    raiseConstructed(P, H, B.SystemExit, code)
  end)
  define("getdefaultencoding", 0, 0, function() return "utf-8" end)
  define("getrecursionlimit", 0, 0, function() return P.recursion_limit end)
  define("setrecursionlimit", 1, 1, function(n) return P.set_limit(P.index(n)) end)
  define("exc_info", 0, 0, function()
    local e = P.active()
    if not e then return P.tuple({N,N,N}) end
    return P.tuple({e.cls,e,P.attr(e,"__traceback__")})
  end)
  R.need("python/streams").install(P)
  G.stdin, G.stdout, G.stderr = P.stdin, P.stdout, P.stderr
  G.__stdin__, G.__stdout__, G.__stderr__ = G.stdin, G.stdout, G.stderr
  P.trace=N
  G.gettrace=P.native(function(a,k)
    checkPositional(P, a, k, 0)
    return P.trace
  end)
  G.settrace=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    P.trace=a[1]
    return N
  end)
end

return M

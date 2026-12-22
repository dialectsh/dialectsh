-- SPDX-License-Identifier: MIT
-- Lazily create MagicMock methods with defaults for Python protocols.
return function(P,G,H,methods,magic,child)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  magic.__getattribute__=nativeMethod(function(a)
    local get=methods[a[2]]
    if get and a[1].deleted[a[2]] then P.fail("AttributeError",a[2]) end
    if get then return get(a[1]) end
    return method(B.object,"__getattribute__",a[1],a[2])
  end)
  local AsyncIterator=H.class("_AsyncIterator",{
    __aiter__=nativeMethod(function(a) return a[1] end),
    __anext__=nativeMethod(function(a)
      return P.native_coroutine(function()
        local value=a[1].nextItem()
        if value==nil then P.fail("StopAsyncIteration") end
        return value
      end)
    end)
  })
  local defaults={__len__=0,__bool__=true,__contains__=false,__exit__=false,__aexit__=false}
  defaults.__int__,defaults.__index__,defaults.__float__,defaults.__complex__=1,1,1.0,P.complex(0,1)
  for _,op in ipairs({"__eq__","__ne__","__lt__","__le__","__gt__","__ge__"}) do
    defaults[op]=P.notimpl
  end
  local keys={
    "__round__","__divmod__","__rdivmod__","__trunc__","__ceil__","__floor__","__fspath__",
    "__str__","__hash__","__eq__","__ne__","__lt__","__le__","__gt__","__ge__",
    "__int__","__index__","__float__","__complex__","__abs__","__neg__","__pos__","__invert__",
    "__len__","__bool__","__contains__","__iter__","__next__","__enter__","__exit__","__getitem__","__setitem__","__delitem__",
    "__aiter__","__anext__","__aenter__","__aexit__"
  }
  local operators="add sub mul matmul truediv floordiv mod pow lshift rshift and xor or"
  for op in operators:gmatch("%S+") do
    for _,prefix in ipairs({"","r","i"}) do table.insert(keys,"__"..prefix..op.."__") end
  end
  for _,key in ipairs(keys) do
    methods[key]=function(s)
      if s.mock_base and s.cls.namespace[key]~=nil then
        return method(B.object,"__getattribute__",s,key)
      end
      local fn=P.read_attribute(s,key)
      if fn==nil then
        fn=child(s,key)
        local value=defaults[key]
        if key=="__str__" then value=P.repr(s)
        elseif key=="__hash__" then value=method(B.object,"__hash__",s)
        elseif key=="__fspath__" then value=s.cls.name.."/"..s.label.."/"..call(B.id,s) end
        if value~=nil then
          fn.magic_default=value
          P.setattr(fn,"return_value",value)
        end
        if key=="__iter__" or key=="__aiter__" then P.setattr(fn,"return_value",P.list({})) end
      end
      return fn
    end
    magic[key]=nativeMethod(function(a,k)
      if a[1].deleted[key] then P.fail("TypeError","unsupported mock operation "..key) end
      if a[1].allowed and not a[1].allowed[key] then
        if key=="__str__" then return P.repr(a[1]) end
        if key=="__hash__" then return method(B.object,"__hash__",a[1]) end
        if defaults[key]==P.notimpl then return P.notimpl end
        if key=="__bool__" then
          if not a[1].allowed.__len__ then return true end
          return call(B.len,a[1])~=0
        end
        P.fail("TypeError","unsupported mock operation "..key)
      end
      local value=P.call(methods[key](a[1]),{table.unpack(a,2)},k)
      if key=="__iter__" then return call(B.iter,value) end
      if key=="__aiter__" then
        local iterator=P.instance(AsyncIterator)
        iterator.nextItem=P.iter(value)
        return iterator
      end
      return value
    end)
  end
end

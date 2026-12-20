-- SPDX-License-Identifier: MIT
-- Python imports collections.abc for the abstract base classes of collections and iterators.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local meta = P.attr(H.call(B.__import__,"abc"),"ABCMeta")
  local collections = H.call(B.__import__,"collections")
  local function defineClass(name,bases,methods)
    local cls = P.class(name,bases or {},{__module__="collections.abc"},nil,meta)
    G[name] = cls
    cls.generic = true
    if methods then
      cls.protocol = function(candidate)
        for key in methods:gmatch("%S+") do
          local found
          for _,base in ipairs(candidate.mro) do
            found = base.namespace[key]
            if found ~= nil then break end
          end
          if found == nil or found == N then return false end
        end
        return true
      end
    end
    return cls
  end
  defineClass("Hashable",{},"__hash__")
  defineClass("Callable",{},"__call__")
  G.Callable.callable_alias=true
  defineClass("Iterable",{},"__iter__")
  defineClass("Iterator",{G.Iterable},"__iter__ __next__")
  defineClass("Generator",{G.Iterator},"__iter__ __next__ send throw close")
  defineClass("Reversible",{G.Iterable},"__iter__ __reversed__")
  defineClass("Container",{},"__contains__")
  defineClass("Sized",{},"__len__")
  defineClass("Collection",{G.Sized,G.Iterable,G.Container},"__len__ __iter__ __contains__")
  defineClass("Sequence",{G.Reversible,G.Collection})
  defineClass("MutableSequence",{G.Sequence})
  defineClass("ByteString",{G.Sequence})
  defineClass("Mapping",{G.Collection})
  defineClass("MutableMapping",{G.Mapping})
  R.need("python/mapping_methods")(P,G,H)
  defineClass("Set",{G.Collection})
  defineClass("MutableSet",{G.Set})
  defineClass("MappingView",{G.Sized})
  defineClass("ItemsView",{G.MappingView,G.Set})
  defineClass("KeysView",{G.MappingView,G.Set})
  defineClass("ValuesView",{G.MappingView,G.Collection})
  defineClass("Awaitable",{},"__await__")
  defineClass("Coroutine",{G.Awaitable},"__await__ send throw close")
  defineClass("AsyncIterable",{},"__aiter__")
  defineClass("AsyncIterator",{G.AsyncIterable},"__aiter__ __anext__")
  defineClass("AsyncGenerator",{G.AsyncIterator},"__aiter__ __anext__ asend athrow aclose")
  defineClass("Buffer",{},"__buffer__")
  R.need("python/collection_mixins")(P,G,H)
  G.Callable.instance_protocol = function(obj) return H.call(B.callable,obj) end
  G.Hashable.instance_protocol = function(obj)
    local tag = P.kind(obj)
    return tag == "function" or tag == "native" or tag == "bound" or tag == "none"
      or tag == "iterator" or tag == "generator" or tag == "view" and obj.view == "values"
  end
  local views = {keys=G.KeysView,values=G.ValuesView,items=G.ItemsView}
  for _,view in pairs(views) do
    for _,base in ipairs(view.mro) do
      if base.meta == meta then
        base.instance_protocol = function(obj)
          return P.kind(obj) == "view" and P.issubclass(views[obj.view],base)
        end
      end
    end
  end
  local function register(base,names)
    for name in names:gmatch("%w+") do
      local cls = B[name] or P.attr(collections,name)
      if P.kind(cls) == "class" then H.method(base,"register",cls) end
    end
  end
  local view_type=P.typeof(H.method(P.dict(),"keys"))
  H.method(G.Collection,"register",view_type)
  H.method(G.Reversible,"register",view_type)
  H.method(G.MappingView,"register",view_type)
  register(G.MutableSequence,"list bytearray deque UserList")
  register(G.Sequence,"tuple str bytes range memoryview")
  register(G.ByteString,"bytes bytearray")
  register(G.MutableMapping,"dict UserDict ChainMap")
  register(G.MutableSet,"set")
  register(G.Set,"frozenset")
  register(G.Buffer,"bytes bytearray memoryview")
  register(G.Hashable,"str int tuple bytes float complex range frozenset")
  for _,x in ipairs({P.list({}),P.tuple({}),P.dict(),"",P.setof({}),H.call(B.range,1)}) do
    H.method(G.Iterator,"register",P.typeof(P.iter_object(x)))
  end
  H.method(G.Callable,"register",P.function_type)
  H.method(G.Generator,"register",P.typeof({tag="generator"}))
end
return M

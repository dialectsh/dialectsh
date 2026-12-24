-- SPDX-License-Identifier: MIT
-- Tuple subclasses whose named fields are all visible in the sequence.
return function(P,module,name,fields)
  local U=R.need("python/stdlib")(P)
  local qualified=module.."."..name
  local cls
  local ns={__module__=module,n_fields=#fields,n_sequence_fields=#fields,n_unnamed_fields=0}
  for i,key in ipairs(fields) do
    ns[key]=U.call(P.builtins.property,P.native(function(a) return a[1].storage.data[i] end))
  end
  ns.__repr__=P.native_method(function(a)
    local parts={}
    for i,key in ipairs(fields) do parts[i]=key.."="..P.repr(a[1].storage.data[i]) end
    return qualified.."("..table.concat(parts,", ")..")"
  end)
  ns.__reduce__=P.native_method(function(a)
    return P.tuple({cls,P.tuple({a[1].storage,P.dict()})})
  end)
  ns.__reduce_ex__=ns.__reduce__
  cls=P.class(name,{P.builtins.tuple},ns)
  local function result(values)
    local obj=P.instance(cls)
    obj.storage=P.tuple(values)
    return obj
  end
  cls.constructor=P.native(function(a,k)
    local v=U.bind(a,k,{"sequence","dict"})
    if v.sequence==nil or v.dict~=nil and P.kind(v.dict)~="dict" then
      P.fail("TypeError",
        v.sequence==nil and "structseq() missing required argument 'iterable' (pos 1)" or name.."() takes a dict as second arg, if any")
    end
    local values=U.array(v.sequence)
    if #values~=#fields then P.fail("TypeError",qualified.."() takes a "..#fields.."-sequence") end
    return result(values)
  end)
  return cls,result
end

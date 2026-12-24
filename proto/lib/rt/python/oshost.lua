-- SPDX-License-Identifier: MIT
-- Translate host filesystem errors for os and path utilities.
local fsname = R.need("python/fsname")
local function new(P,G)
  local H = {}
  function H.check(path,other,value,msg,num)
    if value ~= nil then return value end
    if num == 32 and P.broken_pipe then P.broken_pipe() end
    local e = P.make_exception(P.builtins.OSError,{num,msg})
    e.attrs.errno, e.attrs.strerror = num,msg
    e.attrs.filename, e.attrs.filename2 = path or P.none,other or P.none
    e.file_error = true
    P.raise(e)
  end
  function H.dirfd(fd)
    if fd~=nil and fd~=P.none then
      P.index(fd)
      P.fail("NotImplementedError","dir_fd unavailable on this platform")
    end
  end
  local function names_of(keys,low)
    local names = {}
    for name,pos in pairs(keys or {}) do names[pos] = name end
    for i=1,low do names[i] = names[i] or "arg"..i end
    return names
  end
  function H.define(name,low,high,fn,keys)
    G[name] = P.native(function(a,k)
      if #a > high then P.too_many(#a, low, high) end
      for _,pair in ipairs(k) do
        local pos = keys and keys[pair[1]]
        if not pos or a[pos] ~= nil then P.bad_keyword(pair[1], pos ~= nil) end
        a[pos] = pair[2]
      end
      for i=1,low do
        if a[i] == nil then P.missing_arguments(a, names_of(keys, low), low) end
      end
      return fn(a)
    end)
    G[name].function_name=name
  end
  local function typename(value)
    return P.attr(P.call(P.builtins.type,{value},{}),"__name__")
  end
  function H.fspath(x,argument)
    local raw = P.payload(x)
    if type(raw) == "string" or P.kind(raw) == "bytes" then return x end
    local method = P.special(x,"__fspath__")
    if method and method~=P.none then
      local v = P.call(method,{},{})
      raw = P.payload(v)
      if type(raw) == "string" or P.kind(raw) == "bytes" then return v end
      P.fail("TypeError","expected "..typename(x)..".__fspath__() to return str or bytes, not "..typename(v))
    end
    if argument then
      P.fail("TypeError",argument.." should be string, bytes or os.PathLike, not "..typename(x))
    end
    P.fail("TypeError","expected str, bytes or os.PathLike object, not "..typename(x))
  end
  function H.path(x,lexical,argument)
    local obj = H.fspath(x,argument)
    local raw = P.payload(obj)
    local bytes = type(raw) ~= "string"
    if bytes then raw = raw.raw end
    if not lexical and raw:find("%z") then P.fail("ValueError","embedded null byte") end
    if not lexical and not bytes then raw = fsname.encode(P,raw) end
    return raw,bytes,obj
  end
  function H.wrap(s,b)
    if b then return P.bytes(s) end
    return s
  end
  -- a name read from the system, as bytes or as the string os.fsdecode gives
  function H.host(s,b)
    if b then return P.bytes(s) end
    return fsname.decode(P,s)
  end
  function H.cwd() return H.check(nil,nil,vp.getcwd()) end
  return H
end
return {new=new}

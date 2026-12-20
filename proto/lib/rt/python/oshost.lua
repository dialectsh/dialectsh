-- SPDX-License-Identifier: MIT
-- Translate host filesystem errors for os and path utilities.
local classes = {
  [1]="PermissionError", [2]="FileNotFoundError", [4]="InterruptedError",
  [11]="BlockingIOError", [13]="PermissionError", [17]="FileExistsError",
  [20]="NotADirectoryError", [21]="IsADirectoryError", [32]="BrokenPipeError",
}
local function new(P,G)
  local H = {}
  function H.check(path,other,value,msg,num)
    if value ~= nil then return value end
    local e = P.make_exception(P.builtins[classes[num] or "OSError"],{num,msg})
    e.attrs.errno, e.attrs.strerror = num,msg
    e.attrs.filename, e.attrs.filename2 = path or P.none,other or P.none
    e.file_error = true
    P.raise(e)
  end
  function H.define(name,low,high,fn,keys)
    G[name] = P.native(function(a,k)
      if #a > high then P.fail("TypeError") end
      for _,pair in ipairs(k) do
        local pos = keys and keys[pair[1]]
        if not pos or a[pos] ~= nil then P.fail("TypeError") end
        a[pos] = pair[2]
      end
      for i=1,low do
        if a[i] == nil then P.fail("TypeError") end
      end
      return fn(a)
    end)
  end
  local function typename(value)
    return P.attr(P.call(P.builtins.type,{value},{}),"__name__")
  end
  function H.fspath(x)
    local raw = P.payload(x)
    if type(raw) == "string" or P.kind(raw) == "bytes" then return x end
    local method = P.special(x,"__fspath__")
    if method then
      local v = P.call(method,{},{})
      raw = P.payload(v)
      if type(raw) == "string" or P.kind(raw) == "bytes" then return v end
      P.fail("TypeError","expected "..typename(x)..".__fspath__() to return str or bytes, not "..typename(v))
    end
    P.fail("TypeError","expected str, bytes or os.PathLike object, not "..typename(x))
  end
  function H.path(x,lexical)
    local obj = H.fspath(x)
    local raw = P.payload(obj)
    local bytes = type(raw) ~= "string"
    if bytes then raw = raw.raw end
    if not lexical and raw:find("%z") then P.fail("ValueError","embedded null byte") end
    return raw,bytes,obj
  end
  function H.wrap(s,b)
    if b then return P.bytes(s) end
    return s
  end
  function H.cwd() return H.check(nil,nil,vp.getcwd()) end
  return H
end
return {new=new}

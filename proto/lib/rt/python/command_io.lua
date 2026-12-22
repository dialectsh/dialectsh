-- SPDX-License-Identifier: MIT
-- Read the input before opening an output path, which may be the same file.
return function(P,H)
  local sys=P.import_module("sys",0)
  local function transfer(path,binary,data)
    local writing=data~=nil
    local file
    local owned=path~=P.none and path~="-"
    if owned then
      local mode=writing and "w" or "r"
      file=H.call(P.builtins.open,path,mode..(binary and "b" or ""))
    else
      file=P.attr(sys,writing and "stdout" or "stdin")
      if binary then file=P.attr(file,"buffer") end
    end
    local guard <close> = setmetatable({}, {__close=function()
      if owned then H.method(file,"close") end
    end})
    if not writing then return H.method(file,"read") end
    H.method(file,"write",data)
    return P.none
  end
  local function run(fn)
    local ok,err=pcall(fn)
    if not ok then
      if not P.is_exception(err) then error(err,0) end
      if P.matches(err,P.builtins.BrokenPipeError) then H.method(sys,"exit",32) end
      if P.matches(err,P.builtins.ValueError) or P.matches(err,P.builtins.OSError) then
        H.method(sys,"exit",P.str_object(err))
      end
      error(err,0)
    end
    return P.none
  end
  return transfer,run
end

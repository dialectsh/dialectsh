-- SPDX-License-Identifier: MIT
-- Python imports getpass for user lookup and password prompts.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local os = P.import_module("os",0)
  G.GetPassWarning = P.class("GetPassWarning",{B.UserWarning},{})
  G.getuser = P.native(function()
    for _,key in ipairs({"LOGNAME","USER","LNAME","USERNAME"}) do
      local user = H.method(os,"getenv",key)
      if user ~= N and user ~= "" then return user end
    end
    local uid = H.method(os,"getuid")
    local fd = vp.open("/etc/passwd","r")
    if fd then
      local data = vp.read(fd,1048576)
      vp.close(fd)
      for name,id in (data or ""):gmatch("([^:\n]+):[^:\n]*:(%d+):") do
        if tonumber(id) == uid then return name end
      end
    end
    P.fail("OSError","No username set in the environment")
  end)
  G.getpass = P.native(function(a,k)
    local sys = P.import_module("sys",0)
    local opts = H.options(k)
    local stream = a[2] or opts.stream
    if not stream or stream == N then stream = P.attr(sys,"stderr") end
    local tty = vp.isatty(0) and require("dtty")
    local mode = tty and tty.readmode(0,false,true)
    local guard <close> = setmetatable({}, {__close=function()
      if mode then tty.setmode(0,mode) end
    end})
    if not mode then
      H.method(P.import_module("warnings",0),"warn","Can not control echo on the terminal.",G.GetPassWarning)
      H.method(stream,"write","Warning: Password input may be echoed.\n")
    end
    H.method(stream,"write",a[1] or opts.prompt or "Password: ")
    H.method(stream,"flush")
    local line = H.method(P.attr(sys,"stdin"),"readline")
    if line == "" then P.fail("EOFError", "EOF when reading a line") end
    H.method(stream,"write","\n")
    return (line:gsub("\n$",""))
  end)
end
return M

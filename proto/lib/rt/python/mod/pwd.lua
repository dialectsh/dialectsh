-- SPDX-License-Identifier: MIT
-- Local account database. Remote NSS providers are outside the Lua runtime.
local check=R.need("python/mod/native-helpers").checkPositional
local M={}
function M.init(P,G)
  local fields={"pw_name","pw_passwd","pw_uid","pw_gid","pw_gecos","pw_dir","pw_shell"}
  local result
  G.struct_passwd,result=R.need("python/structseq")(P,"pwd","struct_passwd",fields)
  local function records(index,key)
    local fd,msg=vp.open("/etc/passwd","r")
    if not fd then P.fail("OSError",msg) end
    local guard <close> = setmetatable({},{__close=function() vp.close(fd) end})
    local out,rest={},""
    while true do
      local chunk,err=vp.read(fd,8192)
      if not chunk then P.fail("OSError",err) end
      local data=rest..(chunk=="" and "\n" or chunk)
      local start=1
      for line,nextpos in data:gmatch("([^\n]*)\n()") do
        start=nextpos
        local row={line:match("^([^:#][^:]*):([^:]*):(%d+):(%d+):([^:]*):([^:]*):([^:]*)$")}
        if row[1] then
          row[3],row[4]=tonumber(row[3]),tonumber(row[4])
          if not index then out[#out+1]=result(row)
          elseif row[index]==key then return result(row) end
        end
      end
      if chunk=="" then break end
      rest=data:sub(start)
    end
    if not index then return P.list(out) end
    local what=index==1 and "getpwnam(): name not found: " or "getpwuid(): uid not found: "
    P.fail("KeyError",what..P.repr(key))
  end
  G.getpwall=P.native(function(a,k)
    check(P,a,k,0)
    return records()
  end)
  G.getpwnam=P.native(function(a,k)
    check(P,a,k,1)
    local name=P.payload(a[1])
    if type(name)~="string" then P.fail("TypeError", P.must_be("getpwnam() argument","str",a[1])) end
    if name:find("\0",1,true) then P.fail("ValueError","embedded null byte") end
    return records(1,name)
  end)
  G.getpwuid=P.native(function(a,k)
    check(P,a,k,1)
    return records(3,P.wide_index(a[1]))
  end)
end
return M

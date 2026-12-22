-- SPDX-License-Identifier: MIT
-- Linux POSIX shared memory names designate entries immediately under /dev/shm.
local M = {}
function M.init(P,G)
  local H = R.need("python/oshost").new(P,G)
  local os = P.import_module("os",0)
  local open,unlink = P.attr(os,"open"),P.attr(os,"unlink")
  local function operate(a,creating)
    local name = P.payload(a[1])
    if type(name) ~= "string" then
      local method = creating and "shm_open" or "shm_unlink"
      local actual = a[1] == P.none and "None" or P.typeof(a[1]).name
      P.fail("TypeError",method.."() argument 1 must be str, not "..actual)
    end
    if name:find("%z") then P.fail("ValueError","embedded null character") end
    local entry = name:gsub("^/+","")
    if entry == "" or entry == "." or entry == ".." or entry:find("/") or #entry > 255 then
      local err = creating and (#entry > 255 and 36 or 22) or 2
      H.check(a[1],nil,nil,vp.strerror(err),err)
    end
    local args = {"/dev/shm/"..entry}
    if creating then
      args[2] = P.index(a[2]) | 0x20000
      if a[3] ~= nil then args[3] = P.index(a[3]) end
    end
    local ok,result = pcall(P.call,creating and open or unlink,args,{})
    if ok then return result end
    if P.is_exception(result) and P.matches(result,P.builtins.OSError) then result.attrs.filename = a[1] end
    error(result,0)
  end
  H.define("shm_open",2,3,function(a) return operate(a,true) end,{path=1,flags=2,mode=3})
  H.define("shm_unlink",1,1,function(a) return operate(a,false) end,{path=1})
end
return M

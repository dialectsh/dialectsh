-- SPDX-License-Identifier: MIT
-- Python imports psutil for system and process records shared by pssystem and psprocess.
local MAX_INTERVAL_SECONDS = 9223372036
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N = P.none
  H.bindExtension = R.need("python/extargs")(P)
  H.fs = require("dfs")
  H.ticks,H.page = H.fs.sysconf()
  local collections = P.import_name("collections",nil,0)
  function H.record(name,fields)
    local cls = H.method(collections,"namedtuple",name,fields)
    return function(...) return H.call(cls,...) end
  end
  function H.read(path)
    local f <close> = io.open(path,"rb")
    if f then return f:read("a") end
  end
  function H.words(s)
    local t = {}
    for w in s:gmatch("%S+") do t[#t+1] = tonumber(w) or w end
    return t
  end
  function H.interval(t)
    if t == nil or t == N then return 0 end
    if type(t) ~= "number" then P.fail("TypeError", P.must_be("interval","a number",t)) end
    if t < 0 or t ~= t then P.fail("ValueError", "interval is not positive (got "..P.repr(t)..")") end
    if t > MAX_INTERVAL_SECONDS then P.fail("OverflowError", "interval is too large") end
    return t
  end
  function H.percent(part,total)
    if total <= 0 then return 0.0 end
    return math.floor(1000*part/total+0.5)/10
  end
  function H.boot()
    return tonumber(H.read("/proc/stat"):match("btime (%d+)"))+0.0
  end
  G.LINUX,G.POSIX,G.WINDOWS,G.MACOS = true,true,false,false
  G.boot_time = H.bindExtension("",0,H.boot)
  -- Both legacy installers expect the extension factory under bind.
  local adapter = setmetatable({bind=H.bindExtension}, {__index=H})
  R.need("python/pssystem")(P,G,adapter)
  R.need("python/psprocess")(P,G,adapter)
end
return M

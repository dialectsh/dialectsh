-- SPDX-License-Identifier: MIT
-- Linux resource numbers. As with ulimit, changes belong to this strand
-- and its children, never the process hosting other interpreters.
local check=R.need("python/mod/native-helpers").checkPositional
local M={}
function M.init(P,G)
  local H=R.need("python/stdlib")(P)
  local names={"CPU","FSIZE","DATA","STACK","CORE","RSS","NPROC","NOFILE","MEMLOCK",
               "AS","LOCKS","SIGPENDING","MSGQUEUE","NICE","RTPRIO","RTTIME"}
  for i,name in ipairs(names) do
    if name~="LOCKS" then G["RLIMIT_"..name]=i-1 end
  end
  G.RLIMIT_OFILE=G.RLIMIT_NOFILE
  G.RLIM_INFINITY=-1
  G.error=P.builtins.OSError
  local function number(value)
    local n=P.index(value)
    if n<0 or n>=#names then P.fail("ValueError","invalid resource specified") end
    return n
  end
  G.getrlimit=P.native(function(a,k)
    check(P,a,k,1)
    local soft,hard=vp.rlimit(number(a[1]))
    if not soft then P.fail("OSError",hard) end
    return P.tuple({soft,hard})
  end)
  G.setrlimit=P.native(function(a,k)
    check(P,a,k,2)
    local n=number(a[1])
    local pair=H.array(a[2])
    if #pair~=2 then P.fail("ValueError","expected a tuple of 2 integers") end
    local soft,hard=P.index(pair[1]),P.index(pair[2])
    if hard>=0 and (soft<0 or soft>hard) then P.fail("ValueError","current limit exceeds maximum limit") end
    local ok,msg=vp.rlimit(n,soft,hard)
    if not ok then P.fail("ValueError",msg) end
    return P.none
  end)
end
return M

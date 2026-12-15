-- SPDX-License-Identifier: MIT
-- _scan: option scanner for R.accepts predicates. scan(a, {s0="tdJ", s1="sNo", l0={table=1}, l1={separator=1}, l1opt={header=1}})
-- returns true when every option in argv is one the Lua utility implements. Numbers like -5 are not options here.
return function(a, sp)
  local i = 2
  while a[i] do local x = a[i]
    if x == "--" then return true end
    if x:sub(1, 2) == "--" then local nm, eq = x:match("^%-%-([^=]+)(=?)")
      if sp.l0 and sp.l0[nm] then if eq ~= "" then return false end
      elseif sp.l1 and sp.l1[nm] then if eq == "" then i = i + 1 if a[i] == nil then return false end end
      elseif sp.l1opt and sp.l1opt[nm] then -- value only with =
      else return false end
    elseif x:sub(1, 1) == "-" and #x > 1 then local k = 2
      while k <= #x do local c = x:sub(k, k)
        if sp.s1 and sp.s1:find(c, 1, true) then if k == #x then i = i + 1 if a[i] == nil then return false end end break
        elseif sp.s0 and sp.s0:find(c, 1, true) then
        else return false end
        k = k + 1 end end
    i = i + 1 end
  return true end

-- SPDX-License-Identifier: MIT
-- Python imports unittest.util for safe representations and qualified test class names.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  G.strclass = P.native(function(a,k)
    checkPositional(P, a, k, 1)
    return H.call(P.builtins.getattr,a[1],"__module__","builtins").."."..P.attr(a[1],"__qualname__")
  end)
  G.safe_repr = P.native(function(a,k)
    if #a<1 or #a>2 then P.fail("TypeError") end
    local ok,s = pcall(P.repr,a[1])
    if not ok then
      if not P.is_exception(s) then error(s,0) end
      s = "<"..P.typeof(a[1]).name.." object>"
    end
    if P.truth(H.optional(a[2],H.optional(H.options(k).short,false))) and utf8.len(s)>=80 then
      return s:sub(1,utf8.offset(s,81)-1).." [truncated]..."
    end
    return s
  end)
  for _,name in ipairs({"sorted_list_difference","unorderable_list_difference"}) do
    G[name] = P.native(function(a,k)
      checkPositional(P, a, k, 2)
      local function missing(x,y)
        local out = {}
        for v in P.iter(x) do
          if not P.truth(P.compare("In",v,y)) then
            if #out==0 or not P.truth(P.eq(v,out[#out])) then out[#out+1] = v end
          end
        end
        return P.list(out)
      end
      return P.tuple({missing(a[1],a[2]),missing(a[2],a[1])})
    end)
  end
end
return M

-- SPDX-License-Identifier: MIT
-- Python imports bisect for binary search and insertion in sorted sequences.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  for _,side in ipairs({"left","right"}) do
    for _,op in ipairs({"bisect","insort"}) do
      G[op.."_"..side] = P.native(function(a,k)
        local opts = H.options(k)
        local seq,x = a[1] or opts.a,a[2]
        if x == nil then x = opts.x end
        local lo,hi = P.index(a[3] or opts.lo or 0),a[4] or opts.hi
        hi = hi and hi ~= N and P.index(hi) or H.call(B.len,seq)
        if lo < 0 then P.fail("ValueError","lo must be non-negative") end
        local function key(v)
          if opts.key and opts.key ~= N then return H.call(opts.key,v) end
          return v
        end
        local target = x
        if op == "insort" then target = key(x) end
        while lo < hi do
          local mid = lo+(hi-lo)//2
          local value = key(P.get(seq,mid))
          local advance
          if side == "left" then advance = P.truth(P.compare("Lt",value,target))
          else advance = not P.truth(P.compare("Lt",target,value)) end
          if advance then lo = mid+1 else hi = mid end
        end
        if op == "bisect" then return lo end
        return H.method(seq,"insert",lo,x)
      end)
    end
  end
  G.bisect,G.insort = G.bisect_right,G.insort_right
end
return M

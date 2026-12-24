-- SPDX-License-Identifier: MIT
-- Python imports heapq for heap operations and merging ordered iterables.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local function less(x,y) return P.truth(P.compare("Lt",x,y)) end
  local function rise(d,i,root,before)
    while i > root do
      local parent = i//2
      if not before(d[i],d[parent]) then break end
      d[i],d[parent] = d[parent],d[i]
      i = parent
    end
  end
  local function sink(d,i,before)
    local root = i
    while i*2 <= #d do
      local j = i*2
      if j < #d and not before(d[j],d[j+1]) then j = j+1 end
      d[i],d[j] = d[j],d[i]
      i = j
    end
    rise(d,i,root,before)
  end
  for _,key in ipairs({"heapify","heappush","heappop","heapreplace","heappushpop","_heapify_max","_heappop_max","_heapreplace_max"}) do
    local op=key:match("^_(.-)_max$") or key
    local arity=(op=="heapify" or op=="heappop") and 1 or 2
    G[key] = P.native(function(a,k)
      checkPositional(P, a, k, arity)
      local h,x = P.payload(a[1]),a[2]
      if P.kind(h) ~= "list" then
        P.fail("TypeError",
          arity==1 and P.must_be(key.."() argument","list",a[1]) or P.must_be(key.."() argument 1","list",a[1]))
      end
      local d = h.data
      local function before(left,right)
        local size=h.n
        if key~=op then left,right=right,left end
        local result=less(left,right)
        if h.n==0 then P.fail("IndexError","list index out of range") end
        if h.n~=size or d~=h.data then P.fail("RuntimeError","list changed size during iteration") end
        return result
      end
      if op == "heapify" then
        for i=h.n//2,1,-1 do sink(d,i,before) end
        return N
      elseif op == "heappush" then
        H.method(h,"append",x)
        rise(d,h.n,1,before)
        return N
      elseif op == "heappushpop" and (h.n == 0 or not before(d[1],x)) then return x end
      if h.n == 0 then P.fail("IndexError","index out of range") end
      local result = d[1]
      if op == "heappop" then x = H.method(h,"pop") end
      if h.n > 0 then
        d[1] = x
        sink(d,1,before)
      end
      return result
    end)
    G[key].function_module="heapq"
  end
  for _,name in ipairs({"nlargest","nsmallest"}) do
    G[name] = P.native(function(a,k)
      local opts = H.options(k)
      local n = P.index(a[1] or opts.n)
      if n <= 0 then return P.list({}) end
      local sorted = P.call(B.sorted,{a[2] or opts.iterable},
        {{"key",a[3] or opts.key or N},{"reverse",name=="nlargest"}})
      return P.list(table.move(sorted.data,1,math.min(n,sorted.n),1,{}))
    end)
  end
  G.merge = P.native(function(a,k)
    local opts,heads = H.options(k),{}
    opts.reverse = P.truth(H.optional(opts.reverse,false))
    local function advance(entry)
      entry.value = entry.iter()
      entry.key = entry.value
      if entry.value ~= nil and opts.key and opts.key ~= N then entry.key = H.call(opts.key,entry.value) end
    end
    local last
    return P.iterator(function()
      if last then advance(last)
      else
        for i,seq in ipairs(a) do
          heads[i] = {iter=P.iter(seq)}
          advance(heads[i])
        end
      end
      last = nil
      for _,entry in ipairs(heads) do
        if entry.value ~= nil and (not last or (opts.reverse and less(last.key,entry.key))
          or (not opts.reverse and less(entry.key,last.key))) then last = entry end
      end
      if last then return last.value end
      a = {}
    end)
  end)
end
return M

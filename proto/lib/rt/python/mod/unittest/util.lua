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
    if #a<1 or #a>2 then P.bad_call(a, nil, 1, 2) end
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
  local mismatch=H.method(P.import_module("collections",0),"namedtuple","Mismatch","actual expected value")
  G._Mismatch=mismatch
  local function compare(a,k,hashed)
    checkPositional(P,a,k,2)
    local counts,index={},P.dict()
    for i,seq in ipairs(a) do
      for x in P.iter(seq) do
        local row
        if hashed then
          local pos=P.lookup(index,x)
          if pos then row=counts[pos] end
        else
          for _,candidate in ipairs(counts) do
            if P.identical(candidate.value,x) or P.truth(P.eq(candidate.value,x)) then
              row=candidate
              break
            end
          end
        end
        if not row then
          row={0,0,value=x}
          counts[#counts+1]=row
          if hashed then P.set(index,x,#counts) end
        end
        row[i]=row[i]+1
      end
    end
    local output={}
    for _,row in ipairs(counts) do
      if row[1]~=row[2] then output[#output+1]=H.call(mismatch,row[1],row[2],row.value) end
    end
    return P.list(output)
  end
  G._count_diff_hashable=P.native(function(a,k) return compare(a,k,true) end)
  G._count_diff_all_purpose=P.native(function(a,k) return compare(a,k,false) end)
  G.unorderable_list_difference=P.native(function(a,k)
    checkPositional(P,a,k,2)
    local missing={}
    while P.truth(a[1]) do
      local item=H.method(a[1],"pop")
      local ok,err=pcall(H.method,a[2],"remove",item)
      if not ok then
        if not P.matches(err,P.builtins.ValueError) then error(err,0) end
        missing[#missing+1]=item
      end
    end
    return P.tuple({P.list(missing),a[2]})
  end)
  G.sorted_list_difference=P.native(function(a,k)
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
return M

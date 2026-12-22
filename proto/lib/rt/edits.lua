-- SPDX-License-Identifier: MIT
-- Myers edit graph. Walk from both ends until the frontiers cross on a
-- diagonal. Return a point on a shortest path, in coordinates local to the gap.
local function split(a,b,i,j,n,m)
  local front,back = {[1]=0},{[1]=0}
  local delta = n-m
  for d=0,(n+m+1)//2 do
    for side=1,2 do
      local v = side == 1 and front or back
      for k=-d,d,2 do
        local x
        if k == -d or k ~= d and v[k-1] < v[k+1] then x = v[k+1]
        else x = v[k-1]+1 end
        local y = x-k
        while x < n and y < m do
          if side == 1 then
            if a[i+x] ~= b[j+y] then break end
          elseif a[i+n-x-1] ~= b[j+m-y-1] then break end
          x,y = x+1,y+1
        end
        v[k] = x
        local other = delta-k
        if side == 1 and delta%2 == 1 and back[other] and math.abs(other)<d and back[other]+x >= n then
          return x,y
        elseif side == 2 and delta%2 == 0 and front[other] and front[other]+x >= n then
          return front[other],front[other]-other
        end
      end
    end
  end
end

-- One-based, half-open intervals on each side.
local function compare(a,b,horizon)
  local edits = {}
  local function gap(i,j,u,v,keep)
    local start,stop = i,u
    while i<u and j<v and a[i] == b[j] do i,j = i+1,j+1 end
    while i<u and j<v and a[u-1] == b[v-1] do u,v = u-1,v-1 end
    if i == u and j == v then return end
    -- Retain common lines around the outer difference for the first
    -- search only. Recursive searches can discard their common ends.
    if keep then
      local before,after = math.min(i-start,keep),math.min(stop-u,keep)
      i,j,u,v = i-before,j-before,u+after,v+after
    end
    if i<u and j<v then
      local seen,shared = {}
      for k=i,u-1 do seen[a[k]] = true end
      for k=j,v-1 do
        if seen[b[k]] then shared = true break end
      end
      if shared then
        local x,y = split(a,b,i,j,u-i,v-j)
        gap(i,j,i+x,j+y)
        gap(i+x,j+y,u,v)
        return
      end
    end
    local prev = edits[#edits]
    if prev and prev.u == i then prev.u,prev.v = u,v
    else edits[#edits+1] = {i=i,j=j,u=u,v=v} end
  end
  gap(1,1,#a+1,#b+1,horizon)
  return edits
end

-- the lines of a that b has too, and where they were
local function common(a,b)
  local has,lines,at = {},{},{}
  for _,s in ipairs(b) do has[s] = true end
  for i,s in ipairs(a) do
    if has[s] then lines[#lines+1],at[#at+1] = s,i end
  end
  return lines,at
end

-- In long files the lines the other one does not have are left out of the search, which costs the lengths times the
-- differences: they are changes whatever is found. (Short ones: searched whole, which may choose among equal results
-- in another way)
return function(a,b,horizon)
  if #a+#b < 5000 or horizon then return compare(a,b,horizon) end
  local x,xat = common(a,b)
  local y,yat = common(b,a)
  if #x == #a and #y == #b then return compare(a,b) end
  local edits,i,j = {},1,1
  -- the lines x[p..] and y[q..], n of them, are the same
  local function same(p,q,n)
    for k=0,n-1 do
      local u,v = xat[p+k],yat[q+k]
      if i < u or j < v then edits[#edits+1] = {i=i,j=j,u=u,v=v} end
      i,j = u+1,v+1
    end
  end
  local p,q = 1,1
  for _,e in ipairs(compare(x,y)) do
    same(p,q,e.i-p)
    p,q = e.u,e.v
  end
  same(p,q,#x+1-p)
  if i <= #a or j <= #b then edits[#edits+1] = {i=i,j=j,u=#a+1,v=#b+1} end
  return edits
end

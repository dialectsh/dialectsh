-- SPDX-License-Identifier: MIT
-- Execute compiled patterns for the re module.
local C = R.need("python/re_chars")
local T = R.need("python/textindex")
local M = {}

-- Positions are zero-based code point indices. Only non-ASCII text needs
-- a separate byte offset table. It is kept for the texts used last, as a
-- tokenizer matches the same text again and again.
function M.subject(s,bytes)
  local memo=not bytes and T.memo(s)
  if memo and memo.subject then return memo.subject end
  local x={s=s,n=#s}
  if memo then memo.subject=x end
  if not bytes and (memo and memo.n~=#s or not memo and s:find("[\128-\255]")) then
    local offsets,codes={},{}
    local n=0
    for i,c in utf8.codes(s,true) do
      offsets[n],codes[n]=i,c
      n=n+1
    end
    offsets[n]=#s+1
    x.n,x.codes=n,codes
    function x.slice(i,j) return s:sub(offsets[i],offsets[j]-1) end
    function x.at(i) return codes[i] end
  else
    function x.slice(i,j) return s:sub(i+1,j) end
    function x.at(i) return i>=0 and s:byte(i+1) or nil end
  end
  return x
end

local function anchor(node,at,i,n)
  local k=node.k
  local multi=node.flags & C.MULTILINE ~= 0
  if k=="A" then return i==0 end
  if k=="Z" then return i==n end
  if k=="^" then return i==0 or multi and at(i-1)==10 end
  if k=="$" then return i==n or (multi or i+1==n) and at(i)==10 end
  local ascii=node.flags & C.ASCII ~= 0
  local l=C.category("w",at(i-1),ascii)
  local r=i<n and C.category("w",at(i),ascii)
  return n>0 and (l~=r)==(k=="b")
end

function M.match(pattern,subject,start,n,search,full,advance)
  local head,at=pattern.head,subject.at
  local first=head.op=="run" and head.min>0 and head.body or head
  local test=first.test
  local lit=first.lit
  local pc,pos,stack,mark,loop,last
  -- Negative IDs hold open offsets, positive IDs completed spans,
  -- and zero the whole match.
  local captures,undo={},{}
  local function save(key,value)
    undo[#undo+1]={key,captures[key]}
    captures[key]=value
  end
  local function push(next, saved_pos, floor, ctx)
    stack={
      prev=stack,
      pc=next,
      pos=saved_pos,
      floor=floor,
      loop=ctx,
      last=last,
      mark=mark,
      depth=#undo,
    }
  end
  local function repeat_at(node,count,stalled)
    local outer=loop
    if count>=node.max or stalled and count>=node.min then return node.next end
    local ctx={outer=outer,count=count+1,start=pos}
    if count>=node.min then
      if node.lazy then
        push(node.body,pos,nil,ctx)
        return node.next
      end
      push(node.next,pos,nil,outer)
    end
    loop=ctx
    return node.body
  end

  local function next_candidate(start)
    if search and test then
      if lit and not subject.codes then
        local k=subject.s:find(lit,start+1,true)
        if not k or k>n then return end
        start=k-1
      else
        while start<n and not test(at(start)) do start=start+1 end
        if start==n then return end
      end
    end
    return start
  end

  local function match_reference()
    local pair=captures[pc.id]
    if not pair or pos+pair[2]-pair[1]>n then return false end
    for j=pair[1],pair[2]-1 do
      if not C.equal(at(j),at(pos),pc.flags) then return false end
      pos=pos+1
    end
    return true
  end

  local function backtrack()
    -- Saved depth indexes the capture undo log.
    local s=stack
    while #undo>s.depth do
      local entry=undo[#undo]
      captures[entry[1]]=entry[2]
      undo[#undo]=nil
    end
    pc,pos,mark,loop,last=s.pc,s.pos,s.mark,s.loop,s.last
    -- A run reuses its stack entry while its position retreats to floor.
    if s.floor and pos>s.floor then s.pos=pos-1 else stack=s.prev end
  end

  while start<=n do
    start=next_candidate(start)
    if not start then return end
    local resume=start+1
    pc,pos=head,start
    while pc do
      local op,next=pc.op,pc.next
      if op=="char" then
        if pos<n and pc.test(at(pos)) then pos=pos+1 else next=nil end
      elseif op=="run" then
        local floor=pos+pc.min
        local limit=math.min(n,pos+pc.max)
        local accept=pc.body.test
        while pos<limit and accept(at(pos)) do pos=pos+1 end
        -- A leading unbounded run tries every possible suffix here.
        -- Starting inside that run could only try the same suffixes again.
        if pc==head and pc.max==math.huge then resume=pos+1 end
        if pos<floor then next=nil
        elseif pos>floor then push(next,pos-1,floor,loop) end
      elseif op=="anchor" then
        if not anchor(pc,at,pos,n) then next=nil end
      elseif op=="open" then save(-pc.id,pos)
      elseif op=="capture" then
        last=pc.id
        save(last,{captures[-last],pos})
      elseif op=="ref" then
        if not match_reference() then next=nil end
      elseif op=="cond" then next=captures[pc.id] and pc.body or pc.other
      elseif op=="fork" then
        push(pc.other,pos,nil,loop)
        next=pc.body
      elseif op=="loop" then next=repeat_at(pc,0,false)
      elseif op=="again" then
        local ctx=loop
        loop=ctx.outer
        next=repeat_at(pc.loop,ctx.count,pos==ctx.start)
      elseif op=="mark" then
        local m={outer=mark,stack=stack,pos=pos,node=pc}
        if pc.negative then push(pc.finish.next,pos,nil,loop) end
        mark=m
        pos=pos-pc.back
        next=pos>=0 and pc.body or nil
      elseif op=="close" then
        local m=mark
        stack,mark=m.stack,m.outer
        if m.node.assertion then pos=m.pos end
        if m.node.negative then next=nil end
      elseif op=="accept" then
        if (not full or pos==n) and pos~=advance then
          captures[0]={start,pos}
          return captures,last
        end
      end
      pc=next
      if not pc and stack then backtrack() end
    end
    if not search or head.op=="anchor" and (head.k=="A" or head.k=="^" and head.flags & C.MULTILINE == 0) then return end
    start=resume
    mark,loop,last=nil,nil,nil
    if #undo>0 then captures,undo={},{} end
  end
end
return M

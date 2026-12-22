-- SPDX-License-Identifier: MIT
-- Compile regular expressions for the re module.
local C = R.need("python/re_chars")
local M = {}
local UINT32_MAX = 4294967295
local CHARACTER_MODES = C.ASCII | C.UNICODE | C.LOCALE
local modes = {
  i=C.IGNORECASE, L=C.LOCALE, m=C.MULTILINE, s=C.DOTALL,
  u=C.UNICODE, x=C.VERBOSE, a=C.ASCII,
}

local function skip(reader,active_flags)
  if active_flags & C.VERBOSE == 0 then return end
  while reader[reader.i] do
    if reader:eat("#") then
      while reader[reader.i] and not reader:eat("\n") do
        if reader:eat("\\") and not reader[reader.i] then break end
        reader:take()
      end
    elseif reader[reader.i]:match("%s") then reader:take()
    else break end
  end
end

local function flags(reader,active_flags,global)
  local start = reader.i
  local add, remove, minus = 0,0,false
  while true do
    local c = reader[reader.i]
    if c == "-" and not minus then minus=true
    elseif modes[c] then
      if minus then remove = remove | modes[c] else add = add | modes[c] end
      if c=="u" and reader.bytes or c=="L" and not reader.bytes then
        reader.fail("bad inline flags: cannot use '"..c.."' flag with a "..(reader.bytes and "bytes" or "str").." pattern",reader.i+1)
      end
      local m = add & CHARACTER_MODES
      if m & (m-1) ~= 0 then reader.fail("bad inline flags: flags 'a', 'u' and 'L' are incompatible",reader.i+1) end
    else break end
    reader:take()
  end
  if minus and (reader[reader.i] or ""):match("[A-Za-z]") then reader.fail("unknown flag",reader.i) end
  if minus and remove==0 then reader.fail("missing flag",reader.i) end
  if remove & CHARACTER_MODES ~= 0 then reader.fail("bad inline flags: cannot turn off flags 'a', 'u' and 'L'",reader.i) end
  if add & CHARACTER_MODES ~= 0 and not global then active_flags = active_flags & ~CHARACTER_MODES end
  if not minus and reader:eat(")") then
    if not global then reader.fail("global flags not at the start of the expression",start-2) end
    return active_flags | add,true
  end
  if (reader[reader.i] or ""):match("[A-Za-z]") then reader.fail("unknown flag",reader.i) end
  if not reader:eat(":") then reader.fail(minus and "missing :" or "missing -, : or )",reader.i) end
  if add & remove ~= 0 then reader.fail("bad inline flags: flag turned on and off",reader.i-1) end
  if add & CHARACTER_MODES ~= 0 then active_flags = active_flags & ~CHARACTER_MODES end
  return (active_flags | add) & ~remove,false
end

local function literal(reader,c)
  return {lo=reader.bytes and c:byte() or utf8.codepoint(c,1,1,true)}
end
local function class(reader,active_flags)
  local start = reader.i-1
  if reader[reader.i]=="[" then reader.warn("nested set",reader.i-1) end
  local neg = reader:eat("^") ~= nil
  local items = {}
  local function item()
    if not reader[reader.i] then reader.fail("unterminated character set",start) end
    if reader:eat("\\") then return C.escape(reader,"class") end
    return literal(reader,reader:take())
  end
  repeat
    local i = reader.i
    local op=reader[i]
    if #items>0 and op==reader[i+1] then
      local kind=({["-"]="difference",["&"]="intersection",["|"]="union",["~"]="symmetric difference"})[op]
      if kind then reader.warn("set "..kind,i-1) end
    end
    local a = item()
    if reader[reader.i]=="-" and reader[reader.i+1]~="]" then
      if reader[reader.i+1]=="-" then reader.warn("set difference",reader.i-1) end
      reader:take()
      local b = item()
      if not a.lo or not b.lo or a.lo>b.lo then
        reader.fail("bad character range "..table.concat(reader,"",i,reader.i-1),i)
      end
      a.hi=b.lo
    end
    items[#items+1]=a
  until reader:eat("]")
  return C.test(items,neg,active_flags)
end

local function bounds(reader,c,overflow)
  if c=="*" then return 0,math.huge end
  if c=="+" then return 1,math.huge end
  if c=="?" then return 0,1 end
  if c~="{" then return end
  local i = reader.i
  local a = reader:digits()
  local comma = reader:eat(",")
  local b = comma and reader:digits() or a
  if (comma or a~="") and reader:eat("}") then
    local lo,hi = tonumber(a) or 0,tonumber(b) or math.huge
    if lo>=UINT32_MAX or b~="" and hi>=UINT32_MAX then overflow() end
    if lo>hi then reader.fail("min repeat greater than max repeat",i) end
    return lo,hi
  end
  reader.i=i
end

-- A fragment has one unpatched exit. Concatenate only after quantifiers
-- have had a chance to wrap the last fragment.
local function frag(node,width)
  return {head=node,tail=node,width=width}
end
local function append(current_group)
  local fragment=current_group.last
  if not fragment then return end
  if current_group.tail then current_group.tail.next=fragment.head else current_group.head=fragment.head end
  current_group.tail,current_group.last=fragment.tail,nil
  current_group.width=current_group.width+fragment.width
end
local function branch(current_group)
  append(current_group)
  local exit = current_group.exit
  if current_group.tail then current_group.tail.next=exit end
  current_group.branches[#current_group.branches+1]=current_group.head or exit
  if current_group.fixed and current_group.fixed~=current_group.width then
    current_group.fixed=math.huge
  else
    current_group.fixed=current_group.width
  end
  current_group.head,current_group.tail,current_group.width=nil,nil,0
end
local function wrap(fragment,op)
  local endop={op="close"}
  fragment.tail.next=endop
  op.body=fragment.head
  op.finish=endop
  fragment.head,fragment.tail=op,endop
  return fragment
end
local function finish(current_group,reader)
  branch(current_group)
  local branches=current_group.branches
  local node=branches[#branches]
  if current_group.cond then
    node={op="cond",id=current_group.cond,body=branches[1],other=branches[2] or current_group.exit}
    if #branches==1 and current_group.fixed~=0 then current_group.fixed=math.huge end
  else
    for i=#branches-1,1,-1 do node={op="fork",body=branches[i],other=node} end
  end
  local fragment={head=node,tail=current_group.exit,width=current_group.fixed}
  if current_group.id then
    fragment.head={op="open",id=current_group.id,next=node}
    current_group.exit.op,current_group.exit.id="capture",current_group.id
  elseif current_group.atomic or current_group.assertion then
    if current_group.behind and fragment.width==math.huge then reader.fail("look-behind requires fixed-width pattern") end
    if current_group.behind and fragment.width>UINT32_MAX then reader.fail("looks too much behind") end
    wrap(fragment,{
      op="mark",
      assertion=current_group.assertion,
      negative=current_group.negative,
      back=current_group.behind and math.tointeger(fragment.width) or 0,
    })
    if current_group.assertion then fragment.width=0 end
  end
  return fragment
end

function M.compile(s,bytes,active_flags,fail,overflow,warn)
  local reader=C.reader(s,bytes,fail)
  reader.warn=warn
  local pattern={groups=0,names={},index={},bytes=bytes}
  local widths,checks={},{}
  local function frame(parent,i)
    return {
      parent=parent,
      start=i,
      flags=active_flags,
      branches={},
      width=0,
      exit={op="pass"},
      behind_start=parent and parent.behind_start,
    }
  end
  local current_group=frame()
  local function reference(id,i)
    local open=type(id)=="string" and i or i-1
    if type(id)=="string" then id=pattern.index[id] or fail("unknown group name '"..id.."'",i) end
    if id>pattern.groups then fail("invalid group reference "..id,i) end
    if not widths[id] then fail("cannot refer to an open group",open) end
    if current_group.behind_start and id>=current_group.behind_start then
      fail("cannot refer to group defined in the same lookbehind subpattern",reader.i)
    end
    return frag({op="ref",id=id,flags=bytes and active_flags | C.ASCII or active_flags},widths[id])
  end
  -- Enter a child frame, return a reference fragment, or consume a
  -- comment or global flags without producing a fragment.
  local function group(i)
    local child_group=frame(current_group,i)
    local capture,name=true,nil
    if reader:eat("?") then
      capture=false
      local c=reader:take()
      if not c then fail("unexpected end of pattern",i+2) end
      if c=="P" then
        if reader:eat("=") then return reference(reader:name(")"),i+4) end
        if not reader:eat("<") then
          if not reader[reader.i] then fail("unexpected end of pattern",reader.i) end
          fail("unknown extension ?P"..reader[reader.i],i+1)
        end
        name=reader:name(">")
        capture=true
      elseif c=="#" then
        while reader[reader.i] and not reader:eat(")") do
          reader:eat("\\")
          reader:take()
        end
        if reader[reader.i-1]~=")" then fail("missing ), unterminated comment",i) end
        return
      elseif c==">" then child_group.atomic=true
      elseif c=="=" or c=="!" or c=="<" then
        if c=="<" then
          c=reader:take()
          if not c then fail("unexpected end of pattern",reader.i-1) end
          if c~="=" and c~="!" then fail("unknown extension ?<"..c,i+1) end
          child_group.behind,child_group.behind_start=true,current_group.behind_start or pattern.groups+1
        end
        child_group.assertion,child_group.negative=true,c=="!"
      elseif c=="(" then
        local key=reader:name(")",true)
        if type(key)=="string" then key=pattern.index[key] or fail("unknown group name '"..key.."'",i+3) end
        if key==0 then fail("bad group number",i+3) end
        if current_group.behind_start then
          if not widths[key] then fail("cannot refer to an open group",reader.i) end
          if key>=current_group.behind_start then
            fail("cannot refer to group defined in the same lookbehind subpattern",reader.i)
          end
        end
        child_group.cond=key
        checks[#checks+1]={key,i+3}
      elseif modes[c] or c=="-" then
        reader.i=reader.i-1
        local global
        local at_start=not current_group.parent and not current_group.last
          and not current_group.head and #current_group.branches==0
        active_flags,global=flags(reader,active_flags,at_start)
        if global then
          current_group.flags=active_flags
          return
        end
        child_group.flags=active_flags
      elseif c~=":" then fail("unknown extension ?"..c,i+1) end
    end
    if capture then
      pattern.groups=pattern.groups+1
      child_group.id=pattern.groups
      if name then
        if pattern.index[name] then
          fail("redefinition of group name '"..name.."' as group "..child_group.id.."; was group "..pattern.index[name],i+4)
        end
        pattern.names[child_group.id],pattern.index[name]=name,child_group.id
      end
    end
    current_group=child_group
  end

  local function apply_quantifier(i, lo, hi)
    local fragment=current_group.last
    if not fragment or fragment.anchor then fail("nothing to repeat",i) end
    if fragment.repeatable==false then fail("multiple repeat",i) end
    local lazy=reader:eat("?")
    local possess=not lazy and reader:eat("+")
    local loop={op="loop",min=lo,max=hi,lazy=lazy,body=fragment.head}
    if fragment.head==fragment.tail and fragment.head.op=="char" and not lazy then
      loop.op="run"
    else
      fragment.tail.next={op="again",loop=loop}
    end
    local width=(hi==0 or fragment.width==0) and 0 or lo==hi and fragment.width*1.0*lo or math.huge
    fragment=frag(loop,width)
    if possess then wrap(fragment,{op="mark",back=0}) end
    fragment.repeatable=false
    current_group.last=nil
    return fragment
  end

  local function read_atom(c, i, effective)
    local fragment
    if c=="[" then fragment=frag({op="char",test=class(reader,effective)},1)
    elseif c=="." then
      local all=active_flags & C.DOTALL ~= 0
      fragment=frag({op="char",test=function(n) return all or n~=10 end},1)
    else
      local item
      if c=="\\" then item=C.escape(reader,"atom")
      elseif c=="^" or c=="$" then item={anchor=c}
      else item=literal(reader,c) end
      if item.ref then fragment=reference(item.ref,i+1)
      elseif item.anchor then
        fragment=frag({op="anchor",k=item.anchor,flags=effective},0)
        fragment.anchor=true
      else
        local lit=item.lo and active_flags & C.IGNORECASE == 0 and (bytes and string.char(item.lo) or utf8.char(item.lo))
        fragment=frag({op="char",test=C.test({item},false,effective),lit=lit},1)
      end
    end
    return fragment
  end

  while true do
    skip(reader,active_flags)
    if not reader[reader.i] then break end
    local i,c=reader.i,reader:take()
    local lo,hi=bounds(reader,c,overflow)
    local effective=bytes and active_flags | C.ASCII or active_flags
    local fragment
    if lo then
      fragment=apply_quantifier(i, lo, hi)
    elseif c=="(" then fragment=group(i)
    elseif c=="|" then
      if current_group.cond and #current_group.branches>0 then fail("conditional backref with more than two branches",i) end
      branch(current_group)
    elseif c==")" then
      if not current_group.parent then fail("unbalanced parenthesis",i) end
      fragment=finish(current_group,reader)
      if current_group.id then widths[current_group.id]=fragment.width end
      current_group=current_group.parent
      active_flags=current_group.flags
    else
      fragment=read_atom(c, i, effective)
    end
    if fragment then
      append(current_group)
      current_group.last=fragment
    end
  end
  if current_group.parent then fail("missing ), unterminated subpattern",current_group.start) end
  for _,check in ipairs(checks) do
    if check[1]>pattern.groups then fail("invalid group reference "..check[1],check[2]) end
  end
  pattern.head=finish(current_group,reader).head
  current_group.exit.op="accept"
  pattern.flags=active_flags
  return pattern
end
return M

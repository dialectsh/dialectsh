-- SPDX-License-Identifier: MIT
-- sdiff -o FILE: each change is shown and a command read from standard input after a "%" prompt, as GNU sdiff:
-- l or 1, r or 2 take a side; e, eb, ed, el or e1, er or e2 edit (nothing, both, both under headers, a side) with
-- $EDITOR (default ed, run as a program name, not through a shell) and take the edited text; s and v drop and keep
-- the common lines on the screen; q quits (status 2); anything else lists the commands on stderr. A policy is asked
-- about the files (R.open) and before the editor's temporary file is removed (os.remove as lib/rt/cmdguard.lua has it).
local render=R.need("diffout")
local C=R.need("compare")
local HELP=table.concat({
  "ed:\tEdit then use both versions, each decorated with a header.",
  "eb:\tEdit then use both versions.",
  "el or e1:\tEdit then use the left version.",
  "er or e2:\tEdit then use the right version.",
  "e:\tDiscard both versions then edit a new one.",
  "l or 1:\tUse the left version.",
  "r or 2:\tUse the right version.",
  "s:\tSilently include common lines.",
  "v:\tVerbosely include common lines.",
  "q:\tQuit.",""},"\n")
local EDIT={e=true,eb=true,ed=true,el=true,e1=true,er=true,e2=true}

-- COUNT rows from FIRST as diff's headers write them: N, or N,M
local function range(first,count)
  if count==1 then return tostring(first) end
  return first..","..(first+count-1)
end

-- the text the editor starts from, for command CMD
local function seed(o,cmd,left,right,change)
  local l,r=table.concat(left),table.concat(right)
  if cmd=="e" then return "" end
  if cmd=="el" or cmd=="e1" then return l end
  if cmd=="er" or cmd=="e2" then return r end
  if cmd=="eb" then return l..r end
  return "--- "..o.names[1].." "..range(change.i,#left).."\n"..l
    .."+++ "..o.names[2].." "..range(change.j,#right).."\n"..r
end

-- a new private file (0600) in TMPDIR holding TEXT: its name
local function tempfile(S,text)
  local dir=R.get(S,"TMPDIR") or "/tmp"
  for _=1,100 do
    local name=("%s/sdiff%06x"):format(dir,math.random(0,0xffffff))
    local fd,denied=R.open(S,name,"p")
    if denied==true then error(name..": Permission denied",0) end
    if fd then
      local ok,e=vp.write(fd,text)
      vp.close(fd)
      if not ok then
        os.remove(name)
        error(name..": "..tostring(e),0)
      end
      return name
    end
  end
  error(dir..": cannot make a temporary file",0)
end

-- TEXT edited with $EDITOR: the edited text, or nil and the status to end with
local function edit(S,text)
  local editor=R.get(S,"EDITOR") or ""
  if editor=="" then editor="ed" end
  local name=tempfile(S,text)
  local remove <close> = setmetatable({},{__close=function() os.remove(name) end})
  if not R.which(S,editor) then
    vp.write(2,"sdiff: subsidiary program '"..editor.."' not found\n")
    return nil,2
  end
  local st=R.exec(S,{editor,name},nil,"util")
  if st~=0 then
    vp.write(2,"sdiff: subsidiary program '"..editor.."' failed (exit status "..st..")\n")
    return nil,2
  end
  return C.read(name,vp.open)
end

-- the next command after the prompt; nil at the end of the input
local function command()
  C.out("%")
  local line={}
  while true do
    local byte=vp.read(0,1)
    if not byte or byte=="" then return nil end
    if byte=="\n" then break end
    line[#line+1]=byte
  end
  return table.concat(line):match("^%s*(%S+)") or ""
end

return function(o,a,b,changes,S)
  S=S or R.cur
  local fd,e=R.open(S,o.o,"w")
  if e==true then e="Permission denied" end
  if not fd then error(o.o..": "..e,0) end
  local handle <close> = setmetatable({},{__close=function() vp.close(fd) end})
  local function put(text)
    local ok,err=vp.write(fd,text)
    if not ok then error(o.o..": "..err,0) end
  end
  local function write(rows,first,last)
    for i=first,last-1 do put(rows[i]) end
  end
  local function slice(rows,first,last)
    return table.move(rows,first,last-1,1,{})
  end
  local pos=1
  for _,change in ipairs(changes) do
    local common=slice(a,pos,change.i)
    render(o,common,common,{})
    write(a,pos,change.i)
    local left=slice(a,change.i,change.u)
    local right=slice(b,change.j,change.v)
    render(o,left,right,{{i=1,j=1,u=#left+1,v=#right+1}})
    while true do
      local choice=command()
      if not choice or choice=="q" then return 2 end
      if choice=="l" or choice=="1" or choice=="r" or choice=="2" then
        local rows=(choice=="l" or choice=="1") and left or right
        write(rows,1,#rows+1)
        break
      elseif EDIT[choice] then
        local text,st=edit(S,seed(o,choice,left,right,change))
        if not text then return st end
        put(text)
        break
      elseif choice=="s" then o.suppress=true
      elseif choice=="v" then o.suppress=false
      else vp.write(2,HELP) end
    end
    pos=change.u
  end
  local common=slice(a,pos,#a+1)
  render(o,common,common,{})
  write(a,pos,#a+1)
  return #changes>0 and 1 or 0
end

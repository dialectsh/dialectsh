-- SPDX-License-Identifier: MIT
-- zip: Info-ZIP-style archiver, supported: -r -q -j -D -X -0..-9 -x PATTERNS -@ ; create or add/replace entries in an archive.
-- Everything else (-d -u -f -m -e -P -T -y -i -t -z -c -FS --names-stdin-like long forms, zip64 sizes) -> real zip.
-- Written for this project from the ZIP appnote (no Info-ZIP code): stored when deflate does not shrink, UT extra field for mtime,
-- Unix mode in the external attributes. Archives are built in memory (files up to 1 GiB) and renamed into place.
-- Unlike Info-ZIP: an archive name that is a symbolic link to nothing is refused, status 11 (Info-ZIP replaces the link).
local R,NAME=...
local Z=vp.libload((DSH_LIB or ".").."/cmd/_zip.lua",_ENV)()
local dgz=package.preload["dgz"]("dgz") local dfs=require "dfs"
local function parse(a)
  local o={files={},x={},level=6} local i=2 local mode="files"
  while a[i] do local x=a[i]
    if x=="--" then for j=i+1,#a do o.files[#o.files+1]=a[j] end break end
    if x:sub(1,1)=="-" and #x>1 then
      if x=="-x" then mode="x"
      elseif x=="-i" or x=="-d" or x=="-u" or x=="-f" or x=="-m" or x=="-e" or x=="-y" or x=="-T" or x=="-FS" then return nil
      else mode="files" for k=2,#x do local c=x:sub(k,k)
          if c=="r" then
            o.r=true
          elseif c=="q" then
            o.q=true
          elseif c=="j" then
            o.j=true
          elseif c=="D" then
            o.D=true
          elseif c=="X" then
            o.X=true
          elseif c=="@" then
            o.stdin=true
          elseif c:match("%d") then o.level=tonumber(c) else return nil end end end
    else if mode=="x" then o.x[#o.x+1]=x else o.files[#o.files+1]=x end end
    i=i+1 end
  o.zip=table.remove(o.files,1) if not o.zip then return nil end
  return o end
-- The place of the archive NAME, found once, before it is read: what the name (or a link in it) leads to later is never
-- written to -> {hold = the held place, st = the stat of the archive there (nil: there is none), data = what is in it}
-- | nil, reason. A symbolic link to nothing is refused; hold is nil when the directory is not there
local function place(name)
  if not name then return end
  local hold,why,no=dfs.hold(name,false)
  if not hold then
    if no==2 then return setmetatable({why=why},{__close=function() end}) end
    return nil,why
  end
  local st=hold:stat(true)
  if st and st.type=="l" then
    hold:close()
    hold,why=dfs.hold(name,true)
    if not hold then return nil,why end
    if not hold:same() then hold:close() return nil,"No such file or directory" end
  end
  local at=setmetatable({hold=hold},{__close=function() hold:close() end})
  if not hold:same() then return at end
  local fd fd,why=hold:open("r")
  if fd then
    at.st=dfs.fstat2(fd)
    at.data,why=Z.readfd(fd)
  end
  if not at.data then hold:close() return nil,why end
  return at
end
-- whether the archive of AT is as it was when it was read
local function unchanged(at)
  local now=at.hold:same() and at.hold:stat(true)
  return now and now.size==at.st.size and now.mtime==at.st.mtime and now.mtime_ns==at.st.mtime_ns
end
-- the new archive TMP takes the place of the one that was read, or of nothing. A link that appeared there meanwhile gives
-- way to it, a file does not -> true | nil, reason
local function install(at,tmp)
  if at.st then
    if not unchanged(at) then return nil,"it was changed meanwhile" end
    return dfs.renameh(tmp,at.hold)
  end
  if dfs.renameh(tmp,at.hold,true) then return true end
  local now=at.hold:stat(true)
  if now and now.type~="l" then return nil,"it was made meanwhile" end
  return dfs.renameh(tmp,at.hold)
end
local function le(n,w) return string.pack("<I"..w,n&((1<<(8*w))-1)) end
return {accepts=function(a) return parse(a)~=nil end,
  run=function(S,a)
    local o=parse(a) if not o then vp.write(2,"zip: unsupported option\n") return 16 end
    local out={}
    local function w(s)
      out[#out+1]=s
    end
    local function flush()
      if #out>0 then
        local d=table.concat(out) out={}
        vp.write(1,d) -- (a failure is told when the archive is done: lib/rt/utilout.lua)
      end
    end
    local function warn(s) flush() vp.write(2,s) end
    -- an archive named - is streamed to standard output, as Info-ZIP does; its progress lines then go to standard error
    local stream=o.zip=="-"
    if stream then w=function(s) vp.write(2,s) end end
    local zipname=o.zip if not stream and not zipname:match("[^/]*%.[^/]*$") then zipname=zipname..".zip" end
    if o.stdin then
      local b={}
      while true do
        local d,e=vp.read(0)
        if not d then
          warn("\nzip error: Read error (the names on standard input: "..tostring(e)..")\n")
          return 11
        end
        if d=="" then
          break
        end b[#b+1]=d
      end
      for l in table.concat(b):gmatch("[^\n]+") do
        o.files[#o.files+1]=l
      end
    end
    local old,olddata,comment,front={},nil,"",""
    local at <close>,why = place(not stream and zipname)
    if not at and not stream then
      warn("zip error: Could not read archive "..zipname.." ("..why..")\n")
      return 11
    end
    local d0=at and at.data
    if d0 then
      local ents,c,damaged=Z.parse(d0)
      front=ents and not damaged and Z.front(d0,ents)
      if not front then
        warn("\nzip error: Zip file structure invalid ("..zipname..")\n")
        return 3
      end old=ents olddata=d0 comment=c
    end
    if #o.files==0 then warn("zip error: Nothing to do! ("..zipname..")\n") return 15 end
    local function excluded(name) for _,p in ipairs(o.x) do if Z.glob(p,name) then return true end end return false end
    local archive=at and at.st
    local rc=0
    local list={} -- {path=real path, name=stored name, st=stat}
    local function add(path,top)
      local st=dfs.stat(path,true) if not st then warn("\tzip warning: name not matched: "..path.."\n") rc=18 return end
      local name=path:gsub("/%.$","/") while name:find("/%./") do name=name:gsub("/%./+","/") end
      repeat local n0=name name=name:gsub("^%./+",""):gsub("^/+","") until name==n0
      if name=="." then name="" end
      if o.j then name=path:match("[^/]*/?$") end
      if st.type=="l" then local t=dfs.stat(path) if not t then warn("\tzip warning: name not matched: "..path.."\n") rc=18 return end st=t end
      if archive and st.dev==archive.dev and st.ino==archive.ino then return end
      if st.type=="d" then
        local dn=name:gsub("/+$","").."/"
        if not excluded(dn) and not excluded(dn:sub(1,-2)) then
          if not o.D and not (o.j) and dn~="/" then list[#list+1]={path=path,name=dn,st=st,dir=true} end
          if o.r then
            local ents=dfs.readdir((path:gsub("/+$","")))
            if ents then
              table.sort(ents,function(x,y)
                return x[1]<y[1]
              end)
              for _,e in ipairs(ents) do
                add((path:gsub("/+$","")).."/"..e[1])
              end
            else
              warn("\tzip warning: could not open for reading: "..path:gsub("/+$","").."\n") rc=18
            end
          end
        end
      elseif st.type=="f" then if not excluded(name) then list[#list+1]={path=path,name=name,st=st} end
      else warn("\tzip warning: ignoring special file: "..path.."\n") end end
    for _,f in ipairs(o.files) do add(f) end
    if #list==0 then warn("\nzip error: Nothing to do! ("..zipname..")\n") return 12 end
    -- entries: old ones not replaced first, then new
    local names={} for _,e in ipairs(list) do names[e.name]=true end
    local parts,cds,off,count={}, {}, 0, 0
    local function push(s) parts[#parts+1]=s off=off+#s end
    push(front) -- (a self-extractor stays one, as with Info-ZIP: the offsets count from the start of the file)
    for _,e in ipairs(old) do if not names[e.name] then
      local p=e.lho+1 local nl,xl=string.unpack("<I2I2",olddata,p+26) local len=30+nl+xl+e.csize
      -- Bit 3 puts the CRC and sizes after the data, with an optional signature.
      if e.flags&8~=0 then
        local descriptor=string.pack("<I4I4I4",e.crc,e.csize,e.usize)
        local at=p+len
        if olddata:sub(at,at+15)=="PK\7\8"..descriptor then len=len+16
        elseif olddata:sub(at,at+11)==descriptor then len=len+12
        else warn("zip error: Invalid data descriptor for "..e.name.."\n") return 3 end
      end
      local newcd=e.cd:sub(1,42)..le(off,4)..e.cd:sub(47)
      push(olddata:sub(p,p+len-1)) cds[#cds+1]=newcd count=count+1 end end
    local oldn={} for _,e in ipairs(old) do oldn[e.name]=true end
    for _,e in ipairs(list) do
      local content=""
      if not e.dir then
        local c,er=Z.readfile(e.path)
        if not c then
          -- The old member was left out of parts. Stop before replacing the archive.
          if oldn[e.name] then warn("zip error: Could not read replacement "..e.path.." ("..er..")\n") return 11 end
          warn("\tzip warning: could not open for reading: "..e.path.."\n") rc=18
          goto skip
        end
        content=c
      end
      do
        if #content>(1<<30) then warn("zip error: file too large for the built-in zip: "..e.path.."\n") return 4 end
        local method,data,crc=0,content,dgz.crc32(content)
        if #content>0 and o.level>0 then local c,x=dgz.deflate_str(content,o.level) if c and #c<#content then method=8 data=c end end
        local mt=e.st.mtime_s local tm,dt=Z.time2dos(mt)
        local unixmode=(e.st.fullmode or ((e.dir and 0x4000 or 0x8000)|e.st.mode))
        local flags=e.name:find("[\128-\255]") and 0x800 or 0
        local need=method==8 and 20 or 10 if e.dir then need=10 end
        local extra_l,extra_c="",""
        -- (the UT field holds 32 bits with a sign; a later or earlier time has only the DOS one)
        if not o.X and mt>=-0x80000000 and mt<=0x7fffffff then
          extra_l="UT"..le(9,2)..string.char(3)..le(mt,4)..le(mt,4) extra_c="UT"..le(5,2)..string.char(1)..le(mt,4) extra_l=extra_l:gsub("^UT",string.char(0x55,0x54)) extra_c=extra_c:gsub("^UT",string.char(0x55,0x54))
        end
        local hdr="PK\3\4"..le(need,2)..le(flags,2)..le(method,2)..le(tm,2)..le(dt,2)..le(crc,4)..le(#data,4)..le(#content,4)..le(#e.name,2)..le(#extra_l,2)..e.name..extra_l
        local lho=off push(hdr..data)
        local ea=(unixmode<<16)|(e.dir and 0x10 or 0)
        cds[#cds+1]="PK\1\2"..le(0x031E,2)..le(need,2)..le(flags,2)..le(method,2)..le(tm,2)..le(dt,2)..le(crc,4)..le(#data,4)..le(#content,4)..le(#e.name,2)..le(#extra_c,2)..le(0,2)..le(0,2)..le(0,2)..le(ea,4)..le(lho,4)..e.name..extra_c
        count=count+1
        if not o.q then
          local pct=#content>0 and math.floor((#content-#data)*100/#content+0.5) or 0
          if method==0 then pct=0 end
          w(string.format("  %s: %s (%s %d%%)\n",oldn[e.name] and "updating" or "adding",e.name,method==8 and "deflated" or "stored",pct)) end
      end
      ::skip::
    end
    local cdstart=off local cdbytes=table.concat(cds)
    if count>0xFFFE or off+#cdbytes>0xFFFFFFF0 then warn("zip error: archive too large for the built-in zip (zip64)\n") return 4 end
    push(cdbytes)
    push("PK\5\6"..le(0,2)..le(0,2)..le(count,2)..le(count,2)..le(#cdbytes,4)..le(cdstart,4)..le(#comment,2)..comment)
    if stream then
      flush() local all=table.concat(parts) local pos=1
      while pos<=#all do
        local ok=vp.write(1,all:sub(pos,pos+(1<<20)-1))
        if not ok then
          warn("zip error: Output file write failure (write error on zip file)\n")
          return 14
        end pos=pos+(1<<20)
      end
      return rc end
    -- the new archive is renamed over the old one, over the file a link led to, as Info-ZIP does. With a policy,
    -- writing that file is asked about first, and the new file beside it as one that is made (h:temp would not ask)
    local dst,e=at.hold,at.why
    local ok,fd,tmp=dst,nil,nil
    if ok then ok,e=dst:claim() end
    if ok then
      local _,base=dst:info()
      tmp,e=dst:sibling(base:sub(1,230)..".dsh"..math.random(1000000)..".tmp")
    end
    if tmp then fd,e=tmp:open("wx",384) end
    if not fd then warn("zip error: Could not create output file ("..tostring(e)..")\n") return 15 end
    local function done(failed)
      if failed then tmp:unlink() end
      tmp:close()
      if failed then warn("zip error: "..failed.."\n") end
    end
    local all=table.concat(parts)
    local pos=1
    while pos<=#all do
      if not vp.write(fd,all:sub(pos,pos+(1<<20)-1)) then
        dfs.closefd(fd) done("Output file write failure (write error on zip file)")
        return 14
      end pos=pos+(1<<20)
    end
    local um=vp.umask(0) vp.umask(um) dfs.fchmod(fd,archive and archive.mode&511 or 438&~(um or 18))
    -- (a failed close is a failed write: the old archive stays)
    if not dfs.closefd(fd) then done("Output file write failure (write error on zip file)") return 14 end
    ok,e=install(at,tmp)
    if not ok then done("Could not replace archive "..zipname.." ("..tostring(e)..")") return 15 end
    done()
    flush() return rc end}

-- SPDX-License-Identifier: MIT
-- unzip: Info-ZIP-style extractor, supported: -v -l -t -p -o -n -q -qq -j -d DIR -x PATTERNS, member patterns; stored and deflate entries.
-- Everything else (-Z, -a, -L, -f, -u, -P, zip64, Deflate64, encrypted, multi-disk) -> real unzip. Messages follow Info-ZIP 6.00.
-- Safety: leading '/' is stripped, ".." components are skipped with a warning, existing symlinks are never written through:
-- an entry whose path below the extraction directory passes a symbolic link (one already there, or one this archive made) is
-- skipped, files are created anew (O_EXCL) after the old one is unlinked, and a directory is never removed.
local R,NAME=...
-- a name as shown: control bytes as ^X (Info-ZIP does the same), so a listing cannot drive the terminal
local function vis(s) return (s:gsub("[%c\127]",function(c) return "^"..string.char((c:byte()+64)%128) end)) end
-- the comment of the archive, up to a NUL as Info-ZIP shows it: the same, with its lines and tabs
local function remark(s)
  s=s:match("^[^%z]*"):gsub("\r+\n","\n")
  return (s:gsub("[^\n\t]+",vis))
end
local Z=vp.libload((DSH_LIB or ".").."/cmd/_zip.lua",_ENV)()
local dgz=package.preload["dgz"]("dgz") local dfs=require "dfs"
local function parse(a)
  local o={files={},x={}} local i=2 local mode="files"
  while a[i] do local x=a[i]
    if x=="--" then for j=i+1,#a do o.files[#o.files+1]=a[j] end break end
    if x:sub(1,1)=="-" and #x>1 and mode~="x" or (x:sub(1,1)=="-" and #x>1 and mode=="x") then
      if x=="-x" then mode="x"
      elseif x=="-d" then i=i+1 o.dir=a[i] if not o.dir then return nil end
      elseif x:sub(1,2)=="-d" and #x>2 then o.dir=x:sub(3)
      else for k=2,#x do local c=x:sub(k,k)
          if c=="l" then o.l=true elseif c=="t" then o.t=true elseif c=="p" then o.p=true elseif c=="o" then o.o=true elseif c=="n" then o.n=true
        elseif c=="v" then
          o.v=true
          o.l=true
        elseif c=="q" then
          o.q=(o.q or 0)+1
        elseif c=="j" then
          o.j=true
        elseif c=="d" then
          local rest=x:sub(k+1)
          if rest=="" then
            i=i+1 o.dir=a[i]
          else
            o.dir=rest
          end
          if not o.dir then
            return nil
          end
          break
          else return nil end end end
    else if mode=="x" then o.x[#o.x+1]=x else o.files[#o.files+1]=x end end
    i=i+1 end
  if #o.files==0 then return nil end
  o.zip=table.remove(o.files,1) return o end
local function ratio(size,packed)
  if size==0 then return 0 end
  return math.floor(100*(size-packed)/size+0.5)
end

local function verbose(ents,selected,q,w)
  if q<=1 then
    w(" Length   Method    Size  Cmpr    Date    Time   CRC-32   Name\n")
    w("--------  ------  ------- ---- ---------- ----- --------  ----\n")
  end
  local total,packed,n=0,0,0
  for _,e in ipairs(ents) do
    if selected(e.name) then
      local method="Stored"
      if e.method==8 then
        local level=(e.flags>>1 & 3)+1
        method="Defl:"..("NXFS"):sub(level,level)
      elseif e.method~=0 then
        method=string.format("Unk:%02d",e.method)
      end
      w(string.format("%8d  %-6s  %7d %3d%% %s %08x  %s\n",e.usize,method,e.csize,
        ratio(e.usize,e.csize),Z.dos2str(e.date,e.time),e.crc,vis(e.name)))
      total=total+e.usize
      packed=packed+e.csize
      n=n+1
    end
  end
  if q<=1 then
    w("--------          -------  ---                            -------\n")
    w(string.format("%8d          %7d %3d%%                            %d file%s\n",
      total,packed,ratio(total,packed),n,n==1 and "" or "s"))
  end
  return n
end

return {accepts=function(a) return parse(a)~=nil end,
  run=function(S,a)
    local o=parse(a) if not o then vp.write(2,"unzip: unsupported option\n") return 10 end
    local out={}
    local function w(s)
      out[#out+1]=s
    end
    local function flush()
      if #out>0 then
        local d=table.concat(out) out={}
        local ok,e,en=vp.write(1,d)
        if not ok and en==32 then
          error({k="exit",n=141},0)
        end
      end
    end
    local err=function(s) flush() vp.write(2,s) end
    local path=o.zip local data
    for _,cand in ipairs{o.zip,o.zip..".zip",o.zip..".ZIP"} do data=Z.readfile(cand) if data then path=cand break end end
    if not data then err(string.format("unzip:  cannot find or open %s, %s.zip or %s.ZIP.\n",o.zip,o.zip,o.zip)) return 9 end
    local ents,comment,damaged=Z.parse(data)
    if not ents then
      if comment=="zip64" then
        err(R.need("hints_util").call(R.cur, "unzip", {}, "a zip64 archive"))
        return 2
      end
      if (o.q or 0)==0 then w("Archive:  "..path.."\n") end local emit=o.t and w or err
      emit(string.format("  End-of-central-directory signature not found.  Either this file is not\n  a zipfile, or it constitutes one disk of a multi-part archive.  In the\n  latter case the central directory and zipfile comment will be found on\n  the last disk(s) of this archive.\nunzip:  cannot find zipfile directory in one of %s or\n        %s.zip, and cannot find %s.ZIP, period.\n",path,path,path,path)) flush()
      return 9
    end
    local function selected(name)
      if #o.files>0 then local m=false for _,p in ipairs(o.files) do if Z.glob(p,name) then m=true break end end if not m then return false end end
      for _,p in ipairs(o.x) do if Z.glob(p,name) then return false end end return true end
    local status=0
    -- (Info-ZIP's words and status; the entries before the damaged one are dealt with)
    local function tell()
      err(string.format("error:  expected central file header signature not found (file #%d).\n",damaged))
      return 3
    end
    -- unmatched member patterns
    local missing=false
    for _,p in ipairs(o.files) do
      local hit=false
      for _,e in ipairs(ents) do
        if Z.glob(p,e.name) then
          hit=true
          break
        end
      end
      if not hit then
        if not o.l then
          err("caution: filename not matched:  "..p.."\n")
        end missing=true
      end
    end
    local q=o.q or 0
    if o.l then
      if q==0 then w("Archive:  "..path.."\n") if comment~="" then w(remark(comment).."\n") end end
      if o.v then
        local n=verbose(ents,selected,q,w)
        flush()
        return damaged and tell() or n==0 and missing and 11 or 0
      end
      if q<=1 then w("  Length      Date    Time    Name\n---------  ---------- -----   ----\n") end
      local tot,n=0,0
      for _,e in ipairs(ents) do
        if selected(e.name) then
          tot=tot+e.usize n=n+1 w(string.format("%9d  %s   %s\n",e.usize,Z.dos2str(e.date,e.time),vis(e.name)))
        end
      end
      if damaged then return tell() end
      if q<=1 then w("---------                     -------\n"..string.format("%9d                     %d file%s\n",tot,n,n==1 and "" or "s")) end
      flush() if n==0 and missing then return 11 end return 0 end
    if q==0 then if not o.p then w("Archive:  "..path.."\n") end end
    if damaged then tell() end
    local dir=o.dir local made={}
    local function mkdirp(p) if made[p] or p=="" or p=="." then return true end
      local ok=dfs.stat(p) if ok then made[p]=true return true end
      local parent=p:match("^(.*)/[^/]+/?$") if parent and parent~="" then mkdirp(parent) end
      local h <close> = dfs.hold(p,false) made[p]=true return h and h:mkdir(511,true) end
    if dir and not o.t and not o.p then
      local st=dfs.stat(dir)
      if st and st.type~="d" then
        err("checkdir:  cannot create extraction directory: "..dir.."\n           File exists\n") flush()
        return 2
      end
      if not st then
        local r,e=dfs.mkdir(dir:gsub("/+$",""),511)
        if not r then
          err("checkdir:  cannot create extraction directory: "..dir.."\n           "..tostring(e).."\n") flush()
          return 2
        end
      end
    end
    local skipall,overall=false,false
    local nmatch=0
    local umask do local u=vp.umask(0) vp.umask(u) umask=u or 18 end
    local links={}
    -- the first of the first n components of parts (below the extraction directory) that is a symbolic link
    local base=dir and (dir:gsub("/+$","")) or nil
    local function throughlink(parts,n) local p=base
      for k=1,n do p=p and (p.."/"..parts[k]) or parts[k] local st=dfs.stat(p,true) if not st then return nil end if st.type=="l" then return p end end end
    local function linkwarn(name,l) err(string.format("warning:  skipped %s: %s is a symbolic link\n",name,l)) status=1 end
    for number,e in ipairs(ents) do if selected(e.name) then nmatch=nmatch+1
      local name=e.name
      local isdir=name:sub(-1)=="/"
      local cdata,ce,content,crc
      if name:find("%z") then err(string.format("   skipping: %s  the name holds a NUL byte\n",vis(name))) status=2 goto cont end
      if not isdir then cdata,ce=Z.local_data(data,e)
        if not cdata then
          if ce=="badlocal" then ce=string.format("file #%d:  bad zipfile offset (local header sig):  %d",number,e.lho)
          else ce="unzip: "..path..": "..ce end
          err(ce.."\n") status=2 goto cont
        end
      end
      if e.flags&1==1 then err(string.format("   skipping: %-22s  unable to get password\n",vis(name))) status=1 goto cont end
      if isdir then content="" crc=0
      elseif e.method==0 then content=cdata crc=dgz.crc32(cdata)
    elseif e.method==8 then
      local c,x=dgz.inflate_str(cdata,e.usize)
      if not c and tostring(x):find("^out of memory") then
        err(string.format("unzip: %s: %s\n",vis(name),x)) status=2
        goto cont
      elseif not c then
        err(string.format("  error:  invalid compressed data to inflate %s\n",vis(name))) status=2
        goto cont
      end content,crc=c,x
      else err(string.format("   skipping: %-22s  unsupported compression method %d\n",vis(name),e.method)) status=1 goto cont end
      if not isdir and (crc~=e.crc or #content~=e.usize) then
        if o.t then
          w(string.format("    testing: %-22s   bad CRC %08x  (should be %08x)\n",vis(name),crc,e.crc))
        else
          w(string.format("%s   bad CRC %08x  (should be %08x)\n",string.format("  inflating: %-22s",vis(name)),crc,e.crc))
        end status=2
        goto cont
      end
      if o.t then if q==0 then w(string.format("    testing: %-22s   OK\n",vis(name))) end goto cont end
      if o.p then if not isdir then w(content) end goto cont end
      do local rel=name:gsub("^/+","")
        local parts={} local skipped=false for c in rel:gmatch("[^/]+") do if c==".." then skipped=true elseif c~="." then parts[#parts+1]=c end end
        if skipped then w(string.format("warning:  skipped \"../\" path component(s) in %s\n",vis(name))) status=1 end
        if name:sub(1,1)=="/" then err("warning:  stripped absolute path spec from "..vis(name).."\n") status=1 end
        if #parts==0 then goto cont end
        if o.j then if isdir then goto cont end parts={parts[#parts]} end
        local target=table.concat(parts,"/") if isdir then target=target.."/" end
        if dir then target=dir:gsub("/+$","").."/"..target end
        local is_link=e.mode and (e.mode&0xF000)==0xA000
        do local l=throughlink(parts,isdir and #parts or #parts-1) if l then linkwarn(name,l) goto cont end end
        if isdir then
          local d=target:sub(1,-2) local existed=dfs.stat(d,true)
          if existed then
            if existed.type~="d" then
              err(string.format("checkdir error:  %s exists but is not directory\n                 unable to process %s.\n",vis(d),vis(name)))
              status=2
            end
            goto cont
          end
          if not mkdirp(d) then err("checkdir error:  cannot create "..vis(d).."\n") status=2 goto cont end
          if q==0 then w("   creating: "..vis(target).."\n") end
          if e.mode then dfs.chmod(d,(e.mode&511)&~umask|192) end
          goto cont end
        local par=target:match("^(.*)/[^/]+$") if par then mkdirp(par) end
        -- (the hold of a file that is replaced is the one the new file is made through)
        local kept <close> = setmetatable({},{__close=function(t) if t.h then t.h:close() end end})
        local ex=dfs.stat(target,true)
        if ex then
          if o.n or skipall then goto cont end
          if not o.o and not overall then
            -- the reply is a line from stdin (a pipe or the terminal): y n A N r; anything else asks again, EOF is [N]one
            -- [r]ename reads one more line, the new name below the extraction directory, and the checks above run again for it
            local ans
            local function readline()
              local l={}
              while true do
                local c=vp.read(0,1)
                if not c or c=="" then
                  break
                end
                if c=="\n" then
                  l[#l+1]=c
                  break
                end l[#l+1]=c
              end
              return table.concat(l)
            end
            repeat
              err("replace "..vis(target).."? [y]es, [n]o, [A]ll, [N]one, [r]ename: ")
              local line=readline()
              if line=="" then err(" NULL\n(EOF or read error, treating as \"[N]one\" ...)\n") skipall=true status=1 ans="eof"
              else ans=line:match("^%s*(%S)")
                if ans=="r" then
                  local nparts
                  repeat
                    err("new name: ")
                    local nl=readline()
                    if nl=="" then err(" NULL\n(EOF or read error, treating as \"[N]one\" ...)\n") skipall=true status=1 ans="eof" break end
                    nparts={} for c in nl:gsub("\n$",""):gmatch("[^/]+") do if c~=".." and c~="." then nparts[#nparts+1]=c end end
                    if #nparts==0 then nparts=nil end
                  until nparts
                  if ans=="r" then
                    parts=nparts target=table.concat(parts,"/") if dir then target=dir:gsub("/+$","").."/"..target end
                    local l=throughlink(parts,#parts-1) if l then linkwarn(name,l) goto cont end
                    local par=target:match("^(.*)/[^/]+$") if par then mkdirp(par) end
                    ex=dfs.stat(target,true)
                    if not ex then ans="renamed" else ans=nil end
                  end
                elseif ans~="y" and ans~="n" and ans~="A" and ans~="N" then err("error:  invalid response ["..line:gsub("\n$","").."]\n") ans=nil end end
            until ans
            if ans=="eof" then goto cont end
            if ans=="N" then skipall=true end
            if ans=="n" or ans=="N" then goto cont end
            if ans=="A" then overall=true end
          end
          if ex then
            if ex.type=="d" then err(string.format("error:  cannot create %s\n        Is a directory\n",vis(target))) status=1 goto cont end
            -- (a link is asked about now and replaced at the end)
            local ue
            kept.h,ue=dfs.hold(target,false)
            local ok=kept.h
            if ok and is_link then ok,ue=ok:claim() elseif ok then ok,ue=ok:renew() end
            if not ok then
              err(string.format("error:  cannot create %s\n        %s\n",vis(target),tostring(ue))) status=1
              goto cont
            end
          end
        end
        if is_link then
          links[#links+1]={target,content,parts,name}
          if q==0 then
            w(string.format("  inflating: %-22s  -> %s \n",vis(target),vis(content)))
          end
          goto cont
        end
        local h,oe=kept.h
        if not h then
          h,oe=dfs.hold(target,false)
          kept.h=h
        end
        local fd
        if h then fd,oe=h:open("wx",438) end
        if not fd then
          err(string.format("error:  cannot create %s\n        %s\n",vis(target),tostring(oe))) status=1
          goto cont
        end
        local pos,wrote=1,true
        while wrote and pos<=#content do
          wrote=vp.write(fd,content:sub(pos,pos+(1<<20)-1))
          pos=pos+(1<<20)
        end
        if q==0 then w(string.format("%s: %-22s  \n",e.method==0 and " extracting" or "  inflating",vis(target))) end
        if e.mode then dfs.fchmod(fd,(e.mode&511)&~umask) end
        -- (some file systems tell a failed write only when the file is closed)
        local closed=vp.close(fd)
        if not wrote or not closed then err("error: write error\n") status=1 end
        h:utime(math.floor(e.mtime or Z.dos2time(e.date,e.time)))
      end
      ::cont::
      if #out>8192 then flush() end
    end end
    if #links>0 then if q==0 then w("finishing deferred symbolic links:\n") end
      -- made one after another: each is checked again, as an earlier one may now lie in its path
      for _,l in ipairs(links) do local through=throughlink(l[3],#l[3]-1) local st=not through and dfs.stat(l[1],true)
        if through then linkwarn(l[4],through)
        elseif st and st.type=="d" then err(string.format("error:  cannot create %s\n        Is a directory\n",vis(l[1]))) status=1
        else
          local h <close>,se=dfs.hold(l[1],false)
          local ok=h
          if ok and st then ok,se=h:unlink() end
          if ok then ok,se=h:symlink(l[2]) end
          if not ok then
            err(string.format("error:  cannot create %s\n        %s\n",vis(l[1]),tostring(se))) status=1
          elseif q==0 then
            w(string.format("  %-22s -> %s\n",vis(l[1]),vis(l[2])))
          end
        end
      end
    end
    if damaged then status=3 end
    if nmatch==0 and #o.files>0 and status==0 then flush() return 11 end
    if o.t and q<2 then
      if status==0 then
        w("No errors detected in compressed data of "..path..".\n")
      else
        w("At least one error was detected in "..path..".\n")
      end
    end
    flush() if missing and status==0 then return 11 end return status end}

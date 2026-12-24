-- SPDX-License-Identifier: MIT
-- zstd / unzstd / zstdcat (lib/cmd/unzstd.lua and zstdcat.lua load this file): compress and decompress (-1..-19, -d, -c, -f, -k, --rm, -q, -t, -o FILE, -T N ignored: one thread).
-- On the vendored libzstd (lib/ only). Not supported -> external zstd: -l, -v, -b, --train, -D, --long, --ultra, --fast, --adapt,
-- -r, --format, --patch-from, --no-check and everything else. Messages follow zstd 1.5.7 (stderr, no progress bar).
local R,NAME=...
local dzs=require "dzs" local dfs=require "dfs"
local function parse(a,name)
  local o={level=3,files={}} local i=2
  if name=="unzstd" then o.d=true elseif name=="zstdcat" then o.d=true o.c=true o.f=true end
  local function val() i=i+1 return a[i] end
  while a[i] do local x=a[i]
    if x=="--" then for j=i+1,#a do o.files[#o.files+1]=a[j] end break
    elseif x=="-" then o.files[#o.files+1]="-"
    elseif x:sub(1,2)=="--" then local nm,eq,v=x:match("^%-%-([^=]+)(=?)(.*)$")
      if nm=="decompress" or nm=="uncompress" then o.d=true elseif nm=="stdout" then o.c=true elseif nm=="force" then o.f=true elseif nm=="keep" then o.rm=false
      elseif nm=="rm" then o.rm=true elseif nm=="quiet" then o.q=true elseif nm=="test" then o.t=true o.d=true elseif nm=="compress" then o.d=false
      elseif nm=="fast" or nm=="ultra" or nm=="long" or nm=="adapt" or nm=="train" then return nil
      elseif nm=="threads" then if eq=="" then i=i+1 end elseif nm=="output" or nm=="o" then o.out=eq~="" and v or val() if not o.out then return nil end
      elseif nm=="no-progress" or nm=="sparse" or nm=="no-sparse" or nm=="single-thread" then
      elseif nm=="check" then elseif nm=="no-check" then return nil
      else return nil end
      if eq=="=" and nm~="threads" and nm~="output" and nm~="o" then return {badvalue=nm} end
    elseif x:sub(1,1)=="-" then local k=2
      while k<=#x do local c=x:sub(k,k)
        if c=="d" then o.d=true elseif c=="z" then o.d=false elseif c=="c" then o.c=true elseif c=="f" then o.f=true elseif c=="k" then o.rm=false
        elseif c=="q" then o.q=true elseif c=="t" then o.t=true o.d=true
        elseif c:match("%d") then local n=x:match("^%d+",k) o.level=tonumber(n) k=k+#n-1 if o.level<1 or o.level>19 then return nil end
        elseif c=="T" then
          local n=x:match("^%d+",k+1)
          if n then k=k+#n
          elseif k==#x and a[i+1] and a[i+1]:match("^%d+$") then i=i+1
          else return nil end
        elseif c=="o" then local rest=x:sub(k+1) o.out=rest~="" and rest or val() if not o.out then return nil end k=#x
        else return nil end
        k=k+1 end
    else o.files[#o.files+1]=x end
    i=i+1 end
  -- zstd also reads these formats.
  for _,f in ipairs(o.files) do
    if f:match("%.[gx]z$") or f:match("%.lzma$") or f:match("%.lz4$") or f:match("%.t[gx]z$") or f:match("%.tlz$") then
      return nil
    end
  end
  return o end
local function human(n)
  local u,v="B",n
  if n>=1<<30 then u,v="GiB",n/(1<<30) elseif n>=1<<20 then u,v="MiB",n/(1<<20) elseif n>=1<<10 then u,v="KiB",n/(1<<10) end
  if u=="B" then return string.format("%6d %s",n,u) end
  return string.format("%6s %s",v>=100 and string.format("%.0f",v) or v>=10 and string.format("%.1f",v) or string.format("%.2f",v),u) end
local function mk(name) return {accepts=function(a) return parse(a,name)~=nil end,
  run=function(S,a)
    local o=parse(a,name) if not o then vp.write(2,name..": unsupported option and no external zstd\n") return 1 end
    if o.badvalue then vp.write(2,name..": --"..o.badvalue.." takes no argument\n") return 1 end
    local say=function(m) if not o.q then vp.write(2,m) end end
    local status=0
    local stdout_tty=vp.isatty(1)
    local function say_err(m) vp.write(2,(m:gsub("^[%w]+: ","zstd: ",1))) end
    local nfiles=#o.files local totin,totout,ndone=0,0,0
    local files=o.files if #files==0 then files={"-"} end
    -- -o FILE with several inputs: one output for all of them (frames concatenated), as zstd 1.5.7; without -f it
    -- refuses (zstd asks), and the inputs are never removed then (--rm is ignored, zstd calls it destructive)
    local multi=o.out and o.out~="-" and #files>1 and not o.t and not o.c
    local mfd
    if multi then
      if not o.f then
        if o.q then vp.write(2,"Concatenating multiple processed inputs into a single output loses file metadata. \nAborting. \n")
      else
        vp.write(2,"zstd: WARNING: all input files will be processed and concatenated into a single output file: "..o.out.." \nThe concatenated output CANNOT regenerate original file names nor directory structure. \nAborting... \n")
      end
        return 1 end
      say("zstd: WARNING: all input files will be processed and concatenated into a single output file: "..o.out.." \nThe concatenated output CANNOT regenerate original file names nor directory structure. \n"..(o.rm and "Since it's a destructive operation, input files will not be removed. \n" or ""))
      o.rm=false end
    for _,f in ipairs(files) do
      local infd,outfd,outname,size,inmode,spec=nil,nil,nil,nil,nil,nil
      -- the held name of a new output file: what is there is replaced, and a failed output removed, through it
      local new <close> = setmetatable({},{__close=function(t) if t.held then t.held:close() end end})
      local st
      if f=="-" then infd=0 else
        local link=dfs.stat(f,true)
        if link and link.type=="l" and not o.f then
          say("Warning : "..f.." is a symbolic link, ignoring \n") status=1 goto continue
        end
        st=dfs.stat(f)
        if not st then say_err(name..": can't stat "..f.." : No such file or directory -- ignored \n") status=1 goto continue end
        if st.type=="d" then say_err(name..": "..f.." is a directory -- ignored \n") status=1 goto continue end
        if st.type=="f" then size=st.size inmode=st.mode&511 end
      end
      if o.t then outfd=-1 elseif o.c or (f=="-" and not o.out) then outfd=1
      else
        if o.out then outname=o.out
      elseif o.d then
        if f:match("%.zst$") then
          outname=f:sub(1,-5)
        elseif f:match("%.tzst$") then
          outname=f:sub(1,-6)..".tar"
        else
          say_err(name..": "..f..": unknown suffix (.zst expected) -- ignored \n") status=1
          goto continue
        end
        else outname=f..".zst" end
        if outname=="-" then outfd=1 outname=nil end
      end
      if st then
        -- Both inferred names and explicit outputs can refer to the input.
        local ost=outname and dfs.stat(outname)
        if ost and ost.dev==st.dev and ost.ino==st.ino then
          say_err(name..": Refusing to open an output file which will overwrite the input file \n") status=1
          goto continue
        end
        local e infd,e=vp.open(f,"r") if not infd then say_err(name..": "..f..": "..tostring(e).."\n") status=1 goto continue end
        st=dfs.fstat2(infd) or st end
      if outname then
        if mfd then outfd=mfd else
        if dfs.stat(outname,true) and not o.f then
          say_err(name..": "..outname.." already exists; overwrite (y/n) ? Not overwritten  \n \n") status=1
          if infd>2 then
            vp.close(infd)
          end
          goto continue
        end
        -- made anew, private, never through a link (-f unlinks what was there, not a directory); the input's mode
        -- is copied once the output is complete
        local ex=o.f and dfs.stat(outname,true)
        -- a FIFO, device or socket (also through a link: /dev/stdout) is written in place, never removed
        local tg=ex and dfs.stat(outname) spec=tg and tg.type~="f" and tg.type~="d" and tg.type~="l"
        if ex and (outname:match("^/dev/") or outname:match("^/proc/")) then spec=true end
        local e
        if spec then outfd,e=vp.open(outname,"w")
        else
          new.held,e=dfs.hold(outname,false)
          local ok=new.held
          -- with a policy, removing the old file is asked first as a write of that name (lib/rt/cmdguard.lua)
          if ok and ex and ex.type~="d" then ok,e=new.held:renew() end
          if ok then outfd,e=new.held:open("wx",384) end
        end
        if not outfd then
          say_err(name..": "..outname..": "..tostring(e).."\n") status=1
          if infd>2 then
            vp.close(infd)
          end
          goto continue
        end
        if multi then mfd=outfd end end
      end
      do
        if outfd==1 and stdout_tty and not o.d and not o.f then
          say_err(name..": stdout is a console, aborting\n") status=1
          if infd>2 then
            vp.close(infd)
          end
          goto continue
        end
        local r1,r2,r3,r4
        if o.d then r1,r2,r3,r4=dzs.decompress(infd,outfd,o.f and o.c) else r1,r2,r3,r4=dzs.compress(infd,outfd,o.level,size) end
        if r1 and outfd and outfd>2 and outfd~=mfd and not o.t and not spec then
          local ok,e,en
          if inmode then ok,e,en=dfs.zstdmeta(outfd,infd)
          else ok,e,en=dfs.fchmod(outfd,0x1b6&~(vp.umask() or 18)) end
          if not ok then r1=nil r2="write" r3=tostring(e) r4=en end
        end
        if infd>2 then vp.close(infd) end
        if outfd and outfd>2 and outfd~=mfd then local ok,e=vp.close(outfd) if r1 and not ok then r1=nil r2="write" r3=tostring(e) r4=0 end end
        if not r1 then
          if r4==32 then error({k="exit",n=141},0) end
          if new.held and not mfd then new.held:unlink() end
          local nm=(f=="-") and "/*stdin*\\" or f
          if r2=="format" then say_err(name..": "..nm..": unsupported format \n")
          elseif r2=="data" then say_err(name..": "..nm.." : Data corruption detected \n")
          elseif r2=="eof" then vp.write(2,nm.." : Read error (39) : premature end \n")
          elseif r2=="write" then say_err(name..": "..(outname or "/*stdout*\\")..": "..tostring(r3).." \n")
          else say_err(name..": "..nm..": "..tostring(r3).." \n") end
          status=1
        else
          if o.d then
            if not o.c and not o.q or o.t and not o.q then if outfd~=1 then say_err(string.format("%-20.20s: %d bytes \n",(o.t and f or f),r1)) end end
          elseif outname and not o.q then
            totin=totin+r1 totout=totout+r2 ndone=ndone+1
            if nfiles<=1 then
              if r1==0 then say_err(string.format("%-20.20s :  (%s => %s, %s) \n",f,human(r1),human(r2),outname))
              else say_err(string.format("%-20.20s :%6.2f%%   (%s => %s, %s) \n",f,r2*100/r1,human(r1),human(r2),outname)) end end end

          -- --rm removes the input: with a policy, asked first as a write of that name; denied, it stays
          if o.rm and outname and f~="-" and not o.t then
            local h <close>,ae=dfs.hold(f,false)
            local ok
            local other=h and R.need("usedinput")(h,st)
            if other then ae="file "..other.." meanwhile -- not removed"
            elseif h then ok,ae=h:unlink() end
            if not ok then say_err(name..": "..f..": "..tostring(ae).."\n") status=1 end
          end
        end
      end
      ::continue::
    end
    if mfd then
      dfs.fchmod(mfd,0x1b6&~(vp.umask() or 18))
      local ok,e=vp.close(mfd)
      if not ok then say_err(name..": "..o.out..": "..tostring(e).." \n") status=1 end
    end
    if nfiles>1 and ndone>0 and not o.q and not o.d then
      local function h3(n) local t=human(n) local v,u=t:match("^(%s*[%d%.]+) (%a+)$") return string.format("%6s %3s",v:gsub("^%s+",""),u) end
      vp.write(2,string.format("%3d files compressed : %.2f%% (%s => %s)\n",ndone,totin>0 and totout*100/totin or 100,h3(totin),h3(totout))) end
    return status end} end
return mk(NAME)

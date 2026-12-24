-- SPDX-License-Identifier: MIT
-- Prepare named archives in the isolated tar child. Leave pipes, explicit
-- filters and creation to the native applet, including its option parsing.
local R = ...
local function archive(a)
  local read, index, prefix, listing
  local compressed, compression = {}, nil
  local i = 2
  while i <= #a do
    local x = a[i]
    if x == "--" then break end
    if x == "--extract" or x == "--get" or x == "--list" then
      read = true
      listing = x == "--list"
    elseif x == "--strip-components" or x == "--directory" then i = i+1
    elseif x:match("^%-%-strip%-components=") or x:match("^%-%-directory=") then
    elseif x:match("^%-%-file=.") then
      if index then return end
      index, prefix = i, "--file="
    elseif x == "--file" then
      if index then return end
      i = i+1
      index = i
    elseif x:sub(1,1) == "-" or i == 2 then
      local attached = x:match("^%-[txvpomOkhzjJ]*f.")
      local flags = x:gsub("^%-", "")
      if attached then
        if index then return end
        index, prefix = i, attached:sub(1,-2)
        flags = prefix:sub(2,-2)
      end
      if flags:find("[^txvpfComOkhzjJ]") then return end
      local option = flags:match("[zjJ]")
      if option then
        if compression or select(2, flags:gsub("[zjJ]", "")) ~= 1 then return end
        compression = option
        compressed[#compressed+1] = i
      end
      if flags:find("[tx]") then
        read = true
        listing = flags:find("t")
      end
      for flag in flags:gmatch("[fC]") do
        i = i+1
        if flag == "f" then
          if index then return end
          index = i
        end
      end
    else break end
    i = i+1
  end
  if read and index and a[index] and i <= #a+1 then
    local path = a[index]:sub(1+#(prefix or ""))
    if path ~= "-" then return index, path, prefix or "", i, listing, compressed, compression end
  end
end

local zero = string.rep("\0", 512)
local function field(h, start, n, value)
  return h:sub(1,start-1)..value..h:sub(start+n)
end

local function sum(h)
  local n = 8*32
  for i = 1,512 do
    if i < 149 or i > 156 then n = n+h:byte(i) end
  end
  return n
end

local function header(h, kind, size)
  h = field(h, 125, 12, string.format("%011o\0", size))
  h = field(h, 157, 1, kind)
  return field(h, 149, 8, string.format("%06o\0 ", sum(h)))
end

local function octal(s)
  return tonumber(s:match("^[ ]*([0-7]+)[%z ]*$") or "", 8)
end

local function padded(s)
  return s..zero:sub(1,(-#s)%512)
end

local function record(key, value)
  local body = " "..key.."="..value.."\n"
  local n = #body+1
  while n ~= #body+#tostring(n) do n = #body+#tostring(n) end
  return n..body
end

local function paxfields(data, opts)
  local fields, kept, invalid = {}, {}, nil
  local i = 1
  -- Zeros after the last record are padding.
  while i <= #data and data:byte(i) ~= 0 do
    local n, key, start = data:match("^(%d+) ([^=\n]+)=()",i)
    n = tonumber(n)
    if not n or n > #data-i+1 or i+n <= start then return end
    local value = data:sub(start,i+n-2)
    -- Recover the fixed header when a writer emits a broken override.
    -- Binary xattr values are valid, but their names cannot contain NUL.
    local terminated = data:byte(i+n-1) == 10
    if not terminated and key ~= "path" then return end
    if not terminated or key:find("\0",1,true)
        or key == "mtime" and not value:match("^[+-]?%d+$") and not value:match("^[+-]?%d+%.%d+$") then
      opts.error = "Malformed extended header"
      invalid = true
    else
      fields[key] = value
      kept[#kept+1] = data:sub(i,i+n-1)
    end
    i = i+n
  end
  return fields, invalid and table.concat(kept)
end

-- Seek over payloads. Only spool when a header needs changing, and always
-- check the original checksum before replacing it. The native reader still
-- handles selection, paths, links, permissions and all filesystem writes.
local function normalize(S, fd, length, opts)
  local out, copied, pos = nil, 0, 0
  local function copy(to)
    if not vp.seek(fd, copied) then return end
    while copied < to do
      local s = vp.read(fd, math.min(65536,to-copied))
      if not s or #s == 0 or not vp.write(out,s) then return end
      copied = copied+#s
    end
    return true
  end
  local pending, globalpath
  while pos+512 <= length do
    if not vp.seek(fd,pos) then return end
    local h = vp.read(fd,512)
    if not h or #h ~= 512 then return end
    if h == zero then break end
    local kind = h:sub(157,157)
    -- Solaris' old name for a PAX header.
    if kind == "X" then kind = "x" end
    local size = octal(h:sub(125,136))
    if kind == "V" and h:sub(125,136) == zero:sub(1,12) then size = 0 end
    local expected = octal(h:sub(149,156):match("^[^%z]*"))
    local actual = sum(h)
    if expected ~= actual then
      -- Some older writers summed signed bytes.
      local _, high = h:gsub("[\128-\255]", "")
      if expected ~= actual-256*high then return end
    end
    -- Large GNU members can use a positive base-256 size. Check its
    -- bounds even when leaving the header to the native reader.
    if not size then
      if kind == "0" and not pending and h:sub(125,128) == "\128\0\0\0" then
        local n = string.unpack(">I8",h,129)
        if n < 0 or n > length-pos-512 then opts.error = "Unexpected EOF in archive" end
      end
      return
    end
    local nextpos = pos+512+((size+511)//512)*512
    local new = expected == actual and h or header(h,kind,size)
    local magic = h:sub(258,265)
    local consumed = pos+512
    if (kind == "x" or kind == "g") and size > 0 and size <= 1<<20 then
      if nextpos > length then
        opts.error = "Unexpected EOF in archive"
        break
      end
      local data = vp.read(fd,size)
      if not data or #data ~= size then return end
      local fields, repaired = paxfields(data,opts)
      local base = h
      -- A listing can still use a checksum-verified PAX block with
      -- damaged magic. Keep parsed records, or fall back to the fixed
      -- header if the bounded extension is also malformed.
      if opts.listing and magic:byte() ~= 0 and magic:sub(1,5) ~= "ustar" then
        opts.error = "Invalid extended header signature"
        if fields then
          base = field(h,258,8,"ustar\00000")
          new = header(base,kind,size)
        else
          fields = {}
          new, consumed = "", nextpos
        end
      elseif not fields then
        break
      end
      if repaired then
        new = header(base,kind,#repaired)..padded(repaired)
        consumed = nextpos
      end
      if kind == "g" then
        if fields.path ~= nil then
          if #fields.path > 4096 then return end
          globalpath = fields.path
        end
      else
        pending = fields
      end
      if kind == "x" and vp.seek(fd,nextpos) then
        local member = vp.read(fd,512)
        if not member then return end
        -- Consecutive per-file headers replace each other as a unit.
        if member:sub(157,157):find("[xX]") then new, consumed, pending = "", nextpos, nil end
      end
    elseif kind == "A" and opts.listing and magic == "ustar\00000" and nextpos <= length then
      -- Solaris stores ACLs in separate records bearing the member name.
      -- Show those names in the table of contents but never extract ACL data.
      local directory = h:sub(1,100):match("^[^%z]*/%z")
      new = header(h,directory and "5" or "0",0)
      consumed = nextpos
    elseif kind == "V" and size == 0 then
      -- A GNU volume label appears in listings but is never a file.
      new = opts.listing and header(h,"0",0) or ""
    elseif kind == "S" then
      local more = h:byte(483)
      while more ~= 0 do
        local ext = vp.read(fd,512)
        if not ext or #ext ~= 512 then return end
        more = ext:byte(505)
        nextpos = nextpos+512
      end
    elseif (kind == "\0" or kind == "5" and magic:byte() == 0) and h:sub(1,100):match("^[^%z]*/%z") then
      new = field(h,258,8,"ustar\00000")
      new = header(new,"5",0)
      nextpos = pos+512
    elseif magic == "ustar  \0" and (kind == "D" or h:byte(346) ~= 0) then
      -- GNU incremental archives store timestamps in the ustar prefix area.
      new = field(h,346,155,zero:sub(1,155))
      if kind == "D" then
        new = header(new,"5",0)
      else
        new = header(new,kind,size)
      end
    elseif magic == "ustar\00000" and h:sub(509) == "tar\0" then
      -- star includes its trailing signature in the block checksum.
      new = header(h:sub(1,500)..zero:sub(1,12),kind,size)
    end
    if not kind:find("[xgLK]") then
      -- Invalid octal permissions do not affect a table of contents.
      -- Use no permissions for display and still report the damaged mode.
      if opts.listing and #new == 512 and new:byte(101) < 128
          and new:sub(101,108):match("^ *[0-7]*[^0-7 %z]") then
        opts.error = "Invalid mode"
        new = header(field(new,101,8,"0000000\0"),new:sub(157,157),octal(new:sub(125,136)))
      end
      if pending and pending.size then
        local n = tonumber(pending.size)
        if math.type(n) ~= "integer" or n < 0 then break end
        if n > length-pos-512 then
          opts.error = "Unexpected EOF in archive"
          break
        end
        nextpos = pos+512+((n+511)//512)*512
      end
      if pending and pending.path and pending.path ~= "" and h:byte(1) == 0 then
        -- A PAX path can replace an entirely empty fixed-width name.
        new = header(field(new,1,1,"."),kind,size)
      end
      if globalpath and globalpath ~= ""
          and not (pending and (pending.path or pending["GNU.sparse.name"])) then
        local data = record("path",globalpath)
        new = header(h,"x",#data)..padded(data)..new
      end
      pending = nil
    end
    if (kind == "0" or kind == "\0") and nextpos > length then
      opts.error = "Unexpected EOF in archive"
    end
    if new ~= h then
      out = out or R.opentmp(S,R.get(S,"TMPDIR") or "/tmp",true)
      if not out or not copy(pos) or not vp.write(out,new) then return end
      copied = consumed
      if kind == "D" then copied = nextpos end
    end
    pos = nextpos
  end
  return out and copy(length) and vp.seek(out,0) and vp.dup2(out,0)
end

-- For small compressed archives, run the same header checks as for plain
-- tar. Bound the scratch space even for very high compression ratios.
-- Larger streams fall back to the native streaming reader.
local function unpacksmall(S, fd, tool)
  local tmp = R.opentmp(S,R.get(S,"TMPDIR") or "/tmp",true)
  if not tmp then return end
  local r, w = vp.pipe()
  if not r then
    vp.close(tmp)
    return
  end
  local input, output = vp.save(0), vp.save(1)
  local pid
  if input and output and vp.seek(fd,0) and vp.dup2(fd,0) and vp.dup2(w,1) then
    -- (not marked as asked: under a policy this process raises the exec event of the decompressor)
    pid = vp.spawn("/proc/self/exe", {"dsh","--applet",tool}, R.utilenv(S,tool))
  end
  if input then
    vp.dup2(input,0)
    vp.close(input)
  end
  if output then
    vp.dup2(output,1)
    vp.close(output)
  end
  vp.close(w)
  local length, complete = 0, false
  while pid do
    local data = vp.read(r,65536)
    if not data then break end
    if data == "" then
      complete = true
      break
    end
    length = length+#data
    if length > 1<<20 or not vp.write(tmp,data) then break end
  end
  vp.close(r)
  if pid and R.waitfor(S,pid) == 0 and complete then return tmp, length end
  vp.close(tmp)
end

-- GNU tar reserves status 1 for differences or files changing during creation.
local function readstatus(st)
  return st == 1 and 2 or st
end

local function prepare(S, a)
  local i, path, prefix, insert, listing, compressed, compression = archive(a)
  if not path then return a end
  local st = vp.stat(path)
  if not st or st.type ~= "f" then return a, readstatus end
  local fd = R.open(S, path, "r")
  if not fd then return a, readstatus end
  local opts = {listing = listing}
  local magic = vp.read(fd, 9)
  local filter
  if magic == "\137LZO\0\13\10\26\10" then filter = "lzop"
  elseif magic and magic:sub(1,2) == "\31\157" then filter = "gzip" end
  local tool
  if magic and st.size <= 1<<20 then
    if magic:sub(1,3) == "BZh" then tool = "bzcat"
    elseif magic:sub(1,2) == "\31\139" then tool = "zcat"
    elseif magic:sub(1,6) == "\2537zXZ\0" then tool = "xzcat" end
  end
  local tools = {z = "zcat", j = "bzcat", J = "xzcat"}
  if compression and tools[compression] ~= tool then return a, readstatus end
  if tool then
    local tmp, length = unpacksmall(S,fd,tool)
    if tmp then
      if normalize(S,tmp,length,opts) or (vp.seek(tmp,0) and vp.dup2(tmp,0)) then
        a[i] = prefix.."-"
        for _, j in ipairs(compressed) do
          a[j] = a[j]:gsub("[zjJ]", "")
          if a[j] == "" or a[j] == "-" then table.remove(a,j) end
        end
      end
      vp.close(tmp)
    end
  elseif filter then
    table.insert(a, insert, "-I")
    table.insert(a, insert+1, filter)
  elseif st.size >= 512 then
    if normalize(S,fd,st.size,opts) then a[i] = prefix.."-" end
  end
  vp.close(fd)
  if opts.error then
    return a, function(st)
      if st ~= 0 then return readstatus(st) end
      vp.write(2,"tar: "..opts.error.."\n")
      return 2
    end
  end
  return a, readstatus
end
return {prepare = prepare}

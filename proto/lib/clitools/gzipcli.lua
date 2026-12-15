-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- gzipcli: streaming gzip command policy and envelope validation for dialectsh.
-- SPDX-License-Identifier: MIT
-- Written independently from the mit-gzipcli behaviour contract. Codecs live in gzipc.
local M = {}
local C = require("gzipc")
local function err(s) io.stderr:write(s); io.stderr:flush() end
local function base(p) return p:match("([^/]*)$") end
local function parent(p)
  local d = p:match("^(.*)/[^/]*$")
  return d == "" and "/" or d or "."
end
local function beside(p, n)
  local d = p:match("^(.*)/[^/]*$")
  return d and (d .. "/" .. n) or n
end
local errors = {
  [5]="Input/output error", [11]="Resource temporarily unavailable", [12]="Cannot allocate memory",
  [18]="Invalid cross-device link", [39]="Directory not empty", [40]="Too many levels of symbolic links",
  [95]="Operation not supported", [110]="Connection timed out", [122]="Disk quota exceeded",
}
local function syserr(msg, eno) return errors[eno] or (msg and msg ~= "" and msg) or "Unknown error" end
local function mark(s, n)
  if n == 1 or s.status == 0 then s.status = n end
end
local function warning(s, text, n)
  if not s.quiet then err("gzip: " .. text .. "\n") end
  if n then mark(s, n) end
end
-- Expected failures unwind one operand. The caller always releases its descriptor context.
local function reject(text, stop, code)
  error({diagnostic=text, stop=stop, code=code or 1}, 0)
end
local function file_error(name, msg, eno, stop)
  reject("gzip: " .. name .. ": " .. syserr(msg, eno) .. "\n", stop)
end
local function data_error(x, msg, stop)
  reject("\ngzip: " .. x.name .. ": " .. msg .. "\n", stop == nil or stop)
end
local function io_error(x, kind, msg, eno)
  if kind == "mem" then reject("\ngzip: memory_exhausted\n", true) end
  if kind == "write" and eno == 32 then
    reject(x.s.quiet and "" or ("\ngzip: " .. x.output .. ": " .. syserr(msg, eno) .. "\n"), true, 2)
  end
  if kind == "eof" then data_error(x, "unexpected end of file") end
  if kind == "format" then data_error(x, "invalid compressed data--format violated") end
  reject("\ngzip: " .. (kind == "write" and x.output or x.name) .. ": " .. syserr(msg, eno) .. "\n", true)
end
local function checked(x, kind, ok, msg, eno)
  if ok == nil or ok == false then io_error(x, kind, msg, eno) end
  return ok
end
local function take(x, n)
  local b, msg, eno = x.reader:bytes(n)
  if not b then io_error(x, "read", msg, eno) end
  if #b ~= n then data_error(x, "unexpected end of file") end
  return b
end
local function peek(x, n)
  local b, msg, eno = x.reader:peek(n)
  if not b then io_error(x, "read", msg, eno) end
  return b
end
local function little(b, at, n)
  local value = 0
  for i = at + n - 1, at, -1 do value = (value << 8) | b:byte(i) end
  return value
end
local function ratio(size, payload)
  local text = string.format("%.1f", size == 0 and 0 or 100 * (size - payload) / size)
  local whole, fraction = text:match("^([%-]?%d+)%D+(%d)$")
  if whole then text = whole .. "." .. fraction end
  return string.format("%5s%%", text)
end
local function identity(a, b) return a and b and a.dev == b.dev and a.ino == b.ino end

local options = {
  {"ascii","a"}, {"to-stdout","c"}, {"stdout","c"}, {"decompress","d"}, {"uncompress","d"},
  {"force","f"}, {"help","h"}, {"keep","k"}, {"list","l"}, {"license","L"},
  {"no-name","n"}, {"name","N"}, {"-presume-input-tty","tty"}, {"quiet","q"}, {"silent","q"},
  {"synchronous","sync"}, {"recursive","r"}, {"suffix","S",true}, {"test","t"},
  {"verbose","v"}, {"version","V"}, {"fast","1"}, {"best","9"}, {"lzw","Z"},
  {"bits","b",true}, {"rsyncable","rsync"},
}
local help = [[Create gzip streams or recover gzip, compress (.Z), and single-entry ZIP data.
With no FILE, or with FILE '-', read standard input and use standard output.
Named files are replaced only after their output is complete and durable.
  -a, --ascii          accept text mode (no conversion on this platform)
  -b, --bits BITS      accept a legacy decimal bit-width argument
  -c, --stdout, --to-stdout   write to standard output and retain inputs
  -d, --decompress, --uncompress   recover the original bytes
  -f, --force          replace existing output; permit terminal streams
  -k, --keep           retain the source file
  -l, --list           validate and display compressed-file statistics
  -t, --test           check integrity without producing a file
  -n, --no-name        omit or ignore stored names and timestamps
  -N, --name           store or restore names and timestamps
  -m / -M              disable / enable stored timestamps independently
  -q, --quiet, --silent   suppress warnings and progress
  -v, --verbose        report progress; repeat for timestamp details
  -r, --recursive      visit files inside directories
  -S, --suffix SUFFIX  use another filename suffix (default .gz)
  -1, --fast           use compression level 1
  -9, --best           use compression level 9 (default level 6)
      --rsyncable      add recovery points suited to rsync transfers
      --synchronous    also synchronize standard output
  -h, -H, --help       show this help
  -V, --version        show implementation identity
  -L, --license        show implementation identity and licensing
Compression stores the basename and mtime by default. Recovery normally uses
filename suffixes and filesystem time; -N enables stored metadata restoration.
Force with stdout recovery can copy unrecognized input unchanged. Pack and
LZH are unsupported; ZIP recovery handles one unencrypted stored/deflated entry.
]]
local function information(kind, wrapper, invocation)
  if kind == "h" then
    io.stdout:write("Usage: " .. (wrapper and (invocation or wrapper) or "gzip") .. " [OPTION]... [FILE]...\n", help)
  else
    if wrapper then io.stdout:write(wrapper .. " (gzip) 1.13\n") end
    io.stdout:write("gzip 1.13 (dialectsh: GNU gzip compatible front end on zlib " .. C.zlib_version() .. ")\n",
      "An independent Lua front end, licensed under the MIT license.\n",
      "This dialectsh integration is MIT; its zlib codec has the zlib license.\n",
      "Provided without warranty.\n")
  end
end
local function parse_options(s, words, env)
  local prefix = s.invocation
  local function bad(text)
    reject((text and text .. "\n" or "") .. "Try `gzip --help' for more information.\n", true)
  end
  local function apply(key, value, spelling)
    if not key:match("^[1-9]$") and not ({a=true,b=true,c=true,d=true,f=true,h=true,H=true,
      k=true,l=true,L=true,m=true,M=true,n=true,N=true,q=true,r=true,S=true,t=true,v=true,V=true,
      Z=true,["?"]=true,tty=true,sync=true,rsync=true})[key] then
      bad(prefix .. ": invalid option -- '" .. key .. "'")
    end
    if env and not (key:match("^[1-9]$") or key == "n" or key == "N" or key == "q" or key == "v" or key == "rsync") then
      bad("gzip: " .. spelling .. ": option not valid in GZIP environment variable")
    end
    if key:match("^[1-9]$") then s.level = tonumber(key)
    elseif key == "a" then s.ascii = true
    elseif key == "b" then
      if value:find("[^0-9]") then bad("gzip: -b operand is not an integer") end
    elseif key == "c" then s.stdout = true
    elseif key == "d" then s.decode = true
    elseif key == "f" then s.force = s.force + 1
    elseif key == "h" or key == "H" or key == "V" or key == "L" then
      information(key == "H" and "h" or key); return true
    elseif key == "?" then bad()
    elseif key == "k" then s.keep = true
    elseif key == "l" then s.list = true; s.decode = true
    elseif key == "t" then s.test = true; s.decode = true
    elseif key == "m" then s.time = false
    elseif key == "M" then s.time = true
    elseif key == "n" then s.names = false; s.time = false
    elseif key == "N" then s.names = true; s.time = true
    elseif key == "q" then s.quiet = true; s.verbose = 0
    elseif key == "v" then s.quiet = false; s.verbose = s.verbose + 1
    elseif key == "r" then s.recursive = true
    elseif key == "S" then s.suffix = value
    elseif key == "rsync" then s.rsync = true
    elseif key == "sync" then s.sync = true
    elseif key == "tty" then s.tty = true
    elseif key == "Z" then bad("gzip: -Z not supported in this version")
    else bad(prefix .. ": invalid option -- '" .. key .. "'") end
  end
  local i, ended = 1, false
  while i <= #words do
    local w = words[i]
    if ended or w == "-" or w:sub(1,1) ~= "-" then
      if env then bad("gzip: " .. w .. ": non-option in GZIP environment variable") end
      s.files[#s.files+1] = w
      if os.getenv("POSIXLY_CORRECT") ~= nil then ended = true end
    elseif w == "--" then
      if env then bad("gzip: --: option not valid in GZIP environment variable") end
      ended = true
    elseif w:sub(1,2) == "--" then
      local name, value = w:sub(3):match("^([^=]*)=(.*)$")
      if not name then name = w:sub(3) end
      if name == "" then bad(prefix .. ": unrecognized option '" .. w .. "'") end
      local matches, chosen, exact = {}, nil, false
      for _, row in ipairs(options) do
        if row[1] == name then chosen = row; exact = true; break end
        if row[1]:sub(1,#name) == name then matches[#matches+1] = row; chosen = chosen or row end
      end
      if not chosen then bad(prefix .. ": unrecognized option '" .. w .. "'") end
      if not exact then
        local ambiguous = false
        for _, row in ipairs(matches) do if row[2] ~= chosen[2] then ambiguous = true end end
        if ambiguous then
          local names = {}
          for _, row in ipairs(matches) do names[#names+1] = " '--" .. row[1] .. "'" end
          bad(prefix .. ": option '--" .. name .. "' is ambiguous; possibilities:" .. table.concat(names))
        end
      end
      if chosen[3] then
        if value == nil then i = i + 1; value = words[i] end
        if value == nil then bad(prefix .. ": option '--" .. name .. "' requires an argument") end
      elseif value ~= nil then bad(prefix .. ": option '--" .. name .. "' doesn't allow an argument") end
      if apply(chosen[2], value, "--" .. chosen[1]) then return true end
    else
      local j = 2
      while j <= #w do
        local ch, value = w:sub(j,j), nil
        if ch == "S" or ch == "b" then
          value = w:sub(j+1)
          if value == "" then i = i + 1; value = words[i] end
          if value == nil then bad(prefix .. ": option requires an argument -- '" .. ch .. "'") end
          j = #w
        end
        if apply(ch, value, "-" .. ch) then return true end
        j = j + 1
      end
    end
    i = i + 1
  end
end

local endings = {".gz", ".z", ".taz", ".tgz", "-gz", "-z", "_z"}
local function suffix_of(path, custom)
  local name = base(path):lower()
  for _, suffix in ipairs(endings) do
    if #name > #suffix and name:sub(-#suffix) == suffix then return suffix end
  end
  if #name > #custom and name:sub(-#custom) == custom:lower() then return custom end
end
local function stripped(path, suffix)
  if not suffix then return path end
  local tail = suffix:lower()
  return path:sub(1, #path - #suffix) .. ((tail == ".tgz" or tail == ".taz") and ".tar" or "")
end

-- All metadata reads use bounded chunks. Only a restorable basename is retained.
local function gzip_header(x, first)
  local start = take(x, 3)
  local method = start:byte(3)
  if method ~= 8 then reject("gzip: " .. x.name .. ": unknown method " .. method .. " -- not supported\n", not first) end
  local flag_byte = take(x, 1)
  local flags = flag_byte:byte()
  if flags & 0x20 ~= 0 then reject("gzip: " .. x.name .. " is encrypted -- not supported\n", not first) end
  if flags & 0xc0 ~= 0 then
    local message = string.format("gzip: %s has flags 0x%x -- not supported\n", x.name, flags)
    if x.s.force < 2 then reject(message, not first) end
    err(message); mark(x.s, 1); x.retain = true
  end
  local h = start .. flag_byte .. take(x, 6)
  local crc = flags & 2 ~= 0 and C.crc32(h) or nil
  local function field(n)
    local b = take(x, n)
    if crc then crc = C.crc32(b, crc) end
    return b
  end
  if flags & 4 ~= 0 then
    local n = little(field(2), 1, 2)
    if x.s.verbose > 0 then err("gzip: " .. x.name .. ": extra field of " .. n .. " bytes ignored\n") end
    local left = n
    while left > 0 do local k = math.min(left, 4096); field(k); left = left-k end
  end
  local restored
  local function terminated(capture)
    local parts, length = {}, 0
    while true do
      local b = peek(x, 64)
      if #b == 0 then data_error(x, "unexpected end of file") end
      local z = b:find("\0", 1, true)
      local chunk = field(z or #b)
      if capture then
        local text = z and chunk:sub(1,-2) or chunk
        local lastslash = text:match(".*()/")
        if lastslash then parts = {}; length = 0; text = text:sub(lastslash+1) end
        length = length + #text
        if length >= 1024 then data_error(x, "corrupted input -- file name too large") end
        parts[#parts+1] = text
      end
      if z then return capture and table.concat(parts) or nil end
    end
  end
  if flags & 8 ~= 0 then restored = terminated(first and x.s.names and (x.disk or x.s.list)) end
  if flags & 16 ~= 0 then terminated(false) end
  if crc then
    local stored = little(take(x, 2), 1, 2)
    if stored ~= crc & 0xffff then
      local message = string.format("gzip: %s: header checksum 0x%04x != computed checksum 0x%04x\n", x.name, stored, crc & 0xffff)
      if x.s.force < 2 then reject(message, not first) end
      err(message); mark(x.s, 1); x.retain = true
    end
  end
  local timestamp = little(h, 5, 4)
  if x.s.time and timestamp ~= 0 then x.timestamp = timestamp; x.nanoseconds = 0 end
  if restored and restored ~= "" then
    local destination = beside(x.name, restored)
    if #destination >= 1024 then data_error(x, "corrupted input -- file name too large") end
    x.output = destination
  end
end
local function checksum(x, got, size, wanted, length)
  local bad = false
  if got ~= wanted then err("\ngzip: " .. x.name .. ": invalid compressed data--crc error\n"); bad = true end
  if (size & 0xffffffff) ~= length then
    err("\ngzip: " .. x.name .. ": invalid compressed data--length error\n"); bad = true
  end
  if bad then reject("", not x.s.test) end
end
local function decode_payload(x, kind, ...)
  local a,b,c,d = x.reader[kind](x.reader, x.outfd, ...)
  if not a then
    if b == "corrupt-first" or b == "corrupt" then
      data_error(x, "corrupt input." .. (b == "corrupt" and x.disk and " Use zcat to recover some data." or ""))
    end
    io_error(x, b, c, d)
  end
  return a,b
end
local function consume_tail(x)
  -- Forced stdout recovery copies even a one-byte tail. Listing still requires a format.
  if x.s.force > 0 and not x.s.list and not x.disk then
    decode_payload(x, "copy"); x.padded = true; return
  end
  local first = peek(x, 2)
  if #first == 1 and first ~= "\0" then data_error(x, "unexpected end of file") end
  local nonzero = false
  while true do
    local b, msg, eno = x.reader:bytes(65536)
    if not b then io_error(x, "read", msg, eno) end
    if b:find("[^%z]") then nonzero = true end
    if #b < 65536 then break end
  end
  x.padded = true
  if nonzero then
    x.retain = true
    if not x.s.quiet then err("\ngzip: " .. x.name .. ": decompression OK, trailing garbage ignored\n") end
    mark(x.s, 2)
  elseif x.s.verbose > 0 then
    if not x.s.quiet then err("\ngzip: " .. x.name .. ": decompression OK, trailing zero bytes ignored\n") end
    mark(x.s, 2)
  end
end
local function gzip_body(x)
  local count, total, last, crc, overhead = 0, 0, 0, 0, x.reader:count()
  while true do
    local sum, size = decode_payload(x, "inflate")
    local trailer = take(x, 8)
    checksum(x, sum, size, little(trailer,1,4), little(trailer,5,4))
    count = count+1; total = total+size; last = size; crc = sum
    local upcoming = peek(x, 2)
    if upcoming == "" then break end
    if upcoming == "\31\139" or upcoming == "\31\158" then gzip_header(x, false)
    else consume_tail(x); break end
  end
  x.compressed = x.reader:count(); x.decoded = last; x.fullsize = total
  x.overhead = count == 1 and overhead+8 or 0
  x.crc = string.format("%08x", crc); x.method = "defla"
end
local function zip_header(x)
  local signature = peek(x, 30)
  if #signature < 30 or signature:sub(1,4) ~= "PK\3\4" then data_error(x, "not a valid zip file", false) end
  local h = take(x, 30)
  local flags, method = little(h,7,2), little(h,9,2)
  if flags & 1 ~= 0 then data_error(x, "encrypted file -- use unzip", false) end
  if method ~= 0 and method ~= 8 then data_error(x, "first entry not deflated or stored -- use unzip", false) end
  local remain = little(h,27,2) + little(h,29,2)
  while remain > 0 do local k = math.min(remain,4096); take(x,k); remain = remain-k end
  return {method=method, flags=flags, crc=little(h,15,4), packed=little(h,19,4), size=little(h,23,4)}
end
local function zip_body(x, header)
  local sum, size
  if header.method == 0 then
    if header.packed ~= header.size then
      err("len " .. header.size .. ", siz " .. header.packed .. "\n")
      data_error(x, "invalid compressed data--length mismatch")
    end
    sum, size = decode_payload(x, "stored", header.packed)
  else sum, size = decode_payload(x, "inflate") end
  if header.flags & 8 ~= 0 then
    local d = take(x, 4)
    if d == "PK\7\8" then d = take(x,4) end
    local sizes = take(x,8)
    header.crc = little(d,1,4); header.packed = little(sizes,1,4); header.size = little(sizes,5,4)
  end
  checksum(x, sum, size, header.crc, header.size)
  local nextsig = peek(x, 4) -- a read error here is fatal even after a valid first entry
  if nextsig == "PK\3\4" then
    if x.disk then reject("gzip: " .. x.name .. " has more than one entry -- unchanged\n", true) end
    warning(x.s, x.name .. " has more than one entry--rest ignored", 2)
  end
  x.compressed = x.reader:total(); x.decoded = size; x.fullsize = size
  x.overhead = 0; x.crc = "ffffffffffffffff"; x.method = header.method == 0 and "store" or "defla"
end
local function choose_decoder(x)
  local magic = peek(x, 2)
  if magic == "\31\139" or magic == "\31\158" then
    gzip_header(x, true)
    return gzip_body
  elseif magic == "PK" then
    local h = zip_header(x)
    return function() zip_body(x,h) end
  elseif magic == "\31\157" then
    take(x,2)
    local flags = take(x,1):byte()
    if flags & 0x60 ~= 0 then
      if not x.s.quiet then err(string.format("\ngzip: %s: warning, unknown flags 0x%x\n", x.name, flags & 0x60)) end
      mark(x.s, 2)
    end
    if flags & 31 > 16 then data_error(x, "compressed with " .. (flags & 31) .. " bits, can only handle 16 bits", false) end
    return function()
      local size = decode_payload(x, "lzw", flags)
      x.compressed = x.reader:total(); x.decoded = size; x.fullsize = size
      x.overhead = 0; x.crc = "ffffffffffffffff"; x.method = "compr"
    end
  elseif magic == "\31\30" then data_error(x,"packed (pack/unpack) data is not supported by this gzip",false)
  elseif magic == "\31\160" then data_error(x,"LZH data is not supported by this gzip",false)
  elseif x.s.force > 0 and not x.s.list and not x.disk then
    return function()
      local n = decode_payload(x,"copy")
      x.compressed = n; x.decoded = n; x.fullsize = n; x.overhead = 0
    end
  elseif #magic == 0 or (#magic == 1 and magic ~= "\0") then data_error(x,"unexpected end of file")
  else data_error(x,"not in gzip format",false) end
end

local heading = "         compressed        uncompressed  ratio uncompressed_name\n"
local months = {"Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"}
local function list_date(seconds)
  if not seconds or seconds == 0 then return "??? ?? ??:?? " end
  local d = os.date("*t", seconds)
  return string.format("%s %2d %02d:%02d ", months[d.month], d.day, d.hour, d.min)
end
local function listing(x)
  if x.padded then return end
  local s = x.s
  local function emit(bytes)
    local label = x.output; x.output = "stdout"
    checked(x,"write", C.write(1,bytes)); x.output = label
  end
  if not s.list_heading and not s.quiet then
    emit((s.verbose > 0 and "method  crc     date  time  " or "") .. heading)
    s.list_heading = true
  end
  local prefix = s.verbose > 0 and string.format("%-5s %s %s", x.method, x.crc, list_date(x.timestamp)) or ""
  local row = string.format("%19d %19d %s %s\n", x.compressed, x.decoded,
    ratio(x.decoded, x.compressed-x.overhead), x.output)
  emit(prefix .. row)
  s.sum_compressed = s.sum_compressed + x.compressed
  s.sum_decoded = s.sum_decoded + x.decoded
  s.last_overhead = x.overhead
end
local function compress_bytes(x)
  local s, stamp = x.s, 0
  if s.time and x.stat.type == "reg" then
    if x.stat.mtime >= 1 and x.stat.mtime <= 0xffffffff then stamp = x.stat.mtime
    else warning(s,x.name .. ": warning: timestamp cannot be stored in a gzip header",2) end
  end
  local stored = s.names and not x.stdin and base(x.name) or nil
  local envelope = "\31\139\8" .. string.char(stored and 8 or 0) .. string.pack("<I4",stamp)
    .. string.char(s.level == 1 and 4 or s.level == 9 and 2 or 0,3) .. (stored and (stored .. "\0") or "")
  local n, encoded, sum, eno = C.deflate(x.infd, x.outfd, s.level, envelope, s.rsync)
  if not n then io_error(x,encoded,sum,eno) end
  x.compressed = encoded; x.decoded = n; x.fullsize = n; x.overhead = #envelope+8
  if x.stat.type == "reg" and n ~= x.stat.size then warning(s,x.name .. ": file size changed while zipping") end
end
local function abandon(x)
  if x.guarded then C.discard(x.outfd); x.outfd = nil; x.guarded = false end
  if x.infd and not x.stdin then C.close(x.infd); x.infd = nil end
  C.setdir()
  if x.output_dir and x.output_dir ~= x.input_dir then C.close(x.output_dir) end
  if x.input_dir then C.close(x.input_dir) end
  x.output_dir = nil; x.input_dir = nil
end
local function create_destination(x)
  local s = x.s
  if x.output == x.name then
    reject("gzip: " .. x.name .. ": cannot " .. (s.decode and "decompress" or "compress") .. " onto itself\n",false)
  end
  local dir, msg, eno = x.input_dir
  x.output_dir = dir
  if parent(x.output) ~= parent(x.name) then
    x.output_dir, msg, eno = C.opendir(parent(x.output))
    if not x.output_dir then file_error(x.output,msg,eno,false) end
  end
  C.setdir(x.output_dir)
  local existing
  existing, msg, eno = C.lstat_out(x.output)
  if not existing and eno ~= 2 then file_error(x.output,msg,eno,false) end
  if identity(existing,x.stat) then
    reject("gzip: " .. x.name .. " and " .. x.output .. " are the same file\n",false)
  end
  if existing and s.force == 0 then
    err("gzip: " .. x.output .. " already exists;")
    local affirmative = false
    if C.foreground() and (s.tty or C.isatty(0)) then
      err(" do you wish to overwrite (y or n)? ")
      local answer = io.stdin:read("*l")
      affirmative = answer and answer:match("^[yY]")
    end
    if not affirmative then err("\tnot overwritten\n"); mark(s,2); return false end
  end
  if existing and existing.type == "dir" then file_error(x.output,"Is a directory",21,false) end
  local fd, token
  if existing then fd,token,eno = C.create_temp(x.output)
  else fd,token,eno = C.create(x.output) end
  if not fd then file_error(x.output,token,eno,false) end
  x.outfd = fd; x.guarded = true; x.replacement = existing ~= nil; x.token = token
  return true
end
local function finish_destination(x)
  local time_error, mode_error = C.copystat(x.outfd,x.stat,x.timestamp or x.stat.mtime,x.nanoseconds or x.stat.mtime_ns)
  if time_error then warning(x.s,x.output .. ": " .. time_error,2) end
  if mode_error then warning(x.s,x.output .. ": " .. mode_error,2) end
  local written,msg,eno = C.fstat(x.outfd)
  if not written then file_error(x.output,msg,eno,false) end
  checked(x,"write",C.fsync(x.outfd))
  local fd = x.outfd
  x.outfd = nil
  checked(x,"write",C.close(fd))
  local ok
  if x.replacement then ok,msg,eno = C.rename(x.token,x.output)
  else ok,msg,eno = C.unguard() end
  if not ok then file_error(x.output,msg,eno,false) end
  x.guarded = false
  ok,msg,eno = C.fsyncdirfd(x.output_dir)
  if not ok then
    if not x.replacement and written then C.unlink_out(x.output,written.dev,written.ino) end
    file_error(x.output,msg,eno,false)
  end
  if not x.s.keep and not x.retain then
    ok,msg,eno = C.unlinkat_same(x.input_dir,base(x.name),x.stat.dev,x.stat.ino)
    if not ok then
      if msg == "changed" then
        warning(x.s,x.name .. ": file replaced while " .. (x.s.decode and "decompressing" or "compressing") .. " -- not removed",2)
      else file_error(x.name,msg,eno,false) end
    end
  end
end
local function progress(x)
  local s = x.s
  if s.verbose == 0 or s.list then return end
  if s.test then err(" OK\n"); return end
  if not x.stdin or not s.decode then
    err(ratio(x.decoded, x.compressed-x.overhead))
    if not x.stdin then
      err(" -- " .. (s.keep and "created " or "replaced with ") .. x.output)
    end
    err("\n")
  end
  if x.disk and s.verbose > 1 and s.decode and s.time and x.nanoseconds == 0 and x.timestamp ~= x.stat.mtime then
    err(x.output .. ": timestamp restored\n")
  end
end
local function open_operand(x)
  local s = x.s
  if x.stdin then
    local stat,msg,eno = C.fstat(0)
    if not stat then file_error("standard input",msg,eno,false) end
    x.infd = 0; x.stat = stat
    if s.force == 0 and not s.list and (s.tty or C.isatty(s.decode and 0 or 1)) then
      local text = s.decode and "terminal input requires -f for decompression." or "terminal output requires -f for compression."
      reject(s.quiet and "" or ("gzip: " .. text .. "\nSee gzip -h for usage.\n"),true)
    end
    return
  end
  if #x.name >= 1023 then file_error(x.name,"file name too long",nil,false) end
  if x.disk then
    local entry = C.lstat(x.name)
    if entry and entry.type ~= "reg" and entry.type ~= "dir" and entry.type ~= "lnk" then
      x.stat = entry -- sockets and devices need no read-open merely to decline replacement
      return
    end
  end
  local fd,stat,eno = C.open(x.name,x.disk and s.force == 0)
  if not fd and eno == 2 and s.decode and not suffix_of(x.name,s.suffix) then
    local candidates, seen = {s.suffix,".gz",".z","-z",".Z"}, {}
    local requested = x.name
    for _, tail in ipairs(candidates) do
      if not seen[tail] then
        seen[tail] = true
        local candidate = requested .. tail
        fd,stat,eno = C.open(candidate,x.disk and s.force == 0)
        if fd or eno ~= 2 then x.name = candidate; break end
      end
    end
    if not fd and eno == 2 then x.name = requested .. s.suffix end
  end
  if not fd then file_error(x.name,stat,eno,false) end
  x.infd = fd; x.stat = stat
end
local function process_operand(x, visit)
  local s = x.s
  open_operand(x)
  if x.stat.type == "dir" then
    if not s.recursive then warning(s,x.name .. " is a directory -- ignored",2); return end
    local names,msg,eno = C.readdir(x.name)
    if not names then file_error(x.name,msg,eno,false) end
    -- No output guard or directory context is held while visiting children.
    C.close(x.infd); x.infd = nil
    for _, child in ipairs(names) do
      local path = x.name .. (x.name:sub(-1) == "/" and "" or "/") .. child
      if #path >= 1023 then file_error(path,"pathname too long",nil,false) end
      if visit(path,true) then return true end
    end
    return
  end
  if x.disk then
    local dir,msg,eno = C.opendir(parent(x.name))
    if not dir then file_error(parent(x.name),msg,eno,false) end
    x.input_dir = dir
  end
  if x.disk then
    local reason
    if x.stat.type ~= "reg" then reason = " skipped: expected a regular file or directory"
    elseif x.stat.mode & 0x800 ~= 0 then reason = " skipped: set-user-ID permission is enabled"
    elseif x.stat.mode & 0x400 ~= 0 then reason = " skipped: set-group-ID permission is enabled"
    elseif s.force == 0 then
      if x.stat.mode & 0x200 ~= 0 then reason = " skipped: sticky permission is enabled"
      elseif x.stat.nlink > 1 then
        reason = " has " .. (x.stat.nlink-1) .. (x.stat.nlink == 2 and " other link" or " other links") .. " -- file ignored"
      end
    end
    if reason then warning(s,x.name .. reason,2); return end
  end
  local suffix = not x.stdin and suffix_of(x.name,s.suffix)
  if not x.stdin then
    if s.decode then
      if not suffix and (x.disk or x.recursed) then
        if not s.quiet and (not x.recursed or s.verbose > 0) then warning(s,x.name .. ": unknown suffix -- ignored",2) end
        return
      end
    elseif suffix and x.disk and s.force == 0 then
      if not x.recursed or s.verbose > 0 then warning(s,x.name .. " already has " .. x.name:sub(-#suffix) .. " suffix -- unchanged") end
      return
    end
  end
  x.timestamp = x.stat.mtime; x.nanoseconds = x.stat.mtime_ns
  x.output = x.stdin and "stdout" or (s.decode and stripped(x.name,suffix) or (x.name .. s.suffix))
  if not x.disk and not s.list then x.output = "stdout" end
  if x.disk and #x.output >= 1024 then warning(s,x.name .. ": file name too long",2); return end
  local decoder
  if s.decode then x.reader = C.reader(x.infd); decoder = choose_decoder(x) end
  if x.disk then
    if not create_destination(x) then return end
  else x.outfd = (s.test or s.list) and -1 or 1 end
  if s.verbose > 0 and not s.list and not x.stdin then err(x.name .. ":\t") end
  if s.decode then decoder(x) else compress_bytes(x) end
  if x.disk then finish_destination(x)
  elseif s.sync and not s.list and not s.test then checked(x,"write",C.fsync(1)) end
  if s.list then listing(x) else progress(x) end
end
local function execute_cli(command, invocation, words)
  if command ~= "gzip" and (words[1] == "--help" or words[1] == "--version") then
    information(words[1] == "--help" and "h" or "V", command, invocation); return 0
  end
  local s = {decode=command ~= "gzip", stdout=command == "zcat", force=0, level=6, suffix=".gz",
    verbose=0, quiet=false, status=0, files={}, sum_compressed=0, sum_decoded=0,
    invocation=(command == "gzip" and invocation and invocation ~= "" and invocation) or "gzip"}
  local environment = {}
  for w in (os.getenv("GZIP") or ""):gmatch("[^ \t]+") do environment[#environment+1] = w end
  parse_options(s,environment,true)
  if #environment > 0 and not s.quiet then warning(s,"warning: GZIP environment variable is deprecated; use an alias or script") end
  if parse_options(s,words,false) then return 0 end
  if #s.suffix == 0 or #s.suffix > 30 then reject("gzip: invalid suffix '" .. s.suffix .. "'\n",true) end
  if s.names == nil then s.names = not s.decode end
  if s.time == nil then s.time = not s.decode end
  if s.ascii then warning(s,"option --ascii ignored on this system") end
  local explicit = #s.files
  if explicit == 0 then s.files[1] = "-" end
  local visit
  visit = function(path, recursed)
    local x = {s=s, name=path == "-" and "stdin" or path, stdin=path == "-", recursed=recursed,
      disk=path ~= "-" and not (s.stdout or s.test or s.list)}
    local ok, result = pcall(process_operand,x,visit)
    abandon(x)
    if not ok then
      if type(result) ~= "table" or result.diagnostic == nil then error(result,0) end
      err(result.diagnostic)
      if result.code == 2 and result.stop then s.status = 2 else mark(s,result.code) end
      return result.stop
    end
    return result
  end
  for _, path in ipairs(s.files) do if visit(path,false) then break end end
  if s.list and explicit > 1 and not s.quiet and s.sum_compressed > 0 and s.sum_decoded > 0 then
    local total = (s.verbose > 0 and string.rep(" ",28) or "") .. string.format("%19d %19d %s (totals)\n",
      s.sum_compressed,s.sum_decoded,ratio(s.sum_decoded,s.sum_compressed-(s.last_overhead or 0)))
    local x = {s=s, name="stdin",output="stdout"}
    checked(x,"write",C.write(1,total))
  end
  if s.list and s.sync then
    local x = {s=s,name="stdin",output="stdout"}; checked(x,"write",C.fsync(1))
  end
  return s.status
end
function M.main(command, invocation, ...)
  local ok, result = pcall(execute_cli,command,invocation,{...})
  if ok then return result end
  C.discard(); C.setdir()
  if type(result) == "table" and result.k then error(result,0) end -- DSH: cancellation/exit belongs to the runtime
  if type(result) == "table" and result.gzip_exit then return result.gzip_exit end -- DSH: EPIPE
  if type(result) == "table" and result.diagnostic ~= nil then err(result.diagnostic); return result.code end
  err("gzip: internal error: " .. tostring(result) .. "\n"); return 1
end
function M.zscript(command, invocation, ...)
  local zero = invocation or command
  if not zero:find("/",1,true) then
    for directory in (os.getenv("PATH") or ""):gmatch("[^:]+") do
      local candidate = directory .. "/" .. zero
      if C.lstat(candidate) then zero = candidate; break end
    end
  end
  local _, msg = C.execsh(require("gzipzs")[command],zero,...)
  err(command .. ": sh: " .. syserr(msg) .. "\n")
  return 127
end
return M

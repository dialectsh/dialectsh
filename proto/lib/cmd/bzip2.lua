-- SPDX-License-Identifier: MIT
-- bzip2 / bunzip2 (lib/cmd/bunzip2.lua loads this file): compress, decompress and test .bz2 files on the vendored
-- libbzip2 (core/mod_bz2.c, Lua module dbz2), with bzip2 1.0.8's options, messages and statuses (0 fine, 1 a file
-- problem, 2 corrupt data). bzcat stays toybox's. Not done here (the external bzip2 takes them): -L, -V, -s, -r.
local R, NAME = ...
local dbz2 = require "dbz2"
local dfs = require "dfs"

local function parse(a, name)
  local o = {level = 9, files = {}, d = name == "bunzip2"}
  local long = {decompress = "d", compress = "z", keep = "k", force = "f", test = "t", stdout = "c", quiet = "q",
    verbose = "v", fast = "1", best = "9", small = "s"}
  local i = 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      for j = i + 1, #a do o.files[#o.files + 1] = a[j] end
      break
    elseif x:sub(1, 2) == "--" then
      local c = long[x:sub(3)]
      if not c then return nil end
      x = "-" .. c
    end
    if x:sub(1, 1) == "-" and #x > 1 then
      for c in x:sub(2):gmatch(".") do
        if c == "d" then o.d = true
        elseif c == "z" then o.d = false
        elseif c == "c" then o.c = true
        elseif c == "k" then o.k = true
        elseif c == "f" then o.f = true
        elseif c == "t" then o.t = true
        elseif c == "q" then o.q = true
        elseif c == "v" then o.v = (o.v or 0) + 1
        elseif c == "s" then
        elseif c:match("%d") then o.level = math.max(1, tonumber(c))
        else return nil end
      end
    else o.files[#o.files + 1] = x end
    i = i + 1
  end
  return o
end

local function readall(fd)
  local chunks = {}
  while true do
    local s, e = vp.read(fd, 65536)
    if not s then return nil, e end
    if s == "" then return table.concat(chunks) end
    chunks[#chunks + 1] = s
  end
end

-- does s begin as a stream does, "BZh" and a digit from 1 to 9 (or as much of that as there is)?
local function streamhead(s)
  return (s:sub(1, 3) == ("BZh"):sub(1, #s)) and (#s < 4 or s:find("^[1-9]", 4) ~= nil)
end

-- one stream of DATA from POS on, its output appended to OUT -> the place after it | nil, reason, message. It is given
-- to the decompressor in pieces that grow: an archive can hold many thousands of small streams (a parallel bzip2
-- writes one for each block), and the whole rest was copied twice for each
local PIECE, LARGEST = 4096, 1 << 20
local function stream(data, pos, out)
  local d, ex, em = dbz2.decompressor()
  if not d then return nil, "error", em end
  local size, eof = PIECE, false
  while not eof do
    if pos > #data then return nil, "eof" end
    local r
    r, ex, em = d:decompress(data:sub(pos, pos + size - 1), -1)
    if not r and ex == "OSError" then return nil, "crc" end
    if not r then return nil, "error", em end
    if r ~= "" then out[#out + 1] = r end
    pos, size = pos + size, math.min(2 * size, LARGEST)
    local _, unused
    eof, _, unused = d:state()
    if eof then pos = math.min(pos, #data + 1) - #unused end
  end
  return pos
end

-- the decompressed data of one or more streams; nil, "data" for input that is not bzip2 at all,
-- nil, "eof" for a stream cut short, nil, "crc" for a damaged one, nil, "error", message for another failure. What
-- follows a stream and does not begin as one is garbage, the third result: ignored, as bzip2 does. A later stream
-- that begins and then fails is damage: its data was in the archive and would be lost with it
local function decode(data)
  local out, pos, n = {}, 1, 0
  while pos <= #data do
    if not streamhead(data:sub(pos, pos + 3)) then
      if n == 0 then return nil, "data" end
      return table.concat(out), nil, true
    end
    local nxt, why, em = stream(data, pos, out)
    if not nxt then return nil, why, em end
    n, pos = n + 1, nxt
  end
  if n == 0 then return nil, "data" end
  return table.concat(out)
end

-- the compressed data | nil, "error", message (out of memory)
local function encode(data, level)
  local c, _, e = dbz2.compressor(level)
  if not c then return nil, "error", e end
  local body, tail
  body, _, e = c:compress(data)
  if body then tail, _, e = c:flush() end
  if not tail then return nil, "error", e end
  return body .. tail
end

local function run(S, a)
  local o = parse(a, NAME)
  local status = 0
  local function err(s) vp.write(2, s) end
  local function bump(n) if n > status then status = n end end
  local files = #o.files > 0 and o.files or {"-"}
  local width = 7
  for _, f in ipairs(files) do if #f > width then width = #f end end
  local function head(f) return "  " .. f .. ": " .. string.rep(" ", width - #f) end
  local decoding = o.d or o.t
  if files[1] == "-" and #files == 1 and not decoding and not o.c and vp.isatty(1) then
    err("bzip2: I won't write compressed data to a terminal.\nbzip2: For help, type: `bzip2 --help'.\n")
    return 1
  end
  for _, f in ipairs(files) do
    local infd, outname, outfd, held, was
    if f == "-" then infd = 0
    else
      local st = dfs.stat(f)
      if not st then
        err("bzip2: Can't open input file " .. f .. ": No such file or directory.\n")
        bump(1)
        goto next
      end
      if st.type == "d" then
        err("bzip2: Input file " .. f .. " is a directory.\n")
        bump(1)
        goto next
      end
      local lst = dfs.stat(f, true)
      if lst and lst.type == "l" and not o.c and not o.f and not o.t then
        err("bzip2: Input file " .. f .. " is not a normal file.\n")
        bump(1)
        goto next
      end
      if st.nlink > 1 and not o.c and not o.t and not o.f then
        err("bzip2: Input file " .. f .. " has " .. (st.nlink - 1) .. " other link" .. (st.nlink > 2 and "s" or "") .. ".\n")
        bump(1)
        goto next
      end
      if not decoding and (f:match("%.bz2$") or f:match("%.bz$") or f:match("%.tbz2?$")) and not o.c then
        err("bzip2: Input file " .. f .. " already has " .. f:match("%.[^.]*$") .. " suffix.\n")
        bump(1)
        goto next
      end
      local e
      infd, e = vp.open(f, "r")
      if not infd then
        err("bzip2: Can't open input file " .. f .. ": " .. tostring(e) .. ".\n")
        bump(1)
        goto next
      end
      was = dfs.fstat2(infd)
    end
    do
      local data, e = readall(infd)
      if not data then
        err("bzip2: " .. f .. ": " .. tostring(e) .. "\n")
        bump(1)
        goto close
      end
      local out, why, garbage
      if decoding then out, why, garbage = decode(data) else out, why, garbage = encode(data, o.level) end
      local shown = f == "-" and "(stdin)" or f
      if o.d and not o.t and not o.c and f ~= "-" and not f:match("^.+%.t?bz2?$") then
        err("bzip2: Can't guess original name for " .. f .. " -- using " .. f .. ".out\n")
      end
      if not out then
        if why == "data" and o.t then
          err("bzip2: " .. shown .. ": bad magic number (file not created by bzip2)\n\nYou can use the `bzip2recover' "
            .. "program to attempt to recover\ndata from undamaged sections of corrupted files.\n\n")
          bump(2)
        elseif why == "data" then
          err((o.t and o.v and head(shown) or "") .. "bzip2: " .. shown .. " is not a bzip2 file.\n")
          bump(2)
        elseif why == "error" then
          err("bzip2: " .. shown .. ": " .. tostring(garbage) .. "\n")
          bump(1)
        elseif why == "crc" then
          err("bzip2: " .. shown .. ": " .. (o.t and "data integrity (CRC) error in data\n"
            or "Data integrity error when decompressing.\n"))
          bump(2)
        else
          err("bzip2: " .. shown .. ": Compressed file ends unexpectedly;\n\tperhaps it is corrupted?\n")
          bump(2)
        end
        goto close
      end
      if garbage then err("bzip2: " .. shown .. ": trailing garbage after EOF ignored\n") end
      if o.t then
        if o.v then err(head(shown) .. "ok\n") end
        goto close
      end
      if o.c or f == "-" then outfd = 1
      else
        if o.d then
          local base, ext = f:match("^(.*)(%.t?bz2?)$")
          if base and base ~= "" then
            outname = base .. ((ext == ".tbz2" or ext == ".tbz") and ".tar" or "")
          else outname = f .. ".out" end
        else outname = f .. ".bz2" end
        if dfs.stat(outname, true) then
          if not o.f then
            err("bzip2: Output file " .. outname .. " already exists.\n")
            bump(1)
            goto close
          end
        end
        -- (held: a policy is asked about the name, and what is there is replaced through the hold)
        held, e = dfs.hold(outname, false)
        local ok = held
        if ok and o.f and held:stat(true) then ok, e = held:renew() end
        if ok then outfd, e = held:open("wx", 384) end
        if not outfd then
          err("bzip2: Can't create output file " .. outname .. ": " .. tostring(e) .. ".\n")
          bump(1)
          goto close
        end
      end
      local ok, we = vp.write(outfd, out)
      if outname then
        dfs.zstdmeta(outfd, infd)
        -- (a failed close is a failed write: the input stays)
        local closed, ce = vp.close(outfd)
        if ok and not closed then ok, we = nil, ce end
      end
      if not ok then
        err("bzip2: I/O or other error, bailing out.  Possible reason follows.\nbzip2: " .. tostring(we) .. "\n")
        if held then held:unlink() end
        return 1
      end
      if o.v and f ~= "-" then
        if o.d then err(head(shown) .. "done\n")
        elseif #data == 0 then err(head(shown) .. " no data compressed.\n")
        else
          local n, m = #data, #out
          err(head(shown) .. string.format("%6.3f:1, %6.3f bits/byte, %5.2f%% saved, %d in, %d out.\n",
            n / m, 8 * m / n, 100 * (1 - m / n), n, m))
        end
      end
      if outname and not o.k then
        local input <close>, why = dfs.hold(f, false)
        local gone
        local other = input and R.need("usedinput")(input, was)
        if other then
          err("bzip2: " .. f .. ": file " .. other .. " while " .. (o.d and "decompressing" or "compressing") .. " -- not removed.\n")
          bump(1)
          goto close
        end
        if input then gone, why = input:unlink() end
        if not gone then
          err("bzip2: Can't remove input file " .. f .. ": " .. tostring(why) .. ".\n")
          bump(1)
        end
      end
    end
    ::close::
    if held then held:close() end
    if infd and infd > 2 then vp.close(infd) end
    ::next::
  end
  return status
end

return {accepts = function(a) return parse(a, NAME) ~= nil end, run = run}

-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- filetype: file(1)-style type detection for common formats, no libmagic database. Wording follows file 5.46.
--   local ft = require "filetype"
--   ft.describe(path [, {follow = bool, special = bool}]) -> description, mime_type, charset
--   ft.buffer(bytes [, {executable = bool}]) -> description, mime_type, charset       (content only)
-- Covered: ELF (incl. Android notes), #! scripts, text (ASCII/UTF-8/UTF-16/ISO-8859, CRLF/CR/long lines), JSON,
-- NDJSON, HTML/XML, gzip, xz, bzip2, zip (+APK/JAR), tar, PNG, JPEG, P3 pixmaps, GIF, WebP, BMP, PDF, SQLite, GGUF, DEX,
-- zstd, directories/links/devices. Everything else is "data" or plain text.
local M = {}
local st_ok, st = pcall(require, "smalltools")
local unpack, fmt = string.unpack, string.format
local READ_MAX = 1048576
local PIPE_ELF_MAX = 64 * READ_MAX

----------------------------------------------------------------------------------------------------------------
-- text classification (file's encoding.c / ascmagic.c)
----------------------------------------------------------------------------------------------------------------
local T, I, X, F = 1, 2, 3, 0    -- text, ISO-8859, extended ASCII, not text
local cls = {}
for b = 0, 255 do
  if b == 7 or b == 8 or b == 9 or b == 10 or b == 11 or b == 12 or b == 13 or b == 27 then cls[b] = T
  elseif b < 32 or b == 127 then cls[b] = F
  elseif b < 127 then cls[b] = T
  elseif b == 0x85 then cls[b] = T     -- NEL counts as a text character in the Latin-1 table
  elseif b < 0xA0 then cls[b] = X
  else cls[b] = I end
end

local function line_info(s)
  local crlf, cr, lf, nel = 0, 0, 0, 0
  local maxlen, cur = 0, 0
  local esc, bs = false, false
  local i, n = 1, #s
  while i <= n do
    local b = s:byte(i)
    if b == 13 then
      if s:byte(i + 1) == 10 then crlf = crlf + 1; i = i + 1 else cr = cr + 1 end
      if cur > maxlen then maxlen = cur end; cur = 0
    elseif b == 10 then lf = lf + 1; if cur > maxlen then maxlen = cur end; cur = 0
    elseif b == 0x85 and M._latin then nel = nel + 1; if cur > maxlen then maxlen = cur end; cur = 0
    else
      if b == 27 then esc = true elseif b == 8 then bs = true end
      cur = cur + 1
    end
    i = i + 1
  end
  if cur > maxlen then maxlen = cur end
  local parts = {}
  if maxlen > 300 then parts[#parts + 1] = ", with very long lines (" .. maxlen .. ")" end
  if (crlf + cr + lf + nel == 0) or crlf > 0 or cr > 0 or nel > 0 then
    local t = {}
    if crlf + cr + lf + nel == 0 then parts[#parts + 1] = ", with no line terminators"
    else
      if crlf > 0 then t[#t + 1] = "CRLF" end
      if cr > 0 then t[#t + 1] = "CR" end
      if lf > 0 then t[#t + 1] = "LF" end
      if nel > 0 then t[#t + 1] = "NEL" end
      parts[#parts + 1] = ", with " .. table.concat(t, ", ") .. " line terminators"
    end
  end
  if esc then parts[#parts + 1] = ", with escape sequences" end
  if bs then parts[#parts + 1] = ", with overstriking" end
  return table.concat(parts)
end

-- -> encoding description ("ASCII", "Unicode text, UTF-8", ...), charset, body used for line analysis
local function text_encoding(s)
  if s:sub(1, 2) == "\255\254" or s:sub(1, 2) == "\254\255" then
    local le = s:byte(1) == 255
    if #s % 2 == 0 then
      local chars = {}
      for i = 3, #s - 1, 2 do
        local c = le and (s:byte(i) + 256 * s:byte(i + 1)) or (s:byte(i) * 256 + s:byte(i + 1))
        if c < 256 and cls[c] == F then return nil end
        chars[#chars + 1] = c < 128 and string.char(c) or "x"
      end
      return "Unicode text, UTF-16, " .. (le and "little" or "big") .. "-endian", le and "utf-16le" or "utf-16be", table.concat(chars)
    end
    return nil
  end
  local ascii = true
  for i = 1, #s do
    local c = cls[s:byte(i)]
    if c ~= T or s:byte(i) >= 128 then ascii = false break end
  end
  if ascii then return "ASCII", "us-ascii", s end
  local body = s
  local bom = s:sub(1, 3) == "\239\187\191"
  if bom then body = s:sub(4) end
  -- UTF-8 (allow a truncated last sequence like file does at the read limit)
  local ok = utf8.len(body)
  if ok then
    local nontext = false
    for i = 1, #body do local b = body:byte(i); if b < 128 and cls[b] ~= T then nontext = true break end end
    if not nontext then return bom and "Unicode text, UTF-8 (with BOM)" or "Unicode text, UTF-8", "utf-8", body end
  end
  local latin, ext = true, false
  for i = 1, #s do
    local c = cls[s:byte(i)]
    if c == F then return nil end
    if c == X then ext = true end
  end
  if ext then return "Non-ISO extended-ASCII", "unknown-8bit", s end
  if latin then return "ISO-8859", "iso-8859-1", s end
end

-- lenient JSON check like file's is_json.c (objects/arrays only, trailing commas accepted); returns count of values
local function json_check(s)
  local i, n = 1, #s
  local function ws() i = s:find("[^ \t\r\n]", i) or n + 1 end
  local value
  local function str()
    i = i + 1
    while i <= n do
      local c = s:sub(i, i)
      if c == '"' then i = i + 1 return true end
      if c == "\\" then i = i + 2 else i = i + 1 end
    end
    return false
  end
  local depth = 0
  local function container(close)
    -- fuzz F-file-04: 1 MiB of "[" recursed until "stack overflow" (cmd.file then printed "data"); file 5.46 gives
    -- up on nesting deeper than ~250 (measured: depth 251 is JSON, 252 is "ASCII text")
    depth = depth + 1
    if depth > 251 then return false end
    i = i + 1
    while true do
      ws()
      if s:sub(i, i) == close then i = i + 1; depth = depth - 1 return true end
      if close == "}" then
        if s:sub(i, i) ~= '"' or not str() then return false end
        ws(); if s:sub(i, i) ~= ":" then return false end; i = i + 1
      end
      ws()
      if not value() then return false end
      ws()
      local c = s:sub(i, i)
      if c == "," then i = i + 1
      elseif c ~= close then return false end
    end
  end
  value = function()
    ws()
    local c = s:sub(i, i)
    if c == "{" then return container("}") elseif c == "[" then return container("]")
    elseif c == '"' then return str()
    else
      local lit = s:match("^%-?%d+%.?%d*[eE]?[-+]?%d*", i) or s:match("^true", i) or s:match("^false", i) or s:match("^null", i)
      if not lit or lit == "" then return false end
      i = i + #lit; return true
    end
  end
  local count = 0
  while true do
    ws()
    if i > n then break end
    local c = s:sub(i, i)
    if c ~= "{" and c ~= "[" then return 0 end
    if not value() then return 0 end
    count = count + 1
  end
  return count
end

local scripts = {   -- interpreter basename pattern -> description, mime ; "perl"/"node" have special layouts
  { "^bash$", "Bourne-Again shell script", "text/x-shellscript" },
  { "^zsh$", "Paul Falstad's zsh script", "text/x-shellscript" },
  { "^ksh$", "Korn shell script", "text/x-shellscript" },
  { "^tcsh$", "Tenex C shell script", "text/x-shellscript" },
  { "^csh$", "C shell script", "text/x-shellscript" },
  { "^dash$", "Dash shell script", "text/x-shellscript" },
  { "^ash$", "Neil Brown's ash script", "text/x-shellscript" },
  { "^awk$", "awk script", "text/x-awk" },
  { "^gawk$", "GNU awk script", "text/x-gawk" },
  { "^nawk$", "new awk script", "text/x-nawk" },
  { "^python", "Python script", "text/x-script.python" },
  { "^lua", "Lua script", "text/x-lua" },
  { "^ruby", "Ruby script", "text/x-ruby" },
  { "^php", "PHP script", "text/x-php" },
  { "^tclsh", "Tcl/Tk script", "text/x-tcl" },
  { "^wish", "Tcl/Tk script", "text/x-tcl" },
  { "^perl", "perl", "text/x-perl" },
  { "^node$", "node", "application/javascript" },
  { "^nodejs$", "node", "application/javascript" },
}
local function script_type(first)
  local line = first:match("^#!%s*([^\r\n]*)")
  if not line then return nil end
  -- (not gsub("%s+$", ""), which is quadratic in a run of blanks inside the line)
  line = line:match("^.*%S") or ""
  if line:match("^/bin/sh") then return "POSIX shell script", "text/x-shellscript" end
  local interp, rest = line:match("^(%S+)%s*(.*)$")
  if not interp then return "a  script", "text/plain" end
  local base = interp:match("^.*/([^/]+)$") or interp
  local name, generic = base, line
  if base == "env" then
    local prog = rest:match("^(%S+)")
    generic = rest
    if not prog or prog:sub(1, 1) == "-" then return "a " .. generic .. " script", "text/plain" end
    name = prog
    if name == "sh" then return "a " .. generic .. " script", "text/plain" end
  end
  for _, sc in ipairs(scripts) do
    if name:match(sc[1]) then return sc[2], sc[3] end
  end
  return "a " .. generic .. " script", "text/plain"
end

local function describe_text(s, executable, ex)
  local enc, charset, body = text_encoding(s)
  if not enc then return nil end
  M._latin = (charset == "iso-8859-1")
  local lines = line_info(body)
  M._latin = false
  local first = (body:sub(1, 3) == "\239\187\191") and body:sub(4) or body
  local stype, smime
  if not ex.soft then stype, smime = script_type(first) end
  local jsonable = not ex.json and charset ~= "utf-16le" and charset ~= "utf-16be"
  if ex.text or ex.ascii then     -- no text test: only the tests that recognise their own format are left
    if jsonable and json_check(body) == 1 then return "JSON text data", "application/json", charset end
    return nil, nil, charset
  end
  if stype then
    if stype == "perl" then return "Perl script text executable" .. lines, smime, charset end
    if stype == "node" then return "Node.js script executable, " .. enc .. " text" .. lines, smime, charset end
    return stype .. ", " .. enc .. " text executable" .. lines, smime, charset
  end
  if jsonable then
    local nj = json_check(body)
    if nj == 1 then return "JSON text data", "application/json", charset end
    if nj > 1 then
      -- NDJSON: one value per line
      local onePerLine = true
      for l in body:gmatch("[^\n]+") do if json_check(l) ~= 1 then onePerLine = false break end end
      if onePerLine then return "New Line Delimited JSON text data", "application/x-ndjson", charset end
    end
  end
  if not ex.soft and charset ~= "utf-16le" and charset ~= "utf-16be" then
    if body:match("^%s*#%s*include%s*[<\"]") then
      return "C source, "..enc.." text"..lines, "text/x-c", charset
    end
    local lower = body:sub(1, 512):lower()
    local lead = lower:match("^%s*(.*)$")
    while lead:match("^<!%-%-") do
      local tail=lead:match("^<!%-%-.-%-%->%s*(.*)$")
      if not tail then break end
      lead=tail
    end
    if lead:match("^<!doctype html") or lead:match("^<html") or lead:match("^<head") then
      return "HTML document, " .. enc .. " text" .. lines, "text/html", charset
    end
    local xv = body:match("^<%?xml version=\"([%d.]+)\"")
    if xv then return "XML " .. xv .. " document, " .. enc .. " text" .. lines, "text/xml", charset end
  end
  return enc .. " text" .. lines, "text/plain", charset
end

----------------------------------------------------------------------------------------------------------------
-- ELF (file's readelf.c, the parts that show up in its one-line summary)
----------------------------------------------------------------------------------------------------------------
local machines = { [2] = "SPARC", [3] = "Intel 80386", [8] = "MIPS", [20] = "PowerPC", [21] = "64-bit PowerPC or cisco 7500",
  [22] = "IBM S/390", [40] = "ARM", [42] = "Renesas SH", [43] = "SPARC V9", [50] = "IA-64", [62] = "x86-64",
  [183] = "ARM aarch64", [243] = "UCB RISC-V", [247] = "eBPF", [258] = "LoongArch" }
local osabis = { [0] = "SYSV", [1] = "HP-UX", [2] = "NetBSD", [3] = "GNU/Linux", [6] = "Solaris", [9] = "FreeBSD",
  [12] = "OpenBSD", [97] = "ARM", [255] = "embedded" }
local function elf(fh, size)
  fh:seek("set", 0)
  local h = fh:read(64) or ""
  local class, data, ever, osabi = h:byte(5), h:byte(6), h:byte(7), h:byte(8)
  if #h < ((class == 2) and 64 or 52) then   -- truncated header: just class and byte order, like file(1)
    if not data then return "ELF", "application/octet-stream" end
    return "ELF " .. ((class == 2) and "64" or "32") .. "-bit " .. ((data == 2) and "MSB" or "LSB"), "application/octet-stream"
  end
  local e = (data == 2) and ">" or "<"
  local is64 = class == 2
  local etype, mach, eflags, phoff, shoff, phentsize, phnum, shentsize, shnum, shstrndx
  if is64 then
    etype, mach = unpack(e .. "I2I2", h, 17)
    phoff, shoff, eflags = unpack(e .. "I8I8I4", h, 33)
    phentsize, phnum, shentsize, shnum, shstrndx = unpack(e .. "I2I2I2I2", h, 55), unpack(e .. "I2", h, 57), unpack(e .. "I2", h, 59), unpack(e .. "I2", h, 61), unpack(e .. "I2", h, 63)
    phentsize = unpack(e .. "I2", h, 55)
  else
    etype, mach = unpack(e .. "I2I2", h, 17)
    phoff, shoff, eflags = unpack(e .. "I4I4I4", h, 29)
    phentsize, phnum, shentsize, shnum, shstrndx = unpack(e .. "I2", h, 43), unpack(e .. "I2", h, 45), unpack(e .. "I2", h, 47), unpack(e .. "I2", h, 49), unpack(e .. "I2", h, 51)
  end
  -- fuzz F-file-02: offsets/sizes come from the file (I8 fields can be negative): f:read(-1) asks Lua for a
  -- SIZE_MAX buffer ("not enough memory", swallowed by buffer()'s pcall -> "data"); a failed seek reads elsewhere
  local function rd(off, len)
    if off < 0 or len <= 0 or len > READ_MAX or not fh:seek("set", off) then return "" end
    return fh:read(len) or ""
  end
  local out = { "ELF " .. (is64 and "64" or "32") .. "-bit " .. (data == 2 and "MSB" or "LSB") }
  -- program headers
  local interp, dynamic, pie = nil, false, false
  local notes = {}
  local function parse_notes(blob)
    local p = 1
    while p + 12 <= #blob do
      local namesz, descsz, ntype = unpack(e .. "I4I4I4", blob, p)
      p = p + 12
      local name = blob:sub(p, p + namesz - 1):gsub("%z+$", "")
      p = p + ((namesz + 3) & ~3)
      local desc = blob:sub(p, p + descsz - 1)
      p = p + ((descsz + 3) & ~3)
      if name == "GNU" and ntype == 3 then
        local kind = (#desc == 20 and "sha1") or (#desc == 16 and "md5/uuid") or (#desc == 8 and "xxHash") or "uuid"
        notes[#notes + 1] = "BuildID[" .. kind .. "]=" .. desc:gsub(".", function(c) return fmt("%02x", c:byte()) end)
      elseif name == "GNU" and ntype == 1 and #desc >= 16 then
        local os_, a, b, c = unpack(e .. "I4I4I4I4", desc)
        local osn = ({ [0] = "GNU/Linux", [1] = "GNU/Hurd", [2] = "GNU/Solaris", [3] = "GNU/kFreeBSD" })[os_] or "GNU/?"
        notes[#notes + 1] = fmt("for %s %d.%d.%d", osn, a, b, c)
      elseif name == "Android" and ntype == 1 and #desc >= 4 then
        local api = unpack(e .. "I4", desc)
        local s = "for Android " .. api
        if #desc >= 132 then
          local ver = desc:sub(5, 68):gsub("%z.*$", "")
          local build = desc:sub(69, 132):gsub("%z.*$", "")
          s = s .. ", built by NDK " .. ver .. " (" .. build .. ")"
        end
        notes[#notes + 1] = s
      end
    end
  end
  local dyn_off, dyn_size
  if phentsize < (is64 and 56 or 32) then phnum = 0 end        -- bogus program header size: ignore them
  if shentsize < (is64 and 64 or 40) then shnum = 0 end        -- same for section headers
  for k = 0, phnum - 1 do
    local ph = rd(phoff + k * phentsize, phentsize)
    if #ph < phentsize then break end
    local ptype, off, fsz
    if is64 then ptype = unpack(e .. "I4", ph, 1); off = unpack(e .. "I8", ph, 9); fsz = unpack(e .. "I8", ph, 33)
    else ptype = unpack(e .. "I4", ph, 1); off = unpack(e .. "I4", ph, 5); fsz = unpack(e .. "I4", ph, 17) end
    if ptype == 3 then interp = rd(off, math.min(fsz, 4096)):gsub("%z.*$", "")
    elseif ptype == 2 then dynamic = true; dyn_off, dyn_size = off, fsz
    elseif ptype == 4 and fsz < 65536 then parse_notes(rd(off, fsz)) end
  end
  if dyn_off and dyn_size < 1048576 then
    local d = rd(dyn_off, dyn_size)
    local esz = is64 and 16 or 8
    for p = 1, #d - esz + 1, esz do
      local tag, val
      if is64 then tag, val = unpack(e .. "i8I8", d, p) else tag, val = unpack(e .. "i4I4", d, p) end
      if tag == 0 then break end
      if tag == 0x6ffffffb and (val & 0x08000000) ~= 0 then pie = true end
    end
  end
  local tname, mime
  if etype == 1 then tname, mime = "relocatable", "application/x-object"
  elseif etype == 2 then tname, mime = "executable", "application/x-executable"
  elseif etype == 3 then
    if pie then tname, mime = "pie executable", "application/x-pie-executable" else tname, mime = "shared object", "application/x-sharedlib" end
  elseif etype == 4 then tname, mime = "core file", "application/x-coredump"
  else tname, mime = "processor-specific", "application/octet-stream" end
  out[1] = out[1] .. " " .. tname
  local m = machines[mach] or ("*unknown arch " .. fmt("0x%x", mach) .. "*")
  local verstr = "version " .. ever .. " (" .. (osabis[osabi] or tostring(osabi)) .. ")"
  if mach == 40 and (eflags >> 24) > 0 then verstr = "EABI" .. (eflags >> 24) .. " " .. verstr end
  out[#out + 1] = m
  out[#out + 1] = verstr
  -- sections: .symtab / .debug_info, and notes for relocatables
  local has_symtab, has_debug = false, false
  if shoff > 0 and shnum > 0 and shoff < size then
    local shdrs = rd(shoff, shnum * shentsize)
    local function sh(k)
      local p = k * shentsize + 1
      if is64 then
        local name, stype = unpack(e .. "I4I4", shdrs, p)
        local off, sz = unpack(e .. "I8I8", shdrs, p + 24)
        return name, stype, off, sz
      else
        local name, stype = unpack(e .. "I4I4", shdrs, p)
        local off, sz = unpack(e .. "I4I4", shdrs, p + 16)
        return name, stype, off, sz
      end
    end
    if #shdrs >= shnum * shentsize then
      local strtab = ""
      if shstrndx < shnum then local _, _, so, ss = sh(shstrndx); strtab = rd(so, math.min(ss, 1048576)) end
      for k = 0, shnum - 1 do
        local nm, stype, off, sz = sh(k)
        local name = strtab:match("^[^%z]*", nm + 1) or ""
        if stype == 2 then has_symtab = true end
        if name == ".debug_info" then has_debug = true end
        if etype == 1 and stype == 7 and sz < 65536 then parse_notes(rd(off, sz)) end
      end
    end
  end
  if etype ~= 1 then
    if dynamic then out[#out + 1] = (interp or not pie) and "dynamically linked" or "static-pie linked"
    else out[#out + 1] = "statically linked" end
    if interp then out[#out + 1] = "interpreter " .. interp end
  end
  for _, n in ipairs(notes) do out[#out + 1] = n end
  if has_debug then out[#out + 1] = "with debug_info" end
  out[#out + 1] = has_symtab and "not stripped" or "stripped"
  return table.concat(out, ", "), mime
end

----------------------------------------------------------------------------------------------------------------
-- binary formats
----------------------------------------------------------------------------------------------------------------
local months = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local function ctime(t)
  local d = os.date("*t", t)
  local wd = ({ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" })[d.wday]
  return fmt("%s %s%3d %02d:%02d:%02d %d", wd, months[d.month], d.day, d.hour, d.min, d.sec, d.year)
end
local gz_os = { [0] = "FAT filesystem (MS-DOS, OS/2, NT)", [1] = "Amiga", [2] = "VMS", [3] = "Unix", [5] = "Atari",
  [6] = "HPFS filesystem (OS/2, NT)", [7] = "Macintosh", [10] = "Tops/20", [11] = "NTFS filesystem (NT)", [13] = "Acorn RISCOS" }
local function gzip(s, fh, size)
  if #s < 10 then return nil end
  local flg, mtime, xfl, os_ = s:byte(4), unpack("<I4", s, 5), s:byte(9), s:byte(10)
  local out = { "gzip compressed data" }
  local p = 11
  if flg & 4 ~= 0 then   -- fuzz F-file-03: XLEN past the end of a truncated header
    if #s >= p + 1 then local xl = unpack("<I2", s, p); p = p + 2 + xl else p = #s + 1 end
  end
  if flg & 8 ~= 0 then
    local name = s:match("^[^%z]*", p) or ""    -- fuzz F-file-03: FNAME past the end of a truncated header
    out[#out + 1] = 'was "' .. name .. '"'; p = p + #name + 1
  end
  if flg & 16 ~= 0 then local c = s:match("^[^%z]*", p) or ""; p = p + #c + 1 end
  if mtime ~= 0 then out[#out + 1] = "last modified: " .. ctime(mtime) end
  if xfl == 2 then out[#out + 1] = "max compression" elseif xfl == 4 then out[#out + 1] = "max speed" end
  out[#out + 1] = "from " .. (gz_os[os_] or "unknown")
  if fh and size >= 18 then
    fh:seek("set", size - 4)
    local t4 = fh:read(4) or ""
    if #t4 == 4 then out[#out + 1] = "original size modulo 2^32 " .. unpack("<I4", t4) end
  end
  return table.concat(out, ", "), "application/gzip"
end
local zip_os = { [0] = "MS-DOS", [1] = "Amiga", [2] = "OpenVMS", [3] = "UNIX", [4] = "VM/CMS", [5] = "Atari ST",
  [6] = "OS/2 H.P.F.S.", [7] = "Macintosh", [10] = "Windows NTFS", [11] = "MVS", [13] = "Acorn Risc", [14] = "VFAT",
  [16] = "BeOS", [18] = "OS/400", [19] = "OS X" }
local zip_methods = { [0] = "store", [1] = "shrink", [6] = "implode", [8] = "deflate", [9] = "deflate64", [12] = "bzip2",
  [14] = "lzma", [93] = "zstd", [95] = "xz", [99] = "AES Encrypted" }
local function zip(s, fh, size)
  if #s < 30 then return nil end
  local ver, flags, method, mtime, mdate, crc, csize, usize, nlen, xlen = unpack("<I2I2I2I2I2I4I4I4I2I2", s, 5)
  local name = s:sub(31, 30 + nlen)
  local extra = s:sub(31 + nlen, 30 + nlen + xlen)
  if name == "AndroidManifest.xml" then return "Android package (APK), with AndroidManifest.xml", "application/vnd.android.package-archive" end
  if name == "META-INF/com/android/build/gradle/app-metadata.properties" then
    return "Android package (APK), with gradle app-metadata.properties", "application/vnd.android.package-archive"
  end
  if name == "classes.dex" then return "Android package (APK), with classes.dex", "application/vnd.android.package-archive" end
  if name == "mimetype" and s:sub(39, 58) == "application/epub+zip" then return "EPUB document", "application/epub+zip" end
  if extra:sub(1, 4) == "\254\202\0\0" then
    return "Java archive data (JAR)", "application/java-archive"
  end
  local out = { "Zip archive data" }
  -- "made by" comes from the central directory entry of the first file
  local made
  if fh then
    local tail_len = math.min(size, 65557)
    fh:seek("set", size - tail_len)
    local tail = fh:read(tail_len) or ""
    local eocd = nil
    for p = #tail - 21, 1, -1 do if tail:sub(p, p + 3) == "PK\5\6" then eocd = p break end end
    if eocd then
      local cdoff = unpack("<I4", tail, eocd + 16)
      if cdoff == 0xFFFFFFFF then
        local loc = tail:find("PK\6\7", 1, true)
        if loc then
          local z64 = unpack("<I8", tail, loc + 8)
          fh:seek("set", z64); local rec = fh:read(56) or ""
          if rec:sub(1, 4) == "PK\6\6" then cdoff = unpack("<I8", rec, 49) end
        end
      end
      fh:seek("set", cdoff)
      local cd = fh:read(46) or ""
      if cd:sub(1, 4) == "PK\1\2" then made = unpack("<I2", cd, 5) end
    end
  end
  if made then out[#out + 1] = fmt("made by v%d.%d %s", (made & 0xff) // 10, (made & 0xff) % 10, zip_os[made >> 8] or "unknown") end
  out[#out + 1] = fmt("extract using at least v%d.%d", ver // 10, ver % 10)
  local y, mo, d = (mdate >> 9) + 1980, (mdate >> 5) & 15, mdate & 31
  local hh, mm, ss = mtime >> 11, (mtime >> 5) & 63, (mtime & 31) * 2
  out[#out + 1] = fmt("last modified %s %02d %d %02d:%02d:%02d", months[mo] or "???", d, y, hh, mm, ss)
  if usize == 0xFFFFFFFF then
    -- zip64: size lives in the extra field
    local p = 1
    while p + 4 <= #extra do
      local id, len = unpack("<I2I2", extra, p)
      if id == 1 and len >= 8 then usize = unpack("<I8", extra, p + 4) break end
      p = p + 4 + len
    end
  end
  if flags & 8 ~= 0 and usize == 0 then
    -- sizes in a data descriptor: file omits them
  else out[#out + 1] = "uncompressed size " .. usize end
  out[#out + 1] = "method=" .. (zip_methods[method] or tostring(method))
  return table.concat(out, ", "), "application/zip"
end
local function png(s)
  -- fuzz F-file-03: truncated IHDR. file 5.46 wants the IHDR chunk type (16 bytes) and reads missing fields as 0
  if #s < 29 then
    if #s < 16 or s:sub(13, 16) ~= "IHDR" then return nil end
    s = s .. string.rep("\0", 29 - #s)
  end
  local w, h, depth, ctype, _, _, il = unpack(">I4I4BBBBB", s, 17)
  local ct = ({ [0] = "grayscale", [2] = "/color RGB", [3] = " colormap", [4] = " gray+alpha", [6] = "/color RGBA" })[ctype] or ""
  local desc
  if ctype == 0 then desc = depth .. "-bit grayscale"
  elseif ctype == 3 then desc = depth .. "-bit colormap"
  elseif ctype == 4 then desc = depth .. "-bit gray+alpha"
  else desc = depth .. "-bit" .. ct end
  return fmt("PNG image data, %d x %d, %s, %s", w, h, desc, il == 1 and "interlaced" or "non-interlaced"), "image/png"
end
local function jpeg(s)
  local out = { "JPEG image data" }
  local p = 3
  local sof
  while p + 4 <= #s do
    if s:byte(p) ~= 0xFF then break end
    local marker = s:byte(p + 1)
    if marker == 0xD8 or (marker >= 0xD0 and marker <= 0xD7) or marker == 0x01 then p = p + 2
    else
      local len = unpack(">I2", s, p + 2)
      if marker == 0xE0 and s:sub(p + 4, p + 8) == "JFIF\0" then
        local vmaj, vmin, units, dx, dy = unpack(">BBBI2I2", s, p + 9)
        out[#out + 1] = fmt("JFIF standard %d.%02d", vmaj, vmin)
        out[#out + 1] = ({ [0] = "aspect ratio", [1] = "resolution (DPI)", [2] = "resolution (DPCM)" })[units] or "unknown units"
        out[#out + 1] = fmt("density %dx%d", dx, dy)
        out[#out + 1] = "segment length " .. len
      elseif marker == 0xE1 and s:sub(p + 4, p + 9) == "Exif\0\0" then
        out[#out + 1] = "Exif standard: [TIFF image data]"
      elseif marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
        local prec, hh, ww, comps = unpack(">BI2I2B", s, p + 4)
        local kind = ({ [0xC0] = "baseline", [0xC1] = "extended sequential", [0xC2] = "progressive", [0xC3] = "lossless" })[marker] or "frame"
        out[#out + 1] = kind
        out[#out + 1] = "precision " .. prec
        out[#out + 1] = fmt("%dx%d", ww, hh)
        out[#out + 1] = "components " .. comps
        sof = true
        break
      elseif marker == 0xDA then break end
      p = p + 2 + len
    end
  end
  return table.concat(out, ", "), "image/jpeg"
end
local function webp(s)
  local out = "RIFF (little-endian) data, Web/P image"
  local chunk = s:sub(13, 16)
  if chunk == "VP8 " then
    local w, h = unpack("<I2I2", s, 27)
    return out .. fmt(", VP8 encoding, %dx%d, Scaling: [%s]x[%s], YUV color, decoders should clamp", w & 0x3fff, h & 0x3fff,
      ({ [0] = "none", "5/4", "5/3", "2" })[w >> 14], ({ [0] = "none", "5/4", "5/3", "2" })[h >> 14]), "image/webp"
  elseif chunk == "VP8L" then return out .. ", lossless", "image/webp"
  elseif chunk == "VP8X" then
    local fl = s:byte(21)
    local w = s:byte(25) + s:byte(26) * 256 + s:byte(27) * 65536
    local h = s:byte(28) + s:byte(29) * 256 + s:byte(30) * 65536
    local parts = {}
    if fl & 0x10 ~= 0 then parts[#parts + 1] = "with alpha" end
    if fl & 0x02 ~= 0 then parts[#parts + 1] = "animated" end
    parts[#parts + 1] = fmt("%d+1x%d+1", w, h)
    return out .. ", " .. table.concat(parts, ", "), "image/webp"
  end
  return out, "image/webp"
end
local function sqlite(s)
  local out = { "SQLite 3.x database" }
  if #s < 100 then return out[1], "application/vnd.sqlite3" end   -- fuzz F-file-03: truncated 100-byte header
  local wv, rv = s:byte(19), s:byte(20)
  local counter, pages = unpack(">I4I4", s, 25)
  local cookie, schema = unpack(">I4I4", s, 41)
  local enc = unpack(">I4", s, 57)
  local userver, appid = unpack(">I4", s, 61), unpack(">I4", s, 69)
  local vvf, ver = unpack(">I4I4", s, 93)
  if appid == 0x0f055112 then out[1] = "SQLite 3.x database, Fossil checkout" end
  if appid ~= 0 and appid ~= 0x0f055112 then out[#out + 1] = fmt("application id %d", appid) end
  if userver ~= 0 then out[#out + 1] = "user version " .. userver end
  out[#out + 1] = "last written using SQLite version " .. ver
  if wv ~= 1 or rv ~= 1 then out[#out + 1] = "writer version " .. wv; out[#out + 1] = "read version " .. rv end
  out[#out + 1] = "file counter " .. counter
  out[#out + 1] = "database pages " .. pages
  out[#out + 1] = fmt("cookie 0x%x", cookie)
  out[#out + 1] = "schema " .. schema
  out[#out + 1] = ({ "UTF-8", "UTF-16 little endian", "UTF-16 big endian" })[enc] or ("unknown 0x" .. fmt("%x", enc))
  out[#out + 1] = "version-valid-for " .. vvf
  return table.concat(out, ", "), "application/vnd.sqlite3"
end
local function pdf(s, fh)
  local v = s:match("^%%PDF%-(%d+%.%d+)")
  local out = "PDF document, version " .. (v or "?")
  local pages = s:match("/Type%s*/Pages.-/Count%s+(%d+)")
  if pages then out = out .. ", " .. pages .. " page(s)" end
  return out, "application/pdf"
end
local function tar(s)
  local magic = s:sub(258, 265)
  if magic == "ustar  \0" then return "POSIX tar archive (GNU)", "application/x-tar" end
  if magic:sub(1, 6) == "ustar\0" then return "POSIX tar archive", "application/x-tar" end
  return nil
end
local function tar_v7(s)
  -- old tar: checksum of the header must match
  if #s < 512 then return nil end
  local chk = tonumber((s:sub(149, 156):gsub("[%z ]", "")), 8)
  if not chk then return nil end
  local sum = 0
  for i = 1, 512 do sum = sum + ((i >= 149 and i <= 156) and 32 or s:byte(i)) end
  if sum == chk and s:byte(1) ~= 0 then return "tar archive", "application/x-tar" end
end

-- fuzz F-file-01: the ELF parser seeks; for buffer() calls without a file handle (`file -` on a pipe, the
-- content-only API) it gets a read-only handle over the bytes instead of nil (ELF on stdin was "data": "attempt to
-- index a nil value (local 'fh')" swallowed by buffer()'s pcall). gzip/zip keep their no-handle shortcuts, like
-- file(1) on a pipe (no gzip "original size": the bytes may be only the first READ_MAX of the stream)
local function memfh(s)
  local pos = 0
  local h = {}
  function h.seek(_, whence, off)
    local base = (whence == "cur" and pos) or (whence == "end" and #s) or 0
    local np = base + (off or 0)
    if np < 0 then return nil, "Invalid argument" end
    pos = np; return pos
  end
  function h.read(_, n)
    if n == "a" then n = #s - pos end
    if type(n) ~= "number" or n < 0 then return nil end
    if pos >= #s and n > 0 then return nil end
    local r = s:sub(pos + 1, pos + n); pos = pos + #r; return r
  end
  function h.close() return true end
  return h
end

local function binary(s, fh, size)
  local b4 = s:sub(1, 4)
  if b4 == "\202\254\186\190" and #s >= 8 then
    -- Fat Mach-O binaries share the magic but use this word as an architecture count.
    local minor, major = string.unpack(">I2I2", s, 5)
    if minor == 0 and major > 0 and major < 45 and #s >= 8 + major * 20 then
      local arch = { [7] = "i386", [12] = "arm", [0x1000007] = "x86_64", [0x100000c] = "arm64",
        [18] = "ppc", [0x1000012] = "ppc64" }
      local names = {}
      for i = 1, major do
        local cpu = string.unpack(">I4", s, 9 + (i - 1) * 20)
        names[i] = arch[cpu] or fmt("cpu 0x%x", cpu)
      end
      return "Mach-O universal binary, " .. table.concat(names, ", "), "application/x-mach-binary"
    end
    if major >= 45 then
      return fmt("compiled Java class data, version %d.%d", major, minor), "application/x-java-applet"
    end
  end
  if s:sub(1, 6) == "7z\188\175\039\028" and #s >= 8 then
    return fmt("7-zip archive data, version %d.%d", s:byte(7, 8)), "application/x-7z-compressed"
  end
  if s:sub(1, 8) == "!<arch>\n" then return "current ar archive", "application/x-archive" end
  if s:match("^07070[12]%x%x%x%x%x%x%x%x") then
    local crc = s:byte(6) == 49 and "no CRC" or "CRC"
    return "ASCII cpio archive (SVR4 with "..crc..")", "application/x-cpio"
  end
  if b4 == "\127ELF" then
    if #s >= 5 and s:byte(5) ~= 1 and s:byte(5) ~= 2 then
      return "ELF, unknown class " .. s:byte(5), "application/octet-stream"
    end
    return elf(fh or memfh(s), size)
  end
  if s:sub(1, 2) == "\31\139" then return gzip(s, fh, size) end
  if s:sub(1, 6) == "\253" .. "7zXZ\0" then
    if #s < 8 then return "XZ compressed data, checksum", "application/x-xz" end
    local check = s:byte(8) & 15
    local names = { [0] = "no", [1] = "CRC32", [4] = "CRC64", [10] = "SHA-256" }
    return "XZ compressed data, checksum " .. (names[check] or "unknown"), "application/x-xz"
  end
  if s:sub(1, 3) == "BZh" and s:byte(4) >= 49 and s:byte(4) <= 57 then
    return "bzip2 compressed data, block size = " .. (s:byte(4) - 48) .. "00k", "application/x-bzip2"
  end
  if b4 == "\40\181\47\253" then return "Zstandard compressed data (v0.8+), Dictionary ID: None", "application/zstd" end
  if b4 == "PK\3\4" then return zip(s, fh, size) end
  if b4 == "PK\5\6" then return "Zip archive data (empty)", "application/zip" end
  if s:sub(1, 8) == "\137PNG\r\n\26\n" then return png(s) end
  if s:sub(1, 3) == "\255\216\255" then return jpeg(s) end
  if s:match("^P3%s") then
    local header = s:gsub("#[^\r\n]*", "")
    local w, h, maxval = header:match("^P3%s+(%d+)%s+(%d+)%s+(%d+)%s")
    if w then
      w, h, maxval = math.tointeger(w), math.tointeger(h), tonumber(maxval)
      if w and w > 0 and h and h > 0 and maxval > 0 and maxval < 65536 then
        return fmt("Netpbm image data, size = %d x %d, pixmap, ASCII text", w, h), "image/x-portable-pixmap"
      end
    end
  end
  if s:sub(1, 6) == "GIF87a" or s:sub(1, 6) == "GIF89a" then
    if #s < 10 then return "GIF image data, version " .. s:sub(4, 6) .. ",", "image/gif" end
    local w, h = unpack("<I2I2", s, 7)
    return fmt("GIF image data, version %s, %d x %d", s:sub(4, 6), w, h), "image/gif"
  end
  if b4 == "RIFF" and s:sub(9, 12) == "WEBP" then return webp(s) end
  if s:sub(1, 2) == "BM" and #s >= 54 and unpack("<I4", s, 15) == 40 then
    local w, h, _, bpp, _, isz, xr, yr = unpack("<i4i4I2I2I4I4i4i4", s, 19)
    local fsize, off = unpack("<I4", s, 3), unpack("<I4", s, 11)
    return fmt("PC bitmap, Windows 3.x format, %d x %d x %d, image size %d, resolution %d x %d px/m, cbSize %d, bits offset %d",
      w, h, bpp, isz, xr, yr, fsize, off), "image/bmp"
  end
  if s:sub(1, 5) == "%PDF-" then return pdf(s, fh) end
  if s:sub(1, 16) == "SQLite format 3\0" then return sqlite(s) end
  if b4 == "GGUF" and #s >= 24 then
    local ver, nt, nkv = unpack("<I4I8I8", s, 5)
    return fmt("GGUF LLM model data, version %d, %d tensors, %d metadata entries", ver, nt, nkv), "application/octet-stream"
  end
  if b4 == "dex\n" and s:byte(8) == 0 then return "Dalvik dex file version " .. s:sub(5, 7), "application/octet-stream" end
  local t = tar(s); if t then return t, "application/x-tar" end
  t = tar_v7(s); if t then return t, "application/x-tar" end
  return nil
end

----------------------------------------------------------------------------------------------------------------
function M.buffer(s, opts, fh, size)
  opts = opts or {}
  if #s == 0 then return "empty", "inode/x-empty", "binary" end
  if #s == 1 and s ~= "\n" then return "very short file (no magic)", "application/octet-stream", "binary" end
  -- a parser error on odd/truncated input must not abort the run: fall back to text/data detection
  local ex = opts.ex or {}
  local okb, d, mime
  if ex.soft then                                    -- -e soft: no magic, only the built-in tar test
    if not ex.tar then okb, d = pcall(function() return tar(s) or tar_v7(s) end); if not okb then d = nil end end
    mime = d and "application/x-tar"
  else
    okb, d, mime = pcall(binary, s, fh, size or #s)
    if not okb then d, mime = nil, nil end
    -- -e elf: what the ELF parser adds to the magic entry goes
    if d and ex.elf then d = d:match("^ELF .-, version %d+ %b()") or d end
  end
  if d then
    -- file reports the text encoding of the bytes even for binary formats (e.g. an all-ASCII PDF is us-ascii)
    local _, cs = text_encoding(s)
    if not cs or cs:find("^utf%-16") or s:find("%z") or ex.encoding then cs = "binary" end
    return d, mime, cs
  end
  local td, tmime, charset = describe_text(s, opts.executable, ex)
  if not td and s:find("%z") then
    local stripped=s:gsub("%z+$", "")
    local desc,kind=describe_text(stripped, opts.executable, ex)
    if desc and kind=="text/x-c" then td,tmime,charset=desc,kind,"binary" end
  end
  if ex.encoding then
    if td and td:find("text executable", 1, true) then td = td:gsub("^(.-), .* text executable.*$", "%1 executable (binary data)"):gsub(" text executable.*$", " executable (binary data)") end
    charset = "binary"
  end
  if td then return td, tmime, charset end
  return "data", "application/octet-stream", charset or "binary"
end

local function fileerr(e) return (e or ""):match(": ([^:]*)$") or e end
local function unread(path, why) return nil, "ERROR: cannot read `" .. path .. "' (" .. fileerr(why) .. ")", true end
function M.describe(path, opts)
  opts = opts or {}
  if path == "-" then
    -- fuzz F-file-01: stdin redirected from a file is seekable: describe it like the named file (as file(1) does)
    local pos = io.stdin:seek("cur")
    local s, why = io.read(READ_MAX)
    if why then return unread("/dev/stdin", why) end
    s = s or ""
    if pos == 0 then
      local size = io.stdin:seek("end")
      if size then return M.buffer(s, opts, io.stdin, size) end
    end
    -- a pipe: file(1) copies it to a temp file for its ELF parser; read the rest of an ELF too (up to PIPE_ELF_MAX)
    if #s == READ_MAX and s:sub(1, 4) == "\127ELF" then
      local more, no = io.read(PIPE_ELF_MAX - READ_MAX)
      if no then return unread("/dev/stdin", no) end
      s = s .. (more or "")
    end
    return M.buffer(s, opts)
  end
  local suid = ""
  if st_ok then
    local a, e = st.stat(path, opts.follow)
    if not a then return nil, "cannot open `" .. path .. "' (" .. (e or "No such file or directory") .. ")" end
    local t = a.type
    if t == "directory" then return "directory", "inode/directory", "binary" end
    if t == "link" then
      local target = st.readlink(path) or "?"
      if not st.stat(path, true) then return "broken symbolic link to " .. target, "inode/symlink", nil end
      return "symbolic link to " .. target, "inode/symlink", "binary"
    end
    if t == "fifo" then return "fifo (named pipe)", "inode/fifo", "binary" end
    if t == "socket" then return "socket", "inode/socket", "binary" end
    if (t == "char" or t == "block") and not opts.special then
      return fmt("%s special (%d/%d)", t == "char" and "character" or "block", a.rdev_major, a.rdev_minor),
        t == "char" and "inode/chardevice" or "inode/blockdevice", "binary"
    end
    if a.mode & 0x800 ~= 0 then suid = suid .. "setuid " end
    if a.mode & 0x400 ~= 0 then suid = suid .. "setgid " end
    if a.mode & 0x200 ~= 0 then suid = suid .. "sticky " end
  end
  local f, e = io.open(path, "rb")
  if not f then
    -- the file system says no (the mode bits, not the open hook, which cannot be told apart by the error): file(1)'s wording
    if fileerr(e) == "Permission denied" and not vp.access(path, "r") then
      local d = suid .. "regular file, no read permission"
      return d, d, "binary"
    end
    return nil, "cannot open `" .. path .. "' (" .. (fileerr(e) or "?") .. ")"
  end
  local s, why = f:read(READ_MAX)
  if why then f:close() return unread(path, why) end
  s = s or ""
  local size = f:seek("end")
  local d, mime, cs = M.buffer(s, opts, f, size)
  f:close()
  return suid .. d, mime, cs
end
return M

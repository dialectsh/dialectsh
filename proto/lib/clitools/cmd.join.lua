-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- join: relational join of two sorted files on a common field, with the options and messages of Debian 13's join
-- (GNU coreutils 9.7). Clean-room implementation from a behaviour spec.
-- Runs on clilib (options as getopt in "operands in order" mode, checked output).
--
-- Outline: options and operands are taken left to right; an exact "-j1"/"-j2" word may take the next operand as its
-- field number, and words after "-o LIST" may be further lists: such operands are held, and a third operand turns
-- one of them back into the option argument it may be. Both files are opened before any read. The merge reads one
-- line ahead in each file, collects the runs of equal keys and prints their cross product as it goes (nothing larger
-- than one run is kept). Order is checked against the previous line of the same file: always with --check-order, by
-- default once a line could not be paired.
-- Deviations on purpose: --help and --version texts are ours; messages name the program "join".
local cli = require "clilib.cli"
local opt = require "clilib.opt"
local stream = require "clilib.stream"
local loc = require "clilib.locale"
local Q = require "clilib.quote"
local text = require "clilib.text"

local c = cli.new("join", { usage = 1, failure = 1, try_full = true })

local HELP = [[
Usage: join [OPTION]... FILE1 FILE2
Write one line for each pair of input lines from FILE1 and FILE2 that have the same join field.
Either FILE (not both) may be -, meaning standard input.

  -a FILENUM        also print the lines of file FILENUM (1 or 2) that have no partner
  -e STRING         print STRING for an output field that is missing or empty
  -i, --ignore-case  compare the join fields without regard to ASCII letter case
  -j FIELD          the same as -1 FIELD -2 FIELD
  -o FORMAT         print the fields named by FORMAT; 'auto' takes the field count of each
                      file's first line
  -t CHAR           fields are separated by CHAR (input and output)
  -v FILENUM        like -a FILENUM, but leave out the joined lines
  -1 FIELD          join on field FIELD of file 1
  -2 FIELD          join on field FIELD of file 2
      --check-order    stop with an error at the first input line out of order
      --nocheck-order  do not check the order of the input
      --header      take the first line of each file as a header: print it joined, never pair it
  -z, --zero-terminated  lines end with a NUL byte, not a newline
      --help        print this help and exit
      --version     print version information and exit

Fields are numbered from 1; the default join field is the first. Without -t, fields are separated by runs of
blanks and leading blanks are ignored; the output separator is one space. FORMAT is a list of field specs
separated by commas or blanks; a spec is 0 (the join field) or M.N (field N of file M, M being 1 or 2).
The default output is the join field, the other fields of FILE1, then the other fields of FILE2.

Both inputs must be sorted on their join fields (byte order, or with -i ASCII case folded). By default the
order is checked once a line has no partner, and disorder makes the exit status 1.
]]

local SPEC = opt.spec {
  { "a", arg = true }, { "e", arg = true }, { "i", "ignore-case", key = "i" }, { "j", arg = true },
  { "o", arg = true }, { "t", arg = true }, { "v", arg = true }, { "1", arg = true }, { "2", arg = true },
  { "check-order" }, { "nocheck-order" }, { "z", "zero-terminated", key = "z" },
  { "header" }, { "help" }, { "version" },
}

local MAXI = math.maxinteger
local ENOENT, ERANGE, EILSEQ = "No such file or directory", "Numerical result out of range",
  "Invalid or incomplete multibyte or wide character"

return c:main(function(argv)
  local utf8mode = loc.codeset() == "UTF-8"
  local function q(s) return Q.quote(s, utf8mode) end

  -- the reason "both files cannot be standard input" appends: what the locale setup leaves behind (a category
  -- named anything but C, POSIX or C.utf8 had to be searched for), changed by the number parsing below
  local reason
  for _, cat in ipairs(loc.CATS) do
    local n = loc.name(cat)
    if n ~= "C" and n ~= "POSIX" and n ~= "C.utf8" then reason = ENOENT end
  end

  -- a whole number as strtol reads it: blanks, a sign, digits, nothing after. -> value, "ok" | "overflow" | nil
  local function number(s)
    local sign, digits = s:match("^[ \t\n\v\f\r]*([+-]?)(%d+)$")
    if not digits then return nil end
    local v, neg = 0, sign == "-"
    for k = 1, #digits do
      local d = digits:byte(k) - 48
      if neg then
        if v < (math.mininteger + d) // 10 + ((math.mininteger + d) % 10 ~= 0 and 1 or 0) then return MAXI, "overflow" end
        v = v * 10 - d
      else
        if v > (MAXI - d) // 10 then return MAXI, "overflow" end
        v = v * 10 + d
      end
    end
    return v, "ok"
  end
  -- a field number, 1-based on the command line: -> 0-based index
  local function fieldnum(s)
    local v, st = number(s)
    if not st or (st == "ok" and v < 1) then c:die("invalid field number: %s", q(s)) end
    reason = st == "overflow" and ERANGE or nil
    return v - 1
  end
  local function filenum(s)
    local v, st = number(s)
    if st ~= "ok" or (v ~= 1 and v ~= 2) then c:die("invalid file number: %s", q(s)) end
    reason = nil
    return v
  end

  local joinf = {}                         -- [1], [2]: 0-based join fields once set
  local function setjoin(file, v)
    local old = joinf[file]
    if old and old ~= v then c:die("incompatible join fields %d, %d", old, v) end
    joinf[file] = v
  end

  -- -o lists: separators are comma, space, tab and in UTF-8 the Unicode blanks
  local UBLANK = {}
  if utf8mode then
    for _, cp in ipairs { 0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2008, 0x2009, 0x200A,
      0x205F, 0x3000 } do UBLANK[utf8.char(cp)] = true end
  end
  local function seplen(s, i)                -- length of the list separator at s[i], or nil
    local b = s:byte(i)
    if b == 44 or b == 32 or b == 9 then return 1 end
    if b >= 0xe1 and utf8mode and UBLANK[s:sub(i, i + 2)] then return 3 end
    return nil
  end
  local olist, oauto = nil, false
  local function addlist(s)
    olist = olist or {}
    local i, n = 1, #s
    while true do
      local j = i
      while j <= n and not seplen(s, j) do j = j + 1 end
      local item = s:sub(i, j - 1)
      local f = item:sub(1, 1)
      if f == "0" then
        if item ~= "0" then c:die("invalid field specifier: %s", q(item)) end
        olist[#olist + 1] = { 0 }
      elseif f == "1" or f == "2" then
        if item:sub(2, 2) ~= "." then c:die("invalid field specifier: %s", q(item)) end
        olist[#olist + 1] = { f == "1" and 1 or 2, fieldnum(item:sub(3)) }
      else c:die("invalid file number in field spec: %s", q(item)) end
      if j > n then break end
      j = j + seplen(s, j)
      if j > n then break end
      i = j
    end
  end
  local function setformat(s) if s == "auto" then oauto = true else addlist(s) end end

  -- -t: one character of the locale
  local tabset, tab, outsep = false, nil, " "     -- tab: separator string, false = the whole line is one field
  local function settab(s)
    local t, os
    if s == "" or s == "\n" then
      t, os = false, (s == "\n" or (tabset and tab == false and outsep == "\n")) and "\n" or " "
    elseif s == "\\0" then t = "\0"
    else
      if utf8mode then
        local n, cp = Q.mbrtoc32(s, 1, #s)
        if n then
          if n ~= #s then c:die("multi-character tab %s", q(s)) end
        elseif cp == "incomplete" then
          if #s ~= 1 then c:die("multi-character tab %s", q(s)) end
        else
          if #s ~= 1 then c:die("multi-character tab %s", q(s)) end
          reason = EILSEQ
        end
      else
        if #s ~= 1 then c:die("multi-character tab %s", q(s)) end
        if s:byte() >= 0x80 then reason = EILSEQ end
      end
      t = s
    end
    if tabset and tab ~= t then c:die("incompatible tabs") end
    tabset, tab, outsep = true, t, os or t
  end

  local filler                           -- -e
  local unpaired, only_unpaired = {}, false
  local icase, zero, header, checkmode = false, false, false, "default"

  -- operands, with the words that may still turn out to be option arguments
  local held, pendingj, prev = {}, {}, nil
  local function reinterpret(h)
    if h.kind == "o" then addlist(h.word)
    else h.kind.done = true; setjoin(h.kind.file, fieldnum(h.word)) end
  end
  local function operand(value)
    if #held == 2 then
      local k = held[1].kind and 1 or held[2].kind and 2
      if not k then c:usage("extra operand " .. Q.quoteaf(value, utf8mode)) end
      reinterpret(table.remove(held, k))
    end
    held[#held + 1] = { word = value, kind = prev }
    if prev ~= "o" then prev = nil end
  end
  local oword = {}                         -- argv indexes of words that held an -o list
  local after = {}                         -- the operands after "--"
  for row, value, name, at in opt.each(SPEC, argv, { mode = "-" }, after) do
    if row == false then c:badopt(value) end
    if row.operand then operand(value)
    else
      prev = nil
      local k = row.key
      if k == "help" then io.stdout:write(HELP); return 0
      elseif k == "version" then io.stdout:write("join (dialectsh, GNU coreutils syntax)\n"); return 0
      elseif k == "a" then unpaired[filenum(value)] = true
      elseif k == "v" then unpaired[filenum(value)] = true; only_unpaired = true
      elseif k == "e" then
        if filler and filler ~= value then c:die("conflicting empty-field replacement strings") end
        filler = value
      elseif k == "i" then icase = true
      elseif k == "j" then
        if (value == "1" or value == "2") and argv[at] == "-j" .. value then
          local p = { file = tonumber(value) }
          pendingj[#pendingj + 1] = p; prev = p
        else
          local v = fieldnum(value); setjoin(1, v); setjoin(2, v)
        end
      elseif k == "1" then setjoin(1, fieldnum(value))
      elseif k == "2" then setjoin(2, fieldnum(value))
      elseif k == "o" then setformat(value); prev = "o"; oword[at] = true
      elseif k == "t" then settab(value)
      elseif k == "z" then zero = true
      elseif k == "check-order" then checkmode = "on"
      elseif k == "nocheck-order" then checkmode = "off"
      elseif k == "header" then header = true end
    end
  end
  for _, w in ipairs(after) do operand(w) end
  for _, p in ipairs(pendingj) do
    if not p.done then setjoin(1, p.file - 1); setjoin(2, p.file - 1) end
  end
  if #held == 0 then c:usage("missing operand") end
  if #held == 1 then
    -- the list parser ends an -o word at its first separator, and that is how the word is shown
    local w = argv[#argv]
    if oword[#argv] and w ~= "auto" then
      local base = w:sub(1, 2) == "-o" and #w > 2 and 3 or 1
      for k = base, #w do if seplen(w, k) then w = w:sub(1, k - 1); break end end
    end
    c:usage("missing operand after " .. q(w))
  end
  local names = { held[1].word, held[2].word }
  if names[1] == "-" and names[2] == "-" then
    c:die("both files cannot be standard input%s", reason and ": " .. reason or "")
  end
  if olist then oauto = false end
  local jf = { joinf[1] or 0, joinf[2] or 0 }
  local eol = zero and "\0" or "\n"

  local files = {}
  for i = 1, 2 do
    local f, msg = stream.open(names[i], { dash = true })
    if not f then c:die("%s: %s", Q.quotef(names[i], utf8mode), msg) end
    files[i] = f
  end

  -- splitting a line into fields
  local blankset = zero and "[^ \t\n]+" or "[^ \t]+"
  local function isblank_cp(cp)
    return cp == 32 or cp == 9 or (zero and cp == 10) or cp == 0x1680 or (cp >= 0x2000 and cp <= 0x200A and cp ~= 0x2007)
      or cp == 0x205F or cp == 0x3000
  end
  local function split(s)
    local f = {}
    if tab == false then f[1] = s; return f end
    if tab == nil then
      if not utf8mode or not s:find("[\128-\255]") then
        for w in s:gmatch(blankset) do f[#f + 1] = w end
        return f
      end
      local i, n, start = 1, #s, nil
      while i <= n do
        local len, cp = Q.mbrtoc32(s, i, n)
        if len and isblank_cp(cp) then
          if start then f[#f + 1] = s:sub(start, i - 1); start = nil end
        elseif not start then start = i end
        i = i + (len or 1)
      end
      if start then f[#f + 1] = s:sub(start) end
      return f
    end
    if utf8mode and #tab == 1 and tab:byte() >= 0x80 then
      -- a lone byte: only where it is not part of a valid character
      local i, n, start = 1, #s, 1
      while i <= n do
        local len = Q.mbrtoc32(s, i, n)
        if not len and s:byte(i) == tab:byte() then f[#f + 1] = s:sub(start, i - 1); start = i + 1 end
        i = i + (len or 1)
      end
      f[#f + 1] = s:sub(start)
      return f
    end
    local start = 1
    while true do
      local a, b = s:find(tab, start, true)
      if not a then f[#f + 1] = s:sub(start); return f end
      f[#f + 1] = s:sub(start, a - 1); start = b + 1
    end
  end
  local function fold(k) return (k:gsub("[A-Z]", string.lower)) end

  -- a fatal message once output was produced: the flush before it can fail; on a closed standard output the close
  -- at exit fails too, and that failure (EBADF) is what is reported, after the message (Debian 13's join does the same)
  local function fatal(fmt, ...)
    local ok, m, code = io.stdout:flush()
    c:warn(fmt, ...)
    if not ok and code == 9 then c.write_failed = true; c:err("join: write error: " .. text.errno(code, m) .. "\n") end
    c:exit(1)
  end

  -- standard input is given back what was read ahead of the last line used (glibc's fclose(stdin) does that)
  local function closeall() for i = 1, 2 do if files[i] then files[i]:close() end end end

  -- reading, with order checks
  local iters, lineno, last, disordered = {}, { 0, 0 }, {}, {}
  local seen_unpaired, any_disorder = false, false
  local counts = {}                          -- -o auto: fields of each file's first line
  for i = 1, 2 do iters[i] = files[i]:records(eol) end
  local function get(i, nocheck)
    local ok, rec = pcall(iters[i])
    if not ok then
      if type(rec) == "table" and rec.read then closeall(); fatal("read error: %s", rec.msg) end
      error(rec, 0)
    end
    if rec == nil then return nil end
    lineno[i] = lineno[i] + 1
    local f = split(rec)
    local key = f[jf[i] + 1] or ""
    if icase then key = fold(key) end
    local line = { s = rec, f = f, key = key }
    if not counts[i] then counts[i] = #f end
    if nocheck then return line end
    local p = last[i]
    if p and not disordered[i] and (checkmode == "on" or (checkmode == "default" and seen_unpaired)) and p.key > key then
      local m = ("%s:%d: is not sorted: %s"):format(names[i], lineno[i], rec)
      if checkmode == "on" then closeall(); fatal("%s", m) end
      c:warn("%s", m); disordered[i] = true; any_disorder = true
    end
    last[i] = line
    return line
  end

  local out = io.stdout
  local parts = {}
  local function put(n, v)
    if (v == nil or v == "") and filler then v = filler end
    parts[n] = v or ""
    return n
  end
  local function output(a, b)
    local n = 0
    for k = #parts, 1, -1 do parts[k] = nil end
    local kl, kf = a or b, a and jf[1] or jf[2]
    if olist then
      for _, sp in ipairs(olist) do
        local v
        if sp[1] == 0 then v = kl.f[kf + 1]
        else
          local l; if sp[1] == 1 then l = a else l = b end
          v = l and l.f[sp[2] + 1]
        end
        n = put(n + 1, v)
      end
    elseif oauto then
      n = put(n + 1, kl.f[kf + 1])
      for i, l in ipairs { a or false, b or false } do
        for k = 1, counts[i] or 0 do
          if k - 1 ~= jf[i] then n = put(n + 1, l and l.f[k] or nil) end
        end
      end
    else
      n = put(n + 1, kl.f[kf + 1])
      for i, l in ipairs { a or false, b or false } do
        if l then
          for k = 1, #l.f do if k - 1 ~= jf[i] then n = put(n + 1, l.f[k]) end end
        end
      end
    end
    out:write(table.concat(parts, outsep), eol)
  end
  local function lone(i, line)
    seen_unpaired = true
    if unpaired[i] then if i == 1 then output(line, nil) else output(nil, line) end end
  end

  local l1, l2
  if header then
    l1, l2 = get(1, true), get(2, true)
    if l1 or l2 then output(l1, l2) end
  end
  l1, l2 = get(1), get(2)
  while l1 and l2 do
    if l1.key < l2.key then lone(1, l1); l1 = get(1)
    elseif l1.key > l2.key then lone(2, l2); l2 = get(2)
    else
      local g1, g2, k = { l1 }, { l2 }, l1.key
      repeat l1 = get(1); if l1 and l1.key == k then g1[#g1 + 1] = l1 end until not l1 or l1.key ~= k
      repeat l2 = get(2); if l2 and l2.key == k then g2[#g2 + 1] = l2 end until not l2 or l2.key ~= k
      if not only_unpaired then
        for _, a in ipairs(g1) do for _, b in ipairs(g2) do output(a, b) end end
      end
    end
  end
  -- what is left of one file has no partner: it is read when it is printed or its order is being checked
  local check_rest = checkmode ~= "off"
  local function rest(i, l)
    while l and (unpaired[i] or check_rest) do
      if unpaired[i] then if i == 1 then output(l, nil) else output(nil, l) end end
      l = get(i)
    end
  end
  rest(1, l1); rest(2, l2)
  closeall()
  if any_disorder then fatal("input is not in sorted order") end
  return 0
end, { ... })

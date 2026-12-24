-- SPDX-License-Identifier: MIT
-- What a toybox applet supports, read from its NEWTOY option string (R.accepts in lib/rt/resolve.lua): a call with a
-- word outside it goes to the host's program of that name, or is refused (spec/01, "Finding a shipped utility on
-- PATH", rule 6). MIT
local R, vp = R, vp
local M = {}
local cache = {}

-- toybox lib/args.c: a "(long)" belongs to the option letter before it, its modifiers after it: e(expression)*;
-- the bare ones lead the string; ";" after ":" makes the argument optional, attached: -iSUFFIX, --in-place=SUFFIX;
-- "-" is a signed number (tail -c-3, -n+5).
-- The modifiers that lead the string: <N and >N, one digit each (minargs, maxargs); ? passes an unknown option on
-- as an operand (seq 5 -2 1); ^ stops at the first operand (basename NAME -SUFFIX); & reads the first word as options
-- also without a dash (tar xfC ARCHIVE DIRECTORY). An empty string
-- (NEWTOY(expr, 0)) parses no options at all
local function parse(o)
  local sh, lo, cur = {}, {}, nil
  local c = {sh = sh, lo = lo}
  if o == "" then
    c.none = true
    return c
  end
  local i, n = 1, #o
  while i <= n do
    local ch = o:sub(i, i)
    if (ch == "<" or ch == ">") and o:sub(i + 1, i + 1):match("%d") then
      i = i + 2
    elseif ch:match("[%w(%[]") then
      break
    else
      if ch == "?" then c.any = true elseif ch == "^" then c.stop = true elseif ch == "&" then c.nodash = true end
      i = i + 1
    end
  end
  local function done()
    if not cur then return end
    local arg = cur.arg and (cur.opt and "opt" or true) or false
    if cur.l then sh[cur.l] = arg end
    for _, x in ipairs(cur.longs) do lo[x] = arg end
    cur = nil
  end
  while i <= n do
    local ch = o:sub(i, i)
    if ch == "[" then
      i = (o:find("]", i, true) or n) + 1
    elseif ch == "<" or ch == ">" or ch == "=" then
      i = i + 1 + #o:match("^%-?[%d%.]*", i + 1)
    elseif ch == "(" then
      local e = o:find(")", i, true) or n
      if not cur or not cur.l and #cur.longs > 0 then
        done()
        cur = {longs = {}}
      end
      cur.longs[#cur.longs + 1] = o:sub(i + 1, e - 1)
      i = e + 1
    elseif ch:match("%w") then
      done()
      cur = {l = ch, longs = {}}
      i = i + 1
    elseif ch:match("[:%*#%%%.%-]") then
      if cur then cur.arg = true end
      i = i + 1
    elseif ch == ";" then
      if cur then cur.opt = true end
      i = i + 1
    elseif ch:find("[^ -~]") then -- (such a byte stands for an option without a letter: the names after it are its own)
      done()
      cur = {longs = {}}
      i = i + 1
    else
      i = i + 1
    end
  end
  done()
  return c
end

-- the words a leading ? lets through: toybox passes an unknown option on as an operand, which only these utilities
-- read as one; by default a negative number (seq 5 -2 1). head and tail read -NUM as GNU's obsolete -n NUM, but no
-- suffix after it (GNU's -3c is 3 bytes), so only the digits; any other letter is an option ours lacks (head -z)
local NUMBER = "^%-%.?%d"
local SIGNAL = "^%-%w+$"
local OPERAND = {head = "^%-%d+$", tail = "^%-%d+$", chmod = "^%-[ugoarwxXst,=+%-0-7]+$", stty = "^%-%a",
  chattr = "^%-%a", kill = SIGNAL, killall = SIGNAL, killall5 = SIGNAL, pkill = SIGNAL, echo = "", printf = ""}

-- a GNU program's second spelling of one option, which getopt does not count as another (grep --col: --color and
-- --colour)
local SAME = {colour = "color"}

local gnu
-- a long option as toybox's lib/args.c matches it: the name, or the start of one name only (--rfc-3 for
-- --rfc-3339). GNU's rule over GNU's names as well (lib/rt/gnulong.lua): a name the GNU program has and ours lacks,
-- or the start of one, is not an abbreviation of ours (ls --time, grep --file). -> the name ours reads, or nil
local function longname(c, name, nm)
  if c.lo[nm] ~= nil then return nm end
  local m
  for x in pairs(c.lo) do
    if x:sub(1, #nm) == nm then
      if m then return nil end
      m = x
    end
  end
  if not m then return nil end
  gnu = gnu or R.need("gnulong")
  for g in (gnu[name] or ""):gmatch("%S+") do
    if c.lo[g] == nil and g:sub(1, #nm) == nm and SAME[g] ~= m then return nil end
  end
  return m
end

-- the letters of -abc: nil and the letter when one is not ours; true when the last takes the next word as its value; then the
-- letter that takes a value, and the value attached to it
local function shorts(c, x)
  for k = 2, #x do
    local l = x:sub(k, k)
    local t = c.sh[l]
    if t == nil then return nil, l end
    if t then return t == true and k == #x, l, k < #x and x:sub(k + 1) or nil end
  end
  return false
end

-- a first word of options without a dash: each letter that takes a value takes the next word, in their order.
-- -> how many words that is, or nil when a letter is not ours
local function olds(c, x)
  local n = 0
  for l in x:gmatch(".") do
    if c.sh[l] == nil then return nil end
    if c.sh[l] == true then n = n + 1 end
  end
  return n
end

-- the applets that answer an option the GNU program lacks too with GNU's own message and status (TOYFLAG_GNUOPTS
-- in toybox's lib/toyflags.h), and the GNU program's short options (from its --help, coreutils 9.7 to 9.12): such an option
-- is ours to refuse, as the GNU program would; one only the GNU program has still goes to it
local GNUOPTS = {base32 = "diw", base64 = "diw", basename = "asz", cat = "AETbenstuv", chgrp = "HLPRcfhv",
  chmod = "HLPRcfhv", chown = "HLPRcfhv", cksum = "aclwz", comm = "123z", cut = "Mbcdfnswz", date = "dfIrRsu",
  df = "BHPTahikltvx", dirname = "z", du = "0ABDHLPSXabcdhklmstx", expand = "it", head = "cnqvz", id = "GZagnruz",
  install = "CDSTZbcdgmopstv", link = "", ln = "FLPSTbdfinrstv", ls = "1ABCDFGHILNQRSTUXZabcdfghiklmnopqrstuvwx",
  md5sum = "bctwz", mkdir = "Zmpv", mkfifo = "Zm", mknod = "Zm", mktemp = "dpqtu", mv = "STZbfintuv",
  nl = "bdfhilnpsvw", nproc = "", od = "ANSabcdfijlostvwx", paste = "dsz", readlink = "efmnqsvz",
  realpath = "ELPemqsz", rm = "IRdfirv", rmdir = "pv", seq = "fsw", sha1sum = "bctwz", sha256sum = "bctwz",
  sha512sum = "bctwz", sleep = "", sort = "CMRSTVbcdfghikmnorstuz", stat = "Lcft", tac = "brs", tail = "Fcfnqsvz",
  tee = "aip", touch = "acdfhmrt", tr = "Ccdst", truncate = "cors", tsort = "", tty = "s", uname = "aimnoprsv",
  uniq = "Dcdfisuwz", unlink = "", wc = "Lclmw", whoami = ""}
local function gnulacks(name, l, nm)
  local g = GNUOPTS[name]
  if not g then return false end
  if l then return not g:find(l, 1, true) end
  gnu = gnu or R.need("gnulong")
  for x in (gnu[name] or ""):gmatch("%S+") do
    if x:sub(1, #nm) == nm then return false end
  end
  return true
end

-- the options of the applet NAME: {sh = {LETTER = whether it takes a value}, lo = {NAME = the same}}, false without any
function M.spec(name)
  local c = cache[name]
  if c == nil then
    local o = vp.tbopts(name)
    c = o and parse(o) or false
    cache[name] = c
  end
  return c
end

-- -> whether the applet a[1] supports the call a (true when it has no option string)
function M.accepts(a)
  local name = a[1]
  local c = M.spec(name)
  if not c or c.none or c.any and not next(c.sh) and not next(c.lo) then return true end
  local i = 2
  if c.nodash and a[2] and not a[2]:match("^%-") then
    local n = olds(c, a[2])
    if not n then return false end
    i = 3 + n
  end
  while a[i] do
    local x = a[i]
    if x == "--" then return true end
    -- toybox answers --help and --version itself, before it acts on anything (main.c check_help)
    if x == "--help" or x == "--version" then return true end
    if x:sub(1, 2) == "--" then
      local raw, eq = x:match("^%-%-([^=]+)(=?)")
      local nm = raw and longname(c, name, raw)
      if not nm then return raw and gnulacks(name, nil, raw) or false end
      -- (cp --update=none: GNU's option takes a value that ours lacks; lib/cmd/cp.lua has the plain cases)
      if nm == "update" and eq == "=" then return false end
      if c.lo[nm] == true and eq == "" then i = i + 1 end
    elseif x:match("^%-.") then
      local skip, l = shorts(c, x)
      -- (a digit where ours reads counts, -5 or -3c, is left to the operand rules below)
      if skip == nil and not (c.any and l:match("%d")) and gnulacks(name, l) then return true end
      if skip == nil then
        if not (c.any and x:match(OPERAND[name] or NUMBER)) then return false end
        if c.stop then return true end
      elseif skip then
        i = i + 1
      end
    elseif c.stop then
      return true
    end
    i = i + 1
  end
  return true
end

return M

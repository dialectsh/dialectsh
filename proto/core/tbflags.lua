-- SPDX-License-Identifier: MIT
-- tbflags.lua TOYBOX: the build fails for a toybox applet with more options than its 64-bit flag word holds. Run by
-- hostlua from build.sh on the build's copy of toybox. toybox keeps an applet's flags in one unsigned long long
-- (toys.optflags), one bit per option; lib/args.c shifts 1LL by the option's index, so a 65th option is undefined
-- behaviour and on x86 lands on bit 0, the last option letter (tar --recursive-unlink acted as -s). Two checks:
-- every OPTSTR_ string in generated/flags.h (a C string: octal and other escapes), counted as lib/args.c counts
-- it, and every FLAG_ bit generated/flags.h defines (that file is kept by hand, so it can disagree with its
-- strings). MIT
local tb = assert(arg[1], 'usage: tbflags.lua TOYBOX')
local function readf(p) local f = assert(io.open(p, 'rb')); local s = f:read('a'); f:close(); return s end

-- lib/args.c parse_optflaglist: the leading modifiers, then one option per letter or bare (long); a (long) after a
-- letter, or after the ~ placeholder, belongs to it; types, | ^ space ; and <N >N =N bounds follow their option;
-- [groups] end the list
local function count(o)
  local i, n, c, cur = 1, #o, 0, nil
  while i <= n and o:sub(i, i):match('[%^<>?&0]') do
    i = i + ((o:sub(i, i) == '<' or o:sub(i, i) == '>') and 2 or 1)
  end
  while i <= n do
    local ch = o:sub(i, i)
    if ch == '[' then break end
    if not cur then cur = {}; c = c + 1 end
    if ch == '(' and cur.c ~= -1 then
      i = (o:find(')', i, true) or n) + 1
      cur.c = cur.c or -1
    elseif ch:match('[:%*#@%.%-%%|%^ ;]') then
      i = i + 1
    elseif ch:match('[<>=]') then
      i = i + 1 + #o:match('^[-+]?[%d%.]*', i + 1)
    elseif cur.c then
      cur = nil
    else
      cur.c = ch
      i = i + 1
    end
  end
  return c
end

local flags, bad = readf(tb .. '/generated/flags.h'), {}
for name, s in flags:gmatch('\n#define OPTSTR_([%w_]+) "([^\n]*)"\n') do
  s = s:gsub('\\([0-7][0-7]?[0-7]?)', function(d) return string.char(tonumber(d, 8)) end):gsub('\\(.)', '%1')
  local k = count(s)
  if k > 64 then bad[#bad + 1] = name .. ' has ' .. k .. ' options' end
end
for name, b in flags:gmatch('\n#define (FLAG_[%w_]+) %([%w_]+<<(%d+)%)') do
  if tonumber(b) > 63 then bad[#bad + 1] = name .. ' is bit ' .. b end
end
if #bad > 0 then
  io.stderr:write('build: toybox options past the 64-bit flag word (generated/flags.h): ', table.concat(bad, '; '),
    '\n  give an option no flag of its own: an alias of another (a long name after its letter, or ~(a)(b)), or one\n',
    '  flag shared by an option and its no- form where the code reads which came last from the words\n')
  os.exit(1)
end

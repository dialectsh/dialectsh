-- SPDX-License-Identifier: MIT
-- appcheck.lua TOYBOX TESTAPPLETS [REGISTRY [--list]]: the build fails for an applet without a row in the applet
-- registry, lib/applets.lua (spec/03 "Applets in-process"). Run by hostlua from build.sh, in proto/. TOYBOX is the build's copy of toybox (its
-- generated/config.h and generated/newtoys.h say which commands are compiled in); the rest are core/applets.c's
-- vp_applets, and with TESTAPPLETS=1 its test applets. A row names its stage; a stage other than thread (or test) runs
-- the applet as a child, so a new applet gets a row with stage child until its evidence is in. REGISTRY: another copy
-- of lib/applets.lua; --list prints the applets it finds instead (t/applets.py compares them with the binary's). MIT
local tb, test = assert(arg[1], 'usage: appcheck.lua TOYBOX TESTAPPLETS'), arg[2] == '1'
local function readf(p) local f = assert(io.open(p, 'rb')); local s = f:read('a'); f:close(); return s end
local cfg = {}
for k, v in readf(tb .. '/generated/config.h'):gmatch('#define CFG_([%w_]+) (%d)') do cfg[k] = v end
local names, seen = {}, {}
local function add(n) if not seen[n] then seen[n] = true; names[#names + 1] = n end end
for l in readf(tb .. '/generated/newtoys.h'):gmatch('[^\n]+') do
  local use, n = l:match('^USE_([%w_]+)%(%a+TOY%(([^,]+),')
  if use and cfg[use] == '1' then add(n) end
end
local src = readf('core/applets.c')
for n in assert(src:match('const Applet vp_applets%[%]=(%b{})'), 'core/applets.c: vp_applets'):gmatch('{"([^"]+)",') do add(n) end
if test then for n in assert(src:match('#define TESTAPPLETS (.-)\n'), 'core/applets.c: TESTAPPLETS'):gmatch('{"([^"]+)",') do add(n) end end
local rows = {}
if arg[4] == '--list' then print(table.concat(names, '\n')) os.exit(0) end
for l in dofile(arg[3] or 'lib/applets.lua'):gmatch('[^\n]+') do local n = l:match('^%s*([^%s#]%S*)%s+%S') if n then rows[n] = true end end
local miss = {}
for _, n in ipairs(names) do if not rows[n] then miss[#miss + 1] = n end end
if #miss > 0 then
  io.stderr:write('build: applets without a row in ', arg[3] or 'lib/applets.lua', ': ', table.concat(miss, ' '),
    '\n  add each with stage child (a child process) until its evidence for stage thread is in\n')
  os.exit(1)
end

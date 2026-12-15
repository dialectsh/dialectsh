-- SPDX-License-Identifier: MIT
-- files.lua CMD ARG...: the file steps of build.sh, run by hostlua (core/hostlua.c), so the build needs no mkdir, cp, rm, ln or mv. MIT
--   mkdir DIR...      make each directory and its parents (mkdir -p)
--   rm PATH...        remove files and whole trees; missing ones are fine (rm -rf)
--   cp SRC DST        copy the tree SRC to DST, which must not exist, keeping permission bits (cp -R)
--   ln OLD NEW...     hard-link each NEW to OLD, replacing it (ln -f)
--   mv OLD NEW        rename
--   version FILE      print the value of the line R.VERSION="..." in FILE (lib/runtime.lua); none is an error
local cmd = arg[1]
local function die(m) io.stderr:write('files.lua: ', m, '\n'); os.exit(1) end
local function ok(r, e) if not r then die(e) end; return r end

local function mkdirp(d)
  if fs.type(d) == 'dir' then return end
  local up = d:match('^(.*[^/])/+[^/]+/*$')
  if up then mkdirp(up) end
  ok(fs.mkdir(d))
end
local function rm(p)
  local t = fs.type(p)
  if t == 'dir' then for _, n in ipairs(ok(fs.dir(p))) do rm(p .. '/' .. n) end end
  if t then ok(os.remove(p)) end
end
local function cp(a, b)
  local t = fs.type(a)
  if t == 'dir' then
    ok(fs.mkdir(b))
    for _, n in ipairs(ok(fs.dir(a))) do cp(a .. '/' .. n, b .. '/' .. n) end
  elseif t == 'file' then
    local i = ok(io.open(a, 'rb')); local s = i:read('a'); i:close()
    local o = ok(io.open(b, 'wb')); o:write(s); o:close()
  else die(a .. ': ' .. tostring(t) .. ' not copied') end
  ok(fs.chmod(b, ok(fs.mode(a))))
end

if cmd == 'mkdir' then for i = 2, #arg do mkdirp(arg[i]) end
elseif cmd == 'rm' then for i = 2, #arg do rm(arg[i]) end
elseif cmd == 'cp' and #arg == 3 then
  if fs.type(arg[3]) then die(arg[3] .. ': exists') end
  cp(arg[2], arg[3])
elseif cmd == 'ln' and #arg >= 3 then
  for i = 3, #arg do
    local t = fs.type(arg[i]); if t == 'dir' then die(arg[i] .. ': a directory') end
    if t then ok(os.remove(arg[i])) end; ok(fs.link(arg[2], arg[i]))
  end
elseif cmd == 'mv' and #arg == 3 then ok(os.rename(arg[2], arg[3]))
elseif cmd == 'version' and #arg == 2 then
  local i = ok(io.open(arg[2], 'rb')); local s = i:read('a'); i:close()
  local v = ('\n' .. s):match('\nR%.VERSION="([^"\n]*)"\r?\n')
  if not v or v == '' then die('no R.VERSION in ' .. arg[2]) end
  io.stdout:write(v, '\n')
else die('usage: files.lua mkdir|rm|cp|ln|mv|version ARG...') end

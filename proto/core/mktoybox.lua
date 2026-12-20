-- SPDX-License-Identifier: MIT
-- mktoybox.lua OUT FILE...: make toybox's state thread-local, run by the plain Lua that build.sh builds first. MIT
-- OUT is a fresh copy of toybox (build.sh copies it). FILE... are the toys/*/*.c and lib/*.c paths relative to OUT;
-- they are sorted here by byte order. Writes OUT/SOURCES, the sources to compile.
local out = assert(arg[1], 'usage: mktoybox.lua OUT FILE...')

local function readf(p) local f = assert(io.open(p, 'rb')); local s = f:read('a'); f:close(); return s end
local function writef(p, s) local f = assert(io.open(p, 'wb')); f:write(s); f:close() end
-- replace plain text everywhere; at_bol: only at the start of a line. Returns the new string and the count
local function plain(s, old, new, at_bol)
  local r, i, c, from = {}, 1, 0, 1
  while true do
    local a, b = s:find(old, from, true)
    if not a then break end
    if at_bol and a > 1 and s:sub(a - 1, a - 1) ~= '\n' then from = a + 1
    else r[#r + 1] = s:sub(i, a - 1); r[#r + 1] = new; i = b + 1; from = b + 1; c = c + 1 end
  end
  r[#r + 1] = s:sub(i)
  return table.concat(r), c
end
-- ed(file, {old, new[, 'bol']}...): each edit must apply at least once
local function ed(f, ...)
  local p = out .. '/' .. f; local s = readf(p)
  for _, e in ipairs {...} do
    local n; s, n = plain(s, e[1], e[2], e[3] == 'bol')
    assert(n > 0, f .. ': ' .. e[1])
  end
  writef(p, s)
end

ed('toys.h', {'extern struct toy_context {', 'extern _Thread_local struct toy_context {', 'bol'},
  {'extern char **environ, toybuf[4096], libbuf[4096];', 'extern _Thread_local char toybuf[4096], libbuf[4096];', 'bol'})
ed('generated/globals.h', {'extern union', 'extern _Thread_local union', 'bol'})
do
  -- main.c: its main() goes (from its first line to the end of the file), and so does resetting every signal
  local p = out .. '/main.c'; local s = readf(p)
  local a = s:find('\nint main(int argc, char *argv[])\n{', 1, true)
  assert(a, 'main.c: main'); s = s:sub(1, a)
  writef(p, s)
end
ed('main.c', {'struct toy_context toys;', '_Thread_local struct toy_context toys;', 'bol'},
  {'union global_union this;', '_Thread_local union global_union this;', 'bol'},
  {'char toybuf[4096], libbuf[4096];', '_Thread_local char toybuf[4096], libbuf[4096];', 'bol'},
  {'    for (i = 0; i<NSIG; i++) signal(i, SIG_DFL);', '', 'bol'})
ed('lib/xwrap.c', {'pid_t xpopen_setup(', 'pid_t tb_unused_popen(', 'bol'}, {'return xpopen_setup(', 'return xpopen_setup('},
  {'int xwaitpid(', 'int tb_unused_waitpid(', 'bol'}, {'void xexec(', 'void tb_unused_xexec(', 'bol'})
ed('lib/xwrap.c', {'void xsignal_flags(', 'void tb_unused_xsignal(', 'bol'})
ed('lib/hash.c', {'static unsigned long long sha512nofloat', 'static const unsigned long long sha512nofloat', 'bol'})
ed('lib/lib.c', {'static void (*do_lines_bridge', 'static _Thread_local void (*do_lines_bridge', 'bol'},
  {'if (err<0 && CFG_TOYBOX_HELP)', 'if (err<0 && CFG_TOYBOX_HELP_DASHDASH)'},
  {'static char *tempfile2zap;', 'static _Thread_local char *tempfile2zap;', 'bol'})
-- ls sorts names under the locale its environment names (LC_ALL, LC_COLLATE, LANG), as GNU ls does (tb_collate, core/vp.c)
ed('toys/posix/ls.c', {'  if (!ret && (flags&FLAG_a)) ret = strcmp(s1, s2);', '  if (!ret && (flags&FLAG_a)) ret = tb_collate(s1, s2);', 'bol'},
  {'#include "toys.h"', '#include "toys.h"\nint tb_collate(const char *, const char *);', 'bol'})
-- (FLAG(L)?stat:lstat)(...) takes the functions' addresses past tbshim.h's function-like macros: call each by name
ed('toys/other/stat.c', {'(FLAG(L) ? stat : lstat)(TT.file, (void *)&TT.stat)',
    '(FLAG(L) ? stat(TT.file, (void *)&TT.stat) : lstat(TT.file, (void *)&TT.stat))'})
-- sort: a NUL byte inside a line ended its string, and the rest of the line was lost without a word (GNU sort keeps
-- it); the input is refused instead
ed('toys/posix/sort.c', {"  if (!FLAG(z) && len && line[len-1]=='\\n') line[--len] = 0;",
  "  if (!FLAG(z) && len && line[len-1]=='\\n') line[--len] = 0;\n  if (!FLAG(z) && strlen(line) != (size_t)len) { toys.exitval = 2; error_exit(\"%s: line %u holds a NUL byte, which this sort cannot keep (sort -z takes NUL-ended lines)\", TT.name, TT.linecount+1); }", 'bol'})
-- ls: a command-line argument it cannot reach or a directory named there it cannot read is GNU's status 2 (serious
-- trouble); one met below them stays 1
ed('toys/posix/ls.c', {'        perror_msg_raw(*s);\n        free(dt);', '        perror_msg_raw(*s); toys.exitval = 2;\n        free(dt);'},
  {'  if (-1 == dirfd) {\n    perror_msg_raw(indir->name);\n',
      '  if (-1 == dirfd) {\n    perror_msg_raw(indir->name); if (indir->parent && !indir->parent->parent) toys.exitval = 2;\n'})
ed('toys/posix/cpio.c', {'(FLAG(L)?stat:lstat)(name, &st)', '(FLAG(L)?stat(name, &st):lstat(name, &st))'})

local cfg = {}
for k, v in readf(out .. '/generated/config.h'):gmatch('#define CFG_([%w_]+) (%d)') do cfg[k] = v end

-- a command source is needed if any of its commands is enabled
local dirs, libs = {}, {}
for i = 2, #arg do
  local d = arg[i]:match('^toys/([^/]+)/[^/]+%.c$')
  if d then dirs[d] = dirs[d] or {}; table.insert(dirs[d], arg[i])
  elseif arg[i]:match('^lib/[^/]+%.c$') then libs[#libs + 1] = arg[i]
  else error('mktoybox: unexpected file ' .. arg[i]) end
end
local L = {}
for _, d in ipairs {'posix', 'lsb', 'other', 'pending', 'net', 'android'} do
  local fs = dirs[d] or {}; table.sort(fs)
  for _, f in ipairs(fs) do
    local t = readf(out .. '/' .. f)
    for c in ('\n' .. t):gmatch('\nconfig ([%w_]+)') do
      if cfg[c] == '1' then L[#L + 1] = f; break end
    end
  end
end
table.sort(libs)
for _, f in ipairs(libs) do L[#L + 1] = f end
L[#L + 1] = 'main.c'

-- "static " starting a declaration (not a function) that is not const, inline or already _Thread_local: the
-- rest of its line reaches ';' or '=' before any '(' or ')'
local function isdecl(t, i)
  local r = t:sub(i, i + 7)
  if r:sub(1, 7) == '_Thread' then return false end
  for _, w in ipairs {'const', 'inline'} do
    if t:sub(i, i + #w - 1) == w and not t:sub(i + #w, i + #w):find('^[%w_]') then return false end
  end
  return t:find('^[^()\n]*[;=]', i) ~= nil
end
-- remaining statics, function-level and file-level data. Indented: "static " after whitespace that holds a line
-- start (so a column-0 one after a blank line counts as indented). Column 0: also not "struct NAME {".
local function tls(t)
  local r, i, from = {}, 1, 1
  while true do
    local a = t:find('static ', from, true)
    if not a then break end
    local j = a
    while j > 1 and t:sub(j - 1, j - 1):find('^%s') do j = j - 1 end
    local ok = false
    if j == 1 and a > 1 then ok = true end
    for q = j, a - 2 do if t:sub(q, q) == '\n' then ok = true; break end end
    if ok and isdecl(t, a + 7) then r[#r + 1] = t:sub(i, a + 6); r[#r + 1] = '_Thread_local '; i = a + 7 end
    from = a + 7
  end
  r[#r + 1] = t:sub(i)
  t = table.concat(r); r, i, from = {}, 1, 1
  while true do
    local a = t:find('static ', from, true)
    if not a then break end
    if (a == 1 or t:sub(a - 1, a - 1) == '\n') and isdecl(t, a + 7) and not t:find('^struct [%w_]+ {', a + 7) then
      r[#r + 1] = t:sub(i, a + 6); r[#r + 1] = '_Thread_local '; i = a + 7
    end
    from = a + 7
  end
  r[#r + 1] = t:sub(i)
  return table.concat(r)
end
for _, f in ipairs(L) do local p = out .. '/' .. f; writef(p, tls(readf(p))) end
writef(out .. '/SOURCES', table.concat(L, '\n') .. '\n')
print(#L .. ' toybox sources')

-- cp/mv/install: TT.destname already contains the separator. Skipping another
-- byte for a slash-terminated directory truncates the basename in the refusal.
ed('toys/posix/cp.c',
  {"TT.destname+len+(len && destname[len-1]=='/')", "TT.destname+len"})

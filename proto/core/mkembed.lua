-- SPDX-License-Identifier: MIT
-- mkembed.lua LIST OUT.c: the library a release build carries (build.sh, DSH_RELEASE=1), run by hostlua. MIT
-- LIST is core/embed.lst. OUT.c defines, all read-only data (core/vp_lib.c reads them):
--   dsh_libcN       the chunks, N from 0: each one string literal of at most CHUNK bytes, so at most 4095 with the NUL
--                   the standard counts (C11 5.2.4.1's minimum limit); the arrays are declared without the NUL
--   dsh_libchunk    every chunk in order, {dsh_libcN, length}: first the dictionary's, then each file's, by name.
--                   A file's first chunk starts with its name, the rest of its chunks hold only its bytes
--   dsh_libdictlen  the length of the zstd dictionary all files are compressed against (0 under DSH_EMBEDZ=0)
--   dsh_libdictn    the number of chunks it takes, at the start of dsh_libchunk
--   dsh_libindex    one entry per file, by name in byte order: {first chunk, chunks, name length, length, stored length}
--   dsh_libcount    the number of entries: each file, and its bytecode (below)
-- No literal can exceed the limit: each chunk is checked here, and core/gate.lua checks the symbols' sizes.
-- Compression: one dictionary is trained here over all the files (zstd's COVER builder, fixed parameters, one thread:
-- the same files give the same bytes), then each file is one zstd frame of its own against it, at level LEVEL, so
-- the seam can read any file alone; it feeds a file's chunks one after another to the decompressor. A file whose
-- frame is not smaller, and every file under DSH_EMBEDZ=0 (for debugging: the plain text is then in the binary), is
-- stored as it is (stored length 0), chunked the same way. Each frame is decompressed here and compared before it
-- is written. hostlua has the zstd compressor and dictionary builder; the dialectsh binary has only the decompressor
-- (and its own zstd for the zstd utility). The bytecode of the files a `plain NAME...` line names is stored as it is:
-- the files every start reads, which it then takes without decompressing them.
-- The files: every *.lua under each directory of LIST, but those an `exclude NAME` line names (a file, or a directory
-- of them, by its name under the library root). A symbolic link there (file or directory) stops the build;
-- and when git is on PATH and the tree is a git work tree, so does a *.lua file git does not track (a build from a
-- tarball, without git, is not checked).
-- build.sh's size gate (core/gate.lua --text) counts the symbols above as the embedded library, and no others.
local list, out = assert(arg[1], 'usage: mkembed.lua LIST OUT.c'), assert(arg[2], 'usage: mkembed.lua LIST OUT.c')
local function readf(p) local f = assert(io.open(p, 'rb')); local s = f:read('a'); f:close(); return s end
local base = list:match('^(.*)/core/[^/]*$') or '.'
-- the dictionary: its size and COVER's segment and d-mer sizes, chosen by measurement (spec/01-architecture.md)
local LEVEL, DICT, K, D = 19, 32 * 1024, 98, 6
-- the longest chunk: 4094 bytes and the NUL make the 4095 a C compiler must accept in a string literal
local CHUNK = 4094

local function die(msg) io.stderr:write('mkembed: ', msg, '\n'); os.exit(1) end

-- every *.lua file under dir, as a path below it; a symbolic link stops the build
local function walk(dir, rel, acc)
  local names = assert(fs.dir(dir)); table.sort(names)
  for _, n in ipairs(names) do
    local p, r = dir .. '/' .. n, rel == '' and n or rel .. '/' .. n
    local t = fs.type(p)
    if t == 'link' then die(p .. ' is a symbolic link: the library embeds only real files and directories')
    elseif t == 'dir' then walk(p, r, acc) elseif t == 'file' and n:sub(-4) == '.lua' then acc[#acc + 1] = r end
  end
  return acc
end

local function shq(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
-- the files git tracks below base/dir, as paths below dir; nil when there is no git or no work tree
local function tracked(dir)
  local q = shq(base .. '/' .. dir)
  local p = io.popen('git -C ' .. q .. ' rev-parse --is-inside-work-tree 2>/dev/null')
  local inside = p and p:read('a') or ''
  if p then p:close() end
  if inside:match('^%s*(.-)%s*$') ~= 'true' then return nil end
  -- ls-files names the files below the directory it runs in, relative to it; -z: as they are, not quoted
  p = assert(io.popen('git -C ' .. q .. ' ls-files -z .'))
  local s = p:read('a')
  if not p:close() then die('git ls-files failed in ' .. base .. '/' .. dir) end
  local t = {}
  for f in s:gmatch('([^\0]+)\0') do t[f] = true end
  return t
end

local files, seen, untracked, excluded, plainbc = {}, {}, {}, {}, {}
for line in readf(list):gmatch('[^\n]+') do
  -- exactly `exclude NAME`: another operand or a trailing comment would leave the file in, so it stops the build
  if line:match('^%s*exclude%f[%s\0]') then
    local x = line:match('^%s*exclude%s+(%S+)%s*$')
    if not x then die('embed.lst: bad line: ' .. line) end
    excluded[#excluded + 1] = x
  end
  -- `plain NAME...`: the bytecode of these files is stored as it is, not compressed (read at every start)
  if line:match('^%s*plain%f[%s\0]') then
    local k = 0
    for x in line:gmatch('%S+') do
      if k > 0 then plainbc[x] = false end
      k = k + 1
    end
    if k < 2 then die('embed.lst: bad line: ' .. line) end
  end
end
-- a name an exclude line covers: the name itself, or a file below it as a directory
local function isexcluded(nm)
  for _, x in ipairs(excluded) do
    if nm == x or nm:sub(1, #x + 1) == x .. '/' then return true end
  end
  return false
end
for line in readf(list):gmatch('[^\n]+') do
  if not line:match('^%s*#') and not line:match('^%s*exclude%f[%s\0]') and not line:match('^%s*plain%f[%s\0]')
      and line:match('%S') then
    local dir, name, switch = line:match('^%s*(%S+)%s+(%S+)%s*(%S*)%s*$')
    assert(dir, 'embed.lst: bad line: ' .. line)
    if switch == '' or (os.getenv(switch) or '1') ~= '0' then
      local git = tracked(dir)
      for _, r in ipairs(walk(base .. '/' .. dir, '', {})) do
        local nm = name == '.' and r or name .. '/' .. r
        assert(not seen[nm], 'embed.lst: two files named ' .. nm)
        seen[nm] = true
        if not isexcluded(nm) then
          if git and not git[r] then untracked[#untracked + 1] = dir .. '/' .. r end
          files[#files + 1] = {name = nm, path = base .. '/' .. dir .. '/' .. r}
        end
      end
    end
  end
end
if #untracked > 0 then die('files git does not track would be embedded (git add them, or remove them): ' .. table.concat(untracked, ' ')) end
table.sort(files, function(a, b) return a.name < b.name end)

-- a C string literal, a line of the source per line of the text; octal escapes, so no digit after one can join it
local function lit(s, o)
  o[#o + 1] = '"'
  local i, n = 1, #s
  while i <= n do
    local j = s:find('[^ !#->@-Z%[%]^-~]', i)
    if not j then o[#o + 1] = s:sub(i); break end
    if j > i then o[#o + 1] = s:sub(i, j - 1) end
    local c = s:byte(j)
    if c == 10 then o[#o + 1] = j < n and '\\n"\n"' or '\\n' else o[#o + 1] = ('\\%03o'):format(c) end
    i = j + 1
  end
  o[#o + 1] = '"'
end

local z = (os.getenv('DSH_EMBEDZ') or '1') ~= '0'
local plain, texts = 0, {}
for i, f in ipairs(files) do
  f.text = readf(f.path)
  local path, sh, jobs = os.getenv("DSH_DEFAULT_PATH"), os.getenv("DSH_SH"), os.getenv("DSH_EXIT_JOBS")
  if f.name == "runtime.lua" and (path or jobs or (sh and sh ~= "sh")) then
    local init = ("R.defaultpath, R.shmode = %q, %q"):format(path, sh)
    if jobs then init = init .. (" R.exitjobs = %q"):format(jobs) end
    f.text = f.text:gsub("%-%- embedded shell defaults", function() return init end, 1)
  end
  plain = plain + #f.text
  texts[i] = f.text
end
local dict = ''
if z then dict = zstd.train(texts, DICT, LEVEL, K, D) end
-- each file also as Lua bytecode, under the name BC .. its name (BC sorts before any name and is no directory a
-- script can list): string.dump of the file compiled here under the chunk name the runtime loads it by, LIBROOT/NAME
-- (runtime.lua: by its name alone, core/vp.c loadboot), with its debug information. hostlua is the same Lua, so a
-- release build starts without compiling its library; vp_lib.c checks that the format is its own and compiles the
-- text when not (a host Lua whose types differ from the target's, as in a cross build). The text stays for
-- vp.libread
local BC = '\1bc/'
-- (LIBROOT from the vp_int.h beside this script: the tree embedded may be any directory)
local root = readf(((arg[0] or ''):match('^(.*)/[^/]*$') or '.') .. '/vp_int.h'):match('#define LIBROOT "([^"]*)"')
if not root then die('core/vp_int.h: no LIBROOT') end
local nsrc = #files
for i = 1, nsrc do
  local f = files[i]
  local cn = '@' .. (f.name == 'runtime.lua' and f.name or root .. '/' .. f.name)
  local fn, e = load(f.text, cn, 't')
  if not fn then die('cannot compile ' .. f.name .. ': ' .. tostring(e)) end
  files[#files + 1] = {name = BC .. f.name, text = string.dump(fn, false), plain = plainbc[f.name] ~= nil}
  if plainbc[f.name] ~= nil then plainbc[f.name] = true end
end
for x, found in pairs(plainbc) do
  if not found then die('embed.lst: plain ' .. x .. ': no such file in the library') end
end
table.sort(files, function(a, b) return a.name < b.name end)
local o = {'/* made by core/mkembed.lua from core/embed.lst: do not edit */\n',
  'struct dsh_libchunk { const char *p; unsigned n; };\n',
  'struct dsh_libent { unsigned first, nchunk, nlen, len, zlen; };\n'}
local chunks, total = {}, 0
-- s cut into chunks of at most CHUNK bytes (none for an empty s), each a literal of its own; the index of the first
local function put(s)
  local first = #chunks
  for i = 1, #s, CHUNK do
    local c, n = s:sub(i, i + CHUNK - 1), #chunks
    if #c > CHUNK then die('a chunk of ' .. #c .. ' bytes') end
    o[#o + 1] = ('const char dsh_libc%d[%d] =\n'):format(n, #c)
    lit(c, o)
    o[#o + 1] = ';\n'
    chunks[n + 1] = ('{dsh_libc%d,%d}'):format(n, #c)
    total = total + #c
  end
  return first, #chunks - first
end
local _, dictn = put(z and dict or '')
for _, f in ipairs(files) do
  local s = f.text
  f.len, f.zlen = #s, 0
  if z and not f.plain then
    local c = zstd.compress(s, LEVEL, dict)
    if zstd.decompress(c, #s, dict) ~= s then die('zstd round trip failed: ' .. f.name) end
    if #c < #s then s, f.zlen = c, #c end
  end
  if #f.name > CHUNK then die('a name longer than ' .. CHUNK .. ' bytes: ' .. f.name) end
  f.first, f.nchunk = put(f.name .. s)
end
o[#o + 1] = 'const struct dsh_libchunk dsh_libchunk[] = {\n'
o[#o + 1] = table.concat(chunks, ',\n')
o[#o + 1] = ('};\nconst unsigned dsh_libdictlen = %d, dsh_libdictn = %d;\n'):format(#dict, dictn)
o[#o + 1] = 'const struct dsh_libent dsh_libindex[] = {\n'
local idx = {}
for i, f in ipairs(files) do idx[i] = ('{%d,%d,%d,%d,%d}'):format(f.first, f.nchunk, #f.name, f.len, f.zlen) end
o[#o + 1] = table.concat(idx, ',\n')
o[#o + 1] = ('};\nconst unsigned dsh_libcount = %d;\n'):format(#files)
local w = assert(io.open(out, 'wb')); w:write(table.concat(o)); w:close()
print(('embed: %d files (and their bytecode), %d bytes of data in %d chunks of at most %d (%d as text; %s)'):format(nsrc, total, #chunks,
  CHUNK, plain, z and ('zstd -%d, dictionary %d'):format(LEVEL, #dict) or 'DSH_EMBEDZ=0: stored'))

-- SPDX-License-Identifier: MIT
-- gate.lua O "LIBS": the symbol gates of build.sh, on the objects in build dir O, run by hostlua. MIT
-- It reads the ELF objects itself (32 or 64 bit, either byte order), so the gates need no readelf, nm, sed, awk or grep.
-- GATE=0 skips the writable-data gate (kefir puts const data in writable sections).
-- gate.lua --dump OBJ...: print each object's lists ("W name": writable data, "U name": undefined, "G name": defined
-- global), to check this reader against readelf and nm (bootstrap/scripts/gatecmp.sh).

local function readf(p) local f = assert(io.open(p, 'rb')); local s = f:read('a'); f:close(); return s end

-- syms(path): a list of {name, type, bind, shndx, sec, size, value} and the sections {name, flags, addr ...}, by section
-- index, a reader of 4-byte words in the file's byte order, and whether it is 64-bit. sec is the index of the section that holds the symbol,
-- nil for none (undefined, absolute, common)
local function elf(path)
  local s = readf(path)
  assert(s:sub(1, 4) == '\127ELF', path .. ': not an ELF file')
  local c64, e = s:byte(5) == 2, s:byte(6) == 2 and '>' or '<'
  local function u(fmt, at) return (string.unpack(e .. fmt, s, at + 1)) end
  local shoff, shentsize, shnum, shstrndx
  if c64 then shoff, shentsize, shnum, shstrndx = u('I8', 0x28), u('I2', 0x3a), u('I2', 0x3c), u('I2', 0x3e)
  else shoff, shentsize, shnum, shstrndx = u('I4', 0x20), u('I2', 0x2e), u('I2', 0x30), u('I2', 0x32) end
  local function sh(i)
    local b = shoff + i * shentsize
    if c64 then
      return {name = u('I4', b), type = u('I4', b + 4), flags = u('I8', b + 8), addr = u('I8', b + 16), offset = u('I8', b + 24), size = u('I8',
          b + 32), link = u('I4', b + 40), entsize = u('I8', b + 56)}
    end
    return {name = u('I4', b), type = u('I4', b + 4), flags = u('I4', b + 8), addr = u('I4', b + 12), offset = u('I4', b + 16), size = u('I4', b + 20),
        link = u('I4', b + 24), entsize = u('I4', b + 36)}
  end
  -- extended numbering: the real count and string table index are in section 0
  if shoff ~= 0 and shnum == 0 then shnum = sh(0).size end
  if shoff ~= 0 and shstrndx == 0xffff then shstrndx = sh(0).link end
  local secs = {}
  for i = 0, shnum - 1 do secs[i] = sh(i) end
  local function str(sec, off) return (string.unpack('z', s, secs[sec].offset + off + 1)) end
  for i = 0, shnum - 1 do secs[i].sname = shstrndx ~= 0 and str(shstrndx, secs[i].name) or '' end
  -- a table's extended section indices: the SHT_SYMTAB_SHNDX section that links to it
  local syms, xndxof = {}, {}
  for i = 0, shnum - 1 do if secs[i].type == 18 then xndxof[secs[i].link] = secs[i] end end
  for i = 0, shnum - 1 do
    local t, xndx = secs[i], xndxof[i]
    if t.type == 2 then
      local es = t.entsize ~= 0 and t.entsize or (c64 and 24 or 16)
      for k = 1, t.size // es - 1 do
        local b = t.offset + k * es
        local nm, info, shndx, size, value
        if c64 then nm, info, shndx, size, value = u('I4', b), u('B', b + 4), u('I2', b + 6), u('I8', b + 16), u('I8', b + 8)
        else nm, info, shndx, size, value = u('I4', b), u('B', b + 12), u('I2', b + 14), u('I4', b + 8), u('I4', b + 4) end
        local sec = shndx > 0 and shndx < 0xff00 and shndx or nil
        if shndx == 0xffff and xndx then shndx = u('I4', xndx.offset + k * 4); sec = shndx > 0 and shndx or nil end
        syms[#syms + 1] = {name = str(t.link, nm), type = info & 15, bind = info >> 4, shndx = shndx, sec = sec, size = size, value = value}
      end
    end
  end
  return syms, secs, function(at) return u('I4', at) end, c64
end

-- writable data: objects in sections with SHF_WRITE but not SHF_TLS, leaving out .data.rel.ro.
-- By flag, not name: tcc calls read-only data .data.ro. Common symbols (SHN_COMMON, 0xfff2: a tentative definition such
-- as "int x;" under -fcommon or an older compiler, STT_OBJECT or STT_COMMON) have no section but become writable data
-- (.bss) when linked, so they count too
local function wdata(syms, secs)
  local r = {}
  for _, y in ipairs(syms) do
    local x = y.sec and secs[y.sec]
    if y.shndx == 0xfff2 and (y.type == 1 or y.type == 5) and y.name ~= '' then r[#r + 1] = y.name
    elseif y.type == 1 and x and x.flags & 1 ~= 0 and x.flags & 0x400 == 0 and not x.sname:find('rel.ro', 1, true) then r[#r + 1] = y.name end
  end
  return r
end
-- undefined symbols (nm -u)
local function undef(syms)
  local r = {}
  for _, y in ipairs(syms) do if y.shndx == 0 and y.name ~= '' then r[#r + 1] = y.name end end
  return r
end
-- defined global, weak and unique symbols (nm -g without U, w, v)
local function globals(syms)
  local r = {}
  for _, y in ipairs(syms) do
    if y.shndx ~= 0 and (y.bind == 1 or y.bind == 2 or y.bind == 10) and y.type ~= 3 and y.type ~= 4 and y.name ~= '' then r[#r + 1] = y.name end
  end
  return r
end

if arg[1] == '--dump' then
  for i = 2, #arg do
    local syms, secs = elf(arg[i])
    for _, n in ipairs(wdata(syms, secs)) do print(arg[i], 'W', n) end
    for _, n in ipairs(undef(syms)) do print(arg[i], 'U', n) end
    for _, n in ipairs(globals(syms)) do print(arg[i], 'G', n) end
  end
  return
end

-- gate.lua --text FILE MAX LIBMAX: the size gates; text as size(1) counts it (allocated sections that are not writable).
-- The embedded library of a release build (the data objects core/mkembed.lua makes: the chunks dsh_libcN, the table
-- dsh_libchunk, dsh_libdictlen, dsh_libdictn, dsh_libindex and dsh_libcount) is gated apart, at most LIBMAX bytes
-- (none for either: measured and reported, not gated);
-- the rest, the native code and its read-only data, at most MAX
if arg[1] == '--text' then
  local syms, secs, word, c64 = elf(arg[2])
  local n, lib, text, tab = 0, 0, {}, false
  for i = 1, #secs do local x = secs[i]; if x.flags & 2 ~= 0 and x.flags & 1 == 0 and x.type ~= 8 then n = n + x.size; text[i] = true end end
  for i = 1, #secs do if secs[i].type == 2 then tab = true end end
  -- the size gates read symbols: a stripped binary cannot be measured, so it fails, not passes with no library
  if not tab then io.stderr:write(('GATE: %s has no symbol table (the gates measure the unstripped build)\n'):format(arg[2])); os.exit(1) end
  local function fail(fmt, ...) io.stderr:write(('GATE: %s: ' .. fmt .. '\n'):format(arg[2], ...)); os.exit(1) end
  -- exactly the objects mkembed.lua makes, each once: the chunks dsh_libc0 .. dsh_libcN, as many as dsh_libchunk
  -- lists, and none longer than 4094 bytes (a string literal of 4095 with its NUL, C11 5.2.4.1). Any other data
  -- object named dsh_lib* fails the gate. One in a writable section (kefir) was never counted as text
  local libsym, nc, top, tabn, seen = {dsh_libchunk = true, dsh_libdictlen = true, dsh_libdictn = true, dsh_libindex = true, dsh_libcount = true}, 0,
      -1, nil, {}
  for _, y in ipairs(syms) do
    if y.type == 1 and y.sec and y.name:sub(1, 7) == 'dsh_lib' then
      local c = y.name:match('^dsh_libc(%d+)$')
      if not (libsym[y.name] or c) or seen[y.name] then fail('%s is not a data object of core/mkembed.lua, or is there twice', y.name) end
      seen[y.name] = true
      if c then
        nc, top = nc + 1, math.max(top, tonumber(c))
        if y.size > 4094 then fail('%s is %d bytes, a string literal longer than 4095 with its NUL', y.name, y.size) end
      end
      if y.name == 'dsh_libchunk' then tabn = y.size // (c64 and 16 or 8) end
      lib = lib + y.size; if text[y.sec] then n = n - y.size end
    end
  end
  if nc > 0 and (top + 1 ~= nc or tabn ~= nc) then fail('%d dsh_libcN objects, numbered to %d, and dsh_libchunk lists %s', nc, top, tostring(tabn)) end
  local function limit(a) if a ~= 'none' then return tonumber(a or '0') end end
  local max, libmax = limit(arg[3]), limit(arg[4])
  if max and n > max then io.stderr:write(('GATE: %s has %d bytes of native text, more than %d\n'):format(arg[2], n, max)); os.exit(1) end
  if libmax and lib > libmax then io.stderr:write(('GATE: %s embeds %d bytes of library, more than %d (core/embed.lst)\n'):format(arg[2], lib, libmax)); os.exit(1) end
  local function gate(m) return m and 'gate ' .. m or 'no gate' end
  print(('size: %d bytes of native text (%s), %d bytes of embedded library (%s)'):format(n, gate(max), lib, gate(libmax)))
  return
end

local O, LIBS = assert(arg[1], 'usage: gate.lua O LIBS'), arg[2] or ''
local function set(s) local t = {}; for w in s:gmatch('%S+') do t[w] = true end; return t end
-- objects in dir D whose names start with P and end in .o, by byte order
local function objs(d, p)
  local r = {}
  for _, n in ipairs(assert(fs.dir(d))) do if n:sub(1, #p) == p and n:sub(-2) == '.o' then r[#r + 1] = d .. '/' .. n end end
  table.sort(r); return r
end
local failed = false
local function check(what, list, bad)
  local seen, r = {}, {}
  for _, f in ipairs(list) do
    local syms, secs = elf(f)
    for _, n in ipairs(bad(syms, secs)) do if not seen[n] then seen[n] = true; r[#r + 1] = n end end
  end
  if #r > 0 then table.sort(r); io.stderr:write('GATE: ', what, table.concat(r, ' '), '\n'); failed = true end
end
local gate_w = os.getenv('GATE') ~= '0'
-- names that may stay writable: effectively constant, or compiler-local labels
local tb_ok = set 'EMPTY version proctab toy_list toybox_version help_data OPS facilitynames prioritynames'
-- made by the compiler: local labels (.L*); AddressSanitizer's one-definition-rule indicators (__odr_asan.*, one byte
-- per global) and clang's ___asan_globals_registered, the flag its AddressSanitizer constructor sets once per module
local function made(n) return n:sub(1, 2) == '.L' or n:sub(1, 5) == '__odr' or n == '___asan_globals_registered' end
local function app_ok(n) return tb_ok[n] or tb_ok[n:match('^tb_(.*)') or ''] or made(n) end
-- the PCRE2 defaults are only ever copied; the other PCRE2 names are tables never written (gcc -O2 moves them to .rodata, tcc does not)
local lib_ok = set '_pcre2_unicode_version_8 _pcre2_default_compile_context_8 _pcre2_default_match_context_8 _pcre2_default_convert_context_8 g_debuglevel g_poolCtx g_ZSTD_threading_useless_symbol'
-- libbzip2's CRC and randomisation tables (bz) are never written; upstream declares them without const
local lib_tab = set 'BZ2_crc32Table BZ2_rNums meta_extra_lengths chartypeoffset posix_substitutes configured_link_size pcre2_escaped_literals posix_meta_escapes posix_classes'
-- curl (cu): the allocator hooks, the SSL backend choice, the init counter and lock, and the hash seed are written once by
-- curl_global_init (core/mod_http.c calls it under pthread_once); the connection filter types are never written; the version
-- buffers are written only by curl_version*, which dialectsh never calls. mbedTLS (mb): the PSA state and the mutex hooks are
-- guarded by its own mutexes (MBEDTLS_THREADING_C); the lazily built lists (ciphersuites, curves, ciphers) are built once
-- under core/mod_http.c's pthread_once, before any transfer. Never written: Curl_trc_feat_ids, mbedtls_ct_zero (a volatile 0)
local cu_ok = set 'Curl_ccalloc Curl_cfree Curl_cmalloc Curl_crealloc Curl_cstrdup Curl_ssl available_backends backends hash_seed init_ssl initialized s_lock rng seeded out selected ssl_buffer zstd_buffer version_info feature_names backends_len Curl_trc_feat_ids'
local mb_ok = set 'global_data mbedtls_mutex_free mbedtls_mutex_init mbedtls_mutex_lock mbedtls_mutex_unlock mbedtls_threading_key_slot_mutex mbedtls_threading_psa_globaldata_mutex mbedtls_threading_psa_rngdata_mutex psa_interruptible_max_ops ecp_supported_grp_id supported_ciphersuites supported_init mbedtls_cipher_supported init_done done c mbedtls_platform_dev_random mbedtls_ct_zero'
-- a function-local static goes by the name of the variable: gcc writes it VAR.N, clang FUNCTION.VAR (no C name has a dot)
local function var(n) local b = n:match('^(.-)%.%d+$') or n; return b:match('^[%a_][%w_]*%.([%a_][%w_]*)$') or b end
local function libw_ok(n) local b = var(n); return lib_ok[n] or lib_tab[b] or made(n) or cu_ok[b] or mb_ok[b] or b:match('^Curl_cft_') end
-- imports that act on process-wide state
local imp = 'stdin stdout stderr printf vprintf puts putchar getchar scanf perror exit _exit abort atexit fork vfork system popen signal sigaction setlocale setenv putenv unsetenv environ setitimer alarm malloc free calloc realloc strdup getline getdelim fopen open sleep'
local lib_imp, app_imp = set(imp), set(imp .. ' putchar_unlocked getchar_unlocked quick_exit basename')
local function app_bad_imp(n) return app_imp[n] or n:match('^exec[lv][pe]*$') end
local function filter(f, ok) return function(...) local r = {}; for _, n in ipairs(f(...)) do if not ok(n) then r[#r + 1] = n end end; return r end end
local function only(f, bad) return function(...) local r = {}; for _, n in ipairs(f(...)) do if bad(n) then r[#r + 1] = n end end; return r end end

for _, g in ipairs {{O .. '/awk_*.o', objs(O, 'awk_')}, {O .. '/tb/*.o', objs(O .. '/tb', '')}} do
  if gate_w then check(g[1] .. ' has shared writable data: ', g[2], filter(wdata, app_ok)) end
  check(g[1] .. ' imports ', g[2], only(undef, app_bad_imp))
end
-- awk's streams belong to one applet. A locked getc per input byte makes bulk
-- input several times slower after the process starts its first thread.
check('awk imports locked character input: ', objs(O, 'awk_'),
  only(undef, function(n) return n == 'getc' or n == 'fgetc' or n == '_IO_getc' end))
-- every toybox global carries the tb_ prefix but the two entry points (else core/regen-tbsyms.sh)
check('toybox globals without the tb_ prefix (run core/regen-tbsyms.sh): ', objs(O .. '/tb', ''),
  filter(globals, function(n) return n:sub(1, 3) == 'tb_' or made(n) or n == 'toybox_run' or n == 'toybox_opts' or n == 'toybox_name' end))
for L in LIBS:gmatch('%S+') do
  if L ~= 'sq' then
    local l = objs(O .. '/lib', L .. '_')
    if gate_w then check('lib ' .. L .. ' has shared writable data: ', l, filter(wdata, libw_ok)) end
    -- curl: sigaction (SIGPIPE) runs only without CURLOPT_NOSIGNAL, and stdin, stdout and stderr are only its default read,
    -- write and verbose streams; core/mod_http.c sets NOSIGNAL and its own callbacks on every transfer and never VERBOSE.
    -- fopen (kept by compilers without dead-code removal) serves only curl_mime_filedata and a CURLOPT_PINNEDPUBLICKEY
    -- file, which dhttp never sets: files reach curl as blobs and read callbacks (spec/16 §1)
    local ok = L == 'cu' and set 'sigaction stdin stdout stderr fopen' or {}
    check('lib ' .. L .. ' imports ', l, only(undef, function(n) return lib_imp[n] and not ok[n] end))
  end
end
-- one regex engine on every C library: nothing calls the C library's regcomp, regexec, regerror or regfree (build.sh puts
-- the vendored regex.h first, whose functions are dsh_regcomp ...)
local libc_re = set 'regcomp regexec regerror regfree'
local every = objs(O, ''); for _, d in ipairs {'/tb', '/lib'} do for _, f in ipairs(objs(O .. d, '')) do every[#every + 1] = f end end
check("imports the C library's regex (an object compiled without the vendored regex.h): ", every, only(undef, function(n) return libc_re[n] end))
if failed then os.exit(1) end

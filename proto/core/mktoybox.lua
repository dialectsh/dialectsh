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
-- Enable additional applets in the build copy. The imported headers already
-- carry the option tables for disabled commands, but omit their state and
-- zero their flag bits. Recover each state declaration from the same source.
local function enable(name, dir, stateless)
  local key = name:upper()
  ed('generated/config.h',
    {'#define CFG_' .. key .. ' 0', '#define CFG_' .. key .. ' 1'},
    {'#define USE_' .. key .. '(...)', '#define USE_' .. key .. '(...) __VA_ARGS__'},
    {'#define SKIP_' .. key .. '(...) __VA_ARGS__', '#define SKIP_' .. key .. '(...)'})
  local flags = readf(out .. '/generated/flags.h')
  local block = assert(flags:match('#ifdef FOR_' .. name .. '\n.-\n#endif\n.-\n#endif'))
  ed('generated/flags.h', {block, (block:gsub('FORCED_FLAG', '1LL'))})
  if stateless then return end
  local source = readf(out .. '/toys/' .. (dir or 'other') .. '/' .. name .. '.c')
  local fields = assert(source:match('\nGLOBALS%((.-)\n%)'))
  local union = 'extern union global_union {'
  ed('generated/globals.h', {union, 'struct ' .. name .. '_data {' .. fields .. '\n};\n' ..
    union .. '\n  struct ' .. name .. '_data ' .. name .. ';'})
end
enable('bc', 'pending')
-- bc's file-scope initializers are read-only tables, strings and pointers.
-- Qualify the pointer itself for the string tables. Leave function
-- declarations and local variables alone.
do
  local path = out .. '/toys/pending/bc.c'
  local source = readf(path)
  source = source:gsub('\n([%w_]+ %*?)(bc_[%w_]+[%[%]]* =)', '\n%1const %2')
  writef(path, source)
end
-- taskset shares nproc's translation unit and has no GLOBALS block.
enable('taskset', 'other', true)
-- top shares ps's translation unit and option state. Batch mode uses
-- neither terminal ownership nor process-wide signal handlers.
enable('top', 'posix', true)
ed('toys/posix/ps.c', {'void top_main(void)\n{', [[void top_main(void)
{
  if (!FLAG(b)) error_exit("only batch mode (-b) is supported");]]})
-- Accept util-linux hex prefixes. Never silently truncate a PID to pid_t
-- or discard nonzero high bits when the mask exceeds toybuf.
ed('toys/other/taskset.c',
  -- This child-only applet has its own process. Pin the launcher for
  -- inheritance and the leader for observers querying the command PID.
  {'    do_taskset(getpid());', '    do_taskset(0);\n    do_taskset(getpid());', 'bol'},
  {'    pid_t pid = getpid();', '    pid_t pid = 0;', 'bol'},
  {'sched_getaffinity(getpid(), 4096, toybuf)', 'sched_getaffinity(0, 4096, toybuf)'},
  -- Bound the decimal components before scanf narrows them to int.
  {'      // Convert cpu list to mask[] bits', [[      for (char *p = *toys.optargs; *p;) {
        if (*p >= '0' && *p <= '9') {
          if (strtoul(p, &p, 10) >= TOYBUF_BITS)
            error_exit("bad CPU list '%s'", *toys.optargs);
        } else if (*p == ',' || *p == '-' || *p == ':') p++;
        else error_exit("bad CPU list '%s'", *toys.optargs);
      }]], 'bol'},
  {'      sprintf(buf, "/proc/%ld/task/", (long)pid);',
   '      sprintf(buf, "/proc/%ld/task/", (long)(pid ? pid : getpid()));', 'bol'},
  {[[      j = (k = strlen(s = *toys.optargs))-2*sizeof(toybuf);
      if (j>0) {
        s += j;
        k -= j;
      }]], [[      s = *toys.optargs;
      if (!strncasecmp(s, "0x", 2)) s += 2;
      if (!*s || s[strspn(s, "0123456789abcdefABCDEF")]) error_exit("bad mask '%s'", *toys.optargs);
      while (*s == '0') s++;
      k = strlen(s);
      if (k > 2*sizeof(toybuf)) error_exit("mask too large");]]},
  {[=[      pid = strtol(toys.optargs[toys.optc-1], &c, 10);
      if (*c) error_exit("Not int %s", toys.optargs[toys.optc-1]);]=],
   [[      char *arg = toys.optargs[toys.optc-1];
      long value;
      errno = 0;
      value = strtol(arg, &c, 10);
      if (toys.optc > 2 || errno || c == arg || *c || value < 0 || value > INT_MAX)
        error_exit("bad pid %s", arg);
      pid = value;]]})
enable('fallocate')
enable('readelf')
enable('lsattr')
enable('man', 'pending')
ed('toys/other/lsattr.c', {'struct ext2_attr', 'const struct ext2_attr'})
-- The length must be positive and the filename present before opening it.
ed('generated/flags.h', {'OPTSTR_fallocate ">1l#|o#"', 'OPTSTR_fallocate "<1>1l#<1|o#<0"'})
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
  {'static char *tempfile2zap;', 'static _Thread_local char *tempfile2zap;', 'bol'})
assert(loadfile("core/mktoybox_sed.lua"))(ed)
assert(loadfile("core/mktoybox_grep.lua"))(ed, readf(out .. "/toys/posix/grep.c"))

-- An unavailable category makes setlocale(LC_ALL, "") fail as a unit.
for _, name in ipairs{"grep", "sed"} do
  local entry = "void "..name.."_main(void)\n{"
  ed("toys/posix/"..name..".c", {entry, entry..[[
  const char *all = getenv("LC_ALL");

  const char *checked = NULL;
  if (MB_CUR_MAX>1 && (!all || !*all)) {
    const char *categories[] = {"LC_COLLATE", "LC_TIME", "LC_NUMERIC", "LC_MONETARY",
      "LC_MESSAGES", "LC_PAPER", "LC_NAME", "LC_ADDRESS", "LC_TELEPHONE",
      "LC_MEASUREMENT", "LC_IDENTIFICATION", NULL};
    for (int i = 0; categories[i]; i++) {
      const char *value = getenv(categories[i]);
      if (!value || !*value) value = getenv("LANG");
      if (value == checked) continue;
      checked = value;
      if (value && *value && !vp_applet_locale(LC_CTYPE_MASK, value)) {
        extern void vp_ctype_bytes(void);
        vp_ctype_bytes();
        break;
      }
    }
  }
]]})
end
-- paste decodes UTF-8 even in the C locale, where wcwidth returns -1 for
-- every non-ASCII character. Keep complete decoded delimiters and attach
-- leading combining marks to the next printable character as in UTF-8.
-- On malformed input consume a byte so the delimiter cycle always advances.
ed('toys/posix/paste.c',
  {'#include "toys.h"', '#include "toys.h"\nint dsh_is_mark(unsigned);', 'bol'},
  {[=[          while (0<(dlen = utf8towc(&wc, dpos, 99))) {
            dpos += dlen;
            if (!(dlen = wcwidth(wc))) continue;
            if (dlen<0) dpos = dstr+1;
            break;
          }]=],
   [=[          while (*dpos) {
            int bytes = utf8towc(&wc, dpos, 4);
            if (bytes < 1) {
              dpos++;
              break;
            }
            dpos += bytes;
            if (!wcwidth(wc) || (wc >= 128 && dsh_is_mark(wc))) continue;
            break;
          }]=]})
-- Directory grouping takes precedence over all keys and is independent of -r.
-- Check after parsing --sort so invalid keys and "none" retain their semantics.
ed('toys/posix/ls.c', {'  // Alpha fallback sort, and handle short opts', [[  if (FLAG(X21) && S_ISDIR(dta->st.st_mode)!=S_ISDIR(dtb->st.st_mode))
    return S_ISDIR(dta->st.st_mode) ? -1 : 1;

  // Alpha fallback sort, and handle short opts]], 'bol'})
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
-- (in GNU's words: cannot access 'X', cannot open directory 'X')
ed('toys/posix/ls.c', {'        perror_msg("cannot access \'%s\'", *s);\n        free(dt);',
    '        perror_msg("cannot access \'%s\'", *s);\n        toys.exitval = 2;\n        free(dt);'},
  {'  if (-1 == dirfd) {\n    perror_msg_raw(indir->name);\n',
      '  if (-1 == dirfd) {\n    perror_msg("cannot open directory \'%s\'", indir->name);\n'
      .. '    if (indir->parent && !indir->parent->parent) toys.exitval = 2;\n'})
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

-- Interrupted tar writes must not leave executable files. Limit the initial
-- mode to the member's masked read bits and owner write, keeping files private
-- while root may still need to restore ownership. Final chmod handles -p.
ed('toys/posix/tar.c',
  {"xcreate(name, fd, 0700)", "xcreate(name, fd, ala & (geteuid() ? 0644 : 0600) & ~toys.old_umask)"})

-- A PAX extension is metadata even when the ustar signature is missing.
-- Treating its payload as an ordinary file can overwrite the header name.
ed('toys/posix/tar.c',
  {"&& (*tar.magic && tar.type)", "&& ((*tar.magic && tar.type) || tar.type=='g' || tar.type=='x')"})

-- Verbose creation displays one printable line per member. Sanitize only
-- ASCII controls in a display copy, preserving UTF-8 bytes and the actual name.
ed('toys/posix/tar.c', {[=[if (FLAG(v)) dprintf(1+(TT.fd==1), "%s\n", hname);]=],
  [=[if (FLAG(v)) {
    char *display = xstrdup(hname);
    for (unsigned char *p = (unsigned char *)display; *p; p++)
      if (*p < 32 || *p == 127) *p = '?';
    dprintf(1+(TT.fd==1), "%s\n", display);
    free(display);
  }]=]})

-- Accept padding in the end marker after a zero checksum. A checked member with a blank
-- name still consumes its data and may have a PAX override. Include actual
-- blank names in listings, but skip them on extraction as before.
ed('toys/posix/tar.c',
  {"if (!i || !*tar.name)", "if (!i || (!*tar.name && !*tar.chksum))"},
  {"if (!*name) skippy(TT.hdr.size);",
   "if (!*name && (!FLAG(t) || *tar.name || TT.strip)) skippy(TT.hdr.size);"})

-- GNU sparse PAX 1.0 uses decimal lines. Do not treat arbitrary separators
-- as a zero count and then extract the stored extents as a contiguous file.
ed('toys/posix/tar.c',
  {"if (first) {\n      memcpy(&tar,", "int bad_map = 0;\n    if (first) {\n      memcpy(&tar,"},
  {"long long ll = 0, msize = TT.hdr.size;", "long long ll = 0, msize = TT.hdr.size;\n        int digits = 0;"},
  {"if (TT.hdr.size<512) break;", "if (TT.hdr.size<512) { bad_map = 1; break; }"},
  {"} else if (!(c = *s++)) break;\n          else if (isdigit(c)) {",
   "} else if ((c = *s++) >= '0' && c <= '9') {\n            digits = 1;"},
  {"else {\n            if (!TT.sparselen) {", [=[else {
            if (!digits || c != '\n') {
              bad_map = 1;
              break;
            }
            digits = 0;
            if (!TT.sparselen) {]=]},
  {"if (TT.sparselen) {\n          ll = TT.sparse", [=[if (bad_map) {
          error_msg("bad sparse map");
          toys.exitval = 2;
          skippy(TT.hdr.size);
          if (TT.hdr.size%512) skippy(512-TT.hdr.size%512);
          TT.sparselen = TT.hdr.size = 0;
        }
        if (TT.sparselen) {
          ll = TT.sparse]=]},
  {"} else if (sparse_v0) {", [=[} else if (bad_map) {
      // Retain an empty regular file on failure, never replacing an existing entry.
      if (!FLAG(O) && !FLAG(to_command) && S_ISREG(TT.hdr.mode) && !TT.hdr.link_target) {
        unsigned long long saved = toys.optflags & (FLAG_k | FLAG_overwrite);
        toys.optflags = (toys.optflags & ~FLAG_overwrite) | FLAG_k;
        extract_to_disk(name);
        toys.optflags = (toys.optflags & ~(FLAG_k | FLAG_overwrite)) | saved;
      }
    } else if (sparse_v0) {]=]})

-- The old GNU sparse header carries a logical size at byte offset 483.
-- Reserve a final zero-length extent for writers that omit a trailing hole.
ed('toys/posix/tar.c',
  {"(TT.sparselen+512)*sizeof(long long)", "(TT.sparselen+514)*sizeof(long long)"},
  {[=[TT.sparselen /= 2;
      if (TT.sparselen)
        TT.hdr.ssize = TT.sparse[2*TT.sparselen-1]+TT.sparse[2*TT.sparselen-2];]=],
   [=[TT.sparselen /= 2;
      long long logical = otoi((char *)&tar+483, 12);
      TT.hdr.ssize = TT.hdr.size;
      if (TT.sparselen) {
        long long start = TT.sparse[2*TT.sparselen-2], length = TT.sparse[2*TT.sparselen-1];

        if (start<0 || length<0 || start>LLONG_MAX-length) error_exit("sparse overflow");
        TT.hdr.ssize = start + length;
      }
      if (logical>TT.hdr.ssize && (TT.sparselen || !TT.hdr.size)) {
        TT.sparse[2*TT.sparselen] = logical;
        TT.sparse[2*TT.sparselen+1] = 0;
        TT.sparselen++;
        TT.hdr.ssize = logical;
      }]=]})

-- Search only the supplied manual directories. Reap each decompressor
-- before opening the next page, including in an apropos search.
ed('toys/pending/man.c',
  {"if (*++TT.sct)", "if (TT.sct && *++TT.sct)"},
  {"TT.sct = TT.scts - 1; // First manpath() read increments.", "TT.sct = NULL;"},
  {"TT.sct = TT.scts - 1;", "TT.sct = NULL;"},
  {"%-20s %s%s", "%s %s%s"},
  {"start(\".so\")", "start(\".so \")"},
  {"start(\".S\")", "start(\".S\") && len >= 4"},
  {"start(\".TH\")", "start(\".TH \")"},
  {"if (!TT.M) TT.M = \"/usr/share/man\";", "TT.M = xstrdup(TT.M ? TT.M : \"/usr/share/man\");"},
  {"if (!(dp = opendir(d))) continue;", "if (!(dp = opendir(d))) { free(d); continue; }"},
  {"do_lines(fd, '\\n', do_man);", "man_page(fd);"},
  {"static int zopen(char *s)", [=[static _Thread_local int man_child;
static void man_page(int fd)
{
  do_lines(fd, '\n', do_man);
  if (man_child && xwaitpid(man_child)) toys.exitval = 1;
  man_child = 0;
}

static int zopen(char *s)]=]},
  {"xpopen_both((char *[]){toybuf, s, 0}, fds);", "man_child = xpopen_both((char *[]){toybuf, 0}, fds);"})
-- A large vendor attribute need not prevent extraction. Keep the existing
-- 1 MiB budget for parsed records, skipping oversized values only after
-- checking their key. A sparse map or a path must never be silently lost.
ed('toys/posix/tar.c',
  {'static void unpack_tar(char *first)', [=[
static unsigned compact_pax(char **result, long long left)
{
  unsigned used = 0, limit = 1<<20;
  char prefix[256], *buf = *result = xmalloc(limit+sizeof(prefix));

  while (left) {
    char *key, *end;
    unsigned n = 0;
    long long len;

    for (;;) {
      if (n==sizeof(prefix)-1 || n>=left) error_exit("bad PAX length");
      xreadall(TT.fd, prefix+n, 1);
      if (prefix[n]<'0' || prefix[n]>'9') break;
      n++;
    }
    if (!n || prefix[n]!=' ') error_exit("bad PAX length");
    prefix[n++] = 0;
    errno = 0;
    len = strtoll(prefix, &end, 10);
    if (errno || *end || len<n+3 || len>left) error_exit("bad PAX length");
    prefix[n-1] = ' ';
    // Bound the retained data plus one record length field. The
    // length itself is framing, not part of the key and value.
    if (len-n <= (long long)limit-used) {
      memcpy(buf+used, prefix, n);
      xreadall(TT.fd, buf+used+n, len-n);
      used += len;
      if (buf[used-1]!='\n') error_exit("bad PAX terminator");
    } else {
      char last;

      key = prefix+n;
      while (1) {
        if (n==sizeof(prefix)-1 || n>=len-1) error_exit("bad PAX key");
        xreadall(TT.fd, prefix+n, 1);
        if (!prefix[n] || prefix[n]=='\n') error_exit("bad PAX key");
        if (prefix[n++]=='=') break;
      }
      prefix[n-1] = 0;
      strstart(&key, "RHT.");
      if (!*key || !strcmp(key, "path") || !strcmp(key, "linkpath")
          || !strcmp(key, "size") || !strcmp(key, "mtime")
          || !strcmp(key, "security.selinux") || !strncmp(key, "GNU.sparse.", 11))
        error_exit("PAX metadata exceeds 1 MiB");
      skippy(len-n-1);
      xreadall(TT.fd, &last, 1);
      if (last!='\n') error_exit("bad PAX terminator");
    }
    left -= len;
  }
  buf[used] = 0;
  return used;
}

static void unpack_tar(char *first)]=]},
  {[=[      // Skipping a large PAX header can discard the member's sparse map.
      if (FLAG(x) && tar.type=='x' && TT.hdr.size>1<<20)
        error_exit("PAX header exceeds 1 MiB");
      // Skip to next record if unknown type or payload > 1 megabyte
      if (!strchr("KLx", tar.type) || TT.hdr.size>1<<20) skippy(TT.hdr.size);]=],
   [=[      if (!strchr("KLx", tar.type) || (tar.type!='x' && TT.hdr.size>1<<20))
        skippy(TT.hdr.size);]=]},
  {[=[        alloread(&buf, TT.hdr.size);
        for (p = buf; (p-buf)<TT.hdr.size; p += len) {
          i = TT.hdr.size-(p-buf);]=],
   [=[        unsigned bytes;

        if (TT.hdr.size>1<<20) bytes = compact_pax(&buf, TT.hdr.size);
        else {
          bytes = TT.hdr.size;
          alloread(&buf, bytes);
        }
        for (p = buf; (p-buf)<bytes; p += len) {
          i = bytes-(p-buf);]=]})

-- Listing can still identify a member from its basic header. Extraction
-- must stop before opening a file if its true payload length is unknown.
ed('toys/posix/tar.c',
  {[=[if (errno || end==pp || *end || pax_size<0)
              error_exit("bad PAX size");]=],
   [=[if (errno || end==pp || *end || pax_size<0) {
              if (!FLAG(t)) error_exit("bad PAX size");
              error_msg("bad PAX size");
              pax_size = -1;
            }]=]},
  -- Link lengths are metadata, never a stored payload or a sparse size.
  {"        TT.hdr.size = 0;\n\n    // Files are seen",
   "        TT.hdr.ssize = TT.hdr.size = 0;\n\n    // Files are seen"})

-- dirtree reads through a duplicate of the directory descriptor. It closes
-- that stream before statting any entries. In the current strand's own fd
-- directory this leaves a dangling entry in every listing. Identify the
-- directory by inode so aliases work and numeric names elsewhere survive.
ed('lib/dirtree.c',
  {'      dirtree_addent(&ee, entry);', [=[      if (node->dirfd>=0 && entry->d_type==DT_LNK && isdigit(*entry->d_name)) {
        char number[32];
        struct stat here, self;
        int saved = errno;

        snprintf(number, sizeof(number), "%d", dirfd(dir));
        if (!strcmp(number, entry->d_name) && !fstat(node->dirfd, &here)
            && !stat("/proc/thread-self/fd", &self) && same_file(&here, &self)) {
          errno = saved;
          continue;
        }
        errno = saved;
      }
      dirtree_addent(&ee, entry);]=]})

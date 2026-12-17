-- SPDX-License-Identifier: MIT
-- mkawk.lua OUT: mechanical conversion of onetrue-awk, run by the plain Lua that build.sh builds first. SPDX: MIT
-- OUT is a copy of the sources with awkgram.tab.[ch] and proctab.c already made (build.sh).
-- Every mutable global and function static becomes _Thread_local: a fresh thread gets fresh initial values,
-- so no reset code is needed. Address initialisers move into per-file init functions.
local out = assert(arg[1], 'usage: mkawk.lua OUT')

local function readf(p) local f = io.open(p, 'rb'); if not f then return nil end; local s = f:read('a'); f:close(); return s end
local function writef(p, s, mode) local f = assert(io.open(p, mode or 'wb')); f:write(s); f:close() end
-- replace plain text; n: at most this many; returns the new string and the count
local function plain(s, old, new, n)
  local r, i, c = {}, 1, 0
  while not n or c < n do
    local a, b = s:find(old, i, true)
    if not a then break end
    r[#r + 1] = s:sub(i, a - 1); r[#r + 1] = new; i = b + 1; c = c + 1
  end
  r[#r + 1] = s:sub(i)
  return table.concat(r), c
end
local function count(s, old) return select(2, plain(s, old, old)) end

local KEEP = {EMPTY = 1, version = 1, keywords = 1, proc = 1, printname = 1, environ = 1}
local NOTYPE = {typedef = 1, ['return'] = 1, ['goto'] = 1, extern = 1, static = 1, ['else'] = 1, struct = 1}

-- optional "WORD\s+" at i: the positions to try, matched first
local function opt(l, i, word)
  local _, e = l:find('^' .. word .. '%s+', i)
  if e then return {e + 1, i} end
  return {i}
end

-- a file-scope declaration at column 0:
--   [extern ][static ]TYPE{spaces and stars}NAME[ [N]][ = INIT][, *NAME...];
-- TYPE is [const ][unsigned |struct |enum ]WORD[ const]. Alternatives are tried in that order; the first
-- that reaches the ';' wins. Returns ex, st, type, sp, name, arr, init (or nil), rest and the index after ';'.
local function decl(l)
  for _, a in ipairs(opt(l, 1, 'extern')) do
    for _, b in ipairs(opt(l, a, 'static')) do
      for _, c in ipairs(opt(l, b, 'const')) do
        local kinds = {}
        for _, k in ipairs {'unsigned', 'struct', 'enum'} do
          local _, e = l:find('^' .. k .. '%s+', c); if e then kinds[#kinds + 1] = e + 1 end
        end
        kinds[#kinds + 1] = c
        for _, d in ipairs(kinds) do
          local _, e = l:find('^[A-Za-z_][%w_]*', d)
          if e then
            local f = e + 1; local sufs = {f}
            local _, e1 = l:find('^%s+const', f); if e1 then sufs = {e1 + 1, f} end
            for _, g in ipairs(sufs) do
              local _, e2 = l:find('^[%s%*]+', g)
              local s3, e3 = l:find('^[A-Za-z_][%w_]*', e2 and e2 + 1 or #l + 2)
              if e2 and s3 then
                local k = e3 + 1
                local _, e4 = l:find('^%s*', k); local ae = e4 + 1
                local _, e5 = l:find('^%[[^%]]*%]', ae); if e5 then ae = e5 + 1 end
                local s6, e6 = l:find('^%s*=[^;]*', ae)
                local ini, rest, stop
                if s6 and l:sub(e6 + 1, e6 + 1) == ';' then ini, rest, stop = l:sub(s6, e6), '', e6 + 1
                else
                  local p = ae
                  while true do
                    local _, e7 = l:find('^,%s*%**%s*[%w_]+', p)
                    if not e7 then break end
                    p = e7 + 1
                  end
                  if l:sub(p, p) == ';' then rest, stop = l:sub(ae, p - 1), p end
                end
                if stop then
                  return l:sub(1, a - 1), l:sub(a, b - 1), l:sub(b, g - 1), l:sub(g, e2), l:sub(s3, e3), l:sub(k, ae - 1), ini, rest, stop
                end
              end
            end
          end
        end
      end
    end
  end
end

-- [ws][static ]const<boundary> with no '*' after it: a constant
local function isconst(s)
  local i = select(2, s:find('^%s*')) + 1
  local cands = {i}
  local _, e = s:find('^static%s+', i); if e then cands = {e + 1, i} end
  for _, c in ipairs(cands) do
    if s:find('^const', c) and not s:sub(c + 5, c + 5):find('^[%w_]') and not s:find('*', c + 5, true) then return true end
  end
  return false
end
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

local nnames, names, inits = 0, {}, {}
local files = {'main.c', 'run.c', 'lib.c', 'tran.c', 'b.c', 'lex.c', 'parse.c', 'awkgram.tab.c', 'awk.h', 'proto.h', 'awkgram.tab.h'}
for _, f in ipairs(files) do
  local p = out .. '/' .. f
  local src = readf(p)
  if src then
    local R = {}
    for l in (src .. '\n'):gmatch('(.-)\n') do
      local ex, st, ty, sp, nm, arr, ini, rest, stop = decl(l)
      if ex and not NOTYPE[ty] and not KEEP[nm] and not isconst(l:match('^[^=]*')) then
        local ini2 = ini or ''
        if ini2:find('&', 1, true) or ini2:find('=%s*ebuf%s*$') or ini2:find('=%s*yysbuf%s*$') then
          inits[#inits + 1] = {f, nm, trim(trim(ini2):sub(2))}; ini2 = ''
        end
        l = ex .. st .. '_Thread_local ' .. ty .. sp .. nm .. arr .. ini2 .. rest .. ';' .. l:sub(stop + 1)
        if not names[nm] then names[nm] = true; nnames = nnames + 1 end
      else
        local ws, m2 = l:match('^(%s+)static (.*)$')
        if ws and m2:sub(1, 5) ~= 'const' and m2:sub(1, 7) ~= '_Thread' and not m2:match('^[^=]*'):find('(', 1, true) then
          l = ws .. 'static _Thread_local ' .. m2
        end
        if l:sub(1, 6) == 'extern' then
          local e = select(2, l:find('^extern%s+'))
          if e and l:sub(e + 1, e + 14) == 'YYSTYPE yylval' then l = l:sub(1, e) .. '_Thread_local ' .. l:sub(e + 1) end
        end
      end
      do
        local _, e = l:find('^%s+extern ')
        if e and l:sub(e + 1, e + 7) ~= '_Thread' and l:sub(e + 1):find('^[^(]*;') then l = l:sub(1, e) .. '_Thread_local ' .. l:sub(e + 1) end
      end
      do
        local _, e = l:find('^extern%s+')
        if e and l:sub(e + 1, e + 7) ~= '_Thread' and l:sub(e + 1, e + 19) == 'enum compile_states' then l = l:sub(1, e) .. '_Thread_local ' .. l:sub(e + 1) end
      end
      R[#R + 1] = l
    end
    writef(p, table.concat(R, '\n'))
  end
end

-- address initialisers move into per-file init functions, in order of first appearance
local order, by = {}, {}
for _, t in ipairs(inits) do
  local f, n, e = t[1], t[2], t[3]
  if not by[f] then by[f] = {}; order[#order + 1] = f end
  table.insert(by[f], n .. '=' .. e .. ';')
end
local calls, protos = '', ''
for _, f in ipairs(order) do
  local fn = 'awk_tls_' .. f:match('^[^.]*')
  writef(out .. '/' .. f, '\nvoid ' .. fn .. '(void){ ' .. table.concat(by[f], ' ') .. ' }\n', 'ab')
  calls = calls .. fn .. '();'; protos = protos .. 'void ' .. fn .. '(void);'
end

local function edit(f, old, new, want)
  local p = out .. '/' .. f; local s = readf(p)
  if want then assert(count(s, old) == want, f .. ': ' .. old) end
  writef(p, (plain(s, old, new)))
end
-- Each applet owns its FILE streams. libc's getc takes a lock per byte once the
-- process has started a thread; use the unlocked read on these private streams.
edit('main.c', 'getc(yyin)', 'getc_unlocked(yyin)', 1)
edit('lib.c', 'getc(inf)', 'getc_unlocked(inf)', 4)
edit('b.c', 'getc(f)', 'getc_unlocked(f)', 1)
edit('run.c', 'for (a = u; ; a = a->nnext) {', 'for (a = u; ; a = a->nnext) { vp_poll();', 1)
edit('run.c', 'struct files {', '_Thread_local struct files {', 1)
local k = '\tstatic const Cell newcopycell = { OCELL, CCOPY, 0, EMPTY, 0.0, NUM|STR|DONTFREE, NULL, NULL };\n'
edit('run.c', k, k .. '\tif (vp_stackleft() < (512u<<10)) FATAL("function call nesting too deep");\n', 1)
edit('proctab.c', 'static char buf', 'static _Thread_local char buf')
-- rand() and srand(): libc's random() state is the process's, which every awk of a pipeline (a thread each) shares, so a
-- seeded awk did not repeat its sequence; dsh_random has one state per thread and glibc's numbers on every C library
edit('run.c', 'u = (Awkfloat) random();', 'u = (Awkfloat) dsh_random();', 1)
edit('run.c', 'srandom((unsigned long) u);', 'dsh_srandom((unsigned long) u);', 1)
edit('main.c', 'srandom((unsigned long) srand_seed);', 'dsh_srandom((unsigned long) srand_seed);', 1)
-- printf %a: dialectsh's formatter, glibc's form on every C library (a subnormal is 0x0.0000000000001p-1022, not 0x1p-1074)
edit('run.c', "\t\tcase 'a':\n\t\tcase 'A':\n\t\tcase 'f':\tsnprintf(p, BUFSZ(p), fmt, getfval(x)); break;",
  "\t\tcase 'a':\n\t\tcase 'A':\tdsh_fmt_a(p, BUFSZ(p), fmt, getfval(x)); break;\n\t\tcase 'f':\tsnprintf(p, BUFSZ(p), fmt, getfval(x)); break;", 1)
-- OFMT and CONVFMT take %a through it too (dsh_fmt_a hands every other conversion to snprintf)
edit('tran.c', 'snprintf(s, sizeof (s), one_double_fmt(*fmt) ? *fmt : "%.6g", vp->fval);', 'dsh_fmt_a(s, sizeof (s), one_double_fmt(*fmt) ? *fmt : "%.6g", vp->fval);', 1)
-- a NUL byte in a record: awk's strings end at it, and the rest of the record was lost without a word (gawk keeps it);
-- the record is refused instead
edit('lib.c', '\t\t\t\t*rr++ = c;\n\t\t\t}\n\t\t\tif (*rs == sep || c == EOF)',
  '\t\t\t\tif (c == 0) FATAL("input record holds a NUL byte, which this awk cannot keep");\n\t\t\t\t*rr++ = c;\n\t\t\t}\n\t\t\tif (*rs == sep || c == EOF)', 1)
-- the character type locale (vp_ctype): a UTF-8 locale in the environment makes length, substr, index, match,
-- toupper and regex dots count characters, as gawk does; C stays bytes. setlocale is a no-op in a utility thread
edit('main.c', '\tawk_mb_cur_max = MB_CUR_MAX;', '\tvp_ctype(); awk_mb_cur_max = MB_CUR_MAX;', 1)
edit('main.c', 'int main(int argc, char *argv[])', 'void vp_ctype(void);\nint main(int argc, char *argv[])', 1)
do
  local p = out .. '/main.c'; local m = readf(p)
  m = plain(m, 'int main(int argc, char *argv[])\n{', protos .. '\nint awk_main(int argc, char *argv[])\n{ ' .. calls, 1)
  m = plain(m, 'envinit(environ)', 'envinit(vp_environ())')
  writef(p, m)
end
print(nnames .. ' globals converted; ' .. #inits .. ' address initialisers moved')

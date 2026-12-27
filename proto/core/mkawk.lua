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
edit('main.c', 'int main(int argc, char *argv[])', 'void vp_ctype(void);\nvoid vp_ctype_bytes(void);\nint main(int argc, char *argv[])', 1)
-- A byte-oriented run leaves ENVIRON untouched, including for system().
edit('main.c', 'if (strcmp(argv[1], "--csv") == 0)', [[if (!strcmp(argv[1], "-b") || !strcmp(argv[1], "--characters-as-bytes")) {
            vp_ctype_bytes();
            awk_mb_cur_max = 1;
            argc--;
            argv++;
            continue;
        }
        if (strcmp(argv[1], "--csv") == 0)]], 1)
do
  local p = out .. '/main.c'; local m = readf(p)
  m = plain(m, 'int main(int argc, char *argv[])\n{', protos .. '\nint awk_main(int argc, char *argv[])\n{ ' .. calls, 1)
  m = plain(m, 'envinit(environ)', 'envinit(vp_environ())')
  writef(p, m)
end
print(nnames .. ' globals converted; ' .. #inits .. ' address initialisers moved')

-- Only program constants accept nondecimal bases. Input and -v strings
-- (including signed ones) need explicit strtonum for that conversion.
edit('lex.c', "if (isdigit(c) || c == 'e' || c == 'E'", [[if (buf[0] == '0' && bp == buf+1 && (c == 'x' || c == 'X'))
                *bp++ = c;
            else if (bp >= buf+2 && buf[0] == '0' && (buf[1] == 'x' || buf[1] == 'X')) {
                if (!isxdigit(c)) {
                    unput(c);
                    break;
                }
                *bp++ = c;
            } else if (isdigit(c) || c == 'e' || c == 'E']], 1)
edit('lex.c', 'if (is_number(cp, & result))', [[if (cp[0] == '0' && (cp[1] == 'x' || cp[1] == 'X'))
                yylval.cp = setsymtab(buf, cp, strtod(cp, NULL), CON|NUM, symtab);
            else if (cp[0] == '0' && cp[1] && !cp[strspn(cp, "01234567")]) {
                result = 0;
                for (char *p = cp; *p; p++)
                    result = result * 8 + (*p - '0');
                yylval.cp = setsymtab(buf, cp, result, CON|NUM, symtab);
            } else if (is_number(cp, & result))]], 1)
edit('lib.c', "if (s[0] == '0' && tolower(s[1]) == 'x' && isxdigit(s[2]))", [[const char *digits = s + (*s == '+' || *s == '-');
    if (digits[0] == '0' && (digits[1] == 'x' || digits[1] == 'X'))]], 1)

-- The DFA used for sub and gsub has no capture offsets.
assert(loadfile('core/mkawk_gensub.lua'))(edit)

-- Publish the default date format and I/O error number. Look up the
-- element again on errors because a program can delete array entries.
edit('tran.c', 'symtabloc->sval = (char *) symtab;', [[symtabloc->sval = (char *) symtab;
    if (!lookup("PROCINFO", symtab)) {
        Cell *info = setsymtab("PROCINFO", "", 0, ARR, symtab);
        free(info->sval);
        Array *items = makesymtab(NSYMTAB);
        info->sval = (char *)items;
        setsymtab("strftime", "%a %b %e %H:%M:%S %Z %Y", 0, STR, items);
        setsymtab("errno", "", 0, NUM, items);
    }]], 1)
edit('run.c', 'Cell *awkgetline(Node **a, int n)', [[
#include <errno.h>
void awk_io_error(int code)
{
    Cell *err = setsymtab("ERRNO", "", 0, STR, symtab);
    setsval(err, code ? strerror(code) : "close of redirection that was never opened");
    Cell *info = lookup("PROCINFO", symtab);
    if (info && isarr(info))
        setfval(setsymtab("errno", "", 0, NUM, (Array *)info->sval), code);
}

Cell *awkgetline(Node **a, int n)]], 1)
edit('run.c', 'S_ISDIR(sbuf.st_mode))' .. '\n\t\t\t\treturn NULL;', [[S_ISDIR(sbuf.st_mode)) {
                errno = EISDIR;
                return NULL;
            }]], 1)
edit('run.c', 'fp = openfile(mode, getsval(x), &newflag);', [[fp = openfile(mode, getsval(x), &newflag);
        if (!fp)
            awk_io_error(errno);]], 1)
edit('run.c', 'setfval(x, (Awkfloat) (stat ? -1 : pstat));', [[if (i == nfiles)
        awk_io_error(0);
    setfval(x, (Awkfloat) (stat ? -1 : pstat));]], 1)
-- A failed read still evaluates the target subscript.
edit('run.c', 'setfval(r, (Awkfloat) n);' .. '\n\tfree(buf);', [[if (n <= 0 && a[0]) {
        x = execute(a[0]);
        tempfree(x);
    }
    setfval(r, (Awkfloat) n);
    free(buf);]], 1)

-- Normalize CRLF in program files before the lexer handles continuations.
edit('main.c', 'if ((c = getc_unlocked(yyin)) != EOF)' .. '\n\t\t\treturn c;', [=[if ((c = getc_unlocked(yyin)) != EOF) {
            if (c == '\r') {
                int next = getc_unlocked(yyin);
                if (next == '\n')
                    return next;
                if (next != EOF)
                    ungetc(next, yyin);
            }
            return c;
        }]=], 1)
edit('lex.c', "*bp++ = '\\\\';\n\t\t\t*bp++ = input();", [=[int next = input();
            if (next == '\n')
                lineno++;
            else {
                *bp++ = '\\';
                *bp++ = next;
            }]=], 1)

-- Ask for the cell type without coercing its value.
edit('run.c', 's = fcn->nval;', [[s = fcn->nval;
    if (!isfcn(fcn) && (!strcmp(s, "typeof") || !strcmp(s, "isarray"))) {
        if (!a[1] || a[1]->nnext)
            FATAL("%s needs one argument", s);
        Cell *v = execute(a[1]);
        Cell *result = gettemp();
        if (!strcmp(s, "isarray"))
            setfval(result, isarr(v) != 0);
        else {
            const char *type;
            if (isarr(v))
                type = "array";
            else if (v->tval & AWK_UNASSIGNED)
                type = "unassigned";
            else if (!isnum(v))
                type = "string";
            else if (!isstr(v) || (v->tval & (CONVC | CONVO)))
                type = "number";
            else if (*v->sval)
                type = "strnum";
            else
                type = (isvalue(a[1]) || isargument(a[1])) ? "untyped" : "unassigned";
            setsval(result, type);
        }
        tempfree(v);
        return result;
    }]], 1)
assert(loadfile('core/mkawk_widths.lua'))(edit)

-- strlen cannot advance past a NUL conversion. Keep snprintf's byte
-- count, including padding, for both numeric zero and an empty string.
edit('run.c', "if (charval != 0) {", [[if (charval == 0)
                    goto nul_character;
                {]], 1)
local zero = table.concat({
  "\t\t\t\t} else {",
  "\t\t\t\t\t*p++ = '\\0'; /* explicit null byte */",
  "\t\t\t\t\t*p = '\\0';   /* next output will start here */",
  "\t\t\t\t}"
}, "\n")
edit('run.c', zero, '                }', 1)
edit('run.c', "t = getsval(x);\n\t\t\tn = u8_nextlen(t);", [[t = getsval(x);
            if (!*t) {
nul_character:
                n = snprintf(p, BUFSZ(p), fmt, 0);
                if (n < 0 || (size_t)n >= BUFSZ(p))
                    FATAL("invalid character width");
                p += n;
                break;
            }
            n = u8_nextlen(t);]], 1)

-- Map GNU shorthand outside brackets to the DFA's native classes.
edit('b.c', 'rlxval = quoted(&prestr);', [[if (*prestr && strchr("sSwW", *prestr)) {
            int shorthand = *prestr++;
            const char *members = shorthand == 's' || shorthand == 'S' ? "[:space:]" : "[:alnum:]_";
            rlxstr = (const uschar *)members;
            return isupper(shorthand) ? NCCL : CCL;
        }
        rlxval = quoted(&prestr);]], 1)

-- An interval is written out in the pattern's text, so nested ones multiply, and the compiler's time grows with the
-- square of the result (a million for ((a{100}){100}){100}). What they may write out is limited, as one count is (255):
-- in characters, of which an escape and a bracket expression are one each, whatever their length, and ( ) | * + ? none,
-- as they are no places of their own in the compiled expression; an empty () is one.
edit('b.c', '#define REPEAT_SIMPLE\t\t0', [[#define MAXEXPANDED 65536
/* the characters of a pattern's text without its operators, an escape and a bracket expression counted as one */
static long pattern_length(const uschar *s, const uschar *end)
{
    long n = 0;
    while (s < end) {
        if (strchr("()|*+?", *s) && !(*s == '(' && s[1] == ')')) {
            s++;
            continue;
        }
        n++;
        if (*s == '\\') {
            s += 2;
        } else if (*s != '[') {
            for (s++; s < end && (*s & 0xc0) == 0x80; s++)
                continue;
        } else {
            s++;
            if (s < end && *s == '^')
                s++;
            if (s < end && *s == ']')
                s++;
            while (s < end && *s != ']') {
                /* [:alpha:], [.a.] and [=a=] end with their own ] */
                const char *mark = *s == '[' && s[1] && strchr(":.=", s[1]) ? (s[1] == ':' ? ":]" : s[1] == '.' ? ".]" : "=]") : NULL;
                const uschar *close = mark ? (const uschar *) strstr((const char *) s + 2, mark) : NULL;
                if (close && close < end)
                    s = close + 2;
                else
                    s += *s == '\\' ? 2 : 1;
            }
            s++;
        }
    }
    return n;
}
#define REPEAT_SIMPLE 0]], 1)
edit('b.c', 'if ((buf = (uschar *) malloc(size + 1)) == NULL)', [[{
        const uschar *text = (const uschar *) lastre;
        long repeats = (firstnum > 1 ? firstnum - 1 : 0) + (special_case == REPEAT_WITH_Q ? n_q_reps - init_q : 0);
        long length = pattern_length(basestr, reptok) + pattern_length(reptok + reptoklen, reptok + reptoklen + suffix_length)
            + repeats * pattern_length(atom, atom + atomlen);
        if (prefix_length + suffix_length + repeats * (atomlen + 1L) > INT_MAX - 8 || length > pattern_length(text, text + strlen((const char *) text)) + MAXEXPANDED)
            FATAL("regular expression too big: its repetitions write out more than %d characters: %.20s", MAXEXPANDED, lastre);
    }
    if ((buf = (uschar *) malloc(size + 1)) == NULL)]], 1)

-- Each place keeps the places that may follow it: in (a{0,255}){0,255} that is every later one, 8 GB in all. How many
-- they will be is counted first, in one pass over the tree, when repetitions were written out.
edit('b.c', 'fa *mkdfa(const char *s, bool anchor)', [[#define MAXFOLLOW (1L << 29)
/* twice the places that may come first in leaf p, and one more if it matches the empty string: () is an empty CCL */
static int leaf_first(Node *p)
{
    if (type(p) == EMPTYRE || type(p) == ZERO)
        return 1;
    return type(p) == CCL && *(int *) right(p) == 0 ? 3 : 2;
}

/* the same for each inner node, kept in its info */
static int count_first(Node *p)
{
    int l, r, count;

    awk_stack("regular expression");
    switch (type(p)) {
    case STAR:
    case QUEST:
        count = count_first(left(p)) | 1;
        break;
    case PLUS:
        count = count_first(left(p));
        break;
    case CAT:
        l = count_first(left(p));
        r = count_first(right(p));
        count = l & 1 ? l - 1 + r : l;
        break;
    case OR:
        l = count_first(left(p));
        r = count_first(right(p));
        count = ((l & ~1) + (r & ~1)) | ((l | r) & 1);
        break;
    default:
        return leaf_first(p);
    }
    info(p) = count;
    return count;
}

/* about how many places follow those in p, after of them following p itself (some are counted twice in a loop) */
static long count_follow(Node *p, long after)
{
    long count;
    int next;

    awk_stack("regular expression");
    switch (type(p)) {
    case STAR:
    case PLUS:
        count = info(p) >> 1;
        return count_follow(left(p), count > after ? count : after);
    case QUEST:
        return count_follow(left(p), after);
    case OR:
        return count_follow(left(p), after) + count_follow(right(p), after);
    case CAT:
        switch (type(right(p))) {
        case STAR:
        case PLUS:
        case QUEST:
        case CAT:
        case OR:
            next = info(right(p));
            break;
        default:
            next = leaf_first(right(p));
        }
        count = (next >> 1) + (next & 1 ? after : 0);
        return count_follow(left(p), count) + count_follow(right(p), after);
    case ZERO:
        return 0;
    default:
        return after;
    }
}

fa *mkdfa(const char *s, bool anchor)]], 1)
edit('b.c', 'if ((f = (fa *) calloc(1, sizeof(fa) + poscnt * sizeof(rrow))) == NULL)', [[if (firstbasestr != basestr) {
        count_first(p1);
        if (count_follow(p1, 0) > MAXFOLLOW)
            FATAL("regular expression too big: its repetitions take too much memory: %.20s", s);
    }
    if ((f = (fa *) calloc(1, sizeof(fa) + poscnt * sizeof(rrow))) == NULL)]], 1)

-- In UTF-8, an undecodable byte is neither a member of a character
-- class nor a member of its complement. Give it a distinct DFA cache key.
edit('b.c', 'int match(fa *f, const char *p0)', [[
static int input_rune(int *rune, const char *p)
{
    int len = u8_rune(rune, p);
    if (awk_mb_cur_max > 1 && len == 1 && *rune >= 128)
        *rune += MAX_CODE_POINT + 1;
    return len;
}

int match(fa *f, const char *p0)]], 1)
edit('b.c', 'u8_rune(&rune,', 'input_rune(&rune,', 4)
edit('b.c', 'j += u8_rune(&c, j);', 'j += input_rune(&c, j);', 1)
edit('b.c', 'k == CCL && member', 'k == CCL && c <= MAX_CODE_POINT && member', 1)
edit('b.c', 'k == NCCL && !member', 'k == NCCL && c <= MAX_CODE_POINT && !member', 1)
-- Byte literals in the pattern still match the same raw input byte.
edit('b.c', 'k == CHAR && c == ptoi(f->re[p[i]].lval.np)',
  'k == CHAR && (c > MAX_CODE_POINT ? c - (MAX_CODE_POINT + 1) : c) == ptoi(f->re[p[i]].lval.np)', 1)

assert(loadfile('core/mkawk_case.lua'))(edit)
assert(loadfile('core/mkawk_sort.lua'))(edit)

-- fnematch terminates the matched separator before readrec truncates the record.
edit('lib.c', 'char *rs = getsval(rsloc);', [[char *rs = getsval(rsloc);
    Cell *rt = lookup("RT", symtab);]], 1)
edit('lib.c', "if (found)\n\t\t\tsetptr(patbeg, '\\0');", [[if (rt && (found || *buf))
            setsval(rt, found ? patbeg : "");
        if (found)
            setptr(patbeg, '\0');]], 1)
edit('lib.c', 'if ((sep = *rs) == 0)', [[bool paragraph_end = false;
        if ((sep = *rs) == 0)]], 1)
edit('lib.c', "if ((c = getc_unlocked(inf)) == '\\n' || c == EOF)\t/* 2 in a row */\n\t\t\t\tbreak;",
[[if ((c = getc_unlocked(inf)) == '\n' || c == EOF) {
                paragraph_end = true;
                break;
            }]], 1)
edit('lib.c', 'isrec = (c == EOF && rr == buf) ? false : true;\n\t}\n\t*pbuf = buf;',
[[isrec = (c == EOF && rr == buf) ? false : true;
        if (rt && isrec) {
            if (paragraph_end) {
                size_t len = 1;
                while (c == '\n') {
                    len++;
                    c = getc_unlocked(inf);
                }
                if (c != EOF)
                    ungetc(c, inf);
                char *lines = malloc(len + 1);
                if (!lines)
                    FATAL("out of memory saving RT");
                memset(lines, '\n', len);
                lines[len] = 0;
                setsval(rt, lines);
                free(lines);
            } else
                setsval(rt, c == EOF ? "" : rs);
        }
    }
    *pbuf = buf;]], 1)

-- A later function call can print a line of its own. Save argument values
-- before writing in that case. Keep ordinary print streaming, including
-- the order of diagnostics from built-in arithmetic functions.
edit('run.c', 'for (x = a[0]; x != NULL; x = x->nnext) {\n\t\ty = execute(x);\n\t\tfputs(getpssval(y), fp);\n\t\ttempfree(y);',
[[int count = 0;
    bool nested = false;
    for (x = a[0]; x; x = x->nnext) {
        if (count && isexpr(x) && x->nobj == CALL)
            nested = true;
        count++;
    }
    char **values = NULL;
    if (nested) {
        values = calloc(count, sizeof(*values));
        if (!values)
            FATAL("out of memory saving print arguments");
        int i = 0;
        for (x = a[0]; x; x = x->nnext) {
            y = execute(x);
            values[i++] = tostring(getpssval(y));
            tempfree(y);
        }
    }
    int i = 0;
    for (x = a[0]; x != NULL; x = x->nnext) {
        if (values) {
            fputs(values[i], fp);
            free(values[i++]);
        } else {
            y = execute(x);
            fputs(getpssval(y), fp);
            tempfree(y);
        }]], 1)
edit('run.c', 'fputs(getsval(ofsloc), fp);\n\t}', 'fputs(getsval(ofsloc), fp);\n\t}\n    free(values);', 1)
assert(loadfile('core/mkawk_patsplit.lua'))(edit, readf(out .. '/lib.c'), plain)
assert(loadfile('core/mkawk_boundary.lua'))(edit)
assert(loadfile('core/mkawk_match.lua'))(edit)
assert(loadfile('core/mkawk_statements.lua'))(edit)

-- A beginning anchor is also legal after a nullable prefix.
edit('b.c', "case NCCL: case '$': case '(':",
  "case NCCL: case '^': case '$': case '(':", 1)
assert(loadfile('core/mkawk_split.lua'))(edit)

edit('run.c', "case 'f': case 'e': case 'g':", "case 'F': case 'f': case 'e': case 'g':", 1)

-- Preserve signed zero for arithmetic and printf. Plain string conversion
-- still renders either zero as "0".
edit('tran.c', 'f += 0.0;\t\t/* normalise negative zero to positive zero */', '', 1)
edit('tran.c', 'if (f == -0)  /* who would have thought this possible? */\n\t\tf = 0;', '', 1)
edit('tran.c', '"%.30g", vp->fval', '"%.0f", vp->fval == 0 ? 0.0 : vp->fval', 1)

-- In a sub or gsub replacement, four backslashes yield two even
-- without POSIXLY_CORRECT. Let backsub handle any trailing escapes.
edit('run.c', '} else if (do_posix) {', [=[} else if (sptr[2] == '\\' && sptr[3] == '\\') {
            *pb++ = '\\';
            *pb++ = '\\';
            sptr += 4;
        } else if (do_posix) {]=], 1)

-- strtod sets ERANGE for a subnormal and for a number that is too large.
-- Both have a value, infinity for the latter, as in gawk and mawk.
edit('lib.c', 'if (ep == s || errno == ERANGE)', 'if (ep == s)', 1)
assert(loadfile('core/mkawk_type.lua'))(edit)
assert(loadfile('core/mkawk_indirect.lua'))(edit)
assert(loadfile('core/mkawk_regexp.lua'))(edit)

-- Integral doubles print in decimal even beyond 30 digits. Allow for
-- 309 digits plus a sign and terminator without changing OFMT's bound.
edit('tran.c', 'char s[256];', 'char s[312];', 1)
edit('tran.c', 'dsh_fmt_a(s, sizeof (s), one_double_fmt', 'dsh_fmt_a(s, 256, one_double_fmt', 1)
assert(loadfile('core/mkawk_include.lua'))(edit)
assert(loadfile('core/mkawk_format.lua'))(edit)
assert(loadfile('core/mkawk_arrays.lua'))(edit)
assert(loadfile('core/mkawk_files.lua'))(edit)
assert(loadfile('core/mkawk_namespace.lua'))(edit)
assert(loadfile('core/mkawk_output.lua'))(edit)
assert(loadfile('core/mkawk_pipe.lua'))(edit)
assert(loadfile('core/mkawk_load.lua'))(edit)
assert(loadfile('core/mkawk_switch.lua'))(edit)
assert(loadfile('core/mkawk_diagnostics.lua'))(edit)
assert(loadfile('core/mkawk_lint.lua'))(edit)
assert(loadfile('core/mkawk_pretty.lua'))(edit)
assert(loadfile('core/mkawk_gawkopts.lua'))(edit)
assert(loadfile('core/mkawk_environ.lua'))(edit)
assert(loadfile('core/mkawk_stack.lua'))(edit)
assert(loadfile('core/mkawk_range.lua'))(edit)

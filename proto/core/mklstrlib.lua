-- SPDX-License-Identifier: MIT
-- mklstrlib.lua IN OUT: Lua's lstrlib.c with dsh's hooks (step counting in pattern matching, the string.find weight, the
-- search behind a run that failed). MIT
local i, o = assert(arg[1]), assert(arg[2])
local f = assert(io.open(i, 'rb')); local s = f:read('a'); f:close()
-- insert TEXT as a line before (or after) the one line that starts with PREFIX
local function at(prefix, text, after)
  local r, n = {}, 0
  for l in (s .. '\n'):gmatch('(.-)\n') do
    if l:sub(1, #prefix) == prefix then
      n = n + 1
      if after then r[#r + 1] = l; r[#r + 1] = text else r[#r + 1] = text; r[#r + 1] = l end
    else r[#r + 1] = l end
  end
  assert(n == 1, 'mklstrlib: ' .. prefix .. ': ' .. n .. ' lines')
  s = table.concat(r, '\n')
end
at('  if (l_unlikely(ms->matchdepth-- == 0))', '  dsh_step(ms->L);')
at('static const char *match (MatchState *ms, const char *s, const char *p);', 'void dsh_step (lua_State *L); void dsh_findL (lua_State *L); void dsh_weight (size_t n);')
at('      init++;   ', '      dsh_weight(l2);', true)
at('    const char *s2 = lmemfind', '    dsh_findL(L);')
at('static const char *lmemfind', 'void dsh_weight (size_t n);')
at('static int str_find_aux', 'void dsh_findL (lua_State *L);')
-- string.format('%a'): dialectsh's formatter, glibc's form on every C library (core/compat.c)
at('#if !defined(lua_number2strx)', '#undef lua_number2strx\nint dsh_fmt_a (char *b, size_t n, const char *spec, double x);\n#define lua_number2strx(L,b,sz,f,n) ((void)(L), dsh_fmt_a(b,sz,f,(double)(n)))')
-- an empty string repeated n times is empty at once: Lua's loop of n empty copies runs with no cancel point
local n0; s, n0 = s:gsub('\n  if %(n <= 0%)\n    lua_pushliteral', '\n  if (n <= 0 || l + lsep == 0)\n    lua_pushliteral')
assert(n0 == 1, 'mklstrlib: str_rep')
-- replace the one place where FROM stands
local function swap(from, to)
  local a, b = s:find(from, 1, true)
  assert(a and not s:find(from, b, true), 'mklstrlib: ' .. from)
  s = s:sub(1, a - 1) .. to .. s:sub(b + 1)
end
-- A pattern that begins with a repeated class and fails (%s+$ on a text with long runs of blanks): each start further
-- on in the same run would try a part of the ends just tried, so the search goes on behind the run. The time is then
-- linear where stock Lua's grows with the square of the run. The same inside a pattern, after a class with a - (the
-- %s*$ of ^(.-)%s*$). Only after a long run, as a look at each place would cost ordinary patterns time; not with a %1,
-- as what follows then depends on the start.
swap('  int matchdepth;  /*',
  '  int longrun;  /* dialectsh: a class matched many times since the start of this match */\n  int matchdepth;  /*')
swap('static void reprepstate (MatchState *ms) {\n', 'static void reprepstate (MatchState *ms) {\n  ms->longrun = 0;\n')
swap('  /* keeps trying to match with the maximum repetitions */',
  '  if (i > 30) ms->longrun = 1;\n  /* keeps trying to match with the maximum repetitions */')
at('static const char *max_expand', [[
/* dialectsh: the class the first item of a pattern (or of its rest) repeats, found after its first failure */
typedef struct DshRun {
  int known;
  const char *p;
  const char *ep;  /* its end; NULL: the pattern begins with no repeated class, or has a back reference */
} DshRun;
static void dsh_runfind (MatchState *ms, DshRun *r, const char *p) {
  const char *q;
  r->known = 1;
  r->ep = NULL;
  for (q = p; q + 1 < ms->p_end; q++) {
    if (*q == L_ESC && isdigit(uchar(q[1]))) return;
  }
  while (p < ms->p_end && (*p == '(' || *p == ')')) p++;
  if (p == ms->p_end) return;
  if (*p == L_ESC && p + 1 < ms->p_end && (p[1] == 'b' || p[1] == 'f')) return;
  q = classend(ms, p);
  if (q == ms->p_end || (*q != '*' && *q != '+' && *q != '-')) return;
  r->p = p;
  r->ep = q;
}
/* the match at s failed: the next place where one can begin */
static const char *dsh_runend (MatchState *ms, DshRun *r, const char *s, const char *p) {
  if (!r->known) dsh_runfind(ms, r, p);
  if (r->ep == NULL || !singlematch(ms, s, r->p, r->ep)) return s + 1;
  do s++; while (singlematch(ms, s, r->p, r->ep));
  return s;
}]])
swap([[
    const char *res = match(ms, s, ep+1);
    if (res != NULL)
      return res;
    else if (singlematch(ms, s, p, ep))
      s++;  /* try with one more repetition */
    else return NULL;
]], [[
    const char *next, *res = match(ms, s, ep+1);
    if (res != NULL)
      return res;
    next = ms->longrun ? dsh_runend(ms, &run, s, ep+1) : s + 1;
    do {
      if (!singlematch(ms, s, p, ep)) {
        if (s - start > 30) ms->longrun = 1;
        return NULL;
      }
      s++;  /* try with one more repetition */
    } while (s < next);
]])
swap('const char *p, const char *ep) {\n  for (;;) {',
  'const char *p, const char *ep) {\n  DshRun run = {0, NULL, NULL};\n  const char *start = s;\n  for (;;) {')
swap('    prepstate(&ms, L, s, ls, p, lp);\n    do {', '    DshRun run = {0, NULL, NULL};\n    prepstate(&ms, L, s, ls, p, lp);\n    do {')
swap('    } while (s1++ < ms.src_end && !anchor);',
  '      if (anchor) break;\n      s1 = ms.longrun ? dsh_runend(&ms, &run, s1, p) : s1 + 1;\n    } while (s1 <= ms.src_end);')
swap('  const char *src;\n  gm->ms.L = L;\n  for (src = gm->src; src <= gm->ms.src_end; src++) {',
  '  const char *src;\n  DshRun run = {0, NULL, NULL};\n  gm->ms.L = L;\n  for (src = gm->src; src <= gm->ms.src_end; ) {')
swap([[
      return push_captures(&gm->ms, src, e);
    }
]], [[
      return push_captures(&gm->ms, src, e);
    }
    src = e == NULL && gm->ms.longrun ? dsh_runend(&gm->ms, &run, src, gm->p) : src + 1;
]])
swap('  luaL_buffinit(L, &b);\n  if (anchor) {', '  DshRun run = {0, NULL, NULL};\n  luaL_buffinit(L, &b);\n  if (anchor) {')
swap([[
    else if (src < ms.src_end)  /* otherwise, skip one character */
]], [[
    else if (src < ms.src_end && e == NULL && ms.longrun && !anchor) {
      const char *next = dsh_runend(&ms, &run, src, p);
      luaL_addlstring(&b, src, next - src);
      src = next;
    }
    else if (src < ms.src_end)  /* otherwise, skip one character */
]])
-- the copies: each memcpy doubles what is there. Lua's loop makes one call for each copy, 20 ns with musl: a script that
-- fills its memory with ("x"):rep(20000) spent most of a minute in it on a slow machine
local from = s:find('    while (n-- > 1) {  /* first n-1 copies', 1, true)
local last = '    memcpy(p, s, l * sizeof(char));  /* last copy (not followed by separator) */\n'
local a, b = s:find(last, from, true)
assert(from and a and not s:find(last, b, true), 'mklstrlib: the copies of str_rep')
s = s:sub(1, from - 1) .. [[
    size_t done = l;
    memcpy(p, s, l);
    if (n > 1) {
      memcpy(p + l, sep, lsep);
      done += lsep;
    }
    while (done < totallen) {  /* whole copies are there, each with its separator; the last one goes without */
      size_t more = done < totallen - done ? done : totallen - done;
      memcpy(p + done, p, more);
      done += more;
    }
]] .. s:sub(b + 1)
f = assert(io.open(o, 'wb')); f:write(s); f:close()

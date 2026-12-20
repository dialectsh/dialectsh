// SPDX-License-Identifier: MIT
// pmatch.c - shell pattern matching with ksh extended patterns, read as glibc's fnmatch(3) with FNM_EXTMATCH and
// bash's own matcher read them. vp_match.c uses it for every pattern with an extended group (glibc's recursion
// overflows the stack on a long string: *(a) over some thousands of characters), and for all patterns where the C
// library has no FNM_EXTMATCH (musl) or with -DDSH_OWN_FNMATCH=1. MIT
// Characters are UTF-8 sequences when the thread's locale is a multibyte one and both strings are valid in it
// (glibc does the same: an invalid string is matched by bytes). Ranges compare code points.
//
// How: the pattern is compiled into a graph of nodes (pmatch_cc.c) and the string is read once, from left to right,
// with the set of nodes reached so far (a Thompson simulation): time is the string's length times the pattern's
// size, and neither the stack nor the heap grows with the string. A !( ) group is a watcher: the alternatives run
// alongside from where the group began, and wherever none of them has just matched, the rest of the pattern may go
// on. Equal watchers are kept once. A pattern nested too deeply, or one that needs too much memory or work, is an
// error (-1, dsh_fnmatch_why() says which), never a crash and never a quiet "no match".
#include <pthread.h>
#include "pmatch_int.h"

static __thread const char *why;
const char *dsh_fnmatch_why(void) {
  return why ? why : "pattern error";
}
// a leading period that must be matched by a period in the pattern
static int guarded(const Pm *m, const char *s, size_t k) {
  return (m->fl & FNM_PERIOD) && s[k] == '.' && (k == 0 || ((m->fl & FNM_PATHNAME) && s[k - 1] == '/'));
}

// The run. An item set is the threads (node and pending level, one int: node * K + pending + 1) and the watchers
// reached at one place in the string. A watcher is a !( ) group's node, the pending level of the thread that
// entered it, and the set its alternatives have reached (interned, so that equal watchers and sets are one id).
typedef struct {
  int g, pend, set;
} Watch;
typedef struct {
  size_t off;
  int nt, nw, sub;
} Set;
typedef struct {
  int *v;
  int n, cap;
} Vec;
typedef struct {
  int *stamp, *wstamp, gen, wcap;
  Vec work, th, wa, seedt, seedw;
} Depth;
typedef struct {
  Prog *P;
  const char *s;
  size_t n;
  int K, B;
  Depth *dp[PMDEPTH + 2];
  Watch *w;
  int nw, wcap, *wh, whcap;
  Set *st;
  int nst, stcap, *sh, shcap;
  int *pool;
  size_t npool, poolcap;
  int *memo, *memopos, memocap, pos;
  size_t stampbytes;
  long long work, budget;
  int err;
  Vec curt, curw;
} Run;

static int fail(Run *R, const char *w) {
  if (!R->err)
    why = w;
  R->err = 1;
  return -1;
}
static int vpush(Run *R, Vec *v, int x) {
  if (v->n == v->cap) {
    int nc = v->cap ? v->cap * 2 : 16;
    int *q = realloc(v->v, (size_t)nc * sizeof *q);
    if (!q)
      return fail(R, "out of memory");
    v->v = q;
    v->cap = nc;
  }
  v->v[v->n++] = x;
  return 0;
}
static Depth *depth(Run *R, int d) {
  if (d > PMDEPTH + 1) {
    fail(R, "extended pattern nested too deeply");
    return 0;
  }
  if (!R->dp[d]) {
    // (a table of every thread state per depth of !( ) groups: their sum is bounded too, or a deep nesting over a
    // long pattern would hold gigabytes of address space, kept with the pattern in the thread's cache)
    size_t nk = (size_t)R->P->nn * (size_t)R->K;
    if (R->stampbytes + (nk ? nk : 1) * sizeof(int) > PMSTAMPS) {
      fail(R, "extended pattern too complex");
      return 0;
    }
    Depth *D = calloc(1, sizeof *D);
    if (D)
      D->stamp = calloc(nk ? nk : 1, sizeof *D->stamp);
    if (!D || !D->stamp) {
      free(D);
      fail(R, "out of memory");
      return 0;
    }
    R->dp[d] = D;
    R->stampbytes += (nk ? nk : 1) * sizeof(int);
  }
  return R->dp[d];
}
static void push(Run *R, Depth *D, int key) {
  if (D->stamp[key] == D->gen)
    return;
  D->stamp[key] = D->gen;
  vpush(R, &D->work, key);
}
static unsigned mix(unsigned h, unsigned x) {
  return (h ^ x) * 16777619u;
}
// the id of watcher (g, pend, set), made when new
static int watch(Run *R, int g, int pend, int set) {
  if (R->nw * 2 >= R->whcap) {
    int nc = R->whcap ? R->whcap * 2 : 64;
    int *h = malloc((size_t)nc * sizeof *h);
    if (!h)
      return fail(R, "out of memory");
    memset(h, -1, (size_t)nc * sizeof *h);
    for (int i = 0; i < R->nw; i++) {
      unsigned x = mix(mix(mix(2166136261u, (unsigned)R->w[i].g), (unsigned)R->w[i].pend), (unsigned)R->w[i].set);
      size_t j = x & (unsigned)(nc - 1);
      while (h[j] >= 0)
        j = (j + 1) & (size_t)(nc - 1);
      h[j] = i;
    }
    free(R->wh);
    R->wh = h;
    R->whcap = nc;
  }
  unsigned x = mix(mix(mix(2166136261u, (unsigned)g), (unsigned)pend), (unsigned)set);
  size_t j = x & (unsigned)(R->whcap - 1);
  for (; R->wh[j] >= 0; j = (j + 1) & (size_t)(R->whcap - 1)) {
    Watch *o = &R->w[R->wh[j]];
    if (o->g == g && o->pend == pend && o->set == set)
      return R->wh[j];
  }
  if (R->nw == R->wcap) {
    int nc = R->wcap ? R->wcap * 2 : 16;
    Watch *q = realloc(R->w, (size_t)nc * sizeof *q);
    if (!q)
      return fail(R, "out of memory");
    R->w = q;
    R->wcap = nc;
  }
  if (R->nw >= PMSETS)
    return fail(R, "extended pattern too complex");
  R->w[R->nw] = (Watch){g, pend, set};
  R->wh[j] = R->nw;
  return R->nw++;
}
static unsigned sethash(const int *v, int n, int sub) {
  unsigned h = mix(2166136261u, (unsigned)sub);
  for (int i = 0; i < n; i++)
    h = mix(h, (unsigned)v[i]);
  return h;
}
static int cmpint(const void *a, const void *b) {
  int x = *(const int *)a, y = *(const int *)b;
  return x < y ? -1 : x > y;
}
static int rehash(Run *R) {
  int nc = R->shcap ? R->shcap * 2 : 64;
  int *h = malloc((size_t)nc * sizeof *h);
  if (!h)
    return fail(R, "out of memory");
  memset(h, -1, (size_t)nc * sizeof *h);
  for (int i = 0; i < R->nst; i++) {
    Set *o = &R->st[i];
    size_t j = sethash(R->pool + o->off, o->nt + o->nw, o->sub) & (unsigned)(nc - 1);
    while (h[j] >= 0)
      j = (j + 1) & (size_t)(nc - 1);
    h[j] = i;
  }
  free(R->sh);
  R->sh = h;
  R->shcap = nc;
  return 0;
}
static int grow(Run *R, size_t need) {
  if (R->nst == R->stcap) {
    int nc = R->stcap ? R->stcap * 2 : 16;
    Set *q = realloc(R->st, (size_t)nc * sizeof *q);
    int *a = realloc(R->memo, (size_t)nc * sizeof *a);
    if (a)
      R->memo = a;
    int *b = a ? realloc(R->memopos, (size_t)nc * sizeof *b) : 0;
    if (b)
      R->memopos = b;
    if (q)
      R->st = q;
    if (!q || !a || !b)
      return fail(R, "out of memory");
    R->stcap = nc;
  }
  // (also when nothing is needed yet: an empty set's items still point into the pool)
  if (R->npool + need > R->poolcap || !R->pool) {
    size_t nc = R->poolcap ? R->poolcap * 2 : 256;
    while (nc < R->npool + need)
      nc *= 2;
    int *q = realloc(R->pool, nc * sizeof *q);
    if (!q)
      return fail(R, "out of memory");
    R->pool = q;
    R->poolcap = nc;
  }
  return 0;
}
// the id of the set depth d's closure has just made (its threads and watchers sorted: one id for equal sets)
static int intern(Run *R, Depth *D, int sub) {
  // (an empty vector may have no buffer yet: qsort and memcpy take no null pointer, not even for 0 items)
  if (D->th.n)
    qsort(D->th.v, (size_t)D->th.n, sizeof(int), cmpint);
  if (D->wa.n)
    qsort(D->wa.v, (size_t)D->wa.n, sizeof(int), cmpint);
  size_t n = (size_t)D->th.n + (size_t)D->wa.n;
  // (sorting, hashing and comparing the set: a step per item)
  R->work += (long long)n;
  if (R->nst >= PMSETS || R->npool + n > PMPOOL)
    return fail(R, "extended pattern too complex");
  if ((R->nst + 1) * 2 >= R->shcap && rehash(R) < 0)
    return -1;
  if (grow(R, n) < 0)
    return -1;
  int *v = R->pool + R->npool;
  if (D->th.n)
    memcpy(v, D->th.v, (size_t)D->th.n * sizeof *v);
  if (D->wa.n)
    memcpy(v + D->th.n, D->wa.v, (size_t)D->wa.n * sizeof *v);
  size_t j = sethash(v, (int)n, sub) & (unsigned)(R->shcap - 1);
  for (; R->sh[j] >= 0; j = (j + 1) & (size_t)(R->shcap - 1)) {
    Set *o = &R->st[R->sh[j]];
    if (o->sub == sub && o->nt == D->th.n && o->nw == D->wa.n && !memcmp(R->pool + o->off, v, n * sizeof *v))
      return R->sh[j];
  }
  R->st[R->nst] = (Set){R->npool, D->th.n, D->wa.n, sub};
  R->memopos[R->nst] = -1;
  R->npool += n;
  R->sh[j] = R->nst;
  return R->nst++;
}
static int addwatch(Run *R, Depth *D, int wid) {
  if (wid >= D->wcap) {
    int nc = D->wcap ? D->wcap * 2 : 16;
    while (nc <= wid)
      nc *= 2;
    int *q = realloc(D->wstamp, (size_t)nc * sizeof *q);
    if (!q)
      return fail(R, "out of memory");
    memset(q + D->wcap, 0, (size_t)(nc - D->wcap) * sizeof *q);
    D->wstamp = q;
    D->wcap = nc;
  }
  if (D->wstamp[wid] == D->gen)
    return 0;
  D->wstamp[wid] = D->gen;
  vpush(R, &D->wa, wid);
  // where none of the alternatives matches what the group has taken, the rest may begin
  Watch w = R->w[wid];
  if (!R->st[w.set].sub)
    push(R, D, R->P->nd[w.g].next * R->K + w.pend + 1);
  return 0;
}
static int closure(Run *R, int d, size_t k, int *sub, int *acc);
// a !( ) group entered at k by a thread with pending level p: its watcher, the set of its alternatives started here
static void negate(Run *R, Depth *D, int d, int n, int p, size_t k) {
  Depth *E = depth(R, d + 1);
  if (!E)
    return;
  Node *nd = &R->P->nd[n];
  E->seedt.n = E->seedw.n = 0;
  for (int i = 0; i < nd->nt; i++)
    vpush(R, &E->seedt, R->P->tg[nd->t0 + i] * R->K);
  int sub, acc;
  if (closure(R, d + 1, k, &sub, &acc) < 0)
    return;
  int set = intern(R, E, sub);
  int wid = set < 0 ? -1 : watch(R, n, p, set);
  if (wid >= 0)
    addwatch(R, D, wid);
}
// the closure at k of depth d's seeds: every node reached without taking a character, into D->th and D->wa
static int closure(Run *R, int d, size_t k, int *sub, int *acc) {
  Depth *D = depth(R, d);
  if (!D)
    return -1;
  const Prog *P = R->P;
  int K = R->K, path = P->m.fl & FNM_PATHNAME;
  if (++D->gen == 0x7fffffff) {
    memset(D->stamp, 0, (size_t)P->nn * (size_t)K * sizeof *D->stamp);
    if (D->wstamp)
      memset(D->wstamp, 0, (size_t)D->wcap * sizeof *D->wstamp);
    D->gen = 1;
  }
  D->th.n = D->wa.n = D->work.n = 0;
  *sub = *acc = 0;
  // (a closure costs a step of its own: deeply nested !( ) groups make many small ones)
  R->work++;
  for (int i = 0; i < D->seedw.n; i++)
    addwatch(R, D, D->seedw.v[i]);
  for (int i = 0; i < D->seedt.n; i++)
    push(R, D, D->seedt.v[i]);
  while (D->work.n && !R->err) {
    int x = D->work.v[--D->work.n], n = x >> R->B, p = (x & (K - 1)) - 1;
    const Node *nd = &P->nd[n];
    if (++R->work > R->budget)
      return fail(R, "extended pattern too complex for this string");
    switch (nd->t) {
    case N_LIT:
    case N_ANY:
    case N_QANY:
    case N_BRK:
      if (k < R->n)
        vpush(R, &D->th, x);
      break;
    case N_STAR:
      if (k < R->n)
        vpush(R, &D->th, x);
      // (an exit before a [ or a @( +( !( group must be followed by a character of the star's text, before a /)
      if (!nd->a)
        push(R, D, nd->next * K + p + 1);
      else if (!(path && k < R->n && R->s[k] == '/'))
        push(R, D, nd->next * K + nd->lvl + 1);
      break;
    case N_STARG:
      if (!guarded(&P->m, R->s, k))
        push(R, D, nd->next * K + p + 1);
      break;
    case N_SPLIT:
      for (int i = 0; i < nd->nt; i++)
        push(R, D, P->tg[nd->t0 + i] * K + p + 1);
      break;
    case N_NEG:
      negate(R, D, d, n, p, k);
      break;
    case N_END:
      if (p == nd->lvl)
        break;
      if (nd->a == A_ACCEPT)
        *acc |= k == R->n;
      else if (nd->a == A_LOOP)
        push(R, D, nd->next * K + p + 1);
      else
        *sub = 1;
      break;
    }
  }
  return R->err ? -1 : 0;
}
// where thread x goes on taking character c at k (-1: nowhere); its pending level is resolved
static int take(const Run *R, int x, size_t k, int c) {
  const Prog *P = R->P;
  int n = x >> R->B, slash = (P->m.fl & FNM_PATHNAME) && R->s[k] == '/';
  const Node *nd = &P->nd[n];
  switch (nd->t) {
  case N_LIT:
    return same(&P->m, nd->c, c) ? nd->next * R->K : -1;
  case N_ANY:
    return slash || guarded(&P->m, R->s, k) ? -1 : nd->next * R->K;
  case N_QANY:
    return slash ? -1 : nd->next * R->K;
  case N_BRK:
    return slash || guarded(&P->m, R->s, k) || !bracket(&P->m, nd->bp, nd->be, c) ? -1 : nd->next * R->K;
  case N_STAR:
    return slash ? -1 : n * R->K;
  }
  return -1;
}
static int stepset(Run *R, int d, int sid, size_t k, int c, size_t k1);
// depth d's seeds for k1 from the threads ts and watchers ws at k (c the character there)
static int seeds(Run *R, int d, const int *ts, int nt, size_t wo, int nw, const int *wv, size_t k, int c, size_t k1) {
  Depth *D = depth(R, d);
  if (!D)
    return -1;
  D->seedt.n = D->seedw.n = 0;
  R->work += nt;
  for (int i = 0; i < nt; i++) {
    int y = take(R, ts ? ts[i] : R->pool[wo + (size_t)i], k, c);
    if (y >= 0)
      vpush(R, &D->seedt, y);
  }
  for (int i = 0; i < nw && !R->err; i++) {
    Watch w = R->w[wv ? wv[i] : R->pool[wo + (size_t)nt + (size_t)i]];
    int ns = stepset(R, d + 1, w.set, k, c, k1);
    int wid = ns < 0 ? -1 : watch(R, w.g, -1, ns);
    if (wid < 0)
      return -1;
    vpush(R, &D->seedw, wid);
  }
  return R->err ? -1 : 0;
}
// the set that set sid becomes on taking c at k (once per place: watchers that share a set share the step)
static int stepset(Run *R, int d, int sid, size_t k, int c, size_t k1) {
  if (R->memopos[sid] == R->pos)
    return R->memo[sid];
  Set S = R->st[sid];
  if (seeds(R, d, 0, S.nt, S.off, S.nw, 0, k, c, k1) < 0)
    return -1;
  int sub, acc;
  if (closure(R, d, k1, &sub, &acc) < 0)
    return -1;
  int ns = intern(R, R->dp[d], sub);
  if (ns < 0)
    return -1;
  R->memo[sid] = ns;
  R->memopos[sid] = R->pos;
  return ns;
}
static void vswap(Vec *a, Vec *b) {
  Vec t = *a;
  *a = *b;
  *b = t;
}
// 1: a match, 0: none, -1: an error
static int run(Run *R) {
  Depth *D = depth(R, 0);
  if (!D)
    return -1;
  int sub, acc;
  vpush(R, &D->seedt, R->P->start * R->K);
  if (closure(R, 0, 0, &sub, &acc) < 0)
    return -1;
  for (size_t k = 0; k < R->n;) {
    if (!D->th.n && !D->wa.n)
      return 0;
    const char *q = R->s + k;
    int c = ch(&R->P->m, &q, R->s + R->n);
    size_t k1 = (size_t)(q - R->s);
    R->pos++;
    vswap(&R->curt, &D->th);
    vswap(&R->curw, &D->wa);
    if (seeds(R, 0, R->curt.v, R->curt.n, 0, R->curw.n, R->curw.v, k, c, k1) < 0)
      return -1;
    if (closure(R, 0, k1, &sub, &acc) < 0)
      return -1;
    k = k1;
  }
  return acc;
}
static void vfree(Vec *v) {
  free(v->v);
}
static void runfree(Run *R) {
  for (int d = 0; d < PMDEPTH + 2; d++) {
    Depth *D = R->dp[d];
    if (!D)
      continue;
    free(D->stamp);
    free(D->wstamp);
    vfree(&D->work);
    vfree(&D->th);
    vfree(&D->wa);
    vfree(&D->seedt);
    vfree(&D->seedw);
    free(D);
  }
  free(R->w);
  free(R->wh);
  free(R->st);
  free(R->sh);
  free(R->pool);
  free(R->memo);
  free(R->memopos);
  vfree(&R->curt);
  vfree(&R->curw);
}
// Each thread keeps its last PMCACHE patterns compiled, with their run's buffers: a loop that matches one pattern
// against many strings (${v#pat}, a glob over a directory) compiles it once. Freed when the thread ends.
#define PMCACHE 8
typedef struct {
  char *pat;
  int fl, mb;
  Prog P;
  Run R;
} Entry;
typedef struct {
  Entry e[PMCACHE];
  int next;
} Cache;
static pthread_key_t ckey;
static pthread_once_t conce = PTHREAD_ONCE_INIT;
static void entfree(Entry *e) {
  if (!e->pat)
    return;
  runfree(&e->R);
  pm_free(&e->P);
  free(e->pat);
  memset(e, 0, sizeof *e);
}
static void cfree(void *v) {
  Cache *c = v;
  for (int i = 0; i < PMCACHE; i++)
    entfree(&c->e[i]);
  free(c);
}
static void ckmake(void) {
  pthread_key_create(&ckey, cfree);
}
static Cache *cache(void) {
  pthread_once(&conce, ckmake);
  Cache *c = pthread_getspecific(ckey);
  if (!c && (c = calloc(1, sizeof *c)) && pthread_setspecific(ckey, c)) {
    free(c);
    c = 0;
  }
  return c;
}
// the compiled pattern (from the cache, or compiled into it), or 0 with why set
static Entry *entry(Cache *c, const char *p, int fl, int mb) {
  for (int i = 0; i < PMCACHE; i++)
    if (c->e[i].pat && c->e[i].fl == fl && c->e[i].mb == mb && !strcmp(c->e[i].pat, p))
      return &c->e[i];
  Entry *e = &c->e[c->next];
  c->next = (c->next + 1) % PMCACHE;
  entfree(e);
  e->pat = strdup(p);
  if (!e->pat) {
    why = "out of memory";
    return 0;
  }
  e->fl = fl;
  e->mb = mb;
  e->P.m.fl = fl;
  e->P.m.mb = mb;
  // (a thread is node << B | pending level + 1: B bits for the levels)
  int B = 1, cc = pm_compile(&e->P, e->pat);
  while (B < 20 && (1 << B) < e->P.maxlvl + 2)
    B++;
  if (cc < 0 || ((size_t)e->P.nn << B) > PMKEYS) {
    why = e->P.why ? e->P.why : "extended pattern too complex";
    entfree(e);
    return 0;
  }
  e->R.P = &e->P;
  e->R.B = B;
  e->R.K = 1 << B;
  return e;
}
// a run's state that does not outlive it: the watchers and sets interned, the budget
static void reset(Run *R, const char *s) {
  R->s = s;
  R->n = strlen(s);
  R->work = 0;
  R->budget = PMWORK + PMWORKCH * (long long)R->n;
  R->err = 0;
  if (R->nw && R->wh)
    memset(R->wh, -1, (size_t)R->whcap * sizeof *R->wh);
  if (R->nst && R->sh)
    memset(R->sh, -1, (size_t)R->shcap * sizeof *R->sh);
  R->nw = R->nst = 0;
  R->npool = 0;
  R->pos = 0;
  // (what one long !( ) run interned is not kept in the thread for the next: past a million items, let go)
  if (R->poolcap > ((size_t)1 << 20)) {
    free(R->pool);
    R->pool = 0;
    R->poolcap = 0;
  }
  if (R->dp[0])
    R->dp[0]->seedt.n = R->dp[0]->seedw.n = 0;
}
int dsh_fnmatch(const char *p, const char *s, int fl) {
  int mb = MB_CUR_MAX > 1;
  if (mb && (mbstowcs(0, p, 0) == (size_t)-1 || mbstowcs(0, s, 0) == (size_t)-1))
    mb = 0;
  why = 0;
  Cache *c = cache();
  Entry *e = c ? entry(c, p, fl, mb) : 0;
  if (!c)
    why = "out of memory";
  if (!e)
    return -1;
  reset(&e->R, s);
  int r = run(&e->R);
  // (after an error the run's buffers may be half made: dropped, the compiled pattern kept for the next call)
  if (r < 0) {
    int B = e->R.B;
    runfree(&e->R);
    memset(&e->R, 0, sizeof e->R);
    e->R.P = &e->P;
    e->R.B = B;
    e->R.K = 1 << B;
  }
  return r < 0 ? -1 : r ? 0 : FNM_NOMATCH;
}

// SPDX-License-Identifier: MIT
// pmatch_cc.c - core/pmatch.c's pattern reading: characters, bracket expressions, groups, and the graph of nodes the
// run walks (pmatch_int.h). The reading follows glibc's fnmatch with FNM_EXTMATCH (bash's matcher reads patterns the
// same way), quirks included: t/pmatch.sh compares the answers with glibc's. MIT
#include <ctype.h>
#include <wctype.h>
#include "pmatch_int.h"

// one character at *s (before e): its code, and *s moves past it
int ch(const Pm *m, const char **s, const char *e) {
  const unsigned char *u = (const unsigned char *)*s;
  if (!m->mb || *u < 128) {
    (*s)++;
    return *u;
  }
  wchar_t w;
  mbstate_t st;
  memset(&st, 0, sizeof st);
  size_t n = mbrtowc(&w, *s, (size_t)(e - *s), &st);
  if (n == (size_t)-1 || n == (size_t)-2 || n == 0) {
    (*s)++;
    return *u;
  }
  *s += n;
  return (int)w;
}
static int lower(const Pm *m, int c) {
  return m->mb ? (int)towlower((wint_t)c) : c < 128 ? tolower(c) : c;
}
static int upper(const Pm *m, int c) {
  return m->mb ? (int)towupper((wint_t)c) : c < 128 ? toupper(c) : c;
}
int same(const Pm *m, int a, int b) {
  return a == b || ((m->fl & FNM_CASEFOLD) && lower(m, a) == lower(m, b));
}
static int inclass(const Pm *m, const char *name, size_t n, int c) {
  char b[16];
  if (n >= sizeof b)
    return 0;
  memcpy(b, name, n);
  b[n] = 0;
  wctype_t t = wctype(b);
  if (!t)
    return 0;
  // a lone byte above 127 is no character of any class (glibc, matching by bytes in a UTF-8 locale)
  if (!m->mb && c >= 128 && MB_CUR_MAX > 1)
    return 0;
  return iswctype((wint_t)c, t) != 0;
}
// the end of the bracket expression at p ('['), or 0 when it has no ']'. *hit: the scan looked at pe, so that a
// longer text could end it elsewhere
static const char *brend(const Pm *m, const char *p, const char *pe, int *hit) {
  const char *q = p + 1;
  if (q < pe && (*q == '!' || *q == '^'))
    q++;
  if (q < pe && *q == ']')
    q++;
  while (q < pe && *q != ']') {
    if (*q == '[' && q + 1 >= pe)
      *hit = 1;
    if (*q == '[' && q + 1 < pe && (q[1] == ':' || q[1] == '=' || q[1] == '.')) {
      const char *k = q + 2;
      while (k + 1 < pe && !(k[0] == q[1] && k[1] == ']'))
        k++;
      if (k + 1 < pe) {
        q = k + 2;
        continue;
      }
      *hit = 1;
    }
    if (*q == '\\' && !(m->fl & FNM_NOESCAPE) && q + 1 >= pe)
      *hit = 1;
    if (*q == '\\' && !(m->fl & FNM_NOESCAPE) && q + 1 < pe)
      q++;
    q++;
  }
  if (q >= pe)
    *hit = 1;
  return q < pe ? q : 0;
}
// does the bracket expression p..e (e at its ']') take c?
int bracket(const Pm *m, const char *p, const char *e, int c) {
  const char *q = p + 1;
  int neg = 0, hit = 0;
  if (*q == '!' || *q == '^') {
    neg = 1;
    q++;
  }
  int first = 1;
  while (q < e) {
    int lo;
    if (*q == '[' && q + 1 < e && (q[1] == ':' || q[1] == '=' || q[1] == '.')) {
      const char *k = q + 2;
      while (k + 1 < e + 1 && !(k[0] == q[1] && k[1] == ']'))
        k++;
      if (q[1] == ':') {
        if (inclass(m, q + 2, (size_t)(k - q - 2), c))
          hit = 1;
        q = k + 2;
        first = 0;
        continue;
      }
      // [=c=] and [.c.]: that one character
      const char *x = q + 2;
      lo = ch(m, &x, k);
      q = k + 2;
    } else {
      if (*q == ']' && !first)
        break;
      if (*q == '\\' && !(m->fl & FNM_NOESCAPE) && q + 1 < e)
        q++;
      lo = ch(m, &q, e);
    }
    first = 0;
    if (q + 1 < e && *q == '-' && q[1] != ']') {
      q++;
      int hi;
      if (*q == '[' && q + 1 < e && (q[1] == '=' || q[1] == '.')) {
        const char *k = q + 2;
        while (k + 1 < e + 1 && !(k[0] == q[1] && k[1] == ']'))
          k++;
        const char *x = q + 2;
        hi = ch(m, &x, k);
        q = k + 2;
      } else {
        if (*q == '\\' && !(m->fl & FNM_NOESCAPE) && q + 1 < e)
          q++;
        hi = ch(m, &q, e);
      }
      if ((lo <= c && c <= hi) || ((m->fl & FNM_CASEFOLD) && ((lo <= lower(m, c) && lower(m, c) <= hi) ||
                                                              (lo <= upper(m, c) && upper(m, c) <= hi))))
        hit = 1;
    } else if (same(m, lo, c))
      hit = 1;
  }
  return hit != neg;
}
// a group is scanned as glibc scans it: a bracket runs to the first ']' (classes and backslashes are not looked
// at), only a ( after one of ?*+@! nests, and | separates at the group's own level. bash.lua writes patterns so
// (egesc). Returns the ')' that closes the group whose '(' is at p, or 0
// (a count of the groups open inside it, not a recursion: any depth of nesting)
static const char *grend(const char *p, const char *pe) {
  size_t d = 0;
  for (const char *q = p + 1; q < pe; q++) {
    if (*q == '[') {
      q++;
      if (q < pe && (*q == '!' || *q == '^'))
        q++;
      if (q < pe && *q == ']')
        q++;
      while (q < pe && *q != ']')
        q++;
      if (q >= pe)
        return 0;
    } else if (strchr("?*+@!", *q) && q + 1 < pe && q[1] == '(') {
      d++;
      q++;
    } else if (*q == ')') {
      if (!d)
        return q;
      d--;
    }
  }
  return 0;
}

// The graph. A node stands for a place in a text: what the reference matcher (glibc's, and bash's) would do there
// depends only on the text from there to its end, so each place is compiled once, and a place past the end of a
// BUF's alternative is the same place in the text it came from. Compiling is a work list, not a recursion.
static int perr(Prog *P, const char *w) {
  if (!P->why)
    P->why = w;
  return -1;
}
static int newnode(Prog *P, int t) {
  if (P->nn == P->ncap) {
    int nc = P->ncap ? P->ncap * 2 : 32;
    Node *q = realloc(P->nd, (size_t)nc * sizeof *q);
    if (!q)
      return perr(P, "out of memory");
    P->nd = q;
    P->ncap = nc;
  }
  memset(&P->nd[P->nn], 0, sizeof *P->nd);
  P->nd[P->nn].t = (unsigned char)t;
  return P->nn++;
}
static int target(Prog *P, int x) {
  if (P->ntg == P->tgcap) {
    int nc = P->tgcap ? P->tgcap * 2 : 32;
    int *q = realloc(P->tg, (size_t)nc * sizeof *q);
    if (!q)
      return perr(P, "out of memory");
    P->tg = q;
    P->tgcap = nc;
  }
  P->tg[P->ntg++] = x;
  return 0;
}
static int newtext(Prog *P, const Text *t) {
  if (t->depth > PMDEPTH)
    return perr(P, "extended pattern nested too deeply");
  if (P->ntx == P->txcap) {
    int nc = P->txcap ? P->txcap * 2 : 16;
    Text *q = realloc(P->tx, (size_t)nc * sizeof *q);
    if (!q)
      return perr(P, "out of memory");
    P->tx = q;
    P->txcap = nc;
  }
  // (each text's places count against PMBYTES with the copies: nested groups over a long pattern would otherwise
  // take its length times the depth)
  size_t nm = (t->kind == T_BUF ? t->altlen : t->len) + 1;
  if (P->bytes + nm * sizeof(int) > PMBYTES)
    return perr(P, "extended pattern too complex");
  int *memo = malloc(nm * sizeof *memo);
  if (!memo)
    return perr(P, "out of memory");
  memset(memo, -1, nm * sizeof *memo);
  P->bytes += nm * sizeof *memo;
  P->tx[P->ntx] = *t;
  P->tx[P->ntx].memo = memo;
  P->tx[P->ntx].end = -1;
  P->tx[P->ntx].own = 0;
  if (t->lvl > P->maxlvl)
    P->maxlvl = t->lvl;
  return P->ntx++;
}
// the node for place off in text ti (made, and queued to be compiled, when new)
static int getnode(Prog *P, int ti, size_t off) {
  while (P->tx[ti].kind == T_BUF && off >= P->tx[ti].altlen) {
    off = P->tx[ti].restoff + off - P->tx[ti].altlen;
    ti = P->tx[ti].parent;
  }
  if (off >= P->tx[ti].len) {
    if (P->tx[ti].end < 0) {
      int k = newnode(P, N_END);
      if (k < 0)
        return -1;
      P->nd[k].a = (unsigned char)P->tx[ti].act;
      P->nd[k].lvl = P->tx[ti].lvl;
      P->nd[k].next = P->tx[ti].loop;
      P->tx[ti].end = k;
    }
    return P->tx[ti].end;
  }
  if (P->tx[ti].memo[off] >= 0)
    return P->tx[ti].memo[off];
  int k = newnode(P, N_DEAD);
  if (k < 0)
    return -1;
  if (P->nwl == P->wlcap) {
    int nc = P->wlcap ? P->wlcap * 2 : 32;
    Work *q = realloc(P->wl, (size_t)nc * sizeof *q);
    if (!q)
      return perr(P, "out of memory");
    P->wl = q;
    P->wlcap = nc;
  }
  P->wl[P->nwl++] = (Work){k, ti, off};
  P->tx[ti].memo[off] = k;
  return k;
}
// copy BUF ti: its alternative and the rest of the text it came from (copied first when it is a BUF too)
static int mat(Prog *P, int ti) {
  int pi = P->tx[ti].parent;
  if (P->tx[pi].n < P->tx[pi].len && mat(P, pi) < 0)
    return -1;
  Text *t = &P->tx[ti], *pt = &P->tx[pi];
  size_t rl = pt->len - t->restoff;
  if (P->bytes + t->altlen + rl + 1 > PMBYTES)
    return perr(P, "extended pattern too complex");
  char *b = malloc(t->altlen + rl + 1);
  if (!b)
    return perr(P, "out of memory");
  memcpy(b, t->s, t->altlen);
  memcpy(b + t->altlen, pt->s + t->restoff, rl);
  b[t->altlen + rl] = 0;
  P->bytes += t->altlen + rl + 1;
  t->s = t->own = b;
  t->n = t->len;
  return 0;
}
// set node k to type ty going to next place off of text ti
static int link(Prog *P, int k, int ty, int ti, size_t off) {
  int nx = getnode(P, ti, off);
  if (nx < 0)
    return -1;
  P->nd[k].t = (unsigned char)ty;
  P->nd[k].next = nx;
  return 0;
}
// a star at off: a run of * and ? after it goes with it (a ?( ) or *( ) group there is passed over, as glibc
// does); STARG, a QANY for each ?, STAR. Returns 1 when the run reaches the end of an uncopied BUF
static int star(Prog *P, int k, int ti, size_t off) {
  const Text *t = &P->tx[ti];
  const char *s = t->s, *pe = s + t->n, *q = s + off + 1;
  int part = t->n < t->len, ext = P->m.fl & DSH_FNM_EXTMATCH, nq = 0, mode = 0, lvl = t->lvl;
  while (q < pe && (*q == '*' || *q == '?')) {
    if (ext && q + 1 == pe && part)
      return 1;
    const char *c = ext && q + 1 < pe && q[1] == '(' ? grend(q + 1, pe) : 0;
    if (ext && q + 1 < pe && q[1] == '(' && !c && part)
      return 1;
    if (c) {
      q = c + 1;
      continue;
    }
    nq += *q == '?';
    q++;
  }
  if (q == pe && part)
    return 1;
  if (q < pe && *q == '[')
    mode = 1;
  else if (q < pe && ext && strchr("@+!", *q)) {
    if (q + 1 == pe && part)
      return 1;
    mode = q + 1 < pe && q[1] == '(';
  }
  int st = newnode(P, N_STAR);
  if (st < 0 || link(P, st, N_STAR, ti, (size_t)(q - s)) < 0)
    return -1;
  P->nd[st].a = (unsigned char)mode;
  P->nd[st].lvl = lvl;
  int prev = st;
  for (int i = 0; i < nq; i++) {
    int qn = newnode(P, N_QANY);
    if (qn < 0)
      return -1;
    P->nd[qn].next = prev;
    prev = qn;
  }
  P->nd[k].t = N_STARG;
  P->nd[k].next = prev;
  return 0;
}
// the group whose operator is at off and whose ')' is c, in text ti, as node k
static int group(Prog *P, int k, int ti, size_t off, const char *c) {
  Text t = P->tx[ti];
  const char *s = t.s;
  int op = s[off];
  size_t a = off + 2, b = (size_t)(c - s), rest = b + 1;
  int rn = getnode(P, ti, rest), h = k;
  if (rn < 0 || (op == '+' && (h = newnode(P, N_SPLIT)) < 0))
    return -1;
  // the alternatives, split as glibc splits them: at a | of the group's own level, past brackets and inner groups
  int na = 0, t0 = P->ntg;
  size_t x = a;
  for (size_t q = a; q <= b; q++) {
    if (q == b || s[q] == '|') {
      Text n;
      memset(&n, 0, sizeof n);
      n.s = s + x;
      n.depth = t.depth + 1;
      if (op == '@' || op == '?') {
        n.kind = T_BUF;
        n.n = n.altlen = q - x;
        n.len = n.altlen + (t.len - rest);
        n.parent = ti;
        n.restoff = rest;
        n.lvl = t.lvl;
      } else {
        n.kind = T_ISO;
        n.n = n.len = q - x;
        n.lvl = t.lvl + 1;
        n.act = op == '!' ? A_SUB : A_LOOP;
        n.loop = h;
      }
      int nt = newtext(P, &n), sn = nt < 0 ? -1 : getnode(P, nt, 0);
      if (sn < 0 || target(P, sn) < 0)
        return -1;
      na++;
      x = q + 1;
      continue;
    }
    if (s[q] == '[') {
      q++;
      if (q < b && (s[q] == '!' || s[q] == '^'))
        q++;
      if (q < b && s[q] == ']')
        q++;
      while (q < b && s[q] != ']')
        q++;
    } else if (strchr("?*+@!", s[q]) && q + 1 < b && s[q + 1] == '(') {
      const char *e = grend(s + q + 1, s + b);
      if (e)
        q = (size_t)(e - s);
    }
  }
  P->nd[k].t0 = t0;
  P->nd[k].nt = na;
  if (op == '!') {
    P->nd[k].t = N_NEG;
    P->nd[k].next = rn;
    return 0;
  }
  P->nd[k].t = N_SPLIT;
  if (op == '+') {
    P->nd[h].t0 = P->ntg;
    for (int i = 0; i < na; i++)
      if (target(P, P->tg[t0 + i]) < 0)
        return -1;
    if (target(P, rn) < 0)
      return -1;
    P->nd[h].nt = na + 1;
  } else if (op != '@') {
    if (target(P, rn) < 0)
      return -1;
    P->nd[k].nt = na + 1;
  }
  return 0;
}
// compile the token at off of text ti into node k: 0, -1 an error, 1 the text must be copied first (a BUF whose
// token would read past the end of its alternative)
static int tok(Prog *P, int k, int ti, size_t off) {
  const Text *t = &P->tx[ti];
  const char *s = t->s, *p = s + off, *pe = s + t->n;
  int part = t->n < t->len, ext = P->m.fl & DSH_FNM_EXTMATCH;
  if (ext && strchr("?*+@!", *p)) {
    if (p + 1 == pe && part)
      return 1;
    if (p + 1 < pe && p[1] == '(') {
      const char *c = grend(p + 1, pe);
      if (!c && part)
        return 1;
      if (c)
        return group(P, k, ti, off, c);
    }
  }
  switch (*p) {
  case '?':
    return link(P, k, N_ANY, ti, off + 1);
  case '*':
    return star(P, k, ti, off);
  case '[': {
    int hit = 0;
    const char *e = brend(&P->m, p, pe, &hit);
    if ((!e || hit) && part)
      return 1;
    if (e) {
      P->nd[k].bp = p;
      P->nd[k].be = e;
      return link(P, k, N_BRK, ti, (size_t)(e + 1 - s));
    }
    break;
  }
  case '\\':
    if (!(P->m.fl & FNM_NOESCAPE)) {
      if (p + 1 == pe && part)
        return 1;
      // (a pattern that ends in a lone backslash matches nothing)
      if (p + 1 == pe)
        return 0;
      p++;
    }
    break;
  }
  int c = ch(&P->m, &p, pe);
  P->nd[k].c = c;
  return link(P, k, N_LIT, ti, (size_t)(p - s));
}
int pm_compile(Prog *P, const char *pat) {
  Text r;
  memset(&r, 0, sizeof r);
  r.s = pat;
  r.n = r.len = strlen(pat);
  r.kind = T_ROOT;
  r.act = A_ACCEPT;
  r.loop = -1;
  int ti = newtext(P, &r);
  if (ti < 0 || (P->start = getnode(P, ti, 0)) < 0)
    return -1;
  while (P->nwl) {
    Work w = P->wl[--P->nwl];
    int rc;
    while ((rc = tok(P, w.node, w.text, w.off)) == 1)
      if (mat(P, w.text) < 0)
        return -1;
    if (rc < 0)
      return -1;
  }
  return 0;
}
void pm_free(Prog *P) {
  for (int i = 0; i < P->ntx; i++) {
    free(P->tx[i].memo);
    free(P->tx[i].own);
  }
  free(P->tx);
  free(P->nd);
  free(P->tg);
  free(P->wl);
}

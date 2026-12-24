// SPDX-License-Identifier: MIT
// acct.c - memory accounts (acct.h). MIT
#include <stdlib.h>
#include <stdio.h>
#include <stdint.h>
#include "lua.h"
#include "acct.h"
// Default: 8 GiB
Acct acct_run = {0, 8LL << 30, NULL, "R.limits.memory"};
_Thread_local Acct *acct_hit;

int acct_charge(Acct *a, long long n) {
  for (Acct *b = a; b; b = b->up) {
    long long now = atomic_fetch_add(&b->used, n) + n;
    if (n > 0 && now > atomic_load(&b->lim)) {
      // this one and the ones below it give the charge back
      atomic_fetch_sub(&b->used, n);
      for (Acct *c = a; c != b; c = c->up)
        atomic_fetch_sub(&c->used, n);
      acct_hit = b;
      return 0;
    }
  }
  return 1;
}
void acct_force(Acct *a, long long n) {
  for (; a; a = a->up)
    atomic_fetch_add(&a->used, n);
}

const char *acct_msg(char *b, size_t n, const Acct *a) {
  long long lim = a ? atomic_load(&a->lim) : 0;
  char m[48];
  if (lim % (1 << 20))
    snprintf(m, sizeof m, "%lld bytes", lim);
  else
    snprintf(m, sizeof m, "%lld MiB", lim >> 20);
  if (a == &acct_run)
    snprintf(
        b, n,
        "out of memory: untrusted code or code under a policy has %s in all for its strands, commands and libraries "
        "(%s in the policy)",
        m, a->knob);
  else
    snprintf(b, n, "out of memory: the limit is %s (%s in the policy)", m, a && a->knob ? a->knob : "?");
  return b;
}

// ---- blocks with a header. A block is charged its size, its header and malloc's own (ACCT_OVH), what it costs
typedef struct {
  Acct *a;
  size_t n;
} Hdr;
_Static_assert(sizeof(Hdr) == 16, "a 16-byte header keeps blocks aligned as malloc's");
#define HOVH ((long long)(sizeof(Hdr) + ACCT_OVH))
void *acct_malloc(Acct *a, size_t n) {
  if (n > SIZE_MAX / 2)
    return NULL;
  if (a && !acct_charge(a, (long long)n + HOVH))
    return NULL;
  Hdr *h = malloc(sizeof(Hdr) + n);
  if (!h) {
    if (a)
      acct_charge(a, -((long long)n + HOVH));
    return NULL;
  }
  h->a = a;
  h->n = n;
  return h + 1;
}
void acct_free(void *p) {
  if (!p)
    return;
  Hdr *h = (Hdr *)p - 1;
  if (h->a)
    acct_charge(h->a, -((long long)h->n + HOVH));
  free(h);
}
void *acct_realloc(void *p, size_t n) {
  if (!p)
    return acct_malloc(NULL, n);
  if (n > SIZE_MAX / 2)
    return NULL;
  Hdr *h = (Hdr *)p - 1;
  Acct *a = h->a;
  long long d = (long long)n - (long long)h->n;
  if (a && d > 0 && !acct_charge(a, d))
    return NULL;
  Hdr *q = realloc(h, sizeof(Hdr) + n);
  // a shrink never fails: the block stays as it was, with its size and charge
  if (!q) {
    if (d > 0) {
      if (a)
        acct_charge(a, -d);
      return NULL;
    }
    return p;
  }
  if (a && d < 0)
    acct_charge(a, d);
  q->n = n;
  return q + 1;
}
size_t acct_size(void *p) {
  return p ? ((Hdr *)p - 1)->n : 0;
}

// ---- Lua states. total: what the state holds, its blocks and malloc's own for each (ACCT_OVH); when it falls to 0
// the state's last block (lua_close frees its main block last) is gone, and so is the AcctL
// d bytes more for the state: from the account, else from its cushion
static int lmore(AcctL *s, long long d) {
  if (s->force) {
    acct_force(s->a, d);
    return 1;
  }
  if (acct_charge(s->a, d))
    return 1;
  if (d > s->own)
    return 0;
  s->own -= d;
  return 1;
}
// d bytes less: into the cushion first, the rest back to the account
static void lless(AcctL *s, long long d) {
  long long k = s->keep - s->own;
  if (k > d)
    k = d;
  s->own += k;
  if (d > k)
    acct_charge(s->a, k - d);
}
int acct_lkeep(AcctL *s, long long n) {
  if (!s || !s->a)
    return 1;
  if (s->own)
    acct_charge(s->a, -s->own);
  s->keep = s->own = 0;
  if (n > 0 && !acct_charge(s->a, n))
    return 0;
  s->keep = s->own = n;
  return 1;
}
void acct_lshrink(AcctL *s, long long n) {
  if (!s || !s->a || s->keep <= n)
    return;
  s->keep = n;
  if (s->own > n) {
    acct_charge(s->a, n - s->own);
    s->own = n;
  }
}
void *acct_lalloc(void *ud, void *p, size_t o, size_t n) {
  AcctL *s = ud;
  size_t old = p ? o + ACCT_OVH : 0;
  Acct *a = s->a;
  if (!n) {
    free(p);
    s->total -= old;
    if (a && old)
      lless(s, (long long)old);
    if (old && !s->total) {
      acct_lkeep(s, 0);
      if (s->gone)
        *s->gone = 1;
      free(s);
    }
    return NULL;
  }
  n += ACCT_OVH;
  if (n > old && a && !lmore(s, (long long)(n - old)))
    return NULL;
  void *q = realloc(p, n - ACCT_OVH);
  if (!q) {
    if (n > old) {
      if (a)
        lless(s, (long long)(n - old));
      return NULL;
    }
    // Lua takes a shrink as done: the block stays, counted at its new size
    q = p;
  }
  if (n < old && a)
    lless(s, (long long)(old - n));
  s->total += n - old;
  return q;
}
lua_State *acct_newstate(Acct *a) {
  AcctL *s = malloc(sizeof *s);
  if (!s)
    return NULL;
  int gone = 0;
  s->a = a;
  s->total = 0;
  s->force = 0;
  s->gone = &gone;
  s->budget = s->keep = s->own = 0;
  lua_State *L = lua_newstate(acct_lalloc, s);
  if (!L) {
    if (!gone)
      free(s);
    return NULL;
  }
  s->gone = NULL;
  return L;
}
AcctL *acct_lof(lua_State *L) {
  void *ud;
  if (lua_getallocf(L, &ud) == acct_lalloc)
    return ud;
  return NULL;
}
int acct_lattach(AcctL *s, Acct *a, int force) {
  if (!s || !a)
    return 1;
  if (force)
    acct_force(a, (long long)s->total);
  else if (!acct_charge(a, (long long)s->total))
    return 0;
  s->a = a;
  s->force = force;
  return 1;
}
void acct_ldetach(AcctL *s) {
  if (!s || !s->a)
    return;
  acct_lkeep(s, 0);
  acct_charge(s->a, -(long long)s->total);
  s->a = NULL;
  s->force = 0;
}

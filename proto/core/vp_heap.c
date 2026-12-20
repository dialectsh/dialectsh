// SPDX-License-Identifier: MIT
// vp_heap.c - the heap of the bundled C applets (vp_malloc, vp_free, vp_calloc, vp_realloc, vp_strdup), tracked per
// strand and charged to its memory account (acct.h), the start-up allowance of a utility (vp_startdone), and the run
// account a strand charges from when it is restricted (vp_runacct, vp_arenasfit). A move out of core/vp.c. MIT
#include <errno.h>
#include <malloc.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include "acct.h"
#include "vp_int.h"
#include "vp_strand.h"
// ---------- heap tracked per virtual process, charged to its account: a utility over it ends with a message (toybox
// and awk use what malloc gives without a check), so it never sees NULL for the account
int vp_errstat(const char *n) {
  return !strcmp(n, "sort") || !strcmp(n, "awk") || strstr(n, "grep") ? 2 : !strcmp(n, "sed") ? 4 : 1;
}
static void *overmem(Vp *v) {
  if (v->kind == K_APPLET && v->argv && v->argv[0]) {
    char m[320];
    fprintf(vp_stderr(), "%s: %s\n", v->argv[0], acct_msg(m, sizeof m, acct_hit));
    vp_exit(vp_errstat(v->argv[0]));
  }
  errno = ENOMEM;
  return 0;
}
// malloc itself failed (the address space is full): a utility ends with a message, as a program whose malloc fails
// does; callers such as vp_getdelim need not check (seq 40000 | sort under ulimit -v 300000 wrote through NULL)
static void *nomalloc(Vp *v) {
  if (v && v->kind == K_APPLET && !v->closing && v->argv && v->argv[0]) {
    dprintf(2, "%s: not enough memory\n", v->argv[0]);
    vp_exit(vp_errstat(v->argv[0]));
  }
  errno = ENOMEM;
  return 0;
}
// a block is charged its size, its header and malloc's own (ACCT_OVH)
#define BOVH ((long long)(sizeof(Blk) + ACCT_OVH))
// n bytes for v's heap in account a: first from what its launch charged ahead for its start (prepaid), the rest
// charged now. *pre: what came from the allowance (it goes back there if the block is not made)
static int vcharge(Vp *v, Acct *a, long long n, long long *pre) {
  *pre = 0;
  if (v->prepaid > 0 && a == v->acct) {
    *pre = n < v->prepaid ? n : v->prepaid;
    v->prepaid -= *pre;
  }
  if (n > *pre && !acct_charge(a, n - *pre)) {
    v->prepaid += *pre;
    *pre = 0;
    return 0;
  }
  return 1;
}
static void vrefund(Vp *v, Acct *a, long long n, long long pre) {
  v->prepaid += pre;
  if (n > pre)
    acct_charge(a, -(n - pre));
}
// the start-up allowance goes once the utility has started (toybox: after its own set-up, vp_startdone), or with it
void vp_startdone(void) {
  Vp *v = vp_cur;
  if (!v || v->prepaid <= 0)
    return;
  if (v->acct)
    acct_charge(v->acct, -v->prepaid);
  v->prepaid = 0;
}
void vp_prepdrop(Vp *v) {
  if (v->prepaid > 0 && v->acct)
    acct_charge(v->acct, -v->prepaid);
  v->prepaid = 0;
}
void *vp_malloc(size_t n) {
  if (n > PTRDIFF_MAX - sizeof(Blk)) {
    errno = ENOMEM;
    return 0;
  }
  Vp *v = vp_cur;
  Acct *a = v->acct;
  long long pre = 0;
  if (a && !vcharge(v, a, (long long)n + BOVH, &pre))
    return overmem(v);
  Blk *b = malloc(sizeof *b + n);
  if (!b) {
    if (a)
      vrefund(v, a, (long long)n + BOVH, pre);
    return nomalloc(v);
  }
  b->a = a;
  b->sz = n;
  Blk *h = &v->heap;
  b->n = h->n;
  b->p = h;
  if (h->n)
    h->n->p = b;
  h->n = b;
  return b + 1;
}
void vp_free(void *p) {
  if (!p)
    return;
  Blk *b = (Blk *)p - 1;
  b->p->n = b->n;
  if (b->n)
    b->n->p = b->p;
  if (b->a)
    acct_charge(b->a, -((long long)b->sz + BOVH));
  free(b);
}
void *vp_calloc(size_t a, size_t b) {
  if (b && a > SIZE_MAX / b)
    return 0;
  size_t n = a * b;
  void *p = vp_malloc(n);
  if (p)
    memset(p, 0, n);
  return p;
}
void *vp_realloc(void *p, size_t n) {
  if (!p)
    return vp_malloc(n);
  if (n > PTRDIFF_MAX - sizeof(Blk)) {
    errno = ENOMEM;
    return 0;
  }
  Blk *b = (Blk *)p - 1;
  Acct *a = b->a;
  long long d = (long long)n - (long long)b->sz, pre = 0;
  if (a && d > 0 && !vcharge(vp_cur, a, d, &pre))
    return overmem(vp_cur);
  Blk *pp = b->p, *nn = b->n;
  Blk *c = realloc(b, sizeof *b + n);
  if (!c) {
    if (a && d > 0)
      vrefund(vp_cur, a, d, pre);
    if (d <= 0)
      return p;
    return nomalloc(vp_cur);
  }
  if (a && d < 0)
    acct_charge(a, d);
  c->sz = n;
  pp->n = c;
  if (nn)
    nn->p = c;
  return c + 1;
}
char *vp_strdup(const char *s) {
  size_t n = strlen(s) + 1;
  char *p = vp_malloc(n);
  if (p)
    memcpy(p, s, n);
  return p;
}
void vp_heapdrop(Vp *v) {
  Blk *b = v->heap.n;
  while (b) {
    Blk *n = b->n;
    if (b->a)
      acct_charge(b->a, -((long long)b->sz + BOVH));
    free(b);
    b = n;
  }
  v->heap.n = 0;
}
Acct *vp_acct(void) {
  return vp_cur ? vp_cur->acct : 0;
}
// v charges the run account from now on (untrusted, or under a policy). glibc gives each new thread an arena of its
// own, up to 8 per core: what a strand freed stays there, so the process can grow far past the account
// (870 MB at a 512 MiB limit). Restricted, the process has at most 8
// Under an address-space limit (ulimit -v) each arena's 64 MiB reservation counts: four strands of a pipeline took
// 256 MB, and seq 40000 | sort died at 300 MB. One arena for each 256 MiB of the limit, 1 to 8 (from
// 2 GiB on as many as before: fewer there lets more strands start and their Lua states run out of memory instead)
#ifdef M_ARENA_MAX
static int arenacap = 8;
#endif
void vp_arenasfit(void) {
#ifdef M_ARENA_MAX
  struct rlimit r;
  if (!getrlimit(RLIMIT_AS, &r) && r.rlim_cur != RLIM_INFINITY) {
    rlim_t n = r.rlim_cur / ((rlim_t)256 << 20);
    arenacap = n < 1 ? 1 : n > 8 ? 8 : (int)n;
    mallopt(M_ARENA_MAX, arenacap);
  }
#endif
}
void vp_runacct(Vp *v) {
  v->acct = &acct_run;
#ifdef M_ARENA_MAX
  static atomic_int once;
  if (!atomic_exchange(&once, 1))
    mallopt(M_ARENA_MAX, arenacap);
#endif
}

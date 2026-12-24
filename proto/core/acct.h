// SPDX-License-Identifier: MIT
// acct.h - memory accounts: what untrusted code, or code under a policy, may hold besides the main Lua state. MIT
// An account has a limit and a count of the bytes charged to it; a charge past the limit is refused. One account,
// the run account (R.limits.memory, spec/16 §1), is charged for every strand's Lua state, the utilities' heap (vp_malloc: toybox, awk), and the C libraries' memory (PCRE2, zstd,
// zlib, SQLite). An account may have a parent (up) that is charged too: SQLite's own account (R.limits.sqlmemory)
// lies inside the run account. Trusted code has none: nothing is charged, and the cost is a test for NULL.
// Threads: counts are atomic, and a block remembers the account it was charged to, so a free on any thread credits
// the right one. Frees, and reallocs that shrink, never fail.
#ifndef ACCT_H
#define ACCT_H
#include <stddef.h>
#include <stdatomic.h>
typedef struct Acct { _Atomic long long used, lim; struct Acct *up; const char *knob; } Acct;
// the run account of this process (default 8 GiB, R.limits.memory); vp_acct(): the current strand's (NULL: trusted)
extern Acct acct_run;
Acct *vp_acct(void);
// the account that refused the last charge on this thread (NULL: none since it was cleared). Callers clear it
// before a call whose failure they explain
extern _Thread_local Acct *acct_hit;
// charge n bytes (n < 0 credits): 0 when a limit (the account's or a parent's) would be passed, and nothing is charged
int acct_charge(Acct *a, long long n);
// charge without a limit (policy hooks, a state taken on, what an error needs to be raised)
void acct_force(Acct *a, long long n);
// what malloc itself takes for a block, charged with each (a small block costs that much more than it holds)
#define ACCT_OVH 16
// "out of memory: …": the limit and the policy knob of account a, in b (n bytes); returns b
const char *acct_msg(char *b, size_t n, const Acct *a);
// blocks with a 16-byte header (the account and the size): malloc's alignment is kept. a may be NULL (not charged)
void *acct_malloc(Acct *a, size_t n);
void *acct_realloc(void *p, size_t n);          // keeps the block's account; a shrink never fails
void acct_free(void *p);
size_t acct_size(void *p);
// Lua states whose allocator charges an account. A state's account is set while a strand uses it (acct_lattach:
// all the state holds is charged then, and credited by acct_ldetach), or fixed when it is made (acct_newstate(a))
struct lua_State;
// budget: what the state's budget tokens hold (vp.membudget, core/vp.c), charged apart from the state itself
// keep, own: the cushion of a pipeline stage (acct_lkeep) and what is left of it now
typedef struct AcctL { Acct *a; size_t total; int force; int *gone; long long budget, keep, own; } AcctL;
void *acct_lalloc(void *ud, void *p, size_t o, size_t n);
struct lua_State *acct_newstate(Acct *a);
// the state's AcctL (NULL: not made by acct_newstate)
AcctL *acct_lof(struct lua_State *L);
// take the state on for account a: 0 when the account cannot hold it (force: charged all the same)
int acct_lattach(AcctL *s, Acct *a, int force);
void acct_ldetach(AcctL *s);
// charge n bytes ahead for what the state will still allocate, in place of the cushion it has (0: give that back):
// drawn on when the account refuses the state, and filled up again first with what it frees. So a state that has
// started can always hold n bytes more than what it has left after a collection, whatever other strands take
// meanwhile. 0: refused (the cushion it had is gone)
int acct_lkeep(AcctL *s, long long n);
// no more than n bytes of the cushion stay; the rest goes back
void acct_lshrink(AcctL *s, long long n);
// what a pipeline stage keeps of it from the start of its command to its own end: to wait, take the command's status and
// say how it ended. Without it, a command that had done its work could end as a failed one because others held all
// memory at that moment. (1 KiB was enough in every run of t/membudget.sh's edge-end, as what the stage frees fills it
// again. Never more than the stage was charged for its launch: APPLET_START)
#define STAGE_END (8LL << 10)
// from here to acct_ldetach what the state takes is charged but never refused
static inline void acct_lforce(AcctL *s) {
  if (s && s->a)
    s->force = 1;
}
// a budget token (vp.membudget, core/vp.c) holding n bytes pushed on L: 1, or 0 when refused (a token holding nothing
// is pushed, acct_hit names the account). Charged only in a state no account holds; it may collect garbage in L
int vp_membudget(struct lua_State *L, long long n);
#endif

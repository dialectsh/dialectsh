// SPDX-License-Identifier: MIT
// vp_strand.h - the record of a strand, an applet thread or a process that core/vp.c started (struct Vp), for
// core/vp.c and the files split out of it that read a strand's fields (core/vp_stdio.c, core/vp_heap.c,
// core/vp_own.c). Private to them: the bundled C applets see only the opaque Vp of vp.h. Moved out of core/vp.c. MIT
#ifndef VP_STRAND_H
#define VP_STRAND_H
#include <pthread.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <termios.h>
#include <sys/resource.h>
#include "lua.h"
#include "vp.h"
#include "acct.h"
enum { K_STRAND, K_APPLET, K_PROC }; // K_PROC: an external process; id = pid once it runs (ready)
typedef struct Blk {
  struct Blk *n, *p;
  Acct *a;
  size_t sz;
} Blk; // a: the account it is charged to (acct.h)
struct Vp {
  struct rlimit rl[RLIM_NLIMITS];
  unsigned rlset; // ulimit: limits for the processes this strand starts (rlset: which); the shell's own stay
  int id, kind, status, done, reaped;
  long maxrss; // K_PROC: peak resident size in KiB from wait4, protected by mu
  pid_t tid;
  pthread_t th;
  _Atomic unsigned long long pend; // pending signals, one bit each (64 is bit 0): a second one never replaces the first
  atomic_int live;                 // thread still targetable
  Vp *next;
  lua_State *L;
  char **env;
  FILE *f[3];
  int sigd;  /* died from this signal (a status of 128+n alone may be a plain exit) */
  int rderr; // rderr: errno of a failed read of standard input, see vmain
  // wrerr: errno of the first failed write to standard output by a utility in Lua; wrtold: something went to standard
  // error after it (vp.outfail)
  int wrerr, wrtold;
  Blk heap;
  jmp_buf jb;
  AppletFn fn;
  int argc;
  char **argv, **jav;
  int *internal, nint, cint;
  FILE **files;
  int nfiles;
  char **env0, **envx;
  int closing, parent, bg, waiters, gone, core, pg;
  int pipew; /* writing to a command it started (popen "w"): a closed reader is EPIPE there, not SIGPIPE */
  _Atomic unsigned long long trapmask, ignmask;
  unsigned long long told; /* mu: signals passed to it */
  int untrusted;           /* runs untrusted code (--untrusted, or a policy); inherited, never taken back */
  int jctl;                /* a strand: its terminal, +1. A process: in a group of its own */
  int again;               /* keep what was passed: it is tried another way */
  int kept[2];             /* the runtime's own two, KEPT_*: their numbers in this strand's table (-1: none; vp_keptmove) */
  int rfd;                 /* a strand as a process: the file of its result, on both sides (core/vp_result.c) */
  char isstrand;           /* a process: a strand of ours, which ends what it started when a signal ends it */
  int stopped, stopsig;
  lua_Integer stopseq;
  struct termios *tio; /* modes it stopped with */
  char *code;
  size_t codelen;
  lua_State *PL;
  int pidx, aidx;
  lua_State *rs;
  int counted;  /* among the live strands (the session's count, vc) */
  char nocount; /* a utility process's one utility: the process's slot (a job's, or none for a command) stands for it */
  // own: what must be released when the strand ends
  struct Own *own;
  // err: why it could not start; scope: what this belongs to; newscope: what its next children belong to
  int err, orphan, daemon, mask, scope, newscope;
  // wce: group signals held until the foreground children are done (mask)
  unsigned long long wce, wcehit;
  int nohold; // a group's INT is not held for foreground children (vp.nohold)
  unsigned long long coproc; // hidden pipe ends (R.hifd, up to 63) available to command substitutions
  int *drop;
  int ndrop;
  int ready;
  unsigned long long ino;
  unsigned sigseen; /* mu, a process: swin when it was ready (the handler had run for every signal that came before it
                       existed) */
  char nm[64];      /* an applet's command line, cut short: what ps shows for it (mu) */
  int hold;  /* mu: started, but waits for go() before it runs: the launcher first puts its own descriptor table back */
  int vs;    /* its entry in the session's strand table, plus one (0: none) */
  int image; /* mu: the utility this strand runs as its last command, as exec would: ps shows them as one */
  int inwait;             /* mu: inside vp.waitset's ppoll: a child that ends pokes it */
  unsigned long long gen; /* set once, under mu: tells a record from a later one with the same id (a pid used again) */
  Acct *acct; /* the memory account it charges (acct.h): untrusted or under a policy, else none. Inherited, as untrusted
                 is */
  int memhit; /* it did not start: its account could not hold its state */
  char emsg[200]; /* it did not start: why, when that is no errno (its set-up failed: lib/rt/strands.lua's __strand) */
  int rsv;    /* a pipeline stage: it holds one more strand slot (in the count while it is counted), for its command */
  int helper; /* bg "thread": a background helper of the shell itself (the prompt's file system workers), no job: it
                 stays a thread and its result comes back */
  int ccell;
  unsigned ctok; /* a process strand: its own cell in the session's count (index+1) and the cell's token */
  /* a pipeline stage: its command's environment copy, charged to its account ahead (vp.strand's reserve) */
  long long rsvch;
  long long envch;   /* an applet: what its environment copy is charged to its account */
  long long prepaid; /* an applet: what is left of its start-up allowance (APPLET_START), charged with its launch */
};
// the heap of a strand (core/vp_heap.c): vp_prepdrop gives back what is left of v's start-up allowance, vp_heapdrop
// frees what its utility left on the heap; vp_runacct makes v charge the run account, vp_arenasfit fits malloc's
// arenas to an address-space limit
void vp_prepdrop(Vp *v), vp_heapdrop(Vp *v), vp_runacct(Vp *v);
void vp_arenasfit(void);
// release what strand v owns, newest first (core/vp_own.c)
void vp_ownrelease(Vp *v);
// what a utility allocates for its start before it can fail cleanly: toybox's set-up (toy_init: its option tables,
// the argument list, the stdout buffer, the locale). Measured over 70 utilities under a policy, threads and
// processes: at most 9.6 KiB (ls -la) besides the argument list; 16 KiB, and two pointers per argument. Its launch
// charges it ahead with its environment copy (a stage's reservation holds it for its command, no arguments), so an
// account without room refuses the launch (status 126) instead of a utility that starts and then dies for want of
// memory (t/policy.sh memory-strand-sweep); what is left goes back once it has started (vp_startdone, core/vp_heap.c)
#define APPLET_START(argc) ((16LL << 10) + ((long long)(argc) + 1) * 2 * (long long)sizeof(char *))
// ev with the limits v set, and that entry alone (core/vp_env.c, described in vp_int.h)
char **vp_rladd(char **ev, const Vp *v);
char *vp_rlentry(const Vp *v);
#endif

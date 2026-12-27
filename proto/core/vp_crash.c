// SPDX-License-Identifier: MIT
// vp_crash.c - the last words of a crash (spec/01 "Crashes"). Builtins, utilities and the shell share one process, so
// a fault in any of them (SIGSEGV, SIGBUS, SIGFPE, SIGILL, or an abort) ends the whole session. Before it does, one
// line on standard error names what was running: dialectsh: crash (SIGSEGV) in applet 'sort' (strand 12); please
// report this bug. Then the signal's default action runs as before: the same exit status and the same core dump.
// The handler runs on a stack of its own (sigaltstack, one per strand thread), so a stack overflow is named too. It
// reads only this thread's slot (crash_tag, set by vp_crashtag around each builtin and utility) and its strand's id,
// and writes with write(2): nothing that takes a lock. The same signal sent by kill(2) is no crash: it gets the
// disposition the script gave it (trap, ignore, default), which l_realtrap in core/vp.c records here. MIT
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/mman.h>
#include "vp_int.h"
#define ALTSZ (64 << 10) // above every signal frame (AVX-512, AMX), reserved lazily: no memory until a crash uses it
static const int crash_sigs[] = {SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGABRT};
// what this thread runs: 'b' a builtin, 'u' a utility in Lua, 'a' an applet; 0 none (the strand's own code)
static _Thread_local struct {
  char kind;
  char name[47];
} crash_tag;
// the script's disposition for each signal of crash_sigs as kill(2) sends it: 0 default, 'i' ignored, 'h' its trap
// handler (crash_trap, core/vp.c's onreal). Written by the main strand, read by the handler
static _Atomic char crash_disp[65];
static void (*_Atomic crash_trap)(int, siginfo_t *, void *);
static struct sigaction crash_old[65]; // what each signal had before vp_crashinit: written there, once
int vp_crashtrapped(int s) {
  return atomic_load(&crash_disp[s]) == 'h';
}
int vp_crashsig(int s) {
  for (unsigned i = 0; i < sizeof crash_sigs / sizeof *crash_sigs; i++)
    if (crash_sigs[i] == s)
      return 1;
  return 0;
}
void vp_crashtag(char kind, const char *name) {
  crash_tag.kind = 0;
  if (!kind || !name)
    return;
  size_t n = strlen(name);
  if (n > sizeof crash_tag.name - 1)
    n = sizeof crash_tag.name - 1;
  memcpy(crash_tag.name, name, n);
  crash_tag.name[n] = 0;
  atomic_signal_fence(memory_order_seq_cst); // the handler runs on this thread: the name is whole before the kind
  crash_tag.kind = kind;
}
// vp.crashtag(name[, kind]): the builtin ("b", the default) or Lua utility ("u") this strand now runs; nil: none
int vpl_crashtag(lua_State *L) {
  const char *n = lua_tostring(L, 1), *k = luaL_optstring(L, 2, "b");
  vp_crashtag(n ? *k : 0, n);
  return 0;
}
static size_t put(char *b, size_t o, const char *s) {
  while (*s && o < 255)
    b[o++] = *s++;
  return o;
}
static size_t putnum(char *b, size_t o, long n) {
  char d[24];
  int k = 0;
  if (n < 0) {
    b[o++] = '-';
    n = -n;
  }
  do
    d[k++] = (char)('0' + n % 10);
  while ((n /= 10) && k < 23);
  while (k && o < 255)
    b[o++] = d[--k];
  return o;
}
static const char *signame(int s) {
  return s == SIGSEGV ? "SIGSEGV" : s == SIGBUS ? "SIGBUS" : s == SIGFPE ? "SIGFPE" : s == SIGILL ? "SIGILL" : "SIGABRT";
}
static void crash_say(int s) {
  char b[256];
  size_t o = put(b, 0, "dialectsh: crash (");
  o = put(b, o, signame(s));
  o = put(b, o, ") in ");
  int id = vp_crashwho();
  char k = crash_tag.kind;
  if (k) {
    o = put(b, o, k == 'a' ? "applet '" : k == 'u' ? "utility '" : "builtin '");
    o = put(b, o, crash_tag.name);
    o = put(b, o, "' (");
  }
  if (id > 0) {
    o = put(b, o, "strand ");
    o = putnum(b, o, id);
  } else
    o = put(b, o, id == 0 ? "the main strand" : "a helper thread");
  o = put(b, o, k ? "); please report this bug\n" : "; please report this bug\n");
  ssize_t w = write(2, b, o);
  (void)w;
}
// the crash goes on as without us: to the handler that was there before ours (a sanitizer's, which reports the fault
// itself), else the default action. A fault the kernel raised comes again when the handler returns, with its own
// details; anything else is raised again, pending until the handler returns
static void crash_die(int s, int fault) {
  struct sigaction d = crash_old[s];
  int chain = (d.sa_flags & SA_SIGINFO) ? d.sa_sigaction != 0 : d.sa_handler != SIG_DFL && d.sa_handler != SIG_IGN;
  if (!chain) {
    memset(&d, 0, sizeof d);
    d.sa_handler = SIG_DFL;
  }
  sigaction(s, &d, 0);
  if (!(chain && fault))
    raise(s);
}
// a fault the kernel raised (si_code > 0), or this process's own abort or raise (SI_TKILL from itself), is a crash;
// anything else is the signal as sent, with the script's disposition
static void oncrash(int s, siginfo_t *si, void *uc) {
  int e = errno;
  int own = si->si_code > 0 || (si->si_code == SI_TKILL && si->si_pid == getpid());
  if (!own) {
    char d = atomic_load(&crash_disp[s]);
    void (*h)(int, siginfo_t *, void *) = atomic_load(&crash_trap);
    if (d == 'i' || (d == 'h' && h)) {
      if (d == 'h')
        h(s, si, uc);
      errno = e;
      return;
    }
    crash_die(s, 0);
    return;
  }
  crash_say(s);
  crash_die(s, si->si_code > 0);
}
// the script set signal s, one of crash_sigs, to m ('i' ignore, 'd' default, else its trap, handled by h): the
// process keeps oncrash, which applies it to the signal as sent
void vp_crashtrap(int s, char m, void (*h)(int, siginfo_t *, void *)) {
  if (s <= 0 || s > 64)
    return;
  if (m == 'h')
    atomic_store(&crash_trap, h);
  atomic_store(&crash_disp[s], m == 'i' ? 'i' : m == 'd' ? 0 : 'h');
}
// the guard page below a handler's stack: a handler that needs more than ALTSZ (a sanitizer's, chained to on our
// stack) faults there instead of writing into the mapping below, which can be a table shared with other processes
static size_t altguard(void) {
  long g = sysconf(_SC_PAGESIZE);
  return g > 0 ? (size_t)g : 4096;
}
// a stack for the handler on this thread; the previous one goes to *old, for vp_crashstk_off. 0: none (no memory)
void *vp_crashstk_on(stack_t *old) {
  size_t g = altguard();
  char *p = mmap(0, g + ALTSZ, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
  if (p == MAP_FAILED)
    return 0;
  stack_t ss = {.ss_sp = p + g, .ss_size = ALTSZ, .ss_flags = 0};
  if (mprotect(p, g, PROT_NONE) || sigaltstack(&ss, old)) {
    munmap(p, g + ALTSZ);
    return 0;
  }
  return p;
}
void vp_crashstk_off(void *p, const stack_t *old) {
  if (!p)
    return;
  stack_t ss = *old;
  ss.ss_flags &= SS_DISABLE; // (never SS_ONSTACK here: the handler is not running)
  sigaltstack(&ss, 0);
  munmap(p, altguard() + ALTSZ);
}
#if DSH_TESTAPPLETS
// vp.xcrash([mode]): crash this thread on purpose, inside whatever builtin runs it (t/crash.sh); test builds only.
// "altguard": write the byte below this thread's signal stack, where a handler that outgrew it would write next
int vpl_xcrash(lua_State *L) {
  const char *m = luaL_optstring(L, 1, "segv");
  if (!strcmp(m, "abort"))
    abort();
  stack_t ss;
  if (!strcmp(m, "altguard") && !sigaltstack(0, &ss) && !(ss.ss_flags & SS_DISABLE)) {
    ((volatile char *)ss.ss_sp)[-1] = 1;
    return 0;
  }
  *(volatile int *)(intptr_t)lua_gettop(L) = 1;
  return 0;
}
#endif
// at start, on the main thread: its stack (kept for good) and the handlers. A signal the shell was started with
// ignored stays ignored as sent (bash leaves it so); a fault still ends the process, as the kernel would
void vp_crashinit(void) {
  stack_t old;
  (void)vp_crashstk_on(&old);
  for (unsigned i = 0; i < sizeof crash_sigs / sizeof *crash_sigs; i++) {
    int s = crash_sigs[i];
    struct sigaction *q = &crash_old[s], a;
    if (sigaction(s, 0, q))
      continue;
    if (!(q->sa_flags & SA_SIGINFO) && q->sa_handler == SIG_IGN)
      atomic_store(&crash_disp[s], 'i');
    memset(&a, 0, sizeof a);
    a.sa_sigaction = oncrash;
    a.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigfillset(&a.sa_mask);
    sigaction(s, &a, 0);
  }
}

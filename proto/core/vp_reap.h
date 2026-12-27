// SPDX-License-Identifier: MIT
// vp_reap.h - part of core/vp.c (included there, before the reaper): what the reaper takes from the records' processes.
// The end of a child is taken only after the signals that came before it are posted (vp_settle.h). kill(-PGID) signals
// every member of a group before the end of any of them can be seen (the kernel holds its task list meanwhile), so a
// shell whose group is signalled ends, as in bash, and does not go on with the command after the child that died. So the
// end is seen first, then the signals settle, then it is taken: a settling before the end was seen says nothing, and an
// end that came where a stop was announced, or while another child's was dealt with, is no exception. The reaper does
// not stand still meanwhile: every child has its own state, and the others are looked at in every round

// mu held: a stop or a continue of v's process is taken (1), its end is only seen (v->ended). -> something taken
static int childnews(Vp *v) {
  const int moves = WSTOPPED | WCONTINUED;
  siginfo_t si = {0};
  if (waitid(P_PID, v->id, &si, WEXITED | moves | WNOHANG | WNOWAIT) || !si.si_pid)
    return 0;
  if (si.si_code == CLD_EXITED || si.si_code == CLD_KILLED || si.si_code == CLD_DUMPED) {
    v->ended = nsnow();
    v->endsig = si.si_code != CLD_EXITED && si.si_status < 32 ? si.si_status : 0;
    return 0;
  }
  si = (siginfo_t){0};
  if (waitid(P_PID, v->id, &si, moves | WNOHANG) || !si.si_pid)
    return 0; // it has ended since: seen in the next round
  if (si.si_code == CLD_CONTINUED)
    v->stopped = 0; // a job in its own group: stopped and continued, by whoever sent it
  else if (v->jctl && !recipetty(v, si.si_status)) {
    v->stopped = 1;
    v->stopsig = si.si_status;
    v->stopseq = ++stopseq;
  }
  return 1;
}
// mu held: the end seen is taken
static void childend(Vp *v) {
  int st;
  if (vp_waitusage(v->id, &st, &v->maxrss) <= 0)
    return;
  if (v->jctl && v->scope)
    recipeadopt(v);
  v->status = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
  v->sigd = WIFEXITED(st) ? 0 : WTERMSIG(st);
  v->core = WIFSIGNALED(st) && WCOREDUMP(st);
  setdone(v);
  wcedone(v);
  if (v->counted || v->ccell)
    uncount(v); // a process strand holds its slots until it is reaped
  if (v->orphan && !v->waiters)
    reap_locked(v);
}
// signals that did not come through within the short (0) and the long limit (1): not waited for again until seen gone
static unsigned long long late[2];
// mu held: does strand p, or one above it, owe something at its end? Only a shell's strand that has set no trap is known
// not to, a utility, and one that is still being set up (not ready): nothing of it has run. One that does has the end of
// its child at once: what it owes (a trap on EXIT) has little time before the process is gone, and the command after it
// runs then, the smaller harm
static int owesitself(const Vp *p) {
  return p->kind == K_STRAND && p->ready && p->plain <= 0 && !p->done;
}
static int owing(const Vp *p) {
  for (; p && p != mainvp; p = find(p->parent))
    if (owesitself(p))
      return 1;
  return 0;
}
static int owes(const Vp *v) { return owing(find(v->parent)); }
// ... and it has little time: the shell goes on when it traps the signal that ended v, or ignores it, and then the strand is
// to hear of that signal before it sees the end of v, which may be its last command
static int hurried(const Vp *v) {
  return owes(v) && !(v->endsig && (atomic_load(&mainvp->trapmask) | atomic_load(&mainvp->ignmask)) & BIT(v->endsig));
}
// may the signal that ended v have been sent to our whole group, and be on its way to us? KILL would have ended us, and
// PIPE is a writer's own
static int maybeours(const Vp *v) { return v->endsig && v->endsig != SIGKILL && v->endsig != SIGPIPE; }
// mu held: is it too early to take the end of v? c: the signals not counted yet, looked at after the end was seen. A
// child that a signal ended waits long for that one signal: it may be on its way to us as well. For the others, and
// after any other end, the short limit does. Counted signals are waited for until posted, those of that moment only
// cpu: maincpu() before and after that look
static int early(Vp *v, unsigned long long c, unsigned counted, const long long cpu[2]) {
  if (hurried(v))
    return 0;
  long long age = nsnow() - v->ended;
  if (!v->settled) {
    if (c & BIT(v->endsig))
      v->clean = 0;
    else if (c & MAINRUNS && maybeours(v) && v->parent != mainvp->id && age < SETTLE_SHORT) {
      if (!v->clean)
        v->clean = cpu[1];
      if (cpu[0] - v->clean < SETTLE_GAP)
        return 1;
    }
    c &= ~MAINRUNS;
    unsigned long long own = v->endsig ? c & BIT(v->endsig) & ~late[1] : 0, any = c & ~late[0];
    if (own && age < SETTLE_LONG)
      return 1;
    late[1] |= own;
    if (any && age < SETTLE_SHORT)
      return 1;
    late[0] |= any;
    v->settled = 1;
    v->need = counted;
  }
  if (!posted(v->need)) {
    if (age < (v->endsig ? SETTLE_LONG : SETTLE_SHORT))
      return 1;
    if (v->endsig)
      atomic_store(&swlate, 1);
  }
  return 0;
}
// mu held, and the end of v is taken next: a signal that ended v, a strand's child, and was sent to the main strand as
// well, which ends of it, was the group's. (A child of the main strand proves nothing: a script's server, killed with its
// shell by pid.) In bash the strands are processes of that group; so those that were there when it came have it now,
// before one of them sees the end of v, or of what it reads, and goes on with the next command: all have it before the
// first is woken. Left alone are one that has been ended already (make's recipe, by make), and one with a strand below it
// that owes something: that one would have the signal from its end, in the middle of its trap. The processes that ran
// then are the kernel's business: one of the group has had the signal, and one that left it is to have none, so they get
// none from a strand that ends either
static void endgroup(const Vp *v) {
  unsigned long long s = v->endsig ? BIT(v->endsig) & atomic_load(&dying) & v->had : 0;
  int n = 0;
  if (!s || v->parent == mainvp->id || owes(v))
    return;
  for (Vp *w = all; w; w = w->next)
    w->spared = 0;
  for (Vp *w = all; w; w = w->next)
    for (Vp *p = owesitself(w) ? find(w->parent) : 0; p && !p->spared; p = find(p->parent))
      p->spared = 1;
  for (Vp *w = all; w; w = w->next)
    if (w->kind == K_PROC)
      w->told |= w->past & s;
    else if (w->had & s && !w->done && !(atomic_load(&w->ignmask) & s) && !w->spared && !isended(w) && !owing(w)) {
      w->told |= s;
      vp_post(w, v->endsig);
      n++;
    }
  for (Vp *w = all; n && w; w = w->next)
    if (w->kind != K_PROC && w->had & s & w->told)
      poke(w);
}
// mu held, but not while the signals are looked at or waited for: the records may change then, and are gone through anew.
// -> something taken, or waited for
static int childrennews(void) {
  int took = 0, ends = 0, held = 0;
  unsigned long long m = 0;
  for (Vp *v = all; v; v = v->next)
    if (v->kind == K_PROC && !v->done && v->ready) {
      if (!v->ended)
        took |= childnews(v);
      if (!v->ended)
        continue;
      ends = 1;
      if (maybeours(v) && v->parent != mainvp->id && !hurried(v)) // (the main strand itself does not run while a handler does)
        m |= BIT(v->endsig);
    }
  if (!ends)
    return took;
  pthread_mutex_unlock(&mu);
  long long cpu[2] = {m ? maincpu() : 0};
  unsigned long long c = coming(m | late[0] | late[1]);
  cpu[1] = c & MAINRUNS ? maincpu() : 0;
  unsigned counted = atomic_load(&swin);
  pthread_mutex_lock(&mu);
  late[0] &= c;
  late[1] &= c;
  long long young = SETTLE_LONG;
  for (Vp *v = all, *n; v; v = n) {
    n = v->next;
    if (!v->ended || v->done)
      continue;
    if (early(v, c, counted, cpu)) {
      long long age = nsnow() - v->ended;
      held = 1;
      young = age < young ? age : young;
    } else {
      endgroup(v);
      childend(v);
    }
  }
  if (held) // (a quarter of the time gone by, 5 ms at most: other children wait no longer than that)
    condwaitns(young < 200000 ? 50000 : young > 20000000 ? 5000000 : young / 4);
  return 1;
}

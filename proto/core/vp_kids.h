// SPDX-License-Identifier: MIT
// vp_kids.h - part of core/vp.c (included there, after cancel): signals to the children of the calling strand
// Ctrl-C at a prompt: tell the strands and utilities this strand waits for; background ones keep running
static int l_cancelkids(lua_State *L) {
  int sig = ckint(L, 1);
  pthread_mutex_lock(&mu);
  for (Vp *w = all; w; w = w->next)
    if (w->parent == vp_cur->id && !w->bg && !w->done)
      cancel(w, sig);
  pthread_cond_broadcast(&cv);
  kickmon();
  pthread_mutex_unlock(&mu);
  return 0;
}
// vp.killkid(pid, sig, left) -> whether pid is a process that this session started and has not reaped: then it has the
// signal (0: none). The number of one that is gone may be another program's, which vp.kill would reach. left: only one
// that the strand which started it has left to the others
static int l_killkid(lua_State *L) {
  int id = ckint(L, 1), sig = ckint(L, 2);
  pthread_mutex_lock(&mu);
  Vp *v = find(id);
  int ours = v && v->kind == K_PROC && !v->done && (v->orphan || !lua_toboolean(L, 3));
  if (ours && sig) {
    cancel(v, sig);
    pthread_cond_broadcast(&cv);
    kickmon();
  }
  pthread_mutex_unlock(&mu);
  lua_pushboolean(L, ours);
  return 1;
}
// vp.ownkid(id): a child that a strand which is done has left to the caller is on the caller's job list: its status is
// kept for it, as of what it started itself
static int l_ownkid(lua_State *L) {
  int id = ckint(L, 1);
  pthread_mutex_lock(&mu);
  Vp *v = find(id);
  if (v && v->parent == vp_cur->id)
    v->orphan = 0;
  pthread_mutex_unlock(&mu);
  return 0;
}
// the calling strand is about to start w: what came before is posted first. groupsig holds a signal for a command in
// front, and w's record is one already; but nobody waits for w yet and it had no such signal, so it is the strand's own
// now, as in bash before it forks. (A short command ended before the signal reached it, and the signal was lost)
// grp: w will be a group of its own, which a signal to ours does not reach: from here on none is held for it
static void launchtake(Vp *w, int grp) {
  SLOW(SLOW_LAUNCH);
  launchsettle();
  pthread_mutex_lock(&mu);
  Vp *v = vp_cur;
  if (v != mainvp && v->wce && fgkids(v, 0) == !w->bg) {
    atomic_fetch_or(&v->pend, v->wce);
    v->wce = v->wcehit = 0;
  }
  w->jctl = grp;
  pthread_mutex_unlock(&mu);
}
// a strand's main part is over: what came before is posted. The main thread is waited for as well where it can be at the
// point that no look shows (MAINRUNS): until it sleeps, or has run a little
static void endsettle(void) {
  long long t = nsnow(), c = maincpu();
  if (vp_cur == mainvp)
    return;
  while (mainhandles(0) & MAINRUNS && maincpu() - c < SETTLE_GAP && nsnow() - t < SETTLE_SHORT)
    usleep(50);
  launchsettle();
}
// vp.passon(id, sig): what ends the strands and commands it started (R.reap), or passes the terminal's INT on to its
// foreground command (__onsignal), tells one of them. For a make that a signal to its group ends this is the same event
// once more: its recipes had that signal themselves, and a recipe's shell whose command died of it runs its EXIT trap
// now. So a strand that ends already is left alone, with what it started: whoever ends it waits a time and sends KILL
// then. A signal from elsewhere cuts the trap short as ever
static int l_passon(lua_State *L) {
  int id = ckint(L, 1), sig = ckint(L, 2);
  pthread_mutex_lock(&mu);
  Vp *v = find(id);
  if (v && !v->done && sig > 0 && sig < 64) {
    passing = 1;
    cancel(v, sig);
    passing = 0;
    pthread_cond_broadcast(&cv);
    kickmon();
  }
  pthread_mutex_unlock(&mu);
  return 0;
}
// vp.takeheld(sig): the group signal held for this strand until its foreground children are done (wce), taken now: its
// command is done and died of it, so the shell acts on it whatever the others (a started job) still do. -> it was held
static int l_takeheld(lua_State *L) {
  int s = ckint(L, 1), r = 0;
  pthread_mutex_lock(&mu);
  Vp *v = vp_cur;
  if (v && s > 0 && s < 64 && (v->wce & BIT(s))) {
    v->wce &= ~BIT(s);
    v->wcehit &= ~BIT(s);
    r = 1;
  }
  pthread_mutex_unlock(&mu);
  lua_pushboolean(L, r);
  return 1;
}
// vp.ending(bysig): the calling strand ends, and its EXIT trap runs. What was passed on to it and waits is dropped; when a
// signal ends the strand (bysig), so is any other that waits or is held for its command's end: a typed Ctrl-C and the
// TERM that make sends for it come in either order. When none has ended it yet, one from outside may still be on its way
// (the strand had its command's end at once: early, core/vp_reap.h). It came before the trap, so it is posted before the
// trap, and ends the strand now; once the trap runs it would be a second one
static int l_ending(lua_State *L) {
  int bysig = lua_toboolean(L, 1);
  if (!bysig)
    endsettle();
  pthread_mutex_lock(&mu);
  Vp *v = vp_cur;
  unsigned long long d = (bysig ? ~BIT(SIGKILL) : v->passed) & ~atomic_load(&v->trapmask);
  atomic_fetch_and(&v->pend, ~d);
  v->wce &= ~d;
  v->passed = 0;
  v->ending = 1;
  pthread_mutex_unlock(&mu);
  return 0;
}

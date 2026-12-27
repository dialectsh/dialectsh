// SPDX-License-Identifier: MIT
// vp_send.h - part of core/vp.c (included there): vp.kill, the signals that a script sends: to a strand, to a process, to
// the shell itself and to its group
// a signal for our own group is every strand's: the usual way to pass one on, `trap - TERM; kill -TERM 0`. It has come when
// this returns, as one from a process to itself has: our handler has counted it, whenever the main thread got to that, and
// sigwake has passed it on
// The crash handler forwards trapped signals to onreal too. A default fatal signal normally
// ends us before the sender goes on, but the kernel drops it for the first process.
static int hearsgroup(int sig) {
  struct sigaction q;
  if (!acts(sig) || sigaction(sig, 0, &q))
    return 0;
  if (q.sa_handler == SIG_DFL)
    return getpid() != 1;
  return q.sa_sigaction == onreal || vp_crashtrapped(sig);
}
static int killgroup(int id, int sig) {
  int mark = sig > 0 && sig < 65;
  long long t = nsnow();
  if (mark)
    atomic_fetch_add(&sgown[sig], 1);
  int r = kill(id, sig), e = errno;
  if (!r && mark && hearsgroup(sig) && !(startblk & BIT(sig)) && atomic_load(&swon))
    while ((atomic_load(&sigtime[sig]) < t || !posted(atomic_load(&swin))) && nsnow() - t < SETTLE_LONG)
      usleep(50);
  if (mark)
    atomic_fetch_sub(&sgown[sig], 1);
  errno = e;
  return r;
}
static int l_kill(lua_State *L) {
  int id = ckint(L, 1), sig = ckint(L, 2);
  pthread_mutex_lock(&mu);
  Vp *k = id > 0 ? find(id) : 0;
  pthread_mutex_unlock(&mu);
  if (!k && id > 0 && id != getpid()) {
    pthread_mutex_lock(&mu);
    for (Vp *w = all; w; w = w->next)
      if (w->tid == id && w->kind != K_PROC && !w->done) {
        k = w;
        id = w->id;
        break;
      }
    pthread_mutex_unlock(&mu);
  } /* a strand's thread id: kill(2) on it would reach the whole process */
  if (id >= VPID0 || k) {
    int r = lua_toboolean(L, 3) ? vgsig(id, sig) : vsig(id, sig, lua_toboolean(L, 4), (int)luaL_optinteger(L, 5, 0));
    int sent = 0;
    if (r == ESRCH && !k) {
      // The shell passes any immediately following virtual pids.
      int more[32], n = 0;
      if (lua_istable(L, 6) && !lua_toboolean(L, 3)) {
        for (; n < 32; n++) {
          lua_rawgeti(L, 6, n + 1);
          if (!lua_isinteger(L, -1)) {
            lua_pop(L, 1);
            break;
          }
          more[n] = ckint(L, -1);
          lua_pop(L, 1);
        }
      }
      r = vtkill(id, sig, lua_toboolean(L, 3), more, n, &sent);
    }
    if (r) {
      errno = r;
      return err(L);
    }
    lua_pushinteger(L, sent);
    return 1;
  }
  if (id == getpid() && sig == SIGPIPE && !lua_toboolean(L, 3)) {
    pthread_mutex_lock(&mu);
    if (!(atomic_load(&mainvp->ignmask) & BIT(SIGPIPE)))
      vp_post(mainvp, sig);
    poke(mainvp);
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
    lua_pushinteger(L, 0);
    return 1;
  } // our handler takes SIGPIPE for writes to closed pipes: the shell's own PIPE goes to its signal path
  int ours = id == 0 || (id < -1 && -id == getpgrp());
  // PIPE to a group we are in (kill -PIPE 0, -PGID): the kernel's delivery to us looks like our own write's, so the
  // shell gets it as above
  if (sig == SIGPIPE && ours) {
    int r = kill(id, sig);
    if (r)
      return err(L);
    pthread_mutex_lock(&mu);
    if (!(atomic_load(&mainvp->ignmask) & BIT(SIGPIPE)))
      vp_post(mainvp, sig);
    poke(mainvp);
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
    lua_pushinteger(L, 0);
    return 1;
  }
  return ok(L, ours ? killgroup(id, sig) : kill(id, sig));
}

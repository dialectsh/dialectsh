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

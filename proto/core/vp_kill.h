// SPDX-License-Identifier: MIT
// a kill from another member: the bits wait in the slot, its owner is woken and delivers them to its own record
static int vtpost(int id, int sig, int grp, int *member, int *generation) {
  if (!vt || vtme < 0 || id < VPID0)
    return ESRCH;
  VtSlot *s = &vt->s[id % VT_SLOTS];
  unsigned o = atomic_load(&s->st);
  int m = atomic_load(&s->memb), g = atomic_load(&s->gen);
  if ((o & 3) != 1 || atomic_load(&s->vid) != id || (m == vtme && g == vtgen))
    return ESRCH;
  if ((*member >= 0 && (m != *member || g != *generation)) || !vtlive(m, g))
    return ESRCH;
  if (!sig)
    return 0;
  _Atomic unsigned long long *w = grp ? &s->gpend : &s->pend;
  atomic_fetch_or(w, BIT(sig));
  if (atomic_load(&s->st) != o || atomic_load(&s->vid) != id) {
    atomic_fetch_and(w, ~BIT(sig));
    return ESRCH;
  } // it changed hands meanwhile
  *member = m;
  *generation = g;
  return 0;
}

// A multi-target kill can include both a strand and its command. Waking
// the owner and waiting after each pid lets the first signal reap the
// rest before we even submit them. Queue a short run of virtual pids
// belonging to one owner and await its acknowledgement as a unit.
static int vtkill(int id, int sig, int grp, const int *more, int n, int *sent) {
  int m = -1, g = 0;
  int rc = vtpost(id, sig, grp, &m, &g);
  if (rc || !sig)
    return rc;
  for (int i = 0; i < n; i++) {
    if (vtpost(more[i], sig, 0, &m, &g))
      break;
    (*sent)++;
  }
  VtMemb *b = &vt->m[m];
  unsigned nw = atomic_fetch_add(&b->word, 1) + 1;
  vtfutex(&b->word, FUTEX_WAKE, INT_MAX, 0);
  // The owner posts pending kernel signals before delivering this set. A stopped member is not
  // waited for; a stuck one at most 2 s (100 ms was seen to be too short on a busy host)
  char sta = 0;
  int p = atomic_load(&b->pid);
  if (p > 0) {
    pstart(p, &sta);
    if (sta == 'T' || sta == 't')
      return 0;
  }
  for (int i = 0; i < 400; i++) {
    unsigned a = atomic_load(&b->ack);
    if ((int)(a - nw) >= 0 || atomic_load(&b->pid) <= 0)
      break;
    struct timespec to = {0, 5000000};
    vtfutex(&b->ack, FUTEX_WAIT, a, &to);
  }
  return 0;
}
// mu held: this process's children in the background are written down, for a KILL of what started it (vp_killtree,
// core/vp_proc.c). starting: one more is about to start; it is written down when it has, or could not
static Vp *mainvp;
static atomic_int nounshare;
static void jobsrec(int starting) {
  int n = 2, c = 2, *r;
  if (vp_cur != mainvp && !atomic_load(&nounshare)) // a thread has a descriptor table of its own
    return;
  if (!vp_jobsneed())
    return;
  for (Vp *w = all; w; w = w->next)
    c++;
  if (!(r = calloc(c, sizeof *r)))
    return;
  for (Vp *w = all; w; w = w->next)
    if (w->bg && w->kind == K_PROC && w->ready && !w->done)
      r[n++] = w->id;
  r[0] = starting;
  r[1] = n - 2;
  vp_jobsput(r, n);
  free(r);
}

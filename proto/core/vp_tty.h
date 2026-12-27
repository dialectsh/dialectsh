// SPDX-License-Identifier: MIT
// vp_tty.h - part of core/vp.c (included there): the terminal of a shell at the prompt goes to each foreground command,
// a process group of its own, and back to the shell. It is taken back where the shell has waited for the command
// (R.fgwait), at the end of a strand that a signal kept from that (finish: ttyout), before each prompt, and where a read
// fails for it (ttyback)
static void termfg(pid_t g) {
  sigset_t b, o;
  sigemptyset(&b);
  sigaddset(&b, SIGTTOU);
  pthread_sigmask(SIG_BLOCK, &b, &o);
  tcsetpgrp(vp_cur->jctl - 1, g ? g : getpgrp());
  vp_cur->ttyout = g;
  pthread_sigmask(SIG_SETMASK, &o, 0);
}
// is the terminal with a group that lives and is neither ours nor a command's of ours? The shell itself is in the
// background then (a nested one that was stopped, and `bg` outside), and what is in front keeps the terminal. mu not held
static int ttyforeign(void) {
  pid_t g = tcgetpgrp(vp_cur->jctl - 1);
  int ours = g <= 0 || g == getpgrp();
  pthread_mutex_lock(&mu);
  for (Vp *w = all; w && !ours; w = w->next)
    ours = w->kind == K_PROC && w->jctl && w->id == g;
  pthread_mutex_unlock(&mu);
  return !ours && !(kill(-g, 0) && errno == ESRCH);
}
// A read failed with errno, which stays; n: so many times before. 1: read again, for it failed because the terminal is
// with a command of ours or with a group that is gone, and it is the shell's now. (A Ctrl-C between the launch of a
// subshell and the wait for it: the shell is at its prompt already, and the subshell was still giving a command the
// terminal)
static int ttyback(int n) {
  if (errno != EIO || n > 2 || !vp_cur->jctl)
    return 0;
  if (ttyforeign())
    return errno = EIO, 0;
  return termfg(0), 1;
}
// jobctl(): this strand has the terminal and starts foreground commands in groups of their own
static int l_jobctl(lua_State *L) {
  if (vp_cur->jctl) {
    lua_pushboolean(L, 1);
    return 1;
  }
  int fd = open("/dev/tty", O_RDWR | O_CLOEXEC);
  if (fd >= 0)
    fd = hi(fd);
  int k = fd >= 0 && tcgetpgrp(fd) == getpgrp();
  if (k) {
    // A terminal multiplexer can start the shell with SIGTTIN ignored. Its jobs need the default for terminal reads.
    atomic_fetch_and(&vp_cur->ignmask, ~BIT(SIGTTIN));
    vp_cur->jctl = fd + 1;
    atomic_store(&jobctl, 1);
  } else if (fd >= 0) {
    vp_delint(fd);
    close(fd);
  }
  lua_pushboolean(L, k);
  return 1;
}
// termfg(): the terminal is ours again, unless we are in the background (ttyforeign); termfg(id): it is that process's,
// with the modes it stopped with. 2nd result of termfg(): it is stopped
static int l_termfg(lua_State *L) {
  if (!vp_cur->jctl)
    return 0;
  int id = optint(L, 1, 0), tf = vp_cur->jctl - 1;
  struct termios t;
  pthread_mutex_lock(&mu);
  Vp *v = id ? mine(id) : 0;
  int give = lua_toboolean(L, 2);
  if (!v || !v->jctl || v->done) {
    pthread_mutex_unlock(&mu);
    if (!give && (id || !ttyforeign()))
      termfg(0);
    return 0;
  }
  // Once the shell takes the terminal back, this job is outside foreground cancellation, including after bg.
  v->bg = !give;
  jobsrec(0);
  if (give) {
    if (v->tio)
      tcsetattr(tf, TCSADRAIN, v->tio);
    termfg(v->id);
    kill(-v->id, SIGCONT);
    v->stopped = 0;
  } // (its modes while the terminal is still ours: a background group that sets them is stopped by SIGTTOU)
  else {
    if (!tcgetattr(tf, &t)) {
      if (!v->tio)
        v->tio = malloc(sizeof t);
      if (v->tio)
        *v->tio = t;
    }
    termfg(0);
  }
  pthread_mutex_unlock(&mu);
  lua_pushboolean(L, 1);
  return 1;
}

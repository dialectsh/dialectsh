// SPDX-License-Identifier: MIT
// vp_env.c - what a child process of a strand gets in its environment: the start-only names a script cannot change
// under a policy or untrusted (vp.startonly), the session's policy and trust level for our own binary (vp_childenv,
// vp_untenv, vp.childenv), the argument and variable lists made from Lua tables (vp_strlist, vp_tolist), and the
// process environment and a user's home directory for Lua (vp.environ, vp.homedir).
// A move out of core/vp.c. MIT
#include <errno.h>
#include <pwd.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "acct.h"
#include "vp_int.h"
#include "vp_strand.h"
extern char **environ;
// the list at i made ready for tolist, before anything is allocated: what can raise (a value converted to a string,
// a NUL byte) raises here. A list holding a value that is no string is replaced at i by a list of their strings.
// Returns its length
int vp_strlist(lua_State *L, int i) {
  int c = (int)luaL_len(L, i), conv = 0;
  for (int k = 0; k < c && !conv; k++) {
    conv = lua_rawgeti(L, i, k + 1) != LUA_TSTRING;
    lua_pop(L, 1);
  }
  if (conv) {
    lua_createtable(L, c, 0);
    for (int k = 0; k < c; k++) {
      lua_rawgeti(L, i, k + 1);
      luaL_tolstring(L, -1, 0);
      lua_rawseti(L, -3, k + 1);
      lua_pop(L, 1);
    }
    lua_replace(L, i);
  }
  for (int k = 0; k < c; k++) {
    size_t z;
    lua_rawgeti(L, i, k + 1);
    int bad = strlen(lua_tolstring(L, -1, &z)) != z;
    lua_pop(L, 1);
    if (bad)
      luaL_error(L, "an argument or variable holds a NUL byte");
  }
  return c;
}
// the c strings of the list at i (strlist), malloc'd; raises nothing. 0: no memory (nothing kept), never a list cut
// short
char **vp_tolist(lua_State *L, int i, int c) {
  char **v = calloc(c + 1, sizeof *v);
  if (!v)
    return 0;
  for (int k = 0; k < c; k++) {
    size_t z;
    lua_rawgeti(L, i, k + 1);
    const char *s = lua_tolstring(L, -1, &z);
    v[k] = malloc(z + 1);
    if (v[k])
      memcpy(v[k], s, z + 1);
    lua_pop(L, 1);
    if (!v[k]) {
      for (int q = 0; q < k; q++)
        free(v[q]);
      free(v);
      errno = ENOMEM;
      return 0;
    }
  }
  return v;
}
// the trust level a child under a policy or untrusted code gets, as an environment entry (malloced) or 0: at least the
// session's, and untrusted also when the script asks for it (1 or 2). A value the binary refuses is passed on, so that
// it does. The script can never loosen the level: unset, empty and every other value leave the session's
static char *untlevel(char **ev) {
  const char *r = vp_cur->untrusted ? UNTENV : 0;
  for (; *ev; ev++) {
    const char *v = *ev + 14;
    if (strncmp(*ev, "DSH_UNTRUSTED=", 14) || !*v)
      continue;
    if ((*v != '1' && *v != '2') || v[1])
      return strdup(*ev);
    r = UNTENV;
  }
  return r ? strdup(r) : 0;
}
// what a child under a policy or untrusted code never gets from the script: what changes the code a nested dialectsh
// or the dynamic loader loads (loadsenv). The start-only names are what a nested dialectsh takes from its start
// environment as the runtime's own (CA, proxy, temporary files: spec/16 §5.1) and what steers glibc, Lua, curl or a
// foreign shell; also every SSL_CERT_*, every *_PROXY in any case and BASH_FUNC_*. A child gets each with the value
// our process started with, whether the script changed it or unset it (startfix). The proxy and CA names of common
// foreign programs (Go, git, Python requests, pip, Node, the AWS tools, SOCKS clients) are among them: hygiene for
// what the policy lets run, defence in depth beside the egress policy (spec/16 §5.1)
static const char *const startonly[] = {"TMPDIR",
                                        "CURL_CA_BUNDLE",
                                        "TZDIR",
                                        "GLIBC_TUNABLES",
                                        "LOCPATH",
                                        "NLSPATH",
                                        "HOSTALIASES",
                                        "RES_OPTIONS",
                                        "MALLOC_TRACE",
                                        "GETCONF_DIR",
                                        "LUA_PATH",
                                        "LUA_PATH_5_4",
                                        "LUA_CPATH",
                                        "LUA_CPATH_5_4",
                                        "LUA_INIT",
                                        "LUA_INIT_5_4",
                                        "BASH_ENV",
                                        "ENV",
                                        "SHELLOPTS",
                                        "BASHOPTS",
                                        "GOPROXY",
                                        "GONOPROXY",
                                        "GIT_PROXY_COMMAND",
                                        "SOCKS_SERVER",
                                        "SOCKS5_SERVER",
                                        "REQUESTS_CA_BUNDLE",
                                        "NODE_EXTRA_CA_CERTS",
                                        "GIT_SSL_CAINFO",
                                        "GIT_SSL_CAPATH",
                                        "GIT_SSL_NO_VERIFY",
                                        "PIP_CERT",
                                        "AWS_CA_BUNDLE",
                                        0};
// the policy's own start-only names (R.env.startonly): exact names, or prefixes ending in *. Set once, by the first
// state that loads the policy, before any script runs; read only after that
static char **polstart;
static pthread_mutex_t polstartmu = PTHREAD_MUTEX_INITIALIZER;
int vpl_startonly(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  int n = (int)luaL_len(L, 1);
  if (n < 0)
    n = 0; // the list is made before the lock: no Lua call raises while it is held
  char **a = calloc(n + 1, sizeof *a);
  for (int i = 0; a && i < n; i++) {
    lua_rawgeti(L, 1, i + 1);
    const char *s = lua_tostring(L, -1);
    a[i] = strdup(s ? s : "");
    lua_pop(L, 1);
  }
  pthread_mutex_lock(&polstartmu);
  if (!polstart) {
    polstart = a;
    a = 0;
  }
  int set = polstart != 0;
  pthread_mutex_unlock(&polstartmu);
  if (a) {
    for (int i = 0; i < n; i++)
      free(a[i]);
    free(a);
  }
  lua_pushboolean(L, set);
  return 1;
}
static int startname(const char *e) {
  const char *q = strchr(e, '=');
  size_t k = q ? (size_t)(q - e) : strlen(e);
  if (!strncmp(e, "SSL_CERT_", 9) || !strncmp(e, "BASH_FUNC_", 10))
    return 1;
  if (k >= 6) {
    const char *t = e + k - 6, *w = "_proxy";
    int m = 1;
    for (int i = 0; i < 6; i++)
      if ((t[i] >= 'A' && t[i] <= 'Z' ? t[i] + 32 : t[i]) != w[i])
        m = 0;
    if (m)
      return 1;
  }
  for (const char *const *n = startonly; *n; n++)
    if (strlen(*n) == k && !strncmp(e, *n, k))
      return 1;
  if (polstart)
    for (char **n = polstart; *n; n++) {
      size_t m = strlen(*n);
      if (m && (*n)[m - 1] == '*') {
        if (k >= m - 1 && !strncmp(e, *n, m - 1))
          return 1;
      } else if (m == k && !strncmp(e, *n, k))
        return 1;
    }
  return 0;
}
static int loadsenv(const char *e) {
  return !strncmp(e, "DSH_", 4) || !strncmp(e, "LD_", 3) || !strncmp(e, "GCONV_PATH=", 11) || startname(e);
}
// ev without what loadsenv names, then our start values of the start-only names, with room for extra more; *zp: its
// length
static char **startfix(char **ev, int extra, int *zp) {
  int k = 0, z = 0, r = 0;
  while (ev[k])
    k++;
  for (char **e = environ; *e; e++)
    if (startname(*e))
      r++;
  ev = realloc(ev, (k + r + extra + 1) * sizeof *ev);
  for (int i = 0; i < k; i++)
    if (!loadsenv(ev[i]))
      ev[z++] = ev[i];
    else
      free(ev[i]);
  for (char **e = environ; *e; e++)
    if (startname(*e))
      ev[z++] = strdup(*e);
  ev[z] = 0;
  *zp = z;
  return ev;
}
// what a child of ours gets: path (a launch record's file: arg 4) and environment; our own binary gets the
// session's policy (sealed copy: *passpfd, its descriptor must be inheritable at the launch) and trust level, and
// *samep is set: it must join the session's strand count too (vcpass), or it is not started
char **vp_childenv(lua_State *L, const char **pathp, char **ev, char *fp, int *passpfdp, int *samep) {
  const char *path = *pathp;
  int passpfd = 0, own = 0;
  if (!lua_isnoneornil(L, 4)) {
    snprintf(fp, 64, "/proc/self/fd/%d", ckint(L, 4));
    path = fp;
  } // the file of a launch record: the child's own table
  char *unt = vp_policy || vp_cur->untrusted ? untlevel(ev) : 0;
  if (vp_policy || vp_cur->untrusted) {
    struct stat a, b;
    if (!stat(strcmp(path, "/proc/self/exe") && !strncmp(path, "/proc/self/fd/", 14)
                  ? (snprintf(fp, 64, "/proc/thread-self/fd/%d", atoi(path + 14)), fp)
                  : path,
              &a) &&
        !stat("/proc/self/exe", &b) && a.st_ino == b.st_ino && a.st_dev == b.st_dev) {
      int z;
      own = 1;
      ev = startfix(ev, 4, &z);
      if (unt)
        ev[z++] = unt;
      if (vp_policy) {
        ev[z] = malloc(strlen(vp_policypath) + 12);
        sprintf(ev[z++], "DSH_POLICY=%s", vp_policypath);
        ev[z] = malloc(32);
        sprintf(ev[z++], "DSH_POLICY_FD=%d", vp_policyfd);
        passpfd = 1;
      }
      if (atomic_load(&vp_memfixed) || atomic_load(&vp_memchild)) {
        ev[z] = malloc(32);
        sprintf(ev[z++], "DSH_MEMLIM=%lld", (long long)atomic_load(&acct_run.lim));
      } /* the parent's limit: the child, which never loads the policy, applies it before it runs */
      ev[z] = malloc(strlen(vp_libdir()) + 9);
      sprintf(ev[z++], "DSH_LIB=%s", vp_libdir());
      ev = realloc(ev, (z + 2) * sizeof *ev);
      if (lua_toboolean(L, 6))
        ev[z++] = strdup("DSH_APPLET_OK=1"); /* the runtime has authorized this utility already */
      ev[z] = 0;
    }
    if (!lua_isnoneornil(L, 4)) {
      snprintf(fp, 64, "/proc/self/fd/%d", (int)lua_tointeger(L, 4));
      path = fp;
    }
  } // our own children get our policy, whatever the script exported
  // any other child (env, a foreign shell) may start our binary in turn: it gets the same forced settings, and nothing
  // the script set that changes what a dialectsh or the loader loads (DSH_LIB, DSH_BLOCK_PATH, LD_PRELOAD...)
  if ((vp_policy || vp_cur->untrusted) && !own) {
    int z;
    ev = startfix(ev, 4, &z);
    if (unt)
      ev[z++] = unt;
    if (vp_policy) {
      ev[z] = malloc(strlen(vp_policypath) + 12);
      sprintf(ev[z++], "DSH_POLICY=%s", vp_policypath);
    }
    ev[z] = malloc(strlen(vp_libdir()) + 9);
    sprintf(ev[z++], "DSH_LIB=%s", vp_libdir());
    ev[z] = 0;
  }
  *pathp = path;
  *passpfdp = passpfd;
  *samep = own;
  return ev;
}
// The exec hook's environment for a held program. Use the same arguments as spawn, without argv.
// Build the map in a protected call so an allocation failure releases the native copy.
static int pushchildenv(lua_State *L) {
  char **ev = lua_touserdata(L, 1);
  lua_newtable(L);
  for (char **e = ev; *e; e++) {
    const char *q = strchr(*e, '=');
    if (!q)
      continue;
    lua_pushlstring(L, *e, q - *e);
    lua_pushstring(L, q + 1);
    lua_rawset(L, -3);
  }
  return 1;
}
int vpl_childenv(lua_State *L) {
  const char *path = ckstr(L, 1);
  int n = vp_strlist(L, 3), pass, same;
  char fp[64];
  ckint(L, 4);
  char **ev = vp_tolist(L, 3, n);
  if (!ev)
    return luaL_error(L, "out of memory");
  ev = vp_childenv(L, &path, ev, fp, &pass, &same);
  lua_pushcfunction(L, pushchildenv);
  lua_pushlightuserdata(L, ev);
  int err = lua_pcall(L, 1, 1, 0);
  freelist(ev);
  return err ? lua_error(L) : 1;
}
// no name: the user's own
int vpl_homedir(lua_State *L) {
  struct passwd p, *r = 0;
  char b[4096];
  if (lua_isnoneornil(L, 1) ? getpwuid_r(getuid(), &p, b, sizeof b, &r) : getpwnam_r(ckstr(L, 1), &p, b, sizeof b, &r))
    return 0;
  if (!r)
    return 0;
  lua_pushstring(L, p.pw_dir);
  return 1;
}
int vpl_environ(lua_State *L) {
  lua_newtable(L);
  int i = 0;
  for (char **e = environ; *e; e++) {
    lua_pushstring(L, *e);
    lua_rawseti(L, -2, ++i);
  }
  return 1;
}

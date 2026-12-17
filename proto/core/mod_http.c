// mod_http.c - dhttp: libcurl's multi interface for dialectsh scripts' http (spec/16 §5), driven non-blocking from Lua
// (lib/rt/dsh_http.lua). SPDX-License-Identifier: MIT. Design after Appubox mod_http.c (easy interface there); new
// code.
//   dhttp.url(text [, base]) -> u | nil, message  a curl_url handle: an absolute URL, or text (a Location) resolved
//                                               against the handle base (RFC 3986 5.2); u:get() -> {scheme, host, port,
//                                               path, query, user, url}
//   dhttp.multi() -> m                          one CURLM, owned by the strand that made it and never used from another
//   m:start(u, opts) -> x                       adds a transfer of the URL handle u (CURLOPT_CURLU: the same handle the
//                                               policy read); opts below
//   m:perform() -> running                      curl_multi_perform with every signal blocked; finished transfers marked
//   m:fds() -> {{fd =, r =, w =}...}, ms        curl_multi_waitfds and curl_multi_timeout, for vp.waitset
//   x:done() -> nil | code, message             x:status(), x:headers() (the last response's header block),
//   x:take() -> bytes (the body so far); x:pending() -> its size         x:info() -> effective url, ip, port;
//   x:toobig(); x:denied() -> message x:hookerror() -> the hook's error value     x:idle() -> true when idle ran out;
//   x:abort()
// opts: method, headers (list of "Name: value"), body, connecttimeout/timeout/idle (ms), maxsize, maxheaders, cablob,
//   insecure, proxy ("" for none), encoding (Accept-Encoding, decoded; absent: none), stream (pause at 1 MiB until
//   taken), hook (function(phase, ip, port)
//   -> nil to allow, or a message to deny; asked before every connect, in a protected call), resolve (list, tests)
// The hook runs inside curl (CURLOPT_OPENSOCKETFUNCTION), before connect: a denial returns CURL_SOCKET_BAD, so no SYN
// is sent. A transfer that gets a kept-alive connection instead is asked the same about that connection's peer before
// its request is sent (CURLOPT_PREREQFUNCTION). An error in the hook denies, and is kept for x:hookerror(), which
// lib/rt/dsh_http.lua re-raises when it is a control tag. Proxies come only from opts.proxy (CURLOPT_NOPROXY is "", so
// the process's NO_PROXY never routes around one). idle: no byte either way for that long, after the connection is up
// (a paused stream does not count); m:fds() wakes for it.
#include "lua.h"
#include "lauxlib.h"
#include <curl/curl.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include "mbedtls/ssl_ciphersuites.h"
#include "mbedtls/ecp.h"
#include "mbedtls/cipher.h"

// entropy for mbedTLS (MBEDTLS_ENTROPY_HARDWARE_ALT in core/mbedtls_config.h): the kernel's, never a file
int mbedtls_hardware_poll(void *d, unsigned char *out, size_t len, size_t *olen) {
  (void)d;
  size_t n = 0;
  while (n < len) {
    ssize_t r = getrandom(out + n, len - n, 0);
    if (r < 0) {
      if (errno == EINTR)
        continue;
      return -1;
    }
    n += (size_t)r;
  }
  *olen = n;
  return 0;
}

// once per process: curl_global_init (which runs psa_crypto_init), and mbedTLS's lazily built lists, so no strand
// builds them
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int initok;
static void init1(void) {
  sigset_t all, old;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &old);
  initok = curl_global_init(CURL_GLOBAL_DEFAULT) == CURLE_OK;
  (void)mbedtls_ssl_list_ciphersuites();
  (void)mbedtls_ecp_grp_id_list();
  (void)mbedtls_cipher_list();
  pthread_sigmask(SIG_SETMASK, &old, 0);
}

typedef struct X X;
typedef struct {
  CURLM *m;
  pthread_t owner;
  lua_State *L;
  X *live;
} Multi;
struct X {
  CURL *e;
  Multi *mu;
  struct curl_slist *hdrs, *resolve;
  char *body;
  size_t blen;
  char *buf;
  size_t len, cap;
  char *hb;
  size_t hlen, hcap;
  long long total, max, hmax;
  int toobig, paused, stream, done, hookref, errref, proxied, opened, idled;
  CURLcode res;
  char err[CURL_ERROR_SIZE];
  char denied[400];
  long long idlems, lastms;
  curl_off_t moved;
  X *next, **prev;
};
#define HIWATER (1 << 20)

static Multi *ckm(lua_State *L, int i) {
  Multi *m = luaL_checkudata(L, i, "dhttp.multi");
  if (!m->m)
    luaL_error(L, "http: the connection pool is closed");
  if (!pthread_equal(m->owner, pthread_self()))
    luaL_error(L, "http: a connection pool is used only by the strand that made it");
  return m;
}
static X *ckx(lua_State *L, int i) {
  return luaL_checkudata(L, i, "dhttp.xfer");
}
static CURLU **cku(lua_State *L, int i) {
  CURLU **u = luaL_checkudata(L, i, "dhttp.url");
  if (!*u)
    luaL_error(L, "http: bad url handle");
  return u;
}

static int grow(char **b, size_t *cap, size_t need) {
  if (need <= *cap)
    return 1;
  size_t c = *cap ? *cap : 4096;
  while (c < need)
    c *= 2;
  char *n = realloc(*b, c);
  if (!n)
    return 0;
  *b = n;
  *cap = c;
  return 1;
}

static long long nowms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (long long)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
static size_t onwrite(char *p, size_t sz, size_t nm, void *ud) {
  X *x = ud;
  size_t n = sz * nm;
  if (x->lastms)
    x->lastms = nowms();
  if (x->max >= 0 && x->total + (long long)n > x->max) {
    x->toobig = 1;
    return 0;
  }
  if (x->stream && x->len >= HIWATER) {
    x->paused = 1;
    return CURL_WRITEFUNC_PAUSE;
  }
  if (!grow(&x->buf, &x->cap, x->len + n))
    return 0;
  memcpy(x->buf + x->len, p, n);
  x->len += n;
  x->total += (long long)n;
  return n;
}
static size_t onheader(char *p, size_t sz, size_t nm, void *ud) {
  X *x = ud;
  size_t n = sz * nm;
  if (x->lastms)
    x->lastms = nowms();
  if (n >= 5 && !memcmp(p, "HTTP/", 5))
    x->hlen = 0;
  if ((long long)(x->hlen + n) > x->hmax) {
    x->toobig = 2;
    return 0;
  }
  if (!grow(&x->hb, &x->hcap, x->hlen + n))
    return 0;
  memcpy(x->hb + x->hlen, p, n);
  x->hlen += n;
  return n;
}

// the address as the policy sees it: IPv4-mapped and NAT64 (64:ff9b::/96) IPv6 become IPv4; a zone id is dropped
static int v6text(const unsigned char *b, char *ip, size_t n) {
  static const unsigned char mapped[12] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff},
                             nat64[12] = {0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0};
  if (!memcmp(b, mapped, 12) || !memcmp(b, nat64, 12))
    return inet_ntop(AF_INET, b + 12, ip, n) != 0;
  return inet_ntop(AF_INET6, b, ip, n) != 0;
}
static int addrtext(const struct sockaddr *sa, char *ip, size_t n, int *port) {
  if (sa->sa_family == AF_INET) {
    const struct sockaddr_in *s = (const void *)sa;
    *port = ntohs(s->sin_port);
    return inet_ntop(AF_INET, &s->sin_addr, ip, n) != 0;
  }
  if (sa->sa_family == AF_INET6) {
    const struct sockaddr_in6 *s = (const void *)sa;
    *port = ntohs(s->sin6_port);
    return v6text(s->sin6_addr.s6_addr, ip, n);
  }
  return 0;
}
// curl's text of a peer address (a zone id cut) as addrtext gives it
static int iptext(const char *t, char *ip, size_t n) {
  char b[INET6_ADDRSTRLEN + 8];
  unsigned char a[16];
  snprintf(b, sizeof b, "%s", t);
  char *z = strchr(b, '%');
  if (z)
    *z = 0;
  if (inet_pton(AF_INET, b, a) == 1)
    return inet_ntop(AF_INET, a, ip, n) != 0;
  if (inet_pton(AF_INET6, b, a) == 1)
    return v6text(a, ip, n);
  return 0;
}
typedef struct {
  X *x;
  const char *phase, *ip;
  int port;
} HookArg;
static int callhook(lua_State *L) {
  HookArg *a = lua_touserdata(L, 1);
  lua_rawgeti(L, LUA_REGISTRYINDEX, a->x->hookref);
  lua_pushstring(L, a->phase);
  lua_pushstring(L, a->ip);
  lua_pushinteger(L, a->port);
  lua_call(L, 3, 1);
  return 1;
}
// the hook about a peer: 1 to go on, 0 denied (x->denied says why)
static int askpeer(X *x, const char *ip, int port) {
  if (x->hookref == LUA_NOREF)
    return 1;
  lua_State *L = x->mu->L;
  if (!L || !lua_checkstack(L, 8)) {
    snprintf(x->denied, sizeof x->denied, "the policy could not be asked");
    return 0;
  }
  HookArg h = {x, x->proxied ? "proxy" : "connect", ip, port};
  lua_pushcfunction(L, callhook);
  lua_pushlightuserdata(L, &h);
  if (lua_pcall(L, 1, 1, 0) != LUA_OK) {
    if (x->errref == LUA_NOREF)
      x->errref = luaL_ref(L, LUA_REGISTRYINDEX);
    else
      lua_pop(L, 1);
    snprintf(x->denied, sizeof x->denied, "the policy hook failed");
    return 0;
  }
  if (!lua_isnil(L, -1)) {
    const char *m = lua_tostring(L, -1);
    snprintf(x->denied, sizeof x->denied, "%s", m ? m : "denied");
    lua_pop(L, 1);
    return 0;
  }
  lua_pop(L, 1);
  return 1;
}
static curl_socket_t opensock(void *ud, curlsocktype purpose, struct curl_sockaddr *a) {
  X *x = ud;
  char ip[INET6_ADDRSTRLEN + 8];
  int port = 0;
  if (purpose != CURLSOCKTYPE_IPCXN || !addrtext(&a->addr, ip, sizeof ip, &port)) {
    snprintf(x->denied, sizeof x->denied, "an address of an unknown kind");
    return CURL_SOCKET_BAD;
  }
  if (!askpeer(x, ip, port))
    return CURL_SOCKET_BAD;
  x->opened = 1;
  // above the script's descriptor numbers (0 to 511), as the File API's: a kept-alive connection never takes a number
  // the script or a strand it starts then uses
  int s = socket(a->family, a->socktype | SOCK_CLOEXEC, a->protocol);
  if (s < 0 || s >= 512)
    return s;
  int n = fcntl(s, F_DUPFD_CLOEXEC, 512);
  if (n < 0)
    return s;
  close(s);
  return n;
}
// the connection is up (new or reused), the request not yet sent: a reused one was never asked for this request
static int prereq(void *ud, char *rip, char *lip, int rport, int lport) {
  X *x = ud;
  (void)lip;
  (void)lport;
  char ip[INET6_ADDRSTRLEN + 8];
  if (x->idlems > 0)
    x->lastms = nowms();
  if (x->opened || x->hookref == LUA_NOREF)
    return CURL_PREREQFUNC_OK;
  if (!rip || !iptext(rip, ip, sizeof ip)) {
    snprintf(x->denied, sizeof x->denied, "a reused connection to an address of an unknown kind");
    return CURL_PREREQFUNC_ABORT;
  }
  return askpeer(x, ip, rport) ? CURL_PREREQFUNC_OK : CURL_PREREQFUNC_ABORT;
}
// idle: no byte moved either way for idlems since the connection was up; a paused stream waits on the script
static int onprogress(void *ud, curl_off_t dt, curl_off_t dn, curl_off_t ut, curl_off_t un) {
  X *x = ud;
  (void)dt;
  (void)ut;
  if (x->idlems <= 0 || !x->lastms)
    return 0;
  long long t = nowms();
  if (dn + un != x->moved || x->paused) {
    x->moved = dn + un;
    x->lastms = t;
    return 0;
  }
  if (t - x->lastms >= x->idlems) {
    x->idled = 1;
    return 1;
  }
  return 0;
}

static int l_url(lua_State *L) {
  size_t n;
  const char *s = luaL_checklstring(L, 1, &n);
  CURLU **base = lua_isnoneornil(L, 2) ? 0 : cku(L, 2);
  if (strlen(s) != n) {
    lua_pushnil(L);
    lua_pushstring(L, "the URL has a NUL byte");
    return 2;
  }
  CURLU **u = lua_newuserdatauv(L, sizeof *u, 0);
  *u = 0;
  luaL_setmetatable(L, "dhttp.url");
  pthread_once(&once, init1);
  *u = base ? curl_url_dup(*base) : curl_url();
  if (!*u)
    return luaL_error(L, "out of memory");
  CURLUcode rc = curl_url_set(*u, CURLUPART_URL, s, 0);
  if (rc) {
    lua_pushnil(L);
    lua_pushstring(L, curl_url_strerror(rc));
    return 2;
  }
  return 1;
}
static void part(lua_State *L, CURLU *u, CURLUPart p, unsigned fl, const char *k) {
  char *v = 0;
  if (curl_url_get(u, p, &v, fl) == CURLUE_OK && v) {
    lua_pushstring(L, v);
    lua_setfield(L, -2, k);
  }
  curl_free(v);
}
static int l_urlget(lua_State *L) {
  CURLU **u = cku(L, 1);
  lua_newtable(L);
  part(L, *u, CURLUPART_SCHEME, 0, "scheme");
  part(L, *u, CURLUPART_HOST, 0, "host");
  part(L, *u, CURLUPART_PORT, CURLU_DEFAULT_PORT, "port");
  part(L, *u, CURLUPART_PATH, 0, "path");
  part(L, *u, CURLUPART_QUERY, 0, "query");
  part(L, *u, CURLUPART_USER, 0, "user");
  part(L, *u, CURLUPART_PASSWORD, 0, "password");
  part(L, *u, CURLUPART_URL, 0, "url");
  part(L, *u, CURLUPART_ZONEID, 0, "zone");
  return 1;
}
static int l_urlgc(lua_State *L) {
  CURLU **u = luaL_checkudata(L, 1, "dhttp.url");
  if (*u)
    curl_url_cleanup(*u);
  *u = 0;
  return 0;
}

static int l_multi(lua_State *L) {
  pthread_once(&once, init1);
  if (!initok)
    return luaL_error(L, "http: curl could not be initialised");
  Multi *m = lua_newuserdatauv(L, sizeof *m, 0);
  memset(m, 0, sizeof *m);
  luaL_setmetatable(L, "dhttp.multi");
  m->m = curl_multi_init();
  if (!m->m)
    return luaL_error(L, "out of memory");
  m->owner = pthread_self();
  curl_multi_setopt(m->m, CURLMOPT_MAX_TOTAL_CONNECTIONS, 64L);
  curl_multi_setopt(m->m, CURLMOPT_MAX_HOST_CONNECTIONS, 8L);
  curl_multi_setopt(m->m, CURLMOPT_QUICK_EXIT, 1L);
  return 1;
}
static void unlink1(X *x) {
  if (x->prev) {
    *x->prev = x->next;
    if (x->next)
      x->next->prev = x->prev;
    x->prev = 0;
    x->next = 0;
  }
}
static int l_multigc(lua_State *L) {
  Multi *m = luaL_checkudata(L, 1, "dhttp.multi");
  while (m->live)
    unlink1(m->live);
  if (m->m)
    curl_multi_cleanup(m->m);
  m->m = 0;
  return 0;
}

static void xfree(lua_State *L, X *x) {
  unlink1(x);
  if (x->e) {
    if (x->mu && x->mu->m)
      curl_multi_remove_handle(x->mu->m, x->e);
    curl_easy_cleanup(x->e);
    x->e = 0;
  }
  curl_slist_free_all(x->hdrs);
  x->hdrs = 0;
  curl_slist_free_all(x->resolve);
  x->resolve = 0;
  free(x->body);
  x->body = 0;
  free(x->buf);
  x->buf = 0;
  free(x->hb);
  x->hb = 0;
  if (x->hookref != LUA_NOREF)
    luaL_unref(L, LUA_REGISTRYINDEX, x->hookref);
  x->hookref = LUA_NOREF;
  if (x->errref != LUA_NOREF)
    luaL_unref(L, LUA_REGISTRYINDEX, x->errref);
  x->errref = LUA_NOREF;
}
static int l_xgc(lua_State *L) {
  xfree(L, ckx(L, 1));
  return 0;
}

static long long optll(lua_State *L, int t, const char *k, long long d) {
  lua_getfield(L, t, k);
  long long v = lua_isnil(L, -1) ? d : (long long)luaL_checkinteger(L, -1);
  lua_pop(L, 1);
  return v;
}
static const char *optstr(lua_State *L, int t, const char *k, size_t *n) {
  lua_getfield(L, t, k);
  const char *v = lua_isnil(L, -1) ? 0 : luaL_checklstring(L, -1, n);
  lua_pop(L, 1);
  return v;
}
static int optbool(lua_State *L, int t, const char *k) {
  lua_getfield(L, t, k);
  int v = lua_toboolean(L, -1);
  lua_pop(L, 1);
  return v;
}
#define SET(o, v)                                                                                                      \
  do {                                                                                                                 \
    if (curl_easy_setopt(x->e, o, v) != CURLE_OK)                                                                      \
      return luaL_error(L, "http: curl refused option " #o);                                                           \
  } while (0)
static int l_start(lua_State *L) {
  Multi *m = ckm(L, 1);
  CURLU **u = cku(L, 2);
  luaL_checktype(L, 3, LUA_TTABLE);
  X *x = lua_newuserdatauv(L, sizeof *x, 2);
  memset(x, 0, sizeof *x);
  x->hookref = x->errref = LUA_NOREF;
  luaL_setmetatable(L, "dhttp.xfer");
  lua_pushvalue(L, 1);
  lua_setiuservalue(L, -2, 1);
  lua_pushvalue(L, 2);
  lua_setiuservalue(L, -2, 2);
  x->mu = m;
  x->e = curl_easy_init();
  if (!x->e)
    return luaL_error(L, "out of memory");
  x->next = m->live;
  if (m->live)
    m->live->prev = &x->next;
  m->live = x;
  x->prev = &m->live;
  x->max = optll(L, 3, "maxsize", -1);
  x->hmax = optll(L, 3, "maxheaders", 1 << 20);
  x->stream = optbool(L, 3, "stream");
  SET(CURLOPT_PRIVATE, x);
  SET(CURLOPT_CURLU, *u);
  SET(CURLOPT_ERRORBUFFER, x->err);
  SET(CURLOPT_NOSIGNAL, 1L);
  SET(CURLOPT_PROTOCOLS_STR, "http,https");
  SET(CURLOPT_REDIR_PROTOCOLS_STR, "http,https");
  SET(CURLOPT_FOLLOWLOCATION, 0L);
  SET(CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1);
  SET(CURLOPT_WRITEFUNCTION, onwrite);
  SET(CURLOPT_WRITEDATA, x);
  SET(CURLOPT_HEADERFUNCTION, onheader);
  SET(CURLOPT_HEADERDATA, x);
  SET(CURLOPT_OPENSOCKETFUNCTION, opensock);
  SET(CURLOPT_OPENSOCKETDATA, x);
  SET(CURLOPT_PREREQFUNCTION, prereq);
  SET(CURLOPT_PREREQDATA, x);
  SET(CURLOPT_USERAGENT, "dialectsh");
  SET(CURLOPT_SUPPRESS_CONNECT_HEADERS, 1L);
  size_t n = 0;
  const char *s;
  const char *meth = optstr(L, 3, "method", &n);
  if (!meth)
    meth = "GET";
  s = optstr(L, 3, "body", &n);
  if (s) {
    x->body = malloc(n ? n : 1);
    if (!x->body)
      return luaL_error(L, "out of memory");
    memcpy(x->body, s, n);
    x->blen = n;
    SET(CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)n);
    SET(CURLOPT_POSTFIELDS, x->body);
  }
  // a POST without a body sends no Content-Type (curl's default for POSTFIELDS is a form)
  int nobody = 0;
  if (!strcmp(meth, "HEAD"))
    SET(CURLOPT_NOBODY, 1L);
  else if (strcmp(meth, "GET") || s) {
    if (strcmp(meth, "POST"))
      SET(CURLOPT_CUSTOMREQUEST, meth);
    else if (!s) {
      SET(CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)0);
      SET(CURLOPT_POSTFIELDS, "");
      nobody = 1;
    }
  }
  lua_getfield(L, 3, "headers");
  if (lua_istable(L, -1)) {
    lua_Integer k = luaL_len(L, -1);
    for (lua_Integer i = 1; i <= k; i++) {
      lua_rawgeti(L, -1, i);
      const char *h = luaL_checklstring(L, -1, &n);
      if (strlen(h) != n || strpbrk(h, "\r\n"))
        return luaL_error(L, "http: a header has a CR, LF or NUL byte");
      struct curl_slist *t = curl_slist_append(x->hdrs, h);
      lua_pop(L, 1);
      if (!t)
        return luaL_error(L, "out of memory");
      x->hdrs = t;
    }
  }
  lua_pop(L, 1);
  if (nobody) {
    struct curl_slist *t = curl_slist_append(x->hdrs, "Content-Type:");
    if (!t)
      return luaL_error(L, "out of memory");
    x->hdrs = t;
  }
  lua_getfield(L, 3, "resolve");
  if (lua_istable(L, -1)) {
    lua_Integer k = luaL_len(L, -1);
    for (lua_Integer i = 1; i <= k; i++) {
      lua_rawgeti(L, -1, i);
      struct curl_slist *t = curl_slist_append(x->resolve, luaL_checkstring(L, -1));
      lua_pop(L, 1);
      if (!t)
        return luaL_error(L, "out of memory");
      x->resolve = t;
    }
  }
  lua_pop(L, 1);
  if (x->hdrs)
    SET(CURLOPT_HTTPHEADER, x->hdrs);
  if (x->resolve)
    SET(CURLOPT_RESOLVE, x->resolve);
  long long ct = optll(L, 3, "connecttimeout", 30000), to = optll(L, 3, "timeout", 0), idle = optll(L, 3, "idle", 0);
  SET(CURLOPT_CONNECTTIMEOUT_MS, (long)ct);
  if (to > 0)
    SET(CURLOPT_TIMEOUT_MS, (long)to);
  if (idle > 0) {
    x->idlems = idle;
    SET(CURLOPT_NOPROGRESS, 0L);
    SET(CURLOPT_XFERINFOFUNCTION, onprogress);
    SET(CURLOPT_XFERINFODATA, x);
  }
  s = optstr(L, 3, "encoding", &n);
  if (s && (strlen(s) != n || strpbrk(s, "\r\n")))
    return luaL_error(L, "http: encoding has a CR, LF or NUL byte");
  if (s)
    SET(CURLOPT_ACCEPT_ENCODING, s);
  s = optstr(L, 3, "cablob", &n);
  if (s) {
    struct curl_blob b = {(void *)s, n, CURL_BLOB_COPY};
    SET(CURLOPT_CAINFO_BLOB, &b);
  }
  if (optbool(L, 3, "insecure")) {
    SET(CURLOPT_SSL_VERIFYPEER, 0L);
    SET(CURLOPT_SSL_VERIFYHOST, 0L);
  }
  s = optstr(L, 3, "proxy", &n);
  SET(CURLOPT_PROXY, s ? s : "");
  SET(CURLOPT_NOPROXY, "");
  x->proxied = s && *s;
  if (x->proxied)
    SET(CURLOPT_PROXYTYPE, (long)CURLPROXY_HTTP);
  lua_getfield(L, 3, "hook");
  if (lua_isfunction(L, -1))
    x->hookref = luaL_ref(L, LUA_REGISTRYINDEX);
  else
    lua_pop(L, 1);
  sigset_t all, old;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &old);
  CURLMcode rc = curl_multi_add_handle(m->m, x->e);
  pthread_sigmask(SIG_SETMASK, &old, 0);
  if (rc)
    return luaL_error(L, "http: %s", curl_multi_strerror(rc));
  return 1;
}

static int l_perform(lua_State *L) {
  Multi *m = ckm(L, 1);
  int running = 0;
  sigset_t all, old;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &old);
  m->L = L;
  CURLMcode rc = curl_multi_perform(m->m, &running);
  m->L = 0;
  pthread_sigmask(SIG_SETMASK, &old, 0);
  if (rc)
    return luaL_error(L, "http: %s", curl_multi_strerror(rc));
  CURLMsg *g;
  int q;
  while ((g = curl_multi_info_read(m->m, &q)))
    if (g->msg == CURLMSG_DONE) {
      X *x = 0;
      curl_easy_getinfo(g->easy_handle, CURLINFO_PRIVATE, (char **)&x);
      if (x) {
        x->done = 1;
        x->res = g->data.result;
      }
    }
  lua_pushinteger(L, running);
  return 1;
}
// curl's timeout, or sooner when a transfer's idle limit runs out first
static long idlewake(Multi *m, long t) {
  long long now = nowms();
  for (X *x = m->live; x; x = x->next)
    if (x->idlems > 0 && x->lastms && !x->done && !x->paused) {
      long long w = x->lastms + x->idlems - now;
      if (w < 0)
        w = 0;
      if (t < 0 || w < t)
        t = (long)w;
    }
  return t;
}
static int l_fds(lua_State *L) {
  Multi *m = ckm(L, 1);
  unsigned int n = 0;
  if (curl_multi_waitfds(m->m, 0, 0, &n) != CURLM_OK)
    return luaL_error(L, "http: curl_multi_waitfds failed");
  struct curl_waitfd *w = lua_newuserdatauv(L, (n ? n : 1) * sizeof *w, 0);
  unsigned int got = 0;
  if (n && curl_multi_waitfds(m->m, w, n, &got) != CURLM_OK)
    return luaL_error(L, "http: curl_multi_waitfds failed");
  lua_createtable(L, (int)got, 0);
  for (unsigned int i = 0; i < got && i < n; i++) {
    lua_createtable(L, 0, 3);
    lua_pushinteger(L, w[i].fd);
    lua_setfield(L, -2, "fd");
    lua_pushboolean(L, (w[i].events & CURL_WAIT_POLLIN) != 0);
    lua_setfield(L, -2, "r");
    lua_pushboolean(L, (w[i].events & CURL_WAIT_POLLOUT) != 0);
    lua_setfield(L, -2, "w");
    lua_rawseti(L, -2, (lua_Integer)i + 1);
  }
  long t = -1;
  curl_multi_timeout(m->m, &t);
  lua_pushinteger(L, idlewake(m, t));
  return 2;
}

static int l_done(lua_State *L) {
  X *x = ckx(L, 1);
  if (!x->done)
    return 0;
  lua_pushinteger(L, x->res);
  const char *msg = x->err[0] ? x->err : curl_easy_strerror(x->res);
  size_t ml = strlen(msg);
  // this curl has no error strings of its own (": Error"): the system's, from the socket's errno
  long oe = 0;
  if (x->e)
    curl_easy_getinfo(x->e, CURLINFO_OS_ERRNO, &oe);
  if (oe > 0 && ml >= 7 && !strcmp(msg + ml - 7, ": Error")) {
    lua_pushlstring(L, msg, ml - 5);
    lua_pushstring(L, strerror((int)oe));
    lua_concat(L, 2);
  } else
    lua_pushstring(L, msg);
  return 2;
}
static int l_status(lua_State *L) {
  X *x = ckx(L, 1);
  long c = 0;
  if (x->e)
    curl_easy_getinfo(x->e, CURLINFO_RESPONSE_CODE, &c);
  lua_pushinteger(L, c);
  return 1;
}
static int l_headers(lua_State *L) {
  X *x = ckx(L, 1);
  lua_pushlstring(L, x->hb ? x->hb : "", x->hlen);
  return 1;
}
static int l_take(lua_State *L) {
  X *x = ckx(L, 1);
  lua_pushlstring(L, x->buf ? x->buf : "", x->len);
  x->len = 0;
  if (x->paused && x->e) {
    x->paused = 0;
    if (x->lastms)
      x->lastms = nowms();
    Multi *m = x->mu;
    m->L = L;
    sigset_t all, old;
    sigfillset(&all);
    pthread_sigmask(SIG_SETMASK, &all, &old);
    curl_easy_pause(x->e, CURLPAUSE_CONT);
    pthread_sigmask(SIG_SETMASK, &old, 0);
    m->L = 0;
  }
  return 1;
}
static int l_info(lua_State *L) {
  X *x = ckx(L, 1);
  char *u = 0, *ip = 0;
  long port = 0;
  if (x->e) {
    curl_easy_getinfo(x->e, CURLINFO_EFFECTIVE_URL, &u);
    curl_easy_getinfo(x->e, CURLINFO_PRIMARY_IP, &ip);
    curl_easy_getinfo(x->e, CURLINFO_PRIMARY_PORT, &port);
  }
  lua_pushstring(L, u ? u : "");
  lua_pushstring(L, ip ? ip : "");
  lua_pushinteger(L, port);
  return 3;
}
static int l_pending(lua_State *L) {
  X *x = ckx(L, 1);
  lua_pushinteger(L, (lua_Integer)x->len);
  return 1;
}
static int l_toobig(lua_State *L) {
  X *x = ckx(L, 1);
  lua_pushinteger(L, x->toobig);
  return 1;
}
static int l_denied(lua_State *L) {
  X *x = ckx(L, 1);
  if (!x->denied[0])
    return 0;
  lua_pushstring(L, x->denied);
  return 1;
}
static int l_idle(lua_State *L) {
  lua_pushboolean(L, ckx(L, 1)->idled);
  return 1;
}
static int l_hookerror(lua_State *L) {
  X *x = ckx(L, 1);
  if (x->errref == LUA_NOREF)
    return 0;
  lua_rawgeti(L, LUA_REGISTRYINDEX, x->errref);
  return 1;
}
static int l_abort(lua_State *L) {
  xfree(L, ckx(L, 1));
  return 0;
}

int luaopen_dhttp(lua_State *L) {
  static const luaL_Reg um[] = {{"get", l_urlget}, {"__gc", l_urlgc}, {0, 0}};
  static const luaL_Reg mm[] = {{"start", l_start},   {"perform", l_perform}, {"fds", l_fds},
                                {"close", l_multigc}, {"__gc", l_multigc},    {0, 0}};
  static const luaL_Reg xm[] = {{"done", l_done},
                                {"status", l_status},
                                {"headers", l_headers},
                                {"take", l_take},
                                {"info", l_info},
                                {"toobig", l_toobig},
                                {"pending", l_pending},
                                {"denied", l_denied},
                                {"hookerror", l_hookerror},
                                {"idle", l_idle},
                                {"abort", l_abort},
                                {"__gc", l_xgc},
                                {0, 0}};
  static const luaL_Reg f[] = {{"url", l_url}, {"multi", l_multi}, {0, 0}};
  luaL_newmetatable(L, "dhttp.url");
  luaL_setfuncs(L, um, 0);
  lua_pushvalue(L, -1);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newmetatable(L, "dhttp.multi");
  luaL_setfuncs(L, mm, 0);
  lua_pushvalue(L, -1);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newmetatable(L, "dhttp.xfer");
  luaL_setfuncs(L, xm, 0);
  lua_pushvalue(L, -1);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newlib(L, f);
  return 1;
}

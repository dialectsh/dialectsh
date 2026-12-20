// SPDX-License-Identifier: MIT
// vp_sock.c - the server sockets of core/vp.c's Lua module (added to it by l_open in core/vp.c): vp.socket, vp.bind,
// vp.listen, vp.accept, vp.connect, vp.sockname, vp.sockopt and vp.shutdown. TCP over IPv4 and IPv6, and
// Unix-domain stream sockets; datagram sockets (UDP, Unix-domain) send and receive through core/vp_dgram.c. Client
// stream connections stay vp.inet's (core/vp.c). Every descriptor these give is a runtime
// one of the calling strand (vp_hi: above a script's, close-on-exec, closed when the strand ends), closed with
// vp.close.
// Restricted (untrusted, or under a policy): every call that makes, binds, listens on, accepts from or connects a
// socket, or sets an option, is refused with EACCES, as vp.inet is when untrusted: no policy event sees a listening
// socket (spec/16 §11, "Servers, listening sockets"), and a descriptor a script got some other way (one inherited) is
// never bound, listened on or accepted from either.
// Waiting: a listening socket is non-blocking (vp.listen sets O_NONBLOCK), so vp.accept never blocks: with nothing
// pending it gives nil, message, EAGAIN, and the caller waits for its descriptor to be readable with vp.waitset, the
// one wait that also takes signals (spec/16 §8.4). An accepted socket is blocking, as vp.inet's are. MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stddef.h>
#include <netdb.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <sys/un.h>
#include "vp.h"
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
static int refused(void) {
  if (!vp_restricted())
    return 0;
  errno = EACCES;
  return 1;
}
static int ckfd(lua_State *L, int i) {
  lua_Integer v = luaL_checkinteger(L, i);
  luaL_argcheck(L, v >= 0 && v <= INT_MAX, i, "not a descriptor number");
  return (int)v;
}
static int domain(int fd) {
  int d = 0;
  socklen_t n = sizeof d;
  if (getsockopt(fd, SOL_SOCKET, SO_DOMAIN, &d, &n))
    return -1;
  return d;
}
// socket(family, udp) -> fd. family "inet", "inet6" or "unix"; udp: a datagram socket, else a stream one
static int vpl_socket(lua_State *L) {
  static const char *const fam[] = {"inet", "inet6", "unix", 0};
  static const int af[] = {AF_INET, AF_INET6, AF_UNIX};
  int f = af[luaL_checkoption(L, 1, 0, fam)];
  int ty = lua_toboolean(L, 2) ? SOCK_DGRAM : SOCK_STREAM;
  if (refused())
    return err(L);
  int fd = socket(f, ty | SOCK_CLOEXEC, 0);
  if (fd < 0 || (fd = vp_hi(fd)) < 0)
    return err(L);
  lua_pushinteger(L, fd);
  return 1;
}
// the address of a Unix-domain socket: a path as the calling strand sees it (vp_vproc); too long is ENAMETOOLONG
static int unaddr(const char *p, struct sockaddr_un *u, socklen_t *n) {
  char vb[PATH_MAX];
  p = vp_vproc(p, vb, 0);
  size_t k = strlen(p);
  if (k >= sizeof u->sun_path) {
    errno = ENAMETOOLONG;
    return -1;
  }
  memset(u, 0, sizeof *u);
  u->sun_family = AF_UNIX;
  memcpy(u->sun_path, p, k);
  *n = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + k + 1);
  return 0;
}
// bind(fd, host, port) for an inet or inet6 socket, bind(fd, path) for a unix one -> true | nil, message, errno
// [, the name that did not resolve]. host "" is every address of the socket's family; a name is resolved (the first
// address of the socket's family), port is a number or a service name, 0 an ephemeral port (vp.sockname tells it)
static int vpl_bind(lua_State *L) {
  int fd = ckfd(L, 1);
  const char *h = ckstr(L, 2);
  if (refused())
    return err(L);
  int d = domain(fd);
  if (d < 0)
    return err(L);
  if (d == AF_UNIX) {
    struct sockaddr_un u;
    socklen_t n;
    if (unaddr(h, &u, &n) || bind(fd, (struct sockaddr *)&u, n))
      return err(L);
    lua_pushboolean(L, 1);
    return 1;
  }
  if (d != AF_INET && d != AF_INET6) {
    errno = EAFNOSUPPORT;
    return err(L);
  }
  const char *p = luaL_tolstring(L, 3, 0);
  struct addrinfo hi_ = {0}, *ai = 0;
  hi_.ai_family = d;
  hi_.ai_flags = AI_PASSIVE;
  int g = getaddrinfo(*h ? h : 0, p, &hi_, &ai);
  if (g) {
    lua_pushnil(L);
    lua_pushstring(L, g == EAI_SYSTEM ? strerror(errno) : gai_strerror(g));
    lua_pushinteger(L, EINVAL);
    lua_pushstring(L, g == EAI_SERVICE ? p : h);
    return 4;
  }
  int r = bind(fd, ai->ai_addr, ai->ai_addrlen);
  freeaddrinfo(ai);
  if (r)
    return err(L);
  lua_pushboolean(L, 1);
  return 1;
}
// listen(fd, backlog) -> true: the socket listens, and is non-blocking from now on (vp.accept never waits)
static int vpl_listen(lua_State *L) {
  int fd = ckfd(L, 1);
  lua_Integer b = luaL_optinteger(L, 2, SOMAXCONN);
  b = b < 0 ? 0 : b > INT_MAX ? INT_MAX : b;
  if (refused())
    return err(L);
  // (non-blocking only once it listens: a descriptor that is no socket, a terminal or a pipe, is left as it was)
  int fl;
  if (listen(fd, (int)b) || (fl = fcntl(fd, F_GETFL)) < 0 || fcntl(fd, F_SETFL, fl | O_NONBLOCK))
    return err(L);
  lua_pushboolean(L, 1);
  return 1;
}
// an address as Lua sees it: family name, then host and port (inet, inet6) or the path (unix; "" unnamed)
static int pushaddr(lua_State *L, const struct sockaddr_storage *s, socklen_t n) {
  char h[INET6_ADDRSTRLEN];
  if (s->ss_family == AF_INET) {
    const struct sockaddr_in *a = (const void *)s;
    lua_pushliteral(L, "inet");
    lua_pushstring(L, inet_ntop(AF_INET, &a->sin_addr, h, sizeof h) ? h : "");
    lua_pushinteger(L, ntohs(a->sin_port));
    return 3;
  }
  if (s->ss_family == AF_INET6) {
    const struct sockaddr_in6 *a = (const void *)s;
    lua_pushliteral(L, "inet6");
    lua_pushstring(L, inet_ntop(AF_INET6, &a->sin6_addr, h, sizeof h) ? h : "");
    lua_pushinteger(L, ntohs(a->sin6_port));
    lua_pushinteger(L, ntohl(a->sin6_flowinfo));
    lua_pushinteger(L, a->sin6_scope_id);
    return 5;
  }
  if (s->ss_family == AF_UNIX) {
    const struct sockaddr_un *u = (const void *)s;
    size_t k = n > offsetof(struct sockaddr_un, sun_path) ? n - offsetof(struct sockaddr_un, sun_path) : 0;
    lua_pushliteral(L, "unix");
    lua_pushlstring(L, u->sun_path, strnlen(u->sun_path, k));
    return 2;
  }
  lua_pushliteral(L, "other");
  return 1;
}
// accept(fd) -> new fd, then the peer's address as vp.sockname gives it | nil, message, errno (EAGAIN: none pending)
static int vpl_accept(lua_State *L) {
  int fd = ckfd(L, 1);
  if (refused())
    return err(L);
  struct sockaddr_storage s;
  socklen_t n;
  int c;
  do {
    n = sizeof s;
    memset(&s, 0, sizeof s);
    c = accept4(fd, (struct sockaddr *)&s, &n, SOCK_CLOEXEC);
  } while (c < 0 && errno == EINTR);
  if (c < 0) {
    if (errno == EWOULDBLOCK)
      errno = EAGAIN;
    return err(L);
  }
  if ((c = vp_hi(c)) < 0)
    return err(L);
  lua_pushinteger(L, c);
  return 1 + pushaddr(L, &s, n);
}
// sockname(fd, peer) -> family, host, port [, flowinfo, scope] | family, path: the socket's own address, or with peer
// its peer's (any socket: also one vp.inet connected)
static int vpl_sockname(lua_State *L) {
  int fd = ckfd(L, 1);
  struct sockaddr_storage s;
  socklen_t n = sizeof s;
  memset(&s, 0, sizeof s);
  if (lua_toboolean(L, 2) ? getpeername(fd, (struct sockaddr *)&s, &n) : getsockname(fd, (struct sockaddr *)&s, &n))
    return err(L);
  return pushaddr(L, &s, n);
}
// sockopt(fd, name [, value]) -> the option's value (an integer; booleans 0 or 1) | true when set. The options
// scripts use: reuseaddr, reuseport, keepalive, broadcast, rcvbuf, sndbuf, type, error (socket level), nodelay (TCP),
// v6only (IPv6). value: an integer or a Boolean
static int vpl_sockopt(lua_State *L) {
  static const char *const nm[] = {"reuseaddr", "reuseport", "keepalive", "broadcast", "rcvbuf", "sndbuf",
                                   "type",      "error",     "nodelay",   "v6only",    0};
  static const int lv[] = {SOL_SOCKET, SOL_SOCKET, SOL_SOCKET, SOL_SOCKET,  SOL_SOCKET,
                           SOL_SOCKET, SOL_SOCKET, SOL_SOCKET, IPPROTO_TCP, IPPROTO_IPV6};
  static const int op[] = {SO_REUSEADDR, SO_REUSEPORT, SO_KEEPALIVE, SO_BROADCAST, SO_RCVBUF,
                           SO_SNDBUF,    SO_TYPE,      SO_ERROR,     TCP_NODELAY,  IPV6_V6ONLY};
  int fd = ckfd(L, 1), i = luaL_checkoption(L, 2, 0, nm), v = 0;
  socklen_t n = sizeof v;
  if (lua_isnoneornil(L, 3)) {
    if (getsockopt(fd, lv[i], op[i], &v, &n))
      return err(L);
    lua_pushinteger(L, v);
    return 1;
  }
  if (lua_isboolean(L, 3))
    v = lua_toboolean(L, 3);
  else {
    lua_Integer x = luaL_checkinteger(L, 3);
    luaL_argcheck(L, x >= INT_MIN && x <= INT_MAX, 3, "number out of range");
    v = (int)x;
  }
  if (refused())
    return err(L);
  if (setsockopt(fd, lv[i], op[i], &v, n))
    return err(L);
  lua_pushboolean(L, 1);
  return 1;
}
// connect(fd, path) -> true: a Unix-domain socket connected to the socket at path. connect(fd, host, port): an inet or
// inet6 one, mostly a datagram socket given its peer (core/vp_dgram.c; stream clients usually connect through
// vp.inet). Refused when restricted, as vp.inet is
static int vpl_connect(lua_State *L) {
  int fd = ckfd(L, 1);
  const char *p = ckstr(L, 2);
  if (refused())
    return err(L);
  int d = domain(fd);
  if (d == AF_INET || d == AF_INET6)
    return vp_sockconnect_inet(L, fd, d);
  struct sockaddr_un u;
  socklen_t n;
  int r = unaddr(p, &u, &n);
  while (!r && (r = connect(fd, (struct sockaddr *)&u, n)) < 0 && errno == EINTR)
    ;
  if (r)
    return err(L);
  lua_pushboolean(L, 1);
  return 1;
}
// shutdown(fd, how) -> true: "r", "w" or "rw" of a connected socket is shut (the peer reads the end of "w")
static int vpl_shutdown(lua_State *L) {
  static const char *const hw[] = {"r", "w", "rw", 0};
  static const int sh[] = {SHUT_RD, SHUT_WR, SHUT_RDWR};
  int fd = ckfd(L, 1), h = sh[luaL_checkoption(L, 2, 0, hw)];
  if (shutdown(fd, h))
    return err(L);
  lua_pushboolean(L, 1);
  return 1;
}
// for core/vp_dgram.c: a Unix-domain address (unaddr), and an address as Lua sees it (pushaddr)
int vp_sockunaddr(const char *p, struct sockaddr_un *u, socklen_t *n) {
  return unaddr(p, u, n);
}
int vp_sockpushaddr(lua_State *L, const struct sockaddr_storage *s, socklen_t n) {
  return pushaddr(L, s, n);
}
const luaL_Reg vp_sockfns[] = {{"socket", vpl_socket},     {"bind", vpl_bind},       {"listen", vpl_listen},
                                {"accept", vpl_accept},     {"connect", vpl_connect}, {"sockname", vpl_sockname},
                                {"sockopt", vpl_sockopt},   {"shutdown", vpl_shutdown}, {0, 0}};

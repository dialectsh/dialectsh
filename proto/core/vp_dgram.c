// SPDX-License-Identifier: MIT
// vp_dgram.c - the datagram half of core/vp_sock.c's sockets: vp.sendto, vp.recvfrom, vp.send and vp.recv, the
// inet branch of vp.connect (core/vp_sock.c calls vp_sockconnect_inet for an inet or inet6 socket), and vp.resolve,
// the addresses of a name. A datagram socket is made by vp.socket(family, true): UDP over IPv4 and IPv6, or a
// Unix-domain datagram socket; vp.bind and vp.sockopt (broadcast, rcvbuf, sndbuf) are core/vp_sock.c's. send and recv
// work on any connected socket, stream ones too. Descriptors are the calling strand's runtime ones (vp_hi), as in
// core/vp_sock.c.
// Restricted (untrusted, or under a policy): every call here is refused with EACCES, as the stream calls are (spec/16
// §11): a script never sends to or receives from an address, also on a descriptor it got some other way.
// Waiting: the four calls never block. They pass MSG_DONTWAIT, so with nothing queued (recv, recvfrom) or no room
// (send, sendto) they give nil, message, EAGAIN, and the caller waits for the descriptor with vp.waitset (readable,
// or w = true for writable), as for vp.accept. A connect of an inet datagram socket only sets its peer and never
// waits; one of a stream socket waits for the handshake (an EINTR goes on waiting for it). MIT
#include <errno.h>
#include <limits.h>
#include <stddef.h>
#include <netdb.h>
#include <poll.h>
#include <string.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/un.h>
#include "vp.h"
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// the most one recv or recvfrom reads: more than any UDP datagram (65,507 bytes) and a Unix-domain one of the
// default buffer sizes
#define DG_MAX (4 << 20)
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
// the most to read: argument i, 65536 when absent, at most DG_MAX
static size_t ckmax(lua_State *L, int i) {
  lua_Integer m = luaL_optinteger(L, i, 65536);
  luaL_argcheck(L, m >= 0, i, "negative size");
  return m > DG_MAX ? DG_MAX : (size_t)m;
}
// a name that did not resolve: nil, message, EINVAL, the name (as vp.bind gives it)
static int unresolved(lua_State *L, int g, const char *name) {
  lua_pushnil(L);
  lua_pushstring(L, g == EAI_SYSTEM ? strerror(errno) : gai_strerror(g));
  lua_pushinteger(L, EINVAL);
  lua_pushstring(L, name);
  return 4;
}
// the address at Lua arguments i (host, port for inet and inet6; a path for unix) for a socket of family d, into s and
// n. 0 when done; -1 with errno set; else a getaddrinfo error with *bad the name that did not resolve. A host name
// resolves to its first address of the family; a port is a number or a service name
static int sockaddr_at(lua_State *L, int i, int d, struct sockaddr_storage *s, socklen_t *n, const char **bad) {
  const char *h = ckstr(L, i);
  if (d == AF_UNIX)
    return vp_sockunaddr(h, (struct sockaddr_un *)s, n);
  if (d != AF_INET && d != AF_INET6) {
    errno = EAFNOSUPPORT;
    return -1;
  }
  // the port's text takes the argument's place, so it lives while *bad may name it (a number or a __tostring gives a
  // new string, which the collector could free before the caller pushes it)
  if (lua_gettop(L) < i + 1)
    lua_settop(L, i + 1);
  luaL_tolstring(L, i + 1, 0);
  lua_replace(L, i + 1);
  const char *p = lua_tostring(L, i + 1);
  struct addrinfo hint = {0}, *ai = 0;
  hint.ai_family = d;
  hint.ai_socktype = SOCK_DGRAM;
  int g = getaddrinfo(h, p, &hint, &ai);
  if (g) {
    *bad = g == EAI_SERVICE ? p : h;
    return g;
  }
  memcpy(s, ai->ai_addr, ai->ai_addrlen);
  *n = ai->ai_addrlen;
  freeaddrinfo(ai);
  return 0;
}
// a stream connect that EINTR cut: the handshake goes on in the kernel; wait for it and take its outcome
static int connwait(int fd) {
  struct pollfd p = {fd, POLLOUT, 0};
  int r, e = 0;
  socklen_t n = sizeof e;
  while ((r = poll(&p, 1, -1)) < 0 && errno == EINTR)
    ;
  if (r < 0 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &e, &n))
    return -1;
  errno = e;
  return e ? -1 : 0;
}
// vp.connect(fd, host, port) for an inet or inet6 socket of family d (from core/vp_sock.c, after its EACCES check):
// a datagram socket sends to and receives from that peer only; a stream one is connected. -> true | nil, message,
// errno [, the name that did not resolve]
int vp_sockconnect_inet(lua_State *L, int fd, int d) {
  struct sockaddr_storage s;
  socklen_t n = 0;
  const char *bad = 0;
  int g = sockaddr_at(L, 2, d, &s, &n, &bad);
  if (g && bad)
    return unresolved(L, g, bad);
  if (g)
    return err(L);
  int r = connect(fd, (struct sockaddr *)&s, n);
  if (r && errno == EINTR)
    r = connwait(fd);
  if (r)
    return err(L);
  lua_pushboolean(L, 1);
  return 1;
}
// resolve(host, port) -> {{family, address}...}: the addresses a stream client may try for the name (at most 64), in the
// resolver's order; family is "inet" or "inet6", address numeric. Else nil, message, errno [, the name that did not
// resolve]. Refused when restricted, before any question goes to a name server
static int vpl_resolve(lua_State *L) {
  const char *h = ckstr(L, 1), *p = ckstr(L, 2);
  struct {
    int family;
    char text[INET6_ADDRSTRLEN + 32]; // (with %scope)
  } at[64];
  if (refused())
    return err(L);
  struct addrinfo hint = {0}, *ai = 0;
  hint.ai_family = AF_UNSPEC;
  hint.ai_socktype = SOCK_STREAM;
  int g = getaddrinfo(h, p, &hint, &ai), n = 0;
  if (g)
    return unresolved(L, g, g == EAI_SERVICE ? p : h);
  for (struct addrinfo *a = ai; a && n < 64; a = a->ai_next) {
    at[n].family = a->ai_family;
    if ((a->ai_family == AF_INET || a->ai_family == AF_INET6) &&
        !getnameinfo(a->ai_addr, a->ai_addrlen, at[n].text, sizeof at[n].text, 0, 0, NI_NUMERICHOST))
      n++;
  }
  freeaddrinfo(ai); // (before Lua, which may raise an error for want of memory)
  lua_createtable(L, n, 0);
  for (int i = 0; i < n; i++) {
    lua_createtable(L, 2, 0);
    lua_pushstring(L, at[i].family == AF_INET6 ? "inet6" : "inet");
    lua_rawseti(L, -2, 1);
    lua_pushstring(L, at[i].text);
    lua_rawseti(L, -2, 2);
    lua_rawseti(L, -2, i + 1);
  }
  return 1;
}
// sendto(fd, data, host, port) for an inet or inet6 socket, sendto(fd, data, path) for a unix one -> the bytes sent |
// nil, message, errno [, the name that did not resolve]. EAGAIN: no room now (wait for w with vp.waitset)
static int vpl_sendto(lua_State *L) {
  int fd = ckfd(L, 1);
  size_t k;
  const char *b = luaL_checklstring(L, 2, &k);
  ckstr(L, 3);
  if (refused())
    return err(L);
  int d = domain(fd);
  if (d < 0)
    return err(L);
  struct sockaddr_storage s;
  socklen_t n = 0;
  const char *bad = 0;
  int g = sockaddr_at(L, 3, d, &s, &n, &bad);
  if (g && bad)
    return unresolved(L, g, bad);
  if (g)
    return err(L);
  ssize_t r;
  while ((r = sendto(fd, b, k, MSG_DONTWAIT | MSG_NOSIGNAL, (struct sockaddr *)&s, n)) < 0 && errno == EINTR)
    ;
  if (r < 0 && errno == EWOULDBLOCK)
    errno = EAGAIN;
  return r < 0 ? err(L) : (lua_pushinteger(L, r), 1);
}
// send(fd, data) -> the bytes sent on a connected socket | nil, message, errno (EAGAIN: no room now)
static int vpl_send(lua_State *L) {
  int fd = ckfd(L, 1);
  size_t k;
  const char *b = luaL_checklstring(L, 2, &k);
  if (refused())
    return err(L);
  ssize_t r;
  while ((r = send(fd, b, k, MSG_DONTWAIT | MSG_NOSIGNAL)) < 0 && errno == EINTR)
    ;
  if (r < 0 && errno == EWOULDBLOCK)
    errno = EAGAIN;
  return r < 0 ? err(L) : (lua_pushinteger(L, r), 1);
}
// one receive of at most max bytes into a Lua string left on the stack; from (may be 0) gets the sender. -> the
// length | -1 with errno set (EAGAIN: nothing queued). A longer datagram is cut to max, as recvfrom(2) does
static ssize_t recvinto(lua_State *L, int fd, size_t max, struct sockaddr_storage *from, socklen_t *n) {
  luaL_Buffer lb;
  char *p = luaL_buffinitsize(L, &lb, max ? max : 1);
  ssize_t r;
  do {
    if (from) {
      *n = sizeof *from;
      memset(from, 0, sizeof *from);
    }
    r = recvfrom(fd, p, max, MSG_DONTWAIT, (struct sockaddr *)from, from ? n : 0);
  } while (r < 0 && errno == EINTR);
  int e = errno;
  luaL_pushresultsize(&lb, r < 0 ? 0 : (size_t)r);
  if (r < 0)
    errno = e == EWOULDBLOCK ? EAGAIN : e;
  return r;
}
// recv(fd, max) -> data (at most max bytes, 65536 when absent; "" at a stream's end or for an empty datagram) |
// nil, message, errno (EAGAIN: nothing queued: wait for the descriptor with vp.waitset)
static int vpl_recv(lua_State *L) {
  int fd = ckfd(L, 1);
  size_t max = ckmax(L, 2);
  if (refused())
    return err(L);
  if (recvinto(L, fd, max, 0, 0) < 0)
    return err(L);
  return 1;
}
// recvfrom(fd, max) -> data, then the sender's address as vp.sockname gives it (family, host, port [, flowinfo,
// scope] | "unix", path: "" for an unnamed sender; none on a stream socket) | nil, message, errno (EAGAIN: nothing
// queued)
static int vpl_recvfrom(lua_State *L) {
  int fd = ckfd(L, 1);
  size_t max = ckmax(L, 2);
  if (refused())
    return err(L);
  struct sockaddr_storage s;
  socklen_t n = 0;
  if (recvinto(L, fd, max, &s, &n) < 0)
    return err(L);
  // no address: an unnamed Unix-domain sender ("unix", ""), or a connected stream socket (the data alone)
  if (n < sizeof s.ss_family || s.ss_family == AF_UNSPEC) {
    if (domain(fd) != AF_UNIX)
      return 1;
    s.ss_family = AF_UNIX;
    n = (socklen_t)offsetof(struct sockaddr_un, sun_path);
  }
  return 1 + vp_sockpushaddr(L, &s, n);
}
const luaL_Reg vp_dgramfns[] = {{"sendto", vpl_sendto}, {"recvfrom", vpl_recvfrom}, {"send", vpl_send},
                                 {"recv", vpl_recv},     {"resolve", vpl_resolve},   {0, 0}};

// SPDX-License-Identifier: MIT
// vp_ccache.c - the digests and the compile cache of core/vp.c's Lua module (lib/rt/ccache.lua): vp.sha256, vp.xxh64,
// the per-process cache of compiled texts vp.ccmem, and the cache directory's vp.ccdir, vp.ccread and vp.ccwrite
// (registered in core/vp.c, table F). MIT
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// SHA-256 (FIPS 180-4): vp.sha256(s, ...) -> the hex digest of the strings one after another
static const uint32_t K256[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
typedef struct {
  uint32_t h[8];
  unsigned char b[64];
  size_t nb;
  uint64_t len;
} Sha;
#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static void shablock(Sha *s, const unsigned char *p) {
  uint32_t w[64], a[8];
  for (int i = 0; i < 16; i++)
    w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
  for (int i = 16; i < 64; i++) {
    uint32_t s0 = ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^ (w[i - 15] >> 3),
             s1 = ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^ (w[i - 2] >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  memcpy(a, s->h, sizeof a);
  for (int i = 0; i < 64; i++) {
    uint32_t S1 = ROR(a[4], 6) ^ ROR(a[4], 11) ^ ROR(a[4], 25), ch = (a[4] & a[5]) ^ (~a[4] & a[6]),
             t1 = a[7] + S1 + ch + K256[i] + w[i];
    uint32_t S0 = ROR(a[0], 2) ^ ROR(a[0], 13) ^ ROR(a[0], 22), mj = (a[0] & a[1]) ^ (a[0] & a[2]) ^ (a[1] & a[2]),
             t2 = S0 + mj;
    memmove(a + 1, a, 7 * sizeof *a);
    a[4] += t1;
    a[0] = t1 + t2;
  }
  for (int i = 0; i < 8; i++)
    s->h[i] += a[i];
}
static void shaadd(Sha *s, const unsigned char *p, size_t n) {
  s->len += n;
  if (s->nb) {
    size_t k = 64 - s->nb < n ? 64 - s->nb : n;
    memcpy(s->b + s->nb, p, k);
    s->nb += k;
    p += k;
    n -= k;
    if (s->nb < 64)
      return;
    shablock(s, s->b);
    s->nb = 0;
  }
  for (; n >= 64; p += 64, n -= 64)
    shablock(s, p);
  memcpy(s->b, p, n);
  s->nb = n;
}
int vpl_sha256(lua_State *L) {
  Sha s = {{0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19}, {0}, 0, 0};
  for (int i = 1; i <= lua_gettop(L); i++) {
    size_t n;
    const char *p = luaL_checklstring(L, i, &n);
    shaadd(&s, (const unsigned char *)p, n);
  }
  uint64_t bits = s.len * 8;
  unsigned char pad[72] = {0x80};
  size_t pn = (s.nb < 56 ? 56 : 120) - s.nb;
  for (int i = 0; i < 8; i++)
    pad[pn + i] = (unsigned char)(bits >> (56 - 8 * i));
  shaadd(&s, pad, pn + 8);
  char hex[65];
  for (int i = 0; i < 8; i++)
    snprintf(hex + 8 * i, 9, "%08x", s.h[i]);
  lua_pushlstring(L, hex, 64);
  return 1;
}
// vp.xxh64(s) -> s's XXH64 as 16 hex digits (zstd's copy, linked in): a fast digest of large, trusted text
unsigned long long ZSTD_XXH64(const void *, size_t, unsigned long long);
int vpl_xxh64(lua_State *L) {
  size_t n;
  const char *p = luaL_checklstring(L, 1, &n);
  char hex[17];
  snprintf(hex, sizeof hex, "%016llx", ZSTD_XXH64(p, n, 0));
  lua_pushlstring(L, hex, 16);
  return 1;
}
// vp.ccmem(key [, value]): compiled texts kept for the whole process (every strand), at most CCMEM bytes; the
// oldest go first. Not given to a child process
#define CCMEM (32u << 20)
static pthread_mutex_t ccmu = PTHREAD_MUTEX_INITIALIZER;
static struct {
  char *k;
  char *v;
  size_t n;
} *cce;
static int ncc, ccc;
static size_t ccbytes;
static void ccdrop(int i) {
  ccbytes -= cce[i].n;
  free(cce[i].k);
  free(cce[i].v);
  memmove(cce + i, cce + i + 1, (ncc - i - 1) * sizeof *cce);
  ncc--;
}
int vpl_ccmem(lua_State *L) {
  const char *k = luaL_checkstring(L, 1);
  size_t n = 0;
  const char *v = lua_isnoneornil(L, 2) ? 0 : luaL_checklstring(L, 2, &n);
  if (!v) {
    char *b = 0;
    size_t room = 0;
    for (;;) {
      pthread_mutex_lock(&ccmu);
      int i = 0;
      for (; i < ncc && strcmp(cce[i].k, k); i++)
        ;
      if (i >= ncc) {
        pthread_mutex_unlock(&ccmu);
        lua_pushnil(L);
        return 1;
      }
      size_t cn = cce[i].n;
      if (b && cn <= room) {
        memcpy(b, cce[i].v, cn);
        pthread_mutex_unlock(&ccmu);
        lua_pushlstring(L, b, cn);
        return 1;
      }
      pthread_mutex_unlock(&ccmu);
      if (b)
        lua_pop(L, 1);
      b = lua_newuserdatauv(L, cn ? cn : 1, 0);
      room = cn;
    }
  } // (copied under the lock: see l_chunk)
  pthread_mutex_lock(&ccmu);
  int i = 0;
  for (; i < ncc && strcmp(cce[i].k, k); i++)
    ;
  if (i < ncc)
    ccdrop(i);
  if (n <= CCMEM / 4) {
    while (ncc && ccbytes + n > CCMEM)
      ccdrop(0);
    char *kc = strdup(k), *vc = malloc(n ? n : 1);
    if (kc && vc && ncc == ccc) {
      int c = ccc ? 2 * ccc : 64;
      void *q = realloc(cce, c * sizeof *cce);
      if (q) {
        cce = q;
        ccc = c;
      }
    }
    if (kc && vc && ncc < ccc) {
      memcpy(vc, v, n);
      cce[ncc].k = kc;
      cce[ncc].v = vc;
      cce[ncc].n = n;
      ncc++;
      ccbytes += n;
    } else {
      free(kc);
      free(vc);
    }
  }
  pthread_mutex_unlock(&ccmu);
  return 0;
}
// vp.ccdir(path) -> true when the cache directory is usable: made (0700) when missing, its parent there; ours
// alone (not a link, owned by us, no access for others)
int vpl_ccdir(lua_State *L) {
  const char *p = luaL_checkstring(L, 1);
  struct stat s;
  if (lstat(p, &s) && errno == ENOENT)
    mkdir(p, 0700);
  lua_pushboolean(L, !lstat(p, &s) && S_ISDIR(s.st_mode) && s.st_uid == geteuid() && !(s.st_mode & 077));
  return 1;
}
// vp.ccread(path) -> its text | nil: only a regular file of ours that no one else can write
int vpl_ccread(lua_State *L) {
  int f = open(luaL_checkstring(L, 1), O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
  if (f < 0)
    return 0;
  int fd = vp_dupfd(f);
  close(f);
  if (fd < 0)
    return 0;
  struct stat s;
  if (fstat(fd, &s) || !S_ISREG(s.st_mode) || s.st_uid != geteuid() || (s.st_mode & 022) || s.st_size > (off_t)CCMEM) {
    close(fd);
    return 0;
  }
  char *b = malloc(s.st_size + 1);
  size_t o = 0;
  while (b && o < (size_t)s.st_size) {
    ssize_t k = read(fd, b + o, s.st_size - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0)
      break;
    o += k;
  }
  close(fd);
  if (b && o == (size_t)s.st_size) {
    vp_pushfree(L, b, o);
    return 1;
  }
  free(b);
  lua_pushnil(L);
  return 1;
}
// vp.ccwrite(dir, name, text, cap): written whole under a temporary name, then renamed (a reader sees the old file
// or the new one); then, past cap bytes in all, the oldest entries are removed down to three quarters of it
typedef struct {
  double t;
  off_t n;
  char nm[96];
} Cce;
static int ccold(const void *a, const void *b) {
  double x = ((const Cce *)a)->t, y = ((const Cce *)b)->t;
  return x < y ? -1 : x > y;
}
int vpl_ccwrite(lua_State *L) {
  const char *d = luaL_checkstring(L, 1), *nm = luaL_checkstring(L, 2);
  size_t n;
  const char *v = luaL_checklstring(L, 3, &n);
  lua_Integer cap = luaL_checkinteger(L, 4);
  char tmp[PATH_MAX], fin[PATH_MAX];
  if (vp_pastlimit(n))
    return 0; // the cache is not worth the shell's end
  snprintf(fin, sizeof fin, "%s/%s", d, nm);
  snprintf(tmp, sizeof tmp, "%s/.tmp.%ld.%s", d, (long)syscall(SYS_gettid), nm);
  int f = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
  if (f < 0)
    return 0;
  int fd = vp_dupfd(f);
  close(f);
  if (fd < 0) {
    unlink(tmp);
    return 0;
  }
  size_t o = 0;
  while (o < n) {
    ssize_t k = write(fd, v + o, n - o);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0)
      break;
    o += k;
  }
  if (close(fd) || o < n || rename(tmp, fin)) {
    unlink(tmp);
    return 0;
  }
  if (cap <= 0) {
    lua_pushboolean(L, 1);
    return 1;
  } // cap 0: written, no look at the rest (most writes)
  DIR *dp = opendir(d);
  if (!dp)
    return 0;
  Cce *e = 0;
  int ne = 0, ce = 0;
  off_t tot = 0;
  struct dirent *de;
  while ((de = readdir(dp))) {
    struct stat s;
    size_t l = strlen(de->d_name);
    if (l < 4 || l >= sizeof e->nm || strcmp(de->d_name + l - 3, ".dc") ||
        fstatat(dirfd(dp), de->d_name, &s, AT_SYMLINK_NOFOLLOW) || !S_ISREG(s.st_mode))
      continue;
    if (ne == ce) {
      Cce *q = realloc(e, (ce = ce ? 2 * ce : 64) * sizeof *e);
      if (!q)
        break;
      e = q;
    }
    e[ne].t = s.st_mtim.tv_sec + s.st_mtim.tv_nsec / 1e9;
    e[ne].n = (off_t)s.st_blocks * 512;
    memcpy(e[ne].nm, de->d_name, l + 1);
    ne++;
    tot += e[ne - 1].n;
  } // what the disk holds (a small entry takes a block)
  if (tot > cap) {
    qsort(e, ne, sizeof *e, ccold);
    for (int i = 0; i < ne && tot > cap / 4 * 3; i++)
      if (!unlinkat(dirfd(dp), e[i].nm, 0))
        tot -= e[i].n;
  }
  closedir(dp);
  free(e);
  lua_pushboolean(L, 1);
  return 1;
}

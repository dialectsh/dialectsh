// mod_tty.c - terminal modes for the line editor. SPDX-License-Identifier: MIT
#include <termios.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include "lua.h"
#include "lauxlib.h"
static struct termios saved;
static int have, israw, ttyfd; // one terminal per process; main strand only
static void back(void) {
  if (israw) {
    tcsetattr(ttyfd, TCSADRAIN, &saved);
    israw = 0;
  }
}
static int l_raw(lua_State *L) { // raw(fd): remembers the user's modes, then raw
  int fd = (int)luaL_checkinteger(L, 1);
  struct termios t;
  if (tcgetattr(fd, &t)) {
    lua_pushnil(L);
    lua_pushstring(L, strerror(errno));
    return 2;
  }
  if (!have) {
    have = 1;
    atexit(back);
  }
  saved = t;
  ttyfd = fd;
  cfmakeraw(&t);
  t.c_cc[VMIN] = 1;
  t.c_cc[VTIME] = 0;
  // Enter stays a newline (ICRNL): a line typed ahead of a command that reads it, which the kernel keeps as it came in
  // while the editor had the terminal, ends as a line then. The editor takes \r and \n alike
  t.c_iflag |= ICRNL;
  if (tcsetattr(fd, TCSADRAIN, &t)) {
    lua_pushnil(L);
    lua_pushstring(L, strerror(errno));
    return 2;
  }
  israw = 1;
  lua_pushboolean(L, 1);
  lua_pushboolean(L, saved.c_lflag & ECHO);
  return 2;
}
static int l_cooked(lua_State *L) {
  (void)L;
  back();
  return 0;
}
static int l_size(lua_State *L) {
  struct winsize w;
  if (ioctl((int)luaL_checkinteger(L, 1), TIOCGWINSZ, &w) || !w.ws_col) {
    lua_pushinteger(L, 80);
    lua_pushinteger(L, 24);
    return 2;
  }
  lua_pushinteger(L, w.ws_col);
  lua_pushinteger(L, w.ws_row ? w.ws_row : 24);
  return 2;
}
// Recover line input without undoing changes made in canonical mode.
static int l_sane(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  struct termios t;
  if (!tcgetattr(fd, &t)) {
    // Bash also calls sane before the first raw call. Leave the incoming ECHO bit alone then.
    if (have && fd == ttyfd && !(t.c_lflag & ICANON)) {
      t.c_lflag = (t.c_lflag & ~ECHO) | (saved.c_lflag & ECHO);
      // Raw mode clears IXON. Recover the editor's saved setting while preserving a deliberate stty -ixon in line mode.
      if (!(t.c_lflag & ISIG))
        t.c_iflag = (t.c_iflag & ~IXON) | (saved.c_iflag & IXON);
    }
    t.c_lflag |= ICANON | ISIG | ECHOE | ECHOK | IEXTEN;
    t.c_iflag |= ICRNL;
    t.c_iflag &= ~(IGNCR | INLCR);
    t.c_oflag |= OPOST | ONLCR;
    tcsetattr(fd, TCSADRAIN, &t);
  }
  return 0;
}
// readmode(fd, echo, canon, flush) -> the modes before (to give setmode), nil if fd is no terminal: the read builtin's
// -s (no echo) and -n/-N/-d (characters as they are typed); signals and output processing stay as they are.
// flush: input typed ahead and not yet read is discarded as the modes change (TCSAFLUSH), for a secret at the prompt
static int l_readmode(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  struct termios t;
  if (tcgetattr(fd, &t))
    return 0;
  lua_pushlstring(L, (const char *)&t, sizeof t);
  if (!lua_toboolean(L, 2))
    t.c_lflag &= ~(ECHO | ECHOE | ECHOK | ECHONL);
  if (!lua_toboolean(L, 3)) {
    t.c_lflag &= ~ICANON;
    t.c_cc[VMIN] = 1;
    t.c_cc[VTIME] = 0;
  }
  if (tcsetattr(fd, lua_toboolean(L, 4) ? TCSAFLUSH : TCSADRAIN, &t)) {
    lua_pop(L, 1);
    return 0;
  }
  return 1;
}
static int l_setmode(lua_State *L) {
  int fd = (int)luaL_checkinteger(L, 1);
  size_t n;
  const char *s = luaL_checklstring(L, 2, &n);
  struct termios t;
  if (n == sizeof t) {
    memcpy(&t, s, n);
    tcsetattr(fd, TCSADRAIN, &t);
  }
  return 0;
}
int luaopen_dtty(lua_State *L) {
  static const luaL_Reg F[] = {{"raw", l_raw},
                               {"cooked", l_cooked},
                               {"size", l_size},
                               {"sane", l_sane},
                               {"readmode", l_readmode},
                               {"setmode", l_setmode},
                               {0, 0}};
  luaL_newlib(L, F);
  return 1;
}

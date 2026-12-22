// SPDX-License-Identifier: MIT
// Preloaded by t/cliberrno.sh: errno as Bionic's stdio leaves it. Bionic asks isatty() when it makes the buffer of a
// character device, so errno is ENOTTY at a clean end of /dev/null although no read failed. MIT
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

int __uflow(FILE *f) {
  static int (*real)(FILE *);
  if (!real)
    real = (int (*)(FILE *))dlsym(RTLD_NEXT, "__uflow");
  int c = real(f);
  if (c == EOF && !ferror(f)) {
    // the script's proof that the binary reads through this function
    const char *mark = getenv("CLIBERRNO_MARK");
    FILE *m = mark ? fopen(mark, "w") : 0;
    if (m)
      fclose(m);
    errno = ENOTTY;
  }
  return c;
}

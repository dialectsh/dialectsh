// SPDX-License-Identifier: MIT
// force-included for Lua's liolib.c. io.open and io.tmpfile open close-on-exec, so a file a script has open does not
// reach the commands it starts (dsh_fopen, dsh_tmpfile in mods.c). After <stdio.h>, so its declarations keep their names. MIT
#include "lprefix.h"
#include <stdio.h>
FILE *dsh_fopen(const char *p, const char *m);
FILE *dsh_tmpfile(void);
#define fopen dsh_fopen
#define tmpfile dsh_tmpfile

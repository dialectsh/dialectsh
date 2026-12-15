/* mktemp.c - Create a temporary file or directory.
 *
 * Copyright 2012 Elie De Brauwer <eliedebrauwer@gmail.com>
 *
 * http://refspecs.linuxfoundation.org/LSB_4.1.0/LSB-Core-generic/LSB-Core-generic/mktemp.html

USE_MKTEMP(NEWTOY(mktemp, ">1(suffix):(tmpdir);:uqd(directory)p:t", TOYFLAG_BIN))

config MKTEMP
  bool "mktemp"
  default y
  help
    usage: mktemp [-dqtu] [-p DIR] [TEMPLATE]

    Safely create a new file "DIR/TEMPLATE" and print its name.

    -d	Create directory instead of file (--directory)
    -p	Put new file in DIR (--tmpdir)
    -q	Quiet, no error messages
    -t	Prefer $TMPDIR > DIR > /tmp (default DIR > $TMPDIR > /tmp)
    -u	Don't create anything, just print what would be created
    --suffix=SUFF	Append SUFF to TEMPLATE, which must end in X

    The last run of 3 or more X in TEMPLATE is replaced with random letters
    and digits; the text after it is kept. The default TEMPLATE is
    tmp.XXXXXXXXXX.
*/

#define FOR_mktemp
#include "toys.h"

GLOBALS(
  char *p, *tmpdir, *suffix;
)

void mktemp_main(void)
{
  char *template = *toys.optargs, *dir, *te = getenv("TMPDIR");
  int len, fd = 0;

  // --tmpdir's argument is optional's but -p is mandatory, so can't combine
  if (!TT.p && FLAG(tmpdir)) {
    TT.p = TT.tmpdir ? TT.tmpdir : "";
    toys.optflags |= FLAG_p;
  }
  dir = TT.p;
  // if template, no prefix unless -pt. if !template, always prefix
  if (!dir || !*dir || (FLAG(t) && te && *te)) dir = te;
  if (!dir || !*dir) dir = "/tmp";
  if (!template) template = "tmp.XXXXXXXXXX";
  else {
    if (*template == '/' && TT.p && *TT.p) perror_exit("-p + /template");
    if (!FLAG(p) && !FLAG(t)) dir = 0;
  }

  // TODO: coreutils cleans paths, so -p /t/// would result in /t/xxx...
  // dialectsh: as GNU mktemp, the text after the last X of the template is a
  // suffix the name keeps; --suffix appends one to a template that ends in X
  template = dir ? xmprintf("%s/%s", dir, template) : xstrdup(template);
  {
    char *base = strrchr(template, '/'), *suf, *x, *t;
    long xs, xe;
    int tries;

    base = base ? base+1 : template;
    len = strlen(template);
    if (FLAG(suffix)) {
      if (!len || template[len-1] != 'X')
        error_exit("with --suffix, template '%s' must end in X", template);
      xe = len;
      suf = TT.suffix;
    } else {
      for (xe = len; xe && template[xe-1] != 'X'; xe--);
      if (!xe) xe = len;
      suf = template+xe;
    }
    if (strchr(suf, '/')) error_exit("invalid suffix '%s', contains directory separator", suf);
    for (xs = xe; template+xs>base && template[xs-1]=='X'; xs--);
    if (xe-xs < 3) error_exit("too few X's in template '%.*s%s'", (int)xe, template, suf);
    t = xmprintf("%.*s%s", (int)xe, template, suf);
    free(template);
    template = t;
    x = template+xs;
    len = xe;
    for (tries = 0; tries<1000; tries++) {
      unsigned long long rr;
      char *s;

      for (s = x; s<template+len; s++) {
        if (!((s-x)%8)) xgetrandom(&rr, sizeof(rr));
        *s = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"[(rr&0xff)%62];
        rr >>= 8;
      }
      if (FLAG(u)) break;
      if (FLAG(d)) fd = mkdir(template, 0700);
      else if ((fd = open(template, O_RDWR|O_CREAT|O_EXCL, 0600)) != -1) close(fd);
      if (fd != -1 || errno != EEXIST) break;
    }
  }
  if (!FLAG(u) && fd == -1) {
    if (FLAG(q)) {
      toys.exitval = 1;
      return;
    } else perror_exit("Failed to create %s %s",
        FLAG(d) ? "directory" : "file", template);
  }

  xputs(template);
  if (CFG_TOYBOX_FREE) free(template);
}

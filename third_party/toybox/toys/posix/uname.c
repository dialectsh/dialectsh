/* uname.c - return system name
 *
 * Copyright 2008 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/uname.html

USE_UNAME(NEWTOY(uname, ">0i(hardware-platform)p(processor)a(all)o(operating-system)m(machine)v(kernel-version)r(kernel-release)n(nodename)s(kernel-name)", TOYFLAG_BIN|TOYFLAG_GNUOPTS))
USE_ARCH(NEWTOY(arch, 0, TOYFLAG_USR|TOYFLAG_BIN))

config ARCH
  bool "arch"
  default y
  help
    usage: arch

    Print machine (hardware) name, same as uname -m.

config UNAME
  bool "uname"
  default y
  help
    usage: uname [-asnrvmpio]

    Print system information.

    -s	System name
    -n	Network (domain) name
    -r	Kernel Release number
    -v	Kernel Version
    -m	Machine (hardware) name
    -a	All of the above (in order)

    -o	Userspace type
    -p	Processor type (unknown)
    -i	Hardware platform (unknown)
*/

#define FOR_uname
#define FORCE_FLAGS
#include "toys.h"

// (dialectsh: GNU's order, -s -n -r -v -m -p -i -o; -p and -i are unknown,
// which -a leaves out, as GNU uname on Linux)
static void uname_field(char *c, int *needspace)
{
  if ((*needspace)++) xputc(' ');
  xputsn(c);
}

void uname_main(void)
{
  struct utsname u;
  char *f[5];
  int i, needspace = 0;

  uname(&u);
  f[0] = u.sysname;
  f[1] = u.nodename;
  f[2] = u.release;
  f[3] = u.version;
  f[4] = u.machine;
  if (!toys.optflags) toys.optflags = FLAG_s;
  for (i=0; i<5; i++)
    if (toys.optflags & ((1<<i)|FLAG_a)) uname_field(f[i], &needspace);
  if (FLAG(p)) uname_field("unknown", &needspace);
  if (FLAG(i)) uname_field("unknown", &needspace);
  // (the operating system is the one under it, as GNU uname)
  if (FLAG(o) || FLAG(a)) uname_field("GNU/Linux", &needspace);
  xputc('\n');
}

void arch_main(void)
{
  toys.optflags = FLAG_m;
  uname_main();
}

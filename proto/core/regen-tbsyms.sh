#!/bin/sh
# SPDX-License-Identifier: MIT
# regen-tbsyms.sh [BUILD]: rewrite core/tbsyms.h, the list of toybox's global symbols, from the objects of a finished
# build (default build/). tbshim.h includes tbsyms.h, so each toybox global X is compiled as tb_X and cannot clash with
# the rest of dsh or the libc. Run it after changing toybox or its configuration; the build's gate says when.
# Needs nm (binutils or llvm). MIT
set -eu; cd "$(dirname "$0")/.."; O=${1:-build}; H=core/tbsyms.h
nm -gP $O/tb/*.o > $O/tbsyms.nm
{ echo '// SPDX-License-Identifier: MIT'
  echo '// toybox global X is compiled as tb_X (core/regen-tbsyms.sh makes this file from a build). MIT'
  sed -n 's/^#define \([A-Za-z_0-9]*\) tb_.*/\1/p' $H | awk -v f=$O/tbsyms.nm '
    BEGIN { while ((getline l < f) > 0) { n = split(l, a, " "); if (n >= 2 && a[2] !~ /^[Uwv]$/) d[a[1]] = 1 } }
    { old[$1] = 1 }
    END { for (s in d) { if (s == "toybox_run" || s == "toybox_opts" || s == "toybox_name") continue
            if (s ~ /^tb_/) { b = substr(s, 4); if (b in old) print b } else print s } }' | LC_ALL=C sort -u | sed 's/.*/#define & tb_&/'
} > $H.tmp
mv $H.tmp $H; rm -f $O/tbsyms.nm; echo "regen-tbsyms: $(grep -c '^#define' $H) symbols"
